import AVFoundation
import XCTest
import SwiftUI
import UIKit
@testable import HangTen

final class WorkoutSpeechVoiceSelectorTests: XCTestCase {
    func testSelectsBestQualityAmongExactLocaleCandidates() {
        let cases: [(name: String, candidates: [WorkoutSpeechVoiceCandidate], expected: String?)] = [
            (
                "off-locale premium is ignored",
                [
                    WorkoutSpeechVoiceCandidate(identifier: "exact-default", language: "en-US", quality: .default),
                    WorkoutSpeechVoiceCandidate(identifier: "off-locale-premium", language: "en-GB", quality: .premium)
                ],
                "exact-default"
            ),
            (
                "enhanced wins without premium",
                [
                    WorkoutSpeechVoiceCandidate(identifier: "exact-default", language: "en-US", quality: .default),
                    WorkoutSpeechVoiceCandidate(identifier: "exact-enhanced", language: "en-US", quality: .enhanced)
                ],
                "exact-enhanced"
            ),
            (
                "premium wins across all quality tiers",
                [
                    WorkoutSpeechVoiceCandidate(identifier: "exact-default", language: "en-US", quality: .default),
                    WorkoutSpeechVoiceCandidate(identifier: "exact-enhanced", language: "en-US", quality: .enhanced),
                    WorkoutSpeechVoiceCandidate(identifier: "exact-premium", language: "en-US", quality: .premium)
                ],
                "exact-premium"
            ),
            (
                "default is the sole exact-locale voice",
                [
                    WorkoutSpeechVoiceCandidate(identifier: "exact-default", language: "en-US", quality: .default),
                    WorkoutSpeechVoiceCandidate(identifier: "off-locale-premium", language: "en-GB", quality: .premium)
                ],
                "exact-default"
            ),
            (
                "no exact-locale candidate",
                [
                    WorkoutSpeechVoiceCandidate(identifier: "off-locale-premium", language: "en-GB", quality: .premium)
                ],
                nil
            )
        ]

        for testCase in cases {
            XCTAssertEqual(
                WorkoutSpeechVoiceSelector.bestCandidate(
                    from: testCase.candidates,
                    preferredLanguage: "en-US"
                )?.identifier,
                testCase.expected,
                testCase.name
            )
        }
    }
}

final class WorkoutTimelineTests: XCTestCase {
    func testRepEntryPrefillsTargetWithoutRecordingUnperformedWork() {
        let target = WorkoutRepTarget(id: "pull-ups", title: "Pull-ups", minimum: 10)
        let step = WorkoutStep(id: "reps", number: 1, title: "Pull-ups", instruction: "", accessory: "",
            duration: 0, phase: .conditioning, repTargets: [target])
        var progress = WorkoutRepProgress()
        XCTAssertEqual(progress.value(for: target, in: step), 10)
        XCTAssertTrue(progress.results(for: step).isEmpty)
        progress.confirm(step)
        XCTAssertEqual(progress.results(for: step).map(\.completed), [10])
        progress.setValue(0, target: target, in: step)
        XCTAssertEqual(progress.results(for: step).map(\.completed), [0])
        progress.setValue(14, target: target, in: step)
        XCTAssertEqual(progress.results(for: step).map(\.completed), [14], "Actual reps can exceed the source target.")
        progress.setValue(-1, target: target, in: step)
        XCTAssertFalse(progress.canConfirm(step))
        XCTAssertTrue(progress.results(for: step).isEmpty)
        progress.setValue(nil, target: target, in: step)
        XCTAssertFalse(progress.canConfirm(step))
    }

    func testRepRangesUnknownCountsAndAlternativesHaveHonestDefaults() {
        let range = WorkoutRepTarget(id: "push-ups", title: "Push-ups", minimum: 10, maximum: 20)
        let unknown = WorkoutRepTarget(id: "wide-pulls", title: "Wide pull-ups")
        let optional = WorkoutRepTarget(id: "curls", title: "Knee curls", minimum: 20, isOptional: true)
        let step = WorkoutStep(id: "reps", number: 1, title: "Tasks", instruction: "", accessory: "",
            duration: 0, phase: .conditioning, repTargets: [range, unknown, optional])
        var progress = WorkoutRepProgress()
        XCTAssertEqual(progress.value(for: range, in: step), 10)
        XCTAssertEqual(range.targetLabel, "10–20")
        XCTAssertNil(progress.value(for: unknown, in: step))
        XCTAssertFalse(progress.canConfirm(step))
        XCTAssertFalse(progress.isSelected(optional, in: step))
        progress.setValue(7, target: unknown, in: step)
        progress.confirm(step)
        XCTAssertEqual(progress.results(for: step).map(\.completed), [10, 7])
        progress.select(true, target: optional, in: step)
        XCTAssertEqual(progress.value(for: optional, in: step), 20)
        progress.confirm(step)
        XCTAssertEqual(progress.results(for: step).map(\.completed), [10, 7, 20])
    }

    func testCycleCompletionRejectsStaleStepsAtAndAfterTheMinuteBoundary() {
        let cycle = WorkoutStep(id: "cycle", number: 1, title: "Minute", instruction: "", accessory: "",
            duration: 60, phase: .conditioning, restsAfterCompletion: true)
        let next = WorkoutStep(id: "next", number: 2, title: "Next", instruction: "", accessory: "",
            duration: 60, phase: .conditioning, restsAfterCompletion: true)
        let timeline = WorkoutTimeline(steps: [cycle, next])
        XCTAssertEqual(WorkoutCycleCompletion.restWindow(for: cycle, in: timeline, at: 59), 59..<60)
        XCTAssertNil(WorkoutCycleCompletion.restWindow(for: cycle, in: timeline, at: 60))
        XCTAssertNil(WorkoutCycleCompletion.restWindow(for: cycle, in: timeline, at: 62))
        XCTAssertNil(WorkoutCycleCompletion.restWindow(for: next, in: timeline, at: 59))
        XCTAssertEqual(WorkoutCycleCompletion.restWindow(for: next, in: timeline, at: 62), 62..<120)
        XCTAssertNil(WorkoutCycleCompletion.restWindow(for: next, in: timeline, at: 120))
    }

    func testCompletingCycleWorkStartsRestWithoutMovingTheMinuteDeadline() {
        let step = WorkoutStep(id: "cycle", number: 1, title: "Minute", instruction: "", accessory: "",
            duration: 60, phase: .conditioning, restsAfterCompletion: true)
        let timeline = WorkoutTimeline(steps: [step])
        var session = WorkoutSessionState(activeStartUptime: 0, routineStartedAt: Date())
        var cycles = WorkoutCycleCompletion()
        var ledger = WorkoutActivityProgress()
        ledger.capture(session, planDuration: 60, at: 20)
        cycles.complete(step, at: 20)
        session.cycleRestWindows[step.id] = 20..<60
        XCTAssertTrue(cycles.isResting(step, at: 20))
        XCTAssertEqual(session.currentElapsed(planDuration: 60, at: 35), 35)
        ledger.capture(session, planDuration: 60, at: 35)
        XCTAssertEqual(ledger.cycleRestDurations[step.id], 15)
        session.pauseForInterruption(at: 35)
        XCTAssertEqual(session.currentElapsed(planDuration: 60, at: 100), 35)
        cycles.restart(from: 0, in: timeline)
        XCTAssertFalse(cycles.isResting(step, at: 0))
        XCTAssertEqual(ledger.cycleRestDurations[step.id], 15, "Returning to work must not erase previous actual rest.")
    }

    func testRepMetadataSurvivesRuntimeClonesAndStorageConversion() throws {
        let targets = [WorkoutRepTarget(id: "pulls", title: "Pull-ups", minimum: 3)]
        let step = WorkoutStep(id: "cycle", number: 1, title: "Minute", instruction: "", accessory: "",
            duration: 60, phase: .conditioning, repTargets: targets, restsAfterCompletion: true)
        XCTAssertEqual(step.withNumber(2).repTargets, targets)
        XCTAssertTrue(step.withNumber(2).restsAfterCompletion)
        let definition = WorkoutStepDefinition.from(step)
        let restored = try JSONDecoder().decode(WorkoutStepDefinition.self, from: JSONEncoder().encode(definition)).resolvedStep()
        XCTAssertEqual(restored.repTargets, targets)
        XCTAssertTrue(restored.restsAfterCompletion)
    }
    func testUntimedStepHasANavigationBoundaryWithoutAPrescribedDuration() {
        let manual = WorkoutStep(id: "manual", number: 1, title: "Prepare", instruction: "",
            accessory: "", duration: 0, phase: .conditioning)
        let timed = WorkoutStep(id: "timed", number: 2, title: "Move", instruction: "",
            accessory: "", duration: 10, phase: .conditioning)
        let timeline = WorkoutTimeline(steps: [manual, manual.withNumber(2), timed])
        XCTAssertEqual(timeline.step(at: 0)?.title, "Prepare")
        XCTAssertEqual(timeline.skipTarget(from: 0), 1)
        XCTAssertEqual(manual.durationLabel, "Self-paced")
    }

    func testManualBoundarySurvivesPauseResumeAndOnlyExplicitNavigationAdvances() throws {
        let manual = WorkoutStep(id: "manual", number: 1, title: "Prepare", instruction: "",
            accessory: "", duration: 0, phase: .conditioning)
        let timed = WorkoutStep(id: "timed", number: 2, title: "Move", instruction: "",
            accessory: "", duration: 10, phase: .conditioning)
        let timeline = WorkoutTimeline(steps: [manual, timed])
        var state = WorkoutSessionState(activeStartUptime: 100, routineStartedAt: Date())
        state.manualStepStartOffsets = timeline.manualStepStartOffsets
        XCTAssertEqual(state.currentElapsed(planDuration: timeline.duration, at: 10_000), 0)
        state.pauseForInterruption(at: 10_000)
        XCTAssertEqual(state.pausedElapsed, 0)
        state.toggleRunning(uptime: 20_000)
        XCTAssertEqual(state.currentElapsed(planDuration: timeline.duration, at: 30_000), 0)
        XCTAssertTrue(state.skipCurrentStep(timeline: timeline, planDuration: timeline.duration, at: 30_000))
        XCTAssertEqual(state.currentElapsed(planDuration: timeline.duration, at: 30_004), 2)
        state.seek(to: 0, planDuration: timeline.duration, at: 40_000)
        XCTAssertEqual(state.currentElapsed(planDuration: timeline.duration, at: 50_000), 0)
    }

    func testConsecutiveAndFinalManualStepsWaitForEachUserAdvance() {
        let steps = (1...2).map { index in
            WorkoutStep(id: "manual-\(index)", number: index, title: "Prepare", instruction: "",
                accessory: "", duration: 0, phase: .conditioning)
        }
        let timeline = WorkoutTimeline(steps: steps)
        var state = WorkoutSessionState(activeStartUptime: 0, routineStartedAt: Date())
        state.manualStepStartOffsets = timeline.manualStepStartOffsets
        XCTAssertTrue(state.skipCurrentStep(timeline: timeline, planDuration: timeline.duration, at: 100))
        XCTAssertNil(state.countdownKind)
        XCTAssertEqual(state.currentElapsed(planDuration: timeline.duration, at: 1000), 1)
        XCTAssertEqual(timeline.step(at: 1)?.id, "manual-2")
        XCTAssertTrue(state.skipCurrentStep(timeline: timeline, planDuration: timeline.duration, at: 1000))
        XCTAssertEqual(state.currentElapsed(planDuration: timeline.duration, at: 2000), timeline.duration)
    }

    func testTimedStepCannotRunPastAnUntimedStepAfterALongFrameGap() {
        let steps = [
            WorkoutStep(id: "timed", number: 1, title: "Move", instruction: "", accessory: "", duration: 10, phase: .conditioning),
            WorkoutStep(id: "manual", number: 2, title: "Prepare", instruction: "", accessory: "", duration: 0, phase: .conditioning)
        ]
        let timeline = WorkoutTimeline(steps: steps)
        var state = WorkoutSessionState(activeStartUptime: 0, routineStartedAt: Date())
        state.manualStepStartOffsets = timeline.manualStepStartOffsets
        XCTAssertEqual(state.currentElapsed(planDuration: timeline.duration, at: 10000), 10)
        XCTAssertEqual(timeline.step(at: 10)?.id, "manual")
    }

    func testSelfSelectedWorkDoesNotRequestAConfiguredPresentation() {
        let contact = PhysicalContact(id: "edge", name: "Fixture edge", kind: .edge,
            handCapacity: 1, depth: .range(.init(minimum: 18, maximum: 18)))
        let geometry = [contact.id: [BoardContactPiece(id: "edge-piece", contactID: contact.id,
            frame: CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.1),
            shape: .roundedRect(cornerRadiusFraction: 0), treatment: .surface)]]
        let board = BoardRevision(id: "fixture.self-selected-positions", revisionID: "fixture",
            manufacturer: "Fixture", name: "Fixture", subtitle: "", dimensions: "", aspectRatio: 1,
            contacts: [contact], productURL: URL(string: "https://example.com/fixture")!, photoAssetName: nil,
            presentations: [18, 10].map { depth in
                BoardPresentation(id: "depth-\(depth)", name: "Fixture", aspectRatio: 1, isDefault: depth == 18,
                    media: .raster(BoardRasterMedia(assetPath: "", contactGeometry: geometry)))
            },
            positions: [18, 10].map { depth in
                BoardPosition(id: "depth-\(depth)", presentationID: "depth-\(depth)", contactIDs: [contact.id],
                    effectiveDepths: [contact.id: .range(.init(minimum: Double(depth), maximum: Double(depth)))])
            })
        let targets: [WorkoutSegmentTarget] = [
            .selfSelected,
            .tasks([[PlanHandTarget(target: nil, side: .left)]])
        ]
        for target in targets {
            let step = WorkoutStep(id: "fixture-self-selected", number: 1, title: "Fixture", instruction: "",
                accessory: "", duration: 10, phase: .hang,
                segments: [.init(kind: .work, target: target, timing: .fixed, duration: 10)],
                handUse: .single, side: .left)

            XCTAssertTrue(WorkoutHighlightResolver.contactIDs(for: step, on: board).isEmpty)
            XCTAssertNil(WorkoutHighlightResolver.presentationID(for: step, on: board),
                "Work without a prescribed contact must not choose a configured board presentation.")
        }
    }

    func testCurrentTaskSelectsEffectiveDepthPresentationAndChosenHand() throws {
        let contacts = ["left", "right"].map {
            PhysicalContact(id: $0, name: $0, kind: .edge,
                depth: .range(.init(minimum: 18, maximum: 18)))
        }
        let geometry = Dictionary(uniqueKeysWithValues: contacts.enumerated().map { index, contact in
            (contact.id, [BoardContactPiece(id: "\(contact.id)-piece", contactID: contact.id,
                frame: CGRect(x: index == 0 ? 0.1 : 0.8, y: 0, width: 0.1, height: 0.1),
                shape: .roundedRect(cornerRadiusFraction: 0), treatment: .surface)])
        })
        let board = BoardRevision(id: "fixture.task-positions", revisionID: "fixture", manufacturer: "Fixture",
            name: "Fixture", subtitle: "", dimensions: "", aspectRatio: 1, contacts: contacts,
            productURL: URL(string: "https://example.com/fixture")!, photoAssetName: nil,
            presentations: [18, 10].map { depth in
                BoardPresentation(id: "depth-\(depth)", name: "Fixture", aspectRatio: 1, isDefault: depth == 18,
                    media: .raster(BoardRasterMedia(assetPath: "", contactGeometry: geometry)))
            },
            positions: [18, 10].map { depth in
                BoardPosition(id: "depth-\(depth)", presentationID: "depth-\(depth)", contactIDs: contacts.map(\.id),
                    effectiveDepths: Dictionary(uniqueKeysWithValues: contacts.map {
                        ($0.id, HoldDepth.range(.init(minimum: Double(depth), maximum: Double(depth))))
                    }))
            })
        let step = WorkoutStep(id: "fixture-task-index", number: 1, title: "Fixture", instruction: "",
            accessory: "", duration: 10, phase: .hang,
            segments: [.init(kind: .work, target: .tasks([
                [PlanHandTarget(target: .init(kind: .edge, depth: .measured(.init(minimum: 18, maximum: 18))), side: .left),
                 PlanHandTarget(target: .init(kind: .edge, depth: .measured(.init(minimum: 18, maximum: 18))), side: .right)],
                [PlanHandTarget(target: .init(kind: .edge, depth: .measured(.init(minimum: 10, maximum: 10))))]
            ]), timing: .fixed, duration: 10)])

        XCTAssertEqual(WorkoutHighlightResolver.presentationID(for: step, on: board), "depth-18")
        XCTAssertEqual(WorkoutHighlightResolver.contactIDs(for: step, on: board), ["left", "right"])
        XCTAssertEqual(WorkoutHighlightResolver.contactIDs(for: step, on: board, taskIndex: 1), [])
        XCTAssertNil(WorkoutHighlightResolver.presentationID(for: step, on: board, taskIndex: 1))
        XCTAssertEqual(WorkoutHighlightResolver.presentationID(for: step, on: board,
            taskIndex: 1, selectedHandSide: .right), "depth-10")
        let highlighted = WorkoutHighlightResolver.contacts(for: step, on: board,
            taskIndex: 1, selectedHandSide: .right)
        XCTAssertEqual(highlighted.map(\.id), ["right"])
        XCTAssertEqual(highlighted.first?.depth, .range(.init(minimum: 10, maximum: 10)))
        XCTAssertEqual(board.contacts.first?.depth, .range(.init(minimum: 18, maximum: 18)))
    }

    func testAnyHoldTaskDoesNotHighlightAnInventedContact() throws {
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "metolius.contact"))
        let plan = try XCTUnwrap(PlanCatalog.plan(id: "metolius.contact.entry"))
        let step = try XCTUnwrap(plan.steps.first { $0.id == "metolius.contact.entry.minute-4" })
        XCTAssertEqual(WorkoutHighlightResolver.contactIDs(for: step, on: board), [])
        XCTAssertEqual(
            Set(WorkoutHighlightResolver.contactIDs(for: step, on: board, taskIndex: 1)),
            ["pocket-11-left", "pocket-11-right"]
        )
    }

    func testTwoHandTaskOnOneHandBoardExplainsTwoBoards() throws {
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "lattice.mini-bar"))
        let plan = try XCTUnwrap(PlanCatalog.plan(id: "research.max-hangs"))
        let step = try XCTUnwrap(plan.steps.first { $0.segments.contains { $0.target?.planTasks != nil } })
        XCTAssertTrue(board.isOneHanded)
        XCTAssertTrue(WorkoutTaskPresentationPolicy.requiresTwoBoards(
            for: step, on: board, taskIndex: 0
        ))
    }

    func testUnsidedOneArmTasksNeedAnAthleteSideChoice() throws {
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "metolius.contact"))
        let plan = try XCTUnwrap(PlanCatalog.plan(id: "metolius.contact.intermediate"))
        let step = try XCTUnwrap(plan.steps.first { $0.id == "metolius.contact.intermediate.minute-9" })
        var cursor = WorkoutTaskCursor()
        XCTAssertEqual(WorkoutHighlightResolver.contactIDs(for: step, on: board), [])
        XCTAssertEqual(WorkoutTimeline.labels(for: step), ["Hang", "Choose a hand"])
        XCTAssertFalse(WorkoutHoldCueVisibilityPolicy.showsCue(for: .left, step: step))
        XCTAssertFalse(WorkoutHoldCueVisibilityPolicy.showsCue(for: .right, step: step))
        cursor.choose(.right, in: step)
        XCTAssertEqual(WorkoutTimeline.labels(
            for: step, selectedHandSide: cursor.selectedSide(for: step)
        ), ["Hang", "Right hand"])
        XCTAssertFalse(WorkoutHoldCueVisibilityPolicy.showsCue(
            for: .left, step: step, selectedHandSide: cursor.selectedSide(for: step)
        ))
        XCTAssertTrue(WorkoutHoldCueVisibilityPolicy.showsCue(
            for: .right, step: step, selectedHandSide: cursor.selectedSide(for: step)
        ))
        XCTAssertEqual(WorkoutHighlightResolver.contactIDs(
            for: step, on: board, selectedHandSide: cursor.selectedSide(for: step)
        ), ["round-sloper-3-right"])
        XCTAssertTrue(cursor.advance(in: step))
        XCTAssertNil(cursor.selectedSide(for: step))
        cursor.choose(.left, in: step)
        XCTAssertEqual(WorkoutHighlightResolver.contactIDs(
            for: step, on: board, taskIndex: 1,
            selectedHandSide: cursor.selectedSide(for: step)
        ), ["round-sloper-3-left"])
    }

    func testManualTaskCursorChangesHoldWithoutChangingStepClock() throws {
        let step = WorkoutStep(
            id: "ladder", number: 1, title: "Ladder", instruction: "Move holds.",
            accessory: "", duration: 40, phase: .hang,
            segments: [WorkoutSegment(
                kind: .work,
                target: .tasks([
                    [.init(target: .init(kind: .edge)), .init(target: .init(kind: .edge))],
                    [.init(target: .init(kind: .jug)), .init(target: .init(kind: .jug))]
                ]), timing: .fixed, duration: 40
            )], timedWorkDuration: 40
        )
        let timeline = WorkoutTimeline(steps: [step])
        var cursor = WorkoutTaskCursor()
        XCTAssertEqual(cursor.index(for: step), 0)
        XCTAssertEqual(timeline.elapsedInStep(at: 12), 12)
        XCTAssertTrue(cursor.advance(in: step))
        XCTAssertEqual(cursor.index(for: step), 1)
        XCTAssertEqual(timeline.elapsedInStep(at: 12), 12)
        XCTAssertFalse(cursor.advance(in: step))
        XCTAssertTrue(cursor.retreat(in: step))
        XCTAssertEqual(cursor.performedIndices(for: step), [0, 1])
    }

    func testLivePresentationMaterializesEitherHandForLabelsAndPreservesUnresolvedStep() {
        let eitherHand = WorkoutStep(
            id: "either", number: 1, title: "Either hand", instruction: "Hang.",
            accessory: "", duration: 10, phase: .hang, handUse: .either,
            side: .both
        )

        XCTAssertEqual(
            WorkoutLiveStepResolver.materialized(eitherHand, selectedHandSide: .right).side,
            .right
        )
        XCTAssertEqual(
            WorkoutTimeline.labels(
                for: WorkoutLiveStepResolver.materialized(eitherHand, selectedHandSide: .right)
            ),
            ["Hang", "Right hand"]
        )
        XCTAssertEqual(
            WorkoutLiveStepResolver.materialized(eitherHand, selectedHandSide: nil),
            eitherHand
        )

        let bilateral = WorkoutStep(
            id: "bilateral", number: 2, title: "Both hands", instruction: "Hang.",
            accessory: "", duration: 7, phase: .hang, handUse: .double,
            side: .both
        )
        XCTAssertEqual(
            WorkoutLiveStepResolver.materialized(bilateral, selectedHandSide: .right),
            bilateral
        )
    }

    func testLivePresentationResolvesBilateralStepsOnAOneHandedBoard() {
        let bilateral = WorkoutStep(
            id: "bilateral", number: 1, title: "Both hands", instruction: "Hang.",
            accessory: "", duration: 7, phase: .hang, handUse: .double,
            side: .both
        )

        let resolved = WorkoutLiveStepResolver.materialized(
            bilateral,
            selectedHandSide: .right,
            boardIsOneHanded: true
        )
        XCTAssertEqual(resolved.handUse, .single)
        XCTAssertEqual(resolved.side, .right)

        XCTAssertEqual(
            WorkoutLiveStepResolver.materialized(bilateral, selectedHandSide: nil, boardIsOneHanded: true),
            bilateral
        )
    }

    func testCaptainFingerfoodDualWorkoutsResolveAsOneHandedAfterHandChoice() throws {
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "captain-fingerfood.dual"))
        XCTAssertEqual(board.handCapacity, 1)
        XCTAssertTrue(board.isOneHanded)

        let bilateral = WorkoutStep(
            id: "bilateral", number: 1, title: "Hang", instruction: "Hang.",
            accessory: "", duration: 7, phase: .hang,
            segments: [WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([
                    ContactRequirement(
                        kind: .edge,
                        depth: .range(.init(minimum: 20, maximum: 20)),
                        selection: .bilateralPair
                    )
                ]),
                timing: .fixed,
                duration: 7
            )],
            handUse: .double, side: .both
        )

        XCTAssertTrue(
            bilateral.handUse == .either || board.isOneHanded,
            "Dual must gate the start-of-session hand picker like other one-handed boards"
        )

        let resolved = WorkoutLiveStepResolver.materialized(
            bilateral,
            selectedHandSide: .left,
            boardIsOneHanded: board.isOneHanded
        )
        XCTAssertEqual(resolved.handUse, .single)
        XCTAssertEqual(resolved.side, .left)
        XCTAssertEqual(resolved.workRequirements.map(\.selection), [.single])
        XCTAssertEqual(WorkoutTimeline.labels(for: resolved), ["Hang", "Left hand"])
        XCTAssertFalse(WorkoutHoldCueVisibilityPolicy.showsCue(for: .right, step: resolved))
        XCTAssertTrue(WorkoutHoldCueVisibilityPolicy.showsCue(for: .left, step: resolved))
        XCTAssertEqual(
            GripDiagramView.singleSide(handCapacity: 1, resolvedSide: resolved.side),
            .left
        )
        let dualEdge = try XCTUnwrap(board.contacts.first { $0.id == "curved-edge-20" })
        XCTAssertEqual(GripDiagramView.cueLabel(for: dualEdge), "20 mm curved edge")
    }

    func testBoardHandCapacityDrivesOneHandedWorkoutMaterialization() {
        let bilateral = WorkoutStep(
            id: "bilateral", number: 1, title: "Both hands", instruction: "Hang.",
            accessory: "", duration: 7, phase: .hang,
            segments: [WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([ContactRequirement(kind: .jug, selection: .bilateralPair)]),
                timing: .fixed,
                duration: 7
            )],
            handUse: .double, side: .both
        )
        let contact = PhysicalContact(id: "edge", name: "Edge", kind: .edge, handCapacity: 1)
        let productURL = URL(string: "https://example.com/board")!

        let oneHanded = BoardRevision(
            id: "fixture.one-handed",
            revisionID: "test",
            manufacturer: "Fixture",
            name: "One handed",
            subtitle: "",
            dimensions: nil,
            aspectRatio: 1,
            handCapacity: 1,
            contacts: [contact],
            productURL: productURL,
            photoAssetName: nil
        )
        XCTAssertTrue(oneHanded.isOneHanded)
        let resolvedOneHanded = WorkoutLiveStepResolver.materialized(
            bilateral,
            selectedHandSide: .left,
            boardIsOneHanded: oneHanded.isOneHanded
        )
        XCTAssertEqual(resolvedOneHanded.handUse, .single)
        XCTAssertEqual(resolvedOneHanded.side, .left)

        let twoHanded = BoardRevision(
            id: "fixture.two-handed",
            revisionID: "test",
            manufacturer: "Fixture",
            name: "Two handed",
            subtitle: "",
            dimensions: nil,
            aspectRatio: 1,
            handCapacity: 2,
            contacts: [contact],
            productURL: productURL,
            photoAssetName: nil
        )
        XCTAssertFalse(twoHanded.isOneHanded)
        XCTAssertEqual(
            WorkoutLiveStepResolver.materialized(
                bilateral,
                selectedHandSide: .left,
                boardIsOneHanded: twoHanded.isOneHanded
            ),
            bilateral
        )

        let omittedDefault = BoardRevision(
            id: "fixture.omitted-default",
            revisionID: "test",
            manufacturer: "Fixture",
            name: "Default two handed",
            subtitle: "",
            dimensions: nil,
            aspectRatio: 1,
            contacts: [contact],
            productURL: productURL,
            photoAssetName: nil
        )
        XCTAssertEqual(omittedDefault.handCapacity, 2)
        XCTAssertFalse(omittedDefault.isOneHanded)
        XCTAssertEqual(
            WorkoutLiveStepResolver.materialized(
                bilateral,
                selectedHandSide: .left,
                boardIsOneHanded: omittedDefault.isOneHanded
            ),
            bilateral
        )
    }

    func testOneHandedBoardResolutionNormalizesBilateralTargetsToSingleSelection() throws {
        let bilateral = WorkoutStep(
            id: "bilateral", number: 1, title: "Both hands", instruction: "Hang.",
            accessory: "", duration: 7, phase: .hang,
            segments: [WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([ContactRequirement(kind: .jug, selection: .bilateralPair)]),
                timing: .fixed,
                duration: 7
            )],
            handUse: .double, side: .both
        )

        let resolved = try XCTUnwrap(
            bilateral.resolvingEitherHand(selectedHandSide: .left, boardIsOneHanded: true)
        )

        XCTAssertEqual(resolved.handUse, .single)
        XCTAssertEqual(resolved.side, .left)
        XCTAssertEqual(resolved.workRequirements, [ContactRequirement(kind: .jug, selection: .single)])
        XCTAssertEqual(
            resolved.segments.first?.contactRequirements,
            [ContactRequirement(kind: .jug, selection: .single)]
        )
    }

    func testSessionHandPreferenceMapsLeftRightOnly() {
        XCTAssertEqual(WorkoutSessionHandPreference.left.selectedHandSide, .left)
        XCTAssertEqual(WorkoutSessionHandPreference.right.selectedHandSide, .right)
        XCTAssertNil(WorkoutSessionHandPreference.alternate.selectedHandSide)
        XCTAssertNil(WorkoutSessionHandPreference.both.selectedHandSide)
    }

    func testNeedsHandChoiceGatesOnEitherOrOneHandedDoubleNotBareBoard() {
        let either = WorkoutStep(
            id: "either", number: 1, title: "Either", instruction: "Hang.",
            accessory: "", duration: 10, phase: .hang, handUse: .either, side: .both
        )
        let bilateral = WorkoutStep(
            id: "bilateral", number: 1, title: "Both", instruction: "Hang.",
            accessory: "", duration: 10, phase: .hang, handUse: .double, side: .both
        )
        let fixedSingle = WorkoutStep(
            id: "left", number: 1, title: "Left", instruction: "Hang.",
            accessory: "", duration: 10, phase: .hang, handUse: .single, side: .left
        )
        let rest = WorkoutStep(
            id: "rest", number: 2, title: "Rest", instruction: "Rest.",
            accessory: "", duration: 30, phase: .rest,
            handUse: .double, side: .both
        )

        XCTAssertTrue(
            WorkoutSessionHandResolver.needsHandChoice(steps: [either], boardIsOneHanded: false)
        )
        XCTAssertTrue(
            WorkoutSessionHandResolver.needsHandChoice(steps: [bilateral], boardIsOneHanded: true)
        )
        XCTAssertFalse(
            WorkoutSessionHandResolver.needsHandChoice(steps: [bilateral], boardIsOneHanded: false)
        )
        XCTAssertFalse(
            WorkoutSessionHandResolver.needsHandChoice(steps: [fixedSingle], boardIsOneHanded: true),
            "One-handed board alone must not force a hand choice when no step needs resolution"
        )
        XCTAssertFalse(
            WorkoutSessionHandResolver.needsHandChoice(
                steps: [fixedSingle, rest],
                boardIsOneHanded: true
            ),
            "Default .double rests must not force a hand choice on one-handed boards"
        )
    }

    func testSessionStepsLeaveRestUnchangedForAllPreferences() throws {
        let work = WorkoutStep(
            id: "either", number: 1, title: "Either", instruction: "Hang.",
            accessory: "", duration: 10, phase: .hang,
            segments: [WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([ContactRequirement(kind: .jug, selection: .single)]),
                timing: .fixed,
                duration: 10
            )],
            handUse: .either, side: .both
        )
        let rest = WorkoutStep(
            id: "rest", number: 2, title: "Rest", instruction: "Rest.",
            accessory: "", duration: 30, phase: .rest,
            segments: [WorkoutSegment(
                kind: .rest,
                target: nil,
                timing: .fixed,
                duration: 30
            )],
            handUse: .double, side: .both
        )

        for preference in [
            WorkoutSessionHandPreference.left,
            .right,
            .both,
            .alternate
        ] {
            let resolved = WorkoutSessionHandResolver.sessionSteps(
                from: [work, rest],
                preference: preference,
                boardIsOneHanded: true
            )
            let resolvedRest = try XCTUnwrap(resolved.first { $0.id == "rest" })
            XCTAssertEqual(resolvedRest.id, rest.id, "\(preference)")
            XCTAssertEqual(resolvedRest.title, rest.title, "\(preference)")
            XCTAssertEqual(resolvedRest.instruction, rest.instruction, "\(preference)")
            XCTAssertEqual(resolvedRest.duration, rest.duration, "\(preference)")
            XCTAssertEqual(resolvedRest.phase, rest.phase, "\(preference)")
            XCTAssertEqual(resolvedRest.segments, rest.segments, "\(preference)")
            XCTAssertEqual(resolvedRest.workRequirements, rest.workRequirements, "\(preference)")
            XCTAssertEqual(resolvedRest.handUse, .double, "\(preference)")
            XCTAssertEqual(resolvedRest.side, .both, "\(preference)")
            XCTAssertEqual(resolvedRest.action, rest.action, "\(preference)")
        }
    }

    func testSessionStepsLeftRightMaterializeEitherAndOneHandedDouble() {
        let either = WorkoutStep(
            id: "either", number: 1, title: "Either", instruction: "Hang.",
            accessory: "", duration: 10, phase: .hang,
            segments: [WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([ContactRequirement(kind: .jug, selection: .single)]),
                timing: .fixed,
                duration: 10
            )],
            handUse: .either, side: .both
        )
        let bilateral = WorkoutStep(
            id: "bilateral", number: 2, title: "Both", instruction: "Hang.",
            accessory: "", duration: 7, phase: .hang,
            segments: [WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([ContactRequirement(kind: .jug, selection: .bilateralPair)]),
                timing: .fixed,
                duration: 7
            )],
            handUse: .double, side: .both
        )

        let leftSteps = WorkoutSessionHandResolver.sessionSteps(
            from: [either, bilateral],
            preference: .left,
            boardIsOneHanded: true
        )
        XCTAssertEqual(leftSteps.map(\.id), ["either", "bilateral"])
        XCTAssertEqual(leftSteps.map(\.side), [.left, .left])
        XCTAssertEqual(leftSteps.map(\.handUse), [.single, .single])
        XCTAssertEqual(leftSteps.map(\.number), [1, 2])

        let rightSteps = WorkoutSessionHandResolver.sessionSteps(
            from: [either],
            preference: .right,
            boardIsOneHanded: false
        )
        XCTAssertEqual(rightSteps.first?.side, .right)
        XCTAssertEqual(rightSteps.first?.handUse, .single)
    }

    func testSessionStepsBothPairsHoldsOnTwoHandedBoardsAndUsesSingleHoldOnOneHandedBoards() throws {
        let either = WorkoutStep(
            id: "either", number: 1, title: "Both", instruction: "Hang.",
            accessory: "", duration: 7, phase: .hang,
            segments: [WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([ContactRequirement(kind: .jug, selection: .single)]),
                timing: .fixed,
                duration: 7
            )],
            handUse: .either, side: .both
        )

        let twoHanded = try XCTUnwrap(
            WorkoutSessionHandResolver.sessionSteps(
                from: [either],
                preference: .both,
                boardIsOneHanded: false
            ).first
        )
        XCTAssertEqual(twoHanded.handUse, .double)
        XCTAssertEqual(twoHanded.side, .both)
        XCTAssertEqual(twoHanded.workRequirements.map(\.selection), [.bilateralPair])
        XCTAssertEqual(
            twoHanded.segments.first?.contactRequirements.map(\.selection),
            [.bilateralPair]
        )

        let oneHanded = try XCTUnwrap(
            WorkoutSessionHandResolver.sessionSteps(
                from: [either],
                preference: .both,
                boardIsOneHanded: true
            ).first
        )
        XCTAssertEqual(oneHanded.handUse, .double)
        XCTAssertEqual(oneHanded.side, .both)
        XCTAssertEqual(oneHanded.workRequirements.map(\.selection), [.single])
        XCTAssertEqual(
            oneHanded.segments.first?.contactRequirements.map(\.selection),
            [.single]
        )
    }

    func testSessionStepsAlternateExpandsLeftThenRightWithoutDuplicatingRest() {
        let either = WorkoutStep(
            id: "hang", number: 1, title: "Hang", instruction: "Hang.",
            accessory: "", duration: 10, phase: .hang,
            segments: [WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([ContactRequirement(kind: .edge, selection: .single)]),
                timing: .fixed,
                duration: 10
            )],
            handUse: .either, side: .both
        )
        let rest = WorkoutStep(
            id: "rest", number: 2, title: "Rest", instruction: "Rest.",
            accessory: "", duration: 30, phase: .rest,
            handUse: .double, side: .both
        )
        let fixed = WorkoutStep(
            id: "fixed-left", number: 3, title: "Left only", instruction: "Hang.",
            accessory: "", duration: 5, phase: .hang,
            handUse: .single, side: .left
        )

        let expanded = WorkoutSessionHandResolver.sessionSteps(
            from: [either, rest, fixed],
            preference: .alternate,
            boardIsOneHanded: false
        )

        XCTAssertEqual(expanded.map(\.id), ["hang.left", "hang.right", "rest", "fixed-left"])
        XCTAssertEqual(expanded.map(\.side), [.left, .right, .both, .left])
        XCTAssertEqual(expanded.map(\.handUse), [.single, .single, .double, .single])
        XCTAssertEqual(expanded.map(\.number), [1, 2, 3, 4])
        XCTAssertEqual(Set(expanded.map(\.id)).count, expanded.count)
        XCTAssertEqual(
            expanded.reduce(0) { $0 + $1.duration },
            either.duration * 2 + rest.duration + fixed.duration
        )

        // Already-expanded singles are identity under preference materialize.
        for step in expanded where step.handUse == .single {
            XCTAssertEqual(
                WorkoutSessionHandResolver.materialized(
                    step,
                    preference: .alternate,
                    boardIsOneHanded: false
                ),
                step
            )
        }
    }

    func testSessionStepsAlternateExpandsOneHandedDouble() {
        let bilateral = WorkoutStep(
            id: "bilateral", number: 1, title: "Both", instruction: "Hang.",
            accessory: "", duration: 7, phase: .hang,
            segments: [WorkoutSegment(
                kind: .work,
                target: .fromLegacyTargets([ContactRequirement(kind: .jug, selection: .bilateralPair)]),
                timing: .fixed,
                duration: 7
            )],
            handUse: .double, side: .both
        )

        let expanded = WorkoutSessionHandResolver.sessionSteps(
            from: [bilateral],
            preference: .alternate,
            boardIsOneHanded: true
        )
        XCTAssertEqual(expanded.map(\.id), ["bilateral.left", "bilateral.right"])
        XCTAssertEqual(expanded.map(\.side), [.left, .right])
        XCTAssertEqual(expanded.map(\.handUse), [.single, .single])
        XCTAssertEqual(
            expanded.map { $0.workRequirements.map(\.selection) },
            [[.single], [.single]]
        )
    }

    func testHandCuePolicyHidesOppositeCueAfterEitherHandMaterializes() {
        let eitherHand = WorkoutStep(
            id: "either", number: 1, title: "Either hand", instruction: "Hang.",
            accessory: "", duration: 10, phase: .hang, handUse: .either,
            side: .both
        )
        let resolved = WorkoutLiveStepResolver.materialized(
            eitherHand,
            selectedHandSide: .right
        )

        XCTAssertFalse(WorkoutHoldCueVisibilityPolicy.showsCue(for: .left, step: resolved))
        XCTAssertTrue(WorkoutHoldCueVisibilityPolicy.showsCue(for: .right, step: resolved))
    }

    /// Portrait renders its two cue cards from a bare per-side check rather than
    /// the landscape slot policy, so pin the shared rule both orientations call:
    /// a cue step derived from a resting current step still hides the idle hand.
    func testPerSideCueRuleHidesTheIdleHandForACueStepDerivedFromRest() throws {
        let rest = WorkoutStep(
            id: "rest", number: 1, title: "Rest", instruction: "Rest.",
            accessory: "", duration: 30, phase: .rest)
        let singleRight = WorkoutStep(
            id: "work-right", number: 2, title: "Right hang", instruction: "Hang.",
            accessory: "", duration: 10, phase: .hang,
            gripType: .halfCrimp, handUse: .single, side: .right
        )
        let timeline = WorkoutTimeline(steps: [rest, singleRight])
        let cueStep = try XCTUnwrap(
            timeline.boardCue(at: 15, countdown: 0, isComplete: false).step
        )

        XCTAssertEqual(cueStep.id, singleRight.id)
        XCTAssertFalse(WorkoutHoldCueVisibilityPolicy.showsCue(for: .left, step: cueStep))
        XCTAssertTrue(WorkoutHoldCueVisibilityPolicy.showsCue(for: .right, step: cueStep))
        // The resting current step is bilateral, which is what made both cards render.
        XCTAssertTrue(WorkoutHoldCueVisibilityPolicy.showsCue(for: .left, step: rest))
        XCTAssertTrue(WorkoutHoldCueVisibilityPolicy.showsCue(for: .right, step: rest))
    }

    func testLandscapeHandCueFollowsCueStepWhileCurrentStepIsResting() throws {
        let leftWork = WorkoutStep(
            id: "work-left", number: 1, title: "Left hang", instruction: "Hang.",
            accessory: "", duration: 10, phase: .hang,
            gripType: .halfCrimp, handUse: .single, side: .left
        )
        let rest = WorkoutStep(
            id: "rest", number: 2, title: "Rest", instruction: "Rest.",
            accessory: "", duration: 30, phase: .rest)
        let eitherWork = WorkoutStep(
            id: "work-either", number: 3, title: "Either hang", instruction: "Hang.",
            accessory: "", duration: 10, phase: .hang,
            gripType: .halfCrimp, handUse: .either, side: .both
        )
        let timeline = WorkoutTimeline(steps: [leftWork, rest, eitherWork])
        let elapsed: TimeInterval = 15
        let boardCue = timeline.boardCue(at: elapsed, countdown: 0, isComplete: false)
        let currentStep = try XCTUnwrap(timeline.step(at: elapsed))
        let cueStep = WorkoutLiveStepResolver.materialized(
            try XCTUnwrap(boardCue.step),
            selectedHandSide: .right
        )
        let holdCue = WorkoutHoldCue(gripType: .halfCrimp)

        XCTAssertTrue(boardCue.isResting)
        XCTAssertEqual(currentStep.id, rest.id)
        XCTAssertEqual(cueStep.id, eitherWork.id)
        // The resting current step is bilateral, so keying the per-side slot off
        // it would light up both cards for a single-hand cue.
        XCTAssertTrue(WorkoutHoldCueVisibilityPolicy.showsCue(for: .left, step: currentStep))
        XCTAssertTrue(WorkoutHoldCueVisibilityPolicy.showsCue(for: .right, step: currentStep))

        XCTAssertFalse(
            WorkoutLandscapeHandCuePolicy.showsHandCue(
                for: .left,
                holdCue: holdCue,
                cueStep: cueStep,
                countdown: 0,
                isComplete: false,
                isSkipCountdown: false
            )
        )
        XCTAssertTrue(
            WorkoutLandscapeHandCuePolicy.showsHandCue(
                for: .right,
                holdCue: holdCue,
                cueStep: cueStep,
                countdown: 0,
                isComplete: false,
                isSkipCountdown: false
            )
        )
    }

    func testLandscapeHandCueShowsBothSlotsForBilateralCueStep() {
        let bilateral = WorkoutStep(
            id: "bilateral", number: 1, title: "Both hands", instruction: "Hang.",
            accessory: "", duration: 10, phase: .hang,
            gripType: .halfCrimp, handUse: .double, side: .both
        )
        let holdCue = WorkoutHoldCue(gripType: .halfCrimp)

        for side in [WorkoutSide.left, .right] {
            XCTAssertTrue(
                WorkoutLandscapeHandCuePolicy.showsHandCue(
                    for: side,
                    holdCue: holdCue,
                    cueStep: bilateral,
                    countdown: 0,
                    isComplete: false,
                    isSkipCountdown: false
                ),
                "\(side) slot should show for a bilateral cue step"
            )
        }
    }

    func testLandscapeHandCueStillHonoursTheCountdownAndCompletionGate() {
        let rightWork = WorkoutStep(
            id: "work-right", number: 1, title: "Right hang", instruction: "Hang.",
            accessory: "", duration: 10, phase: .hang,
            gripType: .halfCrimp, handUse: .single, side: .right
        )
        let holdCue = WorkoutHoldCue(gripType: .halfCrimp)

        XCTAssertFalse(
            WorkoutLandscapeHandCuePolicy.showsHandCue(
                for: .right,
                holdCue: holdCue,
                cueStep: rightWork,
                countdown: 3,
                isComplete: false,
                isSkipCountdown: false
            )
        )
        XCTAssertTrue(
            WorkoutLandscapeHandCuePolicy.showsHandCue(
                for: .right,
                holdCue: holdCue,
                cueStep: rightWork,
                countdown: 3,
                isComplete: false,
                isSkipCountdown: true
            )
        )
        XCTAssertFalse(
            WorkoutLandscapeHandCuePolicy.showsHandCue(
                for: .right,
                holdCue: nil,
                cueStep: rightWork,
                countdown: 0,
                isComplete: false,
                isSkipCountdown: false
            )
        )
    }

    private func loadedLiftStep(
        id: String = "loaded-lift",
        repetitions: Int,
        externalLoadKGF: Double? = nil
    ) -> WorkoutStep {
        WorkoutStep(
            id: id,
            number: 1,
            title: "Loaded lift",
            instruction: "",
            accessory: "",
            duration: 30,
            phase: .pull,
            handUse: .single,
            side: .left,
            action: .loadedLift,
            repetitions: repetitions,
            externalLoadKGF: externalLoadKGF
        )
    }

    func testLoadedLiftTimelineShowsPrescribedRepetitions() {
        let step = loadedLiftStep(repetitions: 7)

        XCTAssertTrue(WorkoutTimeline.labels(for: step).contains("7 lifts"))
    }

    func testLoadedLiftCompletionCapsAtPrescribedRepetitions() {
        let step = loadedLiftStep(repetitions: 2)
        var completion = WorkoutLiftCompletion()

        completion.completeLift(for: step)
        completion.completeLift(for: step)
        completion.completeLift(for: step)

        XCTAssertEqual(completion.completedRepetitions(for: step), 2)
    }

    func testLoadedLiftCompletionRequiresAnActiveStartedSession() {
        XCTAssertFalse(
            WorkoutLiftCompletionPolicy.isEnabled(
                completedRepetitions: 0,
                prescribedRepetitions: 7,
                sessionCanNavigate: false
            )
        )
        XCTAssertFalse(
            WorkoutLiftCompletionPolicy.isEnabled(
                completedRepetitions: 7,
                prescribedRepetitions: 7,
                sessionCanNavigate: true
            )
        )
        XCTAssertTrue(
            WorkoutLiftCompletionPolicy.isEnabled(
                completedRepetitions: 6,
                prescribedRepetitions: 7,
                sessionCanNavigate: true
            )
        )
    }

    func testLoadedLiftRuntimeLoadDefaultsFromPlanAndCanBeChangedPerStep() {
        let first = loadedLiftStep(repetitions: 2, externalLoadKGF: 12)
        let second = loadedLiftStep(id: "second-lift", repetitions: 2, externalLoadKGF: -5)
        var completion = WorkoutLiftCompletion()

        XCTAssertEqual(completion.externalLoadKGF(for: first), 12)
        XCTAssertEqual(completion.externalLoadKGF(for: second), -5)

        completion.setExternalLoadKGF(18.5, for: first)

        XCTAssertEqual(completion.externalLoadKGF(for: first), 18.5)
        XCTAssertEqual(completion.externalLoadKGF(for: second), -5)
    }

    func testRestTimelineLabelDoesNotClaimHangOrBothHands() {
        let rest = WorkoutStep(
            id: "rest",
            number: 1,
            title: "Rest",
            instruction: "",
            accessory: "",
            duration: 30,
            phase: .rest)

        XCTAssertEqual(WorkoutTimeline.labels(for: rest), ["Rest"])
    }

    func testHighlightResolverUsesRequestedSideForSingleHandSemanticTargets() {
        let board = BoardRevision(
            id: "portable",
            revisionID: "test-fixture",
            manufacturer: "Test",
            name: "Portable",
            subtitle: "",
            dimensions: "",
            aspectRatio: 1,
            equipmentObjects: [.init(id: "left-ring"), .init(id: "right-ring")],
            contacts: [
                PhysicalContact(
                    id: "left-pocket",
                    equipmentObjectID: "left-ring",
                    name: "Left pocket",
                    kind: .pocket,
                    side: .left
                ),
                PhysicalContact(
                    id: "left-edge",
                    equipmentObjectID: "left-ring",
                    name: "Left edge",
                    kind: .edge,
                    side: .left
                ),
                PhysicalContact(
                    id: "right-pocket",
                    equipmentObjectID: "right-ring",
                    name: "Right pocket",
                    kind: .pocket,
                    side: .right
                )
            ],
            productURL: URL(string: "https://example.com/portable")!,
            photoAssetName: nil,
            presentations: [
                rasterPresentation(frames: [
                    "left-pocket": CGRect(x: 0, y: 0, width: 0.2, height: 0.2),
                    "left-edge": CGRect(x: 0.2, y: 0, width: 0.2, height: 0.2),
                    "right-pocket": CGRect(x: 0.8, y: 0, width: 0.2, height: 0.2)
                ])
            ]
        )
        let step = WorkoutStep(
            id: "left",
            number: 1,
            title: "Left lift",
            instruction: "",
            accessory: "",
            duration: 30,
            phase: .pull,
            segments: [
                WorkoutSegment(
                    kind: .work,
                    target: .fromLegacyTargets([.kind(.pocket)]),
                    timing: .undefined,
                    duration: nil
                )
            ],
            handUse: .single,
            side: .left,
            action: .loadedLift,
            repetitions: 1
        )

        XCTAssertEqual(
            WorkoutHighlightResolver.contactIDs(for: step, on: board),
            ["left-pocket"]
        )

        let rightStep = WorkoutStep(
            id: "right",
            number: 2,
            title: "Right lift",
            instruction: "",
            accessory: "",
            duration: 30,
            phase: .pull,
            segments: [
                WorkoutSegment(
                    kind: .work,
                    target: .fromLegacyTargets([.kind(.pocket)]),
                    timing: .undefined,
                    duration: nil
                )
            ],
            handUse: .single,
            side: .right,
            action: .loadedLift,
            repetitions: 1
        )
        XCTAssertEqual(
            WorkoutHighlightResolver.contactIDs(for: rightStep, on: board),
            ["right-pocket"]
        )
    }

    func testHighlightResolverDoesNotSubstituteForMissingRequiredFeatures() {
        let board = BoardRevision(
            id: "portable-fallback",
            revisionID: "test-fixture",
            manufacturer: "Test",
            name: "Portable fallback",
            subtitle: "",
            dimensions: "",
            aspectRatio: 1,
            equipmentObjects: [.init(id: "left"), .init(id: "right")],
            contacts: [
                PhysicalContact(
                    id: "left-edge",
                    equipmentObjectID: "left",
                    name: "Left edge",
                    kind: .edge,
                ),
                PhysicalContact(
                    id: "right-edge",
                    equipmentObjectID: "right",
                    name: "Right edge",
                    kind: .edge,
                )
            ],
            productURL: URL(string: "https://example.com/portable-fallback")!,
            photoAssetName: nil,
            presentations: [
                rasterPresentation(frames: [
                    "left-edge": CGRect(x: 0, y: 0, width: 0.2, height: 0.2),
                    "right-edge": CGRect(x: 0.8, y: 0, width: 0.2, height: 0.2)
                ])
            ]
        )
        let step = WorkoutStep(
            id: "fallback",
            number: 1,
            title: "Fallback",
            instruction: "",
            accessory: "",
            duration: 30,
            phase: .pull,
            action: .loadedLift,
            repetitions: 1
        )

        XCTAssertEqual(
            WorkoutHighlightResolver.contactIDs(for: step, on: board),
            []
        )
    }

    func testHoldCueRejectsIncompatibleNonEmptyContactGripMetadataForStepGrip() {
        let hold = PhysicalContact(
            id: "cue-edge",
            name: "Cue edge",
            kind: .edge,
            gripTypes: [.openHand]
        )
        let step = WorkoutStep(
            id: "cue-step",
            number: 1,
            title: "Cue step",
            instruction: "Cue instruction",
            accessory: "Cue accessory",
            duration: 10,
            phase: .hang,
            segments: [
                WorkoutSegment(
                    kind: .work,
                    target: .fromLegacyTargets([.kind(.edge)]),
                    timing: .undefined,
                    duration: nil
                )
            ],
            gripType: .halfCrimp,
            fingerConfiguration: FingerConfiguration(engagedFingers: [.index, .ring])
        )

        let cue = WorkoutHoldCuePolicy.resolve(step: step, hold: hold, on: board(containing: [hold]))

        XCTAssertNil(cue)
    }

    func testHoldCueDoesNotInferGripFromBoardMetadata() {
        let hold = PhysicalContact(
            id: "cue-pocket",
            name: "Cue pocket",
            kind: .pocket,
            fingerCapacity: 3,
            gripTypes: [.openHand]
        )
        let step = WorkoutStep(
            id: "cue-step",
            number: 1,
            title: "Cue step",
            instruction: "Cue instruction",
            accessory: "Cue accessory",
            duration: 10,
            phase: .hang,
            segments: [
                WorkoutSegment(
                    kind: .work,
                    target: .fromLegacyTargets([.kind(.pocket)]),
                    timing: .undefined,
                    duration: nil
                )
            ]
        )

        let cue = WorkoutHoldCuePolicy.resolve(step: step, hold: hold, on: board(containing: [hold]))

        XCTAssertNil(cue)
    }

    func testHoldCueAcceptsHighlightedRequiredFeatureHold() {
        let hold = PhysicalContact(
            id: "fallback-edge",
            name: "Fallback edge",
            kind: .edge,
            depth: .category(.large),
            gripTypes: [.halfCrimp]
        )
        let step = WorkoutStep(
            id: "cue-step",
            number: 1,
            title: "Cue step",
            instruction: "Cue instruction",
            accessory: "Cue accessory",
            duration: 10,
            phase: .hang,
            segments: [
                WorkoutSegment(
                    kind: .work,
                    target: .fromLegacyTargets([.edge(depth: .category(.large))]),
                    timing: .undefined,
                    duration: nil
                )
            ],
            gripType: .halfCrimp
        )

        let cue = WorkoutHoldCuePolicy.resolve(step: step, hold: hold, on: board(containing: [hold]))

        XCTAssertEqual(cue?.hold, hold)
    }

    func testTaskHoldCueUsesActiveTaskAndChosenOneHandSide() {
        let rightSloper = PhysicalContact(
            id: "right-sloper", name: "Right sloper", kind: .sloper, side: .right
        )
        let leftSloper = PhysicalContact(
            id: "left-sloper", name: "Left sloper", kind: .sloper, side: .left
        )
        let leftEdge = PhysicalContact(
            id: "left-edge", name: "Left edge", kind: .edge, side: .left
        )
        let rightEdge = PhysicalContact(
            id: "right-edge", name: "Right edge", kind: .edge, side: .right
        )
        let leftJug = PhysicalContact(
            id: "left-jug", name: "Left jug", kind: .jug, side: .left
        )
        let rightJug = PhysicalContact(
            id: "right-jug", name: "Right jug", kind: .jug, side: .right
        )
        let board = handTargetBoard([
            leftSloper, rightSloper, leftEdge, rightEdge, leftJug, rightJug
        ])
        let step = WorkoutStep(
            id: "task-cues", number: 1, title: "Task cues", instruction: "Hang.",
            accessory: "", duration: 30, phase: .hang,
            segments: [WorkoutSegment(
                kind: .work,
                target: .tasks([
                    [.init(target: .init(kind: .sloper))],
                    [.init(target: .init(kind: .edge)), .init(target: .init(kind: .edge))],
                    [.init(target: .init(kind: .jug)), .init(target: .init(kind: .jug))]
                ]),
                timing: .fixed, duration: 30
            )],
            gripType: .halfCrimp,
            fingerConfiguration: FingerConfiguration(engagedFingers: [.index, .middle])
        )

        let oneHandCue = WorkoutHoldCuePolicy.resolve(
            step: step, hold: rightSloper, on: board, selectedHandSide: .right
        )
        let mismatchedSideCue = WorkoutHoldCuePolicy.resolve(
            step: step, hold: leftSloper, on: board, selectedHandSide: .right
        )
        let laterTaskCue = WorkoutHoldCuePolicy.resolve(
            step: step, hold: rightJug, on: board, taskIndex: 2
        )

        XCTAssertEqual(oneHandCue?.hold, rightSloper)
        XCTAssertNil(mismatchedSideCue)
        XCTAssertEqual(laterTaskCue?.hold, rightJug)
    }

    func testHoldCueIsUnavailableForMultiTargetSteps() {
        let hold = PhysicalContact(
            id: "cue-edge",
            name: "Cue edge",
            kind: .edge,
            gripTypes: [.halfCrimp]
        )
        let step = WorkoutStep(
            id: "cue-step",
            number: 1,
            title: "Cue step",
            instruction: "Cue instruction",
            accessory: "Cue accessory",
            duration: 10,
            phase: .hang,
            segments: [
                WorkoutSegment(
                    kind: .work,
                    target: .fromLegacyTargets([.kind(.edge), .kind(.jug)]),
                    timing: .undefined,
                    duration: nil
                )
            ]
        )

        XCTAssertNil(WorkoutHoldCuePolicy.resolve(step: step, hold: hold, on: board(containing: [hold])))
    }

    func testHoldCueResolvesWhenHighlightedHoldMatchesSingleTarget() {
        let hold = PhysicalContact(
            id: "cue-edge",
            name: "Cue edge",
            kind: .edge,
            gripTypes: [.halfCrimp]
        )
        let step = WorkoutStep(
            id: "cue-step",
            number: 1,
            title: "Cue step",
            instruction: "Cue instruction",
            accessory: "Cue accessory",
            duration: 10,
            phase: .hang,
            segments: [
                WorkoutSegment(
                    kind: .work,
                    target: .fromLegacyTargets([.kind(.edge, selection: .single)]),
                    timing: .undefined,
                    duration: nil
                )
            ],
            gripType: .halfCrimp
        )

        XCTAssertNotNil(
            WorkoutHoldCuePolicy.resolve(step: step, hold: hold, on: board(containing: [hold]))
        )
    }

    func testHoldCueKeepsSourceBackedGripWhenRequirementDoesNotResolveOnBoard() {
        let fingers = FingerConfiguration(
            engagedFingers: [.index, .middle, .ring, .pinky]
        )
        let step = WorkoutStep(
            id: "max-hang-cue",
            number: 1,
            title: "Max hang",
            instruction: "Hang on a 20 mm edge.",
            accessory: "7s",
            duration: 7,
            phase: .hang,
            segments: [
                WorkoutSegment(
                    kind: .work,
                    target: .fromLegacyTargets([
                        .edge(depth: .range(.init(minimum: 20, maximum: 20)))
                    ]),
                    timing: .fixed,
                    duration: 7
                )
            ],
            gripType: .halfCrimp,
            fingerConfiguration: fingers,
            handUse: .either
        )

        let cue = WorkoutHoldCuePolicy.resolve(
            step: step,
            hold: nil,
            on: board(containing: [
                PhysicalContact(
                    id: "edge-19",
                    name: "19 mm",
                    kind: .edge,
                    depth: .range(.init(minimum: 19, maximum: 19))
                )
            ])
        )

        XCTAssertNil(cue?.hold)
        XCTAssertEqual(cue?.gripType, .halfCrimp)
        XCTAssertEqual(cue?.fingerConfiguration, fingers)
    }

    func testSelfSelectedWorkKeepsItsSourceBackedGripCueWithoutInventingAContact() {
        let fingers = FingerConfiguration(
            engagedFingers: [.index, .middle, .ring, .pinky]
        )
        let step = WorkoutStep(
            id: "self-selected-cue",
            number: 1,
            title: "Self-selected",
            instruction: "Use the prescribed grip on your selected contact.",
            accessory: "",
            duration: 10,
            phase: .hang,
            gripType: .halfCrimp,
            fingerConfiguration: fingers
        )

        let cue = WorkoutHoldCuePolicy.resolve(
            step: step,
            hold: nil,
            on: board(containing: [])
        )

        XCTAssertNil(cue?.hold)
        XCTAssertEqual(cue?.gripType, .halfCrimp)
        XCTAssertEqual(cue?.fingerConfiguration, fingers)
    }

    func testSourceBackedHoldCueRemainsVisibleAtCountdownZero() {
        let hold = PhysicalContact(
            id: "cue-edge",
            name: "Cue edge",
            kind: .edge,
            handCapacity: 2,
            gripTypes: [.halfCrimp]
        )
        let step = WorkoutStep(
            id: "cue-step",
            number: 1,
            title: "Cue step",
            instruction: "Cue instruction",
            accessory: "Cue accessory",
            duration: 10,
            phase: .hang,
            gripType: .halfCrimp,
            fingerConfiguration: FingerConfiguration(engagedFingers: [.index, .ring])
        )
        let holdCue = WorkoutHoldCuePolicy.resolve(step: step, hold: hold, on: board(containing: [hold]))

        XCTAssertTrue(
            WorkoutHoldCueVisibilityPolicy.showsCue(
                holdCue: holdCue,
                countdown: 0,
                isComplete: false
            )
        )
    }

    func testHoldCueVisibilityShowsAvailableCueDuringSkipCountdown() {
        let holdCue = WorkoutHoldCue(
            hold: PhysicalContact(
                id: "cue-edge",
                name: "Cue edge",
                kind: .edge,
            ),
            gripType: .openHand,
            fingerConfiguration: FingerConfiguration(engagedFingers: [.index, .ring])
        )

        XCTAssertTrue(
            WorkoutHoldCueVisibilityPolicy.showsCue(
                holdCue: holdCue,
                countdown: 3,
                isComplete: false,
                isSkipCountdown: true
            )
        )
    }

    func testHoldCueVisibilityStillSuppressesCountdownCompletionAndMissingCue() {
        let holdCue = WorkoutHoldCue(
            hold: PhysicalContact(
                id: "cue-edge",
                name: "Cue edge",
                kind: .edge,
            ),
            gripType: .openHand
        )

        XCTAssertFalse(
            WorkoutHoldCueVisibilityPolicy.showsCue(
                holdCue: holdCue,
                countdown: 3,
                isComplete: false
            )
        )
        XCTAssertFalse(
            WorkoutHoldCueVisibilityPolicy.showsCue(
                holdCue: holdCue,
                countdown: 0,
                isComplete: true
            )
        )
        XCTAssertFalse(
            WorkoutHoldCueVisibilityPolicy.showsCue(
                holdCue: nil,
                countdown: 0,
                isComplete: false
            )
        )
    }

    func testHoldCueIsUnavailableWhenHighlightedHoldDoesNotMatchSingleTarget() {
        let targetHold = PhysicalContact(
            id: "target-edge",
            name: "Target edge",
            kind: .edge,
        )
        let highlightedHold = PhysicalContact(
            id: "highlighted-jug",
            name: "Highlighted jug",
            kind: .jug,
        )
        let step = WorkoutStep(
            id: "cue-step",
            number: 1,
            title: "Cue step",
            instruction: "Cue instruction",
            accessory: "Cue accessory",
            duration: 10,
            phase: .hang,
            segments: [
                WorkoutSegment(
                    kind: .work,
                    target: .fromLegacyTargets([.kind(.edge)]),
                    timing: .undefined,
                    duration: nil
                )
            ],
            gripType: .halfCrimp
        )

        XCTAssertNil(
            WorkoutHoldCuePolicy.resolve(
                step: step,
                hold: highlightedHold,
                on: board(containing: [targetHold, highlightedHold])
            )
        )
    }

    private func board(containing holds: [PhysicalContact]) -> BoardRevision {
        let frames = Dictionary(uniqueKeysWithValues: holds.enumerated().map { index, hold in
            (hold.id, CGRect(x: Double(index) * 0.1, y: 0, width: 0.1, height: 0.1))
        })
        return BoardRevision(
            id: "cue-board",
            revisionID: "test-fixture",
            manufacturer: "Test",
            name: "Cue board",
            subtitle: "",
            dimensions: "",
            aspectRatio: 1,
            contacts: holds,
            productURL: URL(string: "https://example.com/cue-board")!,
            photoAssetName: nil,
            presentations: [rasterPresentation(frames: frames)]
        )
    }

    private func rasterPresentation(frames: [String: CGRect]) -> BoardPresentation {
        let geometry = Dictionary(uniqueKeysWithValues: frames.map { id, frame in
            (id, [BoardContactPiece(
                id: "\(id)-piece",
                contactID: id,
                frame: frame,
                shape: .roundedRect(cornerRadiusFraction: 0),
                treatment: .surface
            )])
        })
        return BoardPresentation(
            id: "primary",
            name: "Primary",
            aspectRatio: 1,
            isDefault: true,
            media: .raster(BoardRasterMedia(assetPath: "", contactGeometry: geometry))
        )
    }

    private let steps: [WorkoutStep] = [
        WorkoutStep(
            id: "first",
            number: 1,
            title: "First",
            instruction: "First instruction",
            accessory: "First accessory",
            duration: 60,
            phase: .hang,
            timedWorkDuration: 30
        ),
        WorkoutStep(
            id: "second",
            number: 2,
            title: "Second",
            instruction: "Second instruction",
            accessory: "Second accessory",
            duration: 20,
            phase: .rest),
        WorkoutStep(
            id: "third",
            number: 3,
            title: "Third",
            instruction: "Third instruction",
            accessory: "Third accessory",
            duration: 10,
            phase: .hang)
    ]

    func testDurationAndOffsetsIncludeWholeSteps() {
        let timeline = WorkoutTimeline(steps: steps)

        XCTAssertEqual(timeline.duration, 90)
        XCTAssertEqual(timeline.startOffset(for: "first"), 0)
        XCTAssertEqual(timeline.startOffset(for: "second"), 60)
        XCTAssertEqual(timeline.startOffset(for: "third"), 80)
    }

    func testExactBoundaryResolvesToFollowingStep() {
        let timeline = WorkoutTimeline(steps: steps)

        XCTAssertEqual(timeline.step(at: 60)?.id, "second")
        XCTAssertEqual(timeline.elapsedInStep(at: 65), 5)
    }

    func testNegativeElapsedClampsToTheFirstStep() {
        let timeline = WorkoutTimeline(steps: steps)

        XCTAssertEqual(timeline.step(at: -1)?.id, "first")
        XCTAssertEqual(timeline.elapsedInStep(at: -1), 0)
    }

    func testElapsedAtOrPastPlanDurationClampsToTheFinalStep() {
        let timeline = WorkoutTimeline(steps: steps)

        XCTAssertEqual(timeline.step(at: 90)?.id, "third")
        XCTAssertEqual(timeline.elapsedInStep(at: 90), 10)
        XCTAssertEqual(timeline.step(at: 120)?.id, "third")
        XCTAssertEqual(timeline.elapsedInStep(at: 120), 10)
    }

    func testSelectionTargetsDifferentStepStartsAndCurrentStepIsNoOp() {
        let timeline = WorkoutTimeline(steps: steps)

        XCTAssertEqual(timeline.selectionTarget(for: "third", at: 10), 80)
        XCTAssertEqual(timeline.selectionTarget(for: "first", at: 75), 0)
        XCTAssertNil(timeline.selectionTarget(for: "second", at: 75))
    }

    func testSkipUsesTheFullStepBoundaryIncludingRest() {
        let timeline = WorkoutTimeline(steps: steps)

        XCTAssertEqual(timeline.skipTarget(from: 45), 60)
        XCTAssertEqual(timeline.skipTarget(from: 65), 80)
    }

    func testSkippingTheFinalStepStopsAtPlanDuration() {
        let timeline = WorkoutTimeline(steps: steps)

        XCTAssertEqual(timeline.skipTarget(from: 85), 90)
        XCTAssertEqual(timeline.selectionTarget(for: "third", at: 65), 80)
    }

    func testEmptyTimelineHasNoNavigationTargets() {
        let timeline = WorkoutTimeline(steps: [])

        XCTAssertEqual(timeline.duration, 0)
        XCTAssertNil(timeline.step(at: 0))
        XCTAssertNil(timeline.startOffset(for: "missing"))
        XCTAssertNil(timeline.selectionTarget(for: "missing", at: 0))
        XCTAssertNil(timeline.skipTarget(from: 0))
    }

    private let restPreviewSteps: [WorkoutStep] = [
        WorkoutStep(
            id: "work",
            number: 1,
            title: "Work",
            instruction: "Work instruction",
            accessory: "Work accessory",
            duration: 30,
            phase: .hang,
            timedWorkDuration: 15
        ),
        WorkoutStep(
            id: "rest-one",
            number: 2,
            title: "Rest one",
            instruction: "Rest instruction",
            accessory: "Rest accessory",
            duration: 10,
            phase: .rest),
        WorkoutStep(
            id: "rest-two",
            number: 3,
            title: "Rest two",
            instruction: "Rest instruction",
            accessory: "Rest accessory",
            duration: 10,
            phase: .rest),
        WorkoutStep(
            id: "next-work",
            number: 4,
            title: "Next work",
            instruction: "Next work instruction",
            accessory: "Next work accessory",
            duration: 20,
            phase: .pull),
        WorkoutStep(
            id: "final-rest",
            number: 5,
            title: "Final rest",
            instruction: "Final rest instruction",
            accessory: "Final rest accessory",
            duration: 5,
            phase: .rest)
    ]

    private func configuredPlateauStep(segments: [WorkoutSegment]? = nil) -> WorkoutStep {
        WorkoutStep(
            id: "configured-sequence", number: 2, title: "Configured edge",
            instruction: "Existing instruction", accessory: "Existing accessory",
            duration: 15, phase: .hang,
            segments: segments ?? [
                WorkoutSegment(kind: .work, target: .requirements([
                    .edge(depth: .range(.init(minimum: 18, maximum: 18)))
                ]), timing: .fixed, duration: 6),
                WorkoutSegment(kind: .work, target: .requirements([
                    .edge(depth: .range(.init(minimum: 10, maximum: 10)))
                ]), timing: .fixed, duration: 9)
            ],
            handUse: .single, side: .right, timedWorkDuration: 15
        )
    }

    func testSequentialConfiguredCueUsesCurrentSegmentWithoutChangingRecordedStep() throws {
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "plateau.lifting-edge"))
        let step = configuredPlateauStep()
        let timeline = WorkoutTimeline(steps: [step])

        for (elapsed, segmentIndex, presentationID) in [
            (0.0, 0, "depth-18mm"), (5.99, 0, "depth-18mm"),
            (6.0, 1, "depth-10mm"), (14.0, 1, "depth-10mm")
        ] {
            let cue = timeline.boardCue(at: elapsed, countdown: 0, isComplete: false)
            let preview = try XCTUnwrap(cue.step)
            XCTAssertEqual(preview.segments, [step.segments[segmentIndex]])
            XCTAssertEqual(WorkoutHighlightResolver.presentationID(for: preview, on: board), presentationID)
            XCTAssertEqual(cue.mode, .active)
            XCTAssertFalse(cue.isResting)
            XCTAssertEqual(preview.id, step.id)
            XCTAssertEqual(preview.title, step.title)
            XCTAssertEqual(preview.instruction, step.instruction)
            XCTAssertEqual(preview.accessory, step.accessory)
            XCTAssertEqual(preview.duration, step.duration)
            XCTAssertEqual(preview.timedWorkDuration, step.timedWorkDuration)
            XCTAssertEqual(preview.handUse, step.handUse)
            XCTAssertEqual(preview.side, step.side)
            XCTAssertTrue(WorkoutHoldCueVisibilityPolicy.showsCue(for: .right, step: preview))
            XCTAssertFalse(WorkoutHoldCueVisibilityPolicy.showsCue(for: .left, step: preview))
        }
        XCTAssertEqual(timeline.currentSteps, [step])
        XCTAssertEqual(timeline.step(at: 7), step)
    }

    func testConfiguredNextWorkPreviewUsesFirstSegmentDuringRestAndSkipCountdown() throws {
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "plateau.lifting-edge"))
        let rest = WorkoutStep(id: "rest", number: 1, title: "Rest", instruction: "",
                               accessory: "", duration: 5, phase: .rest)
        let work = configuredPlateauStep()
        let timeline = WorkoutTimeline(steps: [rest, work])
        let restCue = timeline.boardCue(at: 2, countdown: 0, isComplete: false)
        let skipCue = timeline.boardCue(currentStep: work, stepElapsed: 0, countdown: 3,
                                       isComplete: false)
        for cue in [restCue, skipCue] {
            let preview = try XCTUnwrap(cue.step)
            XCTAssertEqual(preview.segments, [work.segments[0]])
            XCTAssertEqual(WorkoutHighlightResolver.presentationID(for: preview, on: board), "depth-18mm")
            XCTAssertEqual(cue.mode, .preview)
            XCTAssertEqual(preview.side, .right)
        }
        XCTAssertTrue(restCue.isResting)
        XCTAssertFalse(skipCue.isResting)
        XCTAssertEqual(timeline.nextWorkStep(after: rest.id), work)
    }

    func testConfiguredCueKeepsSimultaneousRequirementsTogether() throws {
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "plateau.lifting-edge"))
        let sequential = configuredPlateauStep()
        let simultaneous = WorkoutSegment(kind: .work,
            target: .requirements(sequential.workRequirements), timing: .fixed, duration: 15)
        let step = configuredPlateauStep(segments: [simultaneous])
        let timeline = WorkoutTimeline(steps: [step])
        let preview = try XCTUnwrap(timeline.holdPreviewStep(at: 7))

        XCTAssertEqual(preview.workRequirements, sequential.workRequirements)
        XCTAssertNil(WorkoutHighlightResolver.presentationID(for: preview, on: board))
    }

    func testSegmentCueDoesNotInferAnUntimedBoundaryOrReusePreviousTargetForSelfSelectedWork() throws {
        let fixed = configuredPlateauStep().segments
        for timing: WorkoutSegmentTiming in [.undefined, .stopwatch] {
            let untimed = WorkoutSegment(kind: .work, target: fixed[0].target,
                                        timing: timing, duration: nil)
            let timeline = WorkoutTimeline(steps: [configuredPlateauStep(segments: [untimed, fixed[1]])])
            XCTAssertEqual(timeline.holdPreviewStep(at: 14)?.segments, [untimed])
        }
        let selfSelected = WorkoutSegment(kind: .work, target: .selfSelected,
                                          timing: .fixed, duration: 9)
        let timeline = WorkoutTimeline(steps: [configuredPlateauStep(segments: [fixed[0], selfSelected])])
        let preview = try XCTUnwrap(timeline.holdPreviewStep(at: 6))
        XCTAssertEqual(preview.segments, [selfSelected])
        XCTAssertTrue(preview.workRequirements.isEmpty)
    }

    func testNextWorkStepSkipsConsecutiveRestSteps() {
        let timeline = WorkoutTimeline(steps: restPreviewSteps)

        XCTAssertEqual(timeline.nextWorkStep(after: "work")?.id, "next-work")
        XCTAssertEqual(timeline.nextWorkStep(after: "rest-one")?.id, "next-work")
        XCTAssertEqual(timeline.nextWorkStep(after: "rest-two")?.id, "next-work")
        XCTAssertNil(timeline.nextWorkStep(after: "next-work"))
    }

    func testHoldPreviewUsesNextWorkStepDuringTimedAndExplicitRest() {
        let timeline = WorkoutTimeline(steps: restPreviewSteps)

        XCTAssertEqual(timeline.holdPreviewStep(at: 5)?.id, "work")
        XCTAssertEqual(timeline.holdPreviewStep(at: 20)?.id, "next-work")
        XCTAssertEqual(timeline.holdPreviewStep(at: 35)?.id, "next-work")
    }

    func testHoldPreviewWithCurrentStepAndElapsedUsesProvidedLocation() {
        let timeline = WorkoutTimeline(steps: restPreviewSteps)

        XCTAssertEqual(
            timeline.holdPreviewStep(
                currentStep: restPreviewSteps[0],
                stepElapsed: 15
            )?.id,
            "next-work"
        )
        XCTAssertEqual(
            timeline.holdPreviewStep(
                currentStep: restPreviewSteps[0],
                stepElapsed: 5
            )?.id,
            "work"
        )
        XCTAssertEqual(
            timeline.holdPreviewStep(
                currentStep: restPreviewSteps[1],
                stepElapsed: 2
            )?.id,
            "next-work"
        )
    }

    func testHoldPreviewHasNoHighlightSourceAfterTheFinalRestStep() {
        let timeline = WorkoutTimeline(steps: restPreviewSteps)

        XCTAssertNil(timeline.holdPreviewStep(at: 72))
    }

    func testBoardCueUsesNextWorkStepAndPreviewModeDuringRest() {
        let timeline = WorkoutTimeline(steps: restPreviewSteps)

        let cue = timeline.boardCue(at: 35, countdown: 0, isComplete: false)

        XCTAssertEqual(cue.step?.id, "next-work")
        XCTAssertEqual(cue.mode, .preview)
        XCTAssertTrue(cue.isResting)
        XCTAssertFalse(cue.isSuppressed)
    }

    func testBoardCuePreviewsDestinationWorkStepDuringCountdown() {
        let timeline = WorkoutTimeline(steps: restPreviewSteps)

        let cue = timeline.boardCue(
            currentStep: restPreviewSteps[3],
            stepElapsed: 0,
            countdown: 3,
            isComplete: false
        )

        XCTAssertEqual(cue.step?.id, "next-work")
        XCTAssertEqual(cue.mode, .preview)
        XCTAssertFalse(cue.isResting)
        XCTAssertFalse(cue.isSuppressed)
    }

    func testBoardCueUsesProvidedTimedRestLocationWithoutRecomputingIt() {
        let timeline = WorkoutTimeline(steps: restPreviewSteps)

        let elapsedCue = timeline.boardCue(at: 20, countdown: 0, isComplete: false)
        let suppliedCue = timeline.boardCue(
            currentStep: restPreviewSteps[0],
            stepElapsed: 20,
            countdown: 0,
            isComplete: false
        )

        XCTAssertEqual(elapsedCue.step?.id, "next-work")
        XCTAssertEqual(elapsedCue.mode, .preview)
        XCTAssertTrue(elapsedCue.isResting)
        XCTAssertEqual(suppliedCue, elapsedCue)
    }

    func testBoardCueUsesActiveModeDuringWork() {
        let timeline = WorkoutTimeline(steps: restPreviewSteps)

        let cue = timeline.boardCue(at: 5, countdown: 0, isComplete: false)

        XCTAssertEqual(cue.step?.id, "work")
        XCTAssertEqual(cue.mode, .active)
        XCTAssertFalse(cue.isResting)
        XCTAssertFalse(cue.isSuppressed)
    }

    func testBoardCuePreviewsInitialCountdownAndSuppressesCompletion() {
        let timeline = WorkoutTimeline(steps: restPreviewSteps)

        let countdownCue = timeline.boardCue(at: 0, countdown: 3, isComplete: false)
        XCTAssertEqual(countdownCue.step?.id, "work")
        XCTAssertEqual(countdownCue.mode, .preview)
        XCTAssertFalse(countdownCue.isResting)
        XCTAssertFalse(countdownCue.isSuppressed)

        let completionCue = timeline.boardCue(at: 72, countdown: 0, isComplete: true)
        XCTAssertNil(completionCue.step)
        XCTAssertTrue(completionCue.isSuppressed)
    }

    func testBoardCueKeepsFinalRestAsRecoveryWithoutPreviewStep() {
        let timeline = WorkoutTimeline(steps: restPreviewSteps)

        let cue = timeline.boardCue(at: 72, countdown: 0, isComplete: false)

        XCTAssertNil(cue.step)
        XCTAssertEqual(cue.mode, .preview)
        XCTAssertTrue(cue.isResting)
        XCTAssertFalse(cue.isSuppressed)
    }

    func testRestPreviewStrokeCompanionIsOpaqueAndDarkerThanRestBlue() {
        let fill = UIColor(Color.restBlue)
        let stroke = UIColor(Color.restBlueDeep)
        var fillRed: CGFloat = 0
        var fillGreen: CGFloat = 0
        var fillBlue: CGFloat = 0
        var fillAlpha: CGFloat = 0
        var strokeRed: CGFloat = 0
        var strokeGreen: CGFloat = 0
        var strokeBlue: CGFloat = 0
        var strokeAlpha: CGFloat = 0

        XCTAssertTrue(fill.getRed(&fillRed, green: &fillGreen, blue: &fillBlue, alpha: &fillAlpha))
        XCTAssertTrue(stroke.getRed(&strokeRed, green: &strokeGreen, blue: &strokeBlue, alpha: &strokeAlpha))
        XCTAssertEqual(strokeAlpha, 1, accuracy: 0.001)
        XCTAssertLessThan(strokeRed, fillRed)
        XCTAssertLessThan(strokeGreen, fillGreen)
        XCTAssertLessThan(strokeBlue, fillBlue)
    }

    func testBilateralSelectionWidensSingleRequirementToPair() {
        let single = ContactRequirement(kind: .edge, fingerCapacity: 4, selection: .single)
        XCTAssertEqual(single.bilateralSelection.selection, .bilateralPair)
        XCTAssertEqual(single.bilateralSelection.kind, .edge)
        XCTAssertEqual(single.bilateralSelection.fingerCapacity, 4)

        let alreadyPaired = ContactRequirement(kind: .edge, selection: .bilateralPair)
        XCTAssertEqual(alreadyPaired.bilateralSelection, alreadyPaired)

        let pinned = ContactRequirement(contactID: "left-edge", kind: .edge, selection: .single)
        XCTAssertEqual(
            pinned.bilateralSelection,
            pinned,
            "An exact contact cannot form a pair and must stay single"
        )

        let pinnedPair = ContactRequirement(contactID: "left-edge", kind: .edge, selection: .bilateralPair)
        XCTAssertEqual(pinnedPair.bilateralSelection.selection, .single)
    }

    func testPerHandResolverAssignsAsymmetricContactsAndRejectsMissingSecondHold() throws {
        let board = handTargetBoard([
            PhysicalContact(id: "left-edge", name: "Left edge", kind: .edge, side: .left),
            PhysicalContact(id: "right-sloper", name: "Right sloper", kind: .sloper, side: .right)
        ])
        let step = handTargetStep()
        let task = [
            PlanHandTarget(target: .init(kind: .edge), side: .left),
            PlanHandTarget(target: .init(kind: .sloper), side: .right)
        ]
        XCTAssertEqual(try ContactResolver.resolve(task, step: step, board: board).map(\.id), ["left-edge", "right-sloper"])
        XCTAssertEqual(try ContactResolver.resolve([task, task], step: step, board: board).map { $0.map(\.id) }, [
            ["left-edge", "right-sloper"], ["left-edge", "right-sloper"]
        ])
        XCTAssertThrowsError(try ContactResolver.resolve([
            .init(target: .init(kind: .edge)),
            .init(target: .init(kind: .edge))
        ], step: step, board: board))
        XCTAssertThrowsError(try ContactResolver.resolve([task, [
            .init(target: .init(kind: .edge)), .init(target: .init(kind: .edge))
        ]], step: step, board: board))
    }

    func testPerHandResolverUsesPairOrSharedContactAccordingToBoardCapacity() throws {
        let task = [
            PlanHandTarget(target: .init(kind: .edge)),
            PlanHandTarget(target: .init(kind: .edge))
        ]
        let step = handTargetStep()
        let pair = handTargetBoard([
            PhysicalContact(id: "left-edge", name: "Left", kind: .edge, side: .left),
            PhysicalContact(id: "right-edge", name: "Right", kind: .edge, side: .right)
        ])
        XCTAssertEqual(try ContactResolver.resolve(task, step: step, board: pair).map(\.id), ["left-edge", "right-edge"])

        let shared = handTargetBoard([
            PhysicalContact(id: "shared-edge", name: "Shared", kind: .edge, handCapacity: 2)
        ])
        XCTAssertEqual(try ContactResolver.resolve(task, step: step, board: shared).map(\.id), ["shared-edge", "shared-edge"])

        let oneHand = handTargetBoard([
            PhysicalContact(id: "portable-edge", name: "Portable", kind: .edge, handCapacity: 1)
        ], handCapacity: 1)
        XCTAssertEqual(try ContactResolver.resolve(task, step: step, board: oneHand).map(\.id), ["portable-edge", "portable-edge"])
        XCTAssertThrowsError(try ContactResolver.resolve(task, step: step, board: handTargetBoard([
            PhysicalContact(id: "single-edge", name: "Single", kind: .edge, handCapacity: 1)
        ])))
    }

    private func handTargetStep() -> WorkoutStep {
        WorkoutStep(
            id: "per-hand", number: 1, title: "Per-hand", instruction: "",
            accessory: "", duration: 7, phase: .hang, handUse: .double
        )
    }

    private func handTargetBoard(_ contacts: [PhysicalContact], handCapacity: Int = 2) -> BoardRevision {
        let geometry = Dictionary(uniqueKeysWithValues: contacts.enumerated().map { index, contact in
            (contact.id, [BoardContactPiece(
                id: "\(contact.id)-piece", contactID: contact.id,
                frame: CGRect(x: contacts.count == 1 ? 0.45 : (index == 0 ? 0.1 : 0.8),
                              y: 0, width: 0.1, height: 0.1),
                shape: .roundedRect(cornerRadiusFraction: 0), treatment: .surface
            )])
        })
        return BoardRevision(
            id: "fixture.per-hand", revisionID: "test", manufacturer: "Fixture",
            name: "Per-hand", subtitle: "", dimensions: nil,
            aspectRatio: 1, handCapacity: handCapacity, contacts: contacts,
            productURL: URL(string: "https://example.com/board")!, photoAssetName: nil,
            presentations: [BoardPresentation(
                id: "front", name: "Front", aspectRatio: 1, isDefault: true,
                media: .raster(BoardRasterMedia(assetPath: "", contactGeometry: geometry))
            )]
        )
    }

    func testDefaultHandPreferenceFollowsBoardCapacity() {
        XCTAssertEqual(WorkoutSessionHandPreference.defaultPreference(boardHandCapacity: 2), .both)
        XCTAssertEqual(WorkoutSessionHandPreference.defaultPreference(boardHandCapacity: 1), .alternate)
    }

    func testHandChoiceCopyOnlySaysTwoBoardsForOneHandedBoards() {
        XCTAssertEqual(HandChoiceCopy.bothHandsTitle(boardIsOneHanded: false), "Both hands")
        XCTAssertEqual(HandChoiceCopy.bothHandsTitle(boardIsOneHanded: true), "Both hands (two boards)")
        XCTAssertEqual(
            HandChoiceCopy.bothHandsHint(boardIsOneHanded: false),
            "Both hands simultaneously on this board."
        )
        XCTAssertEqual(
            HandChoiceCopy.bothHandsHint(boardIsOneHanded: true),
            "Both hands simultaneously on two boards."
        )
    }

    func testResolutionAwareDefaultFallsBackToAlternateWhenBothCannotResolve() {
        let board = BoardRevision(
            id: "fixture.single-contact",
            revisionID: "test",
            manufacturer: "Fixture",
            name: "Single contact",
            subtitle: "",
            dimensions: nil,
            aspectRatio: 1,
            handCapacity: 2,
            contacts: [
                PhysicalContact(id: "only-edge", name: "Only edge", kind: .edge, handCapacity: 1)
            ],
            productURL: URL(string: "https://example.com/board")!,
            photoAssetName: nil
        )
        let plan = TrainingPlan(
            id: "fixture.either",
            title: "Either",
            subtitle: "",
            level: "",
            sourceLabel: "",
            sourceURL: URL(string: "https://example.com/plan")!,
            provenance: .adapted,
            boardID: board.id,
            steps: [
                WorkoutStep(
                    id: "either", number: 1, title: "Either", instruction: "",
                    accessory: "", duration: 7, phase: .hang,
                    segments: [WorkoutSegment(
                        kind: .work,
                        target: .fromLegacyTargets([ContactRequirement(kind: .edge, selection: .single)]),
                        timing: .fixed,
                        duration: 7
                    )],
                    handUse: .either, side: .both
                )
            ]
        )

        XCTAssertFalse(WorkoutSessionHandResolver.bothHandsResolve(plan: plan, board: board))
        XCTAssertEqual(
            WorkoutSessionHandResolver.defaultPreference(plan: plan, board: board),
            .alternate
        )
    }

    func testResolutionAwareDefaultKeepsBothWhenAPairResolves() {
        let board = mirroredPairBoard()
        let plan = eitherEdgePlan(boardID: board.id)

        XCTAssertTrue(WorkoutSessionHandResolver.bothHandsResolve(plan: plan, board: board))
        XCTAssertEqual(
            WorkoutSessionHandResolver.defaultPreference(plan: plan, board: board),
            .both
        )
    }

    func testBothHandsResolveRejectsPinnedSingleHandContactOnTwoHandBoard() {
        let board = mirroredPairBoard()
        let plan = eitherEdgePlan(boardID: board.id, pinnedContactID: "left")

        XCTAssertFalse(
            WorkoutSessionHandResolver.bothHandsResolve(plan: plan, board: board),
            "A both-hands choice must not be offered for a single one-hand contact"
        )
        XCTAssertEqual(
            WorkoutSessionHandResolver.defaultPreference(plan: plan, board: board),
            .alternate
        )
    }

    func testBothHandsResolveAllowsPinnedTwoHandContactOnTwoHandBoard() {
        let board = mirroredPairBoard(contactHandCapacity: 2)
        let plan = eitherEdgePlan(boardID: board.id, pinnedContactID: "left")

        XCTAssertTrue(WorkoutSessionHandResolver.bothHandsResolve(plan: plan, board: board))
    }

    private func mirroredPairBoard(contactHandCapacity: Int = 1) -> BoardRevision {
        let contacts = [
            PhysicalContact(
                id: "left", name: "Left", kind: .edge,
                handCapacity: contactHandCapacity, side: .left, pairedContactID: "right"
            ),
            PhysicalContact(
                id: "right", name: "Right", kind: .edge,
                handCapacity: contactHandCapacity, side: .right, pairedContactID: "left"
            )
        ]
        let geometry = [
            "left": [BoardContactPiece(
                id: "left-piece", contactID: "left",
                frame: CGRect(x: 0.1, y: 0, width: 0.1, height: 0.1),
                shape: .roundedRect(cornerRadiusFraction: 0), treatment: .surface
            )],
            "right": [BoardContactPiece(
                id: "right-piece", contactID: "right",
                frame: CGRect(x: 0.8, y: 0, width: 0.1, height: 0.1),
                shape: .roundedRect(cornerRadiusFraction: 0), treatment: .surface
            )]
        ]
        return BoardRevision(
            id: "fixture.mirrored-pair",
            revisionID: "test",
            manufacturer: "Fixture",
            name: "Mirrored pair",
            subtitle: "",
            dimensions: nil,
            aspectRatio: 1,
            contacts: contacts,
            productURL: URL(string: "https://example.com/board")!,
            photoAssetName: nil,
            presentations: [BoardPresentation(
                id: "front", name: "Front", aspectRatio: 1, isDefault: true,
                media: .raster(BoardRasterMedia(assetPath: "", contactGeometry: geometry))
            )]
        )
    }

    private func eitherEdgePlan(boardID: String, pinnedContactID: String? = nil) -> TrainingPlan {
        TrainingPlan(
            id: "fixture.either",
            title: "Either",
            subtitle: "",
            level: "",
            sourceLabel: "",
            sourceURL: URL(string: "https://example.com/plan")!,
            provenance: .adapted,
            boardID: boardID,
            steps: [
                WorkoutStep(
                    id: "either", number: 1, title: "Either", instruction: "",
                    accessory: "", duration: 7, phase: .hang,
                    segments: [WorkoutSegment(
                        kind: .work,
                        target: .fromLegacyTargets([
                            ContactRequirement(
                                contactID: pinnedContactID,
                                kind: .edge,
                                selection: .single
                            )
                        ]),
                        timing: .fixed,
                        duration: 7
                    )],
                    handUse: .either, side: .both
                )
            ]
        )
    }
}

final class CountdownAudioSchedulerTests: XCTestCase {
    // A one-second cadence needs each bundled spoken number to leave a gap before the next slot.
    func testBundledCountdownBuffersMustFitWithinOneSecondSlots() {
        XCTAssertTrue(
            BundledCountdownAudioBufferSource.fitsWithinCountdownSlot(
                makeCountdownPCMBuffer(duration: 0.99)
            )
        )
        XCTAssertFalse(
            BundledCountdownAudioBufferSource.fitsWithinCountdownSlot(
                makeCountdownPCMBuffer(duration: 1)
            )
        )
    }

    // Catches a complete bundled pack unnecessarily constructing or using Apple synthesis.
    func testCompleteBundledPackIsSelectedWithoutConstructingAppleRenderer() {
        let expectedBuffers = [
            "3": [makeCountdownPCMBuffer(duration: 0.5)],
            "2": [makeCountdownPCMBuffer(duration: 0.5)],
            "1": [makeCountdownPCMBuffer(duration: 0.5)]
        ]
        let source = RecordingCountdownAudioBufferSource(result: expectedBuffers)
        let bundledBackend = RecordingCountdownAudioSchedulingBackend()
        let appleFactory = RecordingAppleCountdownRendererFactory()
        var bundledFactoryBuffers: [String: [AVAudioPCMBuffer]]?
        let selector = CountdownAudioSchedulingBackendSelector(
            bufferSource: source,
            bundledBackendFactory: { buffers in
                bundledFactoryBuffers = buffers
                return bundledBackend
            },
            appleRendererFactory: appleFactory.makeBackend
        )

        let backend = selector.backend(for: ["1", "2", "3"])
        backend.prewarm { _ in }

        XCTAssertEqual(source.requestedPhraseSets, [["1", "2", "3"]])
        XCTAssertEqual(Set(bundledFactoryBuffers?.keys.map { $0 } ?? []), ["1", "2", "3"])
        XCTAssertTrue(bundledFactoryBuffers?["1"]?.first === expectedBuffers["1"]?.first)
        XCTAssertEqual(bundledBackend.prewarmCallCount, 1)
        XCTAssertEqual(appleFactory.callCount, 0)
    }

    // Catches a failed pack lookup contributing partial buffers to Apple preparation.
    func testMissingBundledPackSelectsOnlyOneAppleRenderer() {
        let source = RecordingCountdownAudioBufferSource(result: nil)
        let appleBackend = RecordingCountdownAudioSchedulingBackend()
        let appleFactory = RecordingAppleCountdownRendererFactory(backend: appleBackend)
        var bundledFactoryCallCount = 0
        let selector = CountdownAudioSchedulingBackendSelector(
            bufferSource: source,
            bundledBackendFactory: { _ in
                bundledFactoryCallCount += 1
                return RecordingCountdownAudioSchedulingBackend()
            },
            appleRendererFactory: appleFactory.makeBackend
        )

        let backend = selector.backend(for: ["1", "2", "3"])
        backend.prewarm { _ in }

        XCTAssertEqual(source.requestedPhraseSets, [["1", "2", "3"]])
        XCTAssertEqual(bundledFactoryCallCount, 0)
        XCTAssertEqual(appleFactory.callCount, 1)
        XCTAssertEqual(appleBackend.prewarmCallCount, 1)
    }

    func testEmptyColdRenderRetriesBeforeCountdownArming() {
        XCTAssertTrue(
            CountdownAudioRenderAttemptPolicy.shouldRetry(
                completedAttempts: 1,
                renderedBufferCount: 0
            )
        )
        XCTAssertFalse(
            CountdownAudioRenderAttemptPolicy.shouldRetry(
                completedAttempts: 2,
                renderedBufferCount: 1
            )
        )
        XCTAssertTrue(
            CountdownAudioRenderAttemptPolicy.shouldIgnoreCallback(
                phraseIsAlreadyPrepared: true
            )
        )
    }

    func testEmptyRenderRetryExhaustionFailsWithoutScheduling() {
        XCTAssertFalse(
            CountdownAudioRenderAttemptPolicy.shouldRetry(
                completedAttempts: CountdownAudioRenderAttemptPolicy.maximumAttempts,
                renderedBufferCount: 0
            )
        )

        let backend = RecordingCountdownAudioSchedulingBackend(scheduleResult: false)
        let lifecycleLogger = RecordingCountdownAudioLifecycleLogger()
        let scheduler = CountdownAudioScheduler(
            backend: backend,
            lifecycleLogger: lifecycleLogger
        )
        scheduler.prewarm { _ in }

        XCTAssertFalse(scheduler.schedule(remainingFrom: "3", startHostTime: 100))
        XCTAssertFalse(lifecycleLogger.events.contains { event in
            if case .scheduleAccepted = event { return true }
            return false
        })
    }

    func testLifecycleLoggerRecordsPrewarmAndAcceptedHostTimeOffsets() {
        let backend = RecordingCountdownAudioSchedulingBackend()
        let lifecycleLogger = RecordingCountdownAudioLifecycleLogger()
        let scheduler = CountdownAudioScheduler(
            backend: backend,
            lifecycleLogger: lifecycleLogger
        )

        scheduler.prewarm { _ in }
        XCTAssertTrue(scheduler.schedule(remainingFrom: "3", startHostTime: 100))

        XCTAssertEqual(
            lifecycleLogger.events,
            [
                .prewarmCompleted(succeeded: true),
                .scheduleAccepted(phrases: ["3", "2", "1"], startHostTime: 100, offsets: [0, 1, 2])
            ]
        )
    }

    func testLifecycleLoggerRecordsRejectedScheduleWithoutFallback() {
        let backend = RecordingCountdownAudioSchedulingBackend(scheduleResult: false)
        let lifecycleLogger = RecordingCountdownAudioLifecycleLogger()
        let scheduler = CountdownAudioScheduler(
            backend: backend,
            lifecycleLogger: lifecycleLogger
        )

        XCTAssertFalse(scheduler.schedule(remainingFrom: "3", startHostTime: 100))
        XCTAssertEqual(
            lifecycleLogger.events,
            [.scheduleRejected(phrases: ["3", "2", "1"], startHostTime: 100)]
        )
    }

    func testPrewarmCompletesOnlyAfterBackendPreparation() {
        let backend = RecordingCountdownAudioSchedulingBackend(
            automaticallyCompletesPrewarm: false
        )
        let scheduler = CountdownAudioScheduler(backend: backend)
        var result: Bool?

        scheduler.prewarm { result = $0 }

        XCTAssertNil(result)
        backend.completePrewarm(succeeded: true)
        XCTAssertEqual(result, true)
    }

    // Catches a regression that schedules only the currently displayed countdown number.
    func testThreeSchedulesEveryCountdownCueAtOneSecondOffsets() {
        let backend = RecordingCountdownAudioSchedulingBackend()
        let scheduler = CountdownAudioScheduler(backend: backend)

        XCTAssertTrue(scheduler.schedule(remainingFrom: "3", startHostTime: 100))
        XCTAssertEqual(backend.schedules.count, 1)
        XCTAssertEqual(backend.schedules[0].schedule.cues.map(\.phrase), ["3", "2", "1"])
        XCTAssertEqual(backend.schedules[0].schedule.cues.map(\.offset), [0, 1, 2])
        XCTAssertEqual(backend.schedules[0].startHostTime, 100)
    }

    // Catches a regression that always restarts a full countdown after a later tick.
    func testTwoSchedulesOnlyTheRemainingCountdownCues() {
        let backend = RecordingCountdownAudioSchedulingBackend()
        let scheduler = CountdownAudioScheduler(backend: backend)

        XCTAssertTrue(scheduler.schedule(remainingFrom: "2", startHostTime: 101))
        XCTAssertEqual(backend.schedules[0].schedule.cues.map(\.phrase), ["2", "1"])
        XCTAssertEqual(backend.schedules[0].schedule.cues.map(\.offset), [0, 1])
    }

    // Catches a regression that queues a second sequence when SwiftUI publishes a later tick.
    func testDuplicateActiveCountdownDoesNotScheduleAnyAdditionalCue() {
        let backend = RecordingCountdownAudioSchedulingBackend()
        let scheduler = CountdownAudioScheduler(backend: backend)

        XCTAssertTrue(scheduler.schedule(remainingFrom: "3", startHostTime: 100))
        XCTAssertFalse(scheduler.schedule(remainingFrom: "2", startHostTime: 101))
        XCTAssertEqual(backend.schedules.count, 1)
        XCTAssertEqual(backend.schedules[0].schedule.cues.map(\.phrase), ["3", "2", "1"])
    }
}

final class CountdownAudioBufferSchedulingBackendTests: XCTestCase {
    func testFractionalBeepsKeepExactOffsetsAndScheduleWithRealBuffers() {
        let playback = RecordingCountdownAudioBufferPlayback()
        let backend = CountdownAudioBufferSchedulingBackend(
            buffersForSchedule: { _ in CountdownBeepAudio.buffers() },
            playback: playback,
            currentHostTime: { 0 },
            bufferKey: CountdownBeepAudio.bufferKey(for:)
        )
        let schedule = CountdownAudioSchedule(remainingFrom: "3")
            .appendingShortIntervals([.init(duration: 2.1, endsWork: true)], startingAt: 3)
            .forBeeps()

        XCTAssertEqual(schedule.cues.map(\.offset), [1, 2, 3, 4.1, 5.1])
        XCTAssertTrue(backend.schedule(schedule, startHostTime: AVAudioTime.hostTime(forSeconds: 100)))
    }

    func testPastAnchorAllowsUpcomingBeep() {
        let playback = RecordingCountdownAudioBufferPlayback()
        let backend = CountdownAudioBufferSchedulingBackend(
            buffersForSchedule: { _ in ["1": [makeCountdownPCMBuffer(duration: 0.15)]] },
            playback: playback,
            currentHostTime: { AVAudioTime.hostTime(forSeconds: 10.5) }
        )

        XCTAssertTrue(
            backend.schedule(
                CountdownAudioSchedule(remainingFrom: "1").forBeeps(),
                startHostTime: AVAudioTime.hostTime(forSeconds: 10)
            )
        )
        XCTAssertTrue(playback.events.contains(.schedule(AVAudioTime.hostTime(forSeconds: 11))))
    }

    func testPrewarmPreparesEngineBeforeAnyBufferIsScheduled() {
        let playback = RecordingCountdownAudioBufferPlayback()
        let backend = CountdownAudioBufferSchedulingBackend(
            buffersForSchedule: { _ in
                [
                    "3": [makeCountdownPCMBuffer(duration: 0.5)],
                    "2": [makeCountdownPCMBuffer(duration: 0.5)],
                    "1": [makeCountdownPCMBuffer(duration: 0.5)]
                ]
            },
            playback: playback,
            currentHostTime: { 0 }
        )

        XCTAssertTrue(backend.prewarm(CountdownAudioSchedule(remainingFrom: "3")))
        XCTAssertEqual(playback.events, [.prepare])

        XCTAssertTrue(
            backend.schedule(
                CountdownAudioSchedule(remainingFrom: "3"),
                startHostTime: AVAudioTime.hostTime(forSeconds: 100)
            )
        )
        XCTAssertEqual(playback.prepareCallCount, 1)
        XCTAssertEqual(playback.events.first, .prepare)
        XCTAssertEqual(playback.events.filter { $0 == .start }.count, 1)
    }

    // Catches cue offsets being converted from seconds with the wrong host-time scale.
    func testCueOffsetsConvertToExactHostTimesAndAllScheduleBeforePlay() {
        let playback = RecordingCountdownAudioBufferPlayback()
        let startHostTime = AVAudioTime.hostTime(forSeconds: 100)
        let backend = CountdownAudioBufferSchedulingBackend(
            buffersForSchedule: { _ in
                [
                    "3": [makeCountdownPCMBuffer(duration: 0.5)],
                    "2": [makeCountdownPCMBuffer(duration: 0.5)],
                    "1": [makeCountdownPCMBuffer(duration: 0.5)]
                ]
            },
            playback: playback,
            currentHostTime: { 0 }
        )

        XCTAssertTrue(
            backend.schedule(
                CountdownAudioSchedule(remainingFrom: "3"),
                startHostTime: startHostTime
            )
        )

        let oneSecond = AVAudioTime.hostTime(forSeconds: 1)
        XCTAssertEqual(
            playback.scheduledHostTimes,
            [startHostTime, startHostTime + oneSecond, startHostTime + (2 * oneSecond)]
        )
        let expectedEvents: [RecordingCountdownAudioBufferPlayback.Event] = [
            .prepare,
            .start,
            .schedule(startHostTime),
            .schedule(startHostTime + oneSecond),
            .schedule(startHostTime + (2 * oneSecond)),
            .play
        ]
        XCTAssertEqual(playback.events, expectedEvents)
    }

    // Catches callback chunks within one cue being scheduled at the same time.
    func testMultipleCueBuffersUseAccumulatedSampleDurationHostOffsets() {
        let playback = RecordingCountdownAudioBufferPlayback()
        let startHostTime = AVAudioTime.hostTime(forSeconds: 100)
        let backend = CountdownAudioBufferSchedulingBackend(
            buffersForSchedule: { _ in
                [
                    "1": [
                        makeCountdownPCMBuffer(duration: 0.25),
                        makeCountdownPCMBuffer(duration: 0.5)
                    ]
                ]
            },
            playback: playback,
            currentHostTime: { 0 }
        )

        XCTAssertTrue(
            backend.schedule(
                CountdownAudioSchedule(remainingFrom: "1"),
                startHostTime: startHostTime
            )
        )

        XCTAssertEqual(
            playback.scheduledHostTimes,
            [startHostTime, startHostTime + AVAudioTime.hostTime(forSeconds: 0.25)]
        )
    }

    // Catches a deadline crossing after buffers are queued but before playback starts.
    func testDeadlineCrossingImmediatelyBeforePlayClearsScheduledBuffers() {
        let playback = RecordingCountdownAudioBufferPlayback()
        let startHostTime = AVAudioTime.hostTime(forSeconds: 100)
        var observedHostTimes = [
            startHostTime - 3,
            startHostTime - 2,
            startHostTime
        ]
        let backend = CountdownAudioBufferSchedulingBackend(
            buffersForSchedule: { _ in ["1": [makeCountdownPCMBuffer(duration: 0.5)]] },
            playback: playback,
            currentHostTime: { observedHostTimes.removeFirst() }
        )

        XCTAssertFalse(
            backend.schedule(CountdownAudioSchedule(remainingFrom: "1"), startHostTime: startHostTime)
        )
        XCTAssertEqual(playback.scheduledBufferCountBeforeLastStop, 1)
        XCTAssertEqual(playback.scheduledBufferCount, 0)
        XCTAssertEqual(playback.playCallCount, 0)
        XCTAssertEqual(playback.stopCallCount, 1)
    }

    // Catches a rendered number that fills its slot and can delay or collide with the next cue.
    func testCueThatDoesNotFitStrictlyWithinOneSecondRejectsAllPlayback() {
        let playback = RecordingCountdownAudioBufferPlayback()
        let backend = CountdownAudioBufferSchedulingBackend(
            buffersForSchedule: { _ in
                [
                    "3": [makeCountdownPCMBuffer(duration: 1.0)],
                    "2": [makeCountdownPCMBuffer(duration: 0.5)],
                    "1": [makeCountdownPCMBuffer(duration: 0.5)]
                ]
            },
            playback: playback,
            currentHostTime: { 0 }
        )

        XCTAssertFalse(
            backend.schedule(
                CountdownAudioSchedule(remainingFrom: "3"),
                startHostTime: AVAudioTime.hostTime(forSeconds: 100)
            )
        )
        XCTAssertEqual(playback.prepareCallCount, 0)
        XCTAssertEqual(playback.scheduledBufferCount, 0)
        XCTAssertEqual(playback.playCallCount, 0)
    }

    // Catches a fractional short segment placing its second number before the
    // first number's rendered audio has finished.
    func testFractionalShortSegmentRejectsCueThatExceedsItsNextCueSlot() {
        let playback = RecordingCountdownAudioBufferPlayback()
        let backend = CountdownAudioBufferSchedulingBackend(
            buffersForSchedule: { _ in
                [
                    "3": [makeCountdownPCMBuffer(duration: 0.5)],
                    "2": [makeCountdownPCMBuffer(duration: 0.5)],
                    "1": [makeCountdownPCMBuffer(duration: 0.5)]
                ]
            },
            playback: playback,
            currentHostTime: { 0 }
        )
        let schedule = CountdownAudioSchedule(remainingFrom: "3")
            .appendingShortIntervals([.init(duration: 1.2, endsWork: false)], startingAt: 3)

        XCTAssertFalse(
            backend.schedule(
                schedule,
                startHostTime: AVAudioTime.hostTime(forSeconds: 100)
            )
        )
        XCTAssertEqual(playback.prepareCallCount, 0)
        XCTAssertEqual(playback.scheduledBufferCount, 0)
        XCTAssertEqual(playback.playCallCount, 0)
    }

    // Catches the final cue using a one-second fallback deadline instead of
    // the actual end of a fractional short segment.
    func testFinalCueMustFitWithinFractionalShortSegmentEnd() {
        let playback = RecordingCountdownAudioBufferPlayback()
        let backend = CountdownAudioBufferSchedulingBackend(
            buffersForSchedule: { _ in
                [
                    "3": [makeCountdownPCMBuffer(duration: 0.5)],
                    "2": [makeCountdownPCMBuffer(duration: 0.5)],
                    "1": [makeCountdownPCMBuffer(duration: 0.5)]
                ]
            },
            playback: playback,
            currentHostTime: { 0 }
        )
        let schedule = CountdownAudioSchedule(remainingFrom: "3")
            .appendingShortIntervals([.init(duration: 0.2, endsWork: false)], startingAt: 3)

        XCTAssertFalse(
            backend.schedule(
                schedule,
                startHostTime: AVAudioTime.hostTime(forSeconds: 100)
            )
        )
        XCTAssertEqual(playback.prepareCallCount, 0)
        XCTAssertEqual(playback.scheduledBufferCount, 0)
        XCTAssertEqual(playback.playCallCount, 0)
    }

    // Catches stop leaving pre-scheduled buffers owned by the player node.
    func testStopClearsScheduledPlayback() {
        let playback = RecordingCountdownAudioBufferPlayback()
        let backend = CountdownAudioBufferSchedulingBackend(
            buffersForSchedule: { _ in ["1": [makeCountdownPCMBuffer(duration: 0.5)]] },
            playback: playback,
            currentHostTime: { 0 }
        )

        XCTAssertTrue(
            backend.schedule(
                CountdownAudioSchedule(remainingFrom: "1"),
                startHostTime: AVAudioTime.hostTime(forSeconds: 100)
            )
        )
        XCTAssertEqual(playback.scheduledBufferCount, 1)

        backend.stop()

        XCTAssertEqual(playback.scheduledBufferCount, 0)
        XCTAssertEqual(playback.stopCallCount, 1)
    }
}

final class CountdownBeepAudioTests: XCTestCase {
    func testCloseBoundaryTonesCoalesceToLaterPhaseEnd() {
        let schedule = CountdownAudioSchedule(remainingFrom: "3")
            .appendingShortIntervals([.init(duration: 0.1, endsWork: true)], startingAt: 3)
            .forBeeps()

        XCTAssertEqual(schedule.cues.map(\.phrase), ["3", "2", "1"])
        XCTAssertEqual(schedule.cues.last?.endsWork, true)
        XCTAssertEqual(schedule.cues.map(\.offset), [1, 2, 3.1])
    }

    func testMatchingTicksAndDistinctFinalBeeps() throws {
        let buffers = try XCTUnwrap(CountdownBeepAudio.buffers())
        let ready = CountdownAudioSchedule(remainingFrom: "3")
        let finish = CountdownAudioSchedule(remainingFrom: "3", endsWork: true)

        XCTAssertEqual(ready.cues.prefix(2), finish.cues.prefix(2))
        XCTAssertNotEqual(ready.cues.last, finish.cues.last)
        let earlyTick = try XCTUnwrap(buffers["3"]?.first)
        XCTAssertTrue(earlyTick === buffers["2"]?.first)

        let cues = ready.cues + finish.cues.suffix(1)
        let durationsAndPitches = try cues.map { cue in
            let key = CountdownBeepAudio.bufferKey(for: cue)
            let buffer = try XCTUnwrap(buffers[key]?.first)
            let channel = try XCTUnwrap(buffer.floatChannelData)
            let samples = UnsafeBufferPointer(start: channel.pointee, count: Int(buffer.frameLength))
            let duration = Double(samples.count) / buffer.format.sampleRate
            let peak = samples.map(abs).max() ?? 0
            XCTAssertGreaterThan(peak, 0.1)
            XCTAssertLessThan(peak, 0.25)
            XCTAssertLessThan(samples.prefix(32).map(abs).max() ?? 1, 0.02)
            XCTAssertLessThan(samples.suffix(32).map(abs).max() ?? 1, 0.02)

            let cycles = zip(samples, samples.dropFirst()).filter { $0.0 <= 0 && $0.1 > 0 }.count
            return (duration, Double(cycles) / duration)
        }
        for ((duration, pitch), (expectedDuration, expectedPitch)) in zip(
            durationsAndPitches, [(0.070, 880.0), (0.070, 880.0), (0.150, 1175.0), (0.150, 660.0)]
        ) {
            XCTAssertEqual(duration, expectedDuration, accuracy: 0.001)
            XCTAssertEqual(pitch, expectedPitch, accuracy: 15)
        }
    }
}

private final class RecordingCountdownAudioBufferPlayback: CountdownAudioBufferPlayback {
    enum Event: Equatable {
        case prepare
        case start
        case schedule(UInt64)
        case play
        case stop
    }

    private(set) var prepareCallCount = 0
    private(set) var scheduledBufferCount = 0
    private(set) var scheduledBufferCountBeforeLastStop = 0
    private(set) var playCallCount = 0
    private(set) var stopCallCount = 0
    private(set) var scheduledHostTimes: [UInt64] = []
    private(set) var events: [Event] = []

    func prepare(format: AVAudioFormat) {
        prepareCallCount += 1
        events.append(.prepare)
    }

    func start() throws {
        events.append(.start)
    }

    func schedule(_ buffer: AVAudioPCMBuffer, atHostTime hostTime: UInt64) {
        scheduledBufferCount += 1
        scheduledHostTimes.append(hostTime)
        events.append(.schedule(hostTime))
    }

    func play() {
        playCallCount += 1
        events.append(.play)
    }

    func stop() {
        stopCallCount += 1
        scheduledBufferCountBeforeLastStop = scheduledBufferCount
        scheduledBufferCount = 0
        scheduledHostTimes.removeAll()
        events.append(.stop)
    }
}

private func makeCountdownPCMBuffer(duration: TimeInterval) -> AVAudioPCMBuffer {
    let sampleRate = 100.0
    let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
    let frameCount = AVAudioFrameCount(duration * sampleRate)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)!
    buffer.frameLength = frameCount
    return buffer
}

private final class RecordingCountdownAudioSchedulingBackend: CountdownAudioSchedulingBackend {
    struct ScheduledSequence {
        let schedule: CountdownAudioSchedule
        let startHostTime: UInt64
    }

    private(set) var schedules: [ScheduledSequence] = []
    private(set) var prewarmCallCount = 0
    private let automaticallyCompletesPrewarm: Bool
    private let scheduleResult: Bool
    private var prewarmCompletion: ((Bool) -> Void)?

    init(
        automaticallyCompletesPrewarm: Bool = true,
        scheduleResult: Bool = true
    ) {
        self.automaticallyCompletesPrewarm = automaticallyCompletesPrewarm
        self.scheduleResult = scheduleResult
    }

    func prewarm(completion: @escaping (Bool) -> Void) {
        prewarmCallCount += 1
        if automaticallyCompletesPrewarm {
            completion(true)
        } else {
            prewarmCompletion = completion
        }
    }

    func completePrewarm(succeeded: Bool) {
        let completion = prewarmCompletion
        prewarmCompletion = nil
        completion?(succeeded)
    }

    func schedule(_ schedule: CountdownAudioSchedule, startHostTime: UInt64) -> Bool {
        guard scheduleResult else { return false }
        schedules.append(ScheduledSequence(schedule: schedule, startHostTime: startHostTime))
        return true
    }

    func stop() {}
}

private final class RecordingCountdownAudioBufferSource: CountdownAudioBufferSource {
    private let result: [String: [AVAudioPCMBuffer]]?
    private(set) var requestedPhraseSets: [Set<String>] = []

    init(result: [String: [AVAudioPCMBuffer]]?) {
        self.result = result
    }

    func buffers(for phrases: Set<String>) -> [String: [AVAudioPCMBuffer]]? {
        requestedPhraseSets.append(phrases)
        return result
    }
}

private final class RecordingAppleCountdownRendererFactory {
    private let backend: RecordingCountdownAudioSchedulingBackend
    private(set) var callCount = 0

    init(backend: RecordingCountdownAudioSchedulingBackend = RecordingCountdownAudioSchedulingBackend()) {
        self.backend = backend
    }

    func makeBackend() -> any CountdownAudioSchedulingBackend {
        callCount += 1
        return backend
    }
}

private final class RecordingCountdownAudioLifecycleLogger: CountdownAudioLifecycleLogging {
    enum Event: Equatable {
        case prewarmCompleted(succeeded: Bool)
        case scheduleAccepted(phrases: [String], startHostTime: UInt64, offsets: [TimeInterval])
        case scheduleRejected(phrases: [String], startHostTime: UInt64)
    }

    private(set) var events: [Event] = []

    func prewarmCompleted(succeeded: Bool) {
        events.append(.prewarmCompleted(succeeded: succeeded))
    }

    func scheduleAccepted(_ schedule: CountdownAudioSchedule, startHostTime: UInt64) {
        events.append(
            .scheduleAccepted(
                phrases: schedule.cues.map(\.phrase),
                startHostTime: startHostTime,
                offsets: schedule.cues.map(\.offset)
            )
        )
    }

    func scheduleRejected(_ schedule: CountdownAudioSchedule, startHostTime: UInt64) {
        events.append(
            .scheduleRejected(
                phrases: schedule.cues.map(\.phrase),
                startHostTime: startHostTime
            )
        )
    }
}

@MainActor
final class WorkoutSpeechOwnershipTests: XCTestCase {
    func testRepeatedStopPreservesPendingStopOwnershipUntilCallback() {
        var ownership = WorkoutSpeechOwnership()
        let utterance = AVSpeechUtterance(string: "3")

        ownership.begin(utterance)
        ownership.requestStop()
        ownership.requestStop()

        XCTAssertTrue(ownership.ownsPendingStop(utterance))
        ownership.finishPendingStop(utterance)
        XCTAssertFalse(ownership.ownsPendingStop(utterance))
    }

    func testGenerationAndUtteranceIdentityProtectActiveAndPendingStopOwnership() {
        var ownership = WorkoutSpeechOwnership()
        let firstUtterance = AVSpeechUtterance(string: "3")
        let replacementUtterance = AVSpeechUtterance(string: "2")

        ownership.begin(firstUtterance)
        XCTAssertTrue(ownership.ownsActive(firstUtterance))

        ownership.requestStop()
        XCTAssertFalse(ownership.ownsActive(firstUtterance))
        XCTAssertTrue(ownership.ownsPendingStop(firstUtterance))
        ownership.finishPendingStop(firstUtterance)
        XCTAssertFalse(ownership.ownsPendingStop(firstUtterance))

        ownership.begin(replacementUtterance)
        XCTAssertFalse(ownership.ownsPendingStop(firstUtterance))
        XCTAssertTrue(ownership.ownsActive(replacementUtterance))

        ownership.finishActive(firstUtterance)
        XCTAssertTrue(ownership.ownsActive(replacementUtterance))
        ownership.finishActive(replacementUtterance)
        XCTAssertFalse(ownership.ownsActive(replacementUtterance))
    }
}

final class WorkoutAudioSessionConfigurationTests: XCTestCase {
    func testCountdownPreparationMixesWithoutDuckingOrInterruptingOtherAudio() {
        let configuration = WorkoutAudioSessionConfiguration.countdownPreparation

        XCTAssertEqual(configuration.category, .playback)
        XCTAssertEqual(configuration.mode, .default)
        XCTAssertEqual(configuration.options, [.mixWithOthers])
    }

    // Catches a spoken-audio session mode that interrupts background playback instead of ducking it.
    func testCountdownCuesUsePlaybackDefaultModeAndDuckOtherAudio() {
        let configuration = WorkoutAudioSessionConfiguration.countdownCues

        XCTAssertEqual(configuration.category, .playback)
        XCTAssertEqual(configuration.mode, .default)
        XCTAssertTrue(configuration.options.contains(.mixWithOthers))
        XCTAssertTrue(configuration.options.contains(.duckOthers))
        XCTAssertFalse(configuration.options.contains(.interruptSpokenAudioAndMixWithOthers))
    }
}

@MainActor
final class WorkoutAudioCoachTests: XCTestCase {
    func testBeepsQueueOneNewPhaseDuringTailAndStartAtOriginalAnchor() throws {
        let scheduler = RecordingCountdownAudioScheduler()
        let completion = RecordingWorkoutCountdownCompletionScheduler()
        let coach = WorkoutAudioCoach(
            synthesizer: RecordingWorkoutSpeechSynthesizer(),
            audioSession: RecordingWorkoutAudioSession(),
            countdownSound: .beeps,
            countdownSchedulerFactory: { _ in scheduler },
            countdownCompletionScheduler: completion
        )
        coach.prepareCountdownAudio()

        XCTAssertTrue(coach.startCountdown(remainingFrom: "3", startUptime: 100))
        XCTAssertTrue(coach.startCountdown(remainingFrom: "3", startUptime: 103.1))
        XCTAssertFalse(coach.startCountdown(remainingFrom: "3", startUptime: 103.1))
        XCTAssertEqual(scheduler.startedSequences, [["3", "2", "1"]])

        completion.complete()

        XCTAssertEqual(scheduler.startedSequences, [["3", "2", "1"], ["3", "2", "1"]])
        XCTAssertEqual(scheduler.startedOffsets, [[1, 2, 3], [1, 2, 3]])
        XCTAssertEqual(try XCTUnwrap(completion.scheduledUptime), 106.3, accuracy: 0.000001)
    }

    func testStopCancelsQueuedBeepPhase() {
        let scheduler = RecordingCountdownAudioScheduler()
        let completion = RecordingWorkoutCountdownCompletionScheduler()
        let coach = WorkoutAudioCoach(
            synthesizer: RecordingWorkoutSpeechSynthesizer(),
            audioSession: RecordingWorkoutAudioSession(),
            countdownSound: .beeps,
            countdownSchedulerFactory: { _ in scheduler },
            countdownCompletionScheduler: completion
        )
        coach.prepareCountdownAudio()
        XCTAssertTrue(coach.startCountdown(remainingFrom: "3", startUptime: 100))
        XCTAssertTrue(coach.startCountdown(remainingFrom: "3", startUptime: 103.1))

        coach.stop()
        completion.complete()

        XCTAssertEqual(scheduler.startedSequences, [["3", "2", "1"]])
        XCTAssertNil(completion.scheduledUptime)
    }

    func testBeepsStartAtSlotEndsAndStopAfterTheLastTone() throws {
        let scheduler = RecordingCountdownAudioScheduler()
        let completion = RecordingWorkoutCountdownCompletionScheduler()
        let coach = WorkoutAudioCoach(
            synthesizer: RecordingWorkoutSpeechSynthesizer(),
            audioSession: RecordingWorkoutAudioSession(),
            countdownSound: .beeps,
            countdownSchedulerFactory: { _ in scheduler },
            countdownCompletionScheduler: completion
        )

        XCTAssertTrue(coach.startCountdown(remainingFrom: "3", startUptime: 100))
        XCTAssertEqual(scheduler.startedOffsets, [[1, 2, 3]])
        XCTAssertGreaterThan(try XCTUnwrap(completion.scheduledUptime), 103.15)
    }

    // Catches constructing the default scheduler and its audio backend before an athlete starts a countdown.
    func testCountdownSchedulerFactoryWaitsForPreparationRequest() {
        var factoryCallCount = 0
        let audioSession = RecordingWorkoutAudioSession()
        let scheduler = RecordingCountdownAudioScheduler()
        let coach = WorkoutAudioCoach(
            synthesizer: RecordingWorkoutSpeechSynthesizer(),
            audioSession: audioSession,
            countdownSchedulerFactory: { _ in
                XCTAssertEqual(audioSession.preparationConfigurationCount, 1)
                XCTAssertEqual(audioSession.configurationCount, 0)
                XCTAssertEqual(audioSession.activationCount, 0)
                factoryCallCount += 1
                return scheduler
            },
            countdownCompletionScheduler: RecordingWorkoutCountdownCompletionScheduler()
        )

        XCTAssertEqual(factoryCallCount, 0)
        XCTAssertEqual(audioSession.preparationConfigurationCount, 0)
        coach.stop()
        XCTAssertEqual(factoryCallCount, 0)
        XCTAssertEqual(coach.countdownPreparationState, .idle)

        coach.prepareCountdownAudio()

        XCTAssertEqual(factoryCallCount, 1)
        XCTAssertEqual(scheduler.prewarmCallCount, 1)
        XCTAssertEqual(audioSession.activationCount, 0)
    }

    func testFailedPreparationConfigurationDoesNotConstructAudioBackendAndCanRetry() {
        var factoryCallCount = 0
        let audioSession = RecordingWorkoutAudioSession(failedPreparationConfigurationAttempts: 1)
        let scheduler = RecordingCountdownAudioScheduler()
        let coach = WorkoutAudioCoach(
            synthesizer: RecordingWorkoutSpeechSynthesizer(),
            audioSession: audioSession,
            countdownSchedulerFactory: { _ in
                factoryCallCount += 1
                return scheduler
            },
            countdownCompletionScheduler: RecordingWorkoutCountdownCompletionScheduler()
        )

        XCTAssertFalse(coach.startCountdown(remainingFrom: "3", startUptime: 100))
        XCTAssertEqual(coach.countdownPreparationState, .failed)
        XCTAssertEqual(factoryCallCount, 0)
        XCTAssertEqual(scheduler.prewarmCallCount, 0)
        XCTAssertEqual(audioSession.activationCount, 0)

        XCTAssertTrue(coach.startCountdown(remainingFrom: "3", startUptime: 200))
        XCTAssertEqual(coach.countdownPreparationState, .ready)
        XCTAssertEqual(factoryCallCount, 1)
        XCTAssertEqual(scheduler.prewarmCallCount, 1)
        XCTAssertEqual(audioSession.preparationConfigurationCount, 2)
        XCTAssertEqual(scheduler.startedSequences, [["3", "2", "1"]])
        XCTAssertEqual(audioSession.activationCount, 1)
    }

    func testCountdownPreparationPreservesAnActiveSpokenCueSession() {
        let audioSession = RecordingWorkoutAudioSession()
        let coach = WorkoutAudioCoach(
            synthesizer: RecordingWorkoutSpeechSynthesizer(),
            audioSession: audioSession,
            countdownScheduler: RecordingCountdownAudioScheduler()
        )

        coach.speak("Rest")
        coach.prepareCountdownAudio()

        XCTAssertEqual(coach.countdownPreparationState, .ready)
        XCTAssertEqual(audioSession.preparationConfigurationCount, 0)
        XCTAssertEqual(audioSession.configurationCount, 1)
        XCTAssertEqual(audioSession.activationCount, 1)
    }

    // Catches app launch prewarming the countdown engine before an athlete requests it.
    func testCountdownAudioPreparationRemainsIdleUntilRequested() async {
        let scheduler = RecordingCountdownAudioScheduler(automaticallyCompletesPrewarm: false)
        let coach = WorkoutAudioCoach(
            synthesizer: RecordingWorkoutSpeechSynthesizer(),
            audioSession: RecordingWorkoutAudioSession(),
            countdownScheduler: scheduler
        )

        XCTAssertEqual(coach.countdownPreparationState, .idle)
        XCTAssertEqual(scheduler.prewarmCallCount, 0)

        coach.prepareCountdownAudio()

        XCTAssertEqual(coach.countdownPreparationState, .preparing)
        XCTAssertEqual(scheduler.prewarmCallCount, 1)
        scheduler.completePrewarm(succeeded: true)
        await Task.yield()
        XCTAssertEqual(coach.countdownPreparationState, .ready)
    }

    // Catches a cancelled prewarm completion changing the state of a later preparation.
    func testStalePrewarmCompletionCannotChangeLaterPreparation() async {
        let scheduler = RecordingCountdownAudioScheduler(automaticallyCompletesPrewarm: false)
        let coach = WorkoutAudioCoach(
            synthesizer: RecordingWorkoutSpeechSynthesizer(),
            audioSession: RecordingWorkoutAudioSession(),
            countdownScheduler: scheduler
        )

        coach.prepareCountdownAudio()
        coach.stop()
        coach.prepareCountdownAudio()

        XCTAssertEqual(coach.countdownPreparationState, .preparing)
        XCTAssertEqual(scheduler.prewarmCallCount, 2)

        scheduler.completePrewarm(at: 0, succeeded: false)
        await Task.yield()

        XCTAssertEqual(coach.countdownPreparationState, .preparing)

        scheduler.completePrewarm(at: 0, succeeded: true)
        await Task.yield()

        XCTAssertEqual(coach.countdownPreparationState, .ready)
    }

    // Catches a later countdown request leaving a failed prewarm permanently unavailable.
    func testFailedPrewarmRetriesWhenCountdownIsRequestedAgain() async {
        let scheduler = RecordingCountdownAudioScheduler(automaticallyCompletesPrewarm: false)
        let coach = WorkoutAudioCoach(
            synthesizer: RecordingWorkoutSpeechSynthesizer(),
            audioSession: RecordingWorkoutAudioSession(),
            countdownScheduler: scheduler
        )

        coach.prepareCountdownAudio()
        scheduler.completePrewarm(succeeded: false)
        await Task.yield()

        XCTAssertEqual(coach.countdownPreparationState, .failed)
        XCTAssertTrue(
            WorkoutSessionPolicy.shouldPrepareCountdownAudio(
                preparationState: coach.countdownPreparationState
            )
        )

        coach.prepareCountdownAudio()

        XCTAssertEqual(coach.countdownPreparationState, .preparing)
        XCTAssertEqual(scheduler.prewarmCallCount, 2)
    }

    // Catches completion restarting the countdown engine after its scheduled playback ends.
    func testCountdownCompletionReturnsPreparationToIdleWithoutPrewarming() async {
        let scheduler = RecordingCountdownAudioScheduler(automaticallyCompletesPrewarm: false)
        let completionScheduler = RecordingWorkoutCountdownCompletionScheduler()
        let coach = WorkoutAudioCoach(
            synthesizer: RecordingWorkoutSpeechSynthesizer(),
            audioSession: RecordingWorkoutAudioSession(),
            countdownScheduler: scheduler,
            countdownCompletionScheduler: completionScheduler
        )
        coach.prepareCountdownAudio()
        scheduler.completePrewarm(succeeded: true)
        await Task.yield()

        XCTAssertTrue(coach.startCountdown(remainingFrom: "3", startUptime: 100))
        completionScheduler.complete()

        XCTAssertEqual(coach.countdownPreparationState, .idle)
        XCTAssertEqual(scheduler.prewarmCallCount, 1)
    }

    // Catches later fixed-interval countdowns being dropped after the prior sequence returns to idle.
    func testIdleCountdownRequestPrewarmsBeforeSchedulingAndActivatingAudioSession() async {
        let audioSession = RecordingWorkoutAudioSession()
        let scheduler = RecordingCountdownAudioScheduler(automaticallyCompletesPrewarm: false)
        let completionScheduler = RecordingWorkoutCountdownCompletionScheduler()
        let coach = WorkoutAudioCoach(
            synthesizer: RecordingWorkoutSpeechSynthesizer(),
            audioSession: audioSession,
            countdownScheduler: scheduler,
            countdownCompletionScheduler: completionScheduler
        )

        XCTAssertTrue(coach.startCountdown(remainingFrom: "3", startUptime: 100))
        XCTAssertEqual(coach.countdownPreparationState, .preparing)
        XCTAssertEqual(scheduler.prewarmCallCount, 1)
        XCTAssertTrue(scheduler.startedSequences.isEmpty)
        XCTAssertEqual(audioSession.configurationCount, 0)
        XCTAssertEqual(audioSession.activationCount, 0)

        scheduler.completePrewarm(succeeded: true)
        await Task.yield()

        XCTAssertEqual(coach.countdownPreparationState, .ready)
        XCTAssertEqual(scheduler.startedSequences, [["3", "2", "1"]])
        XCTAssertEqual(scheduler.startedOffsets, [[0, 1, 2]])
        XCTAssertEqual(completionScheduler.scheduledUptime, 103)
        XCTAssertEqual(audioSession.configurationCount, 1)
        XCTAssertEqual(audioSession.activationCount, 1)
    }

    // Catches a synchronous prewarm failure being reported as an accepted deferred countdown.
    func testSynchronousDeferredCountdownPrewarmFailureReturnsFalseAndClearsRequest() {
        let audioSession = RecordingWorkoutAudioSession()
        let scheduler = RecordingCountdownAudioScheduler(prewarmResult: false)
        let coach = WorkoutAudioCoach(
            synthesizer: RecordingWorkoutSpeechSynthesizer(),
            audioSession: audioSession,
            countdownScheduler: scheduler
        )

        XCTAssertFalse(coach.startCountdown(remainingFrom: "3", startUptime: 100))
        XCTAssertEqual(coach.countdownPreparationState, .failed)
        XCTAssertEqual(scheduler.prewarmCallCount, 1)
        XCTAssertTrue(scheduler.startedSequences.isEmpty)
        XCTAssertEqual(audioSession.configurationCount, 0)
        XCTAssertEqual(audioSession.activationCount, 0)

        XCTAssertFalse(coach.startCountdown(remainingFrom: "3", startUptime: 200))
        XCTAssertEqual(scheduler.prewarmCallCount, 2)
    }

    // Catches a synchronous deferred schedule rejection being reported as an accepted countdown.
    func testSynchronousDeferredCountdownScheduleRejectionReturnsFalseAndReleasesAudioSession() {
        let audioSession = RecordingWorkoutAudioSession()
        let scheduler = RecordingCountdownAudioScheduler(scheduleResult: false)
        let coach = WorkoutAudioCoach(
            synthesizer: RecordingWorkoutSpeechSynthesizer(),
            audioSession: audioSession,
            countdownScheduler: scheduler
        )

        XCTAssertFalse(coach.startCountdown(remainingFrom: "3", startUptime: 100))
        XCTAssertEqual(coach.countdownPreparationState, .ready)
        XCTAssertEqual(scheduler.prewarmCallCount, 1)
        XCTAssertTrue(scheduler.startedSequences.isEmpty)
        XCTAssertEqual(audioSession.configurationCount, 1)
        XCTAssertEqual(audioSession.activationCount, 1)
        XCTAssertEqual(audioSession.deactivationCount, 1)
    }

    // Catches a cancelled deferred countdown scheduling itself when prewarming finishes later.
    func testStopBeforeDeferredCountdownPrewarmCompletesPreventsSchedulingAndActivation() async {
        let audioSession = RecordingWorkoutAudioSession()
        let scheduler = RecordingCountdownAudioScheduler(automaticallyCompletesPrewarm: false)
        let coach = WorkoutAudioCoach(
            synthesizer: RecordingWorkoutSpeechSynthesizer(),
            audioSession: audioSession,
            countdownScheduler: scheduler
        )

        XCTAssertTrue(coach.startCountdown(remainingFrom: "3", startUptime: 100))
        XCTAssertEqual(scheduler.prewarmCallCount, 1)

        coach.stop()
        scheduler.completePrewarm(succeeded: true)
        await Task.yield()

        XCTAssertEqual(coach.countdownPreparationState, .idle)
        XCTAssertTrue(scheduler.startedSequences.isEmpty)
        XCTAssertEqual(audioSession.configurationCount, 0)
        XCTAssertEqual(audioSession.activationCount, 0)
    }

    // Catches a spoken cue allowing a stale deferred countdown to schedule after it takes over audio.
    func testSpeakingBeforeDeferredCountdownPrewarmCompletesPreventsCountdownScheduling() async {
        let audioSession = RecordingWorkoutAudioSession()
        let scheduler = RecordingCountdownAudioScheduler(automaticallyCompletesPrewarm: false)
        let coach = WorkoutAudioCoach(
            synthesizer: RecordingWorkoutSpeechSynthesizer(),
            audioSession: audioSession,
            countdownScheduler: scheduler
        )

        XCTAssertTrue(coach.startCountdown(remainingFrom: "3", startUptime: 100))
        XCTAssertEqual(scheduler.prewarmCallCount, 1)

        coach.speak("Pause")
        XCTAssertEqual(audioSession.activationCount, 1)
        scheduler.completePrewarm(succeeded: true)
        await Task.yield()

        XCTAssertTrue(scheduler.startedSequences.isEmpty)
        XCTAssertEqual(audioSession.activationCount, 1)
    }

    // Catches a regression that lets later SwiftUI countdown ticks enqueue another sequence.
    func testCountdownStartsOnePreScheduledSequenceAndIgnoresLaterTicks() {
        let audioSession = RecordingWorkoutAudioSession()
        let synthesizer = RecordingWorkoutSpeechSynthesizer()
        let scheduler = RecordingCountdownAudioScheduler()
        let coach = WorkoutAudioCoach(
            synthesizer: synthesizer,
            audioSession: audioSession,
            countdownScheduler: scheduler
        )
        coach.prepareCountdownAudio()

        XCTAssertTrue(coach.startCountdown(remainingFrom: "3", startUptime: 100))
        XCTAssertFalse(coach.startCountdown(remainingFrom: "2", startUptime: 101))

        XCTAssertEqual(scheduler.startedSequences, [["3", "2", "1"]])
    }

    // Catches a regression that sends scheduler-owned numeric cues to live speech synthesis.
    func testScheduledCountdownDoesNotSpeakAnyNumberLive() {
        let audioSession = RecordingWorkoutAudioSession()
        let synthesizer = RecordingWorkoutSpeechSynthesizer()
        let scheduler = RecordingCountdownAudioScheduler()
        let coach = WorkoutAudioCoach(
            synthesizer: synthesizer,
            audioSession: audioSession,
            countdownScheduler: scheduler
        )
        coach.prepareCountdownAudio()

        coach.startCountdown(remainingFrom: "3", startUptime: 100)
        coach.startCountdown(remainingFrom: "2", startUptime: 101)
        coach.startCountdown(remainingFrom: "1", startUptime: 102)

        XCTAssertTrue(synthesizer.utterances.isEmpty)
        XCTAssertEqual(scheduler.startedSequences, [["3", "2", "1"]])
    }

    // Catches a regression that restores other-app audio before scheduled buffers are cancelled.
    func testStopCancelsCountdownBeforeDeactivatingAudioSession() {
        var events: [String] = []
        let audioSession = RecordingWorkoutAudioSession()
        audioSession.onSuccessfulNotificationAwareDeactivation = {
            events.append("session.deactivate")
        }
        let synthesizer = RecordingWorkoutSpeechSynthesizer()
        let scheduler = RecordingCountdownAudioScheduler(onStop: {
            events.append("countdown.stop")
        })
        let coach = WorkoutAudioCoach(
            synthesizer: synthesizer,
            audioSession: audioSession,
            countdownScheduler: scheduler
        )
        coach.prepareCountdownAudio()

        XCTAssertTrue(coach.startCountdown(remainingFrom: "3", startUptime: 100))
        coach.stop()

        XCTAssertEqual(events, ["countdown.stop", "session.deactivate"])
        XCTAssertEqual(coach.countdownPreparationState, .idle)
        XCTAssertEqual(scheduler.prewarmCallCount, 1)
    }

    // Catches cancellation rebuilding a countdown backend while spoken cues take over.
    func testSpeakingCancelsCountdownAndReturnsPreparationToIdleWithoutPrewarming() async {
        let scheduler = RecordingCountdownAudioScheduler(automaticallyCompletesPrewarm: false)
        let coach = WorkoutAudioCoach(
            synthesizer: RecordingWorkoutSpeechSynthesizer(),
            audioSession: RecordingWorkoutAudioSession(),
            countdownScheduler: scheduler
        )
        coach.prepareCountdownAudio()
        scheduler.completePrewarm(succeeded: true)
        await Task.yield()
        XCTAssertTrue(coach.startCountdown(remainingFrom: "3", startUptime: 100))

        coach.speak("Pause")

        XCTAssertEqual(coach.countdownPreparationState, .idle)
        XCTAssertEqual(scheduler.prewarmCallCount, 1)
    }

    // Catches countdown ownership surviving after its final one-second slot.
    func testScheduledCountdownCompletionStopsPlaybackBeforeDeactivatingAudioSession() {
        var events: [String] = []
        let audioSession = RecordingWorkoutAudioSession()
        audioSession.onSuccessfulNotificationAwareDeactivation = {
            events.append("session.deactivate")
        }
        let synthesizer = RecordingWorkoutSpeechSynthesizer()
        let scheduler = RecordingCountdownAudioScheduler(onStop: {
            events.append("countdown.stop")
        })
        let completionScheduler = RecordingWorkoutCountdownCompletionScheduler()
        let coach = WorkoutAudioCoach(
            synthesizer: synthesizer,
            audioSession: audioSession,
            countdownScheduler: scheduler,
            countdownCompletionScheduler: completionScheduler
        )
        coach.prepareCountdownAudio()

        XCTAssertTrue(coach.startCountdown(remainingFrom: "3", startUptime: 100))
        XCTAssertEqual(completionScheduler.scheduledUptime, 103)

        completionScheduler.complete()

        XCTAssertEqual(events, ["countdown.stop", "session.deactivate"])

        coach.prepareCountdownAudio()
        XCTAssertTrue(coach.startCountdown(remainingFrom: "3", startUptime: 200))
        XCTAssertEqual(scheduler.startedSequences, [["3", "2", "1"], ["3", "2", "1"]])
    }

    // Catches a bounded retry budget leaving other-app audio ducked indefinitely.
    func testCountdownCompletionRetriesDeactivationUntilItNotifiesOtherApps() async {
        let audioSession = RecordingWorkoutAudioSession(failedDeactivationAttempts: 4)
        let deactivated = expectation(description: "notification-aware deactivation")
        audioSession.onSuccessfulNotificationAwareDeactivation = {
            deactivated.fulfill()
        }
        let completionScheduler = RecordingWorkoutCountdownCompletionScheduler()
        let coach = WorkoutAudioCoach(
            synthesizer: RecordingWorkoutSpeechSynthesizer(),
            audioSession: audioSession,
            countdownScheduler: RecordingCountdownAudioScheduler(),
            countdownCompletionScheduler: completionScheduler,
            sleep: { _ in }
        )
        coach.prepareCountdownAudio()

        XCTAssertTrue(coach.startCountdown(remainingFrom: "3", startUptime: 100))
        completionScheduler.complete()

        await fulfillment(of: [deactivated], timeout: 5)
        XCTAssertEqual(audioSession.deactivationAttemptCount, 5)
        XCTAssertEqual(audioSession.deactivationCount, 1)
        XCTAssertTrue(audioSession.didDeactivateWithNotification)
    }

    // Catches a rejected late schedule falling back to queued live speech.
    func testRejectedCountdownScheduleStaysSilentAndReleasesAudioSession() {
        let audioSession = RecordingWorkoutAudioSession()
        let synthesizer = RecordingWorkoutSpeechSynthesizer()
        let scheduler = RecordingCountdownAudioScheduler(scheduleResult: false)
        let coach = WorkoutAudioCoach(
            synthesizer: synthesizer,
            audioSession: audioSession,
            countdownScheduler: scheduler
        )
        coach.prepareCountdownAudio()

        XCTAssertFalse(coach.startCountdown(remainingFrom: "3", startUptime: 100))
        XCTAssertTrue(synthesizer.utterances.isEmpty)
        XCTAssertEqual(audioSession.deactivationCount, 1)
    }

    func testSpeakDoesNotCallStopBeforeEachCue() {
        let audioSession = RecordingWorkoutAudioSession()
        let synthesizer = RecordingWorkoutSpeechSynthesizer()
        let coach = WorkoutAudioCoach(
            synthesizer: synthesizer,
            audioSession: audioSession
        )

        coach.speak("3")
        coach.speak("2")

        XCTAssertEqual(
            synthesizer.stopCallCount,
            0,
            "WorkoutAudioCoach should not stop the synthesizer before each successive cue."
        )
        XCTAssertEqual(synthesizer.utterances.count, 2)
        XCTAssertEqual(synthesizer.utterances.map(\.speechString), ["3", "2"])
    }

    func testStopStillStopsSynthesizerImmediately() {
        let audioSession = RecordingWorkoutAudioSession()
        let synthesizer = RecordingWorkoutSpeechSynthesizer()
        let coach = WorkoutAudioCoach(
            synthesizer: synthesizer,
            audioSession: audioSession
        )

        coach.stop()

        XCTAssertEqual(
            synthesizer.stopCallCount,
            1,
            "WorkoutAudioCoach.stop() must still stop speech immediately."
        )
    }

    func testStopWaitsForSpeechCancellationBeforeDeactivatingAudioSession() async {
        let audioSession = RecordingWorkoutAudioSession()
        let synthesizer = RecordingWorkoutSpeechSynthesizer()
        let coach = WorkoutAudioCoach(
            synthesizer: synthesizer,
            audioSession: audioSession
        )

        coach.speak("3")
        coach.stop()

        XCTAssertEqual(audioSession.activationCount, 1)
        XCTAssertEqual(audioSession.deactivationCount, 0)

        synthesizer.isSpeaking = false
        synthesizer.sendCancellation()
        await Task.yield()

        XCTAssertEqual(audioSession.deactivationCount, 1)
        XCTAssertTrue(audioSession.didDeactivateWithNotification)
    }

    func testReplacementCueKeepsAudioSessionActiveUntilReplacementFinishes() async {
        let audioSession = RecordingWorkoutAudioSession()
        let synthesizer = RecordingWorkoutSpeechSynthesizer()
        let coach = WorkoutAudioCoach(
            synthesizer: synthesizer,
            audioSession: audioSession
        )
        coach.speak("3")
        coach.speak("2")

        synthesizer.sendCancellation(of: synthesizer.utterances[0])
        await Task.yield()

        XCTAssertEqual(audioSession.activationCount, 1)
        XCTAssertEqual(audioSession.deactivationCount, 0)

        synthesizer.isSpeaking = false
        synthesizer.sendFinish(of: synthesizer.utterances[1])
        await Task.yield()

        XCTAssertEqual(audioSession.deactivationCount, 1)
        XCTAssertTrue(audioSession.didDeactivateWithNotification)

        coach.stop()

        XCTAssertEqual(audioSession.deactivationCount, 1)
        XCTAssertTrue(audioSession.didDeactivateWithNotification)
    }

    func testStaleCallbackFromReplacedCueDoesNotAffectReplacement() async {
        let audioSession = RecordingWorkoutAudioSession()
        let synthesizer = RecordingWorkoutSpeechSynthesizer()
        let coach = WorkoutAudioCoach(
            synthesizer: synthesizer,
            audioSession: audioSession
        )

        coach.speak("3")
        let replacedUtterance = synthesizer.utterances[0]
        coach.speak("2")
        let replacementUtterance = synthesizer.utterances[1]
        synthesizer.sendStart(of: replacementUtterance)

        synthesizer.sendCancellation(of: replacedUtterance)
        await Task.yield()

        XCTAssertTrue(coach.isSpeaking)
        XCTAssertEqual(audioSession.deactivationCount, 0)

        synthesizer.isSpeaking = false
        synthesizer.sendFinish(of: replacementUtterance)
        await Task.yield()

        XCTAssertFalse(coach.isSpeaking)
        XCTAssertEqual(audioSession.deactivationCount, 1)
    }

    func testCueCompletionImmediatelyDeactivatesAudioSessionAndNotifiesOtherApps() async {
        let audioSession = RecordingWorkoutAudioSession()
        let synthesizer = RecordingWorkoutSpeechSynthesizer()
        let coach = WorkoutAudioCoach(
            synthesizer: synthesizer,
            audioSession: audioSession
        )
        coach.speak("3")
        synthesizer.isSpeaking = false
        synthesizer.sendFinish(of: synthesizer.utterances[0])
        await Task.yield()

        XCTAssertEqual(audioSession.deactivationCount, 1)
        XCTAssertTrue(audioSession.didDeactivateWithNotification)
    }

    func testStopOwnsCancellationAndIgnoresLaterCallbacks() async {
        let audioSession = RecordingWorkoutAudioSession()
        let synthesizer = RecordingWorkoutSpeechSynthesizer()
        let coach = WorkoutAudioCoach(
            synthesizer: synthesizer,
            audioSession: audioSession
        )

        coach.speak("3")
        let stoppedUtterance = synthesizer.utterances[0]
        coach.stop()

        XCTAssertEqual(audioSession.deactivationCount, 0)

        synthesizer.isSpeaking = false
        synthesizer.sendCancellation(of: stoppedUtterance)
        await Task.yield()

        XCTAssertEqual(audioSession.deactivationCount, 1)
        XCTAssertFalse(coach.isSpeaking)

        synthesizer.sendFinish(of: stoppedUtterance)
        await Task.yield()

        XCTAssertEqual(audioSession.deactivationCount, 1)
    }

    func testNewCueAfterStopStartsFreshAudioSessionGeneration() async {
        let audioSession = RecordingWorkoutAudioSession()
        let synthesizer = RecordingWorkoutSpeechSynthesizer()
        let coach = WorkoutAudioCoach(
            synthesizer: synthesizer,
            audioSession: audioSession
        )

        coach.speak("3")
        let stoppedUtterance = synthesizer.utterances[0]
        coach.stop()

        coach.speak("2")
        let newUtterance = synthesizer.utterances[1]
        synthesizer.sendStart(of: newUtterance)
        synthesizer.sendCancellation(of: stoppedUtterance)
        await Task.yield()

        XCTAssertEqual(audioSession.activationCount, 1)
        XCTAssertEqual(audioSession.deactivationCount, 0)
        XCTAssertTrue(coach.isSpeaking)

        synthesizer.isSpeaking = false
        synthesizer.sendFinish(of: newUtterance)
        await Task.yield()
        coach.stop()

        XCTAssertEqual(audioSession.deactivationCount, 1)
    }

    func testDeactivationRetriesAfterTransientFailureOnceSpeechHasFinished() async {
        let audioSession = RecordingWorkoutAudioSession(failedDeactivationAttempts: 1)
        let deactivated = expectation(description: "notification-aware deactivation")
        audioSession.onSuccessfulNotificationAwareDeactivation = {
            deactivated.fulfill()
        }
        let synthesizer = RecordingWorkoutSpeechSynthesizer()
        let coach = WorkoutAudioCoach(
            synthesizer: synthesizer,
            audioSession: audioSession,
            sleep: { _ in }
        )

        coach.speak("3")

        synthesizer.isSpeaking = false
        synthesizer.sendFinish(of: synthesizer.utterances[0])
        coach.stop()
        await fulfillment(of: [deactivated], timeout: 5)

        XCTAssertEqual(audioSession.deactivationAttemptCount, 2)
        XCTAssertEqual(audioSession.deactivationCount, 1)
        XCTAssertTrue(audioSession.didDeactivateWithNotification)
    }

    func testChangingCountdownSoundDropsOldPreparationAndSchedulesBeeps() {
        let voiceScheduler = RecordingCountdownAudioScheduler(automaticallyCompletesPrewarm: false)
        let beepScheduler = RecordingCountdownAudioScheduler(automaticallyCompletesPrewarm: false)
        let coach = WorkoutAudioCoach(
            synthesizer: RecordingWorkoutSpeechSynthesizer(),
            audioSession: RecordingWorkoutAudioSession(),
            countdownSchedulerFactory: { $0 == .beeps ? beepScheduler : voiceScheduler },
            countdownCompletionScheduler: RecordingWorkoutCountdownCompletionScheduler()
        )

        XCTAssertTrue(coach.startCountdown(remainingFrom: "3", startUptime: 100))
        XCTAssertEqual(voiceScheduler.prewarmCallCount, 1)
        coach.setCountdownSound(.beeps)
        XCTAssertEqual(voiceScheduler.stopCallCount, 1)

        XCTAssertTrue(coach.startCountdown(remainingFrom: "3", startUptime: 200))
        XCTAssertEqual(beepScheduler.prewarmCallCount, 1)
        voiceScheduler.completePrewarm(succeeded: true)
        XCTAssertEqual(coach.countdownPreparationState, .preparing)
        XCTAssertTrue(voiceScheduler.startedSequences.isEmpty)
        XCTAssertTrue(beepScheduler.startedSequences.isEmpty)

        beepScheduler.completePrewarm(succeeded: true)
        XCTAssertEqual(beepScheduler.startedSequences, [["3", "2", "1"]])
    }
}

private final class RecordingCountdownAudioScheduler: CountdownAudioScheduling {
    private let backend = RecordingCountdownAudioSchedulingBackend()
    private lazy var scheduler = CountdownAudioScheduler(backend: backend)
    private(set) var stopCallCount = 0
    private let onStop: () -> Void
    private let scheduleResult: Bool
    private let automaticallyCompletesPrewarm: Bool
    private let prewarmResult: Bool
    private var prewarmCompletions: [(Bool) -> Void] = []
    private(set) var prewarmCallCount = 0

    var startedSequences: [[String]] {
        backend.schedules.map { sequence in
            sequence.schedule.cues.map(\.phrase)
        }
    }

    var startedOffsets: [[TimeInterval]] {
        backend.schedules.map { sequence in
            sequence.schedule.cues.map(\.offset)
        }
    }

    init(
        onStop: @escaping () -> Void = {},
        scheduleResult: Bool = true,
        automaticallyCompletesPrewarm: Bool = true,
        prewarmResult: Bool = true
    ) {
        self.onStop = onStop
        self.scheduleResult = scheduleResult
        self.automaticallyCompletesPrewarm = automaticallyCompletesPrewarm
        self.prewarmResult = prewarmResult
    }

    func prewarm(completion: @escaping (Bool) -> Void) {
        prewarmCallCount += 1
        if automaticallyCompletesPrewarm {
            completion(prewarmResult)
        } else {
            prewarmCompletions.append(completion)
        }
    }

    func completePrewarm(succeeded: Bool) {
        completePrewarm(at: 0, succeeded: succeeded)
    }

    func completePrewarm(at index: Int, succeeded: Bool) {
        guard prewarmCompletions.indices.contains(index) else { return }
        let completion = prewarmCompletions.remove(at: index)
        completion(succeeded)
    }

    func schedule(_ schedule: CountdownAudioSchedule, startHostTime: UInt64) -> Bool {
        guard scheduleResult else { return false }
        return scheduler.schedule(schedule, startHostTime: startHostTime)
    }

    func stop() {
        stopCallCount += 1
        scheduler.stop()
        onStop()
    }
}

@MainActor
private final class RecordingWorkoutCountdownCompletionScheduler:
    WorkoutCountdownCompletionScheduling
{
    private(set) var scheduledUptime: TimeInterval?
    private var completion: (() -> Void)?

    func schedule(atUptime uptime: TimeInterval, completion: @escaping () -> Void) {
        scheduledUptime = uptime
        self.completion = completion
    }

    func cancel() {
        scheduledUptime = nil
        completion = nil
    }

    func complete() {
        let completion = completion
        cancel()
        completion?()
    }
}

@MainActor
private final class RecordingWorkoutSpeechSynthesizer: WorkoutSpeechSynthesizing {
    var delegate: AVSpeechSynthesizerDelegate?
    var isSpeaking = false
    private(set) var utterances: [AVSpeechUtterance] = []
    private(set) var stopCallCount = 0

    func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool {
        // Cancellation remains in progress until a test delivers its delegate callback.
        stopCallCount += 1
        return true
    }

    func speak(_ utterance: AVSpeechUtterance) {
        utterances.append(utterance)
        isSpeaking = true
    }

    func sendStart(of utterance: AVSpeechUtterance) {
        delegate?.speechSynthesizer?(
            AVSpeechSynthesizer(),
            didStart: utterance
        )
    }

    func sendCancellation(of utterance: AVSpeechUtterance? = nil) {
        delegate?.speechSynthesizer?(
            AVSpeechSynthesizer(),
            didCancel: utterance ?? utterances[0]
        )
    }

    func sendFinish(of utterance: AVSpeechUtterance) {
        delegate?.speechSynthesizer?(AVSpeechSynthesizer(), didFinish: utterance)
    }
}

@MainActor
private final class RecordingWorkoutAudioSession: WorkoutAudioSessionManaging {
    private(set) var preparationConfigurationCount = 0
    private(set) var configurationCount = 0
    private(set) var activationCount = 0
    private(set) var deactivationAttemptCount = 0
    private(set) var deactivationCount = 0
    private(set) var didDeactivateWithNotification = false
    var onSuccessfulNotificationAwareDeactivation: (() -> Void)?
    private var failedDeactivationAttempts: Int
    private var failedPreparationConfigurationAttempts: Int

    init(failedDeactivationAttempts: Int = 0, failedPreparationConfigurationAttempts: Int = 0) {
        self.failedDeactivationAttempts = failedDeactivationAttempts
        self.failedPreparationConfigurationAttempts = failedPreparationConfigurationAttempts
    }

    func configureForCountdownPreparation() throws {
        preparationConfigurationCount += 1
        guard failedPreparationConfigurationAttempts == 0 else {
            failedPreparationConfigurationAttempts -= 1
            throw RecordingWorkoutAudioSessionError.configurationFailed
        }
    }

    func configureForSpokenCues() throws {
        configurationCount += 1
    }

    func activate() throws {
        activationCount += 1
    }

    func deactivateAndNotifyOthers() throws {
        deactivationAttemptCount += 1
        guard failedDeactivationAttempts == 0 else {
            failedDeactivationAttempts -= 1
            throw RecordingWorkoutAudioSessionError.deactivationFailed
        }

        deactivationCount += 1
        didDeactivateWithNotification = true
        onSuccessfulNotificationAwareDeactivation?()
    }
}

private enum RecordingWorkoutAudioSessionError: Error {
    case configurationFailed
    case deactivationFailed
}

final class WorkoutSessionPolicyTests: XCTestCase {
    func testScaleTrackingRequiresSelectedScaleAndCompletedInitialPreparation() {
        XCTAssertFalse(
            WorkoutSessionPolicy.isScaleTrackingReady(
                source: .sensor,
                didCompleteInitialPreparation: false
            )
        )
        XCTAssertTrue(
            WorkoutSessionPolicy.isScaleTrackingReady(
                source: .sensor,
                didCompleteInitialPreparation: true
            )
        )
        XCTAssertFalse(
            WorkoutSessionPolicy.isScaleTrackingReady(
                source: .manual,
                didCompleteInitialPreparation: true
            )
        )
        XCTAssertFalse(
            WorkoutSessionPolicy.isScaleTrackingReady(
                source: .untracked,
                didCompleteInitialPreparation: true
            )
        )
    }

    func testNonSensorSessionsPersistNeutralForceSensorProfile() {
        for source in [WorkoutInitialWeightSource.manual, .untracked] {
            XCTAssertEqual(
                WorkoutSessionPolicy.recordedForceSensorProfile(
                    source: source,
                    connectedProfile: .motherboard,
                    configuredProfile: .genericWHC06
                ),
                .automatic
            )
        }
        XCTAssertEqual(
            WorkoutSessionPolicy.recordedForceSensorProfile(
                source: .sensor,
                connectedProfile: .progressor,
                configuredProfile: .genericWHC06
            ),
            .progressor
        )
        XCTAssertEqual(
            WorkoutSessionPolicy.recordedForceSensorProfile(
                source: .sensor,
                connectedProfile: nil,
                configuredProfile: .genericWHC06
            ),
            .genericWHC06
        )
    }

    func testDebugCountdownCaptureLeadDoesNotChangeVisibleCountdownDuration() {
        XCTAssertEqual(
            WorkoutSessionPolicy.countdownAudioArmLead(
                environment: ["HANGTEN_REVIEW_COUNTDOWN_CAPTURE": "1"]
            ),
            5
        )
        XCTAssertEqual(WorkoutSessionPolicy.countdownDuration(for: .initial), 3)
        XCTAssertEqual(WorkoutSessionPolicy.countdownDuration(for: .skip), 3)
    }

    // Catches a first start crossing its exact boundary before prewarm resolves.
    func testFirstCountdownWaitsForPrewarmButFailurePreservesVisualCountdown() {
        XCTAssertTrue(
            WorkoutSessionPolicy.shouldDeferCountdownStart(
                isFirstStart: true,
                preparationState: .preparing
            )
        )
        XCTAssertFalse(
            WorkoutSessionPolicy.shouldDeferCountdownStart(
                isFirstStart: true,
                preparationState: .idle
            )
        )
        XCTAssertFalse(
            WorkoutSessionPolicy.shouldDeferCountdownStart(
                isFirstStart: true,
                preparationState: .ready
            )
        )
        XCTAssertFalse(
            WorkoutSessionPolicy.shouldDeferCountdownStart(
                isFirstStart: true,
                preparationState: .failed
            )
        )
        XCTAssertTrue(
            WorkoutSessionPolicy.shouldDeferCountdownStart(
                isFirstStart: false,
                preparationState: .preparing
            )
        )
    }

    // Catches failed prewarm consuming the same pending countdown more than once or retrying it.
    func testFailedPreparationConsumesPendingCountdownAndStartsItVisiblyOnce() {
        var pendingCountdown: Int? = 42

        XCTAssertEqual(
            WorkoutSessionPolicy.consumePendingCountdown(
                &pendingCountdown,
                afterPreparationState: .failed
            ),
            .beginVisibly
        )
        XCTAssertNil(pendingCountdown)
        XCTAssertEqual(
            WorkoutSessionPolicy.consumePendingCountdown(
                &pendingCountdown,
                afterPreparationState: .failed
            ),
            .none
        )

        var readyPendingCountdown: Int? = 42
        XCTAssertEqual(
            WorkoutSessionPolicy.consumePendingCountdown(
                &readyPendingCountdown,
                afterPreparationState: .ready
            ),
            .requestAudioCountdown
        )
        XCTAssertNil(readyPendingCountdown)
    }

    func testCountdownDurationsKeepInitialAndSkipStartAtThree() {
        let now = Date(timeIntervalSinceReferenceDate: 2_000)

        XCTAssertEqual(
            WorkoutSessionPolicy.startDate(for: .initial, now: now),
            now.addingTimeInterval(3)
        )
        XCTAssertEqual(
            WorkoutSessionPolicy.startDate(for: .skip, now: now),
            now.addingTimeInterval(3)
        )
    }

    func testMonotonicCountdownRemainingUsesCeilingAndReachesZeroAtStart() {
        let now: TimeInterval = 100
        let start = now + 5

        XCTAssertEqual(
            WorkoutSessionPolicy.countdownRemaining(startUptime: start, nowUptime: now),
            5
        )
        XCTAssertEqual(
            WorkoutSessionPolicy.countdownRemaining(startUptime: start, nowUptime: now + 1.1),
            4
        )
        XCTAssertEqual(
            WorkoutSessionPolicy.countdownRemaining(startUptime: start, nowUptime: start),
            0
        )
        XCTAssertEqual(
            WorkoutSessionPolicy.countdownRemaining(startUptime: nil, nowUptime: now),
            0
        )
    }

    func testImmediateStartIsAllowedOnlyForAnUnstartedFirstAppearance() {
        XCTAssertTrue(
            WorkoutSessionPolicy.shouldAutoStart(
                didAutoStart: false,
                isRunning: false,
                routineStartedAt: nil
            )
        )
    }

    func testImmediateStartIsDisabledAfterTheOneShotHasRun() {
        XCTAssertFalse(
            WorkoutSessionPolicy.shouldAutoStart(
                didAutoStart: true,
                isRunning: false,
                routineStartedAt: nil
            )
        )
    }

    func testImmediateStartDoesNotRestartAStartedOrPausedSession() {
        let routineStart = Date(timeIntervalSinceReferenceDate: 1_000)

        XCTAssertFalse(
            WorkoutSessionPolicy.shouldAutoStart(
                didAutoStart: false,
                isRunning: true,
                routineStartedAt: routineStart
            )
        )
        XCTAssertFalse(
            WorkoutSessionPolicy.shouldAutoStart(
                didAutoStart: false,
                isRunning: false,
                routineStartedAt: routineStart
            )
        )
    }

    func testPausedSessionAtStepOneIsNotAFirstStartAndResumesImmediately() {
        let originalRoutineStart = Date(timeIntervalSinceReferenceDate: 1_000)
        let resumedAt = Date(timeIntervalSinceReferenceDate: 1_120)

        XCTAssertTrue(WorkoutSessionPolicy.isFirstStart(routineStartedAt: nil))
        XCTAssertFalse(WorkoutSessionPolicy.isFirstStart(routineStartedAt: originalRoutineStart))
        XCTAssertEqual(
            WorkoutSessionPolicy.runStartDate(routineStartedAt: originalRoutineStart, now: resumedAt),
            resumedAt
        )
    }

    func testCompletionIntervalMapsExplicitActiveElapsedTimeOntoAbsoluteStartDate() {
        let sessionStart = Date(timeIntervalSinceReferenceDate: 1_000)

        let interval = WorkoutSessionPolicy.completedWorkoutInterval(
            sessionStartedAt: sessionStart,
            planDuration: 600,
            elapsed: 24.5
        )

        XCTAssertEqual(interval.start, sessionStart)
        XCTAssertEqual(interval.end, Date(timeIntervalSinceReferenceDate: 1_024.5))
    }

    func testCompletionIntervalCapsExplicitActiveElapsedTimeAtPlanDuration() {
        let sessionStart = Date(timeIntervalSinceReferenceDate: 1_000)

        let interval = WorkoutSessionPolicy.completedWorkoutInterval(
            sessionStartedAt: sessionStart,
            planDuration: 60,
            elapsed: 80
        )

        XCTAssertEqual(interval.start, sessionStart)
        XCTAssertEqual(interval.end, Date(timeIntervalSinceReferenceDate: 1_060))
    }

    func testCompletionIntervalUsesActualCompletionDateAfterPausedGap() {
        let sessionStart = Date(timeIntervalSinceReferenceDate: 1_000)
        let recordedAt = Date(timeIntervalSinceReferenceDate: 4_600)

        let interval = WorkoutSessionPolicy.completedWorkoutInterval(
            sessionStartedAt: sessionStart,
            recordedAt: recordedAt
        )

        XCTAssertEqual(interval.start, sessionStart)
        XCTAssertEqual(interval.end, recordedAt)
        XCTAssertEqual(interval.duration, 3_600)
    }

    func testCompletionIntervalClampsPreStartCompletionToStartDate() {
        let sessionStart = Date(timeIntervalSinceReferenceDate: 1_000)
        let recordedAt = Date(timeIntervalSinceReferenceDate: 900)

        let interval = WorkoutSessionPolicy.completedWorkoutInterval(
            sessionStartedAt: sessionStart,
            recordedAt: recordedAt
        )

        XCTAssertEqual(interval.start, sessionStart)
        XCTAssertEqual(interval.end, sessionStart)
        XCTAssertEqual(interval.duration, 0)
    }

    func testWorkoutMeasurementEligibilityRejectsPreStartAndAcceptsBoundaryAndAfterStart() {
        let startedAt = Date(timeIntervalSince1970: 100)

        XCTAssertFalse(
            WorkoutSessionPolicy.isMeasurementEligible(
                routineStartedAt: startedAt,
                measurementTimestamp: Date(timeIntervalSince1970: 99.999)
            )
        )
        XCTAssertTrue(
            WorkoutSessionPolicy.isMeasurementEligible(
                routineStartedAt: startedAt,
                measurementTimestamp: startedAt
            )
        )
        XCTAssertTrue(
            WorkoutSessionPolicy.isMeasurementEligible(
                routineStartedAt: startedAt,
                measurementTimestamp: Date(timeIntervalSince1970: 100.001)
            )
        )
    }
}

final class WorkoutStepDurationTests: XCTestCase {
    deinit {}

    func testRestPhaseHasFullDurationAsRest() {
        let rest = WorkoutStep(
            id: "rest",
            number: 1,
            title: "Rest",
            instruction: "Rest.",
            accessory: "",
            duration: 30,
            phase: .rest)

        XCTAssertEqual(rest.activeDuration, 30)
        XCTAssertFalse(rest.hasRestInterval)
        XCTAssertEqual(rest.restDuration, 0)
    }

    func testTimedPullTaskHasNoFollowingRest() {
        let pull = WorkoutStep(
            id: "pull",
            number: 1,
            title: "Pull",
            instruction: "Do 2 pull-ups.",
            accessory: "",
            duration: 10,
            phase: .pull,
            timedWorkDuration: 10
        )

        XCTAssertEqual(pull.activeDuration, 10)
        XCTAssertFalse(pull.hasRestInterval)
    }
}

final class CanonicalMetoliusTaskTests: XCTestCase {
    func testPullUpTasksUseSourceCountsAndAthleteCompletedRemainingMinuteRest() throws {
        let steps = CanonicalPlanSourceFixture.plan("metolius.generic-ten-minute.entry").steps.filter {
            $0.id.hasPrefix("entry.minute-9.")
        }

        XCTAssertEqual(steps.count, 1)
        let step = try XCTUnwrap(steps.first)
        XCTAssertEqual(step.duration, 60)
        XCTAssertEqual(step.instruction, "Do 3 pull-ups on the jugs. Use the remaining time to rest until the next minute.")
        XCTAssertEqual(step.repTargets, [.init(id: "pull-ups", title: "Pull-ups", minimum: 3)])
        XCTAssertTrue(step.restsAfterCompletion)
        XCTAssertNil(step.timedWorkDuration)
        XCTAssertEqual(step.segments.map(\.timing), [.undefined])
        XCTAssertNil(step.segments.first?.duration)
    }

    func testCanonicalTasksKeepSourceOrderAndRemainingMinuteRest() throws {
        let steps = CanonicalPlanSourceFixture.plan("metolius.generic-ten-minute.intermediate").steps.filter {
            $0.id.hasPrefix("intermediate.minute-2.")
        }

        XCTAssertEqual(steps.map(\.id), ["intermediate.minute-2.task-1"])
        let step = try XCTUnwrap(steps.first)
        XCTAssertEqual(step.duration, 60)
        XCTAssertEqual(
            step.workRequirements,
            Array(repeating: ContactRequirement(kind: .sloper, shape: .round), count: 2)
                + Array(repeating: ContactRequirement.edge(depth: .category(.medium)), count: 2)
        )
        XCTAssertEqual(step.repTargets.map(\.minimum), [2])
        XCTAssertTrue(step.restsAfterCompletion)
        XCTAssertTrue(step.instruction.contains("Hang from a medium edge for 20 seconds."))
        XCTAssertNil(step.timedWorkDuration)
        XCTAssertEqual(step.segments.map(\.timing), [.undefined])
    }

    func testCanonicalSourceMinutesKeepTheSixtySecondBudget() {
        for plan in CanonicalPlanSourceFixture.all where plan.id.hasPrefix("metolius.generic-ten-minute.") {
            let prefix = String(plan.steps[0].id.split(separator: ".")[0])
            for minute in 1...10 {
                let steps = plan.steps.filter { $0.id.hasPrefix("\(prefix).minute-\(minute).") }
                XCTAssertEqual(steps.count, 1, "\(plan.id) minute \(minute)")
                XCTAssertEqual(steps.reduce(0) { $0 + $1.duration }, 60, "\(plan.id) minute \(minute)")
                XCTAssertTrue(steps.allSatisfy { $0.restsAfterCompletion && $0.timedWorkDuration == nil })
            }
        }
    }
}

final class MetoliusCatalogExpansionTests: XCTestCase {
    deinit {}

    private let sourceURL = URL(
        string: "https://www.metoliusclimbing.com/pages/10-minute-sequences-hangboard-training-guide"
    )!

    func testIntermediateMinuteTwoKeepsOrderedTasksWithinOneSourceCycle() throws {
        let steps = PlanCatalog.metoliusIntermediate.steps.filter {
            $0.id.hasPrefix("intermediate.minute-2.")
        }

        XCTAssertEqual(steps.map(\.title), ["Minute 2"])
        XCTAssertEqual(steps.map(\.duration), [60])
        let step = try XCTUnwrap(steps.first)
        XCTAssertEqual(
            step.workRequirements,
            Array(repeating: ContactRequirement(kind: .sloper, shape: .round), count: 2)
                + Array(repeating: ContactRequirement.edge(depth: .category(.medium)), count: 2)
        )
        XCTAssertEqual(step.repTargets.map(\.minimum), [2])
        XCTAssertTrue(step.instruction.hasPrefix("Do 2 pull-ups on a round sloper. Hang from a medium edge for 20 seconds."))
        XCTAssertTrue(step.restsAfterCompletion)
        XCTAssertEqual(step.segments.map(\.timing), [.undefined])
        XCTAssertNil(step.timedWorkDuration)
    }

    func testIntermediateOffsetPullsKeepOrderedSidesAndCountsInOneCycle() throws {
        let steps = PlanCatalog.metoliusIntermediate.steps.filter {
            $0.id.hasPrefix("intermediate.minute-6.")
        }

        XCTAssertEqual(steps.map(\.duration), [60])
        let step = try XCTUnwrap(steps.first)
        let offsetTargets = [
            ContactRequirement.kind(.jug),
            ContactRequirement.edge(depth: .category(.small))
        ]
        XCTAssertEqual(step.workRequirements, offsetTargets + offsetTargets)
        XCTAssertTrue(step.instruction.lowercased().contains("change hands"))
        XCTAssertTrue(step.instruction.lowercased().contains("repeat"))
        XCTAssertEqual(step.repTargets.map(\.minimum), [3, 3])
        XCTAssertEqual(step.repTargets.map(\.title), ["Offset pulls · first arm", "Offset pulls · other arm"])
        XCTAssertTrue(step.restsAfterCompletion)
        XCTAssertEqual(step.segments.map(\.timing), [.undefined])
    }

    func testMaxEffortMetoliusStepsUseStopwatchTiming() throws {
        let step = try XCTUnwrap(
            PlanCatalog.metoliusEntry.steps.first { $0.id == "entry.minute-10.task-1" }
        )

        XCTAssertEqual(step.duration, 60)
        XCTAssertEqual(step.timedWorkDuration, nil)
        XCTAssertEqual(step.segments.count, 1)
        XCTAssertTrue(step.restsAfterCompletion)
        let work = try XCTUnwrap(step.segments.first)
        XCTAssertEqual(work.kind, .work)
        XCTAssertEqual(work.timing, .stopwatch)
        XCTAssertNil(work.duration)
        guard case let .tasks(tasks)? = work.target else {
            return XCTFail("Expected stopwatch work to keep its two-hand round-sloper task")
        }
        XCTAssertEqual(tasks.count, 1)
        XCTAssertEqual(
            tasks.first?.map { $0.target?.legacyRequirement ?? ContactRequirement() } ?? [],
            Array(repeating: ContactRequirement(kind: .sloper, shape: .round), count: 2)
        )
    }

    func testAdvancedMinuteFourKeepsTraversalAndHangWithoutGuessingRestBoundary() throws {
        let steps = PlanCatalog.metoliusAdvanced.steps.filter { $0.id.hasPrefix("advanced.minute-4.") }

        XCTAssertEqual(steps.map(\.duration), [60])
        let step = try XCTUnwrap(steps.first)
        XCTAssertTrue(step.instruction.contains("staying on each for 5 seconds"))
        XCTAssertTrue(step.instruction.contains("20-second large-slope hang"))
        XCTAssertTrue(step.restsAfterCompletion)
        XCTAssertNil(step.timedWorkDuration)
        XCTAssertEqual(step.segments.map(\.timing), [.undefined])
    }

    func testMetoliusPlansRemainTenMinutesAndAreMarkedAdapted() {
        let plans = [
            PlanCatalog.metoliusEntry,
            PlanCatalog.metoliusIntermediate,
            PlanCatalog.metoliusAdvanced
        ]

        XCTAssertEqual(plans.map(\.steps.count), [10, 10, 10])
        for plan in plans {
            XCTAssertEqual(plan.duration, 600)
            XCTAssertEqual(plan.provenance, .adapted)
            XCTAssertEqual(plan.sourceURL, sourceURL)
            XCTAssertEqual(plan.subtitle, "Ten 60-second hangboard sequences.")
            XCTAssertEqual(plan.steps.map(\.number), Array(1...plan.steps.count))
            XCTAssertEqual(Set(plan.steps.map(\.id)).count, plan.steps.count)
        }
    }

    func testCatalogCyclesPreserveCompoundTasksChoicesAndMaximumEfforts() throws {
        let entry = PlanCatalog.metoliusEntry.steps
        let advanced = PlanCatalog.metoliusAdvanced.steps

        let pocketShrugs = entry.filter { $0.id.hasPrefix("entry.minute-4.") }
        XCTAssertEqual(pocketShrugs.map(\.duration), [60])
        let shrugs = try XCTUnwrap(pocketShrugs.first)
        XCTAssertTrue(shrugs.instruction.contains("3 shrugs"))
        XCTAssertTrue(shrugs.instruction.contains("15 seconds"))
        XCTAssertEqual(shrugs.repTargets.map(\.minimum), [3])

        let entryMinuteSix = entry.filter { $0.id.hasPrefix("entry.minute-6.") }
        XCTAssertEqual(entryMinuteSix.map(\.duration), [60])
        let kneeRaises = try XCTUnwrap(entryMinuteSix.first)
        XCTAssertEqual(
            kneeRaises.workRequirements,
            Array(repeating: ContactRequirement(kind: .sloper, shape: .round), count: 2)
                + Array(repeating: ContactRequirement.kind(.pocket), count: 2)
        )
        XCTAssertEqual(kneeRaises.repTargets.map(\.minimum), [5])
        XCTAssertTrue(kneeRaises.instruction.hasPrefix("Hang from a round sloper for 10 seconds. Do 5 knee raises on a pocket."))

        let advancedMinuteEight = advanced.filter { $0.id.hasPrefix("advanced.minute-8.") }
        XCTAssertEqual(advancedMinuteEight.map(\.duration), [60])
        let alternatives = try XCTUnwrap(advancedMinuteEight.first)
        XCTAssertTrue(alternatives.instruction.lowercased().contains("choose one"))
        XCTAssertTrue(alternatives.instruction.contains("5-second front lever"))
        XCTAssertTrue(alternatives.instruction.contains("15-second straight-arm hang"))
        XCTAssertEqual(alternatives.repTargets.map(\.minimum), [3])
        XCTAssertTrue(alternatives.restsAfterCompletion)

        let advancedMinuteTen = advanced.filter { $0.id.hasPrefix("advanced.minute-10.") }
        XCTAssertEqual(advancedMinuteTen.map(\.duration), [60])
        let maximum = try XCTUnwrap(advancedMinuteTen.first)
        XCTAssertTrue(maximum.instruction.lowercased().contains("to failure"))
        XCTAssertTrue(maximum.instruction.lowercased().contains("no rest"))
        XCTAssertEqual(maximum.segments.map(\.timing), [.stopwatch])
    }
}

final class WorkoutAudioCuePolicyTests: XCTestCase {
    private let stepID = "f80-set-2-rep-3"

    @MainActor
    func testRoutePrearmsThreeSecondSegmentWithoutInterruptingOrDuplicatingPrecedingCountdown() {
        let scheduler = RecordingCountdownAudioScheduler()
        let completionScheduler = RecordingWorkoutCountdownCompletionScheduler()
        let coach = WorkoutAudioCoach(
            synthesizer: RecordingWorkoutSpeechSynthesizer(),
            audioSession: RecordingWorkoutAudioSession(),
            countdownScheduler: scheduler,
            countdownCompletionScheduler: completionScheduler
        )
        coach.prepareCountdownAudio()
        let startUptime = ProcessInfo.processInfo.systemUptime + 10
        let routeSteps = [
            WorkoutStep(
                id: "preceding",
                number: 1,
                title: "Preceding",
                instruction: "",
                accessory: "",
                duration: 10,
                phase: .rest),
            WorkoutStep(
                id: "short",
                number: 2,
                title: "Short",
                instruction: "",
                accessory: "",
                duration: 3,
                phase: .hang),
            WorkoutStep(
                id: "following",
                number: 3,
                title: "Following",
                instruction: "",
                accessory: "",
                duration: 10,
                phase: .rest)
        ]
        let followingShortIntervals = WorkoutCountdownIntervalPolicy.shortIntervals(
            in: routeSteps,
            startingAt: 10
        )
        XCTAssertEqual(followingShortIntervals, [.init(duration: 3, endsWork: true)])
        let precedingMoment = WorkoutAudioCuePolicy.scheduledMoment(
            stepID: "preceding",
            segmentName: "rest",
            initialCountdown: 0,
            intervalSecondsRemaining: 4,
            intervalDuration: 10,
            followingShortIntervals: followingShortIntervals,
            isComplete: false
        )
        XCTAssertEqual(
            precedingMoment?.countdownSchedule?.cues.map(\.endsWork),
            [false, false, false, false, false, true]
        )
        let action = WorkoutAudioCuePolicy.action(
            previous: nil,
            current: precedingMoment,
            countdownStartUptime: startUptime
        )

        XCTAssertTrue(WorkoutAudioCueRouter.route(action, to: coach))
        XCTAssertEqual(scheduler.startedSequences, [["3", "2", "1", "3", "2", "1"]])
        XCTAssertEqual(scheduler.startedOffsets, [[0, 1, 2, 3, 4, 5]])
        XCTAssertEqual(scheduler.stopCallCount, 0)
        XCTAssertEqual(completionScheduler.scheduledUptime, startUptime + 6)

        let shortSegmentMoment = WorkoutAudioCuePolicy.scheduledMoment(
            stepID: "short",
            segmentName: "active",
            initialCountdown: 0,
            intervalSecondsRemaining: 3,
            intervalDuration: 3,
            isComplete: false
        )
        XCTAssertNil(shortSegmentMoment)
        XCTAssertFalse(
            WorkoutAudioCueRouter.route(
                WorkoutAudioCuePolicy.action(
                    previous: precedingMoment,
                    current: shortSegmentMoment,
                    countdownStartUptime: startUptime + 3
                ),
                to: coach
            )
        )
        XCTAssertEqual(scheduler.startedSequences.count, 1)
        XCTAssertEqual(scheduler.stopCallCount, 0)
    }

    func testMissingAudioMomentLeavesInFlightCueUntouched() {
        XCTAssertEqual(
            WorkoutAudioCuePolicy.action(
                previous: nil,
                current: nil,
                countdownStartUptime: nil
            ),
            .none
        )
    }

    func testBeepArmingAtThreeSeconds() {
        let atFour = WorkoutAudioCuePolicy.scheduledMoment(
            stepID: "preceding", segmentName: "rest", initialCountdown: 0,
            intervalSecondsRemaining: 4, isComplete: false, countdownSound: .beeps
        )
        XCTAssertNil(atFour)
        let moment = WorkoutAudioCuePolicy.scheduledMoment(
            stepID: "preceding",
            segmentName: "rest",
            initialCountdown: 0,
            intervalSecondsRemaining: 3,
            followingShortIntervals: [.init(duration: 2.5, endsWork: true)],
            isComplete: false,
            countdownSound: .beeps
        )
        XCTAssertEqual(moment?.countdownSchedule?.forBeeps().cues.map(\.offset), [1, 2, 3, 3.5, 4.5, 5.5])
    }

    func testNonnumericAudioMomentKeepsLiveSpeechRouting() {
        let moment = WorkoutAudioMoment(key: "step-start", phrase: "Begin minute one")

        XCTAssertEqual(
            WorkoutAudioCuePolicy.action(
                previous: nil,
                current: moment,
                countdownStartUptime: nil
            ),
            .speak(moment)
        )
    }

    // Catches an initial countdown being routed as three independent live-speech calls.
    func testInitialThreeStartsOneSchedulerOwnedSequence() {
        let three = WorkoutAudioMoment(key: "initial-3", phrase: "3")

        XCTAssertEqual(
            WorkoutAudioCuePolicy.action(
                previous: nil,
                current: three,
                countdownStartUptime: 100
            ),
            .startCountdown(
                schedule: CountdownAudioSchedule(remainingFrom: "3"),
                startUptime: 100
            )
        )
        assertLaterCountdownTicksHaveNoIndependentAction(
            three: three,
            two: WorkoutAudioMoment(key: "initial-2", phrase: "2"),
            one: WorkoutAudioMoment(key: "initial-1", phrase: "1")
        )
    }

    // Catches a skip countdown bypassing the scheduler-owned sequence route.
    func testSkipThreeStartsOneSchedulerOwnedSequence() {
        let three = WorkoutAudioMoment(key: "skip-3", phrase: "3")

        XCTAssertEqual(
            WorkoutAudioCuePolicy.action(
                previous: nil,
                current: three,
                countdownStartUptime: 200
            ),
            .startCountdown(
                schedule: CountdownAudioSchedule(remainingFrom: "3"),
                startUptime: 200
            )
        )
        assertLaterCountdownTicksHaveNoIndependentAction(
            three: three,
            two: WorkoutAudioMoment(key: "skip-2", phrase: "2"),
            one: WorkoutAudioMoment(key: "skip-1", phrase: "1")
        )
    }

    // Catches a fixed segment's final three seconds being sent to live speech.
    func testFinalSegmentThreeStartsOneSchedulerOwnedSequence() {
        let three = WorkoutAudioMoment(key: "\(stepID)-active-3", phrase: "3")

        XCTAssertEqual(
            WorkoutAudioCuePolicy.action(
                previous: nil,
                current: three,
                countdownStartUptime: 300
            ),
            .startCountdown(
                schedule: CountdownAudioSchedule(remainingFrom: "3"),
                startUptime: 300
            )
        )
        assertLaterCountdownTicksHaveNoIndependentAction(
            three: three,
            two: WorkoutAudioMoment(key: "\(stepID)-active-2", phrase: "2"),
            one: WorkoutAudioMoment(key: "\(stepID)-active-1", phrase: "1")
        )
    }

    // Catches delayed first delivery dropping the complete remaining numeric sequence.
    func testLaterNumberStartsRemainingSequenceWhenNoEarlierMomentWasDelivered() {
        XCTAssertEqual(
            WorkoutAudioCuePolicy.action(
                previous: nil,
                current: WorkoutAudioMoment(key: "initial-2", phrase: "2"),
                countdownStartUptime: 101
            ),
            .startCountdown(
                schedule: CountdownAudioSchedule(remainingFrom: "2"),
                startUptime: 101
            )
        )
    }

    func testSkipCountdownCueUsesOnlyTheCountdownNumber() {
        XCTAssertEqual(
            WorkoutAudioCuePolicy.moment(
                stepID: stepID,
                segmentName: "active",
                initialCountdown: 3,
                intervalSecondsRemaining: 60,
                isComplete: false,
                countdownKind: .skip
            ),
            WorkoutAudioMoment(key: "skip-3", phrase: "3")
        )
    }

    func testInitialCountdownReturnsOnlyNumericValues() {
        for countdown in [3, 2, 1] {
            let moment = WorkoutAudioCuePolicy.moment(
                stepID: stepID,
                segmentName: "active",
                initialCountdown: countdown,
                intervalSecondsRemaining: 60,
                isComplete: false
            )

            XCTAssertEqual(
                moment,
                WorkoutAudioMoment(
                    key: "initial-\(countdown)",
                    phrase: "\(countdown)"
                )
            )
        }
    }

    func testIntervalCountdownReturnsNumericValuesWithStableSegmentKeys() {
        for secondsRemaining in [3, 2, 1] {
            let moment = WorkoutAudioCuePolicy.moment(
                stepID: stepID,
                segmentName: "active",
                initialCountdown: 0,
                intervalSecondsRemaining: secondsRemaining,
                isComplete: false
            )

            XCTAssertEqual(
                moment,
                WorkoutAudioMoment(
                    key: "\(stepID)-active-\(secondsRemaining)",
                    phrase: "\(secondsRemaining)"
                )
            )
        }
    }

    func testFixedSegmentArmsThreeAtThePrecedingFourSecondTick() {
        XCTAssertEqual(
            WorkoutAudioCuePolicy.scheduledMoment(
                stepID: stepID,
                segmentName: "active",
                initialCountdown: 0,
                intervalSecondsRemaining: 4,
                isComplete: false
            ),
            WorkoutAudioMoment(
                key: "\(stepID)-active-3",
                phrase: "3",
                countdownSchedule: CountdownAudioSchedule(remainingFrom: "3")
            )
        )
    }

    func testSegmentStartAndNormalIntervalReturnNoCue() {
        XCTAssertNil(
            WorkoutAudioCuePolicy.moment(
                stepID: stepID,
                segmentName: "rest",
                initialCountdown: 0,
                intervalSecondsRemaining: 60,
                isComplete: false
            )
        )
    }

    func testCompletionReturnsNoCueEvenDuringTheFinalThreeSeconds() {
        XCTAssertNil(
            WorkoutAudioCuePolicy.moment(
                stepID: stepID,
                segmentName: "active",
                initialCountdown: 0,
                intervalSecondsRemaining: 3,
                isComplete: true
            )
        )
    }

    func testCompletionDuringInitialCountdownLeavesInFlightCueUntouched() {
        XCTAssertEqual(
            WorkoutAudioCuePolicy.action(
                previous: nil,
                current: WorkoutAudioCuePolicy.moment(
                    stepID: stepID,
                    segmentName: "active",
                    initialCountdown: 3,
                    intervalSecondsRemaining: 60,
                    isComplete: true
                ),
                countdownStartUptime: 100
            ),
            .none
        )
    }

    func testCompletionDuringSkipCountdownLeavesInFlightCueUntouched() {
        XCTAssertEqual(
            WorkoutAudioCuePolicy.action(
                previous: nil,
                current: WorkoutAudioCuePolicy.moment(
                    stepID: stepID,
                    segmentName: "active",
                    initialCountdown: 2,
                    intervalSecondsRemaining: 60,
                    isComplete: true,
                    countdownKind: .skip
                ),
                countdownStartUptime: 100
            ),
            .none
        )
    }

    func testShortIntervalReturnsOnlyTheApplicableNumber() {
        let moment = WorkoutAudioCuePolicy.moment(
            stepID: stepID,
            segmentName: "rest",
            initialCountdown: 0,
            intervalSecondsRemaining: 2,
            isComplete: false
        )

        XCTAssertEqual(
            moment,
            WorkoutAudioMoment(
                key: "\(stepID)-rest-2",
                phrase: "2"
            )
        )
    }

    private func assertLaterCountdownTicksHaveNoIndependentAction(
        three: WorkoutAudioMoment,
        two: WorkoutAudioMoment,
        one: WorkoutAudioMoment,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(
            WorkoutAudioCuePolicy.action(
                previous: three,
                current: two,
                countdownStartUptime: 101
            ),
            .none,
            file: file,
            line: line
        )
        XCTAssertEqual(
            WorkoutAudioCuePolicy.action(
                previous: two,
                current: one,
                countdownStartUptime: 102
            ),
            .none,
            file: file,
            line: line
        )
    }
}

final class WorkoutSessionStateTests: XCTestCase {
    func testAutomaticOverrunCorrectionStopsAtNaturalEndOnlyForAutomaticFinalize() {
        let corrected = WorkoutSessionAutomaticOverrun.correctedEndUptime(
            at: 145, activeStartUptime: 100, pausedElapsed: 5,
            elapsedLimit: 40, planDuration: 40, isAutomaticFinalize: true
        )
        XCTAssertEqual(corrected, 135, accuracy: 0.000_1)
    }

    func testAutomaticOverrunCorrectionPreservesManualEndsAndBarriers() {
        let arguments: (TimeInterval, TimeInterval?, TimeInterval, TimeInterval, TimeInterval, Bool) =
            (145, 100, 5, 40, 40, false)
        XCTAssertEqual(
            WorkoutSessionAutomaticOverrun.correctedEndUptime(
                at: arguments.0, activeStartUptime: arguments.1, pausedElapsed: arguments.2,
                elapsedLimit: arguments.3, planDuration: arguments.4,
                isAutomaticFinalize: arguments.5
            ),
            145
        )
        XCTAssertEqual(
            WorkoutSessionAutomaticOverrun.correctedEndUptime(
                at: 145, activeStartUptime: 100, pausedElapsed: 5,
                elapsedLimit: 35, planDuration: 40, isAutomaticFinalize: true
            ),
            145
        )
    }

    private let steps: [WorkoutStep] = [
        WorkoutStep(
            id: "first",
            number: 1,
            title: "First",
            instruction: "First instruction",
            accessory: "First accessory",
            duration: 60,
            phase: .hang,
            timedWorkDuration: 30
        ),
        WorkoutStep(
            id: "second",
            number: 2,
            title: "Second",
            instruction: "Second instruction",
            accessory: "Second accessory",
            duration: 20,
            phase: .rest),
        WorkoutStep(
            id: "third",
            number: 3,
            title: "Third",
            instruction: "Third instruction",
            accessory: "Third accessory",
            duration: 10,
            phase: .hang)
    ]

    func testCancellingPendingSkipPausesOnlyAnAlreadyRunningSession() {
        for kind in [WorkoutCountdownKind?.none, .initial, .skip] {
            for isRunning in [false, true] {
                var state = WorkoutSessionState(
                    activeStartUptime: isRunning ? 90 : nil,
                    pausedElapsed: 5,
                    routineStartedAt: Date(timeIntervalSinceReferenceDate: 2_980)
                )
                let original = state
                if WorkoutSessionPolicy.shouldPauseAfterCancellingPendingCountdown(kind: kind, isRunning: isRunning) {
                    state.toggleRunning(uptime: 100)
                }
                if kind == .skip && isRunning {
                    XCTAssertNil(state.activeStartUptime)
                    XCTAssertEqual(state.pausedElapsed, 15)
                    XCTAssertEqual(state.currentElapsed(planDuration: 90, at: 110), 15)
                } else {
                    XCTAssertEqual(state, original)
                }
            }
        }
    }

    func testInitialStartUsesMonotonicUptimeForElapsedAndCountdown() {
        let wallClockStart = Date(timeIntervalSinceReferenceDate: 3_000)
        let uptime: TimeInterval = 100
        var state = WorkoutSessionState()

        state.toggleRunning(uptime: uptime, now: wallClockStart)

        XCTAssertEqual(state.activeStartUptime, 103)
        XCTAssertEqual(state.routineStartedAt, wallClockStart.addingTimeInterval(3))
        XCTAssertEqual(state.countdownRemaining(at: uptime), 3)
        XCTAssertEqual(state.countdownRemaining(at: uptime + 1.1), 2)
        XCTAssertEqual(
            state.currentElapsed(planDuration: 90, at: uptime + 2.9),
            0,
            accuracy: 0.000_1
        )

        state.transitionExpiredCountdown(at: uptime + 3)

        XCTAssertEqual(state.currentElapsed(planDuration: 90, at: uptime + 4.25), 1.25, accuracy: 0.000_1)
    }

    func testPreparedInitialCountdownBeginsAtArmBoundaryAndRemainsExactlyThreeSeconds() {
        let armedAt: TimeInterval = 100.1
        let wallClockArm = Date(timeIntervalSinceReferenceDate: 3_000.1)
        var state = WorkoutSessionState()

        XCTAssertNil(state.activeStartUptime)
        state.toggleRunning(uptime: armedAt, now: wallClockArm)

        XCTAssertEqual(state.countdownRemaining(at: armedAt), 3)
        XCTAssertEqual(state.countdownRemaining(at: armedAt + 2.999), 1)
        XCTAssertEqual(state.countdownRemaining(at: armedAt + 3), 0)
        XCTAssertEqual(state.activeStartUptime, armedAt + 3)
    }

    func testPreparedSkipCountdownBeginsAtArmBoundaryAndRemainsExactlyThreeSeconds() {
        let armedAt: TimeInterval = 200.1
        var state = WorkoutSessionState(
            activeStartUptime: 190,
            pausedElapsed: 0,
            routineStartedAt: Date(timeIntervalSinceReferenceDate: 2_900)
        )

        state.startSkipCountdown(to: 60, at: armedAt)

        XCTAssertEqual(state.countdownRemaining(at: armedAt), 3)
        XCTAssertEqual(state.countdownRemaining(at: armedAt + 3), 0)
        XCTAssertEqual(state.activeStartUptime, armedAt + 3)
    }

    func testRunningSkipIntoRestTransitionsImmediatelyAndKeepsRunning() {
        let now: TimeInterval = 100
        let timeline = WorkoutTimeline(steps: steps)
        var state = WorkoutSessionState(
            activeStartUptime: now - 10,
            pausedElapsed: 10,
            routineStartedAt: Date(timeIntervalSinceReferenceDate: 2_980)
        )

        XCTAssertEqual(state.skipDecision(timeline: timeline, planDuration: timeline.duration, at: now), .seek(60))
        XCTAssertTrue(state.skipCurrentStep(timeline: timeline, planDuration: timeline.duration, at: now))

        XCTAssertNil(state.countdownKind)
        XCTAssertEqual(state.activeStartUptime, now)
        XCTAssertEqual(state.pausedElapsed, 60)
        XCTAssertEqual(state.currentElapsed(planDuration: timeline.duration, at: now), 60)
        XCTAssertEqual(state.currentElapsed(planDuration: timeline.duration, at: now + 1), 61)
    }

    func testPausedSkipIntoRestTransitionsImmediatelyAndKeepsPaused() {
        let now: TimeInterval = 100
        let timeline = WorkoutTimeline(steps: steps)
        var state = WorkoutSessionState(
            activeStartUptime: nil,
            pausedElapsed: 10,
            routineStartedAt: Date(timeIntervalSinceReferenceDate: 2_980)
        )

        XCTAssertEqual(state.skipDecision(timeline: timeline, planDuration: timeline.duration, at: now), .seek(60))
        XCTAssertTrue(state.skipCurrentStep(timeline: timeline, planDuration: timeline.duration, at: now))

        XCTAssertNil(state.countdownKind)
        XCTAssertNil(state.activeStartUptime)
        XCTAssertEqual(state.pausedElapsed, 60)
        XCTAssertEqual(state.currentElapsed(planDuration: timeline.duration, at: now + 10), 60)
    }

    func testPausedSessionSkipCountsDownThenExplicitExpiryStartsRunningDestination() {
        let now: TimeInterval = 100
        let timeline = WorkoutTimeline(steps: steps)
        var state = WorkoutSessionState(
            activeStartUptime: nil,
            pausedElapsed: 65,
            routineStartedAt: Date(timeIntervalSinceReferenceDate: 2_980)
        )

        XCTAssertEqual(state.skipDecision(timeline: timeline, planDuration: timeline.duration, at: now), .countdown(80))
        XCTAssertTrue(state.skipCurrentStep(timeline: timeline, planDuration: timeline.duration, at: now))
        XCTAssertEqual(state.pausedElapsed, 80)
        XCTAssertEqual(state.countdownKind, .skip)
        XCTAssertEqual(state.countdownRemaining(at: now), 3)
        XCTAssertFalse(state.canNavigate(planDuration: timeline.duration, at: now))

        let countdownStart = now + 3
        XCTAssertEqual(state.countdownRemaining(at: countdownStart), 0)
        XCTAssertEqual(state.countdownKind, .skip)
        state.transitionExpiredCountdown(at: countdownStart)
        XCTAssertNil(state.countdownKind)
        XCTAssertEqual(state.activeStartUptime, countdownStart)
        XCTAssertEqual(state.currentElapsed(planDuration: timeline.duration, at: countdownStart), 80)
        XCTAssertTrue(state.canNavigate(planDuration: timeline.duration, at: countdownStart))
    }

    func testPausedDirectSeekPreservesPausedState() {
        let now: TimeInterval = 100
        let timeline = WorkoutTimeline(steps: steps)
        var state = WorkoutSessionState(
            activeStartUptime: nil,
            pausedElapsed: 10,
            routineStartedAt: Date(timeIntervalSinceReferenceDate: 2_980)
        )

        state.seek(to: 80, planDuration: timeline.duration, at: now)

        XCTAssertNil(state.activeStartUptime)
        XCTAssertNil(state.countdownKind)
        XCTAssertEqual(state.pausedElapsed, 80)
        XCTAssertEqual(state.currentElapsed(planDuration: timeline.duration, at: now + 4), 80)
    }

    func testInitialStartCancelAndRestartLifecycle() {
        let now: TimeInterval = 100
        let wallClockStart = Date(timeIntervalSinceReferenceDate: 3_000)
        var state = WorkoutSessionState()

        state.toggleRunning(uptime: now, now: wallClockStart)

        let firstStart = now + 3
        XCTAssertEqual(state.activeStartUptime, firstStart)
        XCTAssertEqual(state.routineStartedAt, wallClockStart.addingTimeInterval(3))
        XCTAssertEqual(state.countdownKind, .initial)
        XCTAssertEqual(state.countdownRemaining(at: now), 3)

        state.cancelCountdown(at: now + 1)

        XCTAssertNil(state.activeStartUptime)
        XCTAssertNil(state.routineStartedAt)
        XCTAssertNil(state.countdownKind)
        XCTAssertEqual(state.pausedElapsed, 0)

        let restart = now + 10
        state.toggleRunning(uptime: restart, now: wallClockStart.addingTimeInterval(10))

        XCTAssertEqual(state.activeStartUptime, restart + 3)
        XCTAssertEqual(state.routineStartedAt, wallClockStart.addingTimeInterval(13))
        XCTAssertEqual(state.countdownKind, .initial)
    }

    func testCountdownExpiryReadIsPureUntilExplicitTransitionClearsKind() {
        let now: TimeInterval = 100
        let expiry = now + 5
        let immutableState = WorkoutSessionState(
            activeStartUptime: expiry,
            countdownKind: .skip,
            pausedElapsed: 60,
            routineStartedAt: Date(timeIntervalSinceReferenceDate: 2_980)
        )
        var state = WorkoutSessionState(
            activeStartUptime: expiry,
            countdownKind: .skip,
            pausedElapsed: 60,
            routineStartedAt: Date(timeIntervalSinceReferenceDate: 2_980)
        )

        XCTAssertEqual(immutableState.countdownRemaining(at: expiry), 0)
        XCTAssertEqual(state.countdownRemaining(at: expiry), 0)
        XCTAssertEqual(state.countdownKind, .skip)
        XCTAssertEqual(state.activeStartUptime, expiry)

        state.transitionExpiredCountdown(at: expiry - 0.1)

        XCTAssertEqual(state.countdownKind, .skip)
        XCTAssertEqual(state.activeStartUptime, expiry)

        state.transitionExpiredCountdown(at: expiry)

        XCTAssertNil(state.countdownKind)
        XCTAssertEqual(state.activeStartUptime, expiry)
    }

    func testCancelSkipCountdownKeepsDestinationPaused() {
        let now: TimeInterval = 100
        let timeline = WorkoutTimeline(steps: steps)
        var state = WorkoutSessionState(
            activeStartUptime: now - 65,
            pausedElapsed: 0,
            routineStartedAt: Date(timeIntervalSinceReferenceDate: 2_980)
        )

        XCTAssertTrue(state.skipCurrentStep(timeline: timeline, planDuration: timeline.duration, at: now))
        state.cancelCountdown(at: now + 2)

        XCTAssertNil(state.activeStartUptime)
        XCTAssertNil(state.countdownKind)
        XCTAssertEqual(state.pausedElapsed, 80)
        XCTAssertEqual(state.routineStartedAt, Date(timeIntervalSinceReferenceDate: 2_980))
    }

    func testInterruptionDuringSkipCountdownKeepsDestinationPaused() {
        let now: TimeInterval = 100
        let timeline = WorkoutTimeline(steps: steps)
        var state = WorkoutSessionState(
            activeStartUptime: now - 65,
            pausedElapsed: 0,
            routineStartedAt: Date(timeIntervalSinceReferenceDate: 2_980)
        )

        XCTAssertTrue(state.skipCurrentStep(timeline: timeline, planDuration: timeline.duration, at: now))
        state.pauseForInterruption(at: now + 2)

        XCTAssertNil(state.activeStartUptime)
        XCTAssertNil(state.countdownKind)
        XCTAssertEqual(state.pausedElapsed, 80)
        XCTAssertEqual(state.routineStartedAt, Date(timeIntervalSinceReferenceDate: 2_980))
    }

    func testDirectSeekClearsPendingSkipCountdownAndPreservesRunning() {
        let now: TimeInterval = 100
        let timeline = WorkoutTimeline(steps: steps)
        var state = WorkoutSessionState(
            activeStartUptime: now - 65,
            pausedElapsed: 0,
            routineStartedAt: Date(timeIntervalSinceReferenceDate: 2_980)
        )

        XCTAssertTrue(state.skipCurrentStep(timeline: timeline, planDuration: timeline.duration, at: now))
        state.seek(to: 80, planDuration: timeline.duration, at: now + 2)

        XCTAssertNil(state.countdownKind)
        XCTAssertEqual(state.activeStartUptime, now + 2)
        XCTAssertEqual(state.pausedElapsed, 80)
        XCTAssertEqual(
            state.currentElapsed(planDuration: timeline.duration, at: now + 4),
            82
        )
    }

    func testFinalSkipSeeksDirectlyToCompletion() {
        let now: TimeInterval = 100
        let timeline = WorkoutTimeline(steps: steps)
        var state = WorkoutSessionState(
            activeStartUptime: now - 1,
            pausedElapsed: 85,
            routineStartedAt: Date(timeIntervalSinceReferenceDate: 2_900)
        )

        XCTAssertTrue(state.skipCurrentStep(timeline: timeline, planDuration: timeline.duration, at: now))

        XCTAssertNil(state.countdownKind)
        XCTAssertEqual(state.activeStartUptime, now)
        XCTAssertEqual(state.pausedElapsed, 90)
        XCTAssertEqual(state.currentElapsed(planDuration: timeline.duration, at: now + 10), 90)
        XCTAssertFalse(state.canNavigate(planDuration: timeline.duration, at: now))
    }

    func testLiveActivityWindowTracksCurrentAndNextPhases() {
        let timeline = WorkoutTimeline(steps: steps)
        let state = WorkoutSessionState(activeStartUptime: 100, countdownKind: .initial)
        XCTAssertEqual(
            state.liveActivityWindow(in: timeline, at: 98),
            WorkoutLiveActivityWindow(current: 97...100, following: [100...130, 130...160, 160...180, 180...190])
        )
        XCTAssertEqual(
            state.liveActivityWindow(in: timeline, at: 110),
            WorkoutLiveActivityWindow(current: 100...130, following: [130...160, 160...180, 180...190])
        )
        XCTAssertEqual(
            state.liveActivityWindow(in: timeline, at: 130),
            WorkoutLiveActivityWindow(current: 130...160, following: [160...180, 180...190])
        )
        XCTAssertEqual(
            state.liveActivityWindow(in: timeline, at: 165),
            WorkoutLiveActivityWindow(current: 160...180, following: [180...190])
        )
        XCTAssertEqual(
            state.liveActivityWindow(in: timeline, at: 189),
            WorkoutLiveActivityWindow(current: 180...190, following: [])
        )
        XCTAssertNil(state.liveActivityWindow(in: timeline, at: 190))
    }

    func testLiveActivityWindowStopsAtManualBarrier() {
        let timeline = WorkoutTimeline(steps: steps)
        var state = WorkoutSessionState(activeStartUptime: 100)
        state.manualStepStartOffsets = [20]
        XCTAssertEqual(
            state.liveActivityWindow(in: timeline, at: 103),
            WorkoutLiveActivityWindow(current: 100...120, following: [])
        )
        XCTAssertNil(state.liveActivityWindow(in: timeline, at: 120))
    }

    func testLiveActivityWindowPreservesFractionAcrossPauseAndResume() {
        let timeline = WorkoutTimeline(steps: steps)
        var state = WorkoutSessionState(activeStartUptime: 100, routineStartedAt: .now)
        state.pauseForInterruption(at: 110.25)
        XCTAssertNil(state.liveActivityWindow(in: timeline, at: 500))
        state.toggleRunning(uptime: 1_000)
        XCTAssertEqual(
            state.liveActivityWindow(in: timeline, at: 1_000),
            WorkoutLiveActivityWindow(
                current: 989.75...1_019.75,
                following: [1_019.75...1_049.75, 1_049.75...1_069.75, 1_069.75...1_079.75]
            )
        )
    }

    func testLiveActivityWindowUsesCycleRestWindowAndSkipCountdownLookahead() {
        let timeline = WorkoutTimeline(steps: steps)
        var state = WorkoutSessionState(activeStartUptime: 100)
        state.cycleRestWindows["first"] = 12..<60
        XCTAssertEqual(
            state.liveActivityWindow(in: timeline, at: 115),
            WorkoutLiveActivityWindow(current: 112...160, following: [160...180, 180...190])
        )
        state.startSkipCountdown(to: 80, at: 200)
        XCTAssertEqual(
            state.liveActivityWindow(in: timeline, at: 200),
            WorkoutLiveActivityWindow(current: 200...203, following: [203...213])
        )
    }

}

final class WorkoutRendererReadinessTests: XCTestCase {
    func testFirstModelWorkoutWaitsForBothCurrentHosts() {
        let board = UUID(), hand = UUID()
        var value = WorkoutRendererReadiness()
        XCTAssertFalse(value.isReady(requiresBoard: true, requiresHands: true))
        value.renderers[board] = .init(kind: .board, isReady: true)
        XCTAssertFalse(value.isReady(requiresBoard: true, requiresHands: true))
        value.renderers[hand] = .init(kind: .hand, isReady: false)
        XCTAssertFalse(value.isReady(requiresBoard: true, requiresHands: true))
        value.renderers[hand] = .init(kind: .hand, isReady: true)
        XCTAssertTrue(value.isReady(requiresBoard: true, requiresHands: true))
    }

    func testEveryMountedBoardInstanceMustFinishSetup() {
        let left = UUID(), right = UUID()
        var value = WorkoutRendererReadiness()
        value.renderers[left] = .init(kind: .board, isReady: true)
        value.renderers[right] = .init(kind: .board, isReady: false)
        XCTAssertFalse(value.isReady(requiresBoard: true, requiresHands: false))
        value.renderers[right] = .init(kind: .board, isReady: true)
        XCTAssertTrue(value.isReady(requiresBoard: true, requiresHands: false))
    }

    func testRemovedHostDoesNotCertifyItsReplacement() {
        let old = UUID(), replacement = UUID()
        var value = WorkoutRendererReadiness()
        value.renderers[old] = .init(kind: .board, isReady: true)
        XCTAssertTrue(value.isReady(requiresBoard: true, requiresHands: false))
        value.renderers.removeValue(forKey: old)
        XCTAssertFalse(value.isReady(requiresBoard: true, requiresHands: false))
        value.renderers[replacement] = .init(kind: .board, isReady: false)
        XCTAssertFalse(value.isReady(requiresBoard: true, requiresHands: false))
    }

    func testLoadingHandKeepsFirstStartPending() {
        var value = WorkoutRendererReadiness()
        value.renderers[UUID()] = .init(kind: .board, isReady: true)
        value.renderers[UUID()] = .init(kind: .hand, isReady: false)
        XCTAssertFalse(value.isReady(requiresBoard: true, requiresHands: true))
    }

    func testNonModelPresentationWithoutHandHostsCanStart() {
        XCTAssertTrue(WorkoutRendererReadiness().isReady(requiresBoard: false, requiresHands: false))
    }

    func testNonModelPresentationStillWaitsForItsHandCue() {
        let id = UUID()
        var value = WorkoutRendererReadiness()
        XCTAssertFalse(value.isReady(requiresBoard: false, requiresHands: true))
        value.renderers[id] = .init(kind: .hand, isReady: false)
        XCTAssertFalse(value.isReady(requiresBoard: false, requiresHands: true))
        value.renderers[id] = .init(kind: .hand, isReady: true)
        XCTAssertTrue(value.isReady(requiresBoard: false, requiresHands: true))
    }
}

final class WorkoutRendererStartGateTests: XCTestCase {
    func testTerminalFallbackReleasesStartOnlyOnceWithoutClaimingRendererReadiness() {
        let combinations: [(WorkoutRendererReadiness.Renderer.Status, WorkoutRendererReadiness.Renderer.Status)] = [
            (.unavailable, .ready), (.ready, .unavailable), (.unavailable, .unavailable)
        ]
        for (board, hand) in combinations {
            var gate = WorkoutRendererStartGate()
            XCTAssertFalse(gate.requestFirstStart())
            let reports = WorkoutRendererReadiness(renderers: [
                UUID(): .init(kind: .board, status: board, preparationID: gate.requestID),
                UUID(): .init(kind: .hand, status: hand, preparationID: gate.requestID)
            ])
            XCTAssertFalse(reports.isReady(requiresBoard: true, requiresHands: true))
            XCTAssertTrue(gate.consume(reports, requiresBoard: true, requiresHands: true))
            XCTAssertFalse(gate.isPending)
            XCTAssertFalse(gate.consume(reports, requiresBoard: true, requiresHands: true))
        }
    }

    func testTerminalFailureDoesNotReleaseMissingOrStillLoadingRequiredHosts() {
        var gate = WorkoutRendererStartGate()
        XCTAssertFalse(gate.requestFirstStart())
        var reports = WorkoutRendererReadiness(renderers: [
            UUID(): .init(kind: .board, status: .unavailable, preparationID: gate.requestID)
        ])
        XCTAssertFalse(gate.consume(reports, requiresBoard: true, requiresHands: true))
        let hand = UUID()
        reports.renderers[hand] = .init(kind: .hand, status: .loading, preparationID: gate.requestID)
        XCTAssertFalse(gate.consume(reports, requiresBoard: true, requiresHands: true))
        XCTAssertTrue(gate.isPending)
        reports.renderers[hand] = .init(kind: .hand, status: .unavailable, preparationID: gate.requestID)
        XCTAssertTrue(gate.consume(reports, requiresBoard: true, requiresHands: true))
    }

    func testCancelledAndStaleUnavailableReportsCannotStartButFreshFallbackCan() {
        var gate = WorkoutRendererStartGate()
        XCTAssertFalse(gate.requestFirstStart())
        let oldID = gate.requestID
        let stale = WorkoutRendererReadiness(renderers: [
            UUID(): .init(kind: .board, status: .unavailable, preparationID: oldID)
        ])
        gate.cancel()
        XCTAssertFalse(gate.consume(stale, requiresBoard: true, requiresHands: false))
        XCTAssertFalse(gate.requestFirstStart())
        XCTAssertNotEqual(gate.requestID, oldID)
        XCTAssertFalse(gate.consume(stale, requiresBoard: true, requiresHands: false))
        let fresh = WorkoutRendererReadiness(renderers: [
            UUID(): .init(kind: .board, status: .unavailable, preparationID: gate.requestID)
        ])
        XCTAssertTrue(gate.consume(fresh, requiresBoard: true, requiresHands: false))
        gate.finishPreparation()
        XCTAssertNil(gate.requestID)
        XCTAssertFalse(gate.consume(fresh, requiresBoard: true, requiresHands: false))
        XCTAssertTrue(gate.requestFirstStart())
    }

    func testBoardSurfaceLoadingAndTerminalFailureHaveDistinctPreparationReports() {
        let host = UUID(), request = UUID()
        let loading = BoardModelSurface.ResultState.loading.preparationReadiness(hostID: host, preparationID: request)
        let unavailable = BoardModelSurface.ResultState.unavailable.preparationReadiness(hostID: host, preparationID: request)
        XCTAssertEqual(loading.renderers[host]?.status, .loading)
        XCTAssertEqual(unavailable.renderers[host]?.status, .unavailable)
        XCTAssertEqual(unavailable.renderers[host]?.preparationID, request)
        XCTAssertFalse(loading.isResolved(requiresBoard: true, requiresHands: false))
        XCTAssertTrue(unavailable.isResolved(requiresBoard: true, requiresHands: false))
        XCTAssertFalse(unavailable.isReady(requiresBoard: true, requiresHands: false))
        XCTAssertTrue(BoardModelSurface.ResultState.unavailable.preparationReadiness(
            hostID: host, preparationID: nil).renderers.isEmpty)
    }

    func testPreparationConsumesTheStartIntentOnlyOnce() {
        var gate = WorkoutRendererStartGate()
        XCTAssertFalse(gate.requestFirstStart())
        let id = gate.requestID
        XCTAssertNotNil(id)
        XCTAssertFalse(gate.requestFirstStart())
        XCTAssertEqual(gate.requestID, id)
        XCTAssertFalse(gate.consume(.init(), requiresBoard: true, requiresHands: false))
        let ready = WorkoutRendererReadiness(renderers: [UUID(): .init(
            kind: .board, isReady: true, preparationID: gate.requestID)])
        XCTAssertTrue(gate.consume(ready, requiresBoard: true, requiresHands: false))
        XCTAssertFalse(gate.isPending)
        XCTAssertFalse(gate.consume(ready, requiresBoard: true, requiresHands: false))
        XCTAssertTrue(gate.requestFirstStart())
    }

    func testCancellationRejectsLateReadinessAndNewStartGetsNewToken() {
        var gate = WorkoutRendererStartGate()
        XCTAssertFalse(gate.requestFirstStart())
        let old = gate.requestID
        gate.cancel()
        XCTAssertNil(gate.requestID)
        XCTAssertFalse(gate.consume(.init(), requiresBoard: false, requiresHands: false))
        XCTAssertFalse(gate.requestFirstStart())
        XCTAssertNotEqual(gate.requestID, old)
        XCTAssertTrue(gate.consume(.init(), requiresBoard: false, requiresHands: false))
    }

    func testOldReadySnapshotCannotReleaseANewStartRequest() {
        var gate = WorkoutRendererStartGate()
        XCTAssertFalse(gate.requestFirstStart())
        let old = WorkoutRendererReadiness(renderers: [UUID(): .init(
            kind: .board, isReady: true, preparationID: gate.requestID)])
        gate.cancel()
        XCTAssertFalse(gate.requestFirstStart())
        XCTAssertFalse(gate.consume(old, requiresBoard: true, requiresHands: false))
        XCTAssertTrue(gate.isPending)
        let current = WorkoutRendererReadiness(renderers: [UUID(): .init(
            kind: .board, isReady: true, preparationID: gate.requestID)])
        XCTAssertTrue(gate.consume(current, requiresBoard: true, requiresHands: false))
    }

    func testInitialCountdownRetiresPreparationWithoutRearming() {
        var gate = WorkoutRendererStartGate()
        XCTAssertFalse(gate.requestFirstStart())
        XCTAssertTrue(gate.consume(.init(), requiresBoard: false, requiresHands: false))
        gate.finishPreparation()
        XCTAssertNil(gate.requestID)
        XCTAssertFalse(gate.isPending)
        XCTAssertFalse(gate.consume(.init(), requiresBoard: false, requiresHands: false))
        XCTAssertTrue(gate.requestFirstStart())
    }

    func testCancellationAfterReleaseRequiresFreshPreparation() {
        var gate = WorkoutRendererStartGate()
        XCTAssertFalse(gate.requestFirstStart())
        XCTAssertTrue(gate.consume(.init(), requiresBoard: false, requiresHands: false))
        gate.cancel()
        XCTAssertFalse(gate.requestFirstStart())
        XCTAssertTrue(gate.isPending)
    }
}

final class WorkoutRendererPreferenceTests: XCTestCase {
    @MainActor
    func testUnavailableSingleHandReleasesInitialStart() async throws {
        let scene = GripHandRealityScene(assetResult: .failure(GripHandAsset.AssetError.missingResource))
        XCTAssertTrue(scene.isUnavailable)
        try await assertTerminalFailureReleasesStart(
            GripHandModelView(posture: .halfCrimp, fingerConfiguration: nil,
                              side: .left, resetToken: 0, scene: scene),
            requiresBoard: false, requiresHands: true)
    }

    @MainActor
    func testUnavailablePairHandsReleasesInitialStart() async throws {
        let scene = GripHandRealityPairScene(assetResult: .failure(GripHandAsset.AssetError.missingResource))
        XCTAssertFalse(scene.isAvailable)
        try await assertTerminalFailureReleasesStart(
            GripHandPairModelView(posture: .halfCrimp, fingerConfiguration: nil, scene: scene),
            requiresBoard: false, requiresHands: true)
    }

    @MainActor
    func testBoardLoadFailureReleasesInitialStart() async throws {
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "zlagboard.evo"))
        guard case .model(let original) = board.defaultPresentation.media else {
            return XCTFail("Expected native fixture")
        }
        // A unique presentation key avoids borrowing a cached successful host.
        // An unregistered presentation has no packaged or ODR resource,
        // so the normal loader reaches its resource-unavailable failure.
        let presentation = BoardPresentation(
            id: "terminal-load-failure-fixture", name: "Failure fixture",
            aspectRatio: board.defaultPresentation.aspectRatio, isDefault: false,
            media: .model(BoardModelMedia(assetPath: "assets/missing-fixture.usdz",
                descriptorPath: original.descriptorPath, descriptor: original.descriptor,
                display: original.display)))
        try await assertTerminalFailureReleasesStart(
            BoardModelSurface(board: board, presentation: presentation,
                              highlightedContactIDs: [], highlightMode: .active, onContactTap: nil),
            requiresBoard: true, requiresHands: false)
    }

    @MainActor
    private func assertTerminalFailureReleasesStart<Content: View>(
        _ content: Content, requiresBoard: Bool, requiresHands: Bool
    ) async throws {
        var gate = WorkoutRendererStartGate()
        XCTAssertFalse(gate.requestFirstStart())
        let request = try XCTUnwrap(gate.requestID)
        let released = expectation(description: "Unavailable fallback releases initial Start")
        var fulfilled = false
        var received: [WorkoutRendererReadiness] = []
        let root = content.frame(width: 360, height: 100)
            .environment(\.workoutRendererPreparationID, request)
            .onPreferenceChange(WorkoutRendererReadinessKey.self) { value in
                received.append(value)
                if !fulfilled, gate.consume(value, requiresBoard: requiresBoard, requiresHands: requiresHands) {
                    fulfilled = true
                    released.fulfill()
                }
            }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.accessibilityIdentifier = "placid-badger-cad-second-half-terminal-preparation-test"
        window.rootViewController = UIHostingController(rootView: root)
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKey()
        }
        window.makeKeyAndVisible()
        await fulfillment(of: [released], timeout: 5)
        XCTAssertFalse(gate.isPending)
        XCTAssertTrue(received.contains { !$0.renderers.isEmpty })
        XCTAssertFalse(received.last?.isReady(requiresBoard: requiresBoard, requiresHands: requiresHands) ?? true,
                       "An unavailable fallback must never certify successful CPU rendering")
    }

    @MainActor
    func testMountedModelAndHandsForwardPreparationThroughSurface() async throws {
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "zlagboard.evo"))
        let request = UUID()
        let ready = expectation(description: "Mounted board and hand preparation reaches workout")
        var fulfilled = false
        var received: [WorkoutRendererReadiness] = []
        let content = VStack {
            BoardModelSurface(board: board, presentation: board.defaultPresentation,
                              highlightedContactIDs: [], highlightMode: .active,
                              onContactTap: nil)
                .frame(width: 360, height: 62)
            GripHandPairModelView(posture: .halfCrimp, fingerConfiguration: nil)
                .frame(width: 718, height: 68)
        }
        .environment(\.workoutRendererPreparationID, request)
        .onPreferenceChange(WorkoutRendererReadinessKey.self) { value in
            received.append(value)
            if !fulfilled, value.isReady(requiresBoard: true, requiresHands: true),
               value.renderers.values.allSatisfy({ $0.preparationID == request }) {
                fulfilled = true
                ready.fulfill()
            }
        }
        let windowScene = try XCTUnwrap(UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first)
        let previous = windowScene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: windowScene)
        window.accessibilityIdentifier = "placid-badger-cad-second-half-renderer-readiness-test"
        window.rootViewController = UIHostingController(rootView: content)
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKey()
        }
        window.makeKeyAndVisible()
        await fulfillment(of: [ready], timeout: 20)
        XCTAssertTrue(received.contains { $0.renderers.values.contains { $0.kind == .board && $0.isReady } },
                      "Actual board readiness must survive the Surface wrapper")
    }
}

final class WorkoutProjectedSampleGateTests: XCTestCase {
    func testProjectedContinuousSampleTimeUsesSampleUptimeAsAnchor() {
        XCTAssertEqual(
            WorkoutSessionPolicy.projectedContinuousSampleTime(
                continuousNow: 120,
                monotonicNow: 100,
                sampleUptime: 99
            ),
            119
        )
    }

    func testProjectedSampleEligibilityRejectsProjectedPreStartAndFutureSamples() {
        XCTAssertFalse(
            WorkoutSessionPolicy.isProjectedSampleEligible(
                sampleContinuous: 117,
                continuousNow: 120,
                activeStartUptime: 118
            )
        )
        XCTAssertFalse(
            WorkoutSessionPolicy.isProjectedSampleEligible(
                sampleContinuous: 120.5,
                continuousNow: 120,
                activeStartUptime: 118
            )
        )
        XCTAssertTrue(
            WorkoutSessionPolicy.isProjectedSampleEligible(
                sampleContinuous: 119,
                continuousNow: 120,
                activeStartUptime: 118
            )
        )
    }

    func testProjectedSampleElapsedAddsPausedElapsed() {
        var state = WorkoutSessionState(
            activeStartUptime: 118,
            pausedElapsed: 6,
            routineStartedAt: Date(timeIntervalSinceReferenceDate: 0)
        )
        XCTAssertEqual(state.currentElapsed(planDuration: 600, at: 119), 7)
    }

    func testMeasurementEligibilityFloorRejectsDuplicateAndPreStartProjectedTimes() {
        var state = WorkoutSessionState(
            activeStartUptime: 118,
            pausedElapsed: 0,
            routineStartedAt: Date(timeIntervalSinceReferenceDate: 0)
        )
        state.markMeasurementAccepted(at: 119)
        XCTAssertFalse(state.isMeasurementEligible(sampleContinuous: 119))
        XCTAssertTrue(state.isMeasurementEligible(sampleContinuous: 119.5))
    }

    func testInitialStartSetsAcceptanceFloorAtActiveStart() {
        var state = WorkoutSessionState()
        state.toggleRunning(uptime: 100, now: Date(timeIntervalSinceReferenceDate: 0))
        XCTAssertEqual(state.activeStartUptime, 103)
        XCTAssertFalse(state.isMeasurementEligible(sampleContinuous: 103))
        XCTAssertTrue(state.isMeasurementEligible(sampleContinuous: 103.5))
    }
}

#if targetEnvironment(simulator)
final class WorkoutDrawablePresentationTests: XCTestCase {
    @MainActor
    func testPresentationOnlyChangesTheUniqueMatchingDrawable() async throws {
        try await checkPresentation(ambiguous: false)
    }

    @MainActor
    func testAmbiguousMatchingDrawablesRemainUntouched() async throws {
        try await checkPresentation(ambiguous: true)
    }

    @MainActor
    private func checkPresentation(ambiguous: Bool) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.accessibilityIdentifier = "placid-badger-cad-second-half-drawable-policy-test"
        let controller = UIViewController()
        window.rootViewController = controller
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 160, height: 160))
        controller.view.addSubview(container)
        let matching = CAMetalLayer()
        matching.frame = CGRect(x: 10, y: 20, width: 80, height: 40)
        matching.presentsWithTransaction = true
        container.layer.addSublayer(matching)
        let other = CAMetalLayer()
        other.frame = ambiguous ? matching.frame : CGRect(x: 10, y: 80, width: 80, height: 40)
        other.presentsWithTransaction = true
        container.layer.addSublayer(other)
        let marker = SimulatorDrawablePresentation.PresentationView(frame: matching.frame)
        container.addSubview(marker)
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKey()
        }
        window.makeKeyAndVisible()
        let configured = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            !matching.presentsWithTransaction || !other.presentsWithTransaction
        }, object: nil)
        // A unique match must change; ambiguous matches must stay untouched
        // throughout the same bounded observation window.
        configured.isInverted = ambiguous
        await fulfillment(of: [configured], timeout: 2)
        XCTAssertEqual(matching.presentsWithTransaction, ambiguous)
        XCTAssertTrue(other.presentsWithTransaction,
                      "Unrelated or ambiguous drawables must not be changed")
    }
}
#endif
