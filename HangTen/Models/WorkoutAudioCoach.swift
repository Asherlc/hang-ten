import AVFoundation
import Combine
import OSLog

enum WorkoutCountdownSound: String, CaseIterable, Identifiable {
    case voice
    case beeps

    static let storageKey = "workoutCountdownSound"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .voice: "Voice"
        case .beeps: "Beeps"
        }
    }

    static var stored: Self {
        UserDefaults.standard.string(forKey: storageKey).flatMap(Self.init(rawValue:)) ?? .voice
    }
}

@MainActor
protocol WorkoutSpeechSynthesizing: AnyObject {
    var delegate: AVSpeechSynthesizerDelegate? { get set }
    var isSpeaking: Bool { get }

    @discardableResult
    func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool
    func speak(_ utterance: AVSpeechUtterance)
}

extension AVSpeechSynthesizer: WorkoutSpeechSynthesizing {}

struct WorkoutSpeechVoiceCandidate {
    let identifier: String
    let language: String
    let quality: AVSpeechSynthesisVoiceQuality
}

enum WorkoutSpeechVoiceSelector {
    static func bestCandidate(
        from candidates: [WorkoutSpeechVoiceCandidate],
        preferredLanguage: String
    ) -> WorkoutSpeechVoiceCandidate? {
        let exactLocaleCandidates = candidates.filter {
            $0.language.caseInsensitiveCompare(preferredLanguage) == .orderedSame
        }
        return exactLocaleCandidates.max { qualityRank($0.quality) < qualityRank($1.quality) }
    }

    static func bestInstalledVoice(for preferredLanguage: String) -> AVSpeechSynthesisVoice? {
        let voices = AVSpeechSynthesisVoice.speechVoices()
        let candidates = voices.map {
            WorkoutSpeechVoiceCandidate(
                identifier: $0.identifier,
                language: $0.language,
                quality: $0.quality
            )
        }
        guard let candidate = bestCandidate(
            from: candidates,
            preferredLanguage: preferredLanguage
        ) else {
            return nil
        }
        return voices.first { $0.identifier == candidate.identifier }
    }

    private static func qualityRank(_ quality: AVSpeechSynthesisVoiceQuality) -> Int {
        switch quality {
        case .premium: return 3
        case .enhanced: return 2
        default: return 1
        }
    }
}

enum CountdownAudioPreparationState: Equatable {
    case idle
    case preparing
    case ready
    case failed
}

struct WorkoutSpeechOwnership {
    private struct SpeechIdentity {
        let utterance: AVSpeechUtterance
        let generation: Int
    }

    private var generation = 0
    private var activeSpeech: SpeechIdentity?
    private var pendingStop: SpeechIdentity?

    mutating func begin(_ utterance: AVSpeechUtterance) {
        generation += 1
        activeSpeech = SpeechIdentity(utterance: utterance, generation: generation)
        pendingStop = nil
    }

    mutating func requestStop() {
        guard activeSpeech != nil else { return }
        generation += 1
        if let activeSpeech {
            pendingStop = SpeechIdentity(utterance: activeSpeech.utterance, generation: generation)
        }
        activeSpeech = nil
    }

    func ownsActive(_ utterance: AVSpeechUtterance) -> Bool {
        owns(activeSpeech, utterance: utterance)
    }

    func ownsPendingStop(_ utterance: AVSpeechUtterance) -> Bool {
        owns(pendingStop, utterance: utterance)
    }

    mutating func finishActive(_ utterance: AVSpeechUtterance) {
        guard ownsActive(utterance) else { return }
        activeSpeech = nil
    }

    mutating func finishPendingStop(_ utterance: AVSpeechUtterance) {
        guard ownsPendingStop(utterance) else { return }
        pendingStop = nil
    }

    private func owns(_ identity: SpeechIdentity?, utterance: AVSpeechUtterance) -> Bool {
        guard let identity else { return false }
        return identity.generation == generation && identity.utterance === utterance
    }
}

@MainActor
protocol WorkoutAudioSessionManaging: AnyObject {
    func configureForCountdownPreparation() throws
    func configureForSpokenCues() throws
    func activate() throws
    func deactivateAndNotifyOthers() throws
}

struct WorkoutAudioSessionConfiguration {
    let category: AVAudioSession.Category
    let mode: AVAudioSession.Mode
    let options: AVAudioSession.CategoryOptions

    static let countdownPreparation = WorkoutAudioSessionConfiguration(
        category: .playback,
        mode: .default,
        options: [.mixWithOthers]
    )

    static let countdownCues = WorkoutAudioSessionConfiguration(
        category: .playback,
        mode: .default,
        options: [.mixWithOthers, .duckOthers]
    )
}

@MainActor
private final class SystemWorkoutAudioSession: WorkoutAudioSessionManaging {
    private let session: AVAudioSession

    init(session: AVAudioSession = .sharedInstance()) {
        self.session = session
    }

    func configureForCountdownPreparation() throws {
        try configure(.countdownPreparation)
    }

    func configureForSpokenCues() throws {
        try configure(.countdownCues)
    }

    private func configure(_ configuration: WorkoutAudioSessionConfiguration) throws {
        try session.setCategory(
            configuration.category,
            mode: configuration.mode,
            options: configuration.options
        )
    }

    func activate() throws {
        try session.setActive(true)
    }

    func deactivateAndNotifyOthers() throws {
        try session.setActive(false, options: .notifyOthersOnDeactivation)
    }
}

@MainActor
protocol WorkoutCountdownCompletionScheduling: AnyObject {
    func schedule(atUptime uptime: TimeInterval, completion: @escaping () -> Void)
    func cancel()
}

@MainActor
private final class SystemWorkoutCountdownCompletionScheduler:
    WorkoutCountdownCompletionScheduling
{
    private var task: Task<Void, Never>?

    func schedule(atUptime uptime: TimeInterval, completion: @escaping () -> Void) {
        cancel()
        let delay = max(0, uptime - ProcessInfo.processInfo.systemUptime)
        task = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(delay))
            } catch {
                return
            }
            guard !Task.isCancelled, let self else { return }
            task = nil
            completion()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }
}

@MainActor
final class WorkoutAudioCoach: NSObject, ObservableObject {
    private struct PendingCountdownRequest {
        let schedule: CountdownAudioSchedule
        let startUptime: TimeInterval
    }

    @Published private(set) var isSpeaking = false
    @Published private(set) var countdownPreparationState: CountdownAudioPreparationState = .idle

    private let synthesizer: any WorkoutSpeechSynthesizing
    private let audioSession: any WorkoutAudioSessionManaging
    private let countdownSchedulerFactory: (WorkoutCountdownSound) -> any CountdownAudioScheduling
    private var countdownScheduler: (any CountdownAudioScheduling)?
    private let countdownCompletionScheduler: any WorkoutCountdownCompletionScheduling
    private let sleep: (Duration) async throws -> Void
    private let logger = Logger(subsystem: "com.hangten.training", category: "WorkoutAudio")
    private var configuredAudioSession = false
    private(set) var countdownSound: WorkoutCountdownSound
    private var ownedCountdownPhaseEndUptime: TimeInterval?
    private var countdownPreparationGeneration = 0
    private var pendingCountdownRequest: PendingCountdownRequest?
    private var pendingCountdownRequestResult: Bool?
    private var deactivationRetryTask: Task<Void, Never>?
    private var speechOwnership = WorkoutSpeechOwnership()

    private static let deactivationRetryDelay: Duration = .milliseconds(200)
    private static let systemSleep: (Duration) async throws -> Void = { duration in
        try await Task.sleep(for: duration)
    }

    override convenience init() {
        self.init(
            synthesizer: AVSpeechSynthesizer(),
            audioSession: SystemWorkoutAudioSession(),
            countdownSound: WorkoutCountdownSound.stored
        )
    }

    convenience init(
        synthesizer: any WorkoutSpeechSynthesizing,
        audioSession: any WorkoutAudioSessionManaging,
        countdownSound: WorkoutCountdownSound = .voice,
        sleep: @escaping (Duration) async throws -> Void = WorkoutAudioCoach.systemSleep
    ) {
        self.init(
            synthesizer: synthesizer,
            audioSession: audioSession,
            countdownSound: countdownSound,
            countdownSchedulerFactory: { sound in
                switch sound {
                case .voice:
                    CountdownAudioScheduler(
                        preferredLanguageCode: WorkoutAudioCoach.preferredLanguageCode,
                        rate: 0.50,
                        pitchMultiplier: 1.0,
                        volume: 1.0
                    )
                case .beeps:
                    CountdownAudioScheduler.makeCountdownBeepScheduler()
                }
            },
            countdownCompletionScheduler: SystemWorkoutCountdownCompletionScheduler(),
            sleep: sleep
        )
    }

    convenience init(
        synthesizer: any WorkoutSpeechSynthesizing,
        audioSession: any WorkoutAudioSessionManaging,
        countdownScheduler: any CountdownAudioScheduling,
        sleep: @escaping (Duration) async throws -> Void = WorkoutAudioCoach.systemSleep
    ) {
        self.init(
            synthesizer: synthesizer,
            audioSession: audioSession,
            countdownSchedulerFactory: { _ in countdownScheduler },
            countdownCompletionScheduler: SystemWorkoutCountdownCompletionScheduler(),
            sleep: sleep
        )
    }

    convenience init(
        synthesizer: any WorkoutSpeechSynthesizing,
        audioSession: any WorkoutAudioSessionManaging,
        countdownScheduler: any CountdownAudioScheduling,
        countdownCompletionScheduler: any WorkoutCountdownCompletionScheduling,
        sleep: @escaping (Duration) async throws -> Void = WorkoutAudioCoach.systemSleep
    ) {
        self.init(
            synthesizer: synthesizer,
            audioSession: audioSession,
            countdownSchedulerFactory: { _ in countdownScheduler },
            countdownCompletionScheduler: countdownCompletionScheduler,
            sleep: sleep
        )
    }

    init(
        synthesizer: any WorkoutSpeechSynthesizing,
        audioSession: any WorkoutAudioSessionManaging,
        countdownSound: WorkoutCountdownSound = .voice,
        countdownSchedulerFactory: @escaping (WorkoutCountdownSound) -> any CountdownAudioScheduling,
        countdownCompletionScheduler: any WorkoutCountdownCompletionScheduling,
        sleep: @escaping (Duration) async throws -> Void = WorkoutAudioCoach.systemSleep
    ) {
        self.synthesizer = synthesizer
        self.audioSession = audioSession
        self.countdownSound = countdownSound
        self.countdownSchedulerFactory = countdownSchedulerFactory
        self.countdownCompletionScheduler = countdownCompletionScheduler
        self.sleep = sleep
        super.init()
        synthesizer.delegate = self
    }

    func prepareCountdownAudio() {
        guard countdownPreparationState == .idle || countdownPreparationState == .failed else {
            return
        }
        beginCountdownPrewarm()
    }

    func setCountdownSound(_ sound: WorkoutCountdownSound) {
        guard sound != countdownSound else { return }
        countdownSound = sound
        stopCountdownAudio()
        countdownScheduler = nil
        deactivateAudioSessionIfSpeechStopped()
    }

    func speak(_ phrase: String) {
        guard !phrase.isEmpty else { return }
        cancelPendingCountdownRequest()
        pendingCountdownRequestResult = nil
        cancelOwnedCountdownSchedule()
        deactivationRetryTask?.cancel()
        deactivationRetryTask = nil
        configureAudioSessionIfNeeded()

        let utterance = AVSpeechUtterance(string: phrase)
        utterance.voice = WorkoutSpeechVoiceSelector.bestInstalledVoice(
            for: preferredLanguageCode
        ) ?? AVSpeechSynthesisVoice(language: preferredLanguageCode)
        utterance.rate = phrase.count <= 2 ? 0.50 : 0.47
        utterance.pitchMultiplier = 1.0
        utterance.volume = 1.0
        speechOwnership.begin(utterance)
        isSpeaking = true
        logger.notice("Speaking cue: \(phrase, privacy: .public)")
        synthesizer.speak(utterance)
    }

    @discardableResult
    func startCountdown(remainingFrom phrase: String, startUptime: TimeInterval) -> Bool {
        startCountdown(
            CountdownAudioSchedule(remainingFrom: phrase),
            startUptime: startUptime
        )
    }

    @discardableResult
    func startCountdown(
        _ schedule: CountdownAudioSchedule,
        startUptime: TimeInterval
    ) -> Bool {
        if let ownedCountdownPhaseEndUptime {
            guard countdownSound == .beeps,
                  startUptime >= ownedCountdownPhaseEndUptime,
                  !schedule.cues.isEmpty,
                  pendingCountdownRequest == nil else { return false }
            pendingCountdownRequestResult = nil
            pendingCountdownRequest = PendingCountdownRequest(schedule: schedule, startUptime: startUptime)
            return true
        }

        switch countdownPreparationState {
        case .ready:
            return startPreparedCountdown(schedule, startUptime: startUptime)
        case .idle, .failed:
            guard pendingCountdownRequest == nil else { return false }
            pendingCountdownRequestResult = nil
            pendingCountdownRequest = PendingCountdownRequest(
                schedule: schedule,
                startUptime: startUptime
            )
            beginCountdownPrewarm()
            return pendingCountdownRequestResult ?? true
        case .preparing:
            return false
        }
    }

    @discardableResult
    private func startPreparedCountdown(
        _ schedule: CountdownAudioSchedule,
        startUptime: TimeInterval
    ) -> Bool {
        guard ownedCountdownPhaseEndUptime == nil,
              countdownPreparationState == .ready,
              let countdownScheduler else { return false }

        deactivationRetryTask?.cancel()
        deactivationRetryTask = nil
        guard configureAudioSessionIfNeeded() else { return false }

        let startHostTime = AVAudioTime.hostTime(forSeconds: startUptime)
        let playbackSchedule = countdownSound == .beeps ? schedule.forBeeps() : schedule

        guard countdownScheduler.schedule(playbackSchedule, startHostTime: startHostTime) else {
            let phrases = playbackSchedule.cues.map(\.phrase).joined(separator: ",")
            logger.error("Unable to pre-schedule numeric countdown \(phrases, privacy: .public)")
            deactivateAudioSessionIfSpeechStopped()
            return false
        }

        ownedCountdownPhaseEndUptime = startUptime + schedule.endOffset
        let sequenceEndUptime = startUptime + playbackSchedule.endOffset
        countdownCompletionScheduler.schedule(atUptime: sequenceEndUptime) { [weak self] in
            self?.finishOwnedCountdownSchedule()
        }
        return true
    }

    func stop() {
        stopCountdownAudio()
        speechOwnership.requestStop()
        isSpeaking = false
        synthesizer.stopSpeaking(at: .immediate)
        deactivateAudioSessionIfSpeechStopped()
    }

    private func stopCountdownAudio() {
        cancelPendingCountdownRequest()
        pendingCountdownRequestResult = nil
        countdownCompletionScheduler.cancel()
        deactivationRetryTask?.cancel()
        deactivationRetryTask = nil
        countdownScheduler?.stop()
        ownedCountdownPhaseEndUptime = nil
        if countdownPreparationState == .preparing {
            countdownPreparationGeneration += 1
        }
        countdownPreparationState = .idle
    }

    private static var preferredLanguageCode: String {
        Locale.preferredLanguages.first ?? "en-US"
    }

    private var preferredLanguageCode: String {
        Self.preferredLanguageCode
    }

    @discardableResult
    private func configureAudioSessionIfNeeded() -> Bool {
        guard !configuredAudioSession else { return true }

        do {
            try audioSession.configureForSpokenCues()
            try audioSession.activate()
            configuredAudioSession = true
            return true
        } catch {
            logger.error("Unable to activate spoken cue audio session: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private func cancelOwnedCountdownSchedule() {
        guard ownedCountdownPhaseEndUptime != nil else { return }
        countdownCompletionScheduler.cancel()
        countdownScheduler?.stop()
        ownedCountdownPhaseEndUptime = nil
        countdownPreparationState = .idle
    }

    private func cancelPendingCountdownRequest() {
        pendingCountdownRequest = nil
    }

    private func finishOwnedCountdownSchedule() {
        guard ownedCountdownPhaseEndUptime != nil else { return }
        countdownScheduler?.stop()
        ownedCountdownPhaseEndUptime = nil
        deactivateAudioSessionIfSpeechStopped()
        countdownPreparationState = .idle
        if pendingCountdownRequest != nil {
            beginCountdownPrewarm()
        }
    }

    private func beginCountdownPrewarm() {
        // Creating or preparing an audio backend can activate the shared session.
        // Apply mixing before either happens; reserve ducking for actual cues.
        if !configuredAudioSession {
            do {
                try audioSession.configureForCountdownPreparation()
            } catch {
                logger.error("Unable to configure countdown preparation audio session: \(error.localizedDescription, privacy: .public)")
                countdownPreparationState = .failed
                recordPendingCountdownRequestResultIfPrepared(succeeded: false)
                return
            }
        }
        countdownPreparationState = .preparing
        countdownPreparationGeneration += 1
        let preparationGeneration = countdownPreparationGeneration
        let countdownScheduler = countdownSchedulerIfNeeded()
        countdownScheduler.prewarm { [weak self] succeeded in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    guard self?.countdownPreparationState == .preparing,
                          self?.countdownPreparationGeneration == preparationGeneration else { return }
                    self?.countdownPreparationState = succeeded ? .ready : .failed
                    self?.recordPendingCountdownRequestResultIfPrepared(succeeded: succeeded)
                }
            } else {
                Task { @MainActor in
                    guard self?.countdownPreparationState == .preparing,
                          self?.countdownPreparationGeneration == preparationGeneration else { return }
                    self?.countdownPreparationState = succeeded ? .ready : .failed
                    self?.recordPendingCountdownRequestResultIfPrepared(succeeded: succeeded)
                }
            }
        }
    }

    private func recordPendingCountdownRequestResultIfPrepared(succeeded: Bool) {
        guard let pendingCountdownRequest else { return }

        cancelPendingCountdownRequest()
        guard succeeded else {
            pendingCountdownRequestResult = false
            return
        }

        pendingCountdownRequestResult = startPreparedCountdown(
            pendingCountdownRequest.schedule,
            startUptime: pendingCountdownRequest.startUptime
        )
    }

    private func countdownSchedulerIfNeeded() -> any CountdownAudioScheduling {
        if let countdownScheduler {
            return countdownScheduler
        }

        let countdownScheduler = countdownSchedulerFactory(countdownSound)
        self.countdownScheduler = countdownScheduler
        return countdownScheduler
    }

    private func deactivateAudioSessionIfSpeechStopped() {
        guard !synthesizer.isSpeaking else { return }
        deactivateAudioSession()
    }

    private func deactivateAudioSession() {
        guard configuredAudioSession else { return }

        do {
            try audioSession.deactivateAndNotifyOthers()
            configuredAudioSession = false
            deactivationRetryTask?.cancel()
            deactivationRetryTask = nil
        } catch {
            logger.error("Unable to deactivate spoken cue audio session: \(error.localizedDescription, privacy: .public)")
            scheduleDeactivationRetryIfNeeded()
        }
    }

    private func scheduleDeactivationRetryIfNeeded() {
        guard configuredAudioSession,
              !synthesizer.isSpeaking,
              deactivationRetryTask == nil else { return }

        let sleep = self.sleep
        deactivationRetryTask = Task { @MainActor [weak self] in
            while true {
                do {
                    try await sleep(WorkoutAudioCoach.deactivationRetryDelay)
                } catch {
                    // Caller that cancelled already cleared deactivationRetryTask
                    // (and may have scheduled a replacement).
                    return
                }
                guard !Task.isCancelled, let self else { return }
                guard self.configuredAudioSession, !self.synthesizer.isSpeaking else {
                    self.deactivationRetryTask = nil
                    return
                }

                do {
                    try self.audioSession.deactivateAndNotifyOthers()
                    self.configuredAudioSession = false
                    self.deactivationRetryTask = nil
                    return
                } catch {
                    self.logger.error(
                        "Unable to deactivate spoken cue audio session: \(error.localizedDescription, privacy: .public)"
                    )
                }
            }
        }
    }
}

extension WorkoutAudioCoach: AVSpeechSynthesizerDelegate {
    private func ownsActiveSpeech(_ utterance: AVSpeechUtterance) -> Bool {
        speechOwnership.ownsActive(utterance)
    }

    private func ownsPendingStop(_ utterance: AVSpeechUtterance) -> Bool {
        speechOwnership.ownsPendingStop(utterance)
    }

    private func handleSpeechStart(for utterance: AVSpeechUtterance) {
        guard ownsActiveSpeech(utterance) else { return }
        isSpeaking = true
    }

    private func handleSpeechEnd(for utterance: AVSpeechUtterance) {
        if ownsPendingStop(utterance) {
            speechOwnership.finishPendingStop(utterance)
            deactivateAudioSessionIfSpeechStopped()
            return
        }

        guard ownsActiveSpeech(utterance) else { return }
        speechOwnership.finishActive(utterance)
        isSpeaking = false
        deactivateAudioSessionIfSpeechStopped()
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didStart utterance: AVSpeechUtterance
    ) {
        Task { @MainActor in
            handleSpeechStart(for: utterance)
        }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didFinish utterance: AVSpeechUtterance
    ) {
        Task { @MainActor in
            handleSpeechEnd(for: utterance)
        }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didCancel utterance: AVSpeechUtterance
    ) {
        Task { @MainActor in
            handleSpeechEnd(for: utterance)
        }
    }
}
