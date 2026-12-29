import Foundation
import Combine

@MainActor
final class AppStore: ObservableObject {
    private static let healthAuthorizationRequestedKey = "HangTen.healthAuthorizationRequested.v1"
    private static let selectedBoardIDKey = "HangTen.selectedBoardID.v1"
    private static let favoritePlanIDsKey = "favoritePlanIDs"
    private static let favoriteBoardIDsKey = "favoriteBoardIDs"
    private static let planHoldSelectionsKey = "HangTen.planHoldSelections.v1"
    private static let trainingEdgeDepthsKey = "HangTen.maxHangsDepths.v1"

    private struct RememberedHoldSubstitution: Codable {
        let requestID: PlanHoldSubstitutionRequest.ID
        let optionID: String
        let target: WorkoutSegmentTarget
    }

    private struct RememberedTrainingEdgeDepth: Codable {
        let planID: String
        let boardID: String
        let revisionID: String
        let depth: Double
    }

    @Published private(set) var selectedBoard: BoardRevision
    @Published private(set) var workoutHistory: WorkoutHistorySnapshot
    @Published var lastSessionTitle: String?
    @Published private(set) var sessionHistory: [WorkoutSessionRecord]
    @Published private(set) var sessionPersistenceError: String?
    @Published private(set) var customPlans: [TrainingPlan]
    @Published private(set) var customRoutinePersistenceError: String?
    @Published private(set) var favoritePlanIDs: Set<String>
    @Published private(set) var favoriteBoardIDs: Set<String>
    @Published private(set) var healthAuthorizationState: HealthAuthorizationState
    @Published private(set) var healthAuthorizationError: String?
    @Published private(set) var hasRequestedHealthAuthorization: Bool

    private let defaults: UserDefaults
    private let healthKitService: any WorkoutHealthStore
    private let workoutHistoryService: WorkoutHistoryService
    private let workoutSessionStore: WorkoutSessionStoring
    private let customRoutineStore: CustomRoutineStoring
    private let workoutAccessStore: WorkoutAccessStore
    private let telemetry: TelemetryDependencies
    let purchaseManager: PurchaseManager
    let dofekConnection: DofekConnection
    private var customDefinitions: [CustomRoutineDefinition]
    private var preservesCompletionError = false
    private var healthAuthorizationErrorKind: HealthErrorKind?

    init(
        healthKitService: any WorkoutHealthStore = HealthKitService(),
        workoutSessionStore: WorkoutSessionStoring? = nil,
        workoutHistoryStore: (any WorkoutHistoryPersistence)? = nil,
        customRoutineStore: CustomRoutineStoring? = nil,
        defaults: UserDefaults = .standard,
        workoutAccessStore: WorkoutAccessStore? = nil,
        purchaseManager: PurchaseManager? = nil,
        dofekConnection: DofekConnection? = nil,
        telemetry: TelemetryDependencies = .noOp()
    ) {
        self.defaults = defaults
        CustomRoutineStore.removeLegacyPersistence(from: defaults)
        self.workoutAccessStore = workoutAccessStore ?? WorkoutAccessStore(defaults: defaults)
        self.purchaseManager = purchaseManager ?? PurchaseManager()
        self.dofekConnection = dofekConnection ?? DofekConnection(configuration: DofekConfiguration(clientID: "", callbackHost: ""), defaults: defaults)
        let persistedBoardID = defaults.string(forKey: Self.selectedBoardIDKey)
        selectedBoard = BoardCatalog.all.first { $0.id == persistedBoardID }
            ?? BoardCatalog.defaultBoard
        #if DEBUG
        if let reviewBoardID = ProcessInfo.processInfo.environment["HANGTEN_REVIEW_BOARD_ID"],
           let reviewBoard = BoardCatalog.all.first(where: { $0.id == reviewBoardID }) {
            selectedBoard = reviewBoard
        }
        #endif
        self.healthKitService = healthKitService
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
        favoriteBoardIDs = Set(defaults.stringArray(forKey: Self.favoriteBoardIDsKey) ?? [])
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

    var workoutLaunchDecision: WorkoutLaunchDecision {
        workoutAccessStore.launchDecision(
            hasLifetimeEntitlement: purchaseManager.hasLifetimeEntitlement
        )
    }

    func recordSavedWorkoutAccess(id: UUID = UUID()) {
        workoutAccessStore.recordSavedFreeWorkout(
            id: id,
            hasLifetimeEntitlement: purchaseManager.hasLifetimeEntitlement
        )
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

    var mostRecentSavedLoadAdjustmentKGF: Double {
        sessionHistory.max { lhs, rhs in
            lhs.recordedAt < rhs.recordedAt
        }?.loadAdjustmentKGF ?? 0
    }

    var mostRecentSavedLoadAdjustmentDisplayUnit: WorkoutLoadAdjustmentDisplayUnit {
        sessionHistory.max { lhs, rhs in
            lhs.recordedAt < rhs.recordedAt
        }?.loadAdjustmentDisplayUnit ?? .kilograms
    }

    var plans: [TrainingPlan] {
        (PlanCatalog.all + customPlans).filter { plan in
            plan.boardID == nil || plan.boardID == selectedBoard.id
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

    func selectBoard(_ board: BoardRevision) {
        selectedBoard = board
        defaults.set(board.id, forKey: Self.selectedBoardIDKey)
        guard let family = telemetryBoardFamily(for: board) else { return }
        telemetry.tracking.track(.boardSelected(family: family))
    }

    func rememberedHoldSubstitutions(
        for prepared: PlanHoldSubstitutions.PreparedRequests
    ) -> [PlanHoldSubstitutionRequest.ID: String] {
        let records = loadRememberedHoldSubstitutions()
        var selections: [PlanHoldSubstitutionRequest.ID: String] = [:]
        for request in prepared.requests {
            if let record = records.last(where: { record in
                record.requestID == request.id && request.options.contains {
                    $0.id == record.optionID && $0.target == record.target
                }
            }) {
                selections[request.id] = record.optionID
                continue
            }
            let legacyRecords = records.filter {
                !$0.optionID.hasPrefix("hold:")
                    && PlanHoldSubstitutions.currentRequestID(for: $0.requestID, in: prepared) == request.id
            }
            let restored = legacyRecords.map { record in
                PlanHoldSubstitutions.legacyOptionID(record.optionID, target: record.target,
                    requestID: record.requestID, in: prepared)
            }
            // Previously independent hand choices may disagree. Ask once
            // again if any old choice cannot migrate; dropping it could hide
            // a conflict with the old choices that still fit this board.
            guard restored.allSatisfy({ $0 != nil }) else { continue }
            let legacyOptions = Set(restored.compactMap { $0 })
            if legacyOptions.count == 1 { selections[request.id] = legacyOptions.first }
        }
        return selections
    }

    /// Replaces only the current requests so clearing a choice is remembered
    /// while choices for another board, plan, or prescription remain available.
    func rememberHoldSubstitutions(
        _ selections: [PlanHoldSubstitutionRequest.ID: String],
        for prepared: PlanHoldSubstitutions.PreparedRequests
    ) {
        let requestIDs = Set(prepared.requests.map(\.id))
        var records = loadRememberedHoldSubstitutions().filter {
            guard let id = PlanHoldSubstitutions.currentRequestID(for: $0.requestID, in: prepared) else { return true }
            return !requestIDs.contains(id)
        }
        for request in prepared.requests {
            guard let optionID = selections[request.id],
                  let option = request.options.first(where: { $0.id == optionID }) else { continue }
            records.append(RememberedHoldSubstitution(requestID: request.id, optionID: option.id,
                                                      target: option.target))
        }
        guard let data = try? JSONEncoder().encode(records) else { return }
        defaults.set(data, forKey: Self.planHoldSelectionsKey)
    }

    private func loadRememberedHoldSubstitutions() -> [RememberedHoldSubstitution] {
        guard let data = defaults.data(forKey: Self.planHoldSelectionsKey) else { return [] }
        return (try? JSONDecoder().decode([RememberedHoldSubstitution].self, from: data)) ?? []
    }

    func rememberedTrainingEdgeDepth(
        for plan: TrainingPlan, on board: BoardRevision, availableDepths: [Double]
    ) -> Double? {
        loadRememberedTrainingEdgeDepths().last {
            $0.planID == plan.id && $0.boardID == board.id && $0.revisionID == board.revisionID
                && $0.depth.isFinite && availableDepths.contains($0.depth)
        }?.depth
    }

    func rememberTrainingEdgeDepth(
        _ depth: Double?, for plan: TrainingPlan, on board: BoardRevision, availableDepths: [Double]
    ) {
        if let depth {
            guard depth.isFinite, availableDepths.contains(depth) else { return }
        }
        var records = loadRememberedTrainingEdgeDepths().filter {
            $0.planID != plan.id || $0.boardID != board.id || $0.revisionID != board.revisionID
        }
        if let depth {
            records.append(RememberedTrainingEdgeDepth(planID: plan.id, boardID: board.id,
                                                       revisionID: board.revisionID, depth: depth))
        }
        guard let data = try? JSONEncoder().encode(records) else { return }
        defaults.set(data, forKey: Self.trainingEdgeDepthsKey)
    }

    private func loadRememberedTrainingEdgeDepths() -> [RememberedTrainingEdgeDepth] {
        guard let data = defaults.data(forKey: Self.trainingEdgeDepthsKey) else { return [] }
        return (try? JSONDecoder().decode([RememberedTrainingEdgeDepth].self, from: data)) ?? []
    }

    func submitUserReport(_ report: HangTenUserReport) {
        guard !report.message.isEmpty else { return }
        telemetry.userReports.submit(report)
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
        if let definition = customDefinition(for: plan.id) {
            _ = try customRoutineStore.plan(for: definition)
            return CustomRoutineDraft(duplicate: definition).definition()
        }
        let metadata = metadata(for: plan)
        let normalizedSteps = try plan.steps.flatMap(WorkoutStepNormalizer.expand).map { step in
            guard plan.id == "rei.hangboard-sample-workout",
                  step.id.hasPrefix("rei-sample-4-rep-"), step.phase == .hang,
                  step.segments.contains(where: { $0.kind == .work && $0.target == .selfSelected }) else {
                return step
            }
            return WorkoutStep(
                id: step.id, number: step.number, title: step.title,
                instruction: step.instruction, accessory: step.accessory,
                duration: step.duration, phase: .conditioning
            )
        }
        let normalizedPlan = TrainingPlan(
            id: plan.id,
            title: plan.title,
            subtitle: plan.subtitle,
            level: plan.level,
            sourceLabel: plan.sourceLabel,
            sourceURL: plan.sourceURL,
            provenance: plan.provenance,
            boardID: plan.boardID,
            steps: normalizedSteps,
            stepRepeats: plan.stepRepeats
        )
        let id = "custom.\(UUID().uuidString)"
        if ["device.zlagboard-sixty-sixty", "rei.hangboard-sample-workout"].contains(plan.id) {
            return CustomRoutineStore.editableDefinition(from: normalizedPlan, metadata: metadata, id: id)
        }
        return try CustomRoutineStore.definition(from: normalizedPlan, metadata: metadata, id: id)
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

    func isFavorite(_ board: BoardRevision) -> Bool {
        favoriteBoardIDs.contains(board.id)
    }

    func toggleFavorite(_ board: BoardRevision) {
        if favoriteBoardIDs.contains(board.id) {
            favoriteBoardIDs.remove(board.id)
        } else {
            favoriteBoardIDs.insert(board.id)
        }
        defaults.set(favoriteBoardIDs.sorted(), forKey: Self.favoriteBoardIDsKey)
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

    func board(for plan: TrainingPlan) -> BoardRevision {
        BoardCatalog.board(for: plan.boardID ?? selectedBoard.id)
    }

    func contactIDs(for step: WorkoutStep, on board: BoardRevision) -> Set<String> {
        let candidates = handResolutionCandidates(for: step, on: board)
        return Set(candidates.flatMap { candidate in
            let tasks = candidate.segments.lazy.compactMap { $0.target?.planTasks }.first
            let firstHand = tasks?.first?.first
            if tasks?.first?.count == 1, firstHand?.side == nil {
                // Plan previews have no athlete-selected side yet. Show the
                // hold that either hand could use for an unsided one-arm task.
                return [WorkoutSide.left, .right].flatMap { side in
                    WorkoutHighlightResolver.contactIDs(
                        for: candidate,
                        on: board,
                        selectedHandSide: side
                    )
                }
            }
            return WorkoutHighlightResolver.contactIDs(for: candidate, on: board)
        })
    }

    func isIncompatible(_ plan: TrainingPlan, on board: BoardRevision) -> Bool {
        plan.steps.contains { step in
            if WorkoutSessionHandResolver.stepNeedsHandResolution(
                step,
                boardIsOneHanded: board.isOneHanded
            ) {
                // Alternate / left / right need both unilateral sides independently
                // resolvable. Both hands is also compatible when its materialization
                // yields at least one contact (paired holds on a two-hand board, one
                // hold on a one-hand board).
                let sidesResolve = [WorkoutSide.left, .right].allSatisfy { side in
                    guard let resolved = step.resolvingEitherHand(
                        selectedHandSide: side,
                        boardIsOneHanded: board.isOneHanded
                    ) else {
                        return false
                    }
                    return resolved.workRequirements.allSatisfy { target in
                        (try? ContactResolver.resolve(target, step: resolved, board: board)) != nil
                    }
                }
                let both = WorkoutSessionHandResolver.materialized(
                    step,
                    preference: .both,
                    boardIsOneHanded: board.isOneHanded
                )
                let bothResolves = !((try? ContactResolver.resolve(
                    both.workRequirements,
                    step: both,
                    board: board
                )) ?? []).isEmpty
                return !(sidesResolve || bothResolves)
            }
            return step.segments.contains { segment in
                guard segment.kind == .work, let target = segment.target else { return false }
                switch target {
                case .selfSelected:
                    return false
                case .requirements(let requirements):
                    return requirements.contains {
                        (try? ContactResolver.resolve($0, step: step, board: board)) == nil
                    }
                case .tasks(let tasks):
                    return (try? ContactResolver.resolve(tasks, step: step, board: board)) == nil
                }
            }
        }
    }

    /// Left/right unilateral materializations plus the both-mode
    /// materialization (paired holds on two-hand boards, one hold on one-hand
    /// boards) when the step still needs a start-of-session hand preference on
    /// this board.
    private func handResolutionCandidates(
        for step: WorkoutStep,
        on board: BoardRevision
    ) -> [WorkoutStep] {
        guard WorkoutSessionHandResolver.stepNeedsHandResolution(
            step,
            boardIsOneHanded: board.isOneHanded
        ) else {
            return [step]
        }
        let leftRight = [WorkoutSide.left, .right].compactMap {
            step.resolvingEitherHand(selectedHandSide: $0, boardIsOneHanded: board.isOneHanded)
        }
        let both = WorkoutSessionHandResolver.materialized(
            step,
            preference: .both,
            boardIsOneHanded: board.isOneHanded
        )
        return leftRight + [both]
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
        board: BoardRevision,
        stopwatchDurations: [WorkoutActivitySegmentKey: TimeInterval],
        startDate: Date,
        endDate: Date,
        selectedHandSide: WorkoutSide? = nil,
        handPreference: WorkoutSessionHandPreference? = nil,
        sessionSteps: [WorkoutStep]? = nil,
        performedTaskIndicesByStepID: [String: Set<Int>]? = nil,
        selectedTaskSidesByStepID: [String: [Int: WorkoutSide]]? = nil,
        session: WorkoutSessionRecord? = nil,
        elapsed: TimeInterval? = nil,
        activityIntervals: [Range<TimeInterval>]? = nil,
        onLocalSave: ((Bool) -> Void)? = nil
    ) {
        let sessionID = session?.id ?? UUID()
        let dofekSaveSnapshot = session.flatMap {
            dofekConnection.captureForSave(
                id: $0.id,
                title: $0.planTitle,
                startDate: $0.startDate,
                endDate: $0.endDate,
                startUTCOffsetSeconds: $0.startUTCOffsetSeconds
            )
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
                selectedHandSide: selectedHandSide,
                handPreference: handPreference,
                sessionSteps: sessionSteps,
                performedTaskIndicesByStepID: performedTaskIndicesByStepID,
                selectedTaskSidesByStepID: selectedTaskSidesByStepID,
                stepMeasurements: session?.steps ?? [],
                elapsed: elapsed,
                activityIntervals: activityIntervals
            )
            activityContext = PendingWorkoutActivityContext(
                boardID: board.id,
                boardName: board.name,
                activityMetadata: activityMetadata
            )
            recordingErrorMessage = nil
        } catch {
            activityContext = nil
            recordingErrorMessage = "Session logged in Hang Ten, but \(error.localizedDescription)"
            setHealthAuthorizationError(recordingErrorMessage, kind: .recording)
        }

        if let session {
            let sessionID = session.id
            workoutSessionStore.append(session) { [weak self] result in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.recordSessionPersistence(result)
                    switch result {
                    case .success:
                        self.recordCompletionHistory(
                            sessionID: sessionID,
                            planTitle: plan.title,
                            startDate: startDate,
                            endDate: endDate,
                            activityContext: activityContext,
                            shouldUploadToHealthKit: recordingErrorMessage == nil,
                            recordQuotaForSessionID: sessionID,
                            dofekSaveSnapshot: dofekSaveSnapshot,
                            recordingErrorMessage: recordingErrorMessage,
                            onLocalSave: onLocalSave
                        )
                    case .failure:
                        onLocalSave?(false)
                    }
                }
            }
            sessionHistory = workoutSessionStore.sessions
        } else {
            // No local session detail to persist; keep existing sync/UI history behavior.
            recordCompletionHistory(
                sessionID: sessionID,
                planTitle: plan.title,
                startDate: startDate,
                endDate: endDate,
                activityContext: activityContext,
                shouldUploadToHealthKit: recordingErrorMessage == nil,
                recordQuotaForSessionID: nil,
                dofekSaveSnapshot: nil,
                recordingErrorMessage: recordingErrorMessage,
                onLocalSave: onLocalSave
            )
        }
    }

    func markSessionComplete(
        _ plan: TrainingPlan,
        startDate: Date,
        endDate: Date,
        selectedHandSide: WorkoutSide? = nil,
        handPreference: WorkoutSessionHandPreference? = nil,
        sessionSteps: [WorkoutStep]? = nil,
        session: WorkoutSessionRecord? = nil,
        onLocalSave: ((Bool) -> Void)? = nil
    ) {
        markSessionComplete(
            plan,
            board: selectedBoard,
            stopwatchDurations: [:],
            startDate: startDate,
            endDate: endDate,
            selectedHandSide: selectedHandSide,
            handPreference: handPreference,
            sessionSteps: sessionSteps,
            session: session,
            onLocalSave: onLocalSave
        )
    }

    /// Saves a scale-only Freeform session through the existing session and
    /// workout-history stores. No board, hand, grip, or prescription context is
    /// fabricated for HealthKit.
    func saveFreeformSession(_ session: WorkoutSessionRecord, onLocalSave: ((Bool) -> Void)? = nil) {
        let dofekSaveSnapshot = dofekConnection.captureForSave(
            id: session.id,
            title: session.planTitle,
            startDate: session.startDate,
            endDate: session.endDate,
            startUTCOffsetSeconds: session.startUTCOffsetSeconds
        )
        sessionHistory = workoutSessionStore.sessions
        lastSessionTitle = session.planTitle
        setHealthAuthorizationError(nil, kind: nil)
        preservesCompletionError = false

        workoutSessionStore.append(session) { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.recordSessionPersistence(result)
                switch result {
                case .success:
                    self.recordCompletionHistory(
                        sessionID: session.id,
                        planTitle: session.planTitle,
                        startDate: session.startDate,
                        endDate: session.endDate,
                        activityContext: nil,
                        shouldUploadToHealthKit: true,
                        recordQuotaForSessionID: session.id,
                        dofekSaveSnapshot: dofekSaveSnapshot,
                        recordingErrorMessage: nil,
                        onLocalSave: onLocalSave
                    )
                case .failure:
                    onLocalSave?(false)
                }
            }
        }
        sessionHistory = workoutSessionStore.sessions
    }

    private func recordCompletionHistory(
        sessionID: UUID,
        planTitle: String,
        startDate: Date,
        endDate: Date,
        activityContext: PendingWorkoutActivityContext?,
        shouldUploadToHealthKit: Bool,
        recordQuotaForSessionID: UUID?,
        dofekSaveSnapshot: DofekSaveSnapshot?,
        recordingErrorMessage: String?,
        onLocalSave: ((Bool) -> Void)?
    ) {
        if hasRequestedHealthAuthorization {
            workoutHistory = WorkoutHistorySnapshot(
                entries: workoutHistory.entries,
                source: .syncing
            )
        }
        let localSaveHandler: ((Bool) -> Void)? = {
            guard onLocalSave != nil || recordQuotaForSessionID != nil else { return nil }
            return { [weak self] didPersist in
                guard let self else { return }
                if didPersist, let recordQuotaForSessionID {
                    self.recordSavedWorkoutAccess(id: recordQuotaForSessionID)
                }
                if didPersist, let dofekSaveSnapshot,
                   recordQuotaForSessionID == dofekSaveSnapshot.activity.id {
                    self.dofekConnection.recordSaved(dofekSaveSnapshot)
                }
                onLocalSave?(didPersist)
            }
        }()
        workoutHistoryService.recordCompletion(
            planTitle: planTitle,
            startDate: startDate,
            endDate: endDate,
            activityContext: activityContext,
            shouldUploadToHealthKit: shouldUploadToHealthKit,
            id: sessionID,
            onLocalSave: localSaveHandler
        ) { [weak self] in
            self?.publishWorkoutHistory(
                errorContext: .completion,
                recordingErrorMessage: recordingErrorMessage
            )
        }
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
            if let persistenceError = workoutSessionStore.persistenceError {
                sessionPersistenceError = "Some saved workout history could not be read: \(persistenceError)"
            } else {
                sessionPersistenceError = nil
            }
        case .failure(let error):
            sessionPersistenceError = "Session history could not be saved: \(error.localizedDescription)"
        }
    }

    private func setHealthAuthorizationError(_ message: String?, kind: HealthErrorKind?) {
        healthAuthorizationError = message
        healthAuthorizationErrorKind = kind
    }

    private func telemetryBoardFamily(
        for board: BoardRevision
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
