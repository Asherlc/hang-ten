import Foundation
import Combine

struct PlanHoldAssignmentGroup: Identifiable {
    let id: String
    let sourceLabel: String
    let choices: [BoardTargetResolver.Choice]
}

extension TrainingPlan {
    /// Applies the small set of source-backed choices available for these plans.
    func configuredForSetup(reiWarmupID: String, hooperRound4Count: Int, hooperRound5Count: Int) -> TrainingPlan {
        guard id == "rei.hangboard-sample-workout" || id == "hoopers-beta.introductory-home-hangboard" else { return self }
        let selectedSteps = steps.filter { step in
            if id == "rei.hangboard-sample-workout",
               (step.id == "rei-warmup-wall" || step.id == "rei-warmup-board") {
                return step.id == reiWarmupID
            }
            if id == "hoopers-beta.introductory-home-hangboard",
               step.id.hasPrefix("hoopers-intro-round-4-set-4-") {
                return hooperRound4Count == 4
            }
            if id == "hoopers-beta.introductory-home-hangboard",
               step.id.hasPrefix("hoopers-intro-round-5-set-") {
                let parts = step.id.split(separator: "-")
                guard parts.count > 5, let set = Int(parts[5]) else { return false }
                return set <= hooperRound5Count
            }
            return true
        }
        let numberedSteps = selectedSteps.enumerated().map { index, step in step.withNumber(index + 1) }
        return TrainingPlan(id: id, title: title, subtitle: subtitle, level: level,
                            sourceLabel: sourceLabel, sourceURL: sourceURL, provenance: provenance,
                            boardID: boardID, steps: numberedSteps)
    }

    /// Distinct physical choices required by this plan on the given board.
    /// Repeated prescriptions share a row, including their left/right variants.
    func holdAssignmentGroups(on board: TrainingBoard) -> [PlanHoldAssignmentGroup] {
        guard provenance != .custom && boardID == nil else { return [] }
        var seen = Set<String>()
        return steps.flatMap(\.targets).compactMap { target in
            guard target.holdIDs.isEmpty else { return nil }
            let key = Self.assignmentKey(for: target)
            guard seen.insert(key).inserted else { return nil }
            let choices = BoardTargetResolver.choices(for: target, on: board)
            guard !choices.isEmpty else { return nil }
            let label = target.prescription?.label ?? target.feature?.label ?? target.kind?.label ?? "Hold"
            return PlanHoldAssignmentGroup(id: key, sourceLabel: label, choices: choices)
        }
    }

    /// Returns a runnable copy with selected physical IDs applied to step and segment targets.
    func prepared(on board: TrainingBoard, selections: [String: Int] = [:]) -> TrainingPlan {
        guard provenance != .custom && boardID == nil else { return self }
        var choicesByTarget: [HoldTarget: [BoardTargetResolver.Choice]] = [:]

        func selectedChoice(for target: HoldTarget) -> (index: Int, choice: BoardTargetResolver.Choice)? {
            let choices = choicesByTarget[target] ?? BoardTargetResolver.choices(for: target, on: board)
            choicesByTarget[target] = choices
            guard !choices.isEmpty else { return nil }
            let key = Self.assignmentKey(for: target)
            let index = min(max(selections[key] ?? 0, 0), choices.count - 1)
            return (index, choices[index])
        }

        func preparedTarget(_ target: HoldTarget) -> HoldTarget {
            guard target.holdIDs.isEmpty else { return target }
            guard let selected = selectedChoice(for: target) else { return target }
            let ids = selected.choice.holdIDs
            guard !ids.isEmpty else { return target }
            var prepared = HoldTarget.ids(ids)
            prepared.prescription = target.prescription
            return prepared
        }

        let runnableSteps = steps.filter { $0.duration > 0 }.enumerated().map { index, step in
            let selectedCues = step.targets.compactMap { target -> String? in
                guard let selected = selectedChoice(for: target) else { return nil }
                return (selected.choice.isSubstitution || selected.index > 0) ? "Using \(selected.choice.label)" : nil
            }
            let uniqueCues = selectedCues.reduce(into: [String]()) { cues, cue in
                if !cues.contains(cue) { cues.append(cue) }
            }
            let accessory = (uniqueCues + [step.accessory]).filter { !$0.isEmpty }.joined(separator: " · ")
            return WorkoutStep(
                id: step.id, number: index + 1, title: step.title, instruction: step.instruction,
                accessory: accessory, duration: step.duration, phase: step.phase,
                targets: step.targets.map(preparedTarget),
                segments: step.segments.map { segment in
                    WorkoutSegment(kind: segment.kind, targets: segment.targets.map(preparedTarget),
                                   timing: segment.timing, duration: segment.duration)
                },
                gripType: step.gripType, fingerConfiguration: step.fingerConfiguration,
                timedWorkDuration: step.timedWorkDuration
            )
        }
        return TrainingPlan(id: id, title: title, subtitle: subtitle, level: level,
                            sourceLabel: sourceLabel, sourceURL: sourceURL, provenance: provenance,
                            boardID: boardID, steps: runnableSteps)
    }

    private static func assignmentKey(for target: HoldTarget) -> String {
        if let label = target.prescription?.label { return "prescription:\(label)" }
        if let feature = target.feature { return "feature:\(feature.rawValue)" }
        return "kind:\(target.kind?.rawValue ?? "unknown")"
    }
}

@MainActor
final class AppStore: ObservableObject {
    private static let healthAuthorizationRequestedKey = "HangTen.healthAuthorizationRequested.v1"
    private static let favoritePlanIDsKey = "favoritePlanIDs"

    @Published var selectedBoard: TrainingBoard = BoardCatalog.defaultBoard
    @Published private(set) var workoutHistory: WorkoutHistorySnapshot
    @Published var lastSessionTitle: String?
    @Published private(set) var sessionHistory: [WorkoutSessionRecord]
    @Published private(set) var sessionPersistenceError: String?
    @Published private(set) var customPlans: [TrainingPlan]
    @Published private(set) var customRoutinePersistenceError: String?
    @Published private(set) var favoritePlanIDs: Set<String>
    @Published private(set) var healthAuthorizationState: HealthAuthorizationState
    @Published private(set) var healthAuthorizationError: String?
    @Published private(set) var hasRequestedHealthAuthorization: Bool

    private let defaults: UserDefaults
    private let healthKitService: any WorkoutHealthStore
    private let workoutHistoryService: WorkoutHistoryService
    private let motherboardBluetoothService: MotherboardBluetoothService
    private let motherboardSettingsStore: MotherboardSettingsStore
    private let workoutSessionStore: WorkoutSessionStoring
    private let customRoutineStore: CustomRoutineStoring
    private let telemetry: TelemetryDependencies
    private var customDefinitions: [CustomRoutineDefinition]
    private var preservesCompletionError = false
    private var healthAuthorizationErrorKind: HealthErrorKind?

    init(
        healthKitService: any WorkoutHealthStore = HealthKitService(),
        motherboardBluetoothService: MotherboardBluetoothService? = nil,
        motherboardSettingsStore: MotherboardSettingsStore? = nil,
        workoutSessionStore: WorkoutSessionStoring? = nil,
        workoutHistoryStore: (any WorkoutHistoryPersistence)? = nil,
        customRoutineStore: CustomRoutineStoring? = nil,
        defaults: UserDefaults = .standard,
        telemetry: TelemetryDependencies = .noOp()
    ) {
        self.defaults = defaults
        self.healthKitService = healthKitService
        self.motherboardBluetoothService = motherboardBluetoothService ?? MotherboardBluetoothService(
            transport: CoreBluetoothMotherboardTransport()
        )
        self.motherboardSettingsStore = motherboardSettingsStore ?? MotherboardSettingsStore(
            defaults: defaults
        )
        self.telemetry = telemetry

        let resolvedCustomRoutineStore = customRoutineStore ?? CustomRoutineStore(defaults: defaults)
        self.customRoutineStore = resolvedCustomRoutineStore
        customDefinitions = resolvedCustomRoutineStore.routines
        customPlans = []
        customRoutinePersistenceError = resolvedCustomRoutineStore.persistenceError

        let resolvedSessionStore = workoutSessionStore ?? WorkoutSessionStore(defaults: defaults)
        self.workoutSessionStore = resolvedSessionStore
        let loadedSessions = resolvedSessionStore.sessions
        sessionHistory = loadedSessions
        sessionPersistenceError = resolvedSessionStore.persistenceError

        favoritePlanIDs = Set(defaults.stringArray(forKey: Self.favoritePlanIDsKey) ?? [])
        let hasRequestedHealthAuthorization = defaults.bool(
            forKey: Self.healthAuthorizationRequestedKey
        )
        self.hasRequestedHealthAuthorization = hasRequestedHealthAuthorization
        healthAuthorizationState = healthKitService.authorizationState
        workoutHistoryService = WorkoutHistoryService(
            healthStore: healthKitService,
            persistence: workoutHistoryStore ?? LocalWorkoutHistoryStore(defaults: defaults),
            healthKitSyncEnabled: hasRequestedHealthAuthorization
        )
        workoutHistory = workoutHistoryService.snapshot
        lastSessionTitle = workoutHistory.latestSessionTitle ?? loadedSessions.first?.planTitle

        resolvedSessionStore.load { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.sessionHistory = self.workoutSessionStore.sessions
                if self.lastSessionTitle == nil {
                    self.lastSessionTitle = self.sessionHistory.first?.planTitle
                }
                self.recordSessionPersistence(result)
            }
        }
        reloadCustomRoutines()
    }

    deinit {}

    convenience init(
        healthKitService: any HealthWorkoutSaving,
        workoutSessionStore: WorkoutSessionStoring? = nil,
        defaults: UserDefaults = .standard
    ) {
        self.init(
            healthKitService: HealthWorkoutStoreAdapter(healthKitService),
            workoutSessionStore: workoutSessionStore,
            defaults: defaults
        )
    }

    convenience init(
        healthKitService: any HealthWorkoutSaving,
        workoutHistoryStore: any WorkoutHistoryPersistence,
        defaults: UserDefaults = .standard
    ) {
        self.init(
            healthKitService: HealthWorkoutStoreAdapter(healthKitService),
            workoutHistoryStore: workoutHistoryStore,
            defaults: defaults
        )
    }

    convenience init(
        healthKitService: any HealthWorkoutSaving,
        userDefaults: UserDefaults
    ) {
        self.init(
            healthKitService: HealthWorkoutStoreAdapter(healthKitService),
            defaults: userDefaults
        )
    }

    convenience init(
        healthKitService: any HealthWorkoutSaving,
        workoutSessionStore: any WorkoutSessionStoring,
        userDefaults: UserDefaults
    ) {
        self.init(
            healthKitService: HealthWorkoutStoreAdapter(healthKitService),
            workoutSessionStore: workoutSessionStore,
            defaults: userDefaults
        )
    }

    convenience init(userDefaults: UserDefaults) {
        self.init(defaults: userDefaults)
    }

    /// The dashboard count follows Apple Health after the user has connected it.
    /// Before then, either local history representation can provide the count.
    var sessionsCompleted: Int {
        if hasRequestedHealthAuthorization {
            return workoutHistory.sessionCount
        }
        return max(workoutHistory.sessionCount, sessionHistory.count)
    }

    var shouldShowConnectAppleHealth: Bool {
        healthAuthorizationState == .notDetermined
    }

    var plans: [TrainingPlan] {
        (PlanCatalog.all + customPlans).filter { plan in
            isCompatible(plan, with: selectedBoard)
        }
    }

    func metadata(for plan: TrainingPlan) -> PlanMetadata {
        if let definition = customDefinition(for: plan.id) {
            return customMetadata(for: definition)
        }
        guard let metadata = PlanCatalog.metadata(for: plan.id) else {
            preconditionFailure("Missing metadata for plan \(plan.id)")
        }
        return metadata
    }

    func isCustom(_ plan: TrainingPlan) -> Bool {
        customDefinition(for: plan.id) != nil
    }

    func selectBoard(_ board: TrainingBoard) {
        selectedBoard = board
        guard let family = telemetryBoardFamily(for: board) else { return }
        telemetry.tracking.track(.boardSelected(family: family))
    }

    func customDefinition(for id: String) -> CustomRoutineDefinition? {
        customDefinitions.first { $0.id == id }
    }

    func saveCustomRoutine(_ definition: CustomRoutineDefinition) throws {
        do {
            try customRoutineStore.save(definition)
            reloadCustomRoutines()
            telemetry.tracking.track(.customRoutineSaved)
        } catch {
            customRoutinePersistenceError = error.localizedDescription
            telemetry.diagnostics.record(
                .init(category: .persistence, operation: .save, error: error)
            )
            throw error
        }
    }

    func deleteCustomRoutine(id: String) throws {
        do {
            try customRoutineStore.delete(id: id)
            reloadCustomRoutines()
        } catch {
            customRoutinePersistenceError = error.localizedDescription
            throw error
        }
    }

    func duplicateRoutine(_ plan: TrainingPlan) throws -> CustomRoutineDefinition {
        let metadata = metadata(for: plan)
        let normalizedSteps = try plan.steps.filter { $0.duration > 0 }.flatMap(WorkoutStepNormalizer.expand)
        let normalizedPlan = TrainingPlan(
            id: plan.id,
            title: plan.title,
            subtitle: plan.subtitle,
            level: plan.level,
            sourceLabel: plan.sourceLabel,
            sourceURL: plan.sourceURL,
            provenance: plan.provenance,
            boardID: plan.boardID,
            steps: normalizedSteps
        )
        return try CustomRoutineStore.definition(
            from: normalizedPlan,
            metadata: metadata,
            id: "custom.\(UUID().uuidString)"
        )
    }

    var favoritePlans: [TrainingPlan] {
        plans.filter { favoritePlanIDs.contains($0.id) }
    }

    func isFavorite(_ plan: TrainingPlan) -> Bool {
        favoritePlanIDs.contains(plan.id)
    }

    func toggleFavorite(_ plan: TrainingPlan) {
        if favoritePlanIDs.contains(plan.id) {
            favoritePlanIDs.remove(plan.id)
        } else {
            favoritePlanIDs.insert(plan.id)
        }
        defaults.set(favoritePlanIDs.sorted(), forKey: Self.favoritePlanIDsKey)
    }

    var featuredPlan: TrainingPlan? {
        #if DEBUG
        if let reviewPlanID = ProcessInfo.processInfo.environment["HANGTEN_REVIEW_PLAN_ID"],
           let reviewPlan = plans.first(where: { $0.id == reviewPlanID }) {
            return reviewPlan
        }
        #endif
        return plans.first
    }

    func board(for plan: TrainingPlan) -> TrainingBoard {
        BoardCatalog.board(for: plan.boardID ?? selectedBoard.id)
    }

    func holdIDs(for step: WorkoutStep, on board: TrainingBoard) -> Set<String> {
        let ids = step.targets.flatMap { BoardTargetResolver.resolveHoldIDs(for: $0, on: board) }
        return Set(ids)
    }

    func usesFallbackMapping(_ plan: TrainingPlan, on board: TrainingBoard) -> Bool {
        plan.steps.flatMap(\.targets).contains { target in
            guard let feature = target.feature,
                  !target.fallbackFeatures.isEmpty else { return false }
            let hasExactMatch = board.holds.contains { $0.features?.contains(feature) == true }
            return !hasExactMatch && !BoardTargetResolver.resolveHoldIDs(for: target, on: board).isEmpty
        }
    }

    private func isCompatible(_ plan: TrainingPlan, with board: TrainingBoard) -> Bool {
        guard plan.boardID == nil || plan.boardID == board.id else { return false }

        return plan.steps
            .flatMap(\.targets)
            .allSatisfy { !BoardTargetResolver.choices(for: $0, on: board).isEmpty }
    }

    private func reloadCustomRoutines() {
        let definitions = customRoutineStore.routines
        var plans: [TrainingPlan] = []
        var resolvedDefinitions: [CustomRoutineDefinition] = []
        var resolutionError: String?

        for definition in definitions {
            guard CustomRoutineValidator.idIssues(for: definition.id).isEmpty else {
                resolutionError = "Some custom routines could not be loaded."
                continue
            }
            do {
                plans.append(try customRoutineStore.plan(for: definition))
                resolvedDefinitions.append(definition)
            } catch {
                resolutionError = error.localizedDescription
            }
        }

        customDefinitions = resolvedDefinitions
        customPlans = plans
        customRoutinePersistenceError = customRoutineStore.persistenceError ?? resolutionError
    }

    private func customMetadata(for definition: CustomRoutineDefinition) -> PlanMetadata {
        CustomRoutineStore.metadata(for: definition)
    }

    func markSessionComplete(
        _ plan: TrainingPlan,
        board: TrainingBoard,
        stopwatchDurations: [WorkoutActivitySegmentKey: TimeInterval],
        startDate: Date,
        endDate: Date,
        session: WorkoutSessionRecord? = nil
    ) {
        if let session {
            workoutSessionStore.append(session) { [weak self] result in
                Task { @MainActor [weak self] in
                    self?.recordSessionPersistence(result)
                }
            }
        }
        sessionHistory = workoutSessionStore.sessions
        lastSessionTitle = plan.title
        setHealthAuthorizationError(nil, kind: nil)
        preservesCompletionError = false

        let recordingErrorMessage: String?
        let activityContext: PendingWorkoutActivityContext?
        do {
            let activityMetadata = try WorkoutActivityRecorder().metadata(
                for: plan,
                on: board,
                stopwatchDurations: stopwatchDurations,
                stepMeasurements: session?.steps ?? []
            )
            if hasRequestedHealthAuthorization {
                activityContext = PendingWorkoutActivityContext(
                    boardID: board.id,
                    boardName: board.name,
                    activityMetadata: activityMetadata
                )
            } else {
                activityContext = nil
            }
            recordingErrorMessage = nil
        } catch {
            activityContext = nil
            recordingErrorMessage = "Session logged in Hang Ten, but \(error.localizedDescription)"
            setHealthAuthorizationError(recordingErrorMessage, kind: .recording)
        }

        if hasRequestedHealthAuthorization {
            workoutHistory = WorkoutHistorySnapshot(
                entries: workoutHistory.entries,
                source: .syncing
            )
        }
        workoutHistoryService.recordCompletion(
            planTitle: plan.title,
            startDate: startDate,
            endDate: endDate,
            activityContext: activityContext,
            shouldUploadToHealthKit: recordingErrorMessage == nil
        ) { [weak self] in
            self?.publishWorkoutHistory(
                errorContext: .completion,
                recordingErrorMessage: recordingErrorMessage
            )
        }
    }

    func markSessionComplete(
        _ plan: TrainingPlan,
        startDate: Date,
        endDate: Date,
        session: WorkoutSessionRecord? = nil
    ) {
        markSessionComplete(
            plan,
            board: selectedBoard,
            stopwatchDurations: [:],
            startDate: startDate,
            endDate: endDate,
            session: session
        )
    }

    func refreshHealthAuthorization() {
        healthAuthorizationState = healthKitService.authorizationState
        reconcileAuthorizedHealthKitStateIfNeeded()
        refreshWorkoutHistory()
    }

    private func reconcileAuthorizedHealthKitStateIfNeeded() {
        guard healthAuthorizationState == .authorized,
              !hasRequestedHealthAuthorization else { return }
        hasRequestedHealthAuthorization = true
        defaults.set(true, forKey: Self.healthAuthorizationRequestedKey)
        workoutHistoryService.enableHealthKitSync()
    }

    func refreshWorkoutHistory() {
        if healthAuthorizationErrorKind == .completionSync {
            preservesCompletionError = false
        }
        if hasRequestedHealthAuthorization {
            workoutHistory = WorkoutHistorySnapshot(
                entries: workoutHistory.entries,
                source: .syncing
            )
        }
        workoutHistoryService.refresh { [weak self] in
            self?.publishWorkoutHistory(errorContext: .refresh, recordingErrorMessage: nil)
        }
    }

    func flushSessionPersistence(completion: (() -> Void)? = nil) {
        workoutSessionStore.flush { [weak self] result in
            Task { @MainActor [weak self] in
                self?.recordSessionPersistence(result)
                completion?()
            }
        }
    }

    func flushSessionPersistenceSynchronously() {
        workoutSessionStore.flush()
        let result: Result<Void, Error>
        if let persistenceError = workoutSessionStore.persistenceError {
            result = .failure(SessionPersistenceFailure(message: persistenceError))
        } else {
            result = .success(())
        }
        recordSessionPersistence(result)
    }

    func requestHealthAuthorization() {
        setHealthAuthorizationError(nil, kind: nil)
        preservesCompletionError = false
        hasRequestedHealthAuthorization = true
        defaults.set(true, forKey: Self.healthAuthorizationRequestedKey)
        workoutHistoryService.enableHealthKitSync()
        telemetry.replay.stop()
        healthKitService.requestAuthorization { [weak self] state, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.healthAuthorizationState = state
                self.setHealthAuthorizationError(
                    error?.localizedDescription,
                    kind: error == nil ? nil : .authorization
                )
                if let outcome = self.telemetryHealthAuthorizationOutcome(state: state, error: error) {
                    self.telemetry.tracking.track(.healthAuthorizationFinished(outcome: outcome))
                }
                self.refreshWorkoutHistory()
                self.telemetry.replay.start()
            }
        }
    }

    private func publishWorkoutHistory(
        errorContext: HistoryErrorContext,
        recordingErrorMessage: String?
    ) {
        let state = workoutHistoryService.state
        workoutHistory = state.snapshot
        if workoutHistory.source == .healthKit || workoutHistory.latestSessionTitle != nil {
            lastSessionTitle = workoutHistory.latestSessionTitle
        }
        guard state.lastError != nil else {
            setHealthAuthorizationError(
                recordingErrorMessage,
                kind: recordingErrorMessage == nil ? nil : .recording
            )
            preservesCompletionError = recordingErrorMessage != nil
            return
        }
        guard recordingErrorMessage == nil else {
            setHealthAuthorizationError(recordingErrorMessage, kind: .recording)
            preservesCompletionError = true
            return
        }
        switch errorContext {
        case .completion:
            setHealthAuthorizationError(Self.completionSyncError, kind: .completionSync)
            preservesCompletionError = true
        case .refresh:
            guard !preservesCompletionError else { return }
            setHealthAuthorizationError(Self.historySyncError, kind: .historySync)
        }
    }

    private func recordSessionPersistence(_ result: Result<Void, Error>) {
        switch result {
        case .success:
            sessionPersistenceError = nil
        case .failure(let error):
            sessionPersistenceError = "Session history could not be saved: \(error.localizedDescription)"
        }
    }

    private func setHealthAuthorizationError(_ message: String?, kind: HealthErrorKind?) {
        healthAuthorizationError = message
        healthAuthorizationErrorKind = kind
    }

    private func telemetryBoardFamily(
        for board: TrainingBoard
    ) -> HangTenTelemetryEvent.BoardFamily? {
        let normalizedBoardID = board.id.replacingOccurrences(of: "-", with: "_")

        if normalizedBoardID.hasSuffix(HangTenTelemetryEvent.BoardFamily.compactII.rawValue) {
            return .compactII
        }
        if normalizedBoardID.hasSuffix(
            HangTenTelemetryEvent.BoardFamily.rockProdigyTrainingCenter.rawValue
        ) {
            return .rockProdigyTrainingCenter
        }
        return nil
    }

    private func telemetryHealthAuthorizationOutcome(
        state: HealthAuthorizationState,
        error: Error?
    ) -> HangTenTelemetryEvent.HealthAuthorizationOutcome? {
        guard state != .notDetermined else {
            return nil
        }

        if error != nil {
            return .error
        }

        switch state {
        case .authorized:
            return .granted
        case .denied:
            return .denied
        case .unavailable:
            return .unavailable
        case .notDetermined:
            return nil
        }
    }

    private static let completionSyncError = "Session was saved locally and will retry Apple Health sync."
    private static let historySyncError = "Apple Health history could not sync. Local history remains available."

    private enum HistoryErrorContext {
        case completion
        case refresh
    }

    private enum HealthErrorKind {
        case recording
        case completionSync
        case historySync
        case authorization
    }

    private struct SessionPersistenceFailure: LocalizedError {
        let message: String

        var errorDescription: String? { message }
    }
}

private final class HealthWorkoutStoreAdapter: WorkoutHealthStore {
    private let savingService: any HealthWorkoutSaving

    init(_ savingService: any HealthWorkoutSaving) {
        self.savingService = savingService
    }

    deinit {}

    var isHealthDataAvailable: Bool {
        savingService.authorizationState != .unavailable
    }

    var authorizationState: HealthAuthorizationState {
        savingService.authorizationState
    }

    func requestAuthorization(
        completion: @escaping (HealthAuthorizationState, Error?) -> Void
    ) {
        savingService.requestAuthorization(completion: completion)
    }

    func fetchHangTenWorkouts(
        completion: @escaping (Result<[HealthWorkoutRecord], Error>) -> Void
    ) {
        completion(.failure(HealthWorkoutReadError.readNotSupported))
    }

    func saveCompletedWorkout(
        id: UUID,
        title: String,
        startDate: Date,
        endDate: Date,
        completion: @escaping (Result<UUID, Error>) -> Void
    ) {
        savingService.saveCompletedWorkout(
            title: title,
            startDate: startDate,
            endDate: endDate,
            boardID: "",
            boardName: "",
            activitySegments: [],
            activityMeasurements: nil
        ) { error in
            if let error {
                completion(.failure(error))
            } else {
                completion(.success(id))
            }
        }
    }

    func saveCompletedWorkout(
        id: UUID,
        title: String,
        startDate: Date,
        endDate: Date,
        boardID: String,
        boardName: String,
        activitySegments: [RecordedActivitySegment],
        activityMeasurements: [RecordedActivityStepMeasurement]?,
        completion: @escaping (Result<UUID, Error>) -> Void
    ) {
        savingService.saveCompletedWorkout(
            title: title,
            startDate: startDate,
            endDate: endDate,
            boardID: boardID,
            boardName: boardName,
            activitySegments: activitySegments,
            activityMeasurements: activityMeasurements
        ) { error in
            if let error {
                completion(.failure(error))
            } else {
                completion(.success(id))
            }
        }
    }
}
