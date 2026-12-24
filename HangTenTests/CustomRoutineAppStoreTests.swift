import XCTest
@testable import HangTen

@MainActor
final class CustomRoutineAppStoreTests: XCTestCase {
    deinit {}

    private func makeDefaults() -> (suiteName: String, defaults: UserDefaults) {
        let worktreePath = ProcessInfo.processInfo.environment["PASEO_WORKTREE_PATH"]
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().path
        let owner = URL(fileURLWithPath: worktreePath).lastPathComponent
        let suiteName = "CustomRoutineAppStoreTests.\(owner).\(UUID().uuidString)"
        return (suiteName, UserDefaults(suiteName: suiteName)!)
    }

    private func makeRoutine(
        id: String = "custom.edge",
        mode: CustomRoutineTargetMode = .boardSpecific(boardID: BoardCatalog.defaultBoard.id)
    ) -> CustomRoutineDefinition {
        CustomRoutineDefinition(
            id: id,
            title: "Custom edge routine",
            subtitle: "A local routine",
            difficulty: nil,
            category: nil,
            tags: ["custom"],
            targetMode: mode,
            steps: [WorkoutStepDefinition(
                id: "step-1",
                title: "Edge hang",
                instruction: "Hang from the edges.",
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
            )]
        )
    }

    func testPlansCombinesBuiltInAndCustomThroughTrainingPlan() throws {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let customStore = CustomRoutineStore(defaults: defaults)
        try customStore.save(makeRoutine())

        let store = AppStore(customRoutineStore: customStore, defaults: defaults)

        XCTAssertTrue(store.plans.contains { $0.id == "custom.edge" })
        XCTAssertTrue(store.plans.contains { $0.id == PlanCatalog.all[0].id })
        let custom = try XCTUnwrap(store.plans.first { $0.id == "custom.edge" })
        XCTAssertEqual(store.board(for: custom).id, BoardCatalog.defaultBoard.id)
        let resolvedIDs = store.contactIDs(for: custom.steps[0], on: BoardCatalog.defaultBoard)
        XCTAssertEqual(resolvedIDs.count, 2)
        XCTAssertEqual(
            resolvedIDs,
            Set(try ContactResolver.resolve(
                custom.steps[0].workRequirements,
                step: custom.steps[0],
                board: BoardCatalog.defaultBoard
            ).map(\.id))
        )
    }

    func testGenericCustomRoutineUsesSameBoardCompatibilityAndMetadataLookup() throws {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let customStore = CustomRoutineStore(defaults: defaults)
        try customStore.save(makeRoutine(id: "custom.generic", mode: .generic))

        let store = AppStore(customRoutineStore: customStore, defaults: defaults)
        let plan = try XCTUnwrap(store.plans.first { $0.id == "custom.generic" })
        let metadata = store.metadata(for: plan)

        XCTAssertNil(plan.boardID)
        XCTAssertEqual(metadata.provenance, .custom)
        XCTAssertEqual(metadata.category, "custom")
        XCTAssertEqual(metadata.tags, ["custom"])
    }

    func testReloadUsesTheInjectedStorePlannerAndSharedCustomMetadata() throws {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let definition = makeRoutine()
        let injectedStore = InjectedRoutineStore(definition: definition)

        let store = AppStore(customRoutineStore: injectedStore, defaults: defaults)
        let plan = try XCTUnwrap(store.plans.first { $0.id == definition.id })

        XCTAssertEqual(plan.title, "Planned by injected store")
        XCTAssertEqual(store.metadata(for: plan), CustomRoutineStore.metadata(for: definition))
    }

    func testDuplicateCreatesUnsavedLiteralCustomDefinitionWithNewID() throws {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = AppStore(defaults: defaults)
        try store.saveCustomRoutine(makeRoutine(id: "custom.duplicate-source"))
        let source = try XCTUnwrap(
            store.plans.first { $0.id == "custom.duplicate-source" }
        )

        let duplicate = try store.duplicateRoutine(source)

        XCTAssertNotEqual(duplicate.id, source.id)
        XCTAssertTrue(duplicate.id.hasPrefix("custom."))
        XCTAssertNotNil(UUID(uuidString: String(duplicate.id.dropFirst("custom.".count))))
        XCTAssertEqual(duplicate.steps.flatMap(\.segments).count, duplicate.steps.count)
        let expectedMode: CustomRoutineTargetMode = if let boardID = source.boardID {
            .boardSpecific(boardID: boardID)
        } else {
            .generic
        }
        XCTAssertEqual(duplicate.targetMode, expectedMode)
        XCTAssertNil(store.customDefinition(for: duplicate.id))
    }

    /// Checks that duplication copies editable set metadata instead of persisting expanded playback rows.
    func testDuplicatingCustomRoutineKeepsEditableRepeatInsteadOfExpandedCopies() throws {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = AppStore(defaults: defaults)
        var draft = CustomRoutineDraft(duplicate: makeRoutine())
        let stepID = try XCTUnwrap(draft.steps.first?.id)
        draft.updateSet(.init(id: "repeat", stepIDs: [stepID], repeatCount: 6))
        try store.saveCustomRoutine(draft.definition())
        let plan = try XCTUnwrap(store.plans.first { $0.id == draft.definition().id })
        XCTAssertEqual(plan.steps.count, 6)

        let duplicate = try store.duplicateRoutine(plan)
        XCTAssertNotEqual(duplicate.id, plan.id)
        XCTAssertEqual(duplicate.steps.count, 1)
        XCTAssertEqual(duplicate.sets, draft.sets)
        XCTAssertNil(store.customDefinition(for: duplicate.id))
    }

    func testSelfSelectedAllowlistedPlanCannotBecomeAnUnsourcedCustomRoutine() throws {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = AppStore(defaults: defaults)
        let source = try XCTUnwrap(
            store.plans.first { $0.id == "rptc.seven-three-repeaters" }
        )

        XCTAssertThrowsError(try store.duplicateRoutine(source)) { error in
            guard case let CustomRoutineStoreError.validationFailed(issues) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertTrue(
                issues.contains(where: {
                    if case .missingWorkSegmentTargets(stepIndex: 0, segmentIndex: _) = $0 {
                        return true
                    }
                    if case .missingTargets(stepIndex: 0) = $0 {
                        return true
                    }
                    return false
                }),
                "Self-selected catalog work must not become an unsourced custom routine without athlete targets: \(issues)"
            )
        }
    }

    func testMaxHangsDuplicateKeepsSegmentOwnedRequirements() throws {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = AppStore(defaults: defaults)
        let source = try XCTUnwrap(
            store.plans.first { $0.id == "research.max-hangs" }
        )

        let duplicate = try store.duplicateRoutine(source)

        XCTAssertTrue(duplicate.id.hasPrefix("custom."))
        XCTAssertFalse(duplicate.steps[0].workRequirements.isEmpty)
        XCTAssertEqual(
            duplicate.steps[0].workRequirements,
            source.steps[0].workRequirements
        )
    }

    func testZlagboardDuplicateOpensWithoutInventedTargetsAndRequiresAthleteSelection() throws {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = AppStore(defaults: defaults)
        let source = try XCTUnwrap(store.plans.first { $0.id == "device.zlagboard-sixty-sixty" })
        let duplicate = try store.duplicateRoutine(source)
        var draft = CustomRoutineDraft(duplicate: duplicate)

        XCTAssertEqual(draft.steps.filter { $0.phase == .hang }.count, 2)
        XCTAssertTrue(draft.steps.filter { $0.phase == .hang }.allSatisfy(\.targets.isEmpty))
        XCTAssertFalse(CustomRoutineValidator.issues(for: draft.definition(), availableBoards: BoardCatalog.all).isEmpty)

        for index in draft.steps.indices where draft.steps[index].phase == .hang {
            draft.steps[index].targets = [ContactRequirement(kind: .edge)]
        }
        let edited = draft.definition()
        XCTAssertTrue(CustomRoutineValidator.issues(for: edited, availableBoards: BoardCatalog.all).isEmpty)
        try store.saveCustomRoutine(edited)
        let expanded = try XCTUnwrap(store.plans.first { $0.id == edited.id })
        XCTAssertEqual(expanded.steps.filter { $0.phase == .hang }.count, 10)
        XCTAssertEqual(expanded.steps.filter(\.isRestStep).count, 9)
        XCTAssertEqual(expanded.steps.map(\.duration), source.steps.map(\.duration))
    }

    /// Checks that catalog duplication preserves repeat patterns and the resulting workout sequence.
    func testCatalogDuplicateKeepsDeclaredRepeatsEditableAndPlaybackUnchanged() throws {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = AppStore(defaults: defaults)
        let source = try XCTUnwrap(store.plans.first { $0.id == "research.max-hangs" })

        let duplicate = try store.duplicateRoutine(source)

        XCTAssertEqual(duplicate.steps.count, 3)
        XCTAssertEqual(duplicate.sets.map(\.repeatCount), [4])
        XCTAssertEqual(duplicate.sets.first?.stepIDs, Array(duplicate.steps.prefix(2)).map(\.id))
        XCTAssertEqual(Array(duplicate.steps.prefix(2)).map(\.title), source.stepRepeats.first?.patternTitles)
        XCTAssertNil(store.customDefinition(for: duplicate.id))

        try store.saveCustomRoutine(duplicate)
        let copiedPlan = try XCTUnwrap(store.plans.first { $0.id == duplicate.id })
        XCTAssertEqual(copiedPlan.stepRepeats.map(\.repeatCount), [4])
        XCTAssertEqual(copiedPlan.steps.count, source.steps.count)
        XCTAssertEqual(copiedPlan.duration, source.duration)
        XCTAssertEqual(copiedPlan.steps.map(\.phase), source.steps.map(\.phase))
        XCTAssertEqual(copiedPlan.steps.map(\.duration), source.steps.map(\.duration))
        XCTAssertEqual(copiedPlan.steps.map(\.segments), source.steps.map(\.segments))
        XCTAssertEqual(copiedPlan.steps.map(\.instruction), source.steps.map(\.instruction))
        XCTAssertEqual(copiedPlan.steps.map(\.accessory), source.steps.map(\.accessory))
        XCTAssertEqual(PlanFlowPresentation.groups(for: copiedPlan).count, 2)
    }

    func testPlanDetailDuplicatesSelectedMaxHangsEdge() throws {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = AppStore(defaults: defaults)
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "beastmaker-1000"))
        store.selectBoard(board)
        let basePlan = try XCTUnwrap(store.plans.first { $0.id == "research.max-hangs" })
        let variants = TrainingEdgeSelection.resolvedPlans(for: basePlan, on: board)
        let selected = try XCTUnwrap(PlanDetailPlanResolver.trainingEdgeVariant(from: variants, selectedDepth: 15))

        let duplicate = try PlanDetailView.duplicateDefinition(for: basePlan, in: store, resolvedPlan: selected)
        let expected = try store.duplicateRoutine(selected)
        let baseCopy = try store.duplicateRoutine(basePlan)

        XCTAssertEqual(duplicate.steps, expected.steps)
        XCTAssertNotEqual(duplicate.steps, baseCopy.steps)
        XCTAssertEqual(selected, variants[15])
        XCTAssertEqual(PlanDetailPlanResolver.trainingEdgeVariant(from: variants, selectedDepth: 999), variants[20])
        XCTAssertNil(PlanDetailPlanResolver.trainingEdgeVariant(from: [:], selectedDepth: 15))
    }

    func testREIExternalPinchDuplicatesAsConditioningWithoutChangingOtherWorkOrRests() throws {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = AppStore(defaults: defaults)
        let source = try XCTUnwrap(store.plans.first { $0.id == "rei.hangboard-sample-workout" })
        let onBoardPinch = try XCTUnwrap(source.steps.first {
            $0.id.hasPrefix("rei-sample-4-rep-") && !$0.isRestStep
        })
        XCTAssertEqual(onBoardPinch.workRequirements.first?.kind, .pinch)
        let originalDuplicate = try store.duplicateRoutine(source)
        XCTAssertEqual(originalDuplicate.steps.first(where: { $0.id.hasPrefix("rei-sample-4-rep-") })?.workRequirements.first?.kind, .pinch)
        var options = PlanSessionOptions()
        options.reiPinchBlock = .external
        let external = options.applying(to: source)
        let externalDuplicate = try store.duplicateRoutine(external)
        let externalPinch = try XCTUnwrap(externalDuplicate.steps.first { $0.title == "Pinch block" })
        XCTAssertEqual(externalPinch.phase, .conditioning)
        XCTAssertEqual(externalPinch.duration, 7)
        XCTAssertTrue(externalPinch.workRequirements.isEmpty)
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "metolius.wood-grips-compact-ii"))
        let prepared = PlanHoldSubstitutions.prepare(for: external, on: board)
        let selections = Dictionary(uniqueKeysWithValues: prepared.requests.compactMap { request in
            request.options.first.map { (request.id, $0.id) }
        })
        let resolved = try XCTUnwrap(PlanHoldSubstitutions.applying(selections, to: external, on: board))

        let duplicate = try PlanDetailView.duplicateDefinition(for: source, in: store, resolvedPlan: resolved)
        let draft = CustomRoutineDraft(duplicate: duplicate)
        let definition = draft.definition()
        XCTAssertTrue(CustomRoutineValidator.issues(for: definition, availableBoards: BoardCatalog.all).isEmpty)
        try store.saveCustomRoutine(definition)
        let saved = try XCTUnwrap(store.plans.first { $0.id == definition.id })
        let conditioning = saved.steps.filter { $0.title == "Pinch block" && $0.phase == .conditioning }
        XCTAssertEqual(conditioning.count, 6)
        XCTAssertTrue(conditioning.allSatisfy {
            $0.duration == 7 && $0.workRequirements.isEmpty && $0.instruction.contains("Use a pinch block.")
        })
        XCTAssertEqual(saved.steps.map(\.duration), resolved.steps.map(\.duration))
        XCTAssertEqual(saved.steps.filter(\.isRestStep).map(\.duration), resolved.steps.filter(\.isRestStep).map(\.duration))
        XCTAssertEqual(source.steps.first {
            $0.id.hasPrefix("rei-sample-4-rep-") && !$0.isRestStep
        }?.workRequirements.first?.kind, .pinch)
    }

    func testEntralpiVariantRequiresAValidAthleteDepthInsteadOfAnAutomaticDefault() throws {
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "metolius.wood-grips-compact-ii"))
        let plan = try XCTUnwrap(PlanCatalog.plan(id: "warmup.entralpi.max-hang-ramp"))
        let variants = TrainingEdgeSelection.resolvedPlans(for: plan, on: board)
        XCTAssertNil(PlanDetailPlanResolver.trainingEdgeVariant(
            from: variants, selectedDepth: nil, requiresSelection: true))
        XCTAssertNil(PlanDetailPlanResolver.trainingEdgeVariant(
            from: variants, selectedDepth: 999, requiresSelection: true))
        XCTAssertEqual(PlanDetailPlanResolver.trainingEdgeVariant(
            from: variants, selectedDepth: 29, requiresSelection: true), variants[29])
    }

    func testResearchAndMethodEdgeChoicesUseMeasuredDepthsAndKeepSemanticFallback() throws {
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "metolius.wood-grips-compact-ii"))
        for planID in ["research.eva-int-hangs", "method.intermediate-hangboarding.repeaters"] {
            let plan = try XCTUnwrap(PlanCatalog.plan(id: planID))
            XCTAssertTrue(TrainingEdgeSelection.supports(plan))
            XCTAssertTrue(TrainingEdgeSelection.requiresDepthChoice(for: plan))
            XCTAssertTrue(TrainingEdgeSelection.shouldRequestDepthChoice(for: plan, hasMeasuredDepths: true))
            XCTAssertFalse(TrainingEdgeSelection.shouldRequestDepthChoice(for: plan, hasMeasuredDepths: false))

            let variants = TrainingEdgeSelection.resolvedPlans(for: plan, on: board)
            XCTAssertNotNil(variants[19])
            let selected = try XCTUnwrap(variants[29])
            XCTAssertEqual(PlanDetailPlanResolver.trainingEdgeVariant(
                from: variants, selectedDepth: 29,
                requiresSelection: TrainingEdgeSelection.shouldRequestDepthChoice(for: plan, hasMeasuredDepths: true)
            ), selected)
            let expected = PlanContactPredicate(kind: .edge, depth: .measured(.init(minimum: 29, maximum: 29)))
            for step in selected.steps where !step.isRestStep {
                for segment in step.segments where segment.kind == .work {
                    guard case .tasks(let tasks) = segment.target else {
                        XCTFail("Expected measured edge targets for \(planID)")
                        continue
                    }
                    let hands = tasks.flatMap { $0 }
                    XCTAssertEqual(hands.compactMap(\.target), [expected, expected])
                }
            }

            let recordedWork = try WorkoutActivityRecorder().segments(for: selected, on: board)
                .filter { $0.kind == .work }
            XCTAssertFalse(recordedWork.isEmpty)
            for record in recordedWork {
                XCTAssertEqual(record.target?.resolvedContactSnapshot?.contactIDs,
                               ["edge-29-left", "edge-29-right"])
            }
            XCTAssertNil(PlanDetailPlanResolver.trainingEdgeVariant(
                from: variants, selectedDepth: nil, requiresSelection: true
            ))
        }

        let entralpi = try XCTUnwrap(PlanCatalog.plan(id: "warmup.entralpi.max-hang-ramp"))
        XCTAssertTrue(TrainingEdgeSelection.requiresDepthChoice(for: entralpi))
        XCTAssertTrue(TrainingEdgeSelection.shouldRequestDepthChoice(for: entralpi, hasMeasuredDepths: false))
        XCTAssertTrue(TrainingEdgeSelection.supports(entralpi))
    }

    func testPlanDetailDuplicateUsesCurrentPlanAfterStoredEdit() throws {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = AppStore(defaults: defaults)
        let initialDefinition = makeRoutine()
        try store.saveCustomRoutine(initialDefinition)
        let stalePlan = try XCTUnwrap(store.plans.first { $0.id == initialDefinition.id })
        let updatedDefinition = CustomRoutineDefinition(
            id: initialDefinition.id,
            title: "Updated edge routine",
            subtitle: "Updated local routine",
            difficulty: "Advanced",
            category: "strength",
            tags: ["updated"],
            targetMode: initialDefinition.targetMode,
            steps: initialDefinition.steps + [WorkoutStepDefinition(
                id: "step-2",
                title: "Updated repeat",
                instruction: "Repeat the hang.",
                accessory: "8s",
                duration: 8,
                phase: .hang,
                segments: [
                    WorkoutSegmentDefinition(
                        kind: .work,
                        target: .fromLegacyTargets([.kind(.edge)]),
                        timing: .fixed,
                        duration: 8
                    )
                ],
                gripType: .halfCrimp,
                activeDuration: 8
            )]
        )
        try store.saveCustomRoutine(updatedDefinition)

        let duplicate = try PlanDetailView.duplicateDefinition(for: stalePlan, in: store)

        XCTAssertEqual(duplicate.title, "Updated edge routine")
        XCTAssertEqual(duplicate.subtitle, "Updated local routine")
        XCTAssertEqual(duplicate.difficulty, "Advanced")
        XCTAssertEqual(duplicate.category, "strength")
        XCTAssertEqual(duplicate.tags, ["updated"])
        XCTAssertEqual(duplicate.steps.map(\.id), ["step-1", "step-2"])
    }

    func testPlanDetailRejectsCapturedBoardSpecificPlanAfterBoardChanges() throws {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = AppStore(defaults: defaults)
        let boardSpecificDefinition = makeRoutine(id: "custom.captured-board-specific")
        try store.saveCustomRoutine(boardSpecificDefinition)
        let capturedPlan = try XCTUnwrap(
            store.plans.first { $0.id == boardSpecificDefinition.id }
        )
        XCTAssertEqual(capturedPlan.boardID, BoardCatalog.defaultBoard.id)
        let otherBoard = try XCTUnwrap(
            BoardCatalog.all.first { $0.id != capturedPlan.boardID }
        )

        store.selectBoard(otherBoard)

        XCTAssertNil(PlanDetailPlanResolver.resolve(
            capturedPlan: capturedPlan,
            eligiblePlans: store.plans
        ))
        XCTAssertThrowsError(
            try PlanDetailView.duplicateDefinition(for: capturedPlan, in: store)
        )
    }

    func testPlanDetailRemapsCapturedGenericPlanToTheSelectedBoard() throws {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = AppStore(defaults: defaults)
        let capturedPlan = try XCTUnwrap(store.plans.first { $0.boardID == nil })
        let otherBoard = try XCTUnwrap(
            BoardCatalog.all.first { $0.id != store.selectedBoard.id }
        )

        store.selectBoard(otherBoard)
        let resolvedPlan = try XCTUnwrap(PlanDetailPlanResolver.resolve(
            capturedPlan: capturedPlan,
            eligiblePlans: store.plans
        ))

        XCTAssertEqual(resolvedPlan.id, capturedPlan.id)
        XCTAssertEqual(store.board(for: resolvedPlan).id, otherBoard.id)
    }

    func testCorruptCustomIDsAreOmittedWithoutShadowingBuiltInsAndWarningIsRetained() throws {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let builtIn = try XCTUnwrap(PlanCatalog.all.first)
        defaults.set(
            try JSONEncoder().encode(CustomRoutineLibrary(routines: [
                makeRoutine(id: builtIn.id),
                makeRoutine(id: "foreign.invalid")
            ])),
            forKey: CustomRoutineStore.defaultKey
        )
        let corruptStore = CustomRoutineStore(defaults: defaults)

        let store = AppStore(customRoutineStore: corruptStore, defaults: defaults)

        XCTAssertEqual(store.plans.filter { $0.id == builtIn.id }, [builtIn])
        XCTAssertNil(store.customDefinition(for: builtIn.id))
        XCTAssertNil(store.customDefinition(for: "foreign.invalid"))
        XCTAssertNotNil(store.customRoutinePersistenceError)
    }

    func testSaveAndDeleteRefreshCustomPlansAndDefinitionLookup() throws {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let builtIn = try XCTUnwrap(PlanCatalog.all.first)
        defaults.set(
            try JSONEncoder().encode(CustomRoutineLibrary(routines: [
                makeRoutine(id: builtIn.id),
                makeRoutine(id: "foreign.invalid")
            ])),
            forKey: CustomRoutineStore.defaultKey
        )
        let customStore = CustomRoutineStore(defaults: defaults)
        XCTAssertNotNil(customStore.persistenceError)
        let store = AppStore(customRoutineStore: customStore, defaults: defaults)
        let definition = makeRoutine()

        XCTAssertNotNil(store.customRoutinePersistenceError)

        try store.saveCustomRoutine(definition)

        XCTAssertNil(store.customRoutinePersistenceError)
        let persisted = try XCTUnwrap(store.customDefinition(for: definition.id))
        XCTAssertTrue(store.isCustom(try XCTUnwrap(store.plans.first { $0.id == definition.id })))
        XCTAssertEqual(persisted.steps.map(\.id), ["step-1"])
        XCTAssertEqual(persisted.steps.map { $0.segments.count }, [1])
        XCTAssertEqual(store.customDefinition(for: definition.id), persisted)

        try store.deleteCustomRoutine(id: definition.id)

        XCTAssertFalse(store.plans.contains { $0.id == definition.id })
        XCTAssertNil(store.customDefinition(for: definition.id))
    }

    private final class InjectedRoutineStore: CustomRoutineStoring {
        let routines: [CustomRoutineDefinition]
        let persistenceError: String? = nil
        private let resolvedPlan: TrainingPlan

        init(definition: CustomRoutineDefinition) {
            routines = [definition]
            resolvedPlan = TrainingPlan(
                id: definition.id,
                title: "Planned by injected store",
                subtitle: "Resolved by test double",
                level: "Custom",
                sourceLabel: "Test",
                sourceURL: nil,
                provenance: .custom,
                boardID: BoardCatalog.defaultBoard.id,
                steps: []
            )
        }

        func save(_ routine: CustomRoutineDefinition) throws {}

        func delete(id: String) throws {}

        func plan(for definition: CustomRoutineDefinition) throws -> TrainingPlan {
            resolvedPlan
        }
    }
}
