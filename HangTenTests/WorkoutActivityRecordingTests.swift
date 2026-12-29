import XCTest
import HealthKit
import Combine
@testable import HangTen

@MainActor
final class WorkoutActivityRecordingTests: XCTestCase {
    func testSensorOnlyManualAttemptRetainsWorkWithoutConfirmingDefaultReps() throws {
        let step = WorkoutStep(id: "manual", number: 1, title: "Hang", instruction: "", accessory: "",
            duration: 0, phase: .hang,
            segments: [.init(kind: .work, target: .selfSelected, timing: .undefined, duration: nil)],
            repTargets: [.init(id: "pull-ups", title: "Pull-ups", minimum: 10)])
        let plan = TrainingPlan(id: "custom.manual", title: "Manual", subtitle: "", level: "",
            sourceLabel: "", sourceURL: nil, provenance: .custom, boardID: board.id, steps: [step])
        let measurement = WorkoutStepMeasurement(stepID: step.id, plannedActiveDuration: 0,
            intervals: [.init(start: 0, end: 30)], peakLoadKGF: 10, sampleCount: 30, status: .measured)
        let metadata = try WorkoutActivityRecorder().metadata(for: plan, on: board,
            stepMeasurements: [measurement], elapsed: 0, activityIntervals: [])
        XCTAssertEqual(metadata.segments.map(\.kind), [.work])
        XCTAssertNil(metadata.segments.first?.durationSeconds)
        XCTAssertTrue(measurement.repResults.isEmpty)
    }
    func testSourceCycleRecordsOnlyTheActualRemainingTimeRest() throws {
        let step = WorkoutStep(id: "cycle", number: 1, title: "Minute", instruction: "", accessory: "",
            duration: 60, phase: .hang,
            segments: [.init(kind: .work, target: .selfSelected, timing: .undefined, duration: nil)],
            restsAfterCompletion: true)
        let plan = TrainingPlan(id: "custom.cycle", title: "Cycle", subtitle: "", level: "",
            sourceLabel: "", sourceURL: nil, provenance: .custom, boardID: board.id, steps: [step])
        let records = try WorkoutActivityRecorder().segments(for: plan, on: board,
            activityIntervals: [0..<35], cycleRestDurations: [step.id: 15])
        XCTAssertEqual(records.map(\.kind), [.work, .rest])
        XCTAssertNil(records[0].durationSeconds)
        XCTAssertEqual(records[1].durationSeconds, 15)
        let unfinished = try WorkoutActivityRecorder().segments(for: plan, on: board,
            activityIntervals: [0..<35], cycleRestDurations: [step.id: 0])
        XCTAssertEqual(unfinished.map(\.kind), [.work])
    }
    func testGeneralWarmUpDoesNotRequireAHandChoiceOnAOneHandedBoard() throws {
        let oneHanded = try XCTUnwrap(BoardCatalog.all.first(where: \.isOneHanded))
        let step = WorkoutStep(id: "conditioning", number: 1, title: "Warm-up",
            instruction: "Test conditioning task.", accessory: "", duration: 0, phase: .conditioning)
        let warmUp = TrainingPlan(id: "custom.test-warmup", title: "Warm-up", subtitle: "", level: "",
            sourceLabel: "", sourceURL: nil, provenance: .custom, boardID: nil, steps: [step])
        XCTAssertFalse(WorkoutSessionHandResolver.needsHandChoice(plan: warmUp, board: oneHanded))
        XCTAssertNoThrow(try WorkoutActivityRecorder().segments(for: warmUp, on: oneHanded,
            activityIntervals: [0..<1]))
    }
    func testManualCompletionRecordsUnknownDurationAndKeepsFollowingTimedOffsets() throws {
        let untimed = WorkoutStep(id: "untimed", number: 1, title: "Task", instruction: "",
            accessory: "", duration: 0, phase: .hang,
            segments: [.init(kind: .work, target: .selfSelected, timing: .undefined, duration: nil)])
        let timed = WorkoutStep(id: "timed", number: 2, title: "Task", instruction: "",
            accessory: "", duration: 10, phase: .hang,
            segments: [.init(kind: .work, target: .selfSelected, timing: .fixed, duration: 10)])
        let plan = TrainingPlan(id: "manual-test", title: "Manual", subtitle: "", level: "",
            sourceLabel: "", sourceURL: nil, provenance: .custom, boardID: board.id, steps: [untimed, timed])
        var progress = WorkoutActivityProgress()
        progress.completeManualStep(at: 0)
        let records = try WorkoutActivityRecorder().segments(for: plan, on: board,
            activityIntervals: progress.intervals + [1..<6])
        XCTAssertEqual(records.map(\.stepID), ["untimed", "timed"])
        XCTAssertNil(records[0].durationSeconds)
        XCTAssertEqual(records[1].durationSeconds, 5)
        XCTAssertTrue(try WorkoutActivityRecorder().segments(for: plan, on: board,
            activityIntervals: []).isEmpty, "Unperformed manual work is omitted.")
    }
    func testRecordingKeepsOnlyPerformedTaskAssignmentsInOrder() throws {
        let step = WorkoutStep(
            id: "two-tasks", number: 1, title: "Two tasks", instruction: "Move holds.",
            accessory: "", duration: 30, phase: .hang,
            segments: [WorkoutSegment(
                kind: .work,
                target: .tasks([
                    [.init(target: .init(kind: .edge, depth: .measured(.init(minimum: 21, maximum: 21)))),
                     .init(target: .init(kind: .edge, depth: .measured(.init(minimum: 21, maximum: 21))))],
                    [.init(target: .init(kind: .jug)), .init(target: .init(kind: .jug))]
                ]), timing: .undefined, duration: nil
            )]
        )
        let plan = TrainingPlan(
            id: "fixture", title: "Fixture", subtitle: "", level: "",
            sourceLabel: "Fixture", sourceURL: nil, provenance: .custom,
            boardID: board.id, steps: [step]
        )
        let firstOnly = try WorkoutActivityRecorder().segments(
            for: plan, on: board,
            performedTaskIndicesByStepID: [step.id: [0]]
        )
        XCTAssertEqual(firstOnly.count, 1)
        XCTAssertEqual(firstOnly[0].target?.resolvedContactSnapshot?.contactIDs,
                       ["edge-left", "edge-right"])
        XCTAssertEqual(firstOnly[0].target?.resolvedContactSnapshot?.handTargets?.count, 2)
        XCTAssertEqual(
            try JSONDecoder().decode(RecordedActivitySegment.self, from: JSONEncoder().encode(firstOnly[0])),
            firstOnly[0]
        )
        let all = try WorkoutActivityRecorder().segments(
            for: plan, on: board,
            performedTaskIndicesByStepID: [step.id: [0, 1]]
        )
        XCTAssertEqual(all.count, 2)
        XCTAssertEqual(all[1].target?.resolvedContactSnapshot?.contactIDs,
                       ["jug-center", "jug-center"])
    }

    func testAnyHoldTaskRecordsAthleteChoiceWithoutInventedContact() throws {
        let step = WorkoutStep(
            id: "chosen", number: 1, title: "Chosen", instruction: "Any holds.",
            accessory: "", duration: 10, phase: .hang,
            segments: [WorkoutSegment(
                kind: .work,
                target: .tasks([[.init(), .init()]]), timing: .fixed, duration: 10
            )], timedWorkDuration: 10
        )
        let workout = TrainingPlan(
            id: "chosen", title: "Chosen", subtitle: "", level: "",
            sourceLabel: "Fixture", sourceURL: nil, provenance: .custom,
            boardID: board.id, steps: [step]
        )
        let records = try WorkoutActivityRecorder().segments(for: workout, on: board)
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].target, .selfSelected)
        XCTAssertEqual(records[0].handUse, .double)
        XCTAssertEqual(records[0].durationSeconds, 10)
    }

    func testOneArmTaskRecordsChosenSideAndContact() throws {
        let step = WorkoutStep(
            id: "one-arm", number: 1, title: "One arm", instruction: "One arm hang.",
            accessory: "", duration: 10, phase: .hang,
            segments: [WorkoutSegment(
                kind: .work,
                target: .tasks([[.init(target: .init(kind: .edge, depth: .measured(.init(minimum: 21, maximum: 21))))]]),
                timing: .fixed, duration: 10
            )], timedWorkDuration: 10
        )
        let workout = TrainingPlan(
            id: "one-arm", title: "One arm", subtitle: "", level: "",
            sourceLabel: "Fixture", sourceURL: nil, provenance: .custom,
            boardID: board.id, steps: [step]
        )
        let records = try WorkoutActivityRecorder().segments(
            for: workout, on: board,
            selectedTaskSidesByStepID: [step.id: [0: .right]]
        )
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].handUse, .single)
        XCTAssertEqual(records[0].side, .right)
        XCTAssertEqual(records[0].target?.resolvedContactSnapshot?.contactIDs, ["edge-right"])
    }

    private enum CodingPathComponent: Equatable {
        case key(String)
        case index(Int)
    }

    private var sessionStoreDirectory: URL!
    private var sessionStores: [WorkoutSessionStore] = []

    override func setUp() {
        super.setUp()
        sessionStoreDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "WorkoutActivityRecordingTests-\(UUID().uuidString)",
                isDirectory: true
            )
    }

    override func tearDown() {
        cleanUpSessionStores()
        super.tearDown()
    }

    func testGuidedWorkoutCheckpointRoundTripsPausedStateAndLedger() throws {
        let plan = self.plan(targets: [], segments: [
            WorkoutSegment(kind: .work, target: .selfSelected, timing: .fixed, duration: 10),
            WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 50)
        ])
        var sessionState = WorkoutSessionState(activeStartUptime: 100, pausedElapsed: 10, routineStartedAt: Date(timeIntervalSinceReferenceDate: 1))
        sessionState.manualStepStartOffsets = [30]
        sessionState.cycleRestWindows = ["step": 5..<10]
        var progress = WorkoutActivityProgress()
        progress.capture(sessionState, planDuration: 60, at: 110)
        var stopwatch = WorkoutStopwatch()
        stopwatch.start(at: 100)
        var recorder = MotherboardWorkoutRecorder()
        recorder.pause(at: 20)

        let checkpoint = GuidedWorkoutCheckpoint(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            plan: plan,
            boardID: board.id,
            initialWeight: .untracked,
            sessionState: sessionState,
            activityProgress: progress,
            handPreference: .both,
            sessionSteps: plan.steps,
            taskCursor: WorkoutTaskCursor(),
            liftCompletion: WorkoutLiftCompletion(),
            repProgress: WorkoutRepProgress(),
            cycleCompletion: WorkoutCycleCompletion(),
            stopwatches: [.init(stepID: "step", segmentIndex: 0): stopwatch],
            bodyweightKGF: 70,
            recorder: recorder,
            motherboardMeasurementCollector: MotherboardWorkoutMeasurementCollector(),
            originalDeviceID: UUID(uuidString: "00000000-0000-0000-0000-000000000010"),
            originalProfile: .motherboard,
            completedSession: nil,
            completedRecordingElapsed: 20,
            completedActivityIntervals: [0..<20],
            completedStopwatchDurations: [.init(stepID: "step", segmentIndex: 0): 9]
        )

        let paused = checkpoint.paused(at: 120, planDuration: 60)
        XCTAssertEqual(paused.id, checkpoint.id)
        XCTAssertNil(paused.sessionState.activeStartUptime)
        XCTAssertNil(paused.sessionState.countdownKind)
        XCTAssertNil(paused.sessionState.measurementAcceptanceFloorUptime)
        XCTAssertNil(paused.sessionState.lastAcceptedMeasurementUptime)
        XCTAssertEqual(paused.sessionState.pausedElapsed, 30)
        XCTAssertEqual(paused.sessionState.manualStepStartOffsets, [30])
        XCTAssertEqual(paused.sessionState.cycleRestWindows, ["step": 5..<10])
        XCTAssertEqual(paused.activityProgress.intervals, [10..<30])
        XCTAssertEqual(paused.activityProgress.snapshot(paused.sessionState, planDuration: 60, at: 130), [10..<30])
        XCTAssertEqual(paused.stopwatches[.init(stepID: "step", segmentIndex: 0)]?.elapsed(at: 200), 20)
        XCTAssertEqual(paused.completedRecordingElapsed, 20)
        XCTAssertEqual(paused.completedActivityIntervals, [0..<20])

        // Original remains active/uncaptured by pause.
        XCTAssertEqual(checkpoint.sessionState.activeStartUptime, 100)

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HangTenCheckpointStoreTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("checkpoint.json")
        let store = WorkoutCheckpointStore(fileURL: storeURL)
        let saveExpectation = expectation(description: "save")
        store.save(.guided(paused)) { result in
            if case .failure(let error) = result { XCTFail("save failed: \(error)") }
            saveExpectation.fulfill()
        }
        wait(for: [saveExpectation], timeout: 5)
        store.flush()

        let loaded = try store.load()
        guard case .guided(let loadedCheckpoint)? = loaded else {
            return XCTFail("Expected guided checkpoint")
        }
        XCTAssertEqual(loadedCheckpoint.id, checkpoint.id)
        XCTAssertEqual(loadedCheckpoint.boardID, board.id)
        XCTAssertEqual(loadedCheckpoint.sessionState.manualStepStartOffsets, [30])
        XCTAssertEqual(loadedCheckpoint.sessionState.cycleRestWindows, ["step": 5..<10])
        XCTAssertEqual(loadedCheckpoint.activityProgress.intervals, [10..<30])
        XCTAssertEqual(loadedCheckpoint.stopwatches[.init(stepID: "step", segmentIndex: 0)]?.elapsed(at: 200), 20)
        XCTAssertEqual(loadedCheckpoint.completedRecordingElapsed, 20)
        XCTAssertEqual(loadedCheckpoint.completedActivityIntervals, [0..<20])
        XCTAssertEqual(loadedCheckpoint.completedStopwatchDurations?[.init(stepID: "step", segmentIndex: 0)], 9)
        XCTAssertNil(loadedCheckpoint.sessionState.activeStartUptime)
    }

    func testFreeformWorkoutCheckpointRoundTripsPendingSummaryAndStableID() throws {
        var workout = FreeformWorkout(configuration: .init(), streamGapTimeout: 1)
        workout.start(depthMM: 20, startDate: Date(timeIntervalSinceReferenceDate: 10), sensorIdentifier: "sensor", forceSensorProfile: .motherboard)
        let stableID = workout.sessionID
        let summary = WorkoutSessionRecord(
            id: stableID,
            planID: FreeformWorkout.planID,
            planTitle: FreeformWorkout.planTitle,
            recordedAt: Date(timeIntervalSinceReferenceDate: 20),
            startDate: Date(timeIntervalSinceReferenceDate: 10),
            endDate: Date(timeIntervalSinceReferenceDate: 20),
            motherboardIdentifier: "sensor",
            batteryValue: nil,
            steps: []
        )
        let paused = workout.paused(at: 5)
        XCTAssertEqual(paused.sessionID, stableID)
        XCTAssertEqual(paused.state, .paused)

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HangTenCheckpointStoreTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WorkoutCheckpointStore(fileURL: directory.appendingPathComponent("freeform-checkpoint.json"))
        let saveExpectation = expectation(description: "save")
        store.save(.freeform(paused, summary: summary)) { result in
            if case .failure(let error) = result { XCTFail("save failed: \(error)") }
            saveExpectation.fulfill()
        }
        wait(for: [saveExpectation], timeout: 5)
        store.flush()

        let loaded = try store.load()
        guard case .freeform(let loadedWorkout, let loadedSummary)? = loaded else {
            return XCTFail("Expected freeform checkpoint")
        }
        XCTAssertEqual(loadedWorkout.sessionID, stableID)
        XCTAssertEqual(loadedWorkout.state, .paused)
        XCTAssertEqual(loadedSummary?.id, stableID)
        XCTAssertEqual(loadedSummary?.planID, FreeformWorkout.planID)
    }

    func testWorkoutCheckpointStoreClearOnlyMatchingIDAndReportsFailedSave() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HangTenCheckpointStoreTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("checkpoint.json")
        let store = WorkoutCheckpointStore(fileURL: storeURL)
        let checkpoint = WorkoutCheckpoint.freeform(FreeformWorkout(), summary: nil)
        let saveExpectation = expectation(description: "save")
        store.save(checkpoint) { result in
            if case .failure(let error) = result { XCTFail("save failed: \(error)") }
            saveExpectation.fulfill()
        }
        wait(for: [saveExpectation], timeout: 5)
        store.flush()

        try store.clear(id: UUID())
        XCTAssertNotNil(try store.load())
        try store.clear(id: checkpoint.id)
        XCTAssertNil(try store.load())

        let debugURL = WorkoutCheckpointStore.defaultFileURL(fileManager: FileManager.default)
        let debugUsesReviewName = debugURL.lastPathComponent.contains("review")
        XCTAssertEqual(debugUsesReviewName, ProcessInfo.processInfo.environment.keys.contains { $0.hasPrefix("HANGTEN_REVIEW_") })

        let failingStore = WorkoutCheckpointStore(fileURL: directory)
        let failExpectation = expectation(description: "failed save")
        failingStore.save(checkpoint) { result in
            switch result {
            case .success:
                XCTFail("Expected save failure")
            case .failure:
                break
            }
            failExpectation.fulfill()
        }
        wait(for: [failExpectation], timeout: 5)
        failingStore.flush()
    }

    func testImmediateSaveClearAndLoadSequence() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HangTenCheckpointStoreTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("checkpoint.json")
        let store = WorkoutCheckpointStore(fileURL: storeURL)
        let workoutA = FreeformWorkout()
        let workoutB = FreeformWorkout()
        let checkpointA = WorkoutCheckpoint.freeform(workoutA, summary: nil)
        let checkpointB = WorkoutCheckpoint.freeform(workoutB, summary: nil)
        store.save(checkpointA) { _ in }
        store.save(checkpointB) { _ in }
        try store.clear(id: checkpointA.id)
        let loaded = try store.load()
        guard case .freeform(let loadedWorkout, let loadedSummary)? = loaded else {
            return XCTFail("Expected checkpoint B after clear of A")
        }
        XCTAssertEqual(loadedWorkout.sessionID, workoutB.sessionID)
        XCTAssertNil(loadedSummary)
        try store.clear(id: checkpointB.id)
        store.flush()
        let reloaded = try store.load()
        XCTAssertNil(reloaded)
    }

    private let board: BoardRevision = {
        let holds = [
            PhysicalContact(
                id: "edge-left",
                name: "Left medium edge",
                kind: .edge,
                depth: .range(.init(minimum: 21, maximum: 21))
            ),
            PhysicalContact(
                id: "edge-right",
                name: "Right medium edge",
                kind: .edge,
                depth: .range(.init(minimum: 21, maximum: 21))
            ),
            PhysicalContact(
                id: "edge-deep",
                name: "Deep edge",
                kind: .edge,
                depth: .range(.init(minimum: 35, maximum: 35))
            ),
            PhysicalContact(
                id: "jug-center",
                name: "Center jug",
                kind: .jug,
                handCapacity: 2
            )
        ]
        let frames: [String: CGRect] = [
            "edge-left": CGRect(x: 0, y: 0, width: 0.2, height: 0.2),
            "edge-right": CGRect(x: 0.8, y: 0, width: 0.2, height: 0.2),
            "edge-deep": CGRect(x: 0.3, y: 0.3, width: 0.2, height: 0.2),
            "jug-center": CGRect(x: 0.4, y: 0.7, width: 0.2, height: 0.2)
        ]
        let geometry = Dictionary(uniqueKeysWithValues: frames.map { id, frame in
            (id, [BoardContactPiece(
                id: "\(id)-piece",
                contactID: id,
                frame: frame,
                shape: .roundedRect(cornerRadiusFraction: 0),
                treatment: .surface
            )])
        })
        return BoardRevision(
            id: "fixture.board",
            revisionID: "test-fixture",
            manufacturer: "Fixture",
            name: "Board",
            subtitle: "",
            dimensions: "",
            aspectRatio: 2,
            contacts: holds,
            productURL: URL(string: "https://example.com/board")!,
            photoAssetName: nil,
            presentations: [
                BoardPresentation(
                    id: "primary",
                    name: "Primary",
                    aspectRatio: 2,
                    isDefault: true,
                    media: .raster(BoardRasterMedia(assetPath: "", contactGeometry: geometry))
                )
            ]
        )
    }()

    func testResolverSelectsCenterNearestSingleRequirement() throws {
        let bilateralStep = WorkoutStep(
            id: "bilateral",
            number: 1,
            title: "Bilateral edge hang",
            instruction: "Hang with both hands.",
            accessory: "",
            duration: 10,
            phase: .hang)

        XCTAssertEqual(
            try ContactResolver.resolve(
                .edge(selection: .single),
                step: bilateralStep,
                board: board
            ).map(\.id),
            ["edge-deep"]
        )
    }

    func testConfiguredDepthResolvesOneContactAndItsExactPresentation() throws {
        let contact = PhysicalContact(id: "edge-18", name: "Edge", kind: .edge,
                                      depth: .range(.init(minimum: 18, maximum: 18)))
        let presentations = [18, 15, 10].map { depth in
            modelPresentation(id: "depth-\(depth)mm", isDefault: depth == 18,
                              bounds: [contact.id: HoldFrame(x: 0, y: 0, width: 1, height: 1)])
        }
        let configured = BoardRevision(
            id: "fixture.configured", revisionID: "native", manufacturer: "Fixture", name: "Edge",
            subtitle: "", dimensions: "", aspectRatio: 1, contacts: [contact],
            productURL: URL(string: "https://example.com/board")!, photoAssetName: nil,
            presentations: presentations,
            positions: [18, 15, 10].map { depth in
                BoardPosition(id: "depth-\(depth)mm", presentationID: "depth-\(depth)mm",
                              contactIDs: [contact.id], effectiveDepths: [contact.id: .range(.init(minimum: Double(depth), maximum: Double(depth)))])
            }
        )
        let step = WorkoutStep(id: "configured", number: 1, title: "Edge", instruction: "",
                               accessory: "", duration: 10, phase: .hang)
        let selection = try ContactResolver.resolveSelection(
            .edge(depth: .range(.init(minimum: 10, maximum: 10))), step: step, board: configured)
        XCTAssertEqual(selection.contacts.map(\.id), ["edge-18"])
        XCTAssertEqual(selection.contacts.first?.depth, .range(.init(minimum: 10, maximum: 10)))
        XCTAssertEqual(selection.positionID, "depth-10mm")
        let detail = BoardMapPresentationContent(board: configured, selectedPresentationID: "depth-10mm")
        XCTAssertEqual(detail.holds.first?.depth, .range(.init(minimum: 10, maximum: 10)))
        XCTAssertEqual(configured.contacts.first?.depth, .range(.init(minimum: 18, maximum: 18)))
        XCTAssertThrowsError(try ContactResolver.resolve(.edge(depth: .range(.init(minimum: 12, maximum: 12))), step: step, board: configured))
    }

    func testConfiguredSingleAndArrayResolutionPreferDefaultRegardlessOfPositionOrder() throws {
        let configured = configuredBoard(positionOrder: [10, 18])
        let requirement = ContactRequirement(contactID: "edge-a")
        let workoutStep = step(targets: [requirement])

        let single = try ContactResolver.resolveSelection(requirement, step: workoutStep, board: configured)
        let array = try ContactResolver.resolveSelection([requirement], step: workoutStep, board: configured)

        XCTAssertEqual(single.positionID, "depth-18mm")
        XCTAssertEqual(array.positionID, single.positionID)
        XCTAssertEqual(array.contacts, single.contacts)
        XCTAssertEqual(array.contacts.first?.depth, .range(.init(minimum: 18, maximum: 18)))
        XCTAssertEqual(WorkoutHighlightResolver.presentationID(for: workoutStep, on: configured), "depth-18mm")
    }

    func testConfiguredRecordingUsesOnePositionAndModelForGenericAndExactRequirements() throws {
        let configured = configuredBoard()
        let requirements = [
            ContactRequirement(contactID: "edge-a"),
            ContactRequirement(contactID: "edge-b", depth: .range(.init(minimum: 10, maximum: 10)))
        ]
        let workout = plan(targets: requirements, segments: [])
        let selection = try ContactResolver.resolveSelection(requirements, step: workout.steps[0], board: configured)
        let records = try WorkoutActivityRecorder().segments(for: workout, on: configured)
        let snapshots = try records.map { try XCTUnwrap($0.target?.resolvedContactSnapshot) }

        XCTAssertEqual(selection.positionID, "depth-10mm")
        XCTAssertEqual(selection.contacts.map(\.depth), [
            .range(.init(minimum: 10, maximum: 10)), .range(.init(minimum: 10, maximum: 10))
        ])
        XCTAssertEqual(snapshots.count, 2)
        XCTAssertEqual(snapshots.map(\.positionID), ["depth-10mm", "depth-10mm"])
        XCTAssertEqual(snapshots.map(\.modelSHA256), [String(repeating: "b", count: 64), String(repeating: "b", count: 64)])
        XCTAssertEqual(snapshots.map(\.contactIDs), [["edge-a"], ["edge-b"]])
        XCTAssertEqual(snapshots.map(\.requirement), requirements)
        XCTAssertEqual(WorkoutHighlightResolver.presentationID(for: workout.steps[0], on: configured), "depth-10mm")
    }

    func testConfiguredRecordingRejectsRequirementsWithoutACommonPosition() {
        let requirements = [
            ContactRequirement(contactID: "edge-a", depth: .range(.init(minimum: 18, maximum: 18))),
            ContactRequirement(contactID: "edge-b", depth: .range(.init(minimum: 10, maximum: 10)))
        ]
        XCTAssertThrowsError(try WorkoutActivityRecorder().segments(
            for: plan(targets: requirements, segments: []), on: configuredBoard()
        )) { error in
            XCTAssertEqual(error as? WorkoutActivityRecordingError, .unresolvedTarget(stepID: "step", segmentIndex: 0))
        }
    }

    func testConfiguredSingleRankingUsesTheSelectedModelGeometry() throws {
        let configured = configuredBoard(
            defaultBounds: ["edge-a": HoldFrame(x: 0.45, y: 0, width: 0.1, height: 0.1),
                            "edge-b": HoldFrame(x: 0.1, y: 0, width: 0.1, height: 0.1)],
            shallowBounds: ["edge-a": HoldFrame(x: 0.1, y: 0, width: 0.1, height: 0.1),
                            "edge-b": HoldFrame(x: 0.45, y: 0, width: 0.1, height: 0.1)])
        let requirement = ContactRequirement.edge(depth: .range(.init(minimum: 10, maximum: 10)))
        let selection = try ContactResolver.resolveSelection(requirement, step: step(targets: [requirement]), board: configured)

        XCTAssertEqual(selection.positionID, "depth-10mm")
        XCTAssertEqual(selection.contacts.map(\.id), ["edge-b"])
    }

    func testConfiguredBilateralRankingUsesTheSelectedModelGeometry() throws {
        let configured = configuredBoard(
            defaultBounds: ["edge-a": HoldFrame(x: 0.1, y: 0, width: 0.1, height: 0.1),
                            "edge-b": HoldFrame(x: 0.3, y: 0, width: 0.1, height: 0.1)],
            shallowBounds: ["edge-a": HoldFrame(x: 0.1, y: 0, width: 0.1, height: 0.1),
                            "edge-b": HoldFrame(x: 0.8, y: 0, width: 0.1, height: 0.1)])
        let requirement = ContactRequirement.edge(depth: .range(.init(minimum: 10, maximum: 10)), selection: .bilateralPair)
        let selection = try ContactResolver.resolveSelection(requirement, step: step(targets: [requirement]), board: configured)

        XCTAssertEqual(selection.positionID, "depth-10mm")
        XCTAssertEqual(selection.contacts.map(\.id), ["edge-a", "edge-b"])
    }

    func testPerHandTaskCursorAndRecordingPreserveConfiguredPositions() throws {
        let configured = configuredBoard()
        let tasks: [[PlanHandTarget]] = [18, 10].map { depth in
            [.init(target: .init(kind: .edge, depth: .measured(.init(minimum: Double(depth), maximum: Double(depth)))), side: .left),
             .init(target: .init(kind: .edge, depth: .measured(.init(minimum: Double(depth), maximum: Double(depth)))), side: .right)]
        }
        let taskStep = WorkoutStep(id: "configured-tasks", number: 1, title: "Fixture",
            instruction: "", accessory: "", duration: 30, phase: .hang,
            segments: [WorkoutSegment(kind: .work, target: .tasks(tasks), timing: .undefined, duration: nil)])
        XCTAssertEqual(WorkoutHighlightResolver.presentationID(for: taskStep, on: configured, taskIndex: 0), "depth-18mm")
        XCTAssertEqual(WorkoutHighlightResolver.presentationID(for: taskStep, on: configured, taskIndex: 1), "depth-10mm")
        XCTAssertEqual(WorkoutHighlightResolver.contacts(for: taskStep, on: configured, taskIndex: 1).map(\.depth),
                       [.range(.init(minimum: 10, maximum: 10)), .range(.init(minimum: 10, maximum: 10))])
        XCTAssertEqual(WorkoutHighlightResolver.contactIDs(for: taskStep, on: configured, taskIndex: 1), ["edge-a", "edge-b"])
        let workout = TrainingPlan(id: "configured-tasks", title: "Fixture", subtitle: "", level: "",
            sourceLabel: "Fixture", sourceURL: nil, provenance: .custom, boardID: configured.id, steps: [taskStep])
        let records = try WorkoutActivityRecorder().segments(for: workout, on: configured,
            performedTaskIndicesByStepID: [taskStep.id: [1]])
        let snapshot = try XCTUnwrap(try XCTUnwrap(records.first).target?.resolvedContactSnapshot)
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(snapshot.positionID, "depth-10mm")
        XCTAssertEqual(snapshot.handTargets, tasks[1])
        XCTAssertEqual(snapshot.modelSHA256, String(repeating: "b", count: 64))
        XCTAssertEqual(try JSONDecoder().decode(ResolvedContactSnapshot.self, from: JSONEncoder().encode(snapshot)), snapshot)
        XCTAssertEqual(configured.contacts.map(\.depth),
                       [.range(.init(minimum: 18, maximum: 18)), .range(.init(minimum: 18, maximum: 18))])
    }

    func testPerHandTaskRejectsDifferentRequiredPositions() {
        let configured = configuredBoard()
        let task: [PlanHandTarget] = [
            .init(target: .init(kind: .edge, depth: .measured(.init(minimum: 18, maximum: 18))), side: .left),
            .init(target: .init(kind: .edge, depth: .measured(.init(minimum: 10, maximum: 10))), side: .right)
        ]
        XCTAssertThrowsError(try ContactResolver.resolveSelection(task, step: step(targets: []), board: configured))
    }

    func testConfiguredTaskRecordsHandTargetsAndEffectivePositionTogether() throws {
        let configured = configuredBoard(positionOrder: [10, 18])
        let task: [PlanHandTarget] = [WorkoutSide.left, .right].map { side in
            PlanHandTarget(target: PlanContactPredicate(kind: .edge,
                depth: .measured(.init(minimum: 10, maximum: 10))), side: side)
        }
        let workoutStep = WorkoutStep(id: "configured-task", number: 1, title: "Fixture", instruction: "",
            accessory: "", duration: 10, phase: .hang,
            segments: [.init(kind: .work, target: .tasks([task]), timing: .fixed, duration: 10)])
        let workout = TrainingPlan(id: "configured-task", title: "Fixture", subtitle: "", level: "",
            sourceLabel: "Fixture", sourceURL: nil, provenance: .custom,
            boardID: configured.id, steps: [workoutStep])
        let selection = try ContactResolver.resolveSelection(task, step: workoutStep, board: configured)
        let record = try XCTUnwrap(WorkoutActivityRecorder().segments(for: workout, on: configured).first)
        let snapshot = try XCTUnwrap(record.target?.resolvedContactSnapshot)

        XCTAssertEqual(selection.positionID, "depth-10mm")
        XCTAssertEqual(selection.contacts.map(\.id), ["edge-a", "edge-b"])
        XCTAssertEqual(selection.contacts.map(\.depth), [
            .range(.init(minimum: 10, maximum: 10)), .range(.init(minimum: 10, maximum: 10))
        ])
        XCTAssertEqual(snapshot.positionID, selection.positionID)
        XCTAssertEqual(snapshot.modelSHA256, String(repeating: "b", count: 64))
        XCTAssertEqual(snapshot.contactIDs, ["edge-a", "edge-b"])
        XCTAssertEqual(snapshot.handTargets, task)
        XCTAssertEqual(try JSONDecoder().decode(RecordedActivitySegment.self,
            from: JSONEncoder().encode(record)), record)
    }

    func testConfiguredSimultaneousTaskRejectsHandsWithoutACommonPosition() {
        let task = [
            PlanHandTarget(target: PlanContactPredicate(kind: .edge,
                depth: .measured(.init(minimum: 18, maximum: 18))), side: .left),
            PlanHandTarget(target: PlanContactPredicate(kind: .edge,
                depth: .measured(.init(minimum: 10, maximum: 10))), side: .right)
        ]
        let configured = configuredBoard()
        let workoutStep = WorkoutStep(id: "incompatible-task", number: 1, title: "Fixture", instruction: "",
            accessory: "", duration: 10, phase: .hang,
            segments: [.init(kind: .work, target: .tasks([task]), timing: .fixed, duration: 10)])
        let workout = TrainingPlan(id: "incompatible-task", title: "Fixture", subtitle: "", level: "",
            sourceLabel: "Fixture", sourceURL: nil, provenance: .custom,
            boardID: configured.id, steps: [workoutStep])

        XCTAssertThrowsError(try ContactResolver.resolveSelection(task, step: workoutStep, board: configured))
        XCTAssertThrowsError(try WorkoutActivityRecorder().segments(for: workout, on: configured)) { error in
            XCTAssertEqual(error as? WorkoutActivityRecordingError,
                           .unresolvedTarget(stepID: "incompatible-task", segmentIndex: 0))
        }
    }

    private func configuredBoard(
        positionOrder: [Int] = [18, 10],
        defaultBounds: [String: HoldFrame]? = nil,
        shallowBounds: [String: HoldFrame]? = nil
    ) -> BoardRevision {
        let contacts = ["edge-a", "edge-b"].map {
            PhysicalContact(id: $0, name: $0, kind: .edge, depth: .range(.init(minimum: 18, maximum: 18)))
        }
        let bounds = ["edge-a": HoldFrame(x: 0.1, y: 0, width: 0.1, height: 0.1),
                      "edge-b": HoldFrame(x: 0.8, y: 0, width: 0.1, height: 0.1)]
        return BoardRevision(
            id: "fixture.configured", revisionID: "native", manufacturer: "Fixture", name: "Configured edge",
            subtitle: "", dimensions: "", aspectRatio: 1, contacts: contacts,
            productURL: URL(string: "https://example.com/configured")!, photoAssetName: nil,
            presentations: [
                modelPresentation(id: "depth-18mm", modelSHA256: String(repeating: "a", count: 64), bounds: defaultBounds ?? bounds),
                modelPresentation(id: "depth-10mm", isDefault: false, modelSHA256: String(repeating: "b", count: 64), bounds: shallowBounds ?? bounds)
            ],
            positions: positionOrder.map { depth in
                BoardPosition(id: "depth-\(depth)mm", presentationID: "depth-\(depth)mm", contactIDs: contacts.map(\.id),
                              effectiveDepths: Dictionary(uniqueKeysWithValues: contacts.map {
                                  ($0.id, HoldDepth.range(.init(minimum: Double(depth), maximum: Double(depth))))
                              }))
            })
    }

    private func modelPresentation(
        id: String = "model",
        isDefault: Bool = true,
        modelSHA256: String = "fixture",
        bounds: [String: HoldFrame]
    ) -> BoardPresentation {
        let descriptorHolds = Dictionary(uniqueKeysWithValues: bounds.map { id, frame in
            (
                id,
                BoardModelContactDescriptor(
                    nodeIDs: ["Board/Hold/\\(id)"],
                    facePlaneAABB: BoardModelFacePlaneAABB(
                        minimum: [frame.x, frame.y, 0],
                        maximum: [frame.x + frame.width, frame.y + frame.height, 0.1]
                    ),
                    center: [frame.x + frame.width / 2, frame.y + frame.height / 2, 0]
                )
            )
        })
        let descriptor = BoardModelDescriptor(
            schemaVersion: 1,
            coordinateFrame: "board-face-normalized-v1",
            modelSHA256: modelSHA256,
            modelBounds: BoardModelBounds(minimum: [0, 0, 0], maximum: [1, 1, 0.1]),
            nodes: [],
            contacts: descriptorHolds
        )
        return BoardPresentation(
            id: id,
            name: id,
            aspectRatio: 1,
            isDefault: isDefault,
            media: .model(
                BoardModelMedia(
                    assetPath: "assets/\\(id).usdz",
                    descriptorPath: "assets/\\(id).model.json",
                    descriptor: descriptor,
                    display: BoardModelDisplay(
                        camera: BoardModelCamera(
                            type: "orthographic",
                            viewDirection: [0, 0, -1],
                            up: [0, 1, 0],
                            fitPadding: 0,
                            distanceMultiplier: nil,
                            boundsExpansionFactor: nil
                        )
                    )
                )
            )
        )
    }

    private func rasterPresentation(
        id: String = "raster",
        isDefault: Bool = true,
        bounds: [String: HoldFrame]
    ) -> BoardPresentation {
        let geometry = Dictionary(uniqueKeysWithValues: bounds.map { id, frame in
            (
                id,
                [BoardContactPiece(
                    id: "\\(id)-piece",
                    contactID: id,
                    frame: frame.rect,
                    shape: .roundedRect(cornerRadiusFraction: 0),
                    treatment: .surface
                )]
            )
        })
        return BoardPresentation(
            id: id,
            name: id,
            aspectRatio: 1,
            isDefault: isDefault,
            media: .raster(BoardRasterMedia(assetPath: "assets/\\(id).png", contactGeometry: geometry))
        )
    }

    private func board(
        holds: [PhysicalContact],
        presentations: [BoardPresentation]
    ) -> BoardRevision {
        BoardRevision(
            id: "fixture.media-aware-board",
            revisionID: "test-fixture",
            manufacturer: "Fixture",
            name: "Media-aware Board",
            subtitle: "",
            dimensions: nil,
            aspectRatio: 1,
            contacts: holds,
            productURL: URL(string: "https://example.com/media-aware-board")!,
            photoAssetName: nil,
            presentations: presentations
        )
    }

    private func makeDefaults() -> UserDefaults {
        let suiteName = "WorkoutActivityRecordingTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    private func makeHealthConnectedDefaults() -> UserDefaults {
        let defaults = makeDefaults()
        defaults.set(true, forKey: "HangTen.healthAuthorizationRequested.v1")
        return defaults
    }

    private func makeSessionStore(
        defaults: UserDefaults,
        fileManager: FileManager = .default
    ) -> WorkoutSessionStore {
        let store = WorkoutSessionStore(
            defaults: defaults,
            directory: sessionStoreDirectory,
            fileManager: fileManager
        )
        sessionStores.append(store)
        return store
    }

    private func cleanUpSessionStores() {
        sessionStores.forEach { $0.flush() }
        sessionStores.removeAll()
        if let sessionStoreDirectory {
            try? FileManager.default.removeItem(at: sessionStoreDirectory)
        }
        sessionStoreDirectory = nil
    }

    func testSessionStoreCleanupWaitsForQueuedPersistenceBeforeRemovingDirectory() async {
        let directory = sessionStoreDirectory!
        let writeStarted = expectation(description: "session write started")
        let writeFinished = expectation(description: "session write finished")
        let fileManager = BlockingWorkoutActivityFileManager(
            writeStarted: writeStarted,
            writeFinished: writeFinished
        )
        let store = makeSessionStore(defaults: makeDefaults(), fileManager: fileManager)
        let record = WorkoutSessionRecord(
            id: UUID(),
            planID: "plan",
            planTitle: "Plan",
            recordedAt: Date(timeIntervalSinceReferenceDate: 1_010),
            startDate: Date(timeIntervalSinceReferenceDate: 1_000),
            endDate: Date(timeIntervalSinceReferenceDate: 1_010),
            motherboardIdentifier: nil,
            batteryValue: nil,
            steps: []
        )

        store.append(record)
        await fulfillment(of: [writeStarted], timeout: 30)
        let allowWrite = fileManager.allowWrite
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) {
            allowWrite.signal()
        }

        cleanUpSessionStores()

        await fulfillment(of: [writeFinished], timeout: 30)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    private func plan(
        instruction: String = "Use the named board feature",
        boardID: String? = "fixture.board",
        provenance: RoutineProvenance = .adapted,
        sourceURL: URL? = URL(string: "https://example.com/plan"),
        action: WorkoutAction = .hang,
        repetitions: Int? = nil,
        timedWorkDuration: TimeInterval? = nil,
        _ segments: [WorkoutSegment]
    ) -> TrainingPlan {
        return TrainingPlan(
            id: "plan",
            title: "Plan",
            subtitle: "",
            level: "",
            sourceLabel: "",
            sourceURL: sourceURL,
            provenance: provenance,
            boardID: boardID,
            steps: [
                WorkoutStep(
                    id: "step",
                    number: 1,
                    title: "Step",
                    instruction: instruction,
                    accessory: "",
                    duration: 60,
                    phase: .hang,
                    segments: segments,
                    action: action,
                    repetitions: repetitions,
                    timedWorkDuration: timedWorkDuration
                )
            ]
        )
    }

    func testRockProdigyReusableFramesResolveToDistinctPhysicalSides() throws {
        for boardID in ["trango.rock-prodigy-forge", "trango.rock-prodigy-natural",
                        "trango.rock-prodigy-training-center"] {
            let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: boardID))
            for left in board.contacts where left.id.hasSuffix("-left") {
                let rightID = String(left.id.dropLast(5)) + "-right"
                let right = try XCTUnwrap(board.contacts.first { $0.id == rightID })
                let leftFrame = try XCTUnwrap(left.resolvedFrame(in: board.defaultPresentation))
                let rightFrame = try XCTUnwrap(right.resolvedFrame(in: board.defaultPresentation))
                XCTAssertLessThan(leftFrame.rect.maxX, 0.5, left.id)
                XCTAssertGreaterThan(rightFrame.rect.minX, 0.5, right.id)
                XCTAssertEqual(leftFrame.rect.minX, 1 - rightFrame.rect.maxX, accuracy: 1e-8, left.id)
                XCTAssertEqual(leftFrame.rect.midY, rightFrame.rect.midY, accuracy: 1e-8, left.id)
            }
            let step = WorkoutStep(id: "side-fixture", number: 1, title: "Fixture",
                                   instruction: "", accessory: "", duration: 10, phase: .hang)
            let pair = try ContactResolver.resolve(.edge(selection: .bilateralPair), step: step, board: board)
            XCTAssertEqual(pair.count, 2, boardID)
            if boardID == "trango.rock-prodigy-forge" {
                // The native Forge package contains both physical halves in one model.
                // Resolve distinct contacts and descriptor nodes, not retired instance IDs.
                let left = try XCTUnwrap(pair.first { $0.id.hasSuffix("-left") })
                let right = try XCTUnwrap(pair.first { $0.id.hasSuffix("-right") })
                XCTAssertNotEqual(left.id, right.id)
                XCTAssertLessThan(try XCTUnwrap(left.resolvedFrame(in: board.defaultPresentation)).rect.maxX, 0.5)
                XCTAssertGreaterThan(try XCTUnwrap(right.resolvedFrame(in: board.defaultPresentation)).rect.minX, 0.5)
                guard case .model(let media) = board.defaultPresentation.media else {
                    return XCTFail("Native Forge requires model media")
                }
                let leftNodes = try XCTUnwrap(media.descriptor.contacts[left.id]).nodeIDs
                let rightNodes = try XCTUnwrap(media.descriptor.contacts[right.id]).nodeIDs
                XCTAssertFalse(leftNodes.isEmpty)
                XCTAssertFalse(rightNodes.isEmpty)
                XCTAssertTrue(Set(leftNodes).isDisjoint(with: rightNodes))
            } else {
                XCTAssertEqual(Set(pair.map(\.equipmentObjectID)), ["left-half", "right-half"], boardID)
            }
        }
    }

    func testModelDescriptorFacePlaneAABBResolvesExactlyForWorkoutMatching() {
        let hold = PhysicalContact(id: "model-left", name: "Model left", kind: .edge)
        let expected = HoldFrame(x: 0.1, y: 0.2, width: 0.3, height: 0.4)
        let presentation = modelPresentation(bounds: [hold.id: expected])

        XCTAssertEqual(hold.resolvedFrame(in: presentation), expected)
        XCTAssertEqual(board(holds: [hold], presentations: [presentation]).contacts(in: presentation), [hold])
    }

    func testRecordedWorkStoresRevisionRequirementAndResolvedContacts() throws {
        let left = PhysicalContact(
            id: "left-edge",
            name: "Left edge",
            kind: .edge,
            depth: .category(.medium)
        )
        let right = PhysicalContact(
            id: "right-edge",
            name: "Right edge",
            kind: .edge,
            depth: .category(.medium)
        )
        let modelBoard = BoardRevision(
            id: "fixture.snapshot-board",
            revisionID: "2026-09-contact-first",
            manufacturer: "Fixture",
            name: "Snapshot Board",
            subtitle: "",
            dimensions: nil,
            aspectRatio: 1,
            contacts: [left, right],
            productURL: URL(string: "https://example.com/snapshot-board")!,
            photoAssetName: nil,
            presentations: [
                modelPresentation(bounds: [
                    left.id: HoldFrame(x: 0.1, y: 0.2, width: 0.2, height: 0.1),
                    right.id: HoldFrame(x: 0.75, y: 0.2, width: 0.2, height: 0.1)
                ])
            ]
        )
        let requirement = ContactRequirement.edge(depth: .category(.medium))
        let workout = plan([
            WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([requirement]),
                timing: .fixed,
                duration: 10
            )
        ])

        let record = try XCTUnwrap(
            WorkoutActivityRecorder().segments(for: workout, on: modelBoard)
                .first(where: { $0.kind == .work })
        )
        let resolution = try XCTUnwrap(record.target?.resolvedContactSnapshot)

        XCTAssertEqual(resolution.boardID, modelBoard.id)
        XCTAssertEqual(resolution.revisionID, "2026-09-contact-first")
        XCTAssertEqual(resolution.contactIDs, ["left-edge"])
        XCTAssertEqual(resolution.modelSHA256, "fixture")
        XCTAssertEqual(resolution.requirement, requirement)
        let data = try JSONEncoder().encode(record)
        let document = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(document["holdIDs"])
        XCTAssertNil(document["holdType"])
        XCTAssertNil(document["sizeMillimeters"])
    }

    func testWorkoutMatchingUsesOnlyContactsInTheDefaultPresentation() throws {
        let mapped = PhysicalContact(id: "mapped", name: "Mapped", kind: .edge)
        let missing = PhysicalContact(id: "missing", name: "Missing", kind: .edge)
        let presentation = modelPresentation(bounds: [
            mapped.id: HoldFrame(x: 0.1, y: 0.2, width: 0.3, height: 0.1)
        ])
        let board = board(holds: [mapped, missing], presentations: [presentation])

        XCTAssertNil(missing.resolvedFrame(in: presentation))
        XCTAssertEqual(board.contacts(in: presentation), [mapped])
        let requirement = ContactRequirement.kind(.edge, selection: .single)
        let workoutStep = step(targets: [requirement])
        XCTAssertEqual(
            try ContactResolver.resolve(requirement, step: workoutStep, board: board).map(\.id),
            [mapped.id]
        )
    }

    func testResolverReportsNoMatchesBeforeApplyingBilateralSelection() {
        let requirement = ContactRequirement.kind(.pocket, selection: .bilateralPair)

        XCTAssertThrowsError(
            try ContactResolver.resolve(requirement, step: step(targets: [requirement]), board: board)
        ) { error in
            XCTAssertEqual(error as? ContactResolutionError, .noMatches)
        }
    }

    func testResolverRejectsBilateralPairWhenAnExtremeIsOnThePresentationMidpoint() {
        let center = PhysicalContact(id: "center", name: "Center edge", kind: .edge)
        let right = PhysicalContact(id: "right", name: "Right edge", kind: .edge)
        let presentation = rasterPresentation(bounds: [
            center.id: HoldFrame(x: 0.4, y: 0.2, width: 0.2, height: 0.2),
            right.id: HoldFrame(x: 0.7, y: 0.2, width: 0.2, height: 0.2)
        ])
        let board = board(holds: [center, right], presentations: [presentation])
        let requirement = ContactRequirement.kind(.edge, selection: .bilateralPair)

        XCTAssertThrowsError(
            try ContactResolver.resolve(requirement, step: step(targets: [requirement]), board: board)
        ) { error in
            XCTAssertEqual(error as? ContactResolutionError, .invalidBilateralPair(candidateCount: 2))
        }
    }

    func testWorkoutMatchingUsesDefaultPresentationForSingleAndRejectsInvalidPair() throws {
        let left = PhysicalContact(
            id: "pocket-left",
            name: "Left pocket",
            kind: .pocket,
            fingerCapacity: 3,
            handCapacity: 1
        )
        let right = PhysicalContact(
            id: "pocket-right",
            name: "Right pocket",
            kind: .pocket,
            fingerCapacity: 3,
            handCapacity: 1
        )
        let defaultModel = modelPresentation(bounds: [
            left.id: HoldFrame(x: 0.1, y: 0.2, width: 0.2, height: 0.2)
        ])
        let alternateRaster = rasterPresentation(
            id: "alternate",
            isDefault: false,
            bounds: [right.id: HoldFrame(x: 0.7, y: 0.2, width: 0.2, height: 0.2)]
        )
        let board = board(holds: [left, right], presentations: [defaultModel, alternateRaster])

        let singleRequirement = ContactRequirement.kind(
            .pocket,
            fingerCapacity: 3,
            selection: .single
        )
        let singleStep = WorkoutStep(
            id: "single",
            number: 1,
            title: "Single",
            instruction: "",
            accessory: "",
            duration: 10,
            phase: .hang,
            handUse: .single,
            side: .right
        )
        XCTAssertEqual(
            try ContactResolver.resolve(singleRequirement, step: legacySingleStep(side: .left), board: board).map(\.id),
            ["pocket-left"]
        )
        XCTAssertThrowsError(try ContactResolver.resolve(singleRequirement, step: singleStep, board: board)) { error in
            XCTAssertEqual(error as? ContactResolutionError, .noMatches)
        }

        let pairRequirement = ContactRequirement.kind(.pocket, selection: .bilateralPair)
        let pairStep = WorkoutStep(
            id: "pair",
            number: 1,
            title: "Pair",
            instruction: "",
            accessory: "",
            duration: 10,
            phase: .hang)
        XCTAssertThrowsError(
            try ContactResolver.resolve(pairRequirement, step: pairStep, board: board)
        )
    }

    func testLegacySingleRequirementUsesAuthoredSideBeforeGeometry() throws {
        let board = portableBoard(handCapacity: 2)
        let requirement = ContactRequirement.kind(.pocket, selection: .single)

        for (side, expected) in [(WorkoutSide.left, "left-a"), (.right, "left-b")] {
            XCTAssertEqual(
                try ContactResolver.resolve(requirement, step: legacySingleStep(side: side), board: board).map(\.id),
                [expected]
            )
        }
    }

    func testLegacySingleRequirementUsesGeometryForUnauthoredSide() throws {
        let left = PhysicalContact(id: "left", name: "Left edge", kind: .edge)
        let right = PhysicalContact(id: "right", name: "Right edge", kind: .edge)
        let board = board(holds: [left, right], presentations: [rasterPresentation(bounds: [
            left.id: HoldFrame(x: 0.35, y: 0.2, width: 0.1, height: 0.1),
            right.id: HoldFrame(x: 0.8, y: 0.2, width: 0.1, height: 0.1)
        ])])
        let requirement = ContactRequirement.edge(selection: .single)

        for (side, expected) in [(WorkoutSide.left, "left"), (.right, "right")] {
            XCTAssertEqual(
                try ContactResolver.resolve(requirement, step: legacySingleStep(side: side), board: board).map(\.id),
                [expected]
            )
        }
    }

    func testLegacySingleRequirementRejectsOppositeSidePinnedContact() throws {
        let board = portableBoard(handCapacity: 2)
        let requirement = ContactRequirement(contactID: "left-a", kind: .pocket, selection: .single)

        XCTAssertEqual(
            try ContactResolver.resolve(requirement, step: legacySingleStep(side: .left), board: board).map(\.id),
            ["left-a"]
        )
        XCTAssertThrowsError(try ContactResolver.resolve(requirement, step: legacySingleStep(side: .right), board: board)) { error in
            XCTAssertEqual(error as? ContactResolutionError, .noMatches)
        }
    }

    func testLegacySingleRequirementAllowsCenteredSharedContactForEitherFixedSide() throws {
        let center = PhysicalContact(id: "center", name: "Center edge", kind: .edge, handCapacity: 2)
        let board = board(holds: [center], presentations: [rasterPresentation(bounds: [
            center.id: HoldFrame(x: 0.4, y: 0.2, width: 0.2, height: 0.1)
        ])])
        let requirement = ContactRequirement.edge(selection: .single)

        for side in [WorkoutSide.left, .right] {
            XCTAssertEqual(
                try ContactResolver.resolve(requirement, step: legacySingleStep(side: side), board: board).map(\.id),
                ["center"]
            )
        }
    }

    func testLegacySingleRequirementHonorsAuthoredSideOnCenteredContact() throws {
        let center = PhysicalContact(id: "center", name: "Center left edge", kind: .edge,
                                     handCapacity: 2, side: .left)
        let board = board(holds: [center], presentations: [rasterPresentation(bounds: [
            center.id: HoldFrame(x: 0.4, y: 0.2, width: 0.2, height: 0.1)
        ])])
        let requirement = ContactRequirement.edge(selection: .single)

        XCTAssertEqual(
            try ContactResolver.resolve(requirement, step: legacySingleStep(side: .left), board: board).map(\.id),
            ["center"]
        )
        XCTAssertThrowsError(try ContactResolver.resolve(requirement, step: legacySingleStep(side: .right), board: board)) { error in
            XCTAssertEqual(error as? ContactResolutionError, .noMatches)
        }
    }

    func testLegacySingleRequirementHonorsSideWithinEffectiveDepthPosition() throws {
        let configured = configuredBoard()
        let requirement = ContactRequirement.edge(depth: .range(.init(minimum: 10, maximum: 10)), selection: .single)
        let step = legacySingleStep(side: .right)
        let selections = [
            try ContactResolver.resolveSelection(requirement, step: step, board: configured),
            try ContactResolver.resolveSelection([requirement], step: step, board: configured),
            try ContactResolver.resolveSelection(requirement, step: step, board: configured, inPosition: "depth-10mm")
        ]

        for selection in selections {
            XCTAssertEqual(selection.contacts.map(\.id), ["edge-b"])
            XCTAssertEqual(selection.positionID, "depth-10mm")
            XCTAssertEqual(selection.contacts.first?.depth, .range(.init(minimum: 10, maximum: 10)))
        }
    }

    func testLegacySingleRequirementIgnoresPhysicalSideOnOneHandedBoard() throws {
        let board = oneHandedRecordingBoard()
        let requirement = ContactRequirement.kind(.pocket, selection: .single)

        for side in [WorkoutSide.left, .right] {
            XCTAssertEqual(
                try ContactResolver.resolve(requirement, step: legacySingleStep(side: side), board: board).map(\.id),
                ["one-handed-pocket"]
            )
        }
    }

    func testLegacyUnresolvedEitherRequirementStaysUnsided() throws {
        let board = portableBoard(handCapacity: 2, secondSide: .left)
        let requirement = ContactRequirement.kind(.pocket, selection: .single)
        let step = WorkoutStep(id: "either", number: 1, title: "Either hand", instruction: "",
                               accessory: "", duration: 10, phase: .hang, handUse: .either, side: .both)

        XCTAssertEqual(try ContactResolver.resolve(requirement, step: step, board: board).map(\.id), ["left-b"])
    }

    func testRequirementAndResolvedContactsAreRecordedWithFixedDuration() throws {
        let workout = plan(
            instruction: "Hang from the 21 mm edge",
            [
                WorkoutSegment(
                    kind: .work,
                    target: .fromLegacyTargets([.edge(depth: .range(.init(minimum: 21, maximum: 21)))]),
                    timing: .fixed,
                    duration: 12
                )
            ]
        )

        let records = try WorkoutActivityRecorder().segments(for: workout, on: board)

        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].target?.resolvedContactSnapshot?.requirement, .edge(depth: .range(.init(minimum: 21, maximum: 21))))
        XCTAssertEqual(records[0].target?.resolvedContactSnapshot?.contactIDs, ["edge-left"])
        XCTAssertNil(records[0].target?.resolvedContactSnapshot?.modelSHA256)
        XCTAssertEqual(records[0].durationSeconds, 12)
    }

    func testMultiRequirementWorkRecordsOneAuditableSnapshotPerRequirement() throws {
        let segment = WorkoutSegment(
            kind: .work,
            target: .fromLegacyTargets([.edge(depth: .range(.init(minimum: 21, maximum: 21))), .kind(.jug)]),
            timing: .fixed,
            duration: 10
        )

        let records = try WorkoutActivityRecorder().segments(
            for: plan([segment]),
            on: board
        )

        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(
            records.map { $0.target?.resolvedContactSnapshot?.requirement },
            [.edge(depth: .range(.init(minimum: 21, maximum: 21))), .kind(.jug)]
        )
        XCTAssertEqual(records.map { $0.target?.resolvedContactSnapshot?.contactIDs }, [
            ["edge-left"],
            ["jug-center"]
        ])
        XCTAssertEqual(records.map(\.durationSeconds), [10, 10])
    }

    func testFixedWorkFollowedByRestPreservesOrderAndDurations() throws {
        let workout = plan([
            WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([.edge(depth: .range(.init(minimum: 21, maximum: 21)))]),
                timing: .fixed,
                duration: 20
            ),
            WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 10)
        ])

        let records = try WorkoutActivityRecorder().segments(for: workout, on: board)

        XCTAssertEqual(records.map(\.kind), [.work, .rest])
        XCTAssertEqual(records.map(\.durationSeconds), [20, 10])
        XCTAssertNil(records[1].target)
    }

    func testRPTCRepeatersRecordSelfSelectedWorkWithoutBoardHolds() throws {
        let workout = try XCTUnwrap(
            PlanCatalog.plan(id: "rptc.seven-three-repeaters")
        )

        let records = try WorkoutActivityRecorder().segments(
            for: workout,
            on: board
        )

        let workRecords = records.filter { $0.kind == .work }
        XCTAssertEqual(workRecords.count, 7)
        XCTAssertTrue(workRecords.allSatisfy { $0.target == .selfSelected })
        XCTAssertEqual(workRecords.map(\.durationSeconds), Array(repeating: 7, count: 7))
    }

    func testGenericSourceLinkedTargetlessWorkRecordsSelfSelected() throws {
        let workout = plan(boardID: nil, [
            WorkoutSegment(
                kind: .work,
                target: nil,
                timing: .fixed,
                duration: 7
            )
        ])

        let records = try WorkoutActivityRecorder().segments(for: workout, on: board)

        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].kind, .work)
        XCTAssertEqual(records[0].durationSeconds, 7)
        let json = try WorkoutActivityRecorder().json(
            for: WorkoutActivityMetadata(segments: records)
        )
        XCTAssertEqual(
            json,
            #"{"segments":[{"durationSeconds":7,"handUse":"double","kind":"work","side":"both","stepID":"step","stepNumber":1,"target":{"kind":"selfSelected"}}],"version":3}"#
        )
        let decoded = try JSONDecoder().decode(
            WorkoutActivityMetadata.self,
            from: Data(json.utf8)
        )
        XCTAssertEqual(
            try WorkoutActivityRecorder().json(for: decoded),
            json
        )
    }

    func testBoardBoundSourceLinkedTargetlessWorkFailsClosedWithoutRecordingSelfSelected() {
        let workout = plan(boardID: board.id, [
            WorkoutSegment(
                kind: .work,
                target: nil,
                timing: .fixed,
                duration: 7
            )
        ])

        do {
            let records = try WorkoutActivityRecorder().segments(for: workout, on: board)
            XCTAssertFalse(
                records.contains { $0.target == .selfSelected },
                "Board-bound source work must never record a self-selected target."
            )
            XCTFail("Expected board-bound targetless work to fail closed.")
        } catch {
            XCTAssertEqual(
                error as? WorkoutActivityRecordingError,
                .unresolvedTarget(stepID: "step", segmentIndex: 0)
            )
        }
    }

    func testCustomTargetlessWorkFailsClosed() {
        let workout = plan(
            boardID: nil,
            provenance: .custom,
            sourceURL: nil,
            [
                WorkoutSegment(
                    kind: .work,
                    target: nil,
                    timing: .fixed,
                    duration: 7
                )
            ]
        )

        XCTAssertThrowsError(
            try WorkoutActivityRecorder().segments(for: workout, on: board)
        ) { error in
            XCTAssertEqual(
                error as? WorkoutActivityRecordingError,
                .unresolvedTarget(stepID: "step", segmentIndex: 0)
            )
        }
    }

    func testGenericMetoliusWorkRetainsSemanticRequirementsAndRecordsResolvedOrSelfSelected() throws {
        let compactII = try XCTUnwrap(
            BoardCatalog.all.first { $0.id == "metolius.wood-grips-compact-ii" }
        )
        let plans = [
            CanonicalPlanSourceFixture.plan("metolius.generic-ten-minute.entry"),
            CanonicalPlanSourceFixture.plan("metolius.generic-ten-minute.intermediate"),
            CanonicalPlanSourceFixture.plan("metolius.generic-ten-minute.advanced")
        ]

        for plan in plans {
            let workSegments = plan.steps.flatMap(\.segments).filter { $0.kind == .work }
            XCTAssertFalse(workSegments.isEmpty, "Missing source work for \(plan.id).")
            XCTAssertTrue(
                workSegments.allSatisfy { !$0.contactRequirements.isEmpty },
                "Generic Metolius work must retain authored semantic requirements for \(plan.id)."
            )

            let recordedWork = try WorkoutActivityRecorder()
                .segments(for: plan, on: compactII)
                .filter { $0.kind == .work }
            let workStepIDs = Set(
                plan.steps.filter { step in
                    step.segments.contains { $0.kind == .work }
                }.map(\.id)
            )
            XCTAssertEqual(Set(recordedWork.map(\.stepID)), workStepIDs)
            XCTAssertTrue(
                recordedWork.allSatisfy {
                    if case .resolvedContacts = $0.target { return true }
                    return $0.target == .selfSelected
                },
                "Board-agnostic Metolius work must resolve or soft-fall to self-selected for \(plan.id)."
            )
        }
    }

    func testBoardAgnosticSourceLinkedUnmatchedRequirementsRecordSelfSelected() throws {
        let workout = plan(boardID: nil, [
            WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([.kind(.pinch)]),
                timing: .fixed,
                duration: 7
            )
        ])

        let records = try WorkoutActivityRecorder().segments(for: workout, on: board)
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].target, .selfSelected)
    }

    func testBoardAgnosticSourceLinkedUnmatchedTasksRecordSelfSelected() throws {
        let workout = plan(boardID: nil, [
            WorkoutSegment(
                kind: .work,
                target: .tasks([[
                    .init(target: .init(kind: .pinch)),
                    .init(target: .init(kind: .pinch))
                ]]),
                timing: .fixed,
                duration: 7
            )
        ])

        let records = try WorkoutActivityRecorder().segments(for: workout, on: board)
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].target, .selfSelected)
    }

    func testBoardBoundUnmatchedRequirementsStillFailClosed() {
        let workout = plan(boardID: board.id, [
            WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([.kind(.pinch)]),
                timing: .fixed,
                duration: 7
            )
        ])

        XCTAssertThrowsError(
            try WorkoutActivityRecorder().segments(for: workout, on: board)
        ) { error in
            XCTAssertEqual(
                error as? WorkoutActivityRecordingError,
                .unresolvedTarget(stepID: "step", segmentIndex: 0)
            )
        }
    }

    func testStopwatchWorkUsesSuppliedObservedDuration() throws {
        let workout = plan([
            WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([.edge(depth: .range(.init(minimum: 21, maximum: 21)))]),
                timing: .stopwatch,
                duration: nil
            )
        ])
        let key = WorkoutActivitySegmentKey(stepID: "step", segmentIndex: 0)

        let records = try WorkoutActivityRecorder().segments(
            for: workout,
            on: board,
            stopwatchDurations: [key: 8.75]
        )

        XCTAssertEqual(records[0].durationSeconds, 8.75)
    }

    func testEarlyRecordingClipsFixedWorkBeforeFutureRest() throws {
        let workout = plan([
            WorkoutSegment(kind: .work, target: .selfSelected, timing: .fixed, duration: 10),
            WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 50)
        ])

        let records = try WorkoutActivityRecorder().segments(
            for: workout,
            on: board,
            elapsed: 4
        )

        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.kind, .work)
        XCTAssertEqual(records.first?.target, .selfSelected)
        XCTAssertEqual(records.first?.durationSeconds, 4)
    }

    func testEarlyRecordingClipsReachedRestToElapsedTime() throws {
        let workout = plan([
            WorkoutSegment(kind: .work, target: .selfSelected, timing: .fixed, duration: 10),
            WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 50)
        ])

        let records = try WorkoutActivityRecorder().segments(
            for: workout,
            on: board,
            elapsed: 13
        )

        XCTAssertEqual(records.map(\.kind), [.work, .rest])
        XCTAssertEqual(records.map(\.durationSeconds), [10, 3])
        XCTAssertNil(records.last?.target)
    }

    func testEarlyRecordingOmitsNextStepAtExactBoundary() throws {
        let workout = plan([
            WorkoutSegment(kind: .work, target: .selfSelected, timing: .fixed, duration: 60)
        ])
        let futureStep = WorkoutStep(
            id: "future", number: 2, title: "Next hang", instruction: "", accessory: "",
            duration: 20, phase: .hang,
            segments: [
                WorkoutSegment(kind: .work, target: .selfSelected, timing: .fixed, duration: 20)
            ]
        )

        let records = try WorkoutActivityRecorder().segments(
            for: workout,
            on: board,
            sessionSteps: [workout.steps[0], futureStep],
            elapsed: 60
        )

        XCTAssertEqual(records.map(\.stepID), ["step"])
        XCTAssertEqual(records.map(\.durationSeconds), [60])
    }

    func testEarlyRecordingWithZeroElapsedOmitsAllActivity() throws {
        let workout = plan([
            WorkoutSegment(kind: .work, target: .selfSelected, timing: .fixed, duration: 60)
        ])

        let records = try WorkoutActivityRecorder().segments(
            for: workout,
            on: board,
            elapsed: 0
        )

        XCTAssertTrue(records.isEmpty)
    }

    func testEarlyRecordingPreservesObservedStopwatchDuration() throws {
        let workout = plan([
            WorkoutSegment(kind: .work, target: .selfSelected, timing: .stopwatch, duration: nil)
        ])
        let key = WorkoutActivitySegmentKey(stepID: "step", segmentIndex: 0)

        let records = try WorkoutActivityRecorder().segments(
            for: workout,
            on: board,
            stopwatchDurations: [key: 3.25],
            elapsed: 12
        )

        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.durationSeconds, 3.25)
    }

    func testEarlyRecordingDoesNotInventUnobservedStopwatchDuration() throws {
        let workout = plan([
            WorkoutSegment(kind: .work, target: .selfSelected, timing: .stopwatch, duration: nil)
        ])

        let records = try WorkoutActivityRecorder().segments(
            for: workout,
            on: board,
            elapsed: 12
        )

        XCTAssertEqual(records.count, 1)
        XCTAssertNil(records.first?.durationSeconds)
    }

    func testEarlyRecordingKeepsUndefinedWorkDurationUnknown() throws {
        let workout = plan([
            WorkoutSegment(kind: .work, target: .selfSelected, timing: .undefined, duration: nil)
        ])

        let records = try WorkoutActivityRecorder().segments(
            for: workout,
            on: board,
            elapsed: 12
        )

        XCTAssertEqual(records.count, 1)
        XCTAssertNil(records.first?.durationSeconds)
    }

    func testEarlyRecordingUsesDeclaredRestBoundaryAfterNonFixedWork() throws {
        for timing: WorkoutSegmentTiming in [.stopwatch, .undefined] {
            let workout = plan(timedWorkDuration: 20, [
                WorkoutSegment(kind: .work, target: .selfSelected, timing: timing, duration: nil),
                WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 40)
            ])
            let key = WorkoutActivitySegmentKey(stepID: "step", segmentIndex: 0)
            for elapsed: TimeInterval in [12, 20, 23] {
                let records = try WorkoutActivityRecorder().segments(
                    for: workout, on: board,
                    stopwatchDurations: [key: 3.25], elapsed: elapsed
                )

                XCTAssertEqual(records.first?.durationSeconds, timing == .stopwatch ? 3.25 : nil)
                if elapsed == 23 {
                    XCTAssertEqual(records.map(\.kind), [.work, .rest])
                    XCTAssertEqual(records.last?.durationSeconds, 3)
                } else {
                    XCTAssertEqual(records.map(\.kind), [.work])
                }
            }
        }
    }

    func testEarlyRecordingOmitsRestWithoutDeclaredNonFixedWorkBoundary() throws {
        for timing: WorkoutSegmentTiming in [.stopwatch, .undefined] {
            let workout = plan([
                WorkoutSegment(kind: .work, target: .selfSelected, timing: timing, duration: nil),
                WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 40)
            ])
            let key = WorkoutActivitySegmentKey(stepID: "step", segmentIndex: 0)
            for observations: [WorkoutActivitySegmentKey: TimeInterval] in [[:], [key: 3.25]] {
                let records = try WorkoutActivityRecorder().segments(
                    for: workout, on: board,
                    stopwatchDurations: observations, elapsed: 50
                )

                XCTAssertEqual(records.map(\.kind), [.work])
                XCTAssertEqual(records.first?.durationSeconds, timing == .stopwatch ? observations[key] : nil)
            }
        }
    }

    func testEarlyRecordingRejectsInvalidDeclaredNonFixedWorkBoundary() throws {
        for boundary: TimeInterval in [-1, 0, 61, .infinity, .nan] {
            let workout = plan(timedWorkDuration: boundary, [
                WorkoutSegment(kind: .work, target: .selfSelected, timing: .undefined, duration: nil),
                WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 40)
            ])

            let records = try WorkoutActivityRecorder().segments(for: workout, on: board, elapsed: 23)

            XCTAssertEqual(records.map(\.kind), [.work])
            XCTAssertNil(records.first?.durationSeconds)
        }
    }

    func testEarlyRecordingDoesNotUseDeclaredRestBoundaryToReachAnotherWorkSegment() throws {
        let workout = plan(timedWorkDuration: 20, [
            WorkoutSegment(kind: .work, target: .selfSelected, timing: .undefined, duration: nil),
            WorkoutSegment(kind: .work, target: .selfSelected, timing: .fixed, duration: 10),
            WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 40)
        ])

        let records = try WorkoutActivityRecorder().segments(for: workout, on: board, elapsed: 23)

        XCTAssertEqual(records.map(\.kind), [.work])
        XCTAssertNil(records.first?.durationSeconds)
    }

    func testEarlyRecordingNonFixedRestBoundaryIncludesStepOffset() throws {
        let workout = plan(timedWorkDuration: 20, [
            WorkoutSegment(kind: .work, target: .selfSelected, timing: .stopwatch, duration: nil),
            WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 40)
        ])
        let preceding = WorkoutStep(
            id: "preceding", number: 1, title: "Hang", instruction: "", accessory: "",
            duration: 10, phase: .hang,
            segments: [WorkoutSegment(kind: .work, target: .selfSelected, timing: .fixed, duration: 10)]
        )
        let key = WorkoutActivitySegmentKey(stepID: "step", segmentIndex: 0)

        let records = try WorkoutActivityRecorder().segments(
            for: workout, on: board, stopwatchDurations: [key: 3.25],
            sessionSteps: [preceding, workout.steps[0]], elapsed: 33
        )

        XCTAssertEqual(records.map(\.stepID), ["preceding", "step", "step"])
        XCTAssertEqual(records.map(\.kind), [.work, .work, .rest])
        XCTAssertEqual(records.map(\.durationSeconds), [10, 3.25, 3])
    }

    func testEarlyRecordingUnknownSegmentBoundaryPreservesFollowingStepOffset() throws {
        let workout = plan([
            WorkoutSegment(kind: .work, target: .selfSelected, timing: .stopwatch, duration: nil),
            WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 40)
        ])
        let following = WorkoutStep(
            id: "following", number: 2, title: "Hang", instruction: "", accessory: "",
            duration: 20, phase: .hang,
            segments: [WorkoutSegment(kind: .work, target: .selfSelected, timing: .fixed, duration: 20)]
        )
        let key = WorkoutActivitySegmentKey(stepID: "step", segmentIndex: 0)

        let records = try WorkoutActivityRecorder().segments(
            for: workout, on: board, stopwatchDurations: [key: 3.25],
            sessionSteps: [workout.steps[0], following], elapsed: 63
        )

        XCTAssertEqual(records.map(\.stepID), ["step", "following"])
        XCTAssertEqual(records.map(\.kind), [.work, .work])
        XCTAssertEqual(records.map(\.durationSeconds), [3.25, 3])
    }

    func testCompletedRecordingPreservesRestAfterNonFixedWork() throws {
        for timing: WorkoutSegmentTiming in [.stopwatch, .undefined] {
            for boundary: TimeInterval? in [nil, 20] {
                let workout = plan(timedWorkDuration: boundary, [
                    WorkoutSegment(kind: .work, target: .selfSelected, timing: timing, duration: nil),
                    WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 40)
                ])
                let key = WorkoutActivitySegmentKey(stepID: "step", segmentIndex: 0)

                let records = try WorkoutActivityRecorder().segments(
                    for: workout, on: board, stopwatchDurations: [key: 3.25]
                )

                XCTAssertEqual(records.map(\.kind), [.work, .rest])
                XCTAssertEqual(records.first?.durationSeconds, timing == .stopwatch ? 3.25 : nil)
                XCTAssertEqual(records.last?.durationSeconds, 40)
            }
        }
    }

    func testEarlyRecordingKeepsPerformedTaskSelectionWithoutInventingTaskDuration() throws {
        let workout = plan([
            WorkoutSegment(
                kind: .work,
                target: .tasks([
                    [.init(), .init()],
                    [.init(side: .right)]
                ]),
                timing: .fixed,
                duration: 60
            )
        ])

        let records = try WorkoutActivityRecorder().segments(
            for: workout,
            on: board,
            performedTaskIndicesByStepID: ["step": [1]],
            elapsed: 12
        )

        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.target, .selfSelected)
        XCTAssertEqual(records.first?.handUse, .single)
        XCTAssertEqual(records.first?.side, .right)
        XCTAssertNil(records.first?.durationSeconds)
    }

    func testEarlyRecordingMetadataOmitsUnreachedActivity() throws {
        let workout = plan([
            WorkoutSegment(kind: .work, target: .selfSelected, timing: .fixed, duration: 10),
            WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 50)
        ])

        let metadata = try WorkoutActivityRecorder().metadata(
            for: workout,
            on: board,
            elapsed: 6
        )

        XCTAssertEqual(metadata.segments.count, 1)
        XCTAssertEqual(metadata.segments.first?.kind, .work)
        XCTAssertEqual(metadata.segments.first?.durationSeconds, 6)
    }

    func testActivityIntervalsOmitWhollySkippedFixedWorkAndRest() throws {
        let workout = plan([
            WorkoutSegment(kind: .work, target: .selfSelected, timing: .fixed, duration: 10),
            WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 20),
            WorkoutSegment(kind: .work, target: .selfSelected, timing: .fixed, duration: 10),
            WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 20)
        ])

        let records = try WorkoutActivityRecorder().segments(
            for: workout, on: board, elapsed: 60,
            activityIntervals: [2..<5, 40..<46]
        )

        XCTAssertEqual(records.map(\.kind), [.work, .rest])
        XCTAssertEqual(records.map(\.durationSeconds), [3, 6])
        XCTAssertEqual(records.first?.target, .selfSelected)
        XCTAssertNil(records.last?.target)
    }

    func testActivityIntervalsClipPartiallyPerformedFixedWorkAndRest() throws {
        let workout = plan([
            WorkoutSegment(kind: .work, target: .selfSelected, timing: .fixed, duration: 10),
            WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 50)
        ])

        let records = try WorkoutActivityRecorder().segments(
            for: workout, on: board, activityIntervals: [5..<13]
        )

        XCTAssertEqual(records.map(\.kind), [.work, .rest])
        XCTAssertEqual(records.map(\.durationSeconds), [5, 3])
    }

    func testActivityIntervalsRetainLaterPerformedStepAfterBackwardNavigation() throws {
        let workout = plan([
            WorkoutSegment(kind: .work, target: .selfSelected, timing: .fixed, duration: 60)
        ])
        let following = WorkoutStep(
            id: "following", number: 2, title: "Following", instruction: "", accessory: "",
            duration: 20, phase: .hang,
            segments: [WorkoutSegment(kind: .work, target: .selfSelected, timing: .fixed, duration: 20)]
        )

        let records = try WorkoutActivityRecorder().segments(
            for: workout, on: board, sessionSteps: [workout.steps[0], following],
            elapsed: 3, activityIntervals: [60..<66, 0..<3]
        )

        XCTAssertEqual(records.map(\.stepID), ["step", "following"])
        XCTAssertEqual(records.map(\.durationSeconds), [3, 6])
    }

    func testActivityIntervalsSumRepeatedVisitsInsteadOfTheirUnion() throws {
        let workout = plan([
            WorkoutSegment(kind: .work, target: .selfSelected, timing: .fixed, duration: 10),
            WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 50)
        ])

        let records = try WorkoutActivityRecorder().segments(
            for: workout, on: board,
            activityIntervals: [0..<8, 0..<6, 12..<15, 11..<13]
        )

        XCTAssertEqual(records.map(\.kind), [.work, .rest])
        XCTAssertEqual(records.map(\.durationSeconds), [14, 5])
    }

    func testActivityIntervalsPreserveVisitedStopwatchObservationAndOmitUnvisitedStep() throws {
        let workout = plan([
            WorkoutSegment(kind: .work, target: .selfSelected, timing: .stopwatch, duration: nil)
        ])
        let following = WorkoutStep(
            id: "following", number: 2, title: "Following", instruction: "", accessory: "",
            duration: 20, phase: .hang,
            segments: [WorkoutSegment(kind: .work, target: .selfSelected, timing: .stopwatch, duration: nil)]
        )
        let observations: [WorkoutActivitySegmentKey: TimeInterval] = [
            .init(stepID: "step", segmentIndex: 0): 3.25
        ]

        let records = try WorkoutActivityRecorder().segments(
            for: workout, on: board, stopwatchDurations: observations,
            sessionSteps: [workout.steps[0], following], activityIntervals: [4..<6]
        )

        XCTAssertEqual(records.map(\.stepID), ["step"])
        XCTAssertEqual(records.map(\.durationSeconds), [3.25])
    }

    func testObservedStopwatchActivitySurvivesPausedClockAndBackwardElapsed() throws {
        let workout = plan([
            WorkoutSegment(kind: .work, target: .selfSelected, timing: .stopwatch, duration: nil)
        ])
        let followingSteps = [("following", 2), ("zero", 3)].map { id, number in
            WorkoutStep(
                id: id, number: number, title: id, instruction: "", accessory: "",
                duration: 20, phase: .hang,
                segments: [WorkoutSegment(kind: .work, target: .selfSelected, timing: .stopwatch, duration: nil)]
            )
        }
        let observations: [WorkoutActivitySegmentKey: TimeInterval] = [
            .init(stepID: "following", segmentIndex: 0): 9.5,
            .init(stepID: "zero", segmentIndex: 0): 0
        ]

        let records = try WorkoutActivityRecorder().segments(
            for: workout, on: board, stopwatchDurations: observations,
            sessionSteps: [workout.steps[0]] + followingSteps,
            elapsed: 0, activityIntervals: []
        )

        XCTAssertEqual(records.map(\.stepID), ["following"])
        XCTAssertEqual(records.map(\.durationSeconds), [9.5])
    }

    func testActivityIntervalsRestOnlyVisitDoesNotRecordNonFixedWork() throws {
        for timing: WorkoutSegmentTiming in [.undefined, .stopwatch] {
            let workout = plan(timedWorkDuration: 20, [
                WorkoutSegment(kind: .work, target: .selfSelected, timing: timing, duration: nil),
                WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 40)
            ])
            let key = WorkoutActivitySegmentKey(stepID: "step", segmentIndex: 0)

            let records = try WorkoutActivityRecorder().segments(
                for: workout, on: board, stopwatchDurations: [key: 0],
                activityIntervals: [23..<28]
            )

            XCTAssertEqual(records.map(\.kind), [.rest])
            XCTAssertEqual(records.map(\.durationSeconds), [5])
            XCTAssertNil(records.first?.target)
        }
    }

    func testActivityIntervalsDoNotInventRestBoundaryAfterUnknownWork() throws {
        for timing: WorkoutSegmentTiming in [.undefined, .stopwatch] {
            let workout = plan([
                WorkoutSegment(kind: .work, target: .selfSelected, timing: timing, duration: nil),
                WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 40)
            ])
            let key = WorkoutActivitySegmentKey(stepID: "step", segmentIndex: 0)

            let records = try WorkoutActivityRecorder().segments(
                for: workout, on: board, stopwatchDurations: [key: 3.25],
                activityIntervals: [23..<28]
            )

            XCTAssertEqual(records.map(\.kind), [.work])
            XCTAssertEqual(records.first?.durationSeconds, timing == .stopwatch ? 3.25 : nil)
        }
    }

    func testActivityIntervalsPropagateThroughMetadata() throws {
        let workout = plan([
            WorkoutSegment(kind: .work, target: .selfSelected, timing: .fixed, duration: 10),
            WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 50)
        ])

        let metadata = try WorkoutActivityRecorder().metadata(
            for: workout, on: board, elapsed: 60, activityIntervals: [20..<26]
        )

        XCTAssertEqual(metadata.segments.map(\.kind), [.rest])
        XCTAssertEqual(metadata.segments.map(\.durationSeconds), [6])
    }

    func testEmptyActivityIntervalsOmitAllActivityWithoutStopwatchObservation() throws {
        let workout = plan(timedWorkDuration: 20, [
            WorkoutSegment(kind: .work, target: .selfSelected, timing: .stopwatch, duration: nil),
            WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 40)
        ])
        let metadata = try WorkoutActivityRecorder().metadata(
            for: workout, on: board,
            elapsed: 60, activityIntervals: []
        )

        XCTAssertTrue(metadata.segments.isEmpty)
    }

    func testCompletedLiftRepetitionsRetainWorkWithoutInventingClockDuration() throws {
        let workout = plan(action: .loadedLift, repetitions: 3, timedWorkDuration: 10, [
            WorkoutSegment(kind: .work, target: .selfSelected, timing: .fixed, duration: 10),
            WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 50)
        ])
        let cases: [(
            completedRepetitions: Int,
            activityIntervals: [Range<TimeInterval>],
            expectedKinds: [WorkoutSegmentKind],
            expectedDurations: [TimeInterval?]
        )] = [
            (2, [], [.work], [nil]),
            (0, [], [], []),
            (2, [4..<6], [.work], [2])
        ]

        for testCase in cases {
            let measurement = WorkoutStepMeasurement(
                stepID: "step", plannedActiveDuration: 10, intervals: [],
                peakLoadKGF: nil, sampleCount: 0, status: .unmeasured,
                action: .loadedLift, repetitions: 3,
                completedRepetitions: testCase.completedRepetitions
            )

            let metadata = try WorkoutActivityRecorder().metadata(
                for: workout, on: board, stepMeasurements: [measurement],
                elapsed: 0, activityIntervals: testCase.activityIntervals
            )

            XCTAssertEqual(metadata.segments.map(\.kind), testCase.expectedKinds)
            XCTAssertEqual(metadata.segments.map(\.durationSeconds), testCase.expectedDurations)
        }
    }

    func testStopwatchWorkWithoutObservedDurationIsNil() throws {
        let workout = plan([
            WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([ContactRequirement()]),
                timing: .stopwatch,
                duration: nil
            )
        ])

        let records = try WorkoutActivityRecorder().segments(for: workout, on: board)

        XCTAssertNil(records[0].durationSeconds)
    }

    func testUndefinedWorkDurationIsNil() throws {
        let workout = plan([
            WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([.edge(depth: .range(.init(minimum: 21, maximum: 21)))]),
                timing: .undefined,
                duration: 30
            )
        ])

        let records = try WorkoutActivityRecorder().segments(for: workout, on: board)

        XCTAssertNil(records[0].durationSeconds)
    }

    func testResolvedContactsStayInCanonicalBoardOrder() throws {
        let workout = plan([
            WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([.edge(depth: .range(.init(minimum: 21, maximum: 21)))]),
                timing: .fixed,
                duration: 10
            )
        ])

        let records = try WorkoutActivityRecorder().segments(for: workout, on: board)

        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(
            records[0].target?.resolvedContactSnapshot?.contactIDs,
            ["edge-left"]
        )
    }

    func testOneRequirementProducesOneSnapshotAcrossContactDescriptors() throws {
        let workout = plan([
            WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([ContactRequirement()]),
                timing: .fixed,
                duration: 10
            )
        ])

        let records = try WorkoutActivityRecorder().segments(for: workout, on: board)

        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(
            records[0].target?.resolvedContactSnapshot?.contactIDs,
            ["jug-center"]
        )
    }

    func testRepeatedSourceSegmentsRemainDistinct() throws {
        let repeated = WorkoutSegment(
            kind: .work,
            target: .fromLegacyTargets([.edge(depth: .range(.init(minimum: 21, maximum: 21)))]),
            timing: .fixed,
            duration: 5
        )
        let workout = plan([repeated, repeated])

        let records = try WorkoutActivityRecorder().segments(for: workout, on: board)

        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(records[0], records[1])
    }

    func testVersionTwoJSONRoundTripsAndOmitsNilOptionalFields() throws {
        let metadata = WorkoutActivityMetadata(
            segments: [
                RecordedActivitySegment(
                    stepID: "step",
                    stepNumber: 1,
                    kind: .rest,
                    target: nil,
                    durationSeconds: nil
                )
            ]
        )

        let json: String = try WorkoutActivityRecorder().json(for: metadata)

        XCTAssertEqual(
            json,
            #"{"segments":[{"kind":"rest","stepID":"step","stepNumber":1}],"version":3}"#
        )
        let decoded = try JSONDecoder().decode(
            WorkoutActivityMetadata.self,
            from: Data(json.utf8)
        )
        XCTAssertEqual(decoded, metadata)
        XCTAssertEqual(decoded.version, 3)
        XCTAssertFalse(json.contains("durationSeconds"))
        XCTAssertFalse(json.contains("target"))
    }

    func testWorkSegmentWithoutExplicitTargetCannotBeEncoded() {
        let metadata = WorkoutActivityMetadata(
            segments: [
                RecordedActivitySegment(
                    stepID: "step",
                    stepNumber: 1,
                    kind: .work,
                    target: nil,
                    durationSeconds: 7
                )
            ]
        )

        XCTAssertThrowsError(try WorkoutActivityRecorder().json(for: metadata)) { error in
            guard case let EncodingError.invalidValue(_, context) = error else {
                return XCTFail("Expected explicit-target encoding rejection, got \(error)")
            }
            XCTAssertTrue(context.debugDescription.contains("explicit target"))
        }
    }

    func testMeasuredStepIsExportedOnceAlongsideDescriptorSegments() throws {
        let workout = plan([
            WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([.kind(.edge)]),
                timing: .fixed,
                duration: 10
            )
        ])
        let measurement = WorkoutStepMeasurement(
            stepID: "step",
            plannedActiveDuration: 10,
            intervals: [LoadInterval(start: 1, end: 4.5)],
            peakLoadKGF: 37.25,
            sampleCount: 20,
            status: .measured
        )

        let metadata = try WorkoutActivityRecorder().metadata(
            for: workout,
            on: board,
            stepMeasurements: [measurement]
        )

        XCTAssertEqual(metadata.segments.count, 1)
        XCTAssertEqual(
            metadata.measurements,
            [
                RecordedActivityStepMeasurement(
                    stepID: "step",
                    peakLoadKGF: 37.25,
                    actualLoadedDurationSeconds: 3.5
                )
            ]
        )
    }

    func testUnmeasuredStepOmitsMeasurementCollection() throws {
        let workout = plan([
            WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([.kind(.edge)]),
                timing: .fixed,
                duration: 10
            )
        ])
        let measurement = WorkoutStepMeasurement(
            stepID: "step",
            plannedActiveDuration: 10,
            intervals: [],
            peakLoadKGF: nil,
            sampleCount: 0,
            status: .unmeasured
        )

        let metadata = try WorkoutActivityRecorder().metadata(
            for: workout,
            on: board,
            stepMeasurements: [measurement]
        )

        XCTAssertNil(metadata.measurements)
    }

    func testUnresolvedTargetThrowsItsSegmentKey() {
        let workout = plan([
            WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([ContactRequirement(
                    kind: .edge,
                    shape: .round
                )]),
                timing: .fixed,
                duration: 1
            )
        ])

        XCTAssertThrowsError(
            try WorkoutActivityRecorder().segments(for: workout, on: board)
        ) { error in
            XCTAssertEqual(
                error as? WorkoutActivityRecordingError,
                .unresolvedTarget(stepID: "step", segmentIndex: 0)
            )
        }
    }

    func testPartiallyUnresolvedMultiTargetThrowsItsSegmentKey() {
        let workout = plan([
            WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([
                    .kind(.jug),
                    ContactRequirement(
                        kind: .edge,
                        shape: .round
                    )
                ]),
                timing: .fixed,
                duration: 10
            )
        ])

        XCTAssertThrowsError(
            try WorkoutActivityRecorder().segments(for: workout, on: board)
        ) { error in
            XCTAssertEqual(
                error as? WorkoutActivityRecordingError,
                .unresolvedTarget(stepID: "step", segmentIndex: 0)
            )
        }
    }

    func testInvalidObservedDurationsThrowTheirSegmentKey() {
        let workout = plan([
            WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([.kind(.edge)]),
                timing: .stopwatch,
                duration: nil
            )
        ])
        let key = WorkoutActivitySegmentKey(stepID: "step", segmentIndex: 0)

        for invalidDuration in [-1.0, .infinity, .nan] {
            XCTAssertThrowsError(
                try WorkoutActivityRecorder().segments(
                    for: workout,
                    on: board,
                    stopwatchDurations: [key: invalidDuration]
                )
            ) { error in
                XCTAssertEqual(
                    error as? WorkoutActivityRecordingError,
                    .invalidObservedDuration(key)
                )
            }
        }
    }

    func testAppStoreResolutionInfersGeometricThreeFingerPocketPair() {
        let defaults = makeDefaults()
        let store = AppStore(
            healthKitService: HealthWorkoutSavingSpy(),
            workoutSessionStore: makeSessionStore(defaults: defaults),
            defaults: defaults
        )

        XCTAssertEqual(
            store.contactIDs(
                for: step(targets: [ContactRequirement(
                    kind: .pocket,
                    depth: .range(.init(minimum: 29, maximum: 29)),
                    fingerCapacity: 3,
                    selection: .bilateralPair
                )]),
                on: BoardCatalog.defaultBoard
            ),
            ["pocket-29-three-left", "pocket-29-three-right"]
        )
    }

    func testActivityRecordingSelectsNearestSemanticContactForSingleHandStep() throws {
        let board = portableBoard(handCapacity: nil, secondSide: .left)
        let workout = portablePlan(handUse: .single, side: .left)

        XCTAssertEqual(
            try WorkoutActivityRecorder().segments(for: workout, on: board)
                .first?.target?.resolvedContactSnapshot?.contactIDs,
            ["left-b"]
        )
    }

    func testActivityRecordingSingleHandStepUsesSideMetadataForSelection() throws {
        let board = BoardRevision(
            id: "paired-portable-board",
            revisionID: "test-fixture",
            manufacturer: "Fixture",
            name: "Paired portable board",
            subtitle: "",
            dimensions: "",
            aspectRatio: 1,
            equipmentObjects: [.init(id: "left"), .init(id: "right")],
            contacts: [
                PhysicalContact(id: "left-a", equipmentObjectID: "left", name: "Left", kind: .pocket, handCapacity: 1, side: .left),
                PhysicalContact(id: "right-a", equipmentObjectID: "right", name: "Right", kind: .pocket, handCapacity: 1, side: .right)
            ],
            productURL: URL(string: "https://example.com/paired-portable")!,
            photoAssetName: nil,
            presentations: [
                BoardPresentation(
                    id: "primary",
                    name: "Primary",
                    aspectRatio: 1,
                    isDefault: true,
                    media: .raster(BoardRasterMedia(
                        assetPath: "",
                        contactGeometry: [
                            "left-a": [testPiece(id: "left-a", x: 0)],
                            "right-a": [testPiece(id: "right-a", x: 0.9)]
                        ]
                    ))
                )
            ]
        )
        let workout = portablePlan(handUse: .single, side: .right, boardID: board.id)

        let records = try WorkoutActivityRecorder().segments(for: workout, on: board)

        XCTAssertEqual(
            records.map { $0.target?.resolvedContactSnapshot?.contactIDs },
            [["right-a"]]
        )
    }

    func testActivityRecordingRejectsDoubleHandPairOnOneSideOfBoard() {
        let board = portableBoard(handCapacity: 2)
        let workout = portablePlan(handUse: .double, side: .both)

        XCTAssertThrowsError(try WorkoutActivityRecorder().segments(for: workout, on: board))
    }

    func testFixedSingleHandWorkAndRestOnOneHandedBoardRecordWithoutHandChoice() throws {
        let board = oneHandedRecordingBoard()
        let workPlan = portablePlan(handUse: .single, side: .left, boardID: board.id)
        for restHandUse in [WorkoutHandUse.double, .either] {
            let rest = WorkoutStep(
                id: "portable-rest",
                number: 2,
                title: "Rest",
                instruction: "",
                accessory: "",
                duration: 30,
                phase: .rest,
                segments: [WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 30)],
                handUse: restHandUse,
                side: .both
            )
            let workout = TrainingPlan(
                id: workPlan.id,
                title: workPlan.title,
                subtitle: workPlan.subtitle,
                level: workPlan.level,
                sourceLabel: workPlan.sourceLabel,
                sourceURL: workPlan.sourceURL,
                provenance: workPlan.provenance,
                boardID: workPlan.boardID,
                steps: workPlan.steps + [rest]
            )
            XCTAssertFalse(WorkoutSessionHandResolver.needsHandChoice(plan: workout, board: board))

            let records = try WorkoutActivityRecorder().segments(for: workout, on: board)

            XCTAssertEqual(records.map(\.stepID), ["portable-step", "portable-rest"])
            XCTAssertEqual(records.map(\.kind), [.work, .rest])
            XCTAssertEqual(records.map(\.durationSeconds), [10, 30])
            XCTAssertEqual(records[0].handUse, .single)
            XCTAssertEqual(records[0].side, .left)
            XCTAssertEqual(records[0].target?.resolvedContactSnapshot?.contactIDs, ["one-handed-pocket"])
            XCTAssertNil(records[1].target)
            XCTAssertNil(records[1].handUse)
            XCTAssertNil(records[1].side)
        }
    }

    func testEitherHandActivityRequiresAChoiceAndRecordsTheSelectedRightHand() throws {
        let board = portableBoard(handCapacity: 1)
        let workout = portablePlan(handUse: .either, side: .both)
        let recorder = WorkoutActivityRecorder()

        XCTAssertThrowsError(try recorder.segments(for: workout, on: board)) { error in
            XCTAssertEqual(
                error as? WorkoutActivityRecordingError,
                .handSideRequired(stepID: "portable-step")
            )
        }

        let records = try recorder.segments(
            for: workout,
            on: board,
            selectedHandSide: .right
        )
        let record = try XCTUnwrap(records.first)
        XCTAssertEqual(record.handUse, .single)
        XCTAssertEqual(record.side, .right)
        XCTAssertEqual(record.target?.resolvedContactSnapshot?.contactIDs, ["left-b"])
        XCTAssertEqual(
            try JSONDecoder().decode(
                WorkoutActivityMetadata.self,
                from: JSONEncoder().encode(WorkoutActivityMetadata(segments: [record]))
            ).segments.first?.side,
            .right
        )
    }

    func testEitherHandActivityRecordsLeftRightPreferenceLikeSelectedHandSide() throws {
        let board = portableBoard(handCapacity: 1)
        let workout = portablePlan(handUse: .either, side: .both)
        let recorder = WorkoutActivityRecorder()

        let left = try XCTUnwrap(
            try recorder.segments(for: workout, on: board, handPreference: .left).first
        )
        XCTAssertEqual(left.handUse, .single)
        XCTAssertEqual(left.side, .left)

        let right = try XCTUnwrap(
            try recorder.segments(for: workout, on: board, handPreference: .right).first
        )
        XCTAssertEqual(right.handUse, .single)
        XCTAssertEqual(right.side, .right)
        XCTAssertEqual(right.target?.resolvedContactSnapshot?.contactIDs, ["left-b"])
    }

    func testEitherHandActivityRecordsBothPreferenceAsDoubleBoth() throws {
        let board = portableBoard(handCapacity: 1)
        let workout = portablePlan(handUse: .either, side: .both)

        let records = try WorkoutActivityRecorder().segments(
            for: workout,
            on: board,
            handPreference: .both
        )
        let record = try XCTUnwrap(records.first)
        XCTAssertEqual(record.handUse, .double)
        XCTAssertEqual(record.side, .both)
        XCTAssertEqual(record.stepID, "portable-step")
        XCTAssertEqual(
            record.target?.resolvedContactSnapshot?.requirement.selection,
            .single
        )
    }

    func testEitherHandActivityRecordsAlternateAsExpandedLeftThenRightSteps() throws {
        let board = portableBoard(handCapacity: 1)
        let workout = portablePlan(handUse: .either, side: .both)

        let records = try WorkoutActivityRecorder().segments(
            for: workout,
            on: board,
            handPreference: .alternate
        )

        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(records.map(\.stepID), ["portable-step.left", "portable-step.right"])
        XCTAssertEqual(records.map(\.stepNumber), [1, 2])
        XCTAssertEqual(records.map(\.handUse), [.single, .single])
        XCTAssertEqual(records.map(\.side), [.left, .right])
    }

    func testSessionStepsArePreferredSourceOfTruthOverUnresolvedPlanSteps() throws {
        let board = portableBoard(handCapacity: 1)
        let workout = portablePlan(handUse: .either, side: .both)
        let sessionSteps = WorkoutSessionHandResolver.sessionSteps(
            from: workout.steps,
            preference: .alternate,
            boardIsOneHanded: board.isOneHanded
        )

        // Without sessionSteps/handPreference this would throw handSideRequired.
        let records = try WorkoutActivityRecorder().segments(
            for: workout,
            on: board,
            sessionSteps: sessionSteps
        )

        XCTAssertEqual(records.map(\.stepID), ["portable-step.left", "portable-step.right"])
        XCTAssertEqual(records.map(\.side), [.left, .right])
    }

    func testDoubleHandWorkOnOneHandedBoardRecordsThroughNormalizedSegmentTargets() throws {
        let board = oneHandedRecordingBoard()
        let requirement = ContactRequirement.kind(.pocket, selection: .bilateralPair)
        let workout = TrainingPlan(
            id: "one-handed-plan",
            title: "One-handed plan",
            subtitle: "",
            level: "",
            sourceLabel: "",
            sourceURL: URL(string: "https://example.com/one-handed-plan")!,
            provenance: .adapted,
            boardID: board.id,
            steps: [
                WorkoutStep(
                    id: "one-handed-step",
                    number: 1,
                    title: "One-handed step",
                    instruction: "",
                    accessory: "",
                    duration: 10,
                    phase: .hang,
                    segments: [WorkoutSegment(kind: .work, target: .fromLegacyTargets([requirement]), timing: .fixed, duration: 10)],
                    handUse: .double,
                    side: .both
                )
            ]
        )

        let records = try WorkoutActivityRecorder().segments(
            for: workout,
            on: board,
            selectedHandSide: .left
        )

        let record = try XCTUnwrap(records.first)
        XCTAssertEqual(record.handUse, .single)
        XCTAssertEqual(record.side, .left)
        XCTAssertEqual(record.target?.resolvedContactSnapshot?.contactIDs, ["one-handed-pocket"])
        XCTAssertEqual(
            record.target?.resolvedContactSnapshot?.requirement.selection,
            .single
        )
    }

    func testIsIncompatibleWithBilateralStepOnOneHandedBoard() throws {
        let board = oneHandedRecordingBoard()
        let requirement = ContactRequirement.kind(.pocket, selection: .bilateralPair)
        let workout = TrainingPlan(
            id: "one-handed-plan",
            title: "One-handed plan",
            subtitle: "",
            level: "",
            sourceLabel: "",
            sourceURL: URL(string: "https://example.com/one-handed-plan")!,
            provenance: .adapted,
            boardID: board.id,
            steps: [
                WorkoutStep(
                    id: "one-handed-step",
                    number: 1,
                    title: "One-handed step",
                    instruction: "",
                    accessory: "",
                    duration: 10,
                    phase: .hang,
                    segments: [WorkoutSegment(kind: .work, target: .fromLegacyTargets([requirement]), timing: .fixed, duration: 10)],
                    handUse: .double,
                    side: .both
                )
            ]
        )

        let store = AppStore(
            healthKitService: WorkoutHealthStoreSpy(),
            workoutSessionStore: makeSessionStore(defaults: makeHealthConnectedDefaults()),
            defaults: makeHealthConnectedDefaults()
        )
        store.selectBoard(board)

        XCTAssertFalse(
            store.isIncompatible(workout, on: board),
            "A .double step on a one-handed board should NOT be incompatible after resolution normalizes targets"
        )
    }

    func testActivityRecordingRejectsNonGeometricDoubleHandPairWithoutCapacity() {
        let board = portableBoard(
            id: "new-single-object-board",
            handCapacity: nil
        )
        let workout = portablePlan(handUse: .double, side: .both, boardID: board.id)

        XCTAssertThrowsError(try WorkoutActivityRecorder().segments(for: workout, on: board))
    }

    func testActivityRecordingDoesNotSpecialCaseBoardIDsForDoubleHandPairs() {
        let board = portableBoard(id: "beastmaker-1000", handCapacity: nil)
        let workout = portablePlan(handUse: .double, side: .both, boardID: board.id)

        XCTAssertThrowsError(try WorkoutActivityRecorder().segments(for: workout, on: board))
    }

    func testSevenThreeRepeatersRecordSourceWorkWithoutAppSelectedTargets() throws {
        let plan = CanonicalPlanSourceFixture.plan("research.seven-three-repeaters")
        let board = BoardCatalog.defaultBoard
        let repeaterSteps = plan.steps.filter { $0.id.hasPrefix("repeaters-grip-") }
        let workSteps = repeaterSteps.filter { $0.phase == .hang }
        let interRepRestSteps = workSteps.filter { $0.restDuration == 3 }
        let seriesRecoverySteps = repeaterSteps.filter {
            $0.phase == .rest &&
                $0.id.contains("-series-") &&
                $0.id.hasSuffix("-recovery")
        }
        let setRecoverySteps = repeaterSteps.filter {
            $0.id.hasSuffix("set-1-recovery")
        }

        XCTAssertEqual(workSteps.count, 84)
        XCTAssertEqual(interRepRestSteps.count, 72)
        XCTAssertTrue(interRepRestSteps.allSatisfy { $0.activeDuration == 7 })
        XCTAssertTrue(interRepRestSteps.allSatisfy { $0.restDuration == 3 })
        XCTAssertEqual(seriesRecoverySteps.count, 10)
        XCTAssertEqual(seriesRecoverySteps.map(\.duration), Array(repeating: 150, count: 10))
        XCTAssertEqual(setRecoverySteps.count, 1)
        XCTAssertEqual(setRecoverySteps.first?.duration, 360)
        XCTAssertTrue(
            workSteps.allSatisfy { !$0.workRequirements.isEmpty },
            "7/3 repeater titles prescribe concrete edge depths/finger capacities for highlighting"
        )

        let recordedWork = try WorkoutActivityRecorder()
            .segments(for: plan, on: board)
            .filter { $0.kind == .work }
        XCTAssertEqual(recordedWork.count, workSteps.count)
        XCTAssertTrue(
            recordedWork.allSatisfy {
                $0.target == .selfSelected || $0.target?.resolvedContactSnapshot != nil
            },
            "Board-agnostic source work resolves when possible, otherwise soft-falls to self-selected"
        )
    }

    func testExactBoardCompletionRecordsObservedSegmentsAndLocalCompletion() {
        let service = HealthWorkoutSavingSpy()
        let workoutSaved = expectation(description: "HealthKit workout save")
        service.onSave = {
            workoutSaved.fulfill()
        }
        let defaults = makeHealthConnectedDefaults()
        let store = AppStore(
            healthKitService: service,
            workoutSessionStore: makeSessionStore(defaults: defaults),
            defaults: defaults
        )
        let localCompletionPublished = expectation(description: "Local completion published")
        let completionObservation = store.$workoutHistory
            .map(\.sessionCount)
            .filter { $0 == 1 }
            .first()
            .sink { _ in
                localCompletionPublished.fulfill()
            }
        let workout = plan([
            WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([.edge(depth: .range(.init(minimum: 21, maximum: 21)))]),
                timing: .stopwatch,
                duration: nil
            )
        ])
        let key = WorkoutActivitySegmentKey(stepID: "step", segmentIndex: 0)
        let startDate = Date(timeIntervalSinceReferenceDate: 1_000)
        let endDate = Date(timeIntervalSinceReferenceDate: 1_012)

        store.markSessionComplete(
            workout,
            board: board,
            stopwatchDurations: [key: 8.75],
            startDate: startDate,
            endDate: endDate
        )

        wait(for: [workoutSaved, localCompletionPublished], timeout: 5)
        withExtendedLifetime(completionObservation) {}
        XCTAssertEqual(store.sessionsCompleted, 1)
        XCTAssertTrue(store.sessionHistory.isEmpty)
        XCTAssertEqual(store.lastSessionTitle, "Plan")
        XCTAssertNotNil(defaults.data(forKey: LocalWorkoutHistoryStore.defaultKey))
        XCTAssertEqual(service.savedWorkouts.count, 1)
        XCTAssertEqual(service.savedWorkouts[0].title, "Plan")
        XCTAssertEqual(service.savedWorkouts[0].startDate, startDate)
        XCTAssertEqual(service.savedWorkouts[0].endDate, endDate)
        XCTAssertEqual(service.savedWorkouts[0].boardID, board.id)
        XCTAssertEqual(service.savedWorkouts[0].boardName, board.name)
        XCTAssertEqual(service.savedWorkouts[0].activitySegments.count, 1)
        XCTAssertEqual(
            service.savedWorkouts[0].activitySegments[0].durationSeconds,
            8.75
        )
    }

    func testCompletionExportsMeasuredLoadThroughHealthKitSegments() {
        let service = HealthWorkoutSavingSpy()
        let defaults = makeHealthConnectedDefaults()
        let store = AppStore(
            healthKitService: service,
            workoutSessionStore: makeSessionStore(defaults: defaults),
            defaults: defaults
        )
        let workout = plan([
            WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([.kind(.edge)]),
                timing: .fixed,
                duration: 10
            )
        ])
        let startDate = Date(timeIntervalSinceReferenceDate: 1_000)
        let endDate = Date(timeIntervalSinceReferenceDate: 1_010)
        let session = WorkoutSessionRecord(
            id: UUID(),
            planID: workout.id,
            planTitle: workout.title,
            recordedAt: endDate,
            startDate: startDate,
            endDate: endDate,
            motherboardIdentifier: nil,
            batteryValue: nil,
            steps: [
                WorkoutStepMeasurement(
                    stepID: "step",
                    plannedActiveDuration: 10,
                    intervals: [LoadInterval(start: 1, end: 4.5)],
                    peakLoadKGF: 37.25,
                    sampleCount: 20,
                    status: .measured
                )
            ]
        )

        store.markSessionComplete(
            workout,
            board: board,
            stopwatchDurations: [:],
            startDate: startDate,
            endDate: endDate,
            session: session
        )

        guard waitUntil({ service.savedWorkouts.count == 1 }) else {
            return
        }
        XCTAssertEqual(
            service.savedWorkouts[0].activityMeasurements,
            [
                RecordedActivityStepMeasurement(
                    stepID: "step",
                    peakLoadKGF: 37.25,
                    actualLoadedDurationSeconds: 3.5
                )
            ]
        )
    }

    func testCompletionExportsOnlyExplicitActivityIntervalsToHealthKit() {
        let service = HealthWorkoutSavingSpy()
        let defaults = makeHealthConnectedDefaults()
        let store = AppStore(
            healthKitService: service,
            workoutSessionStore: makeSessionStore(defaults: defaults),
            defaults: defaults
        )
        let workout = plan([
            WorkoutSegment(kind: .work, target: .selfSelected, timing: .fixed, duration: 10),
            WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 50)
        ])

        store.markSessionComplete(
            workout, board: board, stopwatchDurations: [:],
            startDate: Date(timeIntervalSinceReferenceDate: 1_000),
            endDate: Date(timeIntervalSinceReferenceDate: 1_006),
            elapsed: 60, activityIntervals: [20..<26]
        )

        guard waitUntil({ service.savedWorkouts.count == 1 }) else { return }
        XCTAssertEqual(service.savedWorkouts[0].activitySegments.map(\.kind), [.rest])
        XCTAssertEqual(service.savedWorkouts[0].activitySegments.map(\.durationSeconds), [6])
    }

    func testPrimaryAppStoreInitializerStoresHistoryInSuppliedDefaults() {
        let defaults = makeDefaults()
        let store = AppStore(
            healthKitService: WorkoutHealthStoreSpy(),
            workoutSessionStore: makeSessionStore(defaults: defaults),
            defaults: defaults
        )
        let workout = plan([
            WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([.kind(.edge)]),
                timing: .fixed,
                duration: 8
            )
        ])

        store.markSessionComplete(
            workout,
            board: board,
            stopwatchDurations: [:],
            startDate: Date(timeIntervalSinceReferenceDate: 1_000),
            endDate: Date(timeIntervalSinceReferenceDate: 1_008)
        )

        waitUntil { store.sessionsCompleted == 1 }
        XCTAssertNotNil(defaults.data(forKey: LocalWorkoutHistoryStore.defaultKey))
    }

    func testLegacyCompletionUsesSelectedBoardAndNoStopwatchDurations() {
        let service = HealthWorkoutSavingSpy()
        let defaults = makeHealthConnectedDefaults()
        let store = AppStore(
            healthKitService: service,
            workoutSessionStore: makeSessionStore(defaults: defaults),
            defaults: defaults
        )
        store.selectBoard(board)
        let workout = plan([
            WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([.kind(.edge)]),
                timing: .stopwatch,
                duration: nil
            )
        ])

        store.markSessionComplete(
            workout,
            startDate: Date(timeIntervalSinceReferenceDate: 1_000),
            endDate: Date(timeIntervalSinceReferenceDate: 1_012)
        )

        guard waitUntil({ service.savedWorkouts.count == 1 }) else {
            return
        }
        XCTAssertEqual(service.savedWorkouts.count, 1)
        XCTAssertEqual(service.savedWorkouts[0].boardID, board.id)
        XCTAssertNil(service.savedWorkouts[0].activitySegments[0].durationSeconds)
    }

    func testRecorderFailureSurfacesErrorWithoutCallingHealthKit() {
        let service = HealthWorkoutSavingSpy()
        let defaults = makeDefaults()
        let store = AppStore(
            healthKitService: service,
            workoutSessionStore: makeSessionStore(defaults: defaults),
            defaults: defaults
        )
        let expectedError = "Session logged in Hang Ten, but Hang Ten could not match a workout activity to the selected board."
        let localCompletionPublished = expectation(description: "Local completion published")
        let completionObservation = store.$workoutHistory
            .map(\.sessionCount)
            .filter { $0 == 1 }
            .first()
            .sink { _ in
                localCompletionPublished.fulfill()
            }
        let recordingErrorPublished = expectation(description: "Recording error published")
        let errorObservation = store.$healthAuthorizationError
            .compactMap { $0 }
            .filter { $0 == expectedError }
            .first()
            .sink { _ in
                recordingErrorPublished.fulfill()
            }
        let workout = plan([
            WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([ContactRequirement(
                    kind: .edge,
                    shape: .round
                )]),
                timing: .fixed,
                duration: 10
            )
        ])
        store.markSessionComplete(
            workout,
            board: board,
            stopwatchDurations: [:],
            startDate: Date(timeIntervalSinceReferenceDate: 1_000),
            endDate: Date(timeIntervalSinceReferenceDate: 1_012)
        )

        wait(for: [localCompletionPublished, recordingErrorPublished], timeout: 5)
        withExtendedLifetime(completionObservation) {}
        withExtendedLifetime(errorObservation) {}
        XCTAssertEqual(
            store.healthAuthorizationError,
            expectedError
        )
        XCTAssertEqual(store.sessionsCompleted, 1)
        XCTAssertTrue(store.sessionHistory.isEmpty)
        XCTAssertEqual(store.lastSessionTitle, "Plan")
        XCTAssertTrue(service.savedWorkouts.isEmpty)
    }

    func testHealthKitMetadataContainsBoardAndVersionedActivityPayload() throws {
        let requirement = ContactRequirement.edge(depth: .range(.init(minimum: 21, maximum: 21)))
        let activitySegments = [
            RecordedActivitySegment(
                stepID: "step",
                stepNumber: 1,
                kind: .work,
                target: .resolvedContacts(
                    ResolvedContactSnapshot(
                        boardID: board.id,
                        revisionID: board.revisionID,
                        modelSHA256: nil,
                        requirement: requirement,
                        contactIDs: ["edge-left"]
                    )
                ),
                durationSeconds: 8.75
            )
        ]
        let activityMeasurements = [
            RecordedActivityStepMeasurement(
                stepID: "step",
                peakLoadKGF: 37.25,
                actualLoadedDurationSeconds: 3.5
            )
        ]

        let metadata = try HealthKitService.workoutMetadata(
            title: "Plan",
            boardID: board.id,
            boardName: board.name,
            activitySegments: activitySegments,
            activityMeasurements: activityMeasurements
        )

        XCTAssertEqual(metadata[HKMetadataKeyWorkoutBrandName] as? String, "Hang Ten")
        XCTAssertEqual(metadata["HangTen.PlanName"] as? String, "Plan")
        XCTAssertEqual(metadata["HangTen.BoardID"] as? String, board.id)
        XCTAssertEqual(metadata["HangTen.BoardName"] as? String, board.name)
        XCTAssertNil(metadata["HangTen.ActivitySegments"])
        let json = try XCTUnwrap(metadata["HangTen.ActivitySegments.v2"] as? String)
        let decoded = try JSONDecoder().decode(
            WorkoutActivityMetadata.self,
            from: Data(json.utf8)
        )
        XCTAssertEqual(
            json,
            #"{"measurements":[{"actualLoadedDurationSeconds":3.5,"peakLoadKGF":37.25,"stepID":"step"}],"segments":[{"durationSeconds":8.75,"kind":"work","stepID":"step","stepNumber":1,"target":{"kind":"resolvedContacts","resolution":{"boardID":"fixture.board","contactIDs":["edge-left"],"requirement":{"depth":{"range":{"maximum":21,"minimum":21}},"kind":"edge","selection":"single"},"revisionID":"test-fixture"}}}],"version":3}"#
        )
        XCTAssertEqual(
            decoded,
            WorkoutActivityMetadata(
                segments: activitySegments,
                measurements: activityMeasurements
            )
        )
    }

    func testLiteralVersionOnePayloadIsNotReinterpretedAsVersionTwo() {
        let json = #"{"segments":[{"holdIDs":[],"kind":"rest","stepID":"step","stepNumber":1}],"version":1}"#

        XCTAssertThrowsError(
            try JSONDecoder().decode(
                WorkoutActivityMetadata.self,
                from: Data(json.utf8)
            )
        )
    }

    func testVersionTwoPayloadRejectsProhibitedBareHoldFields() {
        let json = #"{"segments":[{"holdIDs":["edge"],"holdType":"edge","kind":"work","sizeMillimeters":20,"stepID":"step","stepNumber":1}],"version":2}"#

        XCTAssertThrowsError(
            try JSONDecoder().decode(
                WorkoutActivityMetadata.self,
                from: Data(json.utf8)
            )
        ) { error in
            guard case let DecodingError.dataCorrupted(context) = error else {
                return XCTFail("Expected strict segment-field rejection, got \(error)")
            }
            XCTAssertTrue(context.debugDescription.contains("Unsupported"))
        }
    }

    func testVersionTwoPayloadRejectsUnknownTopLevelLegacyField() {
        let json = #"{"segments":[],"version":2,"holdIDs":[]}"#

        XCTAssertThrowsError(
            try JSONDecoder().decode(
                WorkoutActivityMetadata.self,
                from: Data(json.utf8)
            )
        ) { error in
            guard case let DecodingError.dataCorrupted(context) = error else {
                return XCTFail("Expected strict metadata-field rejection, got \(error)")
            }
            XCTAssertTrue(context.debugDescription.contains("Unsupported workout activity metadata field holdIDs"))
        }
    }

    func testVersionTwoPayloadRejectsLegacyFieldNestedInContactSnapshot() {
        let json = #"{"segments":[{"kind":"work","stepID":"step","stepNumber":1,"target":{"kind":"resolvedContacts","resolution":{"boardID":"fixture.board","revisionID":"fixture","requirement":{"selection":"single"},"contactIDs":["edge"],"holdID":"edge"}}}],"version":2}"#

        XCTAssertThrowsError(
            try JSONDecoder().decode(
                WorkoutActivityMetadata.self,
                from: Data(json.utf8)
            )
        ) { error in
            guard case let DecodingError.dataCorrupted(context) = error else {
                return XCTFail("Expected strict contact-snapshot rejection, got \(error)")
            }
            XCTAssertTrue(context.debugDescription.contains("Unsupported resolved contact snapshot field holdID"))
        }
    }

    func testVersionTwoPayloadRejectsUnknownFieldNestedInRequirementDepthRange() {
        let json = #"{"segments":[{"kind":"work","stepID":"step","stepNumber":1,"target":{"kind":"resolvedContacts","resolution":{"boardID":"fixture.board","revisionID":"fixture","requirement":{"depth":{"range":{"maximum":22,"minimum":18,"unexpected":true}},"selection":"single"},"contactIDs":["edge"]}}}],"version":2}"#

        XCTAssertThrowsError(
            try JSONDecoder().decode(
                WorkoutActivityMetadata.self,
                from: Data(json.utf8)
            )
        ) { error in
            guard case let DecodingError.dataCorrupted(context) = error else {
                return XCTFail("Expected strict millimeter-range rejection, got \(error)")
            }
            XCTAssertEqual(
                context.debugDescription,
                "Unsupported millimeter range field unexpected."
            )
            XCTAssertEqual(
                normalizedCodingPath(context.codingPath),
                [
                    .key("segments"),
                    .index(0),
                    .key("target"),
                    .key("resolution"),
                    .key("requirement"),
                    .key("depth"),
                    .key("range"),
                    .key("unexpected")
                ]
            )
        }
    }

    func testVersionTwoPayloadRejectsLegacySizeFieldNestedInRequirementDepthRange() {
        let json = #"{"segments":[{"kind":"work","stepID":"step","stepNumber":1,"target":{"kind":"resolvedContacts","resolution":{"boardID":"fixture.board","revisionID":"fixture","requirement":{"depth":{"range":{"maximum":22,"minimum":18,"sizeMillimeters":20}},"selection":"single"},"contactIDs":["edge"]}}}],"version":2}"#

        XCTAssertThrowsError(
            try JSONDecoder().decode(
                WorkoutActivityMetadata.self,
                from: Data(json.utf8)
            )
        ) { error in
            guard case let DecodingError.dataCorrupted(context) = error else {
                return XCTFail("Expected legacy millimeter-range field rejection, got \(error)")
            }
            XCTAssertEqual(
                context.debugDescription,
                "Unsupported millimeter range field sizeMillimeters."
            )
            XCTAssertEqual(
                normalizedCodingPath(context.codingPath),
                [
                    .key("segments"),
                    .index(0),
                    .key("target"),
                    .key("resolution"),
                    .key("requirement"),
                    .key("depth"),
                    .key("range"),
                    .key("sizeMillimeters")
                ]
            )
        }
    }

    func testVersionTwoPayloadRejectsAlphabeticallyFirstUnknownDepthRangeField() {
        let json = #"{"segments":[{"kind":"work","stepID":"step","stepNumber":1,"target":{"kind":"resolvedContacts","resolution":{"boardID":"fixture.board","revisionID":"fixture","requirement":{"depth":{"range":{"maximum":22,"minimum":18,"zetaUnknown":true,"alphaUnknown":true}},"selection":"single"},"contactIDs":["edge"]}}}],"version":2}"#

        XCTAssertThrowsError(
            try JSONDecoder().decode(
                WorkoutActivityMetadata.self,
                from: Data(json.utf8)
            )
        ) { error in
            guard case let DecodingError.dataCorrupted(context) = error else {
                return XCTFail("Expected deterministic millimeter-range rejection, got \(error)")
            }
            XCTAssertEqual(
                context.debugDescription,
                "Unsupported millimeter range field alphaUnknown."
            )
            XCTAssertEqual(
                normalizedCodingPath(context.codingPath),
                [
                    .key("segments"),
                    .index(0),
                    .key("target"),
                    .key("resolution"),
                    .key("requirement"),
                    .key("depth"),
                    .key("range"),
                    .key("alphaUnknown")
                ]
            )
        }
    }

    func testVersionTwoPayloadRejectsLegacyFieldNestedInMeasurement() {
        let json = #"{"measurements":[{"stepID":"step","holdName":"Legacy edge"}],"segments":[],"version":2}"#

        XCTAssertThrowsError(
            try JSONDecoder().decode(
                WorkoutActivityMetadata.self,
                from: Data(json.utf8)
            )
        ) { error in
            guard case let DecodingError.dataCorrupted(context) = error else {
                return XCTFail("Expected strict measurement-field rejection, got \(error)")
            }
            XCTAssertTrue(context.debugDescription.contains("Unsupported activity measurement field holdName"))
        }
    }

    @discardableResult
    private func waitUntil(
        _ condition: @escaping () -> Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> Bool {
        let deadline = Date().addingTimeInterval(1)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        let conditionMet = condition()
        XCTAssertTrue(conditionMet, file: file, line: line)
        return conditionMet
    }

    private func normalizedCodingPath(_ codingPath: [CodingKey]) -> [CodingPathComponent] {
        codingPath.map { key in
            if let index = key.intValue {
                return .index(index)
            }
            return .key(key.stringValue)
        }
    }

    func testHealthKitMetadataEncodingFailureUsesLocalizedWriteError() {
        let invalidSegment = RecordedActivitySegment(
            stepID: "step",
            stepNumber: 1,
            kind: .work,
            target: .selfSelected,
            durationSeconds: .nan
        )

        XCTAssertThrowsError(
            try HealthKitService.workoutMetadata(
                title: "Plan",
                boardID: board.id,
                boardName: board.name,
                activitySegments: [invalidSegment]
            )
        ) { error in
            XCTAssertEqual(error as? HealthWorkoutWriteError, .encodeActivitySegments)
            XCTAssertEqual(
                error.localizedDescription,
                "Hang Ten could not prepare the workout activity details for Apple Health."
            )
        }
    }

    private func legacySingleStep(side: WorkoutSide) -> WorkoutStep {
        WorkoutStep(id: "fixed-single", number: 1, title: "Fixed single hand", instruction: "",
                    accessory: "", duration: 10, phase: .hang, handUse: .single, side: side)
    }

    private func step(targets: [ContactRequirement]) -> WorkoutStep {
        WorkoutStep(
            id: "step",
            number: 1,
            title: "Step",
            instruction: "Instruction",
            accessory: "",
            duration: 60,
            phase: .hang,
            segments: [
                WorkoutSegment(
                    kind: .work,
                    target: .fromLegacyTargets(targets),
                    timing: .undefined,
                    duration: nil
                )
            ]
        )
    }

    private func plan(
        targets: [ContactRequirement],
        segments: [WorkoutSegment]
    ) -> TrainingPlan {
        TrainingPlan(
            id: "resolution-plan",
            title: "Resolution Plan",
            subtitle: "",
            level: "",
            sourceLabel: "",
            sourceURL: URL(string: "https://example.com/resolution-plan")!,
            provenance: .adapted,
            boardID: board.id,
            steps: [
                WorkoutStep(
                    id: "step",
                    number: 1,
                    title: "Step",
                    instruction: "Instruction",
                    accessory: "",
                    duration: 60,
                    phase: .hang,
                    segments: segments.isEmpty
                        ? [
                            WorkoutSegment(
                                kind: .work,
                                target: .fromLegacyTargets(targets),
                                timing: .undefined,
                                duration: nil
                            )
                        ]
                        : segments
                )
            ]
        )
    }

    private func portableBoard(
        id: String = "portable-board",
        handCapacity: Int?,
        secondSide: ContactSide = .right
    ) -> BoardRevision {
        BoardRevision(
            id: id,
            revisionID: "test-fixture",
            manufacturer: "Fixture",
            name: "Portable board",
            subtitle: "",
            dimensions: "",
            aspectRatio: 1,
            handCapacity: handCapacity ?? 2,
            equipmentObjects: [.init(id: "left")],
            contacts: [
                PhysicalContact(
                    id: "left-a",
                    equipmentObjectID: "left",
                    name: "Left A",
                    kind: .pocket,
                    handCapacity: handCapacity,
                    side: .left,
                    pairedContactID: "left-b"
                ),
                PhysicalContact(
                    id: "left-b",
                    equipmentObjectID: "left",
                    name: "Left B",
                    kind: .pocket,
                    handCapacity: handCapacity,
                    side: secondSide,
                    pairedContactID: "left-a"
                )
            ],
            productURL: URL(string: "https://example.com/portable")!,
            photoAssetName: nil,
            presentations: [
                BoardPresentation(
                    id: "primary",
                    name: "Primary",
                    aspectRatio: 1,
                    isDefault: true,
                    media: .raster(BoardRasterMedia(
                        assetPath: "",
                        contactGeometry: [
                            "left-a": [testPiece(id: "left-a", x: 0)],
                            "left-b": [testPiece(id: "left-b", x: 0.2)]
                        ]
                    ))
                )
            ]
        )
    }

    private func oneHandedRecordingBoard() -> BoardRevision {
        let contact = PhysicalContact(
            id: "one-handed-pocket",
            name: "One-handed pocket",
            kind: .pocket,
            handCapacity: 1,
            side: .left
        )
        return BoardRevision(
            id: "one-handed-recording-board",
            revisionID: "test-fixture",
            manufacturer: "Fixture",
            name: "One-handed board",
            subtitle: "",
            dimensions: "",
            aspectRatio: 1,
            handCapacity: 1,
            contacts: [contact],
            productURL: URL(string: "https://example.com/one-handed-recording")!,
            photoAssetName: nil,
            presentations: [
                BoardPresentation(
                    id: "primary",
                    name: "Primary",
                    aspectRatio: 1,
                    isDefault: true,
                    media: .raster(BoardRasterMedia(
                        assetPath: "",
                        contactGeometry: [
                            contact.id: [testPiece(id: contact.id, x: 0.5)]
                        ]
                    ))
                )
            ]
        )
    }

    private func testPiece(id: String, x: CGFloat) -> BoardContactPiece {
        BoardContactPiece(
            id: "\(id)-piece",
            contactID: id,
            frame: CGRect(x: x, y: 0, width: 0.1, height: 0.1),
            shape: .roundedRect(cornerRadiusFraction: 0),
            treatment: .surface
        )
    }

    private func portablePlan(
        handUse: WorkoutHandUse,
        side: WorkoutSide,
        boardID: String = "portable-board"
    ) -> TrainingPlan {
        let requirement = ContactRequirement.kind(
            .pocket,
            selection: handUse == .double ? .bilateralPair : .single
        )
        return TrainingPlan(
            id: "portable-plan",
            title: "Portable plan",
            subtitle: "",
            level: "",
            sourceLabel: "",
            sourceURL: URL(string: "https://example.com/portable-plan")!,
            provenance: .adapted,
            boardID: boardID,
            steps: [
                WorkoutStep(
                    id: "portable-step",
                    number: 1,
                    title: "Portable step",
                    instruction: "",
                    accessory: "",
                    duration: 10,
                    phase: .hang,
                    segments: [WorkoutSegment(kind: .work, target: .fromLegacyTargets([requirement]), timing: .fixed, duration: 10)],
                    handUse: handUse,
                    side: side
                )
            ]
        )
    }
}

@MainActor
final class WorkoutActivityProgressTests: XCTestCase {
    func testInitialCountdownAndPausedTimeAreExcludedFromActivity() {
        var state = WorkoutSessionState()
        var progress = WorkoutActivityProgress()
        progress.capture(state, planDuration: 60, at: 99)

        state.toggleRunning(uptime: 100, now: Date(timeIntervalSinceReferenceDate: 1_000))
        progress.capture(state, planDuration: 60, at: 100)
        progress.capture(state, planDuration: 60, at: 102)

        XCTAssertFalse(progress.hasActivity)
        XCTAssertEqual(progress.intervals, [])
        XCTAssertEqual(progress.snapshot(state, planDuration: 60, at: 102), [])

        progress.capture(state, planDuration: 60, at: 107)
        state.toggleRunning(uptime: 107)
        progress.capture(state, planDuration: 60, at: 107)
        progress.capture(state, planDuration: 60, at: 200)

        XCTAssertTrue(progress.hasActivity)
        XCTAssertEqual(progress.intervals, [0..<4])
        XCTAssertEqual(progress.snapshot(state, planDuration: 60, at: 200), [0..<4])

        state.toggleRunning(uptime: 200)
        progress.capture(state, planDuration: 60, at: 200)
        let resumed = progress.snapshot(state, planDuration: 60, at: 203)

        XCTAssertEqual(resumed.reduce(0) { $0 + $1.upperBound - $1.lowerBound }, 7)
        XCTAssertEqual(resumed.first?.lowerBound, 0)
        XCTAssertEqual(resumed.last?.upperBound, 7)
        XCTAssertTrue(resumed.allSatisfy { $0.lowerBound >= 0 && $0.upperBound <= 7 })
    }

    func testForwardSeekDoesNotRecordSkippedTimelineTime() {
        var state = WorkoutSessionState(
            activeStartUptime: 100, routineStartedAt: Date(timeIntervalSinceReferenceDate: 1_000)
        )
        var progress = WorkoutActivityProgress()
        progress.capture(state, planDuration: 60, at: 100)
        progress.capture(state, planDuration: 60, at: 104)

        state.seek(to: 20, planDuration: 60, at: 104)
        progress.capture(state, planDuration: 60, at: 104)

        XCTAssertEqual(progress.snapshot(state, planDuration: 60, at: 108), [0..<4, 20..<24])
    }

    func testBackwardSeekPreservesBothVisitsToTheSameTimelineRange() {
        var state = WorkoutSessionState(
            activeStartUptime: 100, routineStartedAt: Date(timeIntervalSinceReferenceDate: 1_000)
        )
        var progress = WorkoutActivityProgress()
        progress.capture(state, planDuration: 60, at: 100)
        progress.capture(state, planDuration: 60, at: 110)

        state.seek(to: 0, planDuration: 60, at: 110)
        progress.capture(state, planDuration: 60, at: 110)
        progress.capture(state, planDuration: 60, at: 116)

        XCTAssertEqual(progress.intervals, [0..<10, 0..<6])
        XCTAssertEqual(progress.snapshot(state, planDuration: 60, at: 118), [0..<10, 0..<8])
        XCTAssertEqual(progress.intervals, [0..<10, 0..<6])
    }

    func testSkipCountdownExcludesSkippedTimeAndTheCountdown() {
        var state = WorkoutSessionState(
            activeStartUptime: 100, routineStartedAt: Date(timeIntervalSinceReferenceDate: 1_000)
        )
        var progress = WorkoutActivityProgress()
        progress.capture(state, planDuration: 60, at: 100)
        progress.capture(state, planDuration: 60, at: 104)

        state.startSkipCountdown(to: 20, at: 104)
        progress.capture(state, planDuration: 60, at: 104)
        progress.capture(state, planDuration: 60, at: 106)

        XCTAssertEqual(progress.snapshot(state, planDuration: 60, at: 106), [0..<4])
        XCTAssertEqual(progress.snapshot(state, planDuration: 60, at: 109), [0..<4, 20..<22])

        state.transitionExpiredCountdown(at: 109)
        progress.capture(state, planDuration: 60, at: 109)
        XCTAssertEqual(progress.intervals, [0..<4, 20..<22])
    }

    func testDelayedSkipCountdownCallbackPreservesItsScheduledStart() {
        var state = WorkoutSessionState(
            activeStartUptime: 99, routineStartedAt: Date(timeIntervalSinceReferenceDate: 1_000)
        )
        var progress = WorkoutActivityProgress()
        progress.capture(state, planDuration: 60, at: 100)

        state.startSkipCountdown(to: 20, at: 100)
        let intervals = progress.snapshot(state, planDuration: 60, at: 105)

        XCTAssertEqual(intervals, [0..<1, 20..<22])
        XCTAssertEqual(intervals.reduce(0) { $0 + $1.upperBound - $1.lowerBound }, 3)
    }

    func testCaptureAndSnapshotDoNotDoubleCountTheSameRunningTime() {
        let state = WorkoutSessionState(
            activeStartUptime: 100, pausedElapsed: 20,
            routineStartedAt: Date(timeIntervalSinceReferenceDate: 1_000)
        )
        var progress = WorkoutActivityProgress(intervals: [0..<4])
        progress.capture(state, planDuration: 60, at: 100)

        XCTAssertEqual(progress.snapshot(state, planDuration: 60, at: 103), [0..<4, 20..<23])
        XCTAssertEqual(progress.snapshot(state, planDuration: 60, at: 103), [0..<4, 20..<23])
        XCTAssertEqual(progress.intervals, [0..<4])

        progress.capture(state, planDuration: 60, at: 103)
        progress.capture(state, planDuration: 60, at: 103)

        XCTAssertEqual(progress.intervals, [0..<4, 20..<23])
        XCTAssertEqual(progress.snapshot(state, planDuration: 60, at: 103), [0..<4, 20..<23])

        progress.capture(state, planDuration: 60, at: 104)
        XCTAssertEqual(progress.intervals, [0..<4, 20..<24])
    }

    func testActivityStopsAtPlanCompletion() {
        let state = WorkoutSessionState(
            activeStartUptime: 100, pausedElapsed: 55,
            routineStartedAt: Date(timeIntervalSinceReferenceDate: 1_000)
        )
        var progress = WorkoutActivityProgress()
        progress.capture(state, planDuration: 60, at: 100)

        XCTAssertEqual(progress.snapshot(state, planDuration: 60, at: 110), [55..<60])

        progress.capture(state, planDuration: 60, at: 110)
        progress.capture(state, planDuration: 60, at: 120)

        XCTAssertEqual(progress.intervals, [55..<60])
        XCTAssertEqual(progress.snapshot(state, planDuration: 60, at: 120), [55..<60])
    }

    func testCorruptLoadKeepsFileAndAllowsSafeDiscard() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HangTenCheckpointStoreTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("corrupt-checkpoint.json")
        let store = WorkoutCheckpointStore(fileURL: storeURL)
        let checkpoint = WorkoutCheckpoint.freeform(FreeformWorkout(), summary: nil)
        let saveExpectation = expectation(description: "save")
        store.save(checkpoint) { result in
            if case .failure(let error) = result { XCTFail("save failed: \(error)") }
            saveExpectation.fulfill()
        }
        wait(for: [saveExpectation], timeout: 5)
        store.flush()

        let invalidData = Data("not json".utf8)
        try invalidData.write(to: storeURL, options: .atomic)

        var loadError: WorkoutCheckpointLoadError?
        do {
            _ = try store.load()
        } catch let error as WorkoutCheckpointLoadError {
            loadError = error
        } catch {
            return XCTFail("Expected typed load error, got \(error)")
        }
        guard case .dataCorrupted(let data) = loadError else {
            return XCTFail("Expected dataCorrupted error")
        }

        // Corrupt load keeps the file with its original bytes.
        XCTAssertEqual(data, invalidData)
        XCTAssertEqual(try Data(contentsOf: storeURL), invalidData)

        // Explicit discard removes the file once confirmed.
        try store.discardCorrupted(data)
        store.flush()
        XCTAssertNil(try store.load())
    }

    func testStaleDiscardCannotTouchLaterValidCheckpoint() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("HangTenCheckpointStoreTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("stale-checkpoint.json")
        let store = WorkoutCheckpointStore(fileURL: storeURL)
        let checkpoint = WorkoutCheckpoint.freeform(FreeformWorkout(), summary: nil)
        let saveExpectation = expectation(description: "save")
        store.save(checkpoint) { result in
            if case .failure(let error) = result { XCTFail("save failed: \(error)") }
            saveExpectation.fulfill()
        }
        wait(for: [saveExpectation], timeout: 5)
        store.flush()

        let invalidData = Data("corrupt".utf8)
        try invalidData.write(to: storeURL, options: .atomic)

        var loadError: WorkoutCheckpointLoadError?
        do {
            _ = try store.load()
        } catch let error as WorkoutCheckpointLoadError {
            loadError = error
        } catch {
            return XCTFail("Expected typed load error, got \(error)")
        }
        guard case .dataCorrupted(let token) = loadError else {
            return XCTFail("Expected dataCorrupted error")
        }

        // A later valid checkpoint replaces the corrupt bytes.
        let replacement = WorkoutCheckpoint.freeform(FreeformWorkout(), summary: nil)
        let replaceExpectation = expectation(description: "replace")
        store.save(replacement) { result in
            if case .failure(let error) = result { XCTFail("save failed: \(error)") }
            replaceExpectation.fulfill()
        }
        wait(for: [replaceExpectation], timeout: 5)
        store.flush()

        // Discarding with the stale token must not remove the replaced file.
        try store.discardCorrupted(token)
        store.flush()

        let loaded = try store.load()
        XCTAssertNotNil(loaded)
        XCTAssertEqual(loaded?.id, replacement.id)
    }
}

private final class HealthWorkoutSavingSpy: HealthWorkoutSaving {
    struct SavedWorkout {
        let title: String
        let startDate: Date
        let endDate: Date
        let boardID: String
        let boardName: String
        let activitySegments: [RecordedActivitySegment]
        let activityMeasurements: [RecordedActivityStepMeasurement]?
    }

    var authorizationState: HealthAuthorizationState = .authorized
    private(set) var savedWorkouts: [SavedWorkout] = []
    var onSave: (() -> Void)?

    func requestAuthorization(
        completion: @escaping (HealthAuthorizationState, Error?) -> Void
    ) {
        completion(authorizationState, nil)
    }

    func saveCompletedWorkout(
        title: String,
        startDate: Date,
        endDate: Date,
        boardID: String,
        boardName: String,
        activitySegments: [RecordedActivitySegment],
        activityMeasurements: [RecordedActivityStepMeasurement]?,
        completion: @escaping (Error?) -> Void
    ) {
        savedWorkouts.append(
            SavedWorkout(
                title: title,
                startDate: startDate,
                endDate: endDate,
                boardID: boardID,
                boardName: boardName,
                activitySegments: activitySegments,
                activityMeasurements: activityMeasurements
            )
        )
        onSave?()
        completion(nil)
    }
}

private final class WorkoutHealthStoreSpy: WorkoutHealthStore {
    var isHealthDataAvailable = true
    var authorizationState: HealthAuthorizationState = .authorized

    func requestAuthorization(
        completion: @escaping (HealthAuthorizationState, Error?) -> Void
    ) {
        completion(authorizationState, nil)
    }

    func fetchHangTenWorkouts(
        completion: @escaping (Result<[HealthWorkoutRecord], Error>) -> Void
    ) {
        completion(.success([]))
    }

    func saveCompletedWorkout(
        id: UUID,
        title: String,
        startDate: Date,
        endDate: Date,
        completion: @escaping (Result<UUID, Error>) -> Void
    ) {
        completion(.success(UUID()))
    }
}

private final class BlockingWorkoutActivityFileManager: FileManager {
    private let writeStarted: XCTestExpectation
    private let writeFinished: XCTestExpectation
    let allowWrite = DispatchSemaphore(value: 0)

    init(writeStarted: XCTestExpectation, writeFinished: XCTestExpectation) {
        self.writeStarted = writeStarted
        self.writeFinished = writeFinished
        super.init()
    }

    override func createDirectory(
        at url: URL,
        withIntermediateDirectories createIntermediates: Bool,
        attributes: [FileAttributeKey: Any]? = nil
    ) throws {
        writeStarted.fulfill()
        allowWrite.wait()
        defer { writeFinished.fulfill() }
        try super.createDirectory(
            at: url,
            withIntermediateDirectories: createIntermediates,
            attributes: attributes
        )
    }

}
