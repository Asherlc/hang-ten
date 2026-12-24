import XCTest
@testable import HangTen

final class CustomRoutineStoreTests: XCTestCase {
    func testSavedGenericBothHandsMissingEdgeSubstitutesAPairOnCompactII() throws {
        let suite = ownedRoutineSuiteName()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "metolius.wood-grips-compact-ii"))
        let source = savedGenericBothHandsDefinition(depth: 10)
        let storedBytes = try JSONEncoder().encode(CustomRoutineLibrary(routines: [source]))
        defaults.set(storedBytes, forKey: CustomRoutineStore.defaultKey)
        let store = CustomRoutineStore(defaults: defaults, availableBoards: [
            board, mirroredBoard(depth: .init(minimum: 10, maximum: 10))
        ])

        let plan = try store.plan(for: try XCTUnwrap(store.routines.first))
        XCTAssertTrue(plan.steps.allSatisfy { $0.workRequirements.first?.selection == .bilateralPair })
        let request = try XCTUnwrap(PlanHoldSubstitutions.requests(for: plan, on: board).first)
        let option = try XCTUnwrap(request.options.first {
            $0.label == "19 mm edge"
        })
        let session = try XCTUnwrap(PlanHoldSubstitutions.applying([request.id: option.id], to: plan, on: board))
        XCTAssertEqual(session.provenance, .custom)
        XCTAssertEqual(session.stepRepeats, plan.stepRepeats)
        XCTAssertEqual(session.steps.count, 3)
        for step in session.steps {
            XCTAssertEqual(step.handUse, .double)
            XCTAssertEqual(step.side, .both)
            XCTAssertEqual(step.externalLoadKGF, 3.5)
            XCTAssertEqual(step.accessory, "My saved note")
            XCTAssertEqual(Set(WorkoutHighlightResolver.contactIDs(for: step, on: board)),
                ["edge-19-left", "edge-19-right"])
        }
        let work = try WorkoutActivityRecorder().segments(for: session, on: board).filter { $0.kind == .work }
        XCTAssertEqual(work.count, 3)
        XCTAssertTrue(work.allSatisfy {
            Set($0.target?.resolvedContactSnapshot?.contactIDs ?? []) == ["edge-19-left", "edge-19-right"]
        })
        XCTAssertEqual(store.routines, [source])
        XCTAssertEqual(source.steps[0].workRequirements.first?.selection, .single)
        XCTAssertEqual(defaults.data(forKey: CustomRoutineStore.defaultKey), storedBytes)
    }

    func testSavedGenericBothHandsSupportedEdgePreviewsAndRecordsAPairOnCompactII() throws {
        let suite = ownedRoutineSuiteName()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "metolius.wood-grips-compact-ii"))
        let source = savedGenericBothHandsDefinition(depth: 19)
        let storedBytes = try JSONEncoder().encode(CustomRoutineLibrary(routines: [source]))
        defaults.set(storedBytes, forKey: CustomRoutineStore.defaultKey)
        let store = CustomRoutineStore(defaults: defaults, availableBoards: [board])

        let plan = try store.plan(for: try XCTUnwrap(store.routines.first))
        XCTAssertTrue(PlanHoldSubstitutions.requests(for: plan, on: board).isEmpty)
        XCTAssertEqual(PlanHoldSubstitutions.applying([:], to: plan, on: board), plan)
        for step in plan.steps {
            XCTAssertEqual(step.workRequirements.first?.selection, .bilateralPair)
            XCTAssertEqual(step.workRequirements.first?.depth, source.steps[0].workRequirements.first?.depth)
            XCTAssertEqual(step.gripType, source.steps[0].gripType)
            XCTAssertEqual(step.fingerConfiguration, source.steps[0].fingerConfiguration)
            XCTAssertEqual(step.instruction, source.steps[0].instruction)
            XCTAssertEqual(step.duration, source.steps[0].duration)
            XCTAssertEqual(Set(WorkoutHighlightResolver.contactIDs(for: step, on: board)),
                ["edge-19-left", "edge-19-right"])
        }
        let work = try WorkoutActivityRecorder().segments(for: plan, on: board).filter { $0.kind == .work }
        XCTAssertEqual(work.count, 3)
        XCTAssertTrue(work.allSatisfy {
            Set($0.target?.resolvedContactSnapshot?.contactIDs ?? []) == ["edge-19-left", "edge-19-right"]
        })
        XCTAssertEqual(store.routines, [source])
        XCTAssertEqual(defaults.data(forKey: CustomRoutineStore.defaultKey), storedBytes)
    }

    func testSavedBoardSpecificBothHandsUnpinnedEdgeUsesAPairOnCompactII() throws {
        let suite = ownedRoutineSuiteName()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "metolius.wood-grips-compact-ii"))
        let source = savedGenericBothHandsDefinition(depth: 19, targetMode: .boardSpecific(boardID: board.id))
        let storedBytes = try JSONEncoder().encode(CustomRoutineLibrary(routines: [source]))
        defaults.set(storedBytes, forKey: CustomRoutineStore.defaultKey)
        let store = CustomRoutineStore(defaults: defaults, availableBoards: [board])

        let plan = try store.plan(for: try XCTUnwrap(store.routines.first))
        XCTAssertEqual(plan.boardID, board.id)
        XCTAssertTrue(plan.steps.allSatisfy { $0.workRequirements.first?.selection == .bilateralPair })
        XCTAssertEqual(Set(WorkoutHighlightResolver.contactIDs(for: plan.steps[0], on: board)),
            ["edge-19-left", "edge-19-right"])
        let work = try WorkoutActivityRecorder().segments(for: plan, on: board).filter { $0.kind == .work }
        XCTAssertEqual(work.count, 3)
        XCTAssertTrue(work.allSatisfy {
            Set($0.target?.resolvedContactSnapshot?.contactIDs ?? []) == ["edge-19-left", "edge-19-right"]
        })
        XCTAssertEqual(store.routines, [source])
        XCTAssertEqual(defaults.data(forKey: CustomRoutineStore.defaultKey), storedBytes)
    }

    func testGenericBothHandsRepairPreservesExplicitSharedHoldCompositeAndHandChoices() throws {
        let suite = ownedRoutineSuiteName()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "metolius.wood-grips-compact-ii"))
        let edge = ContactRequirement.edge(depth: .range(.init(minimum: 19, maximum: 19)))
        let shared = ContactRequirement(kind: .sloper, shape: .round, handCapacity: 2)
        let task = WorkoutSegmentTarget.tasks([[.init(target: .init(kind: .edge,
            depth: .measured(.init(minimum: 19, maximum: 19))), side: .left),
            .init(target: .init(kind: .edge, depth: .measured(.init(minimum: 19, maximum: 19))), side: .right)]])
        let cases: [(WorkoutSegmentTarget, WorkoutHandUse, WorkoutSide)] = [
            (.requirements([shared]), .double, .both),
            (.requirements([edge, .kind(.jug)]), .double, .both),
            (.requirements([edge]), .single, .right),
            (.requirements([edge]), .either, .both),
            (task, .double, .both)
        ]
        let store = CustomRoutineStore(defaults: defaults, availableBoards: [board])
        for (target, handUse, side) in cases {
            let source = CustomRoutineDefinition(
                id: "custom.preserved-hand-target", title: "My target", subtitle: "", difficulty: nil,
                category: nil, tags: [], targetMode: .generic,
                steps: [WorkoutStepDefinition(id: "hang", title: "Hang", instruction: "", accessory: "",
                    duration: 10, phase: .hang,
                    segments: [.init(kind: .work, target: target, timing: .fixed, duration: 10)],
                    handUse: handUse, side: side)]
            )
            let plan = try store.plan(for: source)
            XCTAssertEqual(plan.steps.first?.segments.first?.target, target)
            XCTAssertEqual(plan.steps.first?.handUse, handUse)
            XCTAssertEqual(plan.steps.first?.side, side)
            if target == .requirements([shared]) {
                XCTAssertEqual(WorkoutHighlightResolver.contactIDs(for: plan.steps[0], on: board), ["sloper-round-center"])
            }
        }
    }

    func testGenericBothHandsRepairPreservesBoardSpecificExactContact() throws {
        let suite = ownedRoutineSuiteName()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "metolius.wood-grips-compact-ii"))
        let requirement = ContactRequirement(contactID: "sloper-round-center", kind: .sloper, shape: .round, handCapacity: 2)
        let source = CustomRoutineDefinition(
            id: "custom.exact-shared-contact", title: "My shared hold", subtitle: "", difficulty: nil,
            category: nil, tags: [], targetMode: .boardSpecific(boardID: board.id),
            steps: [WorkoutStepDefinition(id: "hang", title: "Hang", instruction: "", accessory: "",
                duration: 10, phase: .hang,
                segments: [.init(kind: .work, target: .requirements([requirement]), timing: .fixed, duration: 10)],
                handUse: .double, side: .both)]
        )
        let store = CustomRoutineStore(defaults: defaults, availableBoards: [board])
        let plan = try store.plan(for: source)
        XCTAssertEqual(plan.steps[0].workRequirements, [requirement])
        XCTAssertEqual(WorkoutHighlightResolver.contactIDs(for: plan.steps[0], on: board), ["sloper-round-center"])
    }

    func testBoardSpecificBothHandsRepairPreservesAnImplicitCenteredSharedContact() throws {
        let suite = ownedRoutineSuiteName()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "metolius.wood-grips-compact-ii"))
        let requirement = ContactRequirement(kind: .sloper, shape: .round)
        let source = CustomRoutineDefinition(
            id: "custom.implicit-shared-contact", title: "My shared hold", subtitle: "", difficulty: nil,
            category: nil, tags: [], targetMode: .boardSpecific(boardID: board.id),
            steps: [WorkoutStepDefinition(id: "hang", title: "Hang", instruction: "", accessory: "",
                duration: 10, phase: .hang,
                segments: [.init(kind: .work, target: .requirements([requirement]), timing: .fixed, duration: 10)],
                handUse: .double, side: .both)]
        )
        let store = CustomRoutineStore(defaults: defaults, availableBoards: [board])
        let plan = try store.plan(for: source)
        XCTAssertEqual(plan.steps[0].workRequirements, [requirement])
        XCTAssertEqual(WorkoutHighlightResolver.contactIDs(for: plan.steps[0], on: board), ["sloper-round-center"])
        XCTAssertTrue(PlanHoldSubstitutions.requests(for: plan, on: board).isEmpty)
    }

    func testSavedGenericBothHandsPairRemainsSupportedOnTwoCopiesOfAOneHandBoard() throws {
        let suite = ownedRoutineSuiteName()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let contact = PhysicalContact(id: "unit-edge", name: "19 mm edge", kind: .edge,
            fingerCapacity: 2, handCapacity: 1, depth: .range(.init(minimum: 19, maximum: 19)),
            gripTypes: [.halfCrimp])
        let board = BoardRevision(
            id: "custom-store-one-hand", revisionID: "test", manufacturer: "Fixture", name: "One hand",
            subtitle: "", dimensions: nil, aspectRatio: 1, handCapacity: 1, contacts: [contact],
            productURL: URL(string: "https://example.com/one-hand")!, photoAssetName: nil,
            presentations: [BoardPresentation(id: "front", name: "Front", aspectRatio: 1, isDefault: true,
                media: .raster(BoardRasterMedia(assetPath: "", contactGeometry: [contact.id: [
                    BoardContactPiece(id: "unit-edge-piece", contactID: contact.id,
                        frame: CGRect(x: 0.45, y: 0, width: 0.1, height: 0.1),
                        shape: .roundedRect(cornerRadiusFraction: 0), treatment: .surface)
                ]])))])
        let store = CustomRoutineStore(defaults: defaults, availableBoards: [board])
        for targetMode in [CustomRoutineTargetMode.generic, .boardSpecific(boardID: board.id)] {
            for sourceSelection in [ContactSelectionPolicy.single, .bilateralPair] {
                let source = savedGenericBothHandsDefinition(
                    depth: 19, targetMode: targetMode, selection: sourceSelection)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                let sourceBytes = try encoder.encode(source)
                let plan = try store.plan(for: source)
                let selection: ContactSelectionPolicy = targetMode == .generic ? .bilateralPair : sourceSelection
                XCTAssertTrue(plan.steps.allSatisfy { $0.workRequirements.first?.selection == selection })
                XCTAssertTrue(WorkoutSessionHandResolver.bothHandsResolve(plan: plan, board: board))
                XCTAssertTrue(PlanHoldSubstitutions.requests(for: plan, on: board).isEmpty)
                let both = WorkoutSessionHandResolver.materialized(plan.steps[0], preference: .both, boardIsOneHanded: true)
                XCTAssertEqual(both.handUse, .double)
                XCTAssertEqual(both.side, .both)
                XCTAssertEqual(try ContactResolver.resolve(both.workRequirements, step: both, board: board).map(\.id), [contact.id])
                XCTAssertEqual(source.steps[0].workRequirements.first?.selection, sourceSelection)
                XCTAssertEqual(try encoder.encode(source), sourceBytes)
            }
        }
    }

    func testCircuitRepeatersRetainEveryShortRestAndOnlyRestBetweenRounds() throws {
        let suite = ownedRoutineSuiteName()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = mirroredBoard(depth: .init(minimum: 25, maximum: 25))
        for rounds in [1, 3, 6] {
            let definition = circuitDefinition(rounds: rounds)
            let store = CustomRoutineStore(defaults: defaults, availableBoards: [board])
            try store.save(definition)
            let reloaded = CustomRoutineStore(defaults: defaults, availableBoards: [board])
            let saved = try XCTUnwrap(reloaded.routines.first)
            XCTAssertEqual(saved.steps.map(\.id), ["hang", "rest"])
            XCTAssertEqual(saved.sets, definition.sets)
            XCTAssertEqual(saved.circuits, definition.circuits)
            XCTAssertEqual(CustomRoutineDraft(editing: saved).definition(), saved)

            let plan = try reloaded.plan(for: saved)
            let expectedDurations = (0..<rounds).flatMap { round in
                Array(repeating: [7.0, 3.0], count: 6).flatMap { $0 } + (round < rounds - 1 ? [180.0] : [])
            }
            XCTAssertEqual(plan.steps.map(\.duration), expectedDurations)
            XCTAssertEqual(plan.steps.count, rounds * 12 + rounds - 1)
            XCTAssertEqual(plan.steps.map(\.number), Array(1...plan.steps.count))
            XCTAssertEqual(Set(plan.steps.map(\.id)).count, plan.steps.count)
            XCTAssertEqual(plan.duration, Double(rounds * 60 + (rounds - 1) * 180))
            XCTAssertEqual(plan.stepRepeats.map(\.repeatCount), Array(repeating: 6, count: rounds))
            XCTAssertEqual(plan.steps.last?.duration, 3)
            let work = plan.steps.filter { !$0.isRestStep }
            XCTAssertEqual(work.count, rounds * 6)
            XCTAssertTrue(work.allSatisfy {
                $0.workRequirements == [.edge(depth: .range(.init(minimum: 25, maximum: 25)), selection: .bilateralPair)] &&
                    $0.gripType == .halfCrimp && $0.instruction == "Pain free"
            })
            XCTAssertTrue(plan.steps.filter(\.isRestStep).allSatisfy { $0.workRequirements.isEmpty })
            let timeline = WorkoutTimeline(steps: plan.steps)
            XCTAssertEqual(timeline.duration, plan.duration)
            if rounds > 1 {
                XCTAssertEqual(timeline.step(at: 60)?.title, "Rest between rounds")
                XCTAssertEqual(timeline.step(at: 239)?.duration, 180)
                XCTAssertEqual(timeline.step(at: 240)?.phase, .hang)
            }
        }
    }

    func testIndependentCircuitsKeepTheirSetCountsAndRecoverySeparate() throws {
        let suite = ownedRoutineSuiteName()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var draft = CustomRoutineDraft(editing: repeatedDefinition(count: 2))
        draft.updateSet(.init(id: "finish-set", stepIDs: ["finish"], repeatCount: 3))
        draft.updateCircuit(.init(id: "first", setIDs: ["repeat"], repeatCount: 2, restBetweenRounds: 60))
        draft.updateCircuit(.init(id: "second", setIDs: ["finish-set"], repeatCount: 3, restBetweenRounds: 30))
        let store = CustomRoutineStore(defaults: defaults)
        try store.save(draft.definition())
        let plan = try store.plan(for: store.routines[0])
        XCTAssertEqual(plan.steps.map(\.duration), [10, 3, 10, 3, 60, 10, 3, 10, 3,
                                                  10, 10, 10, 30, 10, 10, 10, 30, 10, 10, 10])
        XCTAssertEqual(plan.stepRepeats.map(\.repeatCount), [2, 2, 3, 3, 3])
        XCTAssertEqual(Set(plan.steps.map(\.id)).count, plan.steps.count)
        XCTAssertEqual(store.routines[0].circuits, draft.circuits)
    }

    func testCircuitWithoutRecoveryAndSingleRoundPreserveAuthoredTiming() throws {
        let suite = ownedRoutineSuiteName()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = mirroredBoard(depth: .init(minimum: 25, maximum: 25))
        let store = CustomRoutineStore(defaults: defaults, availableBoards: [board])
        var draft = CustomRoutineDraft(editing: circuitDefinition(rounds: 3))
        draft.circuits[0].restBetweenRounds = 0
        let repeated = try store.plan(for: draft.definition())
        XCTAssertEqual(repeated.steps.count, 36)
        XCTAssertEqual(repeated.duration, 180)
        draft.circuits[0].repeatCount = 1
        draft.circuits[0].restBetweenRounds = 180
        let single = try store.plan(for: draft.definition())
        draft.circuits = []
        XCTAssertEqual(single, try store.plan(for: draft.definition()))
    }

    func testSavedDefinitionWithoutCircuitsStillLoads() throws {
        let original = repeatedDefinition(count: 6)
        var document = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        document.removeValue(forKey: "circuits")
        let decoded = try JSONDecoder().decode(CustomRoutineDefinition.self, from: JSONSerialization.data(withJSONObject: document))
        XCTAssertEqual(decoded, original)
        XCTAssertTrue(decoded.circuits.isEmpty)
    }

    func testCircuitValidationRejectsBrokenMembershipCountsAndRecovery() {
        var draft = CustomRoutineDraft(editing: repeatedDefinition())
        draft.updateSet(.init(id: "finish-set", stepIDs: ["finish"], repeatCount: 1))
        let invalidCircuits: [(CustomRoutineCircuit, CustomRoutineValidationIssue)] = [
            (.init(setIDs: ["repeat"], repeatCount: 0), .invalidCircuitRepeatCount(circuitIndex: 0)),
            (.init(setIDs: ["repeat"], repeatCount: 101), .invalidCircuitRepeatCount(circuitIndex: 0)),
            (.init(setIDs: ["repeat"], restBetweenRounds: -1), .invalidCircuitRest(circuitIndex: 0)),
            (.init(setIDs: ["repeat"], restBetweenRounds: .infinity), .invalidCircuitRest(circuitIndex: 0)),
            (.init(setIDs: ["repeat"], restBetweenRounds: .nan), .invalidCircuitRest(circuitIndex: 0)),
            (.init(setIDs: []), .invalidCircuitSets(circuitIndex: 0)),
            (.init(setIDs: ["missing"]), .invalidCircuitSets(circuitIndex: 0)),
            (.init(setIDs: ["repeat", "repeat"]), .invalidCircuitSets(circuitIndex: 0)),
            (.init(setIDs: ["finish-set", "repeat"]), .invalidCircuitSets(circuitIndex: 0))
        ]
        for (circuit, expected) in invalidCircuits {
            draft.circuits = [circuit]
            XCTAssertTrue(CustomRoutineValidator.circuitIssues(for: draft.definition()).contains(expected))
        }
        draft.circuits = [
            .init(id: "same", setIDs: ["repeat"]),
            .init(id: "same", setIDs: ["repeat", "finish-set"])
        ]
        XCTAssertEqual(CustomRoutineValidator.circuitIssues(for: draft.definition()), [
            .duplicateCircuitID(circuitIndex: 1), .overlappingCircuitSets(circuitIndex: 1)
        ])
        draft.circuits = [.init(setIDs: ["repeat", "finish-set"])]
        draft.steps.insert(draft.steps[0], at: 2)
        draft.steps[2].id = "ungrouped-gap"
        XCTAssertEqual(CustomRoutineValidator.circuitIssues(for: draft.definition()), [.invalidCircuitSets(circuitIndex: 0)])
    }

    func testInvalidCircuitCannotOverwriteSavedRoutine() throws {
        let suite = ownedRoutineSuiteName()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = CustomRoutineStore(defaults: defaults)
        var draft = CustomRoutineDraft(editing: repeatedDefinition())
        draft.updateCircuit(.init(id: "circuit", setIDs: ["repeat"], repeatCount: 2, restBetweenRounds: 180))
        try store.save(draft.definition())
        let savedBytes = defaults.data(forKey: CustomRoutineStore.defaultKey)
        draft.circuits[0].restBetweenRounds = -1
        XCTAssertThrowsError(try store.save(draft.definition()))
        XCTAssertEqual(defaults.data(forKey: CustomRoutineStore.defaultKey), savedBytes)
        XCTAssertEqual(store.routines[0].circuits[0].restBetweenRounds, 180)
    }

    func testCircuitPersistsMembershipAfterCompoundStepNormalization() throws {
        let suite = ownedRoutineSuiteName()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let compound = WorkoutStepDefinition(
            id: "compound", title: "Hang", instruction: "", accessory: "", duration: 12, phase: .hang,
            segments: [
                .init(kind: .work, target: .requirements([.kind(.jug)]), timing: .fixed, duration: 8),
                .init(kind: .rest, target: nil, timing: .fixed, duration: 4)
            ]
        )
        let definition = CustomRoutineDefinition(
            id: "custom.compound-circuit", title: "Compound circuit", subtitle: "", difficulty: nil,
            category: nil, tags: [], targetMode: .generic,
            steps: [compound, repeatedDefinition().steps[2]],
            sets: [.init(id: "work", stepIDs: ["compound"], repeatCount: 3),
                   .init(id: "finish", stepIDs: ["finish"], repeatCount: 1)],
            circuits: [.init(id: "circuit", setIDs: ["work", "finish"], repeatCount: 2, restBetweenRounds: 30)]
        )
        let store = CustomRoutineStore(defaults: defaults)
        try store.save(definition)
        let saved = try XCTUnwrap(CustomRoutineStore(defaults: defaults).routines.first)
        XCTAssertEqual(saved.steps.map(\.id), ["compound.segment-1", "compound.segment-2", "finish"])
        XCTAssertEqual(saved.sets[0].stepIDs, ["compound.segment-1", "compound.segment-2"])
        XCTAssertEqual(saved.circuits, definition.circuits)
        let plan = try store.plan(for: saved)
        XCTAssertEqual(plan.steps.map(\.duration), [8, 4, 8, 4, 8, 4, 10, 30, 8, 4, 8, 4, 8, 4, 10])
        XCTAssertEqual(plan.duration, 122)
        XCTAssertEqual(Set(plan.steps.map(\.id)).count, 15)
    }

    private func circuitDefinition(rounds: Int) -> CustomRoutineDefinition {
        CustomRoutineDefinition(
            id: "custom.circuit-repeaters", title: "My repeaters", subtitle: "", difficulty: nil,
            category: nil, tags: [], targetMode: .generic,
            steps: [
                WorkoutStepDefinition(id: "hang", title: "Hang", instruction: "Pain free", accessory: "", duration: 7,
                    phase: .hang, segments: [.init(kind: .work,
                        target: .requirements([.edge(depth: .range(.init(minimum: 25, maximum: 25)))]),
                        timing: .fixed, duration: 7)], gripType: .halfCrimp),
                WorkoutStepDefinition(id: "rest", title: "Rest", instruction: "", accessory: "", duration: 3,
                    phase: .rest, segments: [.init(kind: .rest, target: nil, timing: .fixed, duration: 3)])
            ],
            sets: [.init(id: "repeaters", stepIDs: ["hang", "rest"], repeatCount: 6)],
            circuits: [.init(id: "circuit", setIDs: ["repeaters"], repeatCount: rounds, restBetweenRounds: 180)]
        )
    }

    func testSavedGripAndFingerChoiceReachPlaybackAfterReload() throws {
        let suite = ownedRoutineSuiteName()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let exact = try XCTUnwrap(FingerConfiguration(engagedFingers: [.middle, .ring]))
        let countOnly = try XCTUnwrap(FingerConfiguration(count: 3))
        for fingers in [exact, countOnly] {
            let definition = CustomRoutineDefinition(
                id: "custom.grip-cue-review", title: "Grip cue review", subtitle: "",
                difficulty: nil, category: nil, tags: [], targetMode: .generic,
                steps: [WorkoutStepDefinition(
                    id: "hang", title: "Hang", instruction: "", accessory: "", duration: 10,
                    phase: .hang,
                    segments: [.init(kind: .work, target: .requirements([.kind(.edge)]), timing: .fixed, duration: 10)],
                    gripType: .halfCrimp, fingerConfiguration: fingers
                )]
            )
            let store = CustomRoutineStore(defaults: defaults)
            try store.save(definition)
            let reloaded = CustomRoutineStore(defaults: defaults)
            let saved = try XCTUnwrap(reloaded.routines.first)
            XCTAssertEqual(saved.steps.first?.gripType, .halfCrimp)
            XCTAssertEqual(saved.steps.first?.fingerConfiguration, fingers)
            let plan = try reloaded.plan(for: saved)
            let step = try XCTUnwrap(plan.steps.first)
            XCTAssertEqual(step.gripType, .halfCrimp)
            XCTAssertEqual(step.fingerConfiguration, fingers)
            let cue = WorkoutHoldCuePolicy.resolve(step: step, hold: nil, on: BoardCatalog.defaultBoard)
            XCTAssertEqual(cue?.gripType, .halfCrimp)
            XCTAssertEqual(cue?.fingerConfiguration, fingers)
        }
    }

    /// Checks complete work/rest playback, unique identities, timing, and persistence at repeat-count bounds.
    func testHangRestSetCanBeTheEntireRoutineAndRetainsEveryRecovery() throws {
        let suite = ownedRoutineSuiteName()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        for count in [1, 6, 100] {
            var draft = CustomRoutineDraft(editing: repeatedDefinition(count: count))
            draft.removeSteps(at: IndexSet(integer: 2))
            let definition = draft.definition()
            XCTAssertNil(CustomRoutineValidator.terminalRestIssue(for: definition))
            XCTAssertTrue(CustomRoutineEditorView.localValidationIssues(for: definition).isEmpty)

            let store = CustomRoutineStore(defaults: defaults)
            try store.save(definition)
            let reloaded = CustomRoutineStore(defaults: defaults)
            let saved = try XCTUnwrap(reloaded.routines.first)
            XCTAssertEqual(saved.steps.map(\.id), ["hang", "rest"])
            XCTAssertEqual(saved.sets, definition.sets)

            let plan = try reloaded.plan(for: saved)
            XCTAssertEqual(plan.steps.map(\.phase), Array(repeating: [WorkoutPhase.hang, .rest], count: count).flatMap { $0 })
            XCTAssertEqual(plan.steps.map(\.duration), Array(repeating: [10.0, 3.0], count: count).flatMap { $0 })
            XCTAssertEqual(plan.steps.map(\.number), Array(1...(count * 2)))
            XCTAssertEqual(Set(plan.steps.map(\.id)).count, count * 2)
            XCTAssertEqual(plan.steps.map(\.duration).reduce(0, +), Double(count * 13))
            XCTAssertEqual(plan.steps.last?.phase, .rest)
            XCTAssertTrue(plan.steps.last?.workRequirements.isEmpty == true)
            let timeline = WorkoutTimeline(steps: plan.steps)
            for repetition in 0..<count {
                XCTAssertEqual(timeline.step(at: Double(repetition * 13))?.phase, .hang)
                XCTAssertEqual(timeline.step(at: Double(repetition * 13 + 10))?.phase, .rest)
            }
            XCTAssertEqual(timeline.duration, Double(count * 13))
            XCTAssertEqual(timeline.step(at: timeline.duration - 1)?.phase, .rest)
        }
    }

    /// Checks that grouping rest-only rows cannot bypass the final-work validation rule.
    func testRestOnlySetDoesNotBypassTerminalRestValidation() {
        var draft = CustomRoutineDraft(editing: repeatedDefinition())
        draft.removeSteps(at: IndexSet(integer: 2))
        draft.steps[0].phase = .rest
        draft.steps[0].targets = []
        XCTAssertEqual(CustomRoutineValidator.terminalRestIssue(for: draft.definition()), .terminalRestStep)
    }

    /// Checks that saved patterns remain editable once while playback expands every declared repetition.
    func testRepeatRangePersistsAndReopensWithoutExpandingEditableSteps() throws {
        let suite = ownedRoutineSuiteName()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let definition = repeatedDefinition(count: 6)
        let store = CustomRoutineStore(defaults: defaults)

        try store.save(definition)
        let saved = try XCTUnwrap(store.routines.first)
        XCTAssertEqual(saved.steps.map(\.id), ["hang", "rest", "finish"])
        XCTAssertEqual(saved.sets, definition.sets)
        let reloaded = CustomRoutineStore(defaults: defaults)
        XCTAssertEqual(reloaded.routines, [saved])
        XCTAssertEqual(CustomRoutineDraft(editing: saved).definition(), saved)

        let plan = try reloaded.plan(for: saved)
        XCTAssertEqual(plan.steps.map(\.phase), Array(repeating: [WorkoutPhase.hang, .rest], count: 6).flatMap { $0 } + [.hang])
        XCTAssertEqual(plan.steps.map(\.duration), Array(repeating: [10.0, 3.0], count: 6).flatMap { $0 } + [10])
        XCTAssertEqual(plan.steps.map(\.number), Array(1...13))
        XCTAssertEqual(Set(plan.steps.map(\.id)).count, 13)
        XCTAssertEqual(plan.steps.map(\.duration).reduce(0, +), 88)
        XCTAssertTrue(plan.steps.filter { $0.phase == .rest }.allSatisfy { $0.workRequirements.isEmpty })
        XCTAssertTrue(plan.steps.filter { $0.phase != .rest }.allSatisfy { $0.workRequirements == [.kind(.jug, selection: .bilateralPair)] })

        var edited = CustomRoutineDraft(editing: saved)
        var set = saved.sets[0]
        set.repeatCount = 2
        edited.updateSet(set)
        try reloaded.save(edited.definition())
        XCTAssertEqual(try reloaded.plan(for: reloaded.routines[0]).steps.count, 5)
    }

    /// Checks that set counts remain independent of stopwatch timing and loaded-lift repetitions.
    func testSingleStepRepeatRetainsStopwatchAndLiftRepetitionsIndependently() throws {
        let suite = ownedRoutineSuiteName()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let lift = WorkoutStepDefinition(
            id: "lift", title: "Lift", instruction: "", accessory: "", duration: 30, phase: .hang,
            segments: [.init(kind: .work, target: .fromLegacyTargets([.kind(.jug)]), timing: .stopwatch, duration: nil)],
            handUse: .single, side: .right, action: .loadedLift, repetitions: 3, externalLoadKGF: 5
        )
        let definition = CustomRoutineDefinition(
            id: "custom.repeat-lift", title: "Lift", subtitle: "", difficulty: nil, category: nil,
            tags: [], targetMode: .generic, steps: [lift],
            sets: [.init(stepIDs: [lift.id], repeatCount: 4)]
        )
        let store = CustomRoutineStore(defaults: defaults)
        try store.save(definition)
        let plan = try store.plan(for: store.routines[0])

        XCTAssertEqual(plan.steps.count, 4)
        XCTAssertEqual(Set(plan.steps.map(\.id)).count, 4)
        for step in plan.steps {
            XCTAssertEqual(step.segments.first?.timing, .stopwatch)
            XCTAssertNil(step.segments.first?.duration)
            XCTAssertEqual(step.handUse, .single)
            XCTAssertEqual(step.side, .right)
            XCTAssertEqual(step.action, .loadedLift)
            XCTAssertEqual(step.repetitions, 3)
            XCTAssertEqual(step.externalLoadKGF, 5)
        }
    }

    /// Checks compatibility with older routine documents that have no set metadata.
    func testSavedDefinitionWithoutSetsStillLoads() throws {
        let original = repeatedDefinition(count: 1)
        var document = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        document.removeValue(forKey: "sets")
        let decoded = try JSONDecoder().decode(CustomRoutineDefinition.self, from: JSONSerialization.data(withJSONObject: document))

        XCTAssertEqual(decoded.steps, original.steps)
        XCTAssertTrue(decoded.sets.isEmpty)
    }

    /// Checks legacy repeatGroups loading and a lossless save using only the current sets key.
    func testLegacySetsLoadAndResaveWithoutLosingRepetitions() throws {
        let suite = ownedRoutineSuiteName()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let original = repeatedDefinition(count: 6)
        var document = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        document["repeatGroups"] = document.removeValue(forKey: "sets")
        defaults.set(try JSONSerialization.data(withJSONObject: ["routines": [document]]), forKey: CustomRoutineStore.defaultKey)

        let store = CustomRoutineStore(defaults: defaults)
        let loaded = try XCTUnwrap(store.routines.first)
        XCTAssertEqual(loaded, original)
        XCTAssertNil(store.persistenceError)
        XCTAssertEqual(try store.plan(for: loaded).steps.count, 13)
        try store.save(loaded)

        let savedBytes = try XCTUnwrap(defaults.data(forKey: CustomRoutineStore.defaultKey))
        let library = try XCTUnwrap(JSONSerialization.jsonObject(with: savedBytes) as? [String: Any])
        let saved = try XCTUnwrap((library["routines"] as? [[String: Any]])?.first)
        XCTAssertNotNil(saved["sets"])
        XCTAssertNil(saved["repeatGroups"])
        XCTAssertEqual(CustomRoutineStore(defaults: defaults).routines, [loaded])
    }

    /// Checks invalid counts, nonconsecutive membership, duplicate set identities, and overlaps.
    func testSetValidationRejectsInvalidCountsRangesAndOverlaps() {
        let invalidSets: [(CustomRoutineSet, CustomRoutineValidationIssue)] = [
            (.init(stepIDs: ["hang"], repeatCount: 0), .invalidSetRepeatCount(setIndex: 0)),
            (.init(stepIDs: ["hang"], repeatCount: 101), .invalidSetRepeatCount(setIndex: 0)),
            (.init(stepIDs: []), .invalidSetSteps(setIndex: 0)),
            (.init(stepIDs: ["unknown"]), .invalidSetSteps(setIndex: 0)),
            (.init(stepIDs: ["hang", "finish"]), .invalidSetSteps(setIndex: 0)),
            (.init(stepIDs: ["rest", "hang"]), .invalidSetSteps(setIndex: 0)),
            (.init(stepIDs: ["hang", "hang"]), .invalidSetSteps(setIndex: 0))
        ]
        for (set, expected) in invalidSets {
            XCTAssertTrue(CustomRoutineValidator.setIssues(for: repeatedDefinition(sets: [set])).contains(expected))
        }
        let overlapping = repeatedDefinition(sets: [
            .init(id: "same", stepIDs: ["hang", "rest"]),
            .init(id: "same", stepIDs: ["rest", "finish"])
        ])
        XCTAssertEqual(CustomRoutineValidator.setIssues(for: overlapping), [
            .duplicateSetID(setIndex: 1), .overlappingSetSteps(setIndex: 1)
        ])
    }

    /// Checks that a rejected repeat count leaves the previously saved routine and bytes intact.
    func testInvalidRepeatsCannotOverwriteASavedRoutine() throws {
        let suite = ownedRoutineSuiteName()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = CustomRoutineStore(defaults: defaults)
        try store.save(repeatedDefinition(count: 2))
        let savedBytes = defaults.data(forKey: CustomRoutineStore.defaultKey)

        XCTAssertThrowsError(try store.save(repeatedDefinition(count: Int.max)))
        XCTAssertEqual(defaults.data(forKey: CustomRoutineStore.defaultKey), savedBytes)
        XCTAssertEqual(store.routines[0].sets[0].repeatCount, 2)
    }

    /// Checks that compound normalization remaps set members without losing adjacent simple-step identities.
    func testMixedSetPreservesSimpleAndExpandedCompoundIDsAfterReload() throws {
        let suite = ownedRoutineSuiteName()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let simple = repeatedDefinition().steps[0]
        let finish = repeatedDefinition().steps[2]
        let compound = WorkoutStepDefinition(
            id: "compound", title: "Hang", instruction: "", accessory: "", duration: 12, phase: .hang,
            segments: [
                .init(kind: .work, target: .fromLegacyTargets([.kind(.jug)]), timing: .fixed, duration: 8),
                .init(kind: .rest, target: nil, timing: .fixed, duration: 4)
            ]
        )
        let definition = CustomRoutineDefinition(
            id: "custom.mixed-repeat", title: "Mixed", subtitle: "", difficulty: nil, category: nil,
            tags: [], targetMode: .generic, steps: [simple, compound, finish],
            sets: [.init(id: "repeat", stepIDs: [simple.id, compound.id], repeatCount: 2)]
        )
        let store = CustomRoutineStore(defaults: defaults)
        try store.save(definition)
        let reloaded = CustomRoutineStore(defaults: defaults)
        let saved = try XCTUnwrap(reloaded.routines.first)

        XCTAssertEqual(saved.steps.map(\.id), ["hang", "compound.segment-1", "compound.segment-2", "finish"])
        XCTAssertEqual(saved.sets, [
            .init(id: "repeat", stepIDs: ["hang", "compound.segment-1", "compound.segment-2"], repeatCount: 2)
        ])
        XCTAssertEqual(CustomRoutineDraft(editing: saved).definition(), saved)
        let plan = try reloaded.plan(for: saved)
        XCTAssertEqual(plan.steps.map(\.duration), [10, 8, 4, 10, 8, 4, 10])
        XCTAssertEqual(plan.steps.map(\.phase), [.hang, .hang, .rest, .hang, .hang, .rest, .hang])
        XCTAssertEqual(Set(plan.steps.map(\.id)).count, 7)
    }

    /// Checks that a repeated compound row becomes one editable canonical pattern on save.
    func testRepeatingCompoundStepKeepsCanonicalRangeEditable() throws {
        let suite = ownedRoutineSuiteName()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let compound = WorkoutStepDefinition(
            id: "compound", title: "Hang", instruction: "", accessory: "", duration: 12, phase: .hang,
            segments: [
                .init(kind: .work, target: .fromLegacyTargets([.kind(.jug)]), timing: .fixed, duration: 8),
                .init(kind: .rest, target: nil, timing: .fixed, duration: 4)
            ]
        )
        let definition = CustomRoutineDefinition(
            id: "custom.compound-repeat", title: "Repeat", subtitle: "", difficulty: nil, category: nil,
            tags: [], targetMode: .generic, steps: [compound, repeatedDefinition().steps[2]],
            sets: [.init(id: "repeat", stepIDs: ["compound"], repeatCount: 3)]
        )
        let store = CustomRoutineStore(defaults: defaults)
        try store.save(definition)
        let saved = store.routines[0]

        XCTAssertEqual(saved.steps.map(\.id), ["compound.segment-1", "compound.segment-2", "finish"])
        XCTAssertEqual(saved.sets, [.init(id: "repeat", stepIDs: ["compound.segment-1", "compound.segment-2"], repeatCount: 3)])
        XCTAssertEqual(CustomRoutineDraft(editing: saved).definition(), saved)
        XCTAssertEqual(try store.plan(for: saved).steps.map(\.duration), [8, 4, 8, 4, 8, 4, 10])
    }

    /// Creates a literal work/rest pattern and trailing work row for persistence and expansion tests.
    private func repeatedDefinition(count: Int = 2, sets: [CustomRoutineSet]? = nil) -> CustomRoutineDefinition {
        CustomRoutineDefinition(
            id: "custom.repeated", title: "Repeated", subtitle: "", difficulty: nil, category: nil,
            tags: [], targetMode: .generic,
            steps: [
                WorkoutStepDefinition(id: "hang", title: "Hang", instruction: "", accessory: "", duration: 10, phase: .hang,
                    segments: [.init(kind: .work, target: .fromLegacyTargets([.kind(.jug)]), timing: .fixed, duration: 10)]),
                WorkoutStepDefinition(id: "rest", title: "Rest", instruction: "", accessory: "", duration: 3, phase: .rest,
                    segments: [.init(kind: .rest, target: nil, timing: .fixed, duration: 3)]),
                WorkoutStepDefinition(id: "finish", title: "Finish", instruction: "", accessory: "", duration: 10, phase: .hang,
                    segments: [.init(kind: .work, target: .fromLegacyTargets([.kind(.jug)]), timing: .fixed, duration: 10)])
            ],
            sets: sets ?? [.init(id: "repeat", stepIDs: ["hang", "rest"], repeatCount: count)]
        )
    }

    func testStoreDeletesFormerStorageKeysWithoutDecoding() throws {
        let suite = "CustomRoutineStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let formerPayload = try JSONEncoder().encode(
            CustomRoutineLibrary(routines: [genericDefinition(id: "custom.former-key")])
        )
        for key in CustomRoutineStore.legacyKeys {
            defaults.set(formerPayload, forKey: key)
        }

        let store = CustomRoutineStore(defaults: defaults)

        XCTAssertTrue(store.routines.isEmpty)
        XCTAssertTrue(CustomRoutineStore.legacyKeys.allSatisfy {
            defaults.object(forKey: $0) == nil
        })
    }

    func testCustomRoutineLibraryEncodingContainsOnlyRoutines() throws {
        let data = try JSONEncoder().encode(CustomRoutineLibrary(routines: []))
        let document = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )

        XCTAssertEqual(Set(document.keys), ["routines"])
        XCTAssertNil(document["schemaVersion"])
    }

    func testCustomRoutineSegmentsEncodeOnlyPluralTargets() throws {
        let segment = WorkoutSegmentDefinition(
            kind: .work,
            target: .fromLegacyTargets([.kind(.edge)]),
            timing: .fixed,
            duration: 10
        )
        let routine = CustomRoutineDefinition(
            id: "custom.segment-shape",
            title: "Segment shape",
            subtitle: "",
            difficulty: nil,
            category: nil,
            tags: [],
            targetMode: .generic,
            steps: [WorkoutStepDefinition(
                id: "hang",
                title: "Edge hang",
                instruction: "Hang.",
                accessory: "10s",
                duration: 10,
                phase: .hang,
                segments: [segment]
            )]
        )
        let data = try JSONEncoder().encode(CustomRoutineLibrary(routines: [routine]))
        let document = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        let routines = try XCTUnwrap(document["routines"] as? [[String: Any]])
        let steps = try XCTUnwrap(routines[0]["steps"] as? [[String: Any]])
        let segments = try XCTUnwrap(steps[0]["segments"] as? [[String: Any]])

        let target = try XCTUnwrap(segments[0]["target"] as? [String: Any])
        XCTAssertEqual(target["kind"] as? String, "requirements")
        XCTAssertEqual(
            target["requirements"] as? [[String: String]],
            [["kind": "edge", "selection": "single"]]
        )
        XCTAssertNil(segments[0]["targets"])
    }

    func testCustomRoutineLibraryRejectsFormerSchemaVersionField() {
        XCTAssertThrowsError(
            try JSONDecoder().decode(
                CustomRoutineLibrary.self,
                from: Data(#"{"schemaVersion":1,"routines":[]}"#.utf8)
            )
        )
    }

    func testCompactIIPocketsExposeCapacityWithDistinctGripSemantics() throws {
        let twoFingerPocket = try XCTUnwrap(
            BoardCatalog.defaultBoard.contacts.first { $0.id == "pocket-29-two-left" }
        )
        let threeFingerPocket = try XCTUnwrap(
            BoardCatalog.defaultBoard.contacts.first { $0.id == "pocket-29-three-left" }
        )
        let fourFingerPocket = try XCTUnwrap(
            BoardCatalog.defaultBoard.contacts.first { $0.id == "pocket-29-four-center" }
        )

        XCTAssertEqual(twoFingerPocket.fingerCapacity, 2)
        XCTAssertEqual(threeFingerPocket.fingerCapacity, 3)
        XCTAssertEqual(fourFingerPocket.fingerCapacity, 4)
        XCTAssertEqual(twoFingerPocket.gripTypes, [.twoFingerPocket])
        XCTAssertEqual(threeFingerPocket.gripTypes, [.threeFingerPocket])
        XCTAssertEqual(fourFingerPocket.gripTypes, [.fourFingerPocket])
    }

    func testPocketCapacityDoesNotManufacturePhysicalFeatures() {
        let oneFingerPocket = PhysicalContact(
            id: "one-finger",
            name: "One finger",
            kind: .pocket,
            fingerCapacity: 1
        )
        let fourFingerPocket = PhysicalContact(
            id: "four-finger",
            name: "Four finger",
            kind: .pocket,
            fingerCapacity: 4
        )

        XCTAssertEqual(oneFingerPocket.fingerCapacity, 1)
        XCTAssertNil(oneFingerPocket.shape)
        XCTAssertEqual(fourFingerPocket.fingerCapacity, 4)
        XCTAssertNil(fourFingerPocket.shape)
    }

    func testPlanResolutionRetainsExactFingerConfiguration() throws {
        let expectedConfiguration = try XCTUnwrap(FingerConfiguration(engagedFingers: [.index]))
        let step = WorkoutStepDefinition(
            id: "exact-finger-step",
            title: "One-finger hang",
            instruction: "Hang with the index finger.",
            accessory: "10s",
            duration: 10,
            phase: .hang,
            gripType: .openHand,
            fingerConfiguration: expectedConfiguration,
            activeDuration: 10
        )
        let library = PlanLibraryDefinition(
            metadata: PlanLibraryMetadata(
                id: "exact-finger-library",
                title: "Exact fingers",
                generatedAt: "2026-08-07"
            ),
            blocks: [WorkoutBlockDefinition(id: "exact-finger-block", steps: [step])],
            plans: [
                PlanDefinition(
                    id: "exact-finger-plan",
                    metadata: PlanMetadata(
                        title: "Exact fingers",
                        subtitle: "",
                        level: "Test",
                        sourceLabel: "Created in Hang Ten",
                        sourceURL: nil,
                        provenance: .custom
                    ),
                    boardID: nil,
                    blocks: [WorkoutBlockReference(blockID: "exact-finger-block")]
                )
            ]
        )

        let resolved = try PlanDefinitionResolver(library: library).resolve(library.plans[0])

        XCTAssertEqual(resolved.steps.map(\.fingerConfiguration), [expectedConfiguration])
    }

    func testBoardSpecificDefinitionRoundTripsAndResolvesToTrainingPlan() throws {
        let suite = "CustomRoutineStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let definition = CustomRoutineDefinition(
            id: "custom.board",
            title: "Edge strength",
            subtitle: "Short edge work",
            difficulty: "Advanced",
            category: "strength",
            tags: ["custom", "edges"],
            targetMode: .boardSpecific(boardID: BoardCatalog.defaultBoard.id),
            steps: [
                WorkoutStepDefinition(
                    id: "step-1",
                    title: "Hang",
                    instruction: "Hang from the 19 mm edges.",
                    accessory: "10s",
                    duration: 10,
                    phase: .hang,
                    segments: [
                        WorkoutSegmentDefinition(
                            kind: .work,
                            target: .fromLegacyTargets([.kind(.edge)]),
                            timing: .fixed,
                            duration: 10
                        )
                    ],
                    gripType: .halfCrimp,
                    activeDuration: 10
                )
            ]
        )
        let store = CustomRoutineStore(defaults: defaults)

        try store.save(definition)

        let persistedData = try XCTUnwrap(defaults.data(forKey: CustomRoutineStore.defaultKey))
        let persistedDocument = try XCTUnwrap(
            JSONSerialization.jsonObject(with: persistedData) as? [String: Any]
        )
        let persisted = try XCTUnwrap(store.routines.first)
        let reloaded = CustomRoutineStore(defaults: defaults)

        XCTAssertEqual(Set(persistedDocument.keys), ["routines"])
        XCTAssertEqual(reloaded.routines, [persisted])
        XCTAssertEqual(persisted.steps.map(\.id), ["step-1"])
        XCTAssertEqual(persisted.steps.map { $0.segments.count }, [1])
        let plan = try reloaded.plan(for: persisted)
        XCTAssertEqual(plan.id, definition.id)
        XCTAssertEqual(plan.title, definition.title)
        XCTAssertEqual(plan.steps[0].workRequirements, [.kind(.edge, selection: .bilateralPair)])
        XCTAssertEqual(plan.provenance, .custom)
        XCTAssertNil(plan.sourceURL)
    }

    func testGenericDefinitionRequiresTargetsThatResolveOnARegisteredBoard() throws {
        let definition = CustomRoutineDefinition(
            id: "custom.generic",
            title: "Generic edge work",
            subtitle: "",
            difficulty: nil,
            category: nil,
            tags: [],
            targetMode: .generic,
            steps: [
                WorkoutStepDefinition(
                    id: "step-1",
                    title: "Edge hang",
                    instruction: "Hang.",
                    accessory: "10s",
                    duration: 10,
                    phase: .hang,
                    segments: [
                        WorkoutSegmentDefinition(
                            kind: .work,
                            target: .fromLegacyTargets([.kind(.edge)]),
                            timing: .fixed,
                            duration: 10
                        )
                    ],
                    activeDuration: 10
                )
            ]
        )

        XCTAssertTrue(CustomRoutineValidator.issues(for: definition, availableBoards: BoardCatalog.all).isEmpty)
    }

    func testDoubleHandCustomStepAcceptsTwoPortableBoardContacts() throws {
        let board = try XCTUnwrap(
            BoardCatalog.all.first { $0.id == "frictitious.port-a-board" }
        )
        let definition = CustomRoutineDefinition(
            id: "custom.port-a-board-double",
            title: "Portable double",
            subtitle: "",
            difficulty: nil,
            category: nil,
            tags: [],
            targetMode: .boardSpecific(boardID: board.id),
            steps: [
                WorkoutStepDefinition(
                    id: "step-1",
                    title: "Two-hand pull",
                    instruction: "",
                    accessory: "",
                    duration: 10,
                    phase: .pull,
                    handUse: .double,
                    side: .both
                )
            ]
        )

        let issues = CustomRoutineValidator.issues(
            for: definition,
            availableBoards: [board]
        )

        XCTAssertFalse(issues.contains(.unresolvableTargets(stepIndex: 0)))
    }

    func testSaveAndResolveAllowsEmptyOptionalSubtitle() throws {
        let suite = "CustomRoutineStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let definition = genericDefinition(id: "custom.empty-subtitle")
        let store = CustomRoutineStore(defaults: defaults)

        try store.save(definition)

        let persisted = try XCTUnwrap(store.routines.first)
        let plan = try store.plan(for: persisted)

        XCTAssertEqual(plan.id, definition.id)
        XCTAssertEqual(plan.title, definition.title)
        XCTAssertEqual(plan.subtitle, "")
        XCTAssertEqual(plan.provenance, .custom)
    }

    func testValidationRejectsBlankNameMissingTargetsAndInvalidDuration() {
        let definition = CustomRoutineDefinition(
            id: "custom.invalid",
            title: "   ",
            subtitle: "",
            difficulty: nil,
            category: nil,
            tags: [],
            targetMode: .boardSpecific(boardID: BoardCatalog.defaultBoard.id),
            steps: [
                WorkoutStepDefinition(
                    id: "step-1",
                    title: "Hang",
                    instruction: "Hang.",
                    accessory: "",
                    duration: 0,
                    phase: .hang)
            ]
        )

        let issues = CustomRoutineValidator.issues(for: definition, availableBoards: BoardCatalog.all)

        XCTAssertTrue(issues.contains(.emptyTitle))
        XCTAssertTrue(issues.contains(.invalidDuration(stepIndex: 0)))
        XCTAssertTrue(issues.contains(.missingTargets(stepIndex: 0)))
    }

    func testCorruptStoredDataLoadsEmptyAndPublishesPersistenceError() throws {
        let suite = "CustomRoutineStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data("not-json".utf8), forKey: CustomRoutineStore.defaultKey)

        let store = CustomRoutineStore(defaults: defaults)

        XCTAssertTrue(store.routines.isEmpty)
        XCTAssertNotNil(store.persistenceError)
    }

    func testLoadKeepsTheFirstPersistedRoutineForEachDuplicateIDAndWarns() throws {
        let suite = "CustomRoutineStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = genericDefinition(id: "custom.duplicate", subtitle: "First")
        let duplicate = genericDefinition(id: "custom.duplicate", subtitle: "Second")
        defaults.set(
            try JSONEncoder().encode(CustomRoutineLibrary(routines: [first, duplicate])),
            forKey: CustomRoutineStore.defaultKey
        )

        let store = CustomRoutineStore(defaults: defaults)

        XCTAssertEqual(store.routines, [first])
        XCTAssertEqual(store.persistenceError, "Some custom routines could not be loaded.")
    }

    func testDeletingAnUnknownRoutineLeavesPersistedDataUntouched() throws {
        let suite = "CustomRoutineStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let persistedData = try JSONEncoder().encode(
            CustomRoutineLibrary(routines: [genericDefinition(id: "custom.persisted")])
        )
        defaults.set(persistedData, forKey: CustomRoutineStore.defaultKey)
        let store = CustomRoutineStore(defaults: defaults)

        try store.delete(id: "custom.unknown")

        XCTAssertEqual(defaults.data(forKey: CustomRoutineStore.defaultKey), persistedData)
    }

    func testSaveNormalizesOptionalMetadataAndDuplicateTags() throws {
        let suite = "CustomRoutineStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let definition = genericDefinition(
            subtitle: "  Short session  ",
            difficulty: "  ",
            category: "  strength ",
            tags: ["  Edges ", "edges", "Custom", " CUSTOM "]
        )
        let store = CustomRoutineStore(defaults: defaults)

        try store.save(definition)

        let saved = try XCTUnwrap(store.routines.first)
        XCTAssertEqual(saved.subtitle, "Short session")
        XCTAssertNil(saved.difficulty)
        XCTAssertEqual(saved.category, "strength")
        XCTAssertEqual(saved.tags, ["Edges", "Custom"])
    }

    func testSaveSplitsCommaSeparatedTagsInOrder() throws {
        let suite = "CustomRoutineStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let definition = genericDefinition(tags: [" edges, custom "])
        let store = CustomRoutineStore(defaults: defaults)

        try store.save(definition)

        XCTAssertEqual(store.routines.first?.tags, ["edges", "custom"])
    }

    func testValidationRejectsUnknownBoardForBoardSpecificRoutine() {
        let definition = CustomRoutineDefinition(
            id: "custom.unknown-board",
            title: "Unknown board",
            subtitle: "",
            difficulty: nil,
            category: nil,
            tags: [],
            targetMode: .boardSpecific(boardID: "unknown-board"),
            steps: [validStep(targets: [.kind(.edge)])]
        )

        let issues = CustomRoutineValidator.issues(for: definition, availableBoards: BoardCatalog.all)

        XCTAssertTrue(issues.contains(.unknownBoard(boardID: "unknown-board")))
    }

    func testValidationRejectsGenericTargetsThatCannotResolve() {
        let definition = genericDefinition(targets: [ContactRequirement(kind: .edge, shape: .flat)])
        let jugOnlyBoard = BoardRevision(
            id: "fixture.jug-only",
            revisionID: "test-fixture",
            manufacturer: "Fixture Maker",
            name: "Jug Only",
            subtitle: "A board without edges.",
            dimensions: "10 × 5",
            aspectRatio: 2,
            contacts: [
                PhysicalContact(
                    id: "fixture.jug",
                    name: "Fixture jug",
                    kind: .jug
                )
            ],
            productURL: URL(string: "https://example.com/jug-only")!,
            photoAssetName: nil
        )

        let issues = CustomRoutineValidator.issues(for: definition, availableBoards: [jugOnlyBoard])

        XCTAssertTrue(issues.contains(.unresolvableSegmentTargets(stepIndex: 0, segmentIndex: 0)))
    }

    func testSaveRejectsRoutineWhoseImplicitNormalizedStepsEndInRest() throws {
        let suite = "CustomRoutineStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let definition = CustomRoutineDefinition(
            id: "custom.trailing-rest",
            title: "Trailing rest",
            subtitle: "",
            difficulty: nil,
            category: nil,
            tags: [],
            targetMode: .boardSpecific(boardID: BoardCatalog.defaultBoard.id),
            steps: [
                WorkoutStepDefinition(
                    id: "timed-work",
                    title: "Timed work",
                    instruction: "Hang, then rest.",
                    accessory: "8s hang · 4s rest",
                    duration: 12,
                    phase: .hang,
                    segments: [
                        WorkoutSegmentDefinition(
                            kind: .work,
                            target: .fromLegacyTargets([.kind(.edge)]),
                            timing: .fixed,
                            duration: 8
                        ),
                        WorkoutSegmentDefinition(
                            kind: .rest,
                            target: nil,
                            timing: .fixed,
                            duration: 4
                        )
                    ],
                    activeDuration: 8
                )
            ]
        )

        XCTAssertThrowsError(try CustomRoutineStore(defaults: defaults).save(definition)) { error in
            guard case .validationFailed([.terminalRestStep]) = error as? CustomRoutineStoreError else {
                return XCTFail("Expected terminal-rest validation failure, got \(error)")
            }
        }
    }

    func testSaveRejectsRoutineWhoseAuthoredStepsEndInRest() throws {
        let suite = "CustomRoutineStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let definition = CustomRoutineDefinition(
            id: "custom.explicit-trailing-rest",
            title: "Explicit trailing rest",
            subtitle: "",
            difficulty: nil,
            category: nil,
            tags: [],
            targetMode: .boardSpecific(boardID: BoardCatalog.defaultBoard.id),
            steps: [
                validStep(targets: [.kind(.edge)]),
                WorkoutStepDefinition(
                    id: "rest",
                    title: "Rest",
                    instruction: "",
                    accessory: "30s rest",
                    duration: 30,
                    phase: .rest,
                    segments: [
                        WorkoutSegmentDefinition(kind: .rest, target: nil, timing: .fixed, duration: 30)
                    ]
                )
            ]
        )

        XCTAssertThrowsError(try CustomRoutineStore(defaults: defaults).save(definition)) { error in
            guard case .validationFailed([.terminalRestStep]) = error as? CustomRoutineStoreError else {
                return XCTFail("Expected terminal-rest validation failure, got \(error)")
            }
        }
    }

    func testValidationAndSaveRejectRoutineWhoseCompoundStepEndsInRest() throws {
        let suite = "CustomRoutineStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let definition = CustomRoutineDefinition(
            id: "custom.compound-trailing-rest",
            title: "Compound trailing rest",
            subtitle: "",
            difficulty: nil,
            category: nil,
            tags: [],
            targetMode: .boardSpecific(boardID: BoardCatalog.defaultBoard.id),
            steps: [
                WorkoutStepDefinition(
                    id: "compound-trailing-rest",
                    title: "Compound trailing rest",
                    instruction: "Hang, then rest.",
                    accessory: "8s hang · 4s rest",
                    duration: 12,
                    phase: .hang,
                    segments: [
                        WorkoutSegmentDefinition(
                            kind: .work,
                            target: .fromLegacyTargets([.kind(.edge)]),
                            timing: .fixed,
                            duration: 8
                        ),
                        WorkoutSegmentDefinition(
                            kind: .rest,
                            target: nil,
                            timing: .fixed,
                            duration: 4
                        )
                    ]
                )
            ]
        )

        XCTAssertEqual(
            CustomRoutineValidator.issues(for: definition, availableBoards: BoardCatalog.all),
            [.terminalRestStep]
        )
        XCTAssertThrowsError(try CustomRoutineStore(defaults: defaults).save(definition)) { error in
            guard case .validationFailed([.terminalRestStep]) = error as? CustomRoutineStoreError else {
                return XCTFail("Expected terminal-rest validation failure, got \(error)")
            }
        }
    }

    func testFactualRequirementsUseTheSameGrammarInEveryRoutineMode() {
        let boardSpecific = CustomRoutineDefinition(
            id: "custom.board-mode-mismatch",
            title: "Board mismatch",
            subtitle: "",
            difficulty: nil,
            category: nil,
            tags: [],
            targetMode: .boardSpecific(boardID: BoardCatalog.defaultBoard.id),
            steps: [validStep(
                targets: [.kind(.jug)],
                segments: [
                    WorkoutSegmentDefinition(
                        kind: .work,
                        target: .fromLegacyTargets([.edge(depth: .category(.medium))]),
                        timing: .fixed,
                        duration: 10
                    )
                ]
            )]
        )
        let generic = genericDefinition(
            targets: [.kind(.edge)],
            segments: [
                WorkoutSegmentDefinition(
                    kind: .work,
                    target: .fromLegacyTargets([.kind(.edge)]),
                    timing: .fixed,
                    duration: 10
                )
            ]
        )

        let boardIssues = CustomRoutineValidator.issues(
            for: boardSpecific,
            availableBoards: BoardCatalog.all
        )
        let genericIssues = CustomRoutineValidator.issues(
            for: generic,
            availableBoards: BoardCatalog.all
        )

        XCTAssertFalse(boardIssues.contains(.targetModeMismatch(stepIndex: 0, segmentIndex: nil)))
        XCTAssertFalse(boardIssues.contains(.targetModeMismatch(stepIndex: 0, segmentIndex: 0)))
        XCTAssertFalse(genericIssues.contains(.targetModeMismatch(stepIndex: 0, segmentIndex: nil)))
        XCTAssertFalse(genericIssues.contains(.targetModeMismatch(stepIndex: 0, segmentIndex: 0)))
    }

    func testGenericModeRejectsExactContactIDsBeforePersistenceNormalization() {
        let definition = genericDefinition(
            targets: [ContactRequirement(contactID: "board-only-edge", kind: .edge, selection: .single)]
        )

        let issues = CustomRoutineValidator.issues(
            for: definition,
            availableBoards: BoardCatalog.all
        )

        XCTAssertTrue(issues.contains(.targetModeMismatch(stepIndex: 0, segmentIndex: 0)))
    }

    func testStoreNormalizesOlderGenericExactContactIDsOnLoad() throws {
        let suite = "CustomRoutineStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let storedDefinition = genericDefinition(
            targets: [ContactRequirement(contactID: "old-board-edge", kind: .edge, selection: .single)]
        )
        defaults.set(
            try JSONEncoder().encode(CustomRoutineLibrary(routines: [storedDefinition])),
            forKey: CustomRoutineStore.defaultKey
        )

        let store = CustomRoutineStore(defaults: defaults)

        XCTAssertNil(store.routines[0].steps[0].workRequirements[0].contactID)
        XCTAssertEqual(store.routines[0].steps[0].workRequirements[0].kind, .edge)
    }

    func testSaveAcceptsGenericEitherHandTarget() throws {
        let suite = "CustomRoutineStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let requirement = ContactRequirement(
            kind: .edge,
            depth: .range(.init(minimum: 14, maximum: 14)),
            handCapacity: 1,
            selection: .single
        )
        let definition = CustomRoutineDefinition(
            id: "custom.generic-either",
            title: "Generic either",
            subtitle: "",
            difficulty: nil,
            category: nil,
            tags: [],
            targetMode: .generic,
            steps: [WorkoutStepDefinition(
                id: "either", title: "Either", instruction: "Hang.", accessory: "",
                duration: 10, phase: .hang,
                segments: [
                    WorkoutSegmentDefinition(
                        kind: .work,
                        target: .fromLegacyTargets([requirement]),
                        timing: .fixed,
                        duration: 10
                    )
                ],
                handUse: .either, side: .both
            )]
        )

        let store = CustomRoutineStore(defaults: defaults)
        try store.save(definition)

        XCTAssertNil(store.routines.first?.steps.first?.workRequirements.first?.contactID)
    }

    func testLoadMigratesPlateauBlockerTargetsAndPreservesEditSaveRoundTrip() throws {
        let suite = ownedRoutineSuiteName()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            XCTAssertTrue(defaults.persistentDomain(forName: suite)?.isEmpty ?? true)
        }
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "plateau.lifting-edge"))
        let payload = legacyPlateauRoutinePayload()
        let historical = try JSONDecoder().decode(CustomRoutineLibrary.self, from: payload).routines[0]
        // Main d53c019c4 authored these exact one-hand targets, with no shape
        // or finger-capacity constraint, before the native configurations.
        XCTAssertEqual(historical.steps[0].workRequirements, [ContactRequirement(
            contactID: "blocker-edge-10", kind: .edge,
            depth: .range(.init(minimum: 10, maximum: 10)), handCapacity: 1
        )])
        XCTAssertEqual(historical.steps[2].workRequirements, [ContactRequirement(
            contactID: "blocker-edge-15", kind: .edge,
            depth: .range(.init(minimum: 15, maximum: 15)), handCapacity: 1
        )])
        defaults.set(payload, forKey: CustomRoutineStore.defaultKey)

        let store = CustomRoutineStore(defaults: defaults, availableBoards: [board])
        let loaded = try XCTUnwrap(store.routines.first)
        let expectedPayload = Data(String(decoding: payload, as: UTF8.self)
            .replacingOccurrences(of: "blocker-edge-10", with: "edge-18")
            .replacingOccurrences(of: "blocker-edge-15", with: "edge-18").utf8)
        let expected = try JSONDecoder().decode(CustomRoutineLibrary.self, from: expectedPayload).routines[0]
        XCTAssertNil(store.persistenceError)
        XCTAssertEqual(loaded, expected, "Migration must change only the retired contact identities")
        XCTAssertTrue(CustomRoutineValidator.issues(for: loaded, availableBoards: [board]).isEmpty)

        let plan = try store.plan(for: loaded)
        XCTAssertEqual(plan.boardID, board.id)
        for (index, depth) in [(0, 10), (2, 15)] {
            let step = plan.steps[index]
            let selection = try ContactResolver.resolveSelection(step.workRequirements, step: step, board: board)
            XCTAssertEqual(selection.contacts.map(\.id), ["edge-18"])
            XCTAssertEqual(selection.contacts.first?.depth, .range(.init(minimum: Double(depth), maximum: Double(depth))))
            XCTAssertEqual(selection.positionID, "depth-\(depth)mm")
            XCTAssertEqual(WorkoutHighlightResolver.presentationID(for: step, on: board), "depth-\(depth)mm")
        }
        let snapshots = try WorkoutActivityRecorder().segments(for: plan, on: board).compactMap {
            $0.target?.resolvedContactSnapshot
        }
        XCTAssertEqual(snapshots.map(\.contactIDs), [["edge-18"], ["edge-18"]])
        XCTAssertEqual(snapshots.map(\.positionID), ["depth-10mm", "depth-15mm"])

        var draft = CustomRoutineDraft(editing: loaded)
        XCTAssertEqual(draft.definition(), expected)
        draft.subtitle = "Edited saved subtitle"
        let edited = draft.definition()
        XCTAssertEqual(edited.steps, expected.steps)
        XCTAssertEqual(edited.tags, expected.tags)
        try store.save(edited)
        let reloaded = CustomRoutineStore(defaults: defaults, availableBoards: [board])
        let saved = try XCTUnwrap(reloaded.routines.first)
        XCTAssertEqual(saved, edited)
        XCTAssertNoThrow(try reloaded.plan(for: saved))
        XCTAssertEqual(defaults.data(forKey: CustomRoutineStore.defaultKey).map {
            String(decoding: $0, as: UTF8.self).contains("blocker-edge-")
        }, false)
    }

    func testLoadPinsHistoricPlateauDepthWhenTheSavedDepthIsAbsentOrBroad() throws {
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "plateau.lifting-edge"))
        let historical = try JSONDecoder().decode(
            CustomRoutineLibrary.self, from: legacyPlateauRoutinePayload()
        ).routines[0]
        let depthCases: [[HoldDepth?]] = [
            [nil, nil],
            [.range(.init(minimum: 0, maximum: 25)), .range(.init(minimum: 0, maximum: 25))]
        ]
        for depths in depthCases {
            let suite = ownedRoutineSuiteName()
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer {
                defaults.removePersistentDomain(forName: suite)
                XCTAssertTrue(defaults.persistentDomain(forName: suite)?.isEmpty ?? true)
            }
            var draft = CustomRoutineDraft(editing: historical)
            draft.steps[0].targets = [ContactRequirement(
                contactID: "blocker-edge-10", kind: .edge, depth: depths[0], handCapacity: 1
            )]
            draft.steps[2].targets = [ContactRequirement(
                contactID: "blocker-edge-15", kind: .edge, depth: depths[1], handCapacity: 1
            )]
            defaults.set(
                try JSONEncoder().encode(CustomRoutineLibrary(routines: [draft.definition()])),
                forKey: CustomRoutineStore.defaultKey
            )

            let store = CustomRoutineStore(defaults: defaults, availableBoards: [board])
            let loaded = try XCTUnwrap(store.routines.first)
            draft.steps[0].targets = [ContactRequirement(
                contactID: "edge-18", kind: .edge,
                depth: .range(.init(minimum: 10, maximum: 10)), handCapacity: 1
            )]
            draft.steps[2].targets = [ContactRequirement(
                contactID: "edge-18", kind: .edge,
                depth: .range(.init(minimum: 15, maximum: 15)), handCapacity: 1
            )]
            XCTAssertNil(store.persistenceError)
            XCTAssertEqual(loaded, draft.definition())
            let plan = try store.plan(for: loaded)
            for (index, depth) in [(0, 10), (2, 15)] {
                let step = plan.steps[index]
                let selection = try ContactResolver.resolveSelection(
                    step.workRequirements, step: step, board: board
                )
                XCTAssertEqual(selection.positionID, "depth-\(depth)mm")
                XCTAssertEqual(selection.contacts.first?.depth, .range(.init(
                    minimum: Double(depth), maximum: Double(depth)
                )))
            }
        }
    }

    func testLoadDoesNotMigrateContradictoryOrUnknownPlateauTargets() throws {
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "plateau.lifting-edge"))
        let historical = try JSONDecoder().decode(
            CustomRoutineLibrary.self, from: legacyPlateauRoutinePayload()
        ).routines[0]
        let tenMillimeters = HoldDepth.range(.init(minimum: 10, maximum: 10))
        let cases: [(String, ContactRequirement)] = [
            ("contradictory 10 mm depth", .init(
                contactID: "blocker-edge-10", kind: .edge,
                depth: .range(.init(minimum: 9, maximum: 9)), handCapacity: 1
            )),
            ("contradictory 15 mm depth", .init(
                contactID: "blocker-edge-15", kind: .edge,
                depth: .range(.init(minimum: 14, maximum: 14)), handCapacity: 1
            )),
            ("contradictory depth category", .init(
                contactID: "blocker-edge-10", kind: .edge, depth: .category(.large), handCapacity: 1
            )),
            ("small category cannot prove 10 mm", .init(
                contactID: "blocker-edge-10", kind: .edge, depth: .category(.small), handCapacity: 1
            )),
            ("medium category cannot prove 15 mm", .init(
                contactID: "blocker-edge-15", kind: .edge, depth: .category(.medium), handCapacity: 1
            )),
            ("contradictory kind", .init(
                contactID: "blocker-edge-10", kind: .pocket, depth: tenMillimeters, handCapacity: 1
            )),
            ("unsupported shape", .init(
                contactID: "blocker-edge-10", kind: .edge, shape: .flat,
                depth: tenMillimeters, handCapacity: 1
            )),
            ("unsupported finger capacity", .init(
                contactID: "blocker-edge-10", kind: .edge, depth: tenMillimeters,
                fingerCapacity: 2, handCapacity: 1
            )),
            ("contradictory hand capacity", .init(
                contactID: "blocker-edge-10", kind: .edge, depth: tenMillimeters, handCapacity: 2
            )),
            ("bilateral selection", .init(
                contactID: "blocker-edge-10", kind: .edge, depth: tenMillimeters,
                handCapacity: 1, selection: .bilateralPair
            )),
            ("unknown blocker", .init(
                contactID: "blocker-edge-12", kind: .edge, depth: tenMillimeters, handCapacity: 1
            )),
            ("similar unknown ID", .init(
                contactID: "blocker-edge-10-extra", kind: .edge, depth: tenMillimeters, handCapacity: 1
            ))
        ]
        for (name, requirement) in cases {
            let suite = ownedRoutineSuiteName()
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer {
                defaults.removePersistentDomain(forName: suite)
                XCTAssertTrue(defaults.persistentDomain(forName: suite)?.isEmpty ?? true)
            }
            var draft = CustomRoutineDraft(editing: historical)
            draft.steps[0].targets = [requirement]
            let originalPayload = try JSONEncoder().encode(CustomRoutineLibrary(routines: [draft.definition()]))
            defaults.set(originalPayload, forKey: CustomRoutineStore.defaultKey)

            let store = CustomRoutineStore(defaults: defaults, availableBoards: [board])
            let loaded = try XCTUnwrap(store.routines.first)
            draft.steps[2].targets = [ContactRequirement(
                contactID: "edge-18", kind: .edge,
                depth: .range(.init(minimum: 15, maximum: 15)), handCapacity: 1
            )]
            XCTAssertNil(store.persistenceError, name)
            XCTAssertEqual(loaded, draft.definition(), name)
            XCTAssertTrue(CustomRoutineValidator.issues(for: loaded, availableBoards: [board])
                .contains(.unresolvableSegmentTargets(stepIndex: 0, segmentIndex: 0)), name)
            XCTAssertThrowsError(try store.plan(for: loaded), name)
            XCTAssertThrowsError(try store.save(loaded), name)
            XCTAssertEqual(defaults.data(forKey: CustomRoutineStore.defaultKey), originalPayload, name)
        }
    }

    func testLoadLimitsPlateauMigrationToItsSingleHandBoardSpecificTargets() throws {
        let plateau = try XCTUnwrap(BoardCatalog.packageStore.board(id: "plateau.lifting-edge"))
        let otherBoard = BoardCatalog.defaultBoard
        let historical = try JSONDecoder().decode(
            CustomRoutineLibrary.self, from: legacyPlateauRoutinePayload()
        ).routines[0]
        let cases: [(CustomRoutineTargetMode, WorkoutHandUse, WorkoutSide)] = [
            (.boardSpecific(boardID: otherBoard.id), .single, .left),
            (.boardSpecific(boardID: plateau.id), .double, .both),
            (.generic, .single, .left)
        ]
        for (targetMode, handUse, side) in cases {
            let suite = ownedRoutineSuiteName()
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer {
                defaults.removePersistentDomain(forName: suite)
                XCTAssertTrue(defaults.persistentDomain(forName: suite)?.isEmpty ?? true)
            }
            let scopedDefinition = CustomRoutineDefinition(
                id: historical.id,
                title: historical.title,
                subtitle: historical.subtitle,
                difficulty: historical.difficulty,
                category: historical.category,
                tags: historical.tags,
                targetMode: targetMode,
                steps: historical.steps
            )
            var draft = CustomRoutineDraft(editing: scopedDefinition)
            draft.steps[0].handUse = handUse
            draft.steps[0].side = side
            draft.steps[2].handUse = handUse
            draft.steps[2].side = side
            let original = draft.definition()
            defaults.set(
                try JSONEncoder().encode(CustomRoutineLibrary(routines: [original])),
                forKey: CustomRoutineStore.defaultKey
            )

            let store = CustomRoutineStore(defaults: defaults, availableBoards: [plateau, otherBoard])
            let loaded = try XCTUnwrap(store.routines.first)
            if case .generic = targetMode {
                draft.steps[0].targets = draft.steps[0].targets.map { $0.strippingExactContactID() }
                draft.steps[2].targets = draft.steps[2].targets.map { $0.strippingExactContactID() }
                XCTAssertNoThrow(try store.plan(for: loaded))
            } else {
                XCTAssertThrowsError(try store.plan(for: loaded))
            }
            XCTAssertNil(store.persistenceError)
            XCTAssertEqual(loaded, draft.definition())
        }
    }

    func testLoadDoesNotPinCurrentOrUnpinnedPlateauTargetsToHistoricDepths() throws {
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "plateau.lifting-edge"))
        let historical = try JSONDecoder().decode(
            CustomRoutineLibrary.self, from: legacyPlateauRoutinePayload()
        ).routines[0]
        for contactID in ["edge-18", nil] as [String?] {
            let suite = ownedRoutineSuiteName()
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer {
                defaults.removePersistentDomain(forName: suite)
                XCTAssertTrue(defaults.persistentDomain(forName: suite)?.isEmpty ?? true)
            }
            var draft = CustomRoutineDraft(editing: historical)
            draft.steps[0].targets = [ContactRequirement(
                contactID: contactID, kind: .edge,
                depth: .range(.init(minimum: 0, maximum: 25)), handCapacity: 1
            )]
            defaults.set(
                try JSONEncoder().encode(CustomRoutineLibrary(routines: [draft.definition()])),
                forKey: CustomRoutineStore.defaultKey
            )

            let store = CustomRoutineStore(defaults: defaults, availableBoards: [board])
            let loaded = try XCTUnwrap(store.routines.first)
            draft.steps[2].targets = [ContactRequirement(
                contactID: "edge-18", kind: .edge,
                depth: .range(.init(minimum: 15, maximum: 15)), handCapacity: 1
            )]
            XCTAssertEqual(loaded, draft.definition())
            let step = try store.plan(for: loaded).steps[0]
            XCTAssertEqual(try ContactResolver.resolveSelection(
                step.workRequirements, step: step, board: board
            ).positionID, "depth-18mm")
        }
    }

    func testBoardSpecificEitherHandSidedTapRemainsSaveableForBothSides() throws {
        let suite = "CustomRoutineStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = mirroredBoard()
        var step = CustomRoutineStepDraft(
            id: "either-after-tap", title: "Either edge", instruction: "", accessory: "", duration: 10,
            phase: .hang, targets: [], timing: .fixed, handUse: .single, side: .left
        )

        CustomRoutineBoardPreview.toggle(board.contacts[0], in: &step, on: board)
        XCTAssertEqual(step.targets.first?.contactID, "left")

        step.transitionHandUse(to: .either)

        let expectedTarget = factualRequirement(contactID: nil, selection: .single)
        XCTAssertEqual(step.targets, [expectedTarget])
        XCTAssertEqual(
            CustomRoutineBoardPreview.contactIDs(for: step, on: board),
            Set(["left", "right"])
        )
        let definition = CustomRoutineDefinition(
            id: "custom.board-specific-either-after-tap",
            title: "Board-specific either edge",
            subtitle: "",
            difficulty: nil,
            category: nil,
            tags: [],
            targetMode: .boardSpecific(boardID: board.id),
            steps: [WorkoutStepDefinition(
                id: step.id,
                title: step.title,
                instruction: step.instruction,
                accessory: step.accessory,
                duration: step.duration,
                phase: step.phase,
                segments: [
                    WorkoutSegmentDefinition(
                        kind: .work,
                        target: .fromLegacyTargets(step.targets),
                        timing: .fixed,
                        duration: step.duration
                    )
                ],
                handUse: step.handUse,
                side: step.side
            )]
        )

        XCTAssertTrue(CustomRoutineValidator.issues(for: definition, availableBoards: [board]).isEmpty)
        let store = CustomRoutineStore(defaults: defaults, availableBoards: [board])
        XCTAssertNoThrow(try store.save(definition))
        XCTAssertEqual(store.routines.first?.steps.first?.workRequirements, [expectedTarget])
    }

    func testSavePersistsOnlyLiteralRowsThroughSharedNormalization() throws {
        let suite = "CustomRoutineStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let source = CustomRoutineDefinition(
            id: "custom.compound",
            title: "Compound source",
            subtitle: "",
            difficulty: nil,
            category: nil,
            tags: [],
            targetMode: .boardSpecific(boardID: BoardCatalog.defaultBoard.id),
            steps: [
                WorkoutStepDefinition(
                    id: "repeat",
                    title: "Repeat",
                    instruction: "Work then rest.",
                    accessory: "8s · 4s",
                    duration: 12,
                    phase: .hang,
                    segments: [
                        WorkoutSegmentDefinition(
                            kind: .work,
                            target: .fromLegacyTargets([.kind(.edge)]),
                            timing: .fixed,
                            duration: 8
                        ),
                        WorkoutSegmentDefinition(
                            kind: .rest,
                            target: nil,
                            timing: .fixed,
                            duration: 4
                        )
                    ],
                    gripType: .halfCrimp
                ),
                WorkoutStepDefinition(
                    id: "implicit",
                    title: "Open hang",
                    instruction: "Hang with open timing.",
                    accessory: "Up to 20s",
                    duration: 20,
                    phase: .hang,
                    segments: [
                        WorkoutSegmentDefinition(
                            kind: .work,
                            target: .fromLegacyTargets([.kind(.edge)]),
                            timing: .undefined,
                            duration: nil
                        )
                    ]
                ),
                WorkoutStepDefinition(
                    id: "stopwatch",
                    title: "Maximum hang",
                    instruction: "Stop when you release.",
                    accessory: "Up to 30s",
                    duration: 30,
                    phase: .hang,
                    segments: [
                        WorkoutSegmentDefinition(
                            kind: .work,
                            target: .fromLegacyTargets([.kind(.edge)]),
                            timing: .stopwatch,
                            duration: nil
                        )
                    ],
                    gripType: .openHand
                )
            ]
        )
        let store = CustomRoutineStore(defaults: defaults)

        try store.save(source)

        let stored = try XCTUnwrap(store.routines.first)
        XCTAssertEqual(stored.steps.map(\.id), [
            "repeat.segment-1", "repeat.segment-2", "implicit", "stopwatch"
        ])
        XCTAssertEqual(stored.steps.map(\.phase), [.hang, .rest, .hang, .hang])
        XCTAssertEqual(stored.steps.map(\.workRequirements), [
            [.kind(.edge)],
            [],
            [.kind(.edge)],
            [.kind(.edge)]
        ])
        XCTAssertEqual(stored.steps.map { $0.segments.count }, [1, 1, 1, 1])
        let persistedData = try XCTUnwrap(defaults.data(forKey: CustomRoutineStore.defaultKey))
        let persistedJSON = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: persistedData) as? [String: Any]
        )
        let persistedRoutines = try XCTUnwrap(persistedJSON["routines"] as? [[String: Any]])
        let persistedSteps = try XCTUnwrap(persistedRoutines.first?["steps"] as? [[String: Any]])
        XCTAssertEqual(persistedSteps.first?["activeDuration"] as? Double, 8)
        XCTAssertEqual(persistedSteps.first?["gripType"] as? String, "halfCrimp")
        XCTAssertNil(persistedSteps.first?["fingerConfiguration"])
        XCTAssertEqual(stored.steps[2].segments[0].timing, .undefined)
        XCTAssertEqual(stored.steps[3].segments[0].timing, .stopwatch)
        XCTAssertEqual(CustomRoutineDraft(editing: stored).definition(), stored)

        let reloaded = CustomRoutineStore(defaults: defaults)
        XCTAssertEqual(reloaded.routines, [stored])
    }

    func testSavePersistsGenericCompoundWorkAndTargetlessRestRows() throws {
        let suite = "CustomRoutineStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let definition = CustomRoutineDefinition(
            id: "custom.generic-compound",
            title: "Generic repeaters",
            subtitle: "",
            difficulty: nil,
            category: nil,
            tags: [],
            targetMode: .generic,
            steps: [
                WorkoutStepDefinition(
                    id: "repeat",
                    title: "Repeat",
                    instruction: "Work, then rest.",
                    accessory: "8s · 4s",
                    duration: 12,
                    phase: .hang,
                    segments: [
                        WorkoutSegmentDefinition(
                            kind: .work,
                            target: .fromLegacyTargets([.kind(.jug)]),
                            timing: .fixed,
                            duration: 8
                        ),
                        WorkoutSegmentDefinition(
                            kind: .rest,
                            target: nil,
                            timing: .fixed,
                            duration: 4
                        )
                    ]
                ),
                WorkoutStepDefinition(
                    id: "follow-up",
                    title: "Follow-up",
                    instruction: "Finish with work.",
                    accessory: "6s",
                    duration: 6,
                    phase: .hang,
                    segments: [
                        WorkoutSegmentDefinition(
                            kind: .work,
                            target: .fromLegacyTargets([.kind(.jug)]),
                            timing: .fixed,
                            duration: 6
                        )
                    ]
                )
            ]
        )
        let store = CustomRoutineStore(defaults: defaults)

        try store.save(definition)

        let stored = try XCTUnwrap(store.routines.first)
        XCTAssertEqual(stored.steps.map(\.phase), [.hang, .rest, .hang])
        XCTAssertEqual(stored.steps.map(\.workRequirements), [[.kind(.jug)], [], [.kind(.jug)]])
        XCTAssertEqual(stored.steps.map { $0.segments.count }, [1, 1, 1])

        let reloaded = CustomRoutineStore(defaults: defaults)
        XCTAssertEqual(reloaded.routines, [stored])
    }

    func testValidationRejectsInvalidNamespaceAndBuiltInCollisionIDs() throws {
        let blank = genericDefinition(id: "   ")
        let foreign = genericDefinition(id: "routine.foreign")
        let builtInID = try XCTUnwrap(PlanCatalog.all.first?.id)
        let collision = genericDefinition(id: builtInID)

        XCTAssertTrue(
            CustomRoutineValidator.issues(for: blank, availableBoards: BoardCatalog.all)
                .contains(.invalidID(id: "   "))
        )
        XCTAssertTrue(
            CustomRoutineValidator.issues(for: foreign, availableBoards: BoardCatalog.all)
                .contains(.invalidID(id: "routine.foreign"))
        )
        XCTAssertTrue(
            CustomRoutineValidator.issues(for: collision, availableBoards: BoardCatalog.all)
                .contains(.builtInIDCollision(id: builtInID))
        )
    }

    func testValidationRejectsRestStepTargets() {
        let definition = CustomRoutineDefinition(
            id: "custom.rest-targets",
            title: "Rest target",
            subtitle: "",
            difficulty: nil,
            category: nil,
            tags: [],
            targetMode: .generic,
            steps: [
                WorkoutStepDefinition(
                    id: "rest",
                    title: "Rest",
                    instruction: "Rest.",
                    accessory: "10s",
                    duration: 10,
                    phase: .rest,
                    segments: [
                        WorkoutSegmentDefinition(
                            kind: .rest,
                            target: .fromLegacyTargets([.kind(.edge)]),
                            timing: .fixed,
                            duration: 10
                        )
                    ]
                )
            ]
        )

        XCTAssertTrue(
            CustomRoutineValidator.issues(for: definition, availableBoards: BoardCatalog.all)
                .contains(.restStepHasTargets(stepIndex: 0))
        )
    }

    func testValidationRejectsInvalidSegmentTimingDurations() {
        let definition = genericDefinition(
            segments: [
                WorkoutSegmentDefinition(kind: .work, target: .fromLegacyTargets([.kind(.jug)]), timing: .fixed, duration: nil),
                WorkoutSegmentDefinition(kind: .work, target: .fromLegacyTargets([.kind(.jug)]), timing: .stopwatch, duration: 10)
            ]
        )

        let issues = CustomRoutineValidator.issues(for: definition, availableBoards: BoardCatalog.all)

        XCTAssertTrue(issues.contains(.missingFixedSegmentDuration(stepIndex: 0, segmentIndex: 0)))
        XCTAssertTrue(issues.contains(.unexpectedSegmentDuration(stepIndex: 0, segmentIndex: 1)))
        XCTAssertTrue(issues.contains(.invalidCompoundSegmentTiming(stepIndex: 0, segmentIndex: 1)))
    }

    func testValidationRejectsCompoundSegmentDurationsThatDoNotMatchTheStepDuration() {
        let definition = genericDefinition(
            segments: [
                WorkoutSegmentDefinition(kind: .work, target: .fromLegacyTargets([.kind(.jug)]), timing: .fixed, duration: 7),
                WorkoutSegmentDefinition(kind: .rest, target: nil, timing: .fixed, duration: 4)
            ]
        )

        XCTAssertTrue(
            CustomRoutineValidator.issues(for: definition, availableBoards: BoardCatalog.all)
                .contains(.compoundDurationMismatch(stepIndex: 0))
        )
    }

    func testCustomProvenanceIsOnlyPlanMetadataAllowedToOmitSourceURL() {
        let custom = PlanMetadata(
            title: "Custom",
            subtitle: "Local",
            level: "Custom",
            sourceLabel: "Created in Hang Ten",
            sourceURL: nil,
            provenance: .custom
        )
        let adapted = PlanMetadata(
            title: "Adapted",
            subtitle: "Linked",
            level: "Test",
            sourceLabel: "Test source",
            sourceURL: nil,
            provenance: .adapted
        )

        XCTAssertTrue(PlanLibraryValidator.issues(for: library(metadata: custom), availableBoards: BoardCatalog.all).isEmpty)
        XCTAssertFalse(PlanLibraryValidator.issues(for: library(metadata: adapted), availableBoards: BoardCatalog.all).isEmpty)
    }

    func testValidationRejectsInvalidUnilateralStepSemantics() {
        let definition = CustomRoutineDefinition(
            id: "custom.invalid-unilateral",
            title: "Invalid unilateral",
            subtitle: "",
            difficulty: nil,
            category: nil,
            tags: [],
            targetMode: .generic,
            steps: [WorkoutStepDefinition(
                id: "invalid",
                title: "Invalid",
                instruction: "",
                accessory: "",
                duration: 10,
                phase: .pull,
                handUse: .single,
                side: .both,
                action: .loadedLift,
                repetitions: 0
            )]
        )

        let issues = CustomRoutineValidator.issues(
            for: definition,
            availableBoards: BoardCatalog.all
        )

        XCTAssertTrue(issues.contains(.invalidHandUseSide(stepIndex: 0)))
        XCTAssertTrue(issues.contains(.invalidActionRepetitions(stepIndex: 0)))
    }

    private func ownedRoutineSuiteName() -> String {
        let worktreePath = ProcessInfo.processInfo.environment["PASEO_WORKTREE_PATH"]
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().path
        let owner = URL(fileURLWithPath: worktreePath).lastPathComponent
        return "CustomRoutineStoreTests.\(owner).\(UUID().uuidString)"
    }

    private func savedGenericBothHandsDefinition(
        depth: Double,
        targetMode: CustomRoutineTargetMode = .generic,
        selection: ContactSelectionPolicy = .single
    ) -> CustomRoutineDefinition {
        CustomRoutineDefinition(
            id: "custom.saved-both-hands", title: "My saved plan", subtitle: "My subtitle", difficulty: "Custom",
            category: "strength", tags: ["saved"], targetMode: targetMode,
            steps: [WorkoutStepDefinition(
                id: "hang", title: "Hang", instruction: "My saved cue", accessory: "My saved note",
                duration: 10, phase: .hang,
                segments: [.init(kind: .work, target: .requirements([ContactRequirement(kind: .edge,
                    depth: .range(.init(minimum: depth, maximum: depth)), fingerCapacity: 2, selection: selection)]),
                    timing: .fixed, duration: 10)],
                gripType: .halfCrimp, fingerConfiguration: FingerConfiguration(count: 2),
                handUse: .double, side: .both, externalLoadKGF: 3.5
            )],
            sets: [.init(id: "set", stepIDs: ["hang"], repeatCount: 3)]
        )
    }

    /// Literal v2 persistence shape from Main: already flattened custom rows,
    /// tagged requirements and factual targets selected by a single-hand tap.
    private func legacyPlateauRoutinePayload() -> Data {
        Data(#"""
        {
          "routines": [{
            "id": "custom.saved-plateau-blockers",
            "title": "Saved Plateau routine",
            "subtitle": "User-authored lifting rows",
            "difficulty": "Custom difficulty",
            "category": "strength",
            "tags": ["custom", "lifting"],
            "targetMode": {"kind": "boardSpecific", "boardID": "plateau.lifting-edge"},
            "steps": [{
              "id": "saved-ten",
              "title": "Saved 10 mm lift",
              "instruction": "Saved cue: retain my chosen fingers.",
              "accessory": "Saved load and repetition note",
              "duration": 6.75,
              "phase": "pull",
              "segments": [{
                "kind": "work",
                "target": {
                  "kind": "requirements",
                  "requirements": [{
                    "contactID": "blocker-edge-10",
                    "kind": "edge",
                    "depth": {"range": {"minimum": 10, "maximum": 10}},
                    "handCapacity": 1,
                    "selection": "single"
                  }]
                },
                "timing": "fixed",
                "duration": 6.75
              }],
              "activeDuration": 6.75,
              "handUse": "single",
              "side": "left",
              "action": "loadedLift",
              "repetitions": 4,
              "externalLoadKGF": 9.5
            }, {
              "id": "saved-rest",
              "title": "Saved rest",
              "instruction": "Saved recovery note.",
              "accessory": "Saved rest note",
              "duration": 7.25,
              "phase": "rest",
              "segments": [{"kind": "rest", "timing": "fixed", "duration": 7.25}],
              "handUse": "double",
              "side": "both",
              "action": "hang"
            }, {
              "id": "saved-fifteen",
              "title": "Saved 15 mm hang",
              "instruction": "Saved cue: use the same finger choice.",
              "accessory": "Saved 15 mm note",
              "duration": 9.5,
              "phase": "hang",
              "segments": [{
                "kind": "work",
                "target": {
                  "kind": "requirements",
                  "requirements": [{
                    "contactID": "blocker-edge-15",
                    "kind": "edge",
                    "depth": {"range": {"minimum": 15, "maximum": 15}},
                    "handCapacity": 1,
                    "selection": "single"
                  }]
                },
                "timing": "fixed",
                "duration": 9.5
              }],
              "activeDuration": 9.5,
              "handUse": "single",
              "side": "right",
              "action": "hang",
              "externalLoadKGF": 4.5
            }]
          }]
        }
        """#.utf8)
    }

    private func genericDefinition(
        id: String = "custom.generic",
        subtitle: String = "",
        difficulty: String? = nil,
        category: String? = nil,
        tags: [String] = [],
        targets: [ContactRequirement] = [.kind(.jug)],
        segments: [WorkoutSegmentDefinition] = []
    ) -> CustomRoutineDefinition {
        CustomRoutineDefinition(
            id: id,
            title: "Generic routine",
            subtitle: subtitle,
            difficulty: difficulty,
            category: category,
            tags: tags,
            targetMode: .generic,
            steps: [validStep(targets: targets, segments: segments)]
        )
    }

    private func validStep(
        targets: [ContactRequirement],
        segments: [WorkoutSegmentDefinition] = []
    ) -> WorkoutStepDefinition {
        let resolvedSegments: [WorkoutSegmentDefinition]
        if segments.isEmpty {
            resolvedSegments = [
                WorkoutSegmentDefinition(
                    kind: .work,
                    target: .fromLegacyTargets(targets),
                    timing: .fixed,
                    duration: 10
                )
            ]
        } else {
            resolvedSegments = segments
        }
        return WorkoutStepDefinition(
            id: "step-1",
            title: "Hang",
            instruction: "Hang.",
            accessory: "10s",
            duration: 10,
            phase: .hang,
            segments: resolvedSegments,
            activeDuration: 10
        )
    }

    private func factualRequirement(
        contactID: String?,
        selection: ContactSelectionPolicy
    ) -> ContactRequirement {
        ContactRequirement(
            contactID: contactID,
            kind: .edge,
            shape: .flat,
            depth: .range(MillimeterRange(minimum: 18, maximum: 22)),
            fingerCapacity: 2,
            handCapacity: 1,
            selection: selection
        )
    }

    private func mirroredBoard(depth: MillimeterRange = .init(minimum: 18, maximum: 22)) -> BoardRevision {
        let contacts = [
            PhysicalContact(
                id: "left", name: "Left edge", kind: .edge,
                shape: .flat, fingerCapacity: 2, handCapacity: 1,
                depth: .range(depth), gripTypes: [.halfCrimp], side: .left,
                pairedContactID: "right"
            ),
            PhysicalContact(
                id: "right", name: "Right edge", kind: .edge,
                shape: .flat, fingerCapacity: 2, handCapacity: 1,
                depth: .range(depth), gripTypes: [.halfCrimp], side: .right,
                pairedContactID: "left"
            )
        ]
        let geometry = Dictionary(uniqueKeysWithValues: contacts.enumerated().map { index, contact in
            (contact.id, [BoardContactPiece(
                id: "\(contact.id)-piece",
                contactID: contact.id,
                frame: CGRect(x: index == 0 ? 0.1 : 0.8, y: 0, width: 0.1, height: 0.1),
                shape: .roundedRect(cornerRadiusFraction: 0),
                treatment: .surface
            )])
        })
        return BoardRevision(
            id: "custom-store-mirrored", revisionID: "test", manufacturer: "Fixture",
            name: "Mirrored", subtitle: "", dimensions: nil, aspectRatio: 1,
            contacts: contacts, productURL: URL(string: "https://example.com/mirrored")!,
            photoAssetName: nil,
            presentations: [BoardPresentation(
                id: "front", name: "Front", aspectRatio: 1, isDefault: true,
                media: .raster(BoardRasterMedia(assetPath: "", contactGeometry: geometry))
            )]
        )
    }

    private func library(metadata: PlanMetadata) -> PlanLibraryDefinition {
        PlanLibraryDefinition(
            metadata: PlanLibraryMetadata(
                id: "test.library",
                title: "Test library",
                generatedAt: "2026-08-05"
            ),
            blocks: [WorkoutBlockDefinition(id: "test.block", steps: [validStep(targets: [.kind(.jug)])])],
            plans: [PlanDefinition(id: "test.plan", metadata: metadata, boardID: nil, blocks: [WorkoutBlockReference(blockID: "test.block")])]
        )
    }
}
