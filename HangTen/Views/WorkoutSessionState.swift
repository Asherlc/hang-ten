import Foundation

struct WorkoutAudioMoment: Hashable {
	let key: String
	let phrase: String
	let countdownSchedule: CountdownAudioSchedule?

	init(
		key: String,
		phrase: String,
		countdownSchedule: CountdownAudioSchedule? = nil
	) {
		self.key = key
		self.phrase = phrase
		self.countdownSchedule = countdownSchedule
	}
}

enum WorkoutAudioCueAction: Equatable {
	case none
	case speak(WorkoutAudioMoment)
	case startCountdown(schedule: CountdownAudioSchedule, startUptime: TimeInterval)
}

@MainActor
enum WorkoutAudioCueRouter {
	@discardableResult
	static func route(
		_ action: WorkoutAudioCueAction,
		to audioCoach: WorkoutAudioCoach
	) -> Bool {
		switch action {
		case .none:
			return false
		case .speak(let moment):
			audioCoach.speak(moment.phrase)
			return true
		case .startCountdown(let schedule, let startUptime):
			return audioCoach.startCountdown(schedule, startUptime: startUptime)
		}
	}
}

enum WorkoutCountdownKind: String, Codable, Equatable {
    case initial
    case skip
}

struct MotherboardWorkoutMeasurementCollector: Codable {
    static let maximumMeasurementCount = 20_000
    private(set) var measurements: [MotherboardMeasurement] = []
    private(set) var didTruncate = false

    mutating func capture(
        _ measurement: MotherboardMeasurement,
        startedAt: Date?,
        countdownRemaining: Int,
        workoutElapsed: TimeInterval,
        planDuration: TimeInterval
    ) {
        guard let startedAt,
              WorkoutSessionPolicy.isMeasurementEligible(
                routineStartedAt: startedAt,
                measurementTimestamp: measurement.timestamp
              ),
              countdownRemaining == 0,
              workoutElapsed < planDuration else { return }

        if measurements.count >= Self.maximumMeasurementCount {
            didTruncate = true
            return
        }

        measurements.append(measurement)
    }

    mutating func reset() {
        measurements = []
        didTruncate = false
    }
}

enum WorkoutAudioCuePolicy {
	static func scheduledMoment(
		stepID: String,
		segmentName: String,
		initialCountdown: Int,
		intervalSecondsRemaining: Int,
		intervalDuration: TimeInterval? = nil,
		endsWork: Bool = false,
		followingShortIntervals: [CountdownAudioSchedule.ShortInterval] = [],
		isComplete: Bool,
		countdownKind: WorkoutCountdownKind? = nil,
		countdownSound: WorkoutCountdownSound = .voice
	) -> WorkoutAudioMoment? {
		if initialCountdown == 0,
		   let intervalDuration,
		   intervalDuration <= 3 {
			return nil
		}
		let armThreshold = countdownSound == .beeps ? 3 : 4
		if initialCountdown == 0, intervalSecondsRemaining == armThreshold, !isComplete {
			let schedule = CountdownAudioSchedule(remainingFrom: "3", endsWork: endsWork)
				.appendingShortIntervals(
					followingShortIntervals,
					startingAt: 3
				)
			return WorkoutAudioMoment(
				key: "\(stepID)-\(segmentName)-3",
				phrase: "3",
				countdownSchedule: schedule
			)
		}
		return moment(
			stepID: stepID,
			segmentName: segmentName,
			initialCountdown: initialCountdown,
			intervalSecondsRemaining: intervalSecondsRemaining,
			endsWork: endsWork,
			isComplete: isComplete,
			countdownKind: countdownKind
		)
	}

	static func moment(
		stepID: String,
		segmentName: String,
		initialCountdown: Int,
		intervalSecondsRemaining: Int,
		endsWork: Bool = false,
		isComplete: Bool,
		countdownKind: WorkoutCountdownKind? = nil
	) -> WorkoutAudioMoment? {
		guard !isComplete else { return nil }

		if (1...3).contains(initialCountdown) {
			return WorkoutAudioMoment(
				key: "\(countdownKind == .skip ? "skip" : "initial")-\(initialCountdown)",
				phrase: "\(initialCountdown)"
			)
		}

		guard (1...3).contains(intervalSecondsRemaining) else {
			return nil
		}

		let phrase = String(intervalSecondsRemaining)
		return WorkoutAudioMoment(
			key: "\(stepID)-\(segmentName)-\(intervalSecondsRemaining)",
			phrase: phrase,
			countdownSchedule: endsWork
				? CountdownAudioSchedule(remainingFrom: phrase, endsWork: true)
				: nil
		)
	}

	static func action(
		previous: WorkoutAudioMoment?,
		current moment: WorkoutAudioMoment?,
		countdownStartUptime: TimeInterval?
	) -> WorkoutAudioCueAction {
		guard let moment else { return .none }
		guard let sequenceKey = numericSequenceKey(for: moment) else {
			return .speak(moment)
		}
		if let previous,
		   numericSequenceKey(for: previous) == sequenceKey {
			return .none
		}
		guard let countdownStartUptime else { return .none }
		return .startCountdown(
			schedule: moment.countdownSchedule
				?? CountdownAudioSchedule(remainingFrom: moment.phrase),
			startUptime: countdownStartUptime
		)
	}

	private static func numericSequenceKey(for moment: WorkoutAudioMoment) -> String? {
		guard ["3", "2", "1"].contains(moment.phrase) else { return nil }
		let suffix = "-\(moment.phrase)"
		guard moment.key.hasSuffix(suffix) else { return nil }
		return String(moment.key.dropLast(suffix.count))
	}
}

enum WorkoutCountdownIntervalPolicy {
	static func duration(
		for step: WorkoutStep,
		isTimedResting: Bool
	) -> TimeInterval {
		if step.phase == .rest {
			return step.duration
		}
		return isTimedResting
			? step.duration - step.activeDuration
			: step.activeDuration
	}

	static func shortIntervals(
		in steps: [WorkoutStep],
		startingAt startElapsed: TimeInterval
	) -> [CountdownAudioSchedule.ShortInterval] {
		var cursor: TimeInterval = 0
		var result: [CountdownAudioSchedule.ShortInterval] = []
		var reachedStart = false

		for step in steps {
			if step.requiresManualAdvance {
				if reachedStart || cursor >= startElapsed { return result }
				cursor += step.timelineDuration
				continue
			}
			let intervals: [CountdownAudioSchedule.ShortInterval]
			if step.phase == .rest {
				intervals = [.init(duration: step.duration, endsWork: false)]
			} else if step.hasRestInterval {
				intervals = [
					.init(duration: step.activeDuration, endsWork: true),
					.init(duration: step.duration - step.activeDuration, endsWork: false)
				]
			} else {
				intervals = [.init(duration: step.duration, endsWork: true)]
			}

			for interval in intervals where interval.duration > 0 {
				if !reachedStart {
					reachedStart = abs(cursor - startElapsed) < 0.001
				}
				if reachedStart {
					guard interval.duration <= 3 else { return result }
					result.append(interval)
				}
				cursor += interval.duration
			}
		}

		return result
	}
}

enum WorkoutSessionPolicy {
    static let initialCountdownDuration: TimeInterval = {
        #if DEBUG
        if ProcessInfo.processInfo.environment["HANGTEN_REVIEW_LONG_INITIAL_COUNTDOWN"] == "1" {
            return 120
        }
        #endif
        return 3
    }()
    static let skipCountdownDuration: TimeInterval = 3

    static func shouldPauseAfterCancellingPendingCountdown(
        kind: WorkoutCountdownKind?,
        isRunning: Bool
    ) -> Bool {
        kind == .skip && isRunning
    }

    static func countdownDuration(for kind: WorkoutCountdownKind) -> TimeInterval {
        kind == .initial ? initialCountdownDuration : skipCountdownDuration
    }

    static func shouldAutoStart(
        didAutoStart: Bool,
        isRunning: Bool,
        routineStartedAt: Date?
    ) -> Bool {
        !didAutoStart
            && !isRunning
            && isFirstStart(routineStartedAt: routineStartedAt)
    }

    static func isFirstStart(routineStartedAt: Date?) -> Bool {
        routineStartedAt == nil
    }

    static func isScaleTrackingReady(
        source: WorkoutInitialWeightSource,
        didCompleteInitialPreparation: Bool
    ) -> Bool {
        source == .sensor && didCompleteInitialPreparation
    }

    static func recordedForceSensorProfile(
        source: WorkoutInitialWeightSource,
        connectedProfile: ForceSensorProfile?,
        configuredProfile: ForceSensorProfile
    ) -> ForceSensorProfile {
        guard source == .sensor else { return .automatic }
        return connectedProfile ?? configuredProfile
    }

    static func shouldDeferCountdownStart(
        isFirstStart _: Bool,
        preparationState: CountdownAudioPreparationState
    ) -> Bool {
        preparationState == .preparing
    }

    enum PendingCountdownResolution: Equatable {
        case none
        case beginVisibly
        case requestAudioCountdown
    }

    static func shouldPrepareCountdownAudio(
        preparationState: CountdownAudioPreparationState
    ) -> Bool {
        preparationState == .idle || preparationState == .failed
    }

    static func consumePendingCountdown<Countdown>(
        _ pendingCountdown: inout Countdown?,
        afterPreparationState preparationState: CountdownAudioPreparationState
    ) -> PendingCountdownResolution {
        guard preparationState != .preparing, pendingCountdown != nil else {
            return .none
        }

        pendingCountdown = nil
        return preparationState == .failed ? .beginVisibly : .requestAudioCountdown
    }

    static func countdownAudioArmLead(environment: [String: String]) -> TimeInterval {
        #if DEBUG
        if environment["HANGTEN_REVIEW_COUNTDOWN_CAPTURE"] == "1" {
            return 5
        }
        #endif
        return 0.1
    }

    static func startDate(for kind: WorkoutCountdownKind, now: Date) -> Date {
        now.addingTimeInterval(countdownDuration(for: kind))
    }

    static func startUptime(for kind: WorkoutCountdownKind, at uptime: TimeInterval) -> TimeInterval {
        uptime + countdownDuration(for: kind)
    }

    static func countdownRemaining(startUptime: TimeInterval?, nowUptime: TimeInterval) -> Int {
        guard let startUptime, startUptime > nowUptime else { return 0 }
        return max(1, Int(ceil(startUptime - nowUptime)))
    }

    /// Projects a sensor sample's monotonic receive uptime onto the guided
    /// continuous clock. Uses the current monotonic/continuous delta so sleep
    /// gaps don't shift the sample; algebra keeps sample uptime as the anchor.
    static func projectedContinuousSampleTime(
        continuousNow: TimeInterval,
        monotonicNow: TimeInterval,
        sampleUptime: TimeInterval
    ) -> TimeInterval {
        continuousNow - (monotonicNow - sampleUptime)
    }

    static func isProjectedSampleEligible(
        sampleContinuous: TimeInterval,
        continuousNow: TimeInterval,
        activeStartUptime: TimeInterval
    ) -> Bool {
        sampleContinuous >= activeStartUptime && sampleContinuous <= continuousNow
    }

    static func runStartDate(routineStartedAt: Date?, now: Date) -> Date {
        isFirstStart(routineStartedAt: routineStartedAt)
            ? startDate(for: .initial, now: now)
            : now
    }

    static func completedWorkoutInterval(
        sessionStartedAt: Date,
        planDuration: TimeInterval,
        elapsed: TimeInterval
    ) -> DateInterval {
        let activeElapsed = min(planDuration, max(0, elapsed))
        return DateInterval(
            start: sessionStartedAt,
            end: sessionStartedAt.addingTimeInterval(activeElapsed)
        )
    }

    static func completedWorkoutInterval(
        sessionStartedAt: Date,
        recordedAt: Date
    ) -> DateInterval {
        DateInterval(start: sessionStartedAt, end: max(sessionStartedAt, recordedAt))
    }

    static func isMeasurementEligible(
        routineStartedAt: Date?,
        measurementTimestamp: Date
    ) -> Bool {
        guard let routineStartedAt else { return false }
        return routineStartedAt <= measurementTimestamp
    }
}

struct WorkoutLiveActivityWindow: Equatable {
    let current: ClosedRange<TimeInterval>
    let following: [ClosedRange<TimeInterval>]
}

struct WorkoutSessionState: Codable, Equatable {
    var activeStartUptime: TimeInterval?
    var countdownKind: WorkoutCountdownKind?
    var pausedElapsed: TimeInterval
    var routineStartedAt: Date?
    var startUTCOffsetSeconds: Int?
    var manualStepStartOffsets: [TimeInterval] = []
    /// Rest windows for this pass through source cycles. The execution ledger
    /// captures their actual intersections before navigation rebases the clock.
    var cycleRestWindows: [String: Range<TimeInterval>] = [:]
    /// Monotonic uptime of the last accepted sample boundary used to close
    /// active efforts when a stream silently stops or is interrupted.
    var lastAcceptedMeasurementUptime: TimeInterval?
    /// Session-acceptance baseline: samples at/before this uptime are rejected
    /// (pre-start, pre-resume, or duplicate boundary).
    var measurementAcceptanceFloorUptime: TimeInterval?

    init(
        activeStartUptime: TimeInterval? = nil,
        countdownKind: WorkoutCountdownKind? = nil,
        pausedElapsed: TimeInterval = 0,
        routineStartedAt: Date? = nil,
        startUTCOffsetSeconds: Int? = nil
    ) {
        self.activeStartUptime = activeStartUptime
        self.countdownKind = countdownKind
        self.pausedElapsed = pausedElapsed
        self.routineStartedAt = routineStartedAt
        self.startUTCOffsetSeconds = startUTCOffsetSeconds
    }

    mutating func markMeasurementAccepted(at uptime: TimeInterval) {
        guard uptime.isFinite else { return }
        lastAcceptedMeasurementUptime = max(lastAcceptedMeasurementUptime ?? uptime, uptime)
        measurementAcceptanceFloorUptime = max(measurementAcceptanceFloorUptime ?? uptime, uptime)
    }

    mutating func resetMeasurementAcceptance(after uptime: TimeInterval) {
        measurementAcceptanceFloorUptime = max(measurementAcceptanceFloorUptime ?? uptime, uptime)
        lastAcceptedMeasurementUptime = nil
    }

    /// The acceptance floor is stored in the continuous uptime domain
    /// (it is advanced with projected sample times), so eligibility is
    /// checked against the sample's projected continuous time.
    func isMeasurementEligible(sampleContinuous: TimeInterval) -> Bool {
        guard sampleContinuous.isFinite else { return false }
        if let floor = measurementAcceptanceFloorUptime {
            return sampleContinuous > floor
        }
        return true
    }

    /// The first manual barrier at or after the current anchor, bounded by
    /// completion. Shared by elapsed reads and the Live Activity range so a
    /// draining ring never needs a second clamping policy. Internal dynamic
    /// rest windows leave this manual/completion limit untouched.
    func elapsedLimit(planDuration: TimeInterval) -> TimeInterval {
        let boundary = manualStepStartOffsets.first { $0 >= pausedElapsed }
        return min(boundary ?? planDuration, planDuration)
    }

    func currentElapsed(planDuration: TimeInterval, at uptime: TimeInterval) -> TimeInterval {
        let activeElapsed = activeStartUptime.map { max(0, uptime - $0) } ?? 0
        // A manual step is a barrier, including after a long suspension or a
        // delayed UI update. Only explicit navigation rebases past it.
        return min(pausedElapsed + activeElapsed, elapsedLimit(planDuration: planDuration))
    }

    /// Stable monotonic live-activity window for the current and upcoming phases,
    /// anchored at `activeStartUptime - pausedElapsed` so pauses/resumes
    /// preserve fractions correctly.
    func liveActivityWindow(in timeline: WorkoutTimeline, at uptime: TimeInterval) -> WorkoutLiveActivityWindow? {
        guard let start = activeStartUptime else { return nil }
        let anchor = start - pausedElapsed
        let limit = elapsedLimit(planDuration: timeline.duration)
        func phase(at elapsed: TimeInterval) -> ClosedRange<TimeInterval>? {
            guard elapsed < limit,
                  let step = timeline.step(at: elapsed),
                  !step.requiresManualAdvance,
                  let offset = timeline.startOffset(for: step.id) else { return nil }
            let end = min(offset + step.duration, limit)
            let split = cycleRestWindows[step.id]?.lowerBound ?? (step.hasRestInterval ? offset + step.activeDuration : end)
            if elapsed < split { return offset...min(split, end) }
            return split...end
        }
        func uptimeRange(_ span: ClosedRange<TimeInterval>) -> ClosedRange<TimeInterval> {
            (anchor + span.lowerBound)...(anchor + span.upperBound)
        }
        var elapsed = currentElapsed(planDuration: timeline.duration, at: uptime)
        let current: ClosedRange<TimeInterval>
        if let countdownKind, uptime < start {
            current = (start - WorkoutSessionPolicy.countdownDuration(for: countdownKind))...start
        } else {
            guard let span = phase(at: elapsed) else { return nil }
            current = uptimeRange(span)
            elapsed = span.upperBound
        }
        var following: [ClosedRange<TimeInterval>] = []
        // Bound archived timer views while covering a typical repeater set and rest.
        while following.count < 15, let span = phase(at: elapsed), span.upperBound > elapsed {
            following.append(uptimeRange(span))
            elapsed = span.upperBound
        }
        return WorkoutLiveActivityWindow(current: current, following: following)
    }

    func countdownRemaining(at uptime: TimeInterval) -> Int {
        pendingCountdownRemaining(at: uptime)
    }

    private func pendingCountdownRemaining(at uptime: TimeInterval) -> Int {
        guard countdownKind != nil else { return 0 }
        return WorkoutSessionPolicy.countdownRemaining(
            startUptime: activeStartUptime,
            nowUptime: uptime
        )
    }

    mutating func transitionExpiredCountdown(at uptime: TimeInterval) {
        guard countdownKind != nil, pendingCountdownRemaining(at: uptime) == 0 else { return }
        countdownKind = nil
    }

    func canNavigate(planDuration: TimeInterval, at uptime: TimeInterval) -> Bool {
        routineStartedAt != nil
            && pendingCountdownRemaining(at: uptime) == 0
            && currentElapsed(planDuration: planDuration, at: uptime) < planDuration
    }

    mutating func toggleRunning(uptime: TimeInterval, now: Date? = nil, timeZone: TimeZone = .current) {
        if let activeStartUptime {
            if activeStartUptime > uptime {
                cancelCountdown(at: uptime)
                return
            }
            pausedElapsed = currentElapsed(planDuration: .greatestFiniteMagnitude, at: uptime)
            self.activeStartUptime = nil
            countdownKind = nil
            resetMeasurementAcceptance(after: uptime)
        } else {
            let isFirstStart = WorkoutSessionPolicy.isFirstStart(routineStartedAt: routineStartedAt)
            if isFirstStart {
                guard let now else { return }
                let startDate = WorkoutSessionPolicy.startDate(for: .initial, now: now)
                routineStartedAt = startDate
                startUTCOffsetSeconds = timeZone.secondsFromGMT(for: startDate)
                let start = WorkoutSessionPolicy.startUptime(for: .initial, at: uptime)
                activeStartUptime = start
                countdownKind = .initial
                measurementAcceptanceFloorUptime = start
            } else {
                activeStartUptime = uptime
                countdownKind = nil
                resetMeasurementAcceptance(after: uptime)
            }
        }
    }

    mutating func cancelCountdown(at uptime: TimeInterval) {
        guard countdownKind != nil, countdownRemaining(at: uptime) > 0 else { return }

        switch countdownKind {
        case .skip:
            activeStartUptime = nil
            countdownKind = nil
        case .initial, nil:
            activeStartUptime = nil
            routineStartedAt = nil
            startUTCOffsetSeconds = nil
            countdownKind = nil
        }
    }

    mutating func pauseForInterruption(at uptime: TimeInterval) {
        guard let activeStartUptime else {
            return
        }
        if activeStartUptime > uptime {
            cancelCountdown(at: uptime)
            return
        }

        pausedElapsed = currentElapsed(planDuration: .greatestFiniteMagnitude, at: uptime)
        self.activeStartUptime = nil
        countdownKind = nil
        resetMeasurementAcceptance(after: uptime)
    }

    mutating func seek(to targetElapsed: TimeInterval, planDuration: TimeInterval, at uptime: TimeInterval) {
        let target = min(max(0, targetElapsed), planDuration)
        let wasActive = activeStartUptime != nil
        countdownKind = nil
        pausedElapsed = target
        if wasActive {
            activeStartUptime = uptime
            resetMeasurementAcceptance(after: uptime)
        }
    }

    enum SkipDecision: Equatable {
        case seek(TimeInterval)
        case countdown(TimeInterval)
    }

    func skipDecision(timeline: WorkoutTimeline, planDuration: TimeInterval, at uptime: TimeInterval) -> SkipDecision? {
        guard canNavigate(planDuration: planDuration, at: uptime) else { return nil }
        let elapsed = currentElapsed(planDuration: planDuration, at: uptime)
        guard let target = timeline.skipTarget(from: elapsed) else { return nil }
        if target >= planDuration || timeline.step(at: target)?.phase == .rest
            || timeline.step(at: target)?.requiresManualAdvance == true {
            return .seek(target)
        }
        return .countdown(target)
    }

    mutating func skipCurrentStep(timeline: WorkoutTimeline, planDuration: TimeInterval, at uptime: TimeInterval) -> Bool {
        guard let decision = skipDecision(timeline: timeline, planDuration: planDuration, at: uptime) else { return false }
        switch decision {
        case .seek(let target):
            seek(to: target, planDuration: planDuration, at: uptime)
        case .countdown(let target):
            startSkipCountdown(to: target, at: uptime)
        }
        return true
    }

    mutating func startSkipCountdown(to targetElapsed: TimeInterval, at uptime: TimeInterval) {
        pausedElapsed = targetElapsed
        activeStartUptime = WorkoutSessionPolicy.startUptime(for: .skip, at: uptime)
        countdownKind = .skip
        measurementAcceptanceFloorUptime = activeStartUptime
    }
}

enum WorkoutStopwatchLifecycle {
    static func finalizeStopwatches(
        for stepID: String,
        at monotonicTime: TimeInterval,
        in stopwatches: inout [WorkoutActivitySegmentKey: WorkoutStopwatch]
    ) {
        for key in stopwatches.keys where key.stepID == stepID {
            finalizeStopwatch(for: key, at: monotonicTime, in: &stopwatches)
        }
    }

    static func finalizeStopwatch(
        for key: WorkoutActivitySegmentKey,
        at monotonicTime: TimeInterval,
        in stopwatches: inout [WorkoutActivitySegmentKey: WorkoutStopwatch]
    ) {
        guard var stopwatch = stopwatches[key], !stopwatch.isFinalized else { return }
        stopwatch.stop(at: monotonicTime)
        stopwatches[key] = stopwatch
    }

    static func finalizeAndSnapshotStopwatches(
        at monotonicTime: TimeInterval,
        in stopwatches: inout [WorkoutActivitySegmentKey: WorkoutStopwatch]
    ) -> [WorkoutActivitySegmentKey: TimeInterval] {
        for key in stopwatches.keys {
            finalizeStopwatch(for: key, at: monotonicTime, in: &stopwatches)
        }

        return stopwatches.reduce(into: [WorkoutActivitySegmentKey: TimeInterval]()) { result, entry in
            guard entry.value.hasStarted, let elapsed = entry.value.elapsed(at: monotonicTime) else { return }
            result[entry.key] = elapsed
        }
    }
}

enum WorkoutSessionAutomaticOverrun {
    static func correctedEndUptime(
        at now: TimeInterval,
        activeStartUptime: TimeInterval?,
        pausedElapsed: TimeInterval,
        elapsedLimit: TimeInterval,
        planDuration: TimeInterval,
        isAutomaticFinalize: Bool
    ) -> TimeInterval {
        guard isAutomaticFinalize, elapsedLimit == planDuration,
              let activeStartUptime else {
            return now
        }
        return min(now, activeStartUptime - pausedElapsed + planDuration)
    }
}
