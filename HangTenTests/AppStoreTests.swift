import XCTest
import Combine
import HealthKit
import UIKit
@testable import HangTen

@MainActor
final class AppStoreTests: XCTestCase {
    private static let healthAuthorizationRequestedKey = "HangTen.healthAuthorizationRequested.v1"
    private static let selectedBoardIDKey = "HangTen.selectedBoardID.v1"

    deinit {}

    #if DEBUG
    func testUnitTestHostDetectedInHostedUnitTestRun() {
        XCTAssertTrue(HangTenApp.isUnitTestHost)
    }
    #endif

    func testSelectingBoardUpdatesSelectionAndEmitsOnlyBoardFamily() {
        let telemetry = RecordingTelemetry()
        let store = AppStore(
            defaults: makeDefaults(),
            telemetry: telemetry.dependencies
        )

        let board = BoardCatalog.board(for: "metolius.wood-grips-compact-ii")
        store.selectBoard(board)

        XCTAssertEqual(store.selectedBoard, board)
        XCTAssertEqual(telemetry.events, [
            .boardSelected(family: .compactII)
        ])
    }

    func testMetoliusIntermediateRequiresHoldChoicesOnMeasuredWoodGripsCompactII() throws {
        let store = AppStore(defaults: makeDefaults())
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "metolius.wood-grips-compact-ii"))
        let plan = try XCTUnwrap(
            store.plans.first { $0.id == "metolius.generic-ten-minute.intermediate" }
        )

        let unresolvedSteps = plan.steps.compactMap { step -> String? in
            let hasUnresolvedTask = step.segments.contains { segment in
                guard segment.kind == .work,
                      case let .tasks(tasks)? = segment.target else { return false }
                return (try? ContactResolver.resolve(tasks, step: step, board: board)) == nil
            }
            return hasUnresolvedTask ? step.id : nil
        }
        XCTAssertTrue(
            store.isIncompatible(plan, on: board),
            "Unresolved task steps: \(unresolvedSteps); one-handed board: \(board.isOneHanded)"
        )
        let prepared = PlanHoldSubstitutions.prepare(for: plan, on: board)
        XCTAssertFalse(prepared.requests.isEmpty)
        let selections = Dictionary(uniqueKeysWithValues: try prepared.requests.map { request in
            (request.id, try XCTUnwrap(request.options.first).id)
        })
        let session = try XCTUnwrap(PlanHoldSubstitutions.applying(
            selections, to: plan, on: board, prepared: prepared))
        XCTAssertFalse(store.isIncompatible(session, on: board))
    }

    func testSelectedBoardPersistsAndRestoresByStableID() throws {
        let defaults = makeDefaults()
        let board = try XCTUnwrap(
            BoardCatalog.all.first { $0.id != BoardCatalog.defaultBoard.id }
        )

        AppStore(defaults: defaults).selectBoard(board)
        let restored = AppStore(defaults: defaults)

        XCTAssertEqual(defaults.string(forKey: Self.selectedBoardIDKey), board.id)
        XCTAssertEqual(restored.selectedBoard.id, board.id)
    }

    func testUnknownPersistedBoardFallsBackToCatalogDefault() {
        let defaults = makeDefaults()
        defaults.set("removed.board", forKey: Self.selectedBoardIDKey)

        let store = AppStore(defaults: defaults)

        XCTAssertEqual(store.selectedBoard.id, BoardCatalog.defaultBoard.id)
    }

    func testLegacyRememberedHoldChoiceRestoresAndClearsWithoutResurrection() throws {
        let defaults = makeDefaults()
        let prepared = holdSubstitutionFixture()
        let request = try XCTUnwrap(prepared.requests.first)
        let option = try XCTUnwrap(request.options.first { $0.label == "20 mm edge" })
        let legacyID = PlanHoldSubstitutionRequest.ID(planID: "selection-plan", boardID: "selection-board",
            revisionID: "v1", target: request.id.target, gripType: .halfCrimp,
            fingerConfiguration: nil, handUse: .single, side: .left)
        struct SavedChoice: Encodable {
            let requestID: PlanHoldSubstitutionRequest.ID
            let optionID: String
            let target: WorkoutSegmentTarget
        }
        let saved = SavedChoice(requestID: legacyID, optionID: "8:contacts|6:edge-0", target: option.target)
        defaults.set(try JSONEncoder().encode([saved]), forKey: "HangTen.planHoldSelections.v1")
        let store = AppStore(defaults: defaults)
        XCTAssertEqual(store.rememberedHoldSubstitutions(for: prepared), [request.id: option.id])
        // Changed board facts must still invalidate a legacy choice.
        XCTAssertTrue(store.rememberedHoldSubstitutions(
            for: holdSubstitutionFixture(availableDepths: [40, 50])).isEmpty)
        store.rememberHoldSubstitutions([:], for: prepared)
        XCTAssertTrue(AppStore(defaults: defaults).rememberedHoldSubstitutions(for: prepared).isEmpty)
    }

    func testRememberedHoldSubstitutionsRestoreAfterRelaunch() throws {
        let defaults = makeDefaults()
        let prepared = holdSubstitutionFixture()
        let request = try XCTUnwrap(prepared.requests.first)
        let option = try XCTUnwrap(request.options.first)
        let selections = [request.id: option.id]
        let store = AppStore(defaults: defaults)
        XCTAssertTrue(store.rememberedHoldSubstitutions(for: prepared).isEmpty)

        store.rememberHoldSubstitutions(selections, for: prepared)

        XCTAssertEqual(AppStore(defaults: defaults).rememberedHoldSubstitutions(for: prepared), selections)
    }

    func testRememberedHoldSubstitutionsKeepBoardPlanRevisionGripAndTargetContextsSeparate() throws {
        let defaults = makeDefaults()
        let store = AppStore(defaults: defaults)
        let original = holdSubstitutionFixture()
        let request = try XCTUnwrap(original.requests.first)
        let selections = [request.id: try XCTUnwrap(request.options.first).id]
        store.rememberHoldSubstitutions(selections, for: original)
        let otherContexts = [
            holdSubstitutionFixture(boardID: "another-board"),
            holdSubstitutionFixture(planID: "another-plan"),
            holdSubstitutionFixture(revisionID: "v2"),
            holdSubstitutionFixture(grip: .openHand),
            holdSubstitutionFixture(requiredDepths: [5])
        ]

        for prepared in otherContexts {
            XCTAssertTrue(store.rememberedHoldSubstitutions(for: prepared).isEmpty)
            let otherRequest = try XCTUnwrap(prepared.requests.first)
            let otherSelections = [otherRequest.id: try XCTUnwrap(otherRequest.options.last).id]
            store.rememberHoldSubstitutions(otherSelections, for: prepared)
            XCTAssertEqual(store.rememberedHoldSubstitutions(for: original), selections)
            XCTAssertEqual(AppStore(defaults: defaults).rememberedHoldSubstitutions(for: prepared), otherSelections)
        }

        store.rememberHoldSubstitutions([:], for: original)
        XCTAssertTrue(store.rememberedHoldSubstitutions(for: original).isEmpty)
        for prepared in otherContexts {
            XCTAssertEqual(store.rememberedHoldSubstitutions(for: prepared).count, 1)
        }
    }

    func testRememberedHoldSubstitutionsPreservePartialChoicesAndAllowEditingAndClearing() throws {
        let defaults = makeDefaults()
        let store = AppStore(defaults: defaults)
        let prepared = holdSubstitutionFixture(requiredDepths: [10, 5])
        XCTAssertEqual(prepared.requests.count, 2)
        let first = try XCTUnwrap(prepared.requests.first)
        let second = try XCTUnwrap(prepared.requests.last)
        let firstOption = try XCTUnwrap(first.options.first)
        let replacementOption = try XCTUnwrap(first.options.last)
        XCTAssertNotEqual(firstOption.id, replacementOption.id)
        let secondOption = try XCTUnwrap(second.options.first)

        store.rememberHoldSubstitutions([first.id: firstOption.id], for: prepared)
        XCTAssertEqual(AppStore(defaults: defaults).rememberedHoldSubstitutions(for: prepared),
                       [first.id: firstOption.id])

        store.rememberHoldSubstitutions([first.id: replacementOption.id, second.id: secondOption.id], for: prepared)
        XCTAssertEqual(store.rememberedHoldSubstitutions(for: prepared),
                       [first.id: replacementOption.id, second.id: secondOption.id])

        store.rememberHoldSubstitutions([second.id: secondOption.id], for: prepared)
        XCTAssertEqual(AppStore(defaults: defaults).rememberedHoldSubstitutions(for: prepared),
                       [second.id: secondOption.id])

        store.rememberHoldSubstitutions([:], for: prepared)
        XCTAssertTrue(AppStore(defaults: defaults).rememberedHoldSubstitutions(for: prepared).isEmpty)
    }

    func testRememberedHoldSubstitutionsRejectUnknownRequestsAndOptionIDs() throws {
        let defaults = makeDefaults()
        let store = AppStore(defaults: defaults)
        let prepared = holdSubstitutionFixture()
        let request = try XCTUnwrap(prepared.requests.first)
        let otherRequest = try XCTUnwrap(holdSubstitutionFixture(planID: "another-plan").requests.first)
        let otherOption = try XCTUnwrap(otherRequest.options.first)

        store.rememberHoldSubstitutions([request.id: "removed-option", otherRequest.id: otherOption.id], for: prepared)

        XCTAssertTrue(AppStore(defaults: defaults).rememberedHoldSubstitutions(for: prepared).isEmpty)
    }

    func testRememberedHoldSubstitutionsRejectChangedHoldFacts() throws {
        let defaults = makeDefaults()
        let original = holdSubstitutionFixture()
        let request = try XCTUnwrap(original.requests.first)
        let option = try XCTUnwrap(request.options.first)
        let store = AppStore(defaults: defaults)
        store.rememberHoldSubstitutions([request.id: option.id], for: original)
        XCTAssertEqual(AppStore(defaults: defaults).rememberedHoldSubstitutions(for: original),
                       [request.id: option.id])
        let changed = holdSubstitutionFixture(availableDepths: [40, 50])
        let changedRequest = try XCTUnwrap(changed.requests.first)
        XCTAssertEqual(changedRequest.id, request.id)
        XCTAssertFalse(changedRequest.options.contains { $0.id == option.id },
                       "Shared hold choice IDs include their factual predicate.")

        XCTAssertTrue(AppStore(defaults: defaults).rememberedHoldSubstitutions(for: changed).isEmpty)
    }

    func testRememberedHoldSubstitutionsIgnoreCorruptStoredPreferences() {
        let defaults = makeDefaults()
        defaults.set(Data("not-json".utf8), forKey: "HangTen.planHoldSelections.v1")

        XCTAssertTrue(AppStore(defaults: defaults).rememberedHoldSubstitutions(for: holdSubstitutionFixture()).isEmpty)
    }

    func testRememberedTrainingEdgeDepthRestoresOnlyTheAthletesSelectionAfterRelaunch() {
        let defaults = makeDefaults()
        let fixture = maxHangsDepthPreferenceFixture()
        let store = AppStore(defaults: defaults)
        XCTAssertNil(store.rememberedTrainingEdgeDepth(for: fixture.plan, on: fixture.board, availableDepths: [15, 20]))

        store.rememberTrainingEdgeDepth(15, for: fixture.plan, on: fixture.board, availableDepths: [15, 20])

        XCTAssertEqual(AppStore(defaults: defaults).rememberedTrainingEdgeDepth(
            for: fixture.plan, on: fixture.board, availableDepths: [15, 20]), 15)

        store.rememberTrainingEdgeDepth(20, for: fixture.plan, on: fixture.board, availableDepths: [15, 20])
        XCTAssertEqual(AppStore(defaults: defaults).rememberedTrainingEdgeDepth(
            for: fixture.plan, on: fixture.board, availableDepths: [15, 20]), 20)
    }

    func testRememberedTrainingEdgeDepthKeepsPlanBoardAndRevisionContextsSeparate() {
        let defaults = makeDefaults()
        let store = AppStore(defaults: defaults)
        let original = maxHangsDepthPreferenceFixture()
        store.rememberTrainingEdgeDepth(15, for: original.plan, on: original.board, availableDepths: [15, 20])
        let otherContexts = [
            maxHangsDepthPreferenceFixture(planID: "another-plan"),
            maxHangsDepthPreferenceFixture(boardID: "another-board"),
            maxHangsDepthPreferenceFixture(revisionID: "v2")
        ]

        for fixture in otherContexts {
            XCTAssertNil(store.rememberedTrainingEdgeDepth(for: fixture.plan, on: fixture.board, availableDepths: [15, 20]))
            store.rememberTrainingEdgeDepth(20, for: fixture.plan, on: fixture.board, availableDepths: [15, 20])
            XCTAssertEqual(store.rememberedTrainingEdgeDepth(for: original.plan, on: original.board, availableDepths: [15, 20]), 15)
            XCTAssertEqual(AppStore(defaults: defaults).rememberedTrainingEdgeDepth(
                for: fixture.plan, on: fixture.board, availableDepths: [15, 20]), 20)
        }
    }

    func testRememberedTrainingEdgeDepthRejectsUnavailableAndNonfiniteDepths() {
        let defaults = makeDefaults()
        let store = AppStore(defaults: defaults)
        let fixture = maxHangsDepthPreferenceFixture()
        store.rememberTrainingEdgeDepth(15, for: fixture.plan, on: fixture.board, availableDepths: [15, 20])
        XCTAssertEqual(store.rememberedTrainingEdgeDepth(for: fixture.plan, on: fixture.board, availableDepths: [15, 20]), 15)
        XCTAssertNil(store.rememberedTrainingEdgeDepth(for: fixture.plan, on: fixture.board, availableDepths: [20]))
        XCTAssertNil(store.rememberedTrainingEdgeDepth(for: fixture.plan, on: fixture.board, availableDepths: []))

        for depth in [30, Double.infinity, Double.nan] {
            store.rememberTrainingEdgeDepth(depth, for: fixture.plan, on: fixture.board,
                                       availableDepths: [15, 20, .infinity, .nan])
            XCTAssertEqual(AppStore(defaults: defaults).rememberedTrainingEdgeDepth(
                for: fixture.plan, on: fixture.board, availableDepths: [15, 20]), 15)
        }
    }

    func testRememberedTrainingEdgeDepthIgnoresCorruptStoredPreferences() {
        let defaults = makeDefaults()
        defaults.set(Data("not-json".utf8), forKey: "HangTen.maxHangsDepths.v1")
        let fixture = maxHangsDepthPreferenceFixture()

        XCTAssertNil(AppStore(defaults: defaults).rememberedTrainingEdgeDepth(
            for: fixture.plan, on: fixture.board, availableDepths: [15, 20]))
    }

    func testEntralpiTrainingDepthCanBeRememberedChangedAndClearedWithoutChangingMaxHangs() {
        let defaults = makeDefaults()
        let store = AppStore(defaults: defaults)
        let ramp = maxHangsDepthPreferenceFixture(planID: "warmup.entralpi.max-hang-ramp")
        let maxHangs = maxHangsDepthPreferenceFixture()
        store.rememberTrainingEdgeDepth(15, for: maxHangs.plan, on: maxHangs.board, availableDepths: [15, 20])
        store.rememberTrainingEdgeDepth(29, for: ramp.plan, on: ramp.board, availableDepths: [19, 29])
        XCTAssertEqual(AppStore(defaults: defaults).rememberedTrainingEdgeDepth(
            for: ramp.plan, on: ramp.board, availableDepths: [19, 29]), 29)
        store.rememberTrainingEdgeDepth(19, for: ramp.plan, on: ramp.board, availableDepths: [19, 29])
        XCTAssertEqual(AppStore(defaults: defaults).rememberedTrainingEdgeDepth(
            for: ramp.plan, on: ramp.board, availableDepths: [19, 29]), 19)
        store.rememberTrainingEdgeDepth(nil, for: ramp.plan, on: ramp.board, availableDepths: [19, 29])
        XCTAssertNil(AppStore(defaults: defaults).rememberedTrainingEdgeDepth(
            for: ramp.plan, on: ramp.board, availableDepths: [19, 29]))
        XCTAssertEqual(AppStore(defaults: defaults).rememberedTrainingEdgeDepth(
            for: maxHangs.plan, on: maxHangs.board, availableDepths: [15, 20]), 15)
    }

    func testPlanPreviewHighlightsUnspecifiedOneArmTaskBeforeSideChoice() throws {
        let board = try XCTUnwrap(BoardCatalog.all.first { board in
            board.contacts.contains { $0.handCapacity == 1 }
        })
        let hold = try XCTUnwrap(board.contacts.first { $0.handCapacity == 1 })
        let step = WorkoutStep(
            id: "preview-one-arm", number: 1, title: "One arm", instruction: "Hang.",
            accessory: "", duration: 10, phase: .hang,
            segments: [WorkoutSegment(
                kind: .work,
                target: .tasks([[
                    PlanHandTarget(target: PlanContactPredicate(kind: hold.kind))
                ]]),
                timing: .fixed, duration: 10
            )]
        )
        let store = AppStore(defaults: makeDefaults())

        XCTAssertFalse(store.contactIDs(for: step, on: board).isEmpty)
    }

    func testMostRecentSavedLoadAdjustmentUsesLatestLocalSessionRegardlessOfPlan() {
        let olderSession = workoutSessionRecord(
            id: UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!,
            planTitle: "Older plan",
            recordedAt: 100,
            loadAdjustmentKGF: 7.5
        )
        let latestSession = workoutSessionRecord(
            id: UUID(uuidString: "BBBBBBBB-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!,
            planTitle: "Another plan",
            recordedAt: 200,
            loadAdjustmentKGF: -12,
            loadAdjustmentDisplayUnit: .pounds
        )
        let sessionStore = PreloadedWorkoutSessionStore(sessions: [olderSession, latestSession])
        let store = AppStore(
            workoutSessionStore: sessionStore,
            defaults: makeDefaults()
        )

        XCTAssertEqual(store.mostRecentSavedLoadAdjustmentKGF, -12, accuracy: 0.0001)
        XCTAssertEqual(store.mostRecentSavedLoadAdjustmentDisplayUnit, .pounds)
    }

    func testSelectingBoardDerivesTelemetryFamilyFromBoardIDSuffix() {
        let telemetry = RecordingTelemetry()
        let store = AppStore(
            defaults: makeDefaults(),
            telemetry: telemetry.dependencies
        )
        let board = BoardRevision(
            id: "fixture.rock-prodigy-training-center",
            revisionID: "test-fixture",
            manufacturer: "Fixture",
            name: "Rock Prodigy Training Center",
            subtitle: "Fixture board",
            dimensions: "Fixture dimensions",
            aspectRatio: 1,
            contacts: [],
            productURL: URL(string: "https://example.com")!,
            photoAssetName: nil
        )

        store.selectBoard(board)

        XCTAssertEqual(telemetry.events, [
            .boardSelected(family: .rockProdigyTrainingCenter)
        ])
    }

    func testTelemetryDependenciesDoNotRetainRecordingTelemetry() {
        weak var releasedTelemetry: RecordingTelemetry?

        do {
            let telemetry = RecordingTelemetry()
            releasedTelemetry = telemetry
            _ = telemetry.dependencies
        }

        XCTAssertNil(releasedTelemetry)
    }

    func testSavingCustomRoutineEmitsEventAfterPersistenceSucceeds() throws {
        let telemetry = RecordingTelemetry()
        let store = AppStore(
            defaults: makeDefaults(),
            telemetry: telemetry.dependencies
        )
        let definition = try validCustomRoutineDefinition()

        try store.saveCustomRoutine(definition)

        XCTAssertEqual(telemetry.events, [.customRoutineSaved])
    }

    func testFailingCustomRoutineSaveRecordsCategoricalPersistenceDiagnostic() throws {
        let telemetry = RecordingTelemetry()
        let store = AppStore(
            customRoutineStore: FailingCustomRoutineStore(),
            defaults: makeDefaults(),
            telemetry: telemetry.dependencies
        )
        let definition = try validCustomRoutineDefinition()

        XCTAssertThrowsError(try store.saveCustomRoutine(definition))

        XCTAssertEqual(telemetry.diagnostics.count, 1)
        XCTAssertEqual(telemetry.diagnostics[0].category, .persistence)
        XCTAssertEqual(telemetry.diagnostics[0].operation, .save)
        XCTAssertEqual(telemetry.diagnostics[0].errorKind, .other)
    }

    func testHealthAuthorizationDeniedEmitsCategoricalResult() {
        let telemetry = RecordingTelemetry()
        let healthStore = FakeWorkoutHealthStore()
        healthStore.authorizationState = .denied
        let store = AppStore(
            healthKitService: healthStore,
            defaults: makeDefaults(),
            telemetry: telemetry.dependencies
        )

        store.requestHealthAuthorization()

        waitUntil {
            telemetry.events == [.healthAuthorizationFinished(outcome: .denied)]
        }
        XCTAssertEqual(telemetry.events, [.healthAuthorizationFinished(outcome: .denied)])
    }

    func testHealthAuthorizationPausesReplayUntilTheAuthorizationResultIsHandled() {
        let telemetry = RecordingTelemetry()
        let healthStore = FakeWorkoutHealthStore()
        healthStore.authorizationState = .denied
        let store = AppStore(
            healthKitService: healthStore,
            defaults: makeDefaults(),
            telemetry: telemetry.dependencies
        )

        store.requestHealthAuthorization()

        XCTAssertEqual(telemetry.actions, [.replayStopped])
        waitUntil {
            telemetry.actions == [
                .replayStopped,
                .healthAuthorizationFinished(outcome: .denied),
                .replayStarted
            ]
        }
    }

    func testHealthAuthorizationNotDeterminedDoesNotEmitOutcome() {
        let telemetry = RecordingTelemetry()
        let healthStore = FakeWorkoutHealthStore()
        healthStore.authorizationState = .notDetermined
        let store = AppStore(
            healthKitService: healthStore,
            defaults: makeDefaults(),
            telemetry: telemetry.dependencies
        )

        store.requestHealthAuthorization()
        let expectation = expectation(description: "authorization callback completes")
        DispatchQueue.main.async { expectation.fulfill() }
        wait(for: [expectation], timeout: 1)

        XCTAssertEqual(telemetry.events, [])
    }

    func testInitializationHydratesPersistedLocalHistoryWithoutHealthKitRead() {
        let suiteName = "AppStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let local = PendingWorkoutRecord(
            id: UUID(),
            planTitle: "Persisted Plan",
            startDate: Date(timeIntervalSinceReferenceDate: 1_000),
            endDate: Date(timeIntervalSinceReferenceDate: 1_600),
            healthUploadAttempted: false,
            healthWorkoutUUID: nil
        )
        let historyStore = LocalWorkoutHistoryStore(defaults: defaults)
        historyStore.replace([local])
        let healthStore = FakeWorkoutHealthStore()

        let appStore = AppStore(
            healthKitService: healthStore,
            workoutHistoryStore: historyStore,
            defaults: defaults
        )

        XCTAssertEqual(appStore.workoutHistory.source, .localFallback)
        XCTAssertEqual(appStore.workoutHistory.entries.map(\.id), [local.id])
        XCTAssertEqual(appStore.workoutHistory.latestSessionTitle, "Persisted Plan")
        XCTAssertEqual(healthStore.fetchCallCount, 0)
        XCTAssertEqual(healthStore.saveCallCount, 0)
    }

    func testRefreshBeforeConnectUsesLocalFallbackWithoutReadingOrMigrating() {
        let suiteName = "AppStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let local = PendingWorkoutRecord(
            id: UUID(),
            planTitle: "Waiting Plan",
            startDate: Date(timeIntervalSinceReferenceDate: 1_000),
            endDate: Date(timeIntervalSinceReferenceDate: 1_600),
            healthUploadAttempted: false,
            healthWorkoutUUID: nil
        )
        let historyStore = LocalWorkoutHistoryStore(defaults: defaults)
        historyStore.replace([local])
        let healthStore = FakeWorkoutHealthStore()
        healthStore.authorizationState = .notDetermined
        let appStore = AppStore(
            healthKitService: healthStore,
            workoutHistoryStore: historyStore,
            defaults: defaults
        )

        appStore.refreshHealthAuthorization()
        waitUntil { appStore.workoutHistory.sessionCount == 1 }

        XCTAssertEqual(appStore.workoutHistory.source, .localFallback)
        XCTAssertEqual(healthStore.fetchCallCount, 0)
        XCTAssertEqual(healthStore.saveCallCount, 0)
        XCTAssertFalse(historyStore.load()[0].healthUploadAttempted)
    }

    func testCompletionBeforeConnectPersistsLocalFallbackWithoutHealthKitSave() {
        let suiteName = "AppStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let historyStore = LocalWorkoutHistoryStore(defaults: defaults)
        let healthStore = FakeWorkoutHealthStore()
        healthStore.authorizationState = .notDetermined
        let appStore = AppStore(
            healthKitService: healthStore,
            workoutHistoryStore: historyStore,
            defaults: defaults
        )

        appStore.markSessionComplete(
            activityPlan(requirement: nil),
            startDate: Date(timeIntervalSinceReferenceDate: 1_000),
            endDate: Date(timeIntervalSinceReferenceDate: 1_600)
        )
        waitUntil { appStore.workoutHistory.sessionCount == 1 }

        XCTAssertEqual(appStore.workoutHistory.source, .localFallback)
        XCTAssertEqual(healthStore.fetchCallCount, 0)
        XCTAssertEqual(healthStore.saveCallCount, 0)
        XCTAssertEqual(historyStore.load().count, 1)
        XCTAssertFalse(historyStore.load()[0].healthUploadAttempted)
    }

    func testSaveFreeformSessionUsesExistingStoresWithoutFabricatedActivityContext() throws {
        let suiteName = "AppStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // A fresh defaults suite does not isolate the default on-disk session
        // directory; give this test its own directory so exact history IDs are
        // meaningful.
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppStoreTests-Freeform-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let sessionStore = WorkoutSessionStore(defaults: defaults, directory: directory)
        let historyStore = LocalWorkoutHistoryStore(defaults: defaults)
        let healthStore = FakeWorkoutHealthStore()
        healthStore.authorizationState = .authorized
        let appStore = AppStore(
            healthKitService: healthStore,
            workoutSessionStore: sessionStore,
            workoutHistoryStore: historyStore,
            defaults: defaults
        )
        // AppStore derives sync from the stored authorization-request flag, not
        // from the service's state. Enable it through the existing refresh path
        // so a successful context-free save can be observed.
        appStore.refreshHealthAuthorization()

        let startDate = Date(timeIntervalSinceReferenceDate: 1_000)
        let step = WorkoutStepMeasurement(
            stepID: "effort-1",
            plannedActiveDuration: 0,
            intervals: [LoadInterval(start: 0, end: 30)],
            peakLoadKGF: 12,
            sampleCount: 3,
            status: .measured,
            isGeneralActivity: true
        )
        let session = WorkoutSessionRecord(
            id: UUID(),
            planID: "freeform",
            planTitle: "Freeform",
            recordedAt: startDate.addingTimeInterval(30),
            startDate: startDate,
            endDate: startDate.addingTimeInterval(30),
            motherboardIdentifier: nil,
            batteryValue: nil,
            steps: [step],
            edgeDepthMM: 18
        )

        appStore.saveFreeformSession(session)
        waitForHistory(in: appStore)
        waitUntil { healthStore.saveCallCount == 1 }

        XCTAssertEqual(appStore.sessionHistory.map(\.id), [session.id])
        XCTAssertEqual(appStore.sessionHistory.first?.edgeDepthMM, 18)
        XCTAssertEqual(appStore.sessionHistory.first?.steps.count, 1)
        XCTAssertEqual(appStore.lastSessionTitle, "Freeform")
        XCTAssertNil(historyStore.load().first?.activityContext)
        // The context-free overload records exactly one nil context.
        XCTAssertEqual(healthStore.savedActivityContexts, [nil])

        // Wait for the asynchronous disk write, then verify the depth survives
        // a fresh store reading the same isolated directory.
        appStore.flushSessionPersistenceSynchronously()
        let reloaded = WorkoutSessionStore(defaults: defaults, directory: directory)
        let loaded = expectation(description: "isolated session store reload")
        reloaded.load { _ in loaded.fulfill() }
        wait(for: [loaded], timeout: 5)
        XCTAssertEqual(reloaded.sessions.first?.id, session.id)
        XCTAssertEqual(reloaded.sessions.first?.edgeDepthMM, 18)
    }

    func testCompletionBeforeConnectPersistsResolvedActivityContextAndUploadsItAfterConnect() throws {
        let suiteName = "AppStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let historyStore = LocalWorkoutHistoryStore(defaults: defaults)
        let healthStore = FakeWorkoutHealthStore()
        healthStore.authorizationState = .notDetermined
        let appStore = AppStore(
            healthKitService: healthStore,
            workoutHistoryStore: historyStore,
            defaults: defaults
        )
        let requirement = ContactRequirement.edge(depth: .category(.medium))
        let plan = activityPlan(requirement: requirement)
        let board = modelActivityBoard(
            contact: PhysicalContact(
                id: "medium-edge",
                name: "Medium edge",
                kind: .edge,
                depth: .category(.medium)
            )
        )
        let startDate = Date(timeIntervalSinceReferenceDate: 1_000)
        let endDate = Date(timeIntervalSinceReferenceDate: 1_600)

        appStore.markSessionComplete(
            plan,
            board: board,
            stopwatchDurations: [:],
            startDate: startDate,
            endDate: endDate
        )
        waitForHistory(in: appStore)

        let pendingContext = try XCTUnwrap(historyStore.load().first?.activityContext)
        let snapshot = try XCTUnwrap(
            pendingContext.activitySegments.first?.target?.resolvedContactSnapshot
        )
        XCTAssertEqual(snapshot.boardID, "activity-board")
        XCTAssertEqual(snapshot.revisionID, "activity-board-revision")
        XCTAssertEqual(snapshot.modelSHA256, "activity-board-model-sha256")
        XCTAssertEqual(snapshot.requirement, requirement)
        XCTAssertEqual(snapshot.contactIDs, ["medium-edge"])

        healthStore.authorizationState = .authorized
        appStore.requestHealthAuthorization()
        waitUntil { healthStore.saveCallCount == 1 }

        XCTAssertEqual(
            healthStore.savedActivityContexts,
            [FakeWorkoutHealthStore.SavedActivityContext(
                boardID: board.id,
                boardName: board.name,
                activitySegments: pendingContext.activitySegments
            )]
        )
    }

    func testEarlyCompletionPersistsClippedActivityAndUploadsItAfterConnect() throws {
        let suiteName = "AppStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let historyStore = LocalWorkoutHistoryStore(defaults: defaults)
        let healthStore = FakeWorkoutHealthStore()
        healthStore.authorizationState = .notDetermined
        let appStore = AppStore(
            healthKitService: healthStore,
            workoutHistoryStore: historyStore,
            defaults: defaults
        )
        let plan = activityPlan(requirement: nil)
        let board = appStore.board(for: plan)
        let startDate = Date(timeIntervalSinceReferenceDate: 1_000)
        let endDate = Date(timeIntervalSinceReferenceDate: 1_004)

        appStore.markSessionComplete(
            plan,
            board: board,
            stopwatchDurations: [:],
            startDate: startDate,
            endDate: endDate,
            elapsed: 4
        )
        waitForHistory(in: appStore)

        let expectedSegment = RecordedActivitySegment(
            stepID: "activity-step",
            stepNumber: 1,
            kind: .work,
            target: .selfSelected,
            durationSeconds: 4,
            handUse: .double,
            side: .both
        )
        let pendingContext = try XCTUnwrap(historyStore.load().first?.activityContext)
        XCTAssertEqual(pendingContext.activitySegments, [expectedSegment])
        XCTAssertEqual(healthStore.saveCallCount, 0)

        healthStore.authorizationState = .authorized
        appStore.requestHealthAuthorization()
        waitUntil { healthStore.saveCallCount == 1 }

        let savedContext = try XCTUnwrap(healthStore.savedActivityContexts.first ?? nil)
        XCTAssertEqual(savedContext.boardID, board.id)
        XCTAssertEqual(savedContext.activitySegments, [expectedSegment])
    }

    func testCompletionAfterBackwardSeekPersistsExecutedIntervalsAndUploadsThemAfterConnect() throws {
        let suiteName = "AppStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let historyStore = LocalWorkoutHistoryStore(defaults: defaults)
        let healthStore = FakeWorkoutHealthStore()
        healthStore.authorizationState = .notDetermined
        let appStore = AppStore(
            healthKitService: healthStore,
            workoutHistoryStore: historyStore,
            defaults: defaults
        )
        let fixture = activityPlan(requirement: nil)
        let plan = TrainingPlan(
            id: fixture.id,
            title: fixture.title,
            subtitle: fixture.subtitle,
            level: fixture.level,
            sourceLabel: fixture.sourceLabel,
            sourceURL: fixture.sourceURL,
            provenance: fixture.provenance,
            boardID: fixture.boardID,
            steps: (1...3).map { number in
                WorkoutStep(
                    id: "activity-step-\(number)",
                    number: number,
                    title: fixture.steps[0].title,
                    instruction: fixture.steps[0].instruction,
                    accessory: fixture.steps[0].accessory,
                    duration: 10,
                    phase: .hang,
                    segments: fixture.steps[0].segments,
                    handUse: .double,
                    side: .both
                )
            }
        )
        let board = appStore.board(for: plan)

        // Run part of step 3, then seek backward and run part of step 1.
        appStore.markSessionComplete(
            plan,
            board: board,
            stopwatchDurations: [:],
            startDate: Date(timeIntervalSinceReferenceDate: 1_000),
            endDate: Date(timeIntervalSinceReferenceDate: 1_009),
            elapsed: 3,
            activityIntervals: [20..<26, 0..<3]
        )
        waitForHistory(in: appStore)

        let expectedSegments = [
            RecordedActivitySegment(
                stepID: "activity-step-1",
                stepNumber: 1,
                kind: .work,
                target: .selfSelected,
                durationSeconds: 3,
                handUse: .double,
                side: .both
            ),
            RecordedActivitySegment(
                stepID: "activity-step-3",
                stepNumber: 3,
                kind: .work,
                target: .selfSelected,
                durationSeconds: 6,
                handUse: .double,
                side: .both
            )
        ]
        let pendingContext = try XCTUnwrap(historyStore.load().first?.activityContext)
        XCTAssertEqual(pendingContext.activitySegments, expectedSegments)
        XCTAssertEqual(healthStore.saveCallCount, 0)

        healthStore.authorizationState = .authorized
        appStore.requestHealthAuthorization()
        waitUntil { healthStore.saveCallCount == 1 }

        let savedContext = try XCTUnwrap(healthStore.savedActivityContexts.first ?? nil)
        XCTAssertEqual(savedContext.boardID, board.id)
        XCTAssertEqual(savedContext.activitySegments, expectedSegments)
    }

    func testCompletionConvenienceOverloadForwardsSelectedEitherHand() throws {
        let suiteName = "AppStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("lattice.mxedge-lift-small", forKey: "HangTen.selectedBoardID.v1")
        defaults.set(true, forKey: "HangTen.healthAuthorizationRequested.v1")
        let historyStore = LocalWorkoutHistoryStore(defaults: defaults)
        let healthStore = FakeWorkoutHealthStore()
        let appStore = AppStore(
            healthKitService: healthStore,
            workoutHistoryStore: historyStore,
            defaults: defaults
        )
        let plan = activityPlan(
            requirement: ContactRequirement(
                kind: .edge,
                depth: .range(.init(minimum: 14, maximum: 14)),
                handCapacity: 1,
                selection: .single
            ),
            handUse: .either,
            side: .both
        )

        appStore.markSessionComplete(
            plan,
            startDate: Date(timeIntervalSinceReferenceDate: 1_000),
            endDate: Date(timeIntervalSinceReferenceDate: 1_010),
            selectedHandSide: .right
        )
        waitUntil { healthStore.saveCallCount == 1 }

        let context = try XCTUnwrap(healthStore.savedActivityContexts.first ?? nil)
        let segment = try XCTUnwrap(context.activitySegments.first)
        XCTAssertEqual(segment.handUse, .single)
        XCTAssertEqual(segment.side, .right)
    }

    func testCompletionForwardsAlternateHandPreferenceWithoutHandSideRequired() throws {
        let suiteName = "AppStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("lattice.mxedge-lift-small", forKey: "HangTen.selectedBoardID.v1")
        defaults.set(true, forKey: "HangTen.healthAuthorizationRequested.v1")
        let historyStore = LocalWorkoutHistoryStore(defaults: defaults)
        let healthStore = FakeWorkoutHealthStore()
        let appStore = AppStore(
            healthKitService: healthStore,
            workoutHistoryStore: historyStore,
            defaults: defaults
        )
        let plan = activityPlan(
            requirement: ContactRequirement(
                kind: .edge,
                depth: .range(.init(minimum: 14, maximum: 14)),
                handCapacity: 1,
                selection: .single
            ),
            handUse: .either,
            side: .both
        )
        let sessionSteps = WorkoutSessionHandResolver.sessionSteps(
            from: plan.steps,
            preference: .alternate,
            boardIsOneHanded: appStore.board(for: plan).isOneHanded
        )

        appStore.markSessionComplete(
            plan,
            startDate: Date(timeIntervalSinceReferenceDate: 1_000),
            endDate: Date(timeIntervalSinceReferenceDate: 1_020),
            handPreference: .alternate,
            sessionSteps: sessionSteps
        )
        waitUntil { healthStore.saveCallCount == 1 }

        let context = try XCTUnwrap(healthStore.savedActivityContexts.first ?? nil)
        XCTAssertEqual(context.activitySegments.count, 2)
        XCTAssertEqual(context.activitySegments.map(\.side), [.left, .right])
        XCTAssertEqual(
            context.activitySegments.map(\.handUse),
            [.single, .single]
        )
        XCTAssertNil(appStore.healthAuthorizationError)
    }

    func testCompletionForwardsBothHandPreferenceAsDoubleBoth() throws {
        let suiteName = "AppStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("lattice.mxedge-lift-small", forKey: "HangTen.selectedBoardID.v1")
        defaults.set(true, forKey: "HangTen.healthAuthorizationRequested.v1")
        let historyStore = LocalWorkoutHistoryStore(defaults: defaults)
        let healthStore = FakeWorkoutHealthStore()
        let appStore = AppStore(
            healthKitService: healthStore,
            workoutHistoryStore: historyStore,
            defaults: defaults
        )
        let plan = activityPlan(
            requirement: ContactRequirement(
                kind: .edge,
                depth: .range(.init(minimum: 14, maximum: 14)),
                handCapacity: 1,
                selection: .single
            ),
            handUse: .either,
            side: .both
        )

        appStore.markSessionComplete(
            plan,
            startDate: Date(timeIntervalSinceReferenceDate: 1_000),
            endDate: Date(timeIntervalSinceReferenceDate: 1_010),
            handPreference: .both
        )
        waitUntil { healthStore.saveCallCount == 1 }

        let context = try XCTUnwrap(healthStore.savedActivityContexts.first ?? nil)
        let segment = try XCTUnwrap(context.activitySegments.first)
        XCTAssertEqual(segment.handUse, .double)
        XCTAssertEqual(segment.side, .both)
        XCTAssertNil(appStore.healthAuthorizationError)
    }

    func testBilateralDoubleOnOneHandedBoardIsCompatibleViaBothModeSingleHold() {
        let board = oneHandedCompatibilityBoard()
        let requirement = ContactRequirement.kind(.pocket, selection: .bilateralPair)
        let plan = TrainingPlan(
            id: "one-handed-bilateral",
            title: "One-handed bilateral",
            subtitle: "",
            level: "",
            sourceLabel: "",
            sourceURL: URL(string: "https://example.com/one-handed-bilateral")!,
            provenance: .adapted,
            boardID: board.id,
            steps: [
                WorkoutStep(
                    id: "bilateral-step",
                    number: 1,
                    title: "Bilateral",
                    instruction: "",
                    accessory: "",
                    duration: 10,
                    phase: .hang,
                    segments: [
                        WorkoutSegment(
                            kind: .work,
                            target: .fromLegacyTargets([requirement]),
                            timing: .fixed,
                            duration: 10
                        )
                    ],
                    handUse: .double,
                    side: .both
                )
            ]
        )
        let store = AppStore(defaults: makeDefaults())

        XCTAssertFalse(
            store.isIncompatible(plan, on: board),
            "Both-hands on a one-handed board must be compatible when single-hold materialization resolves"
        )
        XCTAssertEqual(
            store.contactIDs(for: plan.steps[0], on: board),
            ["one-handed-pocket"]
        )
    }

    func testEitherHandOnOneHandedBoardContactIDsIncludeBothModeSingleHold() {
        let board = oneHandedCompatibilityBoard()
        let requirement = ContactRequirement.kind(.pocket, selection: .single)
        let step = WorkoutStep(
            id: "either-step",
            number: 1,
            title: "Either",
            instruction: "",
            accessory: "",
            duration: 10,
            phase: .hang,
            segments: [
                WorkoutSegment(
                    kind: .work,
                    target: .fromLegacyTargets([requirement]),
                    timing: .fixed,
                    duration: 10
                )
            ],
            handUse: .either,
            side: .both
        )
        let plan = TrainingPlan(
            id: "one-handed-either",
            title: "One-handed either",
            subtitle: "",
            level: "",
            sourceLabel: "",
            sourceURL: URL(string: "https://example.com/one-handed-either")!,
            provenance: .adapted,
            boardID: board.id,
            steps: [step]
        )
        let store = AppStore(defaults: makeDefaults())

        XCTAssertFalse(store.isIncompatible(plan, on: board))
        XCTAssertEqual(store.contactIDs(for: step, on: board), ["one-handed-pocket"])
    }

    func testUnresolvableEitherHandOnOneHandedBoardRemainsIncompatible() {
        let board = oneHandedCompatibilityBoard()
        let requirement = ContactRequirement.kind(.sloper, selection: .single)
        let plan = TrainingPlan(
            id: "one-handed-missing",
            title: "Missing hold",
            subtitle: "",
            level: "",
            sourceLabel: "",
            sourceURL: URL(string: "https://example.com/one-handed-missing")!,
            provenance: .adapted,
            boardID: board.id,
            steps: [
                WorkoutStep(
                    id: "missing-step",
                    number: 1,
                    title: "Missing",
                    instruction: "",
                    accessory: "",
                    duration: 10,
                    phase: .hang,
                    segments: [
                        WorkoutSegment(
                            kind: .work,
                            target: .fromLegacyTargets([requirement]),
                            timing: .fixed,
                            duration: 10
                        )
                    ],
                    handUse: .either,
                    side: .both
                )
            ]
        )
        let store = AppStore(defaults: makeDefaults())

        XCTAssertTrue(
            store.isIncompatible(plan, on: board),
            "Alternate and both-mode paths must both fail when no contact matches"
        )
        XCTAssertEqual(store.contactIDs(for: plan.steps[0], on: board), [])
    }

    func testWriteOnlyHealthStoreUsesLocalFallbackWhenHistoryReadIsUnsupported() {
        let suiteName = "AppStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(true, forKey: Self.healthAuthorizationRequestedKey)

        let local = PendingWorkoutRecord(
            id: UUID(),
            planTitle: "Write-only Plan",
            startDate: Date(timeIntervalSinceReferenceDate: 1_000),
            endDate: Date(timeIntervalSinceReferenceDate: 1_600),
            healthUploadAttempted: false,
            healthWorkoutUUID: nil,
            shouldUploadToHealthKit: false
        )
        let historyStore = LocalWorkoutHistoryStore(defaults: defaults)
        historyStore.replace([local])
        let healthStore = FakeHealthWorkoutSaving()
        let appStore = AppStore(
            healthKitService: healthStore,
            workoutHistoryStore: historyStore,
            defaults: defaults
        )

        appStore.refreshWorkoutHistory()
        waitUntil { appStore.healthAuthorizationError != nil }

        XCTAssertEqual(appStore.workoutHistory.source, .localFallback)
        XCTAssertEqual(appStore.workoutHistory.entries.map(\.id), [local.id])
        XCTAssertEqual(
            appStore.healthAuthorizationError,
            "Apple Health history could not sync. Local history remains available."
        )
    }

    func testCompletionAfterConnectPreservesActivityContextForHealthWorkoutSaving() throws {
        let suiteName = "AppStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let healthStore = FakeHealthWorkoutSaving()
        healthStore.authorizationState = .notDetermined
        let appStore = AppStore(
            healthKitService: healthStore,
            workoutHistoryStore: LocalWorkoutHistoryStore(defaults: defaults),
            defaults: defaults
        )
        let plan = activityPlan(requirement: nil)
        let board = appStore.board(for: plan)
        let startDate = Date(timeIntervalSinceReferenceDate: 1_000)
        let endDate = Date(timeIntervalSinceReferenceDate: 1_600)
        let expectedActivitySegments = try WorkoutActivityRecorder().segments(
            for: plan,
            on: board,
            stopwatchDurations: [:]
        )

        XCTAssertFalse(expectedActivitySegments.isEmpty)

        healthStore.authorizationState = .authorized
        appStore.requestHealthAuthorization()
        waitUntil { appStore.healthAuthorizationState == .authorized }
        appStore.markSessionComplete(
            plan,
            board: board,
            stopwatchDurations: [:],
            startDate: startDate,
            endDate: endDate
        )
        waitUntil { healthStore.savedWorkouts.count == 1 }

        let savedWorkout = try XCTUnwrap(healthStore.savedWorkouts.first)
        XCTAssertEqual(savedWorkout.boardID, board.id)
        XCTAssertEqual(savedWorkout.boardName, board.name)
        XCTAssertEqual(savedWorkout.activitySegments, expectedActivitySegments)
    }

    func testConnectEnablesHealthKitRefreshAndPendingMigration() {
        let suiteName = "AppStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let local = PendingWorkoutRecord(
            id: UUID(),
            planTitle: "Migration Plan",
            startDate: Date(timeIntervalSinceReferenceDate: 1_000),
            endDate: Date(timeIntervalSinceReferenceDate: 1_600),
            healthUploadAttempted: false,
            healthWorkoutUUID: nil
        )
        let historyStore = LocalWorkoutHistoryStore(defaults: defaults)
        historyStore.replace([local])
        let healthStore = FakeWorkoutHealthStore()
        healthStore.authorizationState = .notDetermined
        let appStore = AppStore(
            healthKitService: healthStore,
            workoutHistoryStore: historyStore,
            defaults: defaults
        )

        appStore.refreshHealthAuthorization()
        waitUntil { appStore.workoutHistory.sessionCount == 1 }
        XCTAssertEqual(healthStore.fetchCallCount, 0)
        XCTAssertEqual(healthStore.saveCallCount, 0)

        healthStore.authorizationState = .authorized
        appStore.requestHealthAuthorization()
        waitUntil { healthStore.saveCallCount == 1 }

        XCTAssertEqual(healthStore.requestCallCount, 1)
        XCTAssertGreaterThan(healthStore.fetchCallCount, 0)
        XCTAssertTrue(defaults.bool(forKey: Self.healthAuthorizationRequestedKey))
    }

    func testCancelledAuthorizationKeepsConnectActionAvailableAfterRequestWasPersisted() {
        let suiteName = "AppStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(true, forKey: Self.healthAuthorizationRequestedKey)

        let healthStore = FakeWorkoutHealthStore()
        healthStore.authorizationState = .notDetermined
        let appStore = AppStore(
            healthKitService: healthStore,
            workoutHistoryStore: LocalWorkoutHistoryStore(defaults: defaults),
            defaults: defaults
        )

        appStore.requestHealthAuthorization()
        waitUntil { healthStore.requestCallCount == 1 }

        XCTAssertEqual(appStore.healthAuthorizationState, .notDetermined)
        XCTAssertTrue(appStore.hasRequestedHealthAuthorization)
        XCTAssertTrue(appStore.shouldShowConnectAppleHealth)
    }

    func testAuthorizedEmptyHealthKitHistoryHidesConnectActionAfterRefresh() {
        let suiteName = "AppStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(true, forKey: Self.healthAuthorizationRequestedKey)

        let healthStore = FakeWorkoutHealthStore(fetchResult: .success([]))
        healthStore.authorizationState = .authorized
        let appStore = AppStore(
            healthKitService: healthStore,
            workoutHistoryStore: LocalWorkoutHistoryStore(defaults: defaults),
            defaults: defaults
        )

        appStore.refreshHealthAuthorization()
        waitUntil { appStore.workoutHistory.source == .healthKit }

        XCTAssertEqual(appStore.healthAuthorizationState, .authorized)
        XCTAssertTrue(appStore.workoutHistory.entries.isEmpty)
        XCTAssertFalse(appStore.shouldShowConnectAppleHealth)
    }

    func testAuthorizedHealthKitHidesConnectActionWithoutPersistedRequestFlag() {
        let suiteName = "AppStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let healthStore = FakeWorkoutHealthStore(fetchResult: .success([]))
        healthStore.authorizationState = .authorized
        let appStore = AppStore(
            healthKitService: healthStore,
            workoutHistoryStore: LocalWorkoutHistoryStore(defaults: defaults),
            defaults: defaults
        )

        XCTAssertFalse(appStore.hasRequestedHealthAuthorization)
        XCTAssertFalse(appStore.shouldShowConnectAppleHealth)
    }

    func testAuthorizedHealthKitReconcilesSyncAndImportsHistoryWithoutPrompting() {
        let suiteName = "AppStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let healthRecord = HealthWorkoutRecord(
            id: UUID(),
            activityTypeRawValue: HKWorkoutActivityType.functionalStrengthTraining.rawValue,
            brandName: HangTenHealthMetadata.brandName,
            planTitle: "Authorized Plan",
            sessionID: UUID(),
            startDate: Date(timeIntervalSinceReferenceDate: 1_000),
            endDate: Date(timeIntervalSinceReferenceDate: 1_600)
        )
        let healthStore = FakeWorkoutHealthStore(fetchResult: .success([healthRecord]))
        healthStore.authorizationState = .authorized
        let appStore = AppStore(
            healthKitService: healthStore,
            workoutHistoryStore: LocalWorkoutHistoryStore(defaults: defaults),
            defaults: defaults
        )

        XCTAssertFalse(appStore.hasRequestedHealthAuthorization)
        XCTAssertFalse(defaults.bool(forKey: Self.healthAuthorizationRequestedKey))

        appStore.refreshHealthAuthorization()
        waitUntil { appStore.workoutHistory.source == .healthKit }

        XCTAssertEqual(appStore.healthAuthorizationState, .authorized)
        XCTAssertTrue(appStore.hasRequestedHealthAuthorization)
        XCTAssertTrue(defaults.bool(forKey: Self.healthAuthorizationRequestedKey))
        XCTAssertEqual(appStore.workoutHistory.entries.map(\.id), [healthRecord.id])
        XCTAssertGreaterThan(healthStore.fetchCallCount, 0)
        XCTAssertEqual(healthStore.requestCallCount, 0)
        XCTAssertEqual(healthStore.saveCallCount, 0)
        XCTAssertFalse(appStore.shouldShowConnectAppleHealth)
    }

    func testNotDeterminedWithoutPersistedRequestFlagKeepsConnectActionAndLocalHistory() {
        let suiteName = "AppStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let healthStore = FakeWorkoutHealthStore(fetchResult: .success([]))
        healthStore.authorizationState = .notDetermined
        let appStore = AppStore(
            healthKitService: healthStore,
            workoutHistoryStore: LocalWorkoutHistoryStore(defaults: defaults),
            defaults: defaults
        )

        XCTAssertEqual(appStore.healthAuthorizationState, .notDetermined)
        XCTAssertFalse(appStore.hasRequestedHealthAuthorization)
        XCTAssertFalse(defaults.bool(forKey: Self.healthAuthorizationRequestedKey))
        XCTAssertTrue(appStore.shouldShowConnectAppleHealth)

        appStore.refreshHealthAuthorization()

        XCTAssertEqual(appStore.healthAuthorizationState, .notDetermined)
        XCTAssertEqual(appStore.workoutHistory.source, .unavailable)
        XCTAssertEqual(healthStore.fetchCallCount, 0)
        XCTAssertEqual(healthStore.requestCallCount, 0)
    }

    func testCompletingSessionUpdatesHistorySnapshotAndSendsPersistedLocalIDToHealthStore() {
        let suiteName = "AppStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(true, forKey: Self.healthAuthorizationRequestedKey)

        let historyStore = LocalWorkoutHistoryStore(defaults: defaults)
        let healthStore = FakeWorkoutHealthStore()
        let appStore = AppStore(
            healthKitService: healthStore,
            workoutHistoryStore: historyStore,
            defaults: defaults
        )
        let startDate = Date(timeIntervalSinceReferenceDate: 1_000)
        let endDate = Date(timeIntervalSinceReferenceDate: 1_600)

        let plan = activityPlan(requirement: nil)
        appStore.markSessionComplete(plan, startDate: startDate, endDate: endDate)

        waitForHistory(in: appStore)

        let persistedRecords = historyStore.load()
        XCTAssertEqual(persistedRecords.count, 1)
        XCTAssertEqual(healthStore.savedIDs, [persistedRecords[0].id])
        XCTAssertEqual(persistedRecords[0].planTitle, plan.title)
        XCTAssertEqual(persistedRecords[0].startDate, startDate)
        XCTAssertEqual(persistedRecords[0].endDate, endDate)
        XCTAssertEqual(appStore.workoutHistory.source, .localFallback)
        XCTAssertEqual(appStore.workoutHistory.entries.map(\.id), [persistedRecords[0].id])
        XCTAssertEqual(appStore.workoutHistory.sessionCount, 1)
        XCTAssertEqual(appStore.workoutHistory.latestSessionTitle, plan.title)
        XCTAssertEqual(appStore.sessionsCompleted, 1)
        XCTAssertEqual(appStore.lastSessionTitle, plan.title)
    }

    func testRefreshFailureShowsHistorySyncErrorAndSuccessfulRefreshClearsIt() {
        let suiteName = "AppStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(true, forKey: Self.healthAuthorizationRequestedKey)
        let historyStore = LocalWorkoutHistoryStore(defaults: defaults)
        historyStore.replace([
            PendingWorkoutRecord(
                id: UUID(),
                planTitle: "Local Plan",
                startDate: Date(timeIntervalSinceReferenceDate: 1_000),
                endDate: Date(timeIntervalSinceReferenceDate: 1_600),
                healthUploadAttempted: true,
                healthWorkoutUUID: nil
            )
        ])
        let healthStore = FakeWorkoutHealthStore(fetchResult: .failure(FakeHealthError.failed))
        let appStore = AppStore(
            healthKitService: healthStore,
            workoutHistoryStore: historyStore,
            defaults: defaults
        )

        appStore.refreshWorkoutHistory()
        waitUntil { appStore.healthAuthorizationError != nil }

        XCTAssertEqual(
            appStore.healthAuthorizationError,
            "Apple Health history could not sync. Local history remains available."
        )
        healthStore.fetchResult = .success([])

        appStore.refreshWorkoutHistory()
        waitUntil { appStore.healthAuthorizationError == nil }

        XCTAssertNil(appStore.healthAuthorizationError)
        XCTAssertEqual(appStore.workoutHistory.source, .localFallback)
    }

    func testCompletionFailureShowsRetrySyncError() {
        let suiteName = "AppStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(true, forKey: Self.healthAuthorizationRequestedKey)
        let historyStore = LocalWorkoutHistoryStore(defaults: defaults)
        let healthStore = FakeWorkoutHealthStore(saveResult: .failure(FakeHealthError.failed))
        let appStore = AppStore(
            healthKitService: healthStore,
            workoutHistoryStore: historyStore,
            defaults: defaults
        )

        appStore.markSessionComplete(
            activityPlan(requirement: nil),
            startDate: Date(timeIntervalSinceReferenceDate: 1_000),
            endDate: Date(timeIntervalSinceReferenceDate: 1_600)
        )
        waitUntil { appStore.healthAuthorizationError != nil }

        XCTAssertEqual(
            appStore.healthAuthorizationError,
            "Session was saved locally and will retry Apple Health sync."
        )
    }

    func testActivityRecordingFailureKeepsLocalHistoryAndDoesNotSaveIncompleteHealthWorkout() async {
        let suiteName = "AppStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(true, forKey: Self.healthAuthorizationRequestedKey)
        let historyStore = LocalWorkoutHistoryStore(defaults: defaults)
        let healthStore = FakeWorkoutHealthStore()
        let appStore = AppStore(
            healthKitService: healthStore,
            workoutHistoryStore: historyStore,
            defaults: defaults
        )
        let plan = activityPlan(requirement: nil, timing: .stopwatch)
        let stopwatchStep = plan.steps.first { step in
            step.segments.contains { $0.timing == .stopwatch }
        }!
        let stopwatchIndex = stopwatchStep.segments.firstIndex { $0.timing == .stopwatch }!
        let invalidDuration = WorkoutActivitySegmentKey(
            stepID: stopwatchStep.id,
            segmentIndex: stopwatchIndex
        )

        let historyRecorded = expectation(description: "local history published after recording failure")
        let historyObservation = appStore.$workoutHistory
            .filter { $0.sessionCount == 1 }
            .prefix(1)
            .sink { _ in historyRecorded.fulfill() }
        defer { historyObservation.cancel() }

        appStore.markSessionComplete(
            plan,
            board: appStore.board(for: plan),
            stopwatchDurations: [invalidDuration: -.infinity],
            startDate: Date(timeIntervalSinceReferenceDate: 1_000),
            endDate: Date(timeIntervalSinceReferenceDate: 1_600)
        )
        await fulfillment(of: [historyRecorded], timeout: 5)

        XCTAssertEqual(appStore.workoutHistory.sessionCount, 1)
        XCTAssertEqual(historyStore.load().count, 1)
        XCTAssertEqual(
            appStore.healthAuthorizationError,
            "Session logged in Hang Ten, but Hang Ten could not use the recorded workout duration."
        )
        XCTAssertEqual(healthStore.saveCallCount, 0)
    }

    func testCoalescedRefreshPreservesCompletionErrorUntilIndependentRefresh() {
        let suiteName = "AppStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(true, forKey: Self.healthAuthorizationRequestedKey)
        let historyStore = LocalWorkoutHistoryStore(defaults: defaults)
        let healthStore = FakeWorkoutHealthStore(
            saveResult: .failure(FakeHealthError.failed),
            deferSave: true
        )
        let appStore = AppStore(
            healthKitService: healthStore,
            workoutHistoryStore: historyStore,
            defaults: defaults
        )

        appStore.markSessionComplete(
            activityPlan(requirement: nil),
            startDate: Date(timeIntervalSinceReferenceDate: 1_000),
            endDate: Date(timeIntervalSinceReferenceDate: 1_600)
        )
        waitUntil { healthStore.saveCallCount == 1 }
        appStore.refreshWorkoutHistory()
        healthStore.completeNextSave()
        waitUntil { appStore.healthAuthorizationError != nil }

        XCTAssertEqual(
            appStore.healthAuthorizationError,
            "Session was saved locally and will retry Apple Health sync."
        )

        healthStore.saveResult = .success(UUID())
        healthStore.deferSave = false
        appStore.refreshWorkoutHistory()
        waitUntil { appStore.healthAuthorizationError == nil }
        XCTAssertNil(appStore.healthAuthorizationError)

        healthStore.fetchResult = .failure(FakeHealthError.failed)
        appStore.refreshWorkoutHistory()
        waitUntil { appStore.healthAuthorizationError != nil }

        XCTAssertEqual(
            appStore.healthAuthorizationError,
            "Apple Health history could not sync. Local history remains available."
        )
    }

    func testAuthorizationRequestResetsCompletionErrorPriorityBeforeRefreshFailure() async {
        let suiteName = "AppStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(true, forKey: Self.healthAuthorizationRequestedKey)
        let historyStore = LocalWorkoutHistoryStore(defaults: defaults)
        let healthStore = FakeWorkoutHealthStore(saveResult: .failure(FakeHealthError.failed))
        let appStore = AppStore(
            healthKitService: healthStore,
            workoutHistoryStore: historyStore,
            defaults: defaults
        )

        // Await published events so the main queue can deliver history callbacks
        // even while a cold simulator is initializing the app's rendering services.
        // CI took 10 s here while cold graphics startup delayed the callback.
        let completionFailed = expectation(description: "completion sync error published")
        let completionObservation = appStore.$healthAuthorizationError
            .filter { $0 == "Session was saved locally and will retry Apple Health sync." }
            .prefix(1)
            .sink { _ in completionFailed.fulfill() }
        defer { completionObservation.cancel() }

        appStore.markSessionComplete(
            activityPlan(requirement: nil),
            startDate: Date(timeIntervalSinceReferenceDate: 1_000),
            endDate: Date(timeIntervalSinceReferenceDate: 1_600)
        )
        await fulfillment(of: [completionFailed], timeout: 15)
        XCTAssertEqual(
            appStore.healthAuthorizationError,
            "Session was saved locally and will retry Apple Health sync."
        )
        healthStore.fetchResult = .failure(FakeHealthError.failed)

        let refreshFailed = expectation(description: "history refresh error published")
        let refreshObservation = appStore.$healthAuthorizationError
            .filter { $0 == "Apple Health history could not sync. Local history remains available." }
            .prefix(1)
            .sink { _ in refreshFailed.fulfill() }
        defer { refreshObservation.cancel() }

        appStore.requestHealthAuthorization()
        await fulfillment(of: [refreshFailed], timeout: 5)

        XCTAssertEqual(
            appStore.healthAuthorizationError,
            "Apple Health history could not sync. Local history remains available."
        )
    }

    func testCompletionFailsClosedWhenStepGripMetadataIsUnknown() {
        let contact = PhysicalContact(
            id: "edge",
            name: "Edge",
            kind: .edge,
            gripTypes: [.openHand]
        )
        let board = activityBoard(contacts: [contact])
        assertCompletionFailsForUnresolvedTarget(
            plan: activityPlan(
                requirement: .kind(.edge, selection: .single),
                gripType: .halfCrimp,
                boardID: board.id
            ),
            board: board
        )
    }

    func testCompletionRecordsSingleSemanticTargetWithoutSideMetadata() throws {
        let contact = PhysicalContact(id: "edge", name: "Edge", kind: .edge)
        let defaults = makeDefaults()
        defaults.set(true, forKey: Self.healthAuthorizationRequestedKey)
        let healthStore = FakeWorkoutHealthStore()
        let appStore = AppStore(healthKitService: healthStore, defaults: defaults)

        appStore.markSessionComplete(
            activityPlan(
                requirement: .kind(.edge, selection: .single),
                handUse: .single,
                side: .left
            ),
            board: activityBoard(contacts: [contact]),
            stopwatchDurations: [:],
            startDate: Date(timeIntervalSinceReferenceDate: 1_000),
            endDate: Date(timeIntervalSinceReferenceDate: 1_010)
        )
        waitUntil { healthStore.saveCallCount == 1 }

        XCTAssertNil(appStore.healthAuthorizationError)
        let context = try XCTUnwrap(healthStore.savedActivityContexts.first ?? nil)
        XCTAssertEqual(
            context.activitySegments.first?.target?.resolvedContactSnapshot?.contactIDs,
            ["edge"]
        )
    }

    func testCompletionFailsClosedWhenBilateralPairMetadataIsUnknown() {
        let contacts = [
            PhysicalContact(id: "left", name: "Left edge", kind: .edge),
            PhysicalContact(id: "right", name: "Right edge", kind: .edge)
        ]
        let board = activityBoard(contacts: contacts)
        assertCompletionFailsForUnresolvedTarget(
            plan: activityPlan(
                requirement: .kind(.edge, selection: .bilateralPair),
                boardID: board.id
            ),
            board: board
        )
    }

    func testCompletionRecordsSourceLinkedTargetlessWorkWithoutFabricatedHold() throws {
        let defaults = makeDefaults()
        defaults.set(true, forKey: Self.healthAuthorizationRequestedKey)
        let healthStore = FakeWorkoutHealthStore()
        let appStore = AppStore(
            healthKitService: healthStore,
            defaults: defaults
        )
        let plan = activityPlan(requirement: nil)
        let board = activityBoard(contacts: [])

        appStore.markSessionComplete(
            plan,
            board: board,
            stopwatchDurations: [:],
            startDate: Date(timeIntervalSinceReferenceDate: 1_000),
            endDate: Date(timeIntervalSinceReferenceDate: 1_010)
        )
        waitUntil { healthStore.saveCallCount == 1 }

        XCTAssertNil(appStore.healthAuthorizationError)
        let context = try XCTUnwrap(healthStore.savedActivityContexts.first ?? nil)
        XCTAssertEqual(context.activitySegments.count, 1)
        let activityJSON = try WorkoutActivityRecorder().json(
            for: WorkoutActivityMetadata(segments: context.activitySegments)
        )
        XCTAssertTrue(activityJSON.contains(#""target":{"kind":"selfSelected"}"#))
    }

    private func assertCompletionFailsForUnresolvedTarget(
        plan: TrainingPlan,
        board: BoardRevision,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let defaults = makeDefaults()
        defaults.set(true, forKey: Self.healthAuthorizationRequestedKey)
        let healthStore = FakeWorkoutHealthStore()
        let appStore = AppStore(
            healthKitService: healthStore,
            defaults: defaults
        )

        appStore.markSessionComplete(
            plan,
            board: board,
            stopwatchDurations: [:],
            startDate: Date(timeIntervalSinceReferenceDate: 1_000),
            endDate: Date(timeIntervalSinceReferenceDate: 1_010)
        )
        waitUntil({ appStore.healthAuthorizationError != nil }, file: file, line: line)

        XCTAssertEqual(
            appStore.healthAuthorizationError,
            "Session logged in Hang Ten, but Hang Ten could not match a workout activity to the selected board.",
            file: file,
            line: line
        )
        XCTAssertEqual(healthStore.saveCallCount, 0, file: file, line: line)
    }

    private func activityPlan(
        requirement: ContactRequirement?,
        gripType: GripType? = nil,
        handUse: WorkoutHandUse = .double,
        side: WorkoutSide = .both,
        timing: WorkoutSegmentTiming = .fixed,
        boardID: String? = nil
    ) -> TrainingPlan {
        let targets = requirement.map { [$0] } ?? []
        return TrainingPlan(
            id: "activity-plan",
            title: "Activity plan",
            subtitle: "",
            level: "",
            sourceLabel: "Source fixture",
            sourceURL: URL(string: "https://example.com/source")!,
            provenance: .adapted,
            boardID: boardID,
            steps: [
                WorkoutStep(
                    id: "activity-step",
                    number: 1,
                    title: "Activity step",
                    instruction: "Perform the source task.",
                    accessory: "10s",
                    duration: 10,
                    phase: .hang,
                    segments: [
                        WorkoutSegment(
                            kind: .work,
                            target: .fromLegacyTargets(targets),
                            timing: timing,
                            duration: timing == .fixed ? 10 : nil
                        )
                    ],
                    gripType: gripType,
                    handUse: handUse,
                    side: side,
                    timedWorkDuration: timing == .fixed ? 10 : nil
                )
            ]
        )
    }

    private func validCustomRoutineDefinition() throws -> CustomRoutineDefinition {
        let plan = activityPlan(
            requirement: .kind(.jug)
        )
        return try CustomRoutineStore.definition(
            from: plan,
            metadata: PlanMetadata(
                title: plan.title,
                subtitle: plan.subtitle,
                level: plan.level,
                sourceLabel: plan.sourceLabel,
                sourceURL: plan.sourceURL,
                provenance: .custom
            ),
            id: "custom.\(UUID().uuidString)"
        )
    }

    private func activityBoard(contacts: [PhysicalContact]) -> BoardRevision {
        let geometry = Dictionary(uniqueKeysWithValues: contacts.map { contact in
            (
                contact.id,
                [BoardContactPiece(
                    id: "\(contact.id)-piece",
                    contactID: contact.id,
                    frame: CGRect(x: 0, y: 0, width: 0.1, height: 0.1),
                    shape: .roundedRect(cornerRadiusFraction: 0),
                    treatment: .surface
                )]
            )
        })
        return BoardRevision(
            id: "activity-board",
            revisionID: "fixture",
            manufacturer: "Fixture",
            name: "Activity board",
            subtitle: "",
            dimensions: nil,
            aspectRatio: 1,
            contacts: contacts,
            productURL: URL(string: "https://example.com/board")!,
            photoAssetName: nil,
            presentations: [
                BoardPresentation(
                    id: "front",
                    name: "Front",
                    aspectRatio: 1,
                    isDefault: true,
                    media: .raster(
                        BoardRasterMedia(assetPath: "", contactGeometry: geometry)
                    )
                )
            ]
        )
    }

    private func modelActivityBoard(contact: PhysicalContact) -> BoardRevision {
        let descriptor = BoardModelDescriptor(
            schemaVersion: 1,
            coordinateFrame: "board-face-normalized-v1",
            modelSHA256: "activity-board-model-sha256",
            modelBounds: BoardModelBounds(
                minimum: [0, 0, 0],
                maximum: [1, 1, 0.1]
            ),
            nodes: [],
            contacts: [
                contact.id: BoardModelContactDescriptor(
                    nodeIDs: ["Board/Contact/medium-edge"],
                    facePlaneAABB: BoardModelFacePlaneAABB(
                        minimum: [0.1, 0.1, 0],
                        maximum: [0.9, 0.3, 0.1]
                    ),
                    center: [0.5, 0.2, 0.05]
                )
            ]
        )
        return BoardRevision(
            id: "activity-board",
            revisionID: "activity-board-revision",
            manufacturer: "Fixture",
            name: "Activity board",
            subtitle: "",
            dimensions: nil,
            aspectRatio: 1,
            contacts: [contact],
            productURL: URL(string: "https://example.com/board")!,
            photoAssetName: nil,
            presentations: [
                BoardPresentation(
                    id: "model",
                    name: "Model",
                    aspectRatio: 1,
                    isDefault: true,
                    media: .model(
                        BoardModelMedia(
                            assetPath: "assets/board.usdz",
                            descriptorPath: "assets/board.model.json",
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
            ]
        )
    }

    private func waitForHistory(
        in appStore: AppStore,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let historyPublished = XCTestExpectation(description: "Completed session published to workout history")
        let subscription = appStore.$workoutHistory
            .first { $0.sessionCount == 1 }
            .sink { _ in historyPublished.fulfill() }
        defer { subscription.cancel() }

        XCTAssertEqual(
            XCTWaiter.wait(for: [historyPublished], timeout: 10),
            .completed,
            "Workout history did not publish the completed session",
            file: file,
            line: line
        )
        XCTAssertEqual(appStore.workoutHistory.sessionCount, 1, file: file, line: line)
    }

    private func waitUntil(
        _ condition: @escaping () -> Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard !condition() else { return }
        let conditionMet = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in condition() },
            object: nil
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [conditionMet], timeout: 10),
            .completed,
            "Asynchronous AppStore condition was not satisfied",
            file: file,
            line: line
        )
        XCTAssertTrue(condition(), file: file, line: line)
    }
private enum FakeHealthError: Error {
    case failed
}

private final class FakeHealthWorkoutSaving: HealthWorkoutSaving {
    struct SavedWorkout {
        let boardID: String
        let boardName: String
        let activitySegments: [RecordedActivitySegment]
    }

    private let lock = NSLock()
    private var authorizationStateValue: HealthAuthorizationState = .authorized
    private var savedWorkoutsValue: [SavedWorkout] = []

    var authorizationState: HealthAuthorizationState {
        get { withLock { authorizationStateValue } }
        set { withLock { authorizationStateValue = newValue } }
    }

    var savedWorkouts: [SavedWorkout] {
        withLock { savedWorkoutsValue }
    }

    deinit {}

    func requestAuthorization(
        completion: @escaping (HealthAuthorizationState, Error?) -> Void
    ) {
        let state = withLock { authorizationStateValue }
        completion(state, nil)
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
        withLock {
            savedWorkoutsValue.append(
                SavedWorkout(
                    boardID: boardID,
                    boardName: boardName,
                    activitySegments: activitySegments
                )
            )
        }
        completion(nil)
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}

private final class FakeWorkoutHealthStore: WorkoutHealthStore {
    struct SavedActivityContext: Equatable {
        let boardID: String
        let boardName: String
        let activitySegments: [RecordedActivitySegment]
    }

    private let lock = NSLock()
    private var isHealthDataAvailableValue = true
    private var authorizationStateValue: HealthAuthorizationState = .authorized
    private var fetchResultValue: Result<[HealthWorkoutRecord], Error>
    private var saveResultValue: Result<UUID, Error>
    private var deferSaveValue: Bool
    private var savedIDsValue: [UUID] = []
    private var savedActivityContextsValue: [SavedActivityContext?] = []
    private var requestCallCountValue = 0
    private var fetchCallCountValue = 0
    private var saveCallCountValue = 0
    private var saveCompletions: [(Result<UUID, Error>) -> Void] = []

    var isHealthDataAvailable: Bool {
        get { withLock { isHealthDataAvailableValue } }
        set { withLock { isHealthDataAvailableValue = newValue } }
    }

    var authorizationState: HealthAuthorizationState {
        get { withLock { authorizationStateValue } }
        set { withLock { authorizationStateValue = newValue } }
    }

    var fetchResult: Result<[HealthWorkoutRecord], Error> {
        get { withLock { fetchResultValue } }
        set { withLock { fetchResultValue = newValue } }
    }

    var saveResult: Result<UUID, Error> {
        get { withLock { saveResultValue } }
        set { withLock { saveResultValue = newValue } }
    }

    var deferSave: Bool {
        get { withLock { deferSaveValue } }
        set { withLock { deferSaveValue = newValue } }
    }

    var savedIDs: [UUID] {
        withLock { savedIDsValue }
    }

    var savedActivityContexts: [SavedActivityContext?] {
        withLock { savedActivityContextsValue }
    }

    var requestCallCount: Int {
        withLock { requestCallCountValue }
    }

    var fetchCallCount: Int {
        withLock { fetchCallCountValue }
    }

    var saveCallCount: Int {
        withLock { saveCallCountValue }
    }

    init(
        authorizationState: HealthAuthorizationState = .authorized,
        fetchResult: Result<[HealthWorkoutRecord], Error> = .success([]),
        saveResult: Result<UUID, Error> = .success(UUID()),
        deferSave: Bool = false
    ) {
        authorizationStateValue = authorizationState
        fetchResultValue = fetchResult
        saveResultValue = saveResult
        deferSaveValue = deferSave
    }

    deinit {}

    func requestAuthorization(
        completion: @escaping (HealthAuthorizationState, Error?) -> Void
    ) {
        let state = withLock {
            requestCallCountValue += 1
            return authorizationStateValue
        }
        completion(state, nil)
    }

    func fetchHangTenWorkouts(
        completion: @escaping (Result<[HealthWorkoutRecord], Error>) -> Void
    ) {
        let result = withLock {
            fetchCallCountValue += 1
            return fetchResultValue
        }
        completion(result)
    }

    func saveCompletedWorkout(
        id: UUID,
        title: String,
        startDate: Date,
        endDate: Date,
        completion: @escaping (Result<UUID, Error>) -> Void
    ) {
        let (result, shouldDefer) = withLock {
            savedIDsValue.append(id)
            savedActivityContextsValue.append(nil)
            saveCallCountValue += 1
            let shouldDefer = deferSaveValue
            if shouldDefer {
                saveCompletions.append(completion)
            }
            return (saveResultValue, shouldDefer)
        }
        if !shouldDefer {
            completion(result)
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
        let (result, shouldDefer) = withLock {
            savedIDsValue.append(id)
            savedActivityContextsValue.append(
                SavedActivityContext(
                    boardID: boardID,
                    boardName: boardName,
                    activitySegments: activitySegments
                )
            )
            saveCallCountValue += 1
            let shouldDefer = deferSaveValue
            if shouldDefer {
                saveCompletions.append(completion)
            }
            return (saveResultValue, shouldDefer)
        }
        if !shouldDefer {
            completion(result)
        }
    }

    func completeNextSave() {
        let (completion, result) = withLock {
            precondition(
                !saveCompletions.isEmpty,
                "Expected a deferred HealthKit save completion before completing the next save."
            )
            return (saveCompletions.removeFirst(), saveResultValue)
        }
        completion(result)
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

}

    // Main-branch session persistence coverage continues in the same test case.
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppStoreTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    func testSavingCompletedSessionsConsumesOnlyTheTwoFreeCredits() {
        let defaults = makeDefaults()
        let accessStore = WorkoutAccessStore(defaults: defaults)
        let purchases = PurchaseManager(client: FakeStoreKitClient())
        let store = AppStore(
            defaults: defaults,
            workoutAccessStore: accessStore,
            purchaseManager: purchases
        )

        store.recordSavedWorkoutAccess()
        store.recordSavedWorkoutAccess()
        store.recordSavedWorkoutAccess()

        XCTAssertEqual(accessStore.freeWorkoutsUsed, 2)
        XCTAssertEqual(store.workoutLaunchDecision, .requiresPurchase)
    }

    func testPaidAccessDoesNotConsumeFreeWorkoutWhenSessionIsSaved() async {
        let defaults = makeDefaults()
        let accessStore = WorkoutAccessStore(defaults: defaults)
        let purchases = PurchaseManager(
            client: FakeStoreKitClient(
                currentEntitlement: .verified(
                    productID: PurchaseManager.lifetimeProductID
                )
            )
        )
        await purchases.prepare()
        let store = AppStore(
            defaults: defaults,
            workoutAccessStore: accessStore,
            purchaseManager: purchases
        )

        store.recordSavedWorkoutAccess()

        XCTAssertEqual(accessStore.freeWorkoutsUsed, 0)
        XCTAssertEqual(store.workoutLaunchDecision, .allowed)
    }

    func testVerifiedEntitlementAllowsLaunchWhenProductPreparationFails() async {
        let defaults = makeDefaults()
        let purchases = PurchaseManager(
            client: FakeStoreKitClient(
                product: nil,
                currentEntitlement: .verified(
                    productID: PurchaseManager.lifetimeProductID
                )
            )
        )
        await purchases.prepare()
        let store = AppStore(defaults: defaults, purchaseManager: purchases)

        XCTAssertEqual(purchases.state, .productLoadFailed)
        XCTAssertEqual(store.workoutLaunchDecision, .allowed)
    }

    /// Verifies that a successful append consumes a free-workout credit only after persistence completes.
    func testSuccessfulSessionPersistenceConsumesCreditOnlyAfterCompletion() async {
        let defaults = makeDefaults()
        let accessStore = WorkoutAccessStore(defaults: defaults)
        let sessionStore = ControllableAppendWorkoutSessionStore()
        let store = AppStore(
            workoutSessionStore: sessionStore,
            defaults: defaults,
            workoutAccessStore: accessStore,
            purchaseManager: PurchaseManager(client: FakeStoreKitClient())
        )
        let record = workoutSessionRecord()

        store.markSessionComplete(
            PlanCatalog.metoliusTenMinute,
            startDate: record.startDate,
            endDate: record.endDate,
            session: record
        )

        XCTAssertEqual(accessStore.freeWorkoutsUsed, 0)

        sessionStore.completeAppend(.success(()))
        await waitForSessionPersistence { accessStore.freeWorkoutsUsed == 1 }

        XCTAssertEqual(accessStore.freeWorkoutsUsed, 1)
    }

    /// Verifies that a failed append reports its error without consuming a free-workout credit.
    func testFailedSessionPersistenceDoesNotConsumeCredit() async {
        let defaults = makeDefaults()
        let accessStore = WorkoutAccessStore(defaults: defaults)
        let sessionStore = ControllableAppendWorkoutSessionStore()
        let store = AppStore(
            workoutSessionStore: sessionStore,
            defaults: defaults,
            workoutAccessStore: accessStore,
            purchaseManager: PurchaseManager(client: FakeStoreKitClient())
        )
        let record = workoutSessionRecord()

        store.markSessionComplete(
            PlanCatalog.metoliusTenMinute,
            startDate: record.startDate,
            endDate: record.endDate,
            session: record
        )
        sessionStore.completeAppend(.failure(SessionAppendTestError.failed))
        // Match the success-path test: keep the store alive while its weak
        // main-actor callback publishes the persistence result.
        await waitForSessionPersistence { store.sessionPersistenceError != nil }

        XCTAssertEqual(accessStore.freeWorkoutsUsed, 0)
    }

    func testGuidedCompletionUsesStableSessionIDAcrossLocalHistoryAndQuota() async {
        let defaults = makeDefaults()
        let accessStore = WorkoutAccessStore(defaults: defaults)
        let sessionStore = WorkoutSessionStore(defaults: defaults, directory: directory)
        let historyStore = FakeWorkoutHistoryPersistence()
        let store = AppStore(
            healthKitService: FakeWorkoutHealthStore(authorizationState: .notDetermined),
            workoutSessionStore: sessionStore,
            workoutHistoryStore: historyStore,
            defaults: defaults,
            workoutAccessStore: accessStore,
            purchaseManager: PurchaseManager(client: FakeStoreKitClient())
        )
        let record = workoutSessionRecord()
        let localSave = expectation(description: "local save")

        store.markSessionComplete(
            PlanCatalog.metoliusTenMinute,
            startDate: record.startDate,
            endDate: record.endDate,
            session: record,
            onLocalSave: { didPersist in
                XCTAssertTrue(didPersist)
                localSave.fulfill()
            }
        )

        await fulfillment(of: [localSave], timeout: 2)
        XCTAssertEqual(historyStore.load().map(\.id), [record.id])
        XCTAssertEqual(accessStore.freeWorkoutsUsed, 1)
        XCTAssertTrue(accessStore.hasRecordedSavedFreeWorkout(id: record.id))
    }

    func testFreeformCompletionUsesStableSessionIDAndReportsLocalSave() async {
        let defaults = makeDefaults()
        let accessStore = WorkoutAccessStore(defaults: defaults)
        let sessionStore = WorkoutSessionStore(defaults: defaults, directory: directory)
        let historyStore = FakeWorkoutHistoryPersistence()
        let store = AppStore(
            healthKitService: FakeWorkoutHealthStore(authorizationState: .notDetermined),
            workoutSessionStore: sessionStore,
            workoutHistoryStore: historyStore,
            defaults: defaults,
            workoutAccessStore: accessStore,
            purchaseManager: PurchaseManager(client: FakeStoreKitClient())
        )
        let record = workoutSessionRecord(planTitle: "Freeform")
        let localSave = expectation(description: "local save")

        store.saveFreeformSession(record) { didPersist in
            XCTAssertTrue(didPersist)
            localSave.fulfill()
        }

        await fulfillment(of: [localSave], timeout: 2)
        XCTAssertEqual(historyStore.load().map(\.id), [record.id])
        XCTAssertEqual(accessStore.freeWorkoutsUsed, 1)
        XCTAssertTrue(accessStore.hasRecordedSavedFreeWorkout(id: record.id))
    }

    func testInterruptedDetailThenPendingSaveDoesNotDoubleCountOnRetry() async {
        let defaults = makeDefaults()
        let accessStore = WorkoutAccessStore(defaults: defaults)
        let dir = self.directory!
        let record = workoutSessionRecord()

        let failingHistory = FakeWorkoutHistoryPersistence()
        failingHistory.replaceResults = [false]
        let failingStore = AppStore(
            healthKitService: FakeWorkoutHealthStore(authorizationState: .notDetermined),
            workoutSessionStore: WorkoutSessionStore(defaults: defaults, directory: dir),
            workoutHistoryStore: failingHistory,
            defaults: defaults,
            workoutAccessStore: accessStore,
            purchaseManager: PurchaseManager(client: FakeStoreKitClient())
        )
        let failedSave = expectation(description: "failed local save")
        failingStore.markSessionComplete(
            PlanCatalog.metoliusTenMinute,
            startDate: record.startDate,
            endDate: record.endDate,
            session: record,
            onLocalSave: { didPersist in
                XCTAssertFalse(didPersist)
                failedSave.fulfill()
            }
        )
        await fulfillment(of: [failedSave], timeout: 2)
        XCTAssertEqual(accessStore.freeWorkoutsUsed, 0)
        XCTAssertTrue(failingHistory.load().isEmpty)

        let retryHistory = FakeWorkoutHistoryPersistence()
        let retryStore = AppStore(
            healthKitService: FakeWorkoutHealthStore(authorizationState: .notDetermined),
            workoutSessionStore: WorkoutSessionStore(defaults: defaults, directory: dir),
            workoutHistoryStore: retryHistory,
            defaults: defaults,
            workoutAccessStore: accessStore,
            purchaseManager: PurchaseManager(client: FakeStoreKitClient())
        )
        retryStore.flushSessionPersistenceSynchronously()
        let retrySave = expectation(description: "retry local save")
        retryStore.markSessionComplete(
            PlanCatalog.metoliusTenMinute,
            startDate: record.startDate,
            endDate: record.endDate,
            session: record,
            onLocalSave: { didPersist in
                XCTAssertTrue(didPersist)
                retrySave.fulfill()
            }
        )
        await fulfillment(of: [retrySave], timeout: 2)

        XCTAssertEqual(accessStore.freeWorkoutsUsed, 1)
        XCTAssertEqual(retryHistory.load().map(\.id), [record.id])

        let reloadStore = AppStore(
            healthKitService: FakeWorkoutHealthStore(authorizationState: .notDetermined),
            workoutSessionStore: WorkoutSessionStore(defaults: defaults, directory: dir),
            workoutHistoryStore: FakeWorkoutHistoryPersistence(records: retryHistory.load()),
            defaults: defaults,
            workoutAccessStore: WorkoutAccessStore(defaults: defaults),
            purchaseManager: PurchaseManager(client: FakeStoreKitClient())
        )
        reloadStore.flushSessionPersistenceSynchronously()
        let reloadSave = expectation(description: "reload save")
        reloadStore.markSessionComplete(
            PlanCatalog.metoliusTenMinute,
            startDate: record.startDate,
            endDate: record.endDate,
            session: record,
            onLocalSave: { didPersist in
                XCTAssertTrue(didPersist)
                reloadSave.fulfill()
            }
        )
        await fulfillment(of: [reloadSave], timeout: 2)
        XCTAssertEqual(WorkoutAccessStore(defaults: defaults).freeWorkoutsUsed, 1)
    }

    func testHealthKitDeniedCompletionStillCountsLocalSaveOnce() async {
        let defaults = makeDefaults()
        let accessStore = WorkoutAccessStore(defaults: defaults)
        let sessionStore = WorkoutSessionStore(defaults: defaults, directory: directory)
        let healthStore = FakeWorkoutHealthStore(authorizationState: .denied)
        let historyStore = FakeWorkoutHistoryPersistence()
        let store = AppStore(
            healthKitService: healthStore,
            workoutSessionStore: sessionStore,
            workoutHistoryStore: historyStore,
            defaults: defaults,
            workoutAccessStore: accessStore,
            purchaseManager: PurchaseManager(client: FakeStoreKitClient())
        )
        let record = workoutSessionRecord()
        let localSave = expectation(description: "local save")

        store.markSessionComplete(
            PlanCatalog.metoliusTenMinute,
            startDate: record.startDate,
            endDate: record.endDate,
            session: record,
            onLocalSave: { didPersist in
                XCTAssertTrue(didPersist)
                localSave.fulfill()
            }
        )

        await fulfillment(of: [localSave], timeout: 2)
        XCTAssertEqual(accessStore.freeWorkoutsUsed, 1)
        XCTAssertEqual(historyStore.load().map(\.id), [record.id])
        XCTAssertEqual(healthStore.saveCallCount, 0)
    }

    /// Suspends main-actor polling for up to one second so the persistence completion task can run.
    private func waitForSessionPersistence(
        _ condition: @escaping () -> Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(1))
        // Append completion schedules a main-actor Task. Suspend this main-actor
        // test so that task can finish before checking the persisted result.
        while !condition(), ContinuousClock.now < deadline {
            do {
                try await Task.sleep(for: .milliseconds(10))
            } catch {
                XCTFail("Persistence wait was cancelled", file: file, line: line)
                return
            }
        }
        XCTAssertTrue(condition(), file: file, line: line)
    }

    func testLoadingHistoricSessionsDoesNotConsumeCredits() {
        let defaults = makeDefaults()
        let accessStore = WorkoutAccessStore(defaults: defaults)
        let sessionStore = WorkoutSessionStore(defaults: defaults, directory: directory)
        sessionStore.append(workoutSessionRecord())
        sessionStore.flush()

        let store = AppStore(
            workoutSessionStore: sessionStore,
            defaults: defaults,
            workoutAccessStore: accessStore,
            purchaseManager: PurchaseManager(client: FakeStoreKitClient())
        )
        store.flushSessionPersistenceSynchronously()

        XCTAssertEqual(store.sessionHistory.count, 1)
        XCTAssertEqual(accessStore.freeWorkoutsUsed, 0)
    }

    func testLaunchRestoresDashboardCountersFromNewestSavedHistory() {
        let defaults = makeDefaults()
        let sessionStore = WorkoutSessionStore(defaults: defaults, directory: directory)
        let older = workoutSessionRecord(
            id: UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!,
            planTitle: "Older plan",
            recordedAt: 20
        )
        let newer = workoutSessionRecord(
            id: UUID(uuidString: "BBBBBBBB-CCCC-DDDD-EEEE-FFFFFFFFFFFF")!,
            planTitle: "Newest plan",
            recordedAt: 30
        )
        sessionStore.append(older)
        sessionStore.append(newer)

        let store = AppStore(
            workoutSessionStore: sessionStore,
            defaults: defaults
        )
        store.flushSessionPersistenceSynchronously()

        XCTAssertEqual(store.sessionHistory, [newer, older])
        XCTAssertEqual(store.sessionsCompleted, 2)
        XCTAssertEqual(store.lastSessionTitle, "Newest plan")
    }

    func testCompletionPersistsSuppliedRecordAndExposesSessionHistory() {
        let defaults = makeDefaults()
        let sessionStore = WorkoutSessionStore(defaults: defaults, directory: directory)
        let record = workoutSessionRecord()
        let store = AppStore(
            workoutSessionStore: sessionStore,
            defaults: defaults
        )
        store.flushSessionPersistenceSynchronously()

        store.markSessionComplete(
            PlanCatalog.metoliusTenMinute,
            startDate: record.startDate,
            endDate: record.endDate,
            session: record
        )

        XCTAssertEqual(store.sessionHistory, [record])
        XCTAssertEqual(sessionStore.sessions, [record])
        XCTAssertEqual(store.sessionsCompleted, 1)
        XCTAssertEqual(store.lastSessionTitle, PlanCatalog.metoliusTenMinute.title)
    }

    func testCompletionWithoutRecordPreservesExistingHistory() {
        let defaults = makeDefaults()
        let sessionStore = WorkoutSessionStore(defaults: defaults, directory: directory)
        let existingRecord = workoutSessionRecord()
        sessionStore.append(existingRecord)
        let store = AppStore(
            workoutSessionStore: sessionStore,
            defaults: defaults
        )
        store.flushSessionPersistenceSynchronously()

        store.markSessionComplete(
            PlanCatalog.metoliusTenMinute,
            startDate: Date(timeIntervalSince1970: 100),
            endDate: Date(timeIntervalSince1970: 200)
        )

        XCTAssertEqual(store.sessionHistory, [existingRecord])
        XCTAssertEqual(sessionStore.sessions, [existingRecord])
        XCTAssertEqual(store.sessionsCompleted, 1)
        XCTAssertEqual(store.lastSessionTitle, PlanCatalog.metoliusTenMinute.title)
    }

    func testReplacingSessionWithSameIDDoesNotIncreaseCompletedCount() {
        let defaults = makeDefaults()
        let sessionStore = WorkoutSessionStore(defaults: defaults, directory: directory)
        let store = AppStore(
            workoutSessionStore: sessionStore,
            defaults: defaults
        )
        store.flushSessionPersistenceSynchronously()
        let first = workoutSessionRecord(planTitle: "First", recordedAt: 20)
        let replacement = workoutSessionRecord(
            id: first.id,
            planTitle: "Replacement",
            recordedAt: 30
        )

        store.markSessionComplete(
            PlanCatalog.metoliusTenMinute,
            startDate: first.startDate,
            endDate: first.endDate,
            session: first
        )
        store.markSessionComplete(
            PlanCatalog.metoliusTenMinute,
            startDate: replacement.startDate,
            endDate: replacement.endDate,
            session: replacement
        )

        XCTAssertEqual(store.sessionHistory, [replacement])
        XCTAssertEqual(store.sessionsCompleted, store.sessionHistory.count)
        XCTAssertEqual(store.sessionsCompleted, 1)
    }

    func testCompletionExposesSessionPersistenceFailure() async {
        let defaults = makeDefaults()
        let sessionStore = FailingWorkoutSessionStore()
        let store = AppStore(
            workoutSessionStore: sessionStore,
            defaults: defaults
        )
        let errorUpdated = expectation(description: "persistence error updated")
        let observation = store.$sessionPersistenceError.dropFirst().sink { error in
            guard error == "Session history could not be saved: Storage is unavailable." else { return }
            errorUpdated.fulfill()
        }

        let record = workoutSessionRecord()
        store.markSessionComplete(
            PlanCatalog.metoliusTenMinute,
            startDate: record.startDate,
            endDate: record.endDate,
            session: record
        )

        await fulfillment(of: [errorUpdated], timeout: 2)
        withExtendedLifetime(observation) {}
    }

    func testBackgroundPersistenceKeepsBackgroundTaskUntilAsyncFlushCompletes() async {
        let defaults = makeDefaults()
        let sessionStore = DeferredFlushWorkoutSessionStore()
        let store = AppStore(
            workoutSessionStore: sessionStore,
            defaults: defaults
        )
        let application = RecordingBackgroundTaskApplication()
        let taskEnded = expectation(description: "background task ended")
        application.onEnd = { taskEnded.fulfill() }

        RootViewSessionPersistenceCoordinator(application: application).flush(store: store)

        XCTAssertEqual(application.beginCount, 1)
        XCTAssertTrue(application.endedIdentifiers.isEmpty)
        XCTAssertNotNil(sessionStore.flushCompletion)

        sessionStore.completeFlush(.success(()))

        await fulfillment(of: [taskEnded], timeout: 2)
        XCTAssertEqual(application.endedIdentifiers, [application.taskIdentifier])
    }

    func testSynchronousAppStoreFlushUsesTerminationPath() {
        let defaults = makeDefaults()
        let sessionStore = DeferredFlushWorkoutSessionStore()
        let store = AppStore(
            workoutSessionStore: sessionStore,
            defaults: defaults
        )

        store.flushSessionPersistenceSynchronously()

        XCTAssertEqual(sessionStore.synchronousFlushCount, 1)
        XCTAssertEqual(sessionStore.asynchronousFlushCount, 0)
    }

    func testTwoHandedLatticePlansResolvePairsAfterRequiredHoldChoices() throws {
        let store = AppStore(defaults: makeDefaults())
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "beastmaker-2000"))

        for planID in ["research.max-hangs", "research.abrahangs"] {
            let plan = try XCTUnwrap(store.plans.first { $0.id == planID })
            let prepared = PlanHoldSubstitutions.prepare(for: plan, on: board)
            let needsHoldChoice = planID == "research.abrahangs"
            XCTAssertEqual(store.isIncompatible(plan, on: board), needsHoldChoice)
            XCTAssertEqual(prepared.requests.isEmpty, !needsHoldChoice)
            var selections: [PlanHoldSubstitutionRequest.ID: String] = [:]
            if needsHoldChoice {
                // The retained Abrahangs source prescribes 14 mm; this board's
                // nearest authored four-finger edges are 15 mm, requiring consent.
                let firstWorkStep = try XCTUnwrap(plan.steps.first { !$0.isRestStep })
                let firstTask = try XCTUnwrap(firstWorkStep.segments.first { $0.kind == .work }?.target?.planTasks?.first)
                let sourceDepth = PlanDepth.measured(.init(minimum: 14, maximum: 14))
                XCTAssertEqual(firstTask.map { $0.target?.depth }, [sourceDepth, sourceDepth])
                // Its three-finger pockets are also asymmetric: 40 mm left
                // and 20 mm right cannot supply a matching two-hand pair.
                XCTAssertEqual(prepared.requests.count, 2)
                XCTAssertNil(PlanHoldSubstitutions.applying([:], to: plan, on: board, prepared: prepared))
                let selectedDepth = PlanDepth.measured(.init(minimum: 15, maximum: 15))
                for request in prepared.requests {
                    let option = try XCTUnwrap(request.options.first { option in
                        option.target.planTasks?.first?.allSatisfy { $0.target?.depth == selectedDepth } == true
                    })
                    selections[request.id] = option.id
                }
            }
            let session = try XCTUnwrap(PlanHoldSubstitutions.applying(
                selections, to: plan, on: board, prepared: prepared))
            XCTAssertFalse(store.isIncompatible(session, on: board))
            for step in session.steps where !step.isRestStep {
                for segment in step.segments where segment.kind == .work {
                    let tasks = try XCTUnwrap(segment.target?.planTasks)
                    XCTAssertFalse(tasks.isEmpty)
                    for task in tasks {
                        let contacts = try ContactResolver.resolve(task, step: step, board: board)
                        XCTAssertEqual(contacts.count, 2)
                        XCTAssertEqual(Set(contacts.map(\.id)).count, 2)
                    }
                }
            }
        }
    }

    func testTwoHandedLatticePlanIsIncompatibleWithoutAPair() throws {
        let store = AppStore(defaults: makeDefaults())
        let plan = try XCTUnwrap(store.plans.first { $0.id == "research.max-hangs" })
        let board = BoardRevision(
            id: "fixture.center-edge-only",
            revisionID: "test",
            manufacturer: "Fixture",
            name: "Center edge only",
            subtitle: "",
            dimensions: nil,
            aspectRatio: 1,
            handCapacity: 2,
            contacts: [
                PhysicalContact(
                    id: "center-20",
                    name: "Center 20 mm edge",
                    kind: .edge,
                    depth: .range(.init(minimum: 20, maximum: 20))
                )
            ],
            productURL: URL(string: "https://example.com/board")!,
            photoAssetName: nil
        )

        XCTAssertTrue(
            store.isIncompatible(plan, on: board),
            "A two-handed plan must be hidden on a capacity-2 board that cannot form a pair"
        )
    }

    private func maxHangsDepthPreferenceFixture(
        planID: String = "research.max-hangs",
        boardID: String = "selection-board",
        revisionID: String = "v1"
    ) -> (plan: TrainingPlan, board: BoardRevision) {
        let plan = TrainingPlan(id: planID, title: "Depth selection plan", subtitle: "", level: "Entry",
            sourceLabel: "Fixture", sourceURL: nil, provenance: .official, boardID: nil, steps: [])
        let board = BoardRevision(id: boardID, revisionID: revisionID, manufacturer: "Fixture",
            name: "Depth selection board", subtitle: "", dimensions: nil, aspectRatio: 1,
            contacts: [], productURL: URL(string: "https://example.com/depth-selection-board")!, photoAssetName: nil)
        return (plan, board)
    }

    private func holdSubstitutionFixture(
        boardID: String = "selection-board",
        revisionID: String = "v1",
        planID: String = "selection-plan",
        grip: GripType = .halfCrimp,
        requiredDepths: [Double] = [10],
        availableDepths: [Double] = [20, 30]
    ) -> PlanHoldSubstitutions.PreparedRequests {
        let contacts = availableDepths.enumerated().map { index, depth in
            PhysicalContact(id: "edge-\(index)", name: "\(depth) mm edge", kind: .edge,
                            fingerCapacity: 4, handCapacity: 1,
                            depth: .range(.init(minimum: depth, maximum: depth)),
                            gripTypes: [.halfCrimp, .openHand])
        }
        let geometry = Dictionary(uniqueKeysWithValues: contacts.enumerated().map { index, contact in
            (contact.id, [BoardContactPiece(id: "\(contact.id)-piece", contactID: contact.id,
                frame: CGRect(x: CGFloat(index) * 0.5, y: 0.2, width: 0.25, height: 0.1),
                shape: .roundedRect(cornerRadiusFraction: 0), treatment: .surface)])
        })
        let board = BoardRevision(id: boardID, revisionID: revisionID, manufacturer: "Fixture",
            name: "Selection board", subtitle: "", dimensions: nil, aspectRatio: 2, handCapacity: 1,
            contacts: contacts, productURL: URL(string: "https://example.com/selection-board")!, photoAssetName: nil,
            presentations: [BoardPresentation(id: "front", name: "Front", aspectRatio: 2, isDefault: true,
                media: .raster(BoardRasterMedia(assetPath: "", contactGeometry: geometry)))])
        let steps = requiredDepths.enumerated().map { index, depth in
            WorkoutStep(id: "step-\(index)", number: index + 1, title: "Fixture hang",
                instruction: "Fixture source instruction.", accessory: "", duration: 10, phase: .hang,
                segments: [WorkoutSegment(kind: .work,
                    target: .tasks([[PlanHandTarget(target: PlanContactPredicate(kind: .edge,
                        depth: .measured(.init(minimum: depth, maximum: depth))))]]),
                    timing: .fixed, duration: 10)], gripType: grip, handUse: .single, side: .left)
        }
        let plan = TrainingPlan(id: planID, title: "Selection plan", subtitle: "", level: "Entry",
            sourceLabel: "Fixture", sourceURL: URL(string: "https://example.com/selection-plan"),
            provenance: .official, boardID: nil, steps: steps)
        return PlanHoldSubstitutions.prepare(for: plan, on: board)
    }

    private func makeDefaults() -> UserDefaults {
        let suite = "AppStoreTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private func oneHandedCompatibilityBoard() -> BoardRevision {
        let contact = PhysicalContact(
            id: "one-handed-pocket",
            name: "One-handed pocket",
            kind: .pocket,
            handCapacity: 1,
            side: .left
        )
        return BoardRevision(
            id: "one-handed-compatibility-board",
            revisionID: "test-fixture",
            manufacturer: "Fixture",
            name: "One-handed board",
            subtitle: "",
            dimensions: "",
            aspectRatio: 1,
            handCapacity: 1,
            contacts: [contact],
            productURL: URL(string: "https://example.com/one-handed-compatibility")!,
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
                            contact.id: [
                                BoardContactPiece(
                                    id: "\(contact.id)-piece",
                                    contactID: contact.id,
                                    frame: CGRect(x: 0.5, y: 0, width: 0.1, height: 0.1),
                                    shape: .roundedRect(cornerRadiusFraction: 0),
                                    treatment: .surface
                                )
                            ]
                        ]
                    ))
                )
            ]
        )
    }

    private func workoutSessionRecord(
        id: UUID = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!,
        planTitle: String = "Plan",
        recordedAt: TimeInterval = 20,
        loadAdjustmentKGF: Double = 0,
        loadAdjustmentDisplayUnit: WorkoutLoadAdjustmentDisplayUnit = .kilograms
    ) -> WorkoutSessionRecord {
        WorkoutSessionRecord(
            id: id,
            planID: "plan",
            planTitle: planTitle,
            recordedAt: Date(timeIntervalSince1970: recordedAt),
            startDate: Date(timeIntervalSince1970: recordedAt - 10),
            endDate: Date(timeIntervalSince1970: recordedAt),
            motherboardIdentifier: nil,
            batteryValue: nil,
            steps: [],
            loadAdjustmentKGF: loadAdjustmentKGF,
            loadAdjustmentDisplayUnit: loadAdjustmentDisplayUnit
        )
    }
}

@MainActor
private final class RecordingTelemetry: TelemetryTracking, DiagnosticReporting, SessionReplayControlling {
    enum Action: Equatable {
        case healthAuthorizationFinished(outcome: HangTenTelemetryEvent.HealthAuthorizationOutcome)
        case replayStarted
        case replayStopped
    }

    private(set) var events: [HangTenTelemetryEvent] = []
    private(set) var diagnostics: [HangTenDiagnostic] = []
    private(set) var actions: [Action] = []

    var dependencies: TelemetryDependencies {
        TelemetryDependencies(
            tracking: self,
            diagnostics: self,
            userReports: NoOpTelemetry(),
            replay: self,
            isNoOp: false
        )
    }

    deinit {}

    func track(_ event: HangTenTelemetryEvent) {
        events.append(event)
        if case let .healthAuthorizationFinished(outcome) = event {
            actions.append(.healthAuthorizationFinished(outcome: outcome))
        }
    }

    func record(_ diagnostic: HangTenDiagnostic) {
        diagnostics.append(diagnostic)
    }

    func start() {
        actions.append(.replayStarted)
    }

    func stop() {
        actions.append(.replayStopped)
    }
}

private final class FailingCustomRoutineStore: CustomRoutineStoring {
    private struct Failure: Error {}

    let routines: [CustomRoutineDefinition] = []
    let persistenceError: String? = nil

    deinit {}

    func save(_ routine: CustomRoutineDefinition) throws {
        throw Failure()
    }

    func delete(id: String) throws {}

    func plan(for definition: CustomRoutineDefinition) throws -> TrainingPlan {
        fatalError("The failing store contains no routines.")
    }
}

private final class FailingWorkoutSessionStore: WorkoutSessionStoring {
    private struct Failure: LocalizedError {
        var errorDescription: String? { "Storage is unavailable." }
    }

    private(set) var sessions: [WorkoutSessionRecord] = []
    var persistenceError: String? { nil }

    func append(
        _ session: WorkoutSessionRecord,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        sessions.append(session)
        DispatchQueue.main.async {
            completion(.failure(Failure()))
        }
    }

    func remove(
        _ session: WorkoutSessionRecord,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        sessions.removeAll { $0.id == session.id }
        DispatchQueue.main.async {
            completion(.failure(Failure()))
        }
    }

    func flush(completion: @escaping (Result<Void, Error>) -> Void) {
        DispatchQueue.main.async {
            completion(.failure(Failure()))
        }
    }

    func flush() {}
}

private final class PreloadedWorkoutSessionStore: WorkoutSessionStoring {
    private(set) var sessions: [WorkoutSessionRecord]
    var persistenceError: String? { nil }

    init(sessions: [WorkoutSessionRecord]) {
        self.sessions = sessions
    }

    func append(
        _ session: WorkoutSessionRecord,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        sessions.append(session)
        completion(.success(()))
    }

    func remove(
        _ session: WorkoutSessionRecord,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        sessions.removeAll { $0.id == session.id }
        completion(.success(()))
    }

    func flush(completion: @escaping (Result<Void, Error>) -> Void) {
        completion(.success(()))
    }

    func flush() {}
}

private enum SessionAppendTestError: Error {
    case failed
}

private final class FakeWorkoutHistoryPersistence: WorkoutHistoryPersistence {
    private var records: [PendingWorkoutRecord]
    var loadIssue: String?
    var replaceResults: [Bool] = []

    init(records: [PendingWorkoutRecord] = [], loadIssue: String? = nil) {
        self.records = records
        self.loadIssue = loadIssue
    }

    func load() -> [PendingWorkoutRecord] { records }

    @discardableResult func replace(_ records: [PendingWorkoutRecord]) -> Bool {
        if !replaceResults.isEmpty {
            let result = replaceResults.removeFirst()
            if result { self.records = records }
            return result
        }
        self.records = records
        return true
    }
}

private final class ControllableAppendWorkoutSessionStore: WorkoutSessionStoring {
    private(set) var sessions: [WorkoutSessionRecord] = []
    var persistenceError: String? { nil }
    private var appendCompletion: ((Result<Void, Error>) -> Void)?

    func append(
        _ session: WorkoutSessionRecord,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        sessions.append(session)
        appendCompletion = completion
    }

    func remove(
        _ session: WorkoutSessionRecord,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        sessions.removeAll { $0.id == session.id }
        completion(.success(()))
    }

    func flush(completion: @escaping (Result<Void, Error>) -> Void) {
        completion(.success(()))
    }

    func flush() {}

    func completeAppend(_ result: Result<Void, Error>) {
        let completion = appendCompletion
        appendCompletion = nil
        DispatchQueue.main.async {
            completion?(result)
        }
    }
}

private final class DeferredFlushWorkoutSessionStore: WorkoutSessionStoring {
    private(set) var sessions: [WorkoutSessionRecord] = []
    var persistenceError: String?
    var flushCompletion: ((Result<Void, Error>) -> Void)?
    private(set) var synchronousFlushCount = 0
    private(set) var asynchronousFlushCount = 0

    func append(
        _ session: WorkoutSessionRecord,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        sessions.append(session)
        completion(.success(()))
    }

    func remove(
        _ session: WorkoutSessionRecord,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        sessions.removeAll { $0.id == session.id }
        completion(.success(()))
    }

    func flush(completion: @escaping (Result<Void, Error>) -> Void) {
        asynchronousFlushCount += 1
        flushCompletion = completion
    }

    func flush() {
        synchronousFlushCount += 1
    }

    func completeFlush(_ result: Result<Void, Error>) {
        let completion = flushCompletion
        flushCompletion = nil
        DispatchQueue.main.async {
            completion?(result)
        }
    }
}

@MainActor
private final class RecordingBackgroundTaskApplication: RootViewBackgroundTaskApplication {
    let taskIdentifier = UIBackgroundTaskIdentifier(rawValue: 17)
    private(set) var beginCount = 0
    private(set) var endedIdentifiers: [UIBackgroundTaskIdentifier] = []
    var onEnd: (() -> Void)?

    func beginBackgroundTask(
        withName taskName: String?,
        expirationHandler handler: (@MainActor @Sendable () -> Void)?
    ) -> UIBackgroundTaskIdentifier {
        beginCount += 1
        return taskIdentifier
    }

    func endBackgroundTask(_ identifier: UIBackgroundTaskIdentifier) {
        endedIdentifiers.append(identifier)
        onEnd?()
    }
}
