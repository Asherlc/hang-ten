import CryptoKit
import XCTest
@testable import HangTen

final class PlanStorageTests: XCTestCase {
    func testUntimedDefinitionsOmitDurationWithoutInventingATimer() throws {
        let json = #"{"id":"manual","title":"Task","instruction":"Follow the source.","accessory":"","phase":"hang","segments":[{"kind":"work","target":{"tasks":[[{"target":"any"}]]},"timing":"undefined"}]}"#
        let definition = try JSONDecoder().decode(WorkoutStepDefinition.self, from: Data(json.utf8))
        XCTAssertEqual(definition.duration, 0)
        XCTAssertTrue(definition.resolvedStep().requiresManualAdvance)
        let library = makeLibrary(steps: [definition], provenance: .custom, sourceURL: nil)
        XCTAssertTrue(library.validationIssues(availableBoards: []).isEmpty)
        let fixed = json.replacingOccurrences(of: "undefined", with: "fixed")
        let invalid = try JSONDecoder().decode(WorkoutStepDefinition.self, from: Data(fixed.utf8))
        XCTAssertFalse(makeLibrary(steps: [invalid], provenance: .custom, sourceURL: nil)
            .validationIssues(availableBoards: []).isEmpty)
    }

    func testRepeatedBlockPreservesExactPerRunIDsAndTitles() throws {
        let step = WorkoutStepDefinition(
            id: "template", title: "Edge hang", instruction: "Hang.", accessory: "7s hang",
            duration: 7, phase: .hang,
            segments: [WorkoutSegmentDefinition(
                kind: .work, target: .fromLegacyTargets([.kind(.jug)]), timing: .fixed, duration: 7
            )]
        )
        let reference = try JSONDecoder().decode(WorkoutBlockReference.self, from: Data(#"""
        {
            "blockID": "test.block", "repeatCount": 2,
            "stepIDs": ["old-first", "old-second"],
            "stepTitles": ["Hang 1 of 2", "Hang 2 of 2"]
        }
        """#.utf8))
        let original = makeLibrary(steps: [step])
        let plan = original.plans[0]
        let library = PlanLibraryDefinition(
            metadata: original.metadata, blocks: original.blocks,
            plans: [PlanDefinition(id: plan.id, metadata: plan.metadata, boardID: plan.boardID, blocks: [reference])]
        )
        XCTAssertEqual(library.validationIssues(availableBoards: BoardCatalog.all), [])
        let resolved = try PlanDefinitionResolver(library: library).resolveAll()[0]
        XCTAssertEqual(resolved.steps.map(\.id), ["old-first", "old-second"])
        XCTAssertEqual(resolved.steps.map(\.title), ["Hang 1 of 2", "Hang 2 of 2"])
        XCTAssertEqual(resolved.steps.map(\.duration), [7, 7])
        XCTAssertEqual(resolved.stepRepeats, [WorkoutStepRepeat(
            stepRange: 0..<2, repeatCount: 2, patternTitles: ["Edge hang"]
        )])
        XCTAssertEqual(try JSONDecoder().decode(WorkoutBlockReference.self, from: JSONEncoder().encode(reference)), reference)
    }


    func testExpandedCanonicalPrescriptionsMatchAuditedSourceMappings() throws {
        // Captured from the audited canonical source at 07b9127. Includes every
        // original ID/title, metadata field, ordered target, cue and duration.
        // The two depth-target corrections follow the October 11 source mappings.
        let expected: [String: String] = [
            "warmup.pitchsix.recruitment-prep": "7b84451131a408b8b6a719379edc0a4e91da3bc654a92a25f242dbddc3253adc",
            "warmup.entralpi.max-hang-ramp": "b97ecf2cc2b593a1e843e057b32793b5fd1be8963d2b4411a10271929a8309e5",
            "beastmaker-max-hangs": "7f4acb218324ccde1dc13aa07638dc29c0e3462281cabc0c1f90c6294918f026",
            "beastmaker-repeaters": "beacdd2227bab852a5b3825a53947df2ec305efcd926b5fe1743ba1cd6fd7a91",
            "cameron-horst-one-arm": "badd8f6d9abadf4a06592a8b7b2daef5ba8db5844149fc5d2fa8a3f4d8385818",
            "cameron-horst-two-handed-7-53": "e5ca641aa9a5724a85566cd8ea56e8e789c7830d3bd527d4483f85035d839e38",
            "coach.bechtel-three-six-nine": "8885ecbf75a6206bfa2ee148f39a8998528bb759b84d722cfa05571243988d99",
            "coach.density-hangs": "28492b0fa89e2cf65e83d8851f800c4ab11daae976af2d8ef3f69b79ede2c667",
            "coach.horst-seven-fifty-three": "daaa43fab7290c5f5f75e2349cbdf974e6c43e470d77d182ce4d197d39a7a75b",
            "coach.nelson-density-hangs.expert": "ee1418baeb2064c826004ad5f43c32ddc2cd77a55cdb3a5a0fca386ae1971251",
            "coach.nelson-recruitment-pulls.beginner": "4c251749aa7ce0e206c136737c0bb7d60b3942a250d45a1f1099f2cb6a50937b",
            "coach.nelson-recruitment-pulls.expert": "25f752f28ef109633b45df3e3ada5660e11409872c4c4c6addb8dda746c3f65d",
            "coach.nelson-velocity-pulls.beginner": "bc9249693745a8d0e5de9cfa72f53b5762d30576bb9d9be3851094039890a868",
            "coach.nelson-velocity-pulls.expert": "4f9621797f2eb70c13c7510089cb421ad183aef790d0aca91d944c132bee7a24",
            "device.zlagboard-sixty-sixty": "6f4b12b0115dedfb5cbf507bdadd3690ad910c18f7ce1256bd137995a490b90b",
            "hoopers-beta.introductory-home-hangboard": "7fff61231fd250608c7e0bcbe39db2b54ae872e40dac6cf58236db13e9f9ffed",
            "method.intermediate-hangboarding.emom": "f09cb96a1c296095e18a2102632ec7af9300f473957d9f878d0c840525483bd1",
            "method.intermediate-hangboarding.repeaters": "b277bcc5423e69c5a16c3afe39ad11d89dd60d89f213b30bbb4d8401c66063f0",
            "metolius.contact.advanced": "d8b3b0863ca1906360575c6f482a1da4785f8c3a7eb7b09d6b9be5ff3cbccd4b",
            "metolius.contact.entry": "e55235ca48a5002aad918203e7a6999139818294ca3cfa858769aaf906d3a033",
            "metolius.contact.intermediate": "3ce6743ee62823fb27e2abb42a8e9b18c8b436213100ddde395cac9927ccd7c7",
            "metolius.generic-ten-minute.advanced": "d910a4d0c0de672dfe80ce77ff94da6ec27cfe53a7ac8bcfc21161e0607cd9c3",
            "metolius.generic-ten-minute.entry": "9c962149c469100958a6c091ffe55a1b5bc1b524c7ce33b101372558910f49f2",
            "metolius.generic-ten-minute.intermediate": "fcfa6b88a754bf882e3995ede6544d48b067646b8566b428bd1743af06a7fb1a",
            "metolius.rock-rings.ten-minute": "f6c1355a79dc42ddf27179e92fcd699357af9f4eeab312ab3ccb78da21c19aa4",
            "metolius.simulator-3d.advanced": "40d037396d9bbaedd1237d2663de51ca6a295f34264bc28de457f8c088100294",
            "metolius.simulator-3d.entry": "0c1ebe18356ed3cafaf8510c74f9293b698e9561823a0daa926a9d07b2c152b4",
            "metolius.simulator-3d.intermediate": "6db5519b82f422d4e6cf127485448ab6ff1279a62babfab3173cbc39412a894f",
            "rei-hangboard-training-101": "f7f505a1e1c96673ede1c74f3fab2ba761f63917131414d4252d214ffc8e5902",
            "rei.hangboard-sample-workout": "47895f549611501d6babc09488e6678505582c708abd6cb2e179a7f2626816f4",
            "research.abrahangs": "fbc3f6b6c5dbce69fcdaecd072e4f6d8e9206db051ff6fb97501d3fc84eebfd9",
            "research.eva-int-hangs": "51d946a895fb2e4c0efc2f520dd9b87450ca98e6db08ccb26d21826ea70ddab8",
            "research.force-feedback-f100": "4104d2c8de95b4cbe6a554106b980f764990f774091f8befb1add9795c32be0e",
            "research.force-feedback-f80": "d4f0bf643e0a936143acb1b54faecc83a04c99b179197fc8e276354d8c1aee11",
            "research.max-hangs": "219bcf2112f203a4732d831665f0cc00c395e0ee287e4618bdbfb93a34720903",
            "research.megos-one-arm-7-3": "069b713030fd32fbae5b5e47c2f1797fe1ed36a8da41d8282307b98fc76c8538",
            "research.seven-three-repeaters": "3fda2dfbe46c33b325977c3b931ef0c1359a0208129db60a236786cd128a028e",
            "lattice.7-3.aerobic-capacity": "0f54555fbb802a4982bd774fcca24917cd9dc0caa942040a75429e4202c22b00",
            "lattice.7-3.aerobic-power": "439134092eeb2ed132369081bbab3ca4d4a8d239768e86b45b1c52d363cb65db",
            "lattice.7-3.anaerobic-capacity": "68eb7f9ff472f9f9cd8b9ab58c95828d7bd254e2d07b450a42bc6d81ead1239b",
            "rock-prodigy.original-advanced": "fd39b9ace30c97dfad1cf092d53bffbcf74dfaeaf6c84d83c1d21fde087acbb8",
            "rock-prodigy.original-beginner": "6f2d1013077d583e7268b8b4e4ea2382db4344f1bc554c3d92994730b18b3298",
            "rock-prodigy.pivot-intermediate": "6d3c228cf46f04cbf5ebd3f517ab6540820271e2315d204a500a9f19ab324999",
            "rock-prodigy.pivot-introductory": "329429e47a09b10dfef40ff01f11b49a93f81d65ed3b322c1f46408bdffef163",
            "rock-prodigy.rptc-intermediate": "3b8654fb3e13c1ba66821ed397491c7e8365adaf1e60e1f89cd307c91834eab9",
            "rptc.seven-three-repeaters": "24ad51f906cb766a6d72aa7530c4d665a64a3e9e9aa568eac01907f995efc819",
            "tension-6-6-6-plus": "92339747eb98566604d14dff8324a562ba7609a39e42e388e21624b41440bc79",
            "tension-6-and-10": "1b395c05eb721a15177477b27269f18279e4a01d5cd8c5c176b74848a28b264d",
            "tension-long-hangs": "fdd974db4ad0ebcaab2b6806099ab47e7cd368c5230e7d93bea79246ea56b4a0",
            "tension-single-hangs": "44c57d1915789b9198242d1df26ee77878fbb4184c65685a05741c33fa800abc",
        ]
        let library = try XCTUnwrap(JSONSerialization.jsonObject(with: bundledPlanLibraryData()) as? [String: Any])
        let blocks = Dictionary(uniqueKeysWithValues: (library["blocks"] as! [[String: Any]]).map {
            ($0["id"] as! String, $0["steps"] as! [[String: Any]])
        })
        let plans = library["plans"] as! [[String: Any]]
        XCTAssertEqual(Set(plans.map { $0["id"] as! String }), Set(expected.keys))
        for plan in plans {
            var steps: [[String: Any]] = []
            for reference in plan["blocks"] as! [[String: Any]] {
                let pattern = blocks[reference["blockID"] as! String]!
                let count = reference["repeatCount"] as? Int ?? 1
                let ids = reference["stepIDs"] as? [String] ?? []
                let titles = reference["stepTitles"] as? [String] ?? []
                for repetition in 0..<count {
                    for (index, template) in pattern.enumerated() {
                        var step = template
                        if count > 1 && ids.count == pattern.count * count {
                            step["id"] = ids[repetition * pattern.count + index]
                        } else {
                            let stem = ids.isEmpty ? template["id"] as! String : ids[index]
                            step["id"] = count > 1 ? "\(stem)-\(repetition + 1)" : stem
                        }
                        if !titles.isEmpty {
                            step["title"] = titles.count == pattern.count
                                ? titles[index] : titles[repetition * pattern.count + index]
                        }
                        steps.append(step)
                    }
                }
            }
            var body: [String: Any] = ["id": plan["id"]!, "metadata": plan["metadata"]!, "steps": steps]
            body["boardID"] = plan["boardID"]
            let canonical = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
            let actual = SHA256.hash(data: canonical).map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(actual, expected[plan["id"] as! String], plan["id"] as! String)
        }
    }

    func testLatticeSevenThreePlansPreserveSourceTimingTargetsAndEdgeChoice() throws {
        let expected: [(String, Int, Int, Int, Int, Int)] = [
            ("lattice.7-3.aerobic-capacity", 5, 18, 30, 240, 1860),
            ("lattice.7-3.aerobic-power", 6, 12, 50, 240, 1920),
            ("lattice.7-3.anaerobic-capacity", 6, 5, 70, 180, 1200)
        ]
        for (id, setCount, reps, percent, recovery, duration) in expected {
            let plan = try XCTUnwrap(PlanCatalog.plan(id: id))
            let metadata = try XCTUnwrap(PlanCatalog.metadata(for: id))
            XCTAssertNil(plan.boardID)
            XCTAssertEqual(metadata.category, "manufacturer")
            XCTAssertEqual(metadata.focus, .fingerEndurance)
            XCTAssertEqual(metadata.level, "Endurance")
            XCTAssertEqual(metadata.provenance, .official)
            XCTAssertEqual(metadata.targetPercentOfMax, percent)
            XCTAssertEqual(metadata.groupID, "lattice.7-3")
            XCTAssertEqual(metadata.groupTitle, "Lattice · 7/3 Repeaters")
            XCTAssertEqual(metadata.tags, ["built-in", "manufacturer"])
            XCTAssertEqual(plan.duration, TimeInterval(duration))
            XCTAssertTrue(TrainingEdgeSelection.requiresDepthChoice(for: plan))
            XCTAssertEqual(plan.steps.filter { !$0.isRestStep }.count, setCount * reps)
            let work = plan.steps.filter { !$0.isRestStep }
            XCTAssertTrue(work.allSatisfy { $0.duration == 7 && $0.handUse == .double })
            XCTAssertTrue(work.allSatisfy { $0.fingerConfiguration == nil && $0.gripType == nil })
            XCTAssertTrue(work.allSatisfy { $0.segments.first?.duration == 7 && $0.segments.first?.timing == .fixed })
            var expectedDurations: [TimeInterval] = []
            for set in 0..<setCount {
                for _ in 0..<reps { expectedDurations += [7, 3] }
                if set < setCount - 1 { expectedDurations.append(TimeInterval(recovery)) }
            }
            XCTAssertEqual(plan.steps.map(\.duration), expectedDurations)
            let expectedPhases: [WorkoutPhase] = expectedDurations.map { $0 == 7 ? .hang : .rest }
            XCTAssertEqual(plan.steps.map(\.phase), expectedPhases)
            XCTAssertTrue(work.allSatisfy { step in
                guard case .tasks(let tasks)? = step.segments.first?.target else { return false }
                return tasks.count == 1 && tasks[0].count == 2 && tasks[0].allSatisfy {
                    $0.target?.kind == .edge && $0.target?.depth == nil
                }
            })
        }

        let canonical = try XCTUnwrap(PlanCatalog.plan(id: "lattice.7-3.aerobic-capacity"))
        let selected = try XCTUnwrap(TrainingEdgeSelection.selecting(19, in: canonical, on: BoardCatalog.defaultBoard))
        XCTAssertEqual(PlanCatalog.plan(id: canonical.id), canonical)
        XCTAssertNotEqual(selected, canonical)
        XCTAssertTrue(selected.steps.filter { !$0.isRestStep }.allSatisfy { step in
            guard case .tasks(let tasks)? = step.segments.first?.target else { return false }
            return tasks.flatMap { $0 }.allSatisfy {
                $0.target?.depth == .measured(.init(minimum: 19, maximum: 19))
            }
        })

        let tripleRung = try XCTUnwrap(BoardCatalog.packageStore.board(id: "lattice-triple-rung"))
        XCTAssertEqual(TrainingEdgeSelection.availableDepths(for: canonical, on: tripleRung), [45, 20, 10])
        let selected20 = try XCTUnwrap(TrainingEdgeSelection.selecting(20, in: canonical, on: tripleRung))
        XCTAssertTrue(PlanHoldSubstitutions.requests(for: selected20, on: tripleRung).isEmpty)
    }

    func testImportedHangboardWarmUpsResolveAndAppearInFocusSearch() throws {
        let store = try PlanLibraryStore(builtInData: bundledPlanLibraryData(), packageStore: BoardCatalog.packageStore)
        let expected = [
            "warmup.pitchsix.recruitment-prep": (pulls: 24, duration: TimeInterval(570)),
            "warmup.entralpi.max-hang-ramp": (pulls: 3, duration: TimeInterval(135))
        ]
        for (id, value) in expected {
            let plan = try XCTUnwrap(store.plan(id: id))
            let metadata = try XCTUnwrap(PlanCatalog.metadata(for: id))
            XCTAssertEqual(metadata.focus, .warmUp)
            XCTAssertEqual(metadata.provenance, .adapted)
            XCTAssertTrue(plan.matchesWorkoutSearch("warmup", metadata: metadata))
            XCTAssertEqual(plan.duration, value.duration)
            let work = plan.steps.filter { !$0.isRestStep }
            XCTAssertEqual(work.count, value.pulls)
            XCTAssertTrue(work.allSatisfy { $0.duration == 5 && $0.segments.first?.timing == .fixed })
            XCTAssertTrue(work.allSatisfy { $0.fingerConfiguration == nil && $0.externalLoadKGF == nil })
            for boardID in ["beastmaker-1000", "metolius.wood-grips-compact-ii"] {
                let board = try XCTUnwrap(BoardCatalog.board(for: boardID))
                for step in work {
                    let target = try XCTUnwrap(step.segments.first?.target)
                    let resolved = try ContactResolver.resolve(target, step: step, board: board)
                    XCTAssertEqual(resolved.count, 1, "\(id) on \(boardID)")
                    XCTAssertEqual(resolved.first?.count, step.handUse == .single ? 1 : 2)
                }
            }
        }
        let pitchsix = try XCTUnwrap(store.plan(id: "warmup.pitchsix.recruitment-prep"))
        XCTAssertTrue(pitchsix.steps.filter { !$0.isRestStep }.allSatisfy {
            $0.action == .isometricPull && $0.handUse == .single && $0.gripType == .halfCrimp
        })
        let ramp = try XCTUnwrap(store.plan(id: "warmup.entralpi.max-hang-ramp"))
        XCTAssertTrue(ramp.steps.filter { !$0.isRestStep }.allSatisfy {
            $0.action == .hang && $0.handUse == .double && $0.gripType == nil
        })
    }

    @MainActor
    func testImportedHangboardWarmUpsAreIncompatibleWithoutEdges() throws {
        let owner = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().lastPathComponent
        let suiteName = "PlanStorageTests.\(owner).warmupCompatibility.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = AppStore(defaults: defaults)
        let board = handSideBoard(id: "fixture.jug-only",
            contacts: [PhysicalContact(id: "jug", name: "Jug", kind: .jug)])
        for id in ["warmup.pitchsix.recruitment-prep", "warmup.entralpi.max-hang-ramp"] {
            let plan = try XCTUnwrap(PlanCatalog.plan(id: id))
            XCTAssertTrue(store.isIncompatible(plan, on: board), id)
        }
    }

    func testPublishedHangboardPresetsAreSourceLinkedAndDistinct() throws {
        let ids: Set<String> = [
            "beastmaker-max-hangs", "beastmaker-repeaters",
            "tension-6-and-10", "tension-6-6-6-plus", "tension-single-hangs", "tension-long-hangs",
            "cameron-horst-two-handed-7-53", "cameron-horst-one-arm", "rei-hangboard-training-101",
            "rock-prodigy.original-beginner", "rock-prodigy.rptc-intermediate", "rock-prodigy.original-advanced",
            "rock-prodigy.pivot-introductory", "rock-prodigy.pivot-intermediate"
        ]
        let plans = PlanCatalog.all.filter { ids.contains($0.id) }
        XCTAssertEqual(Set(plans.map(\.id)), ids)
        for plan in plans {
            XCTAssertEqual(plan.provenance, .adapted)
            XCTAssertNotNil(plan.sourceURL)
            XCTAssertFalse(plan.steps.isEmpty)
            let metadata = try XCTUnwrap(PlanCatalog.metadata(for: plan.id))
            XCTAssertTrue(metadata.notes.contains { $0.contains("2026-10-05") })
        }
        XCTAssertNotNil(PlanCatalog.plan(id: "coach.horst-seven-fifty-three"))
        XCTAssertNotNil(PlanCatalog.plan(id: "rptc.seven-three-repeaters"))
        XCTAssertNotNil(PlanCatalog.plan(id: "rei.hangboard-sample-workout"))
    }

    func testPublishedPresetsPreserveSourceCountsAndWorkRestBoundaries() throws {
        let expected: [(String, Int, TimeInterval)] = [
            ("beastmaker-max-hangs", 3, 10), ("beastmaker-repeaters", 6, 7),
            ("tension-6-and-10", 20, 6), ("tension-single-hangs", 4, 4),
            ("cameron-horst-two-handed-7-53", 9, 7), ("cameron-horst-one-arm", 10, 5),
            ("rei-hangboard-training-101", 16, 10),
            ("rock-prodigy.original-beginner", 30, 10), ("rock-prodigy.original-advanced", 108, 7),
            ("rock-prodigy.rptc-intermediate", 85, 7)
        ]
        for (id, count, duration) in expected {
            let plan = try XCTUnwrap(PlanCatalog.plan(id: id))
            let work = plan.steps.flatMap(\.segments).filter { $0.kind == .work }
            XCTAssertEqual(work.count, count, id)
            XCTAssertTrue(work.allSatisfy { $0.timing == .fixed && $0.duration == duration }, id)
            XCTAssertTrue(plan.steps.flatMap(\.segments).filter { $0.kind == .rest }.allSatisfy { $0.target == nil }, id)
        }
        let oneArm = try XCTUnwrap(PlanCatalog.plan(id: "cameron-horst-one-arm"))
        XCTAssertEqual(oneArm.steps.filter { $0.phase == .hang }.map(\.side),
                       (0..<5).flatMap { _ in [WorkoutSide.left, .right] })
        XCTAssertEqual(oneArm.steps.filter { $0.phase == .rest }.map(\.duration), [180, 180, 180, 180])
    }

    func testFailurePresetsUseObservedStopwatchWorkRatherThanFixedHangClaims() throws {
        for (id, count) in [("tension-6-6-6-plus", 4), ("tension-long-hangs", 3)] {
            let plan = try XCTUnwrap(PlanCatalog.plan(id: id))
            let work = plan.steps.flatMap(\.segments).filter { $0.kind == .work }
            XCTAssertEqual(work.count, count)
            XCTAssertTrue(work.allSatisfy { $0.timing == .stopwatch && $0.duration == nil })
            XCTAssertTrue(plan.steps.filter { $0.phase == .hang }.allSatisfy { $0.duration == 0 && $0.instruction.contains("Done") })
        }
    }

    func testPivotPresetsKeepSourceRotationBreaksAndFinalRecovery() throws {
        for (id, rotations, lastRest) in [
            ("rock-prodigy.pivot-introductory", 3, 10.0),
            ("rock-prodigy.pivot-intermediate", 4, 5.0)
        ] {
            let sourcePlan = try XCTUnwrap(CanonicalPlanSourceFixture.all.first { $0.id == id })
            XCTAssertEqual(sourcePlan.boardID, "trango.rock-prodigy-pivot")
            let breaks = sourcePlan.steps.filter { $0.id.contains("-rotate-") }
            XCTAssertEqual(breaks.count, rotations)
            XCTAssertTrue(breaks.allSatisfy { $0.duration == 120 && $0.phase == .rest })
            let plan = try XCTUnwrap(PlanCatalog.plan(id: id))
            XCTAssertEqual(plan.steps.last?.phase, .rest)
            XCTAssertEqual(plan.steps.last?.duration, lastRest)
        }
    }

    @MainActor
    func testPublishedPresetsResolveOnEveryCompatibleBoardAndKeepPackageRestrictions() throws {
        let ids: Set<String> = [
            "beastmaker-max-hangs", "beastmaker-repeaters",
            "tension-6-and-10", "tension-6-6-6-plus", "tension-single-hangs", "tension-long-hangs",
            "cameron-horst-two-handed-7-53", "cameron-horst-one-arm", "rei-hangboard-training-101",
            "rock-prodigy.original-beginner", "rock-prodigy.rptc-intermediate", "rock-prodigy.original-advanced",
            "rock-prodigy.pivot-introductory", "rock-prodigy.pivot-intermediate"
        ]
        let suiteName = "PlanStorageTests.publishedCompatibility.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = AppStore(defaults: defaults)
        var compatibleIDs = Set<String>()
        for board in BoardCatalog.all {
            store.selectBoard(board)
            for plan in PlanCatalog.all where ids.contains(plan.id) {
                XCTAssertEqual(store.plans.contains { $0.id == plan.id },
                               plan.boardID == nil || plan.boardID == board.id,
                               "\(plan.id) availability on \(board.id)")
                guard plan.boardID == nil || plan.boardID == board.id,
                      !store.isIncompatible(plan, on: board) else { continue }
                compatibleIDs.insert(plan.id)
                for step in plan.steps {
                    let materialized = WorkoutSessionHandResolver.materialized(
                        step, preference: .both, boardIsOneHanded: board.isOneHanded)
                    for segment in materialized.segments where segment.kind == .work {
                        guard let target = segment.target, !target.isSelfSelected else { continue }
                        let tasks = try ContactResolver.resolve(target, step: materialized, board: board)
                        for contacts in tasks {
                            XCTAssertFalse(contacts.isEmpty, "\(plan.id) / \(step.id) on \(board.id)")
                            XCTAssertTrue(Set(contacts.map(\.id)).isSubset(of: Set(board.contacts.map(\.id))))
                            XCTAssertEqual(contacts.count, step.handUse == .single ? 1 : 2,
                                           "Resolved contacts must retain the prescribed hand count")
                        }
                    }
                }
                if plan.id.hasPrefix("rock-prodigy.pivot-") {
                    XCTAssertEqual(board.id, "trango.rock-prodigy-pivot")
                    XCTAssertTrue(plan.steps.allSatisfy { store.contactIDs(for: $0, on: board).isEmpty },
                                  "Manual orientation prescriptions must not invent highlights")
                }
            }
        }
        XCTAssertEqual(compatibleIDs, ids, "Every new preset must have a supported board")
    }

    func testSourceExplicitOneArmPlansAndRPTCChoiceKeepTheirHandCounts() throws {
        for planID in ["research.force-feedback-f100", "hoopers-beta.introductory-home-hangboard"] {
            let plan = try XCTUnwrap(CanonicalPlanSourceFixture.all.first { $0.id == planID })
            let singleArmSteps = plan.steps.filter {
                planID == "research.force-feedback-f100"
                    ? $0.id.hasPrefix("f100-set-")
                    : $0.id.hasPrefix("hoopers-intro-round-2-set-") && $0.id.contains("-rep-")
            }
            XCTAssertEqual(singleArmSteps.count, planID == "research.force-feedback-f100" ? 24 : 30)
            for step in singleArmSteps {
                let task = try XCTUnwrap(step.segments.first?.target?.planTasks?.only)
                XCTAssertEqual(task.count, 1, step.id)
                XCTAssertEqual(task[0].side, step.id.hasSuffix("-left") ? .left : .right, step.id)
            }
        }

        let rptc = try XCTUnwrap(
            CanonicalPlanSourceFixture.all.first { $0.id == "rptc.seven-three-repeaters" }
        )
        for step in rptc.steps.prefix(7) {
            let task = try XCTUnwrap(step.segments.first?.target?.planTasks?.only)
            XCTAssertEqual(task.count, 2, step.id)
            XCTAssertTrue(task.allSatisfy { $0.target == nil }, step.id)
        }
    }

    func testMethodOffsetPullUpsUseJugAndSmallEdgeSimultaneously() throws {
        let plan = try XCTUnwrap(
            CanonicalPlanSourceFixture.all.first { $0.id == "method.intermediate-hangboarding.emom" }
        )
        let step = try XCTUnwrap(plan.steps.first { $0.id == "method-emom-minute-7" })
        let work = step.segments.filter { $0.kind == .work }
        XCTAssertEqual(work.count, 1)
        let task = try XCTUnwrap(work.first?.target?.planTasks?.only)
        XCTAssertEqual(task.count, 2)
        XCTAssertEqual(task.map { $0.target?.kind }, [.jug, .edge])
        XCTAssertEqual(step.duration, 60)
        XCTAssertEqual(work.first?.timing, .undefined)
        XCTAssertNil(work.first?.duration)
        XCTAssertFalse(step.segments.contains { $0.kind == .rest })
        XCTAssertTrue(step.restsAfterCompletion)
        XCTAssertEqual(step.repTargets.first?.minimum, 3)
    }

    private func semanticTargets(_ step: WorkoutStep) -> [ContactRequirement] {
        let predicates = step.segments
            .filter { $0.kind == .work }
            .flatMap { $0.target?.planTasks ?? [] }
            .flatMap { $0.map { $0.target?.legacyRequirement ?? ContactRequirement() } }
        return Array(predicates.reduce(into: [ContactRequirement]()) { result, predicate in
            if !result.contains(predicate) { result.append(predicate) }
        })
    }

    private func semanticTargets(_ requirements: [ContactRequirement]) -> [ContactRequirement] {
        requirements.map {
            ContactRequirement(kind: $0.kind, shape: $0.shape, depth: $0.depth,
                               fingerCapacity: $0.fingerCapacity)
        }
    }

    func testBoardSpecificPlanRejectsTwoHandTaskWithOnlyOneCapacityOneContact() {
        let board = BoardRevision(
            id: "fixture.one-contact", revisionID: "test", manufacturer: "Fixture",
            name: "One contact", subtitle: "", dimensions: nil, aspectRatio: 1,
            contacts: [PhysicalContact(
                id: "edge", name: "Edge", kind: .edge, handCapacity: 1
            )],
            productURL: URL(string: "https://example.com/board")!, photoAssetName: nil
        )
        let hand = PlanHandTarget(target: .init(kind: .edge))
        let step = WorkoutStepDefinition(
            id: "hang", title: "Hang", instruction: "", accessory: "",
            duration: 7, phase: .hang,
            segments: [WorkoutSegmentDefinition(
                kind: .work, target: .tasks([[hand, hand]]),
                timing: .fixed, duration: 7
            )]
        )
        let library = PlanLibraryDefinition(
            metadata: PlanLibraryMetadata(
                id: "fixture.library", title: "Fixture", generatedAt: "2026-09-28"
            ),
            blocks: [WorkoutBlockDefinition(id: "block", steps: [step])],
            plans: [PlanDefinition(
                id: "fixture.plan",
                metadata: PlanMetadata(
                    title: "Fixture", subtitle: "", level: "", sourceLabel: "Fixture",
                    sourceURL: URL(string: "https://example.com/plan"), provenance: .adapted
                ),
                boardID: board.id, blocks: [WorkoutBlockReference(blockID: "block")]
            )]
        )
        XCTAssertTrue(library.validationIssues(availableBoards: [board]).contains {
            $0.path.hasSuffix("target.tasks[0]")
        })
    }

    func testHoldDepthMatchesOnlySupportedEvidencePairs() {
        let large = HoldDepth.category(.large)
        let medium = HoldDepth.category(.medium)
        let tenToTwenty = HoldDepth.range(MillimeterRange(minimum: 10, maximum: 20))
        let twentyToThirty = HoldDepth.range(MillimeterRange(minimum: 20, maximum: 30))
        let thirtyToForty = HoldDepth.range(MillimeterRange(minimum: 30, maximum: 40))

        XCTAssertTrue(large.matches(.category(.large)))
        XCTAssertFalse(large.matches(medium))
        XCTAssertFalse(large.matches(tenToTwenty))
        XCTAssertFalse(large.matches(twentyToThirty))
        XCTAssertTrue(twentyToThirty.matches(thirtyToForty))
        XCTAssertFalse(twentyToThirty.matches(.category(.large)))
        XCTAssertFalse(large.matches(nil))
        XCTAssertFalse(twentyToThirty.matches(nil))
    }

    func testNamedDepthCategoriesDoNotInferMeasuredDepths() {
        let small = HoldDepth.category(.small)
        let medium = HoldDepth.category(.medium)
        let fourteen = HoldDepth.range(MillimeterRange(minimum: 14, maximum: 14))
        let fifteen = HoldDepth.range(MillimeterRange(minimum: 15, maximum: 15))
        let nineteen = HoldDepth.range(MillimeterRange(minimum: 19, maximum: 19))
        let twenty = HoldDepth.range(MillimeterRange(minimum: 20, maximum: 20))

        XCTAssertFalse(small.matches(fourteen))
        XCTAssertFalse(small.matches(fifteen))
        XCTAssertFalse(small.matches(nineteen))
        XCTAssertFalse(medium.matches(nineteen))
        XCTAssertFalse(small.matches(twenty))
    }

    func testNumericDepthsRequireActualIntervalOverlap() {
        let twenty = HoldDepth.range(.init(minimum: 20, maximum: 20))
        XCTAssertTrue(twenty.matches(.range(.init(minimum: 20, maximum: 20))))
        XCTAssertTrue(twenty.matches(.range(.init(minimum: 18, maximum: 22))))
        XCTAssertFalse(twenty.matches(.range(.init(minimum: 19, maximum: 19))))
        XCTAssertFalse(twenty.matches(.range(.init(minimum: 21, maximum: 21))))
        XCTAssertFalse(twenty.matches(.range(.init(minimum: 20.01, maximum: 22))))
        XCTAssertFalse(twenty.matches(.range(.init(minimum: 18, maximum: 19.99))))
    }

    func testMetoliusIntermediateSmallEdgeRetainsSourceSizeCategory() throws {
        let step = try XCTUnwrap(
            CanonicalPlanSourceFixture.plan("metolius.generic-ten-minute.intermediate").steps.first {
                $0.id == "intermediate.minute-3.task-1"
            }
        )
        let depth = try XCTUnwrap(step.workRequirements.first?.depth)

        XCTAssertEqual(depth, .category(.small))
        XCTAssertTrue(depth.matches(.category(.small)))
        XCTAssertFalse(depth.matches(.range(.init(minimum: 19, maximum: 19))))
    }

    func testHoldDepthEncodesAndDecodesTaggedCategoryAndRange() throws {
        let categoryData = try JSONEncoder().encode(HoldDepth.category(.large))
        XCTAssertEqual(
            try JSONSerialization.jsonObject(with: categoryData) as? [String: String],
            ["category": "large"]
        )
        XCTAssertEqual(
            try JSONDecoder().decode(HoldDepth.self, from: categoryData),
            .category(.large)
        )

        let rangeData = try JSONEncoder().encode(
            HoldDepth.range(MillimeterRange(minimum: 25, maximum: 30))
        )
        XCTAssertEqual(
            try JSONSerialization.jsonObject(with: rangeData) as? [String: [String: Double]],
            ["range": ["minimum": 25, "maximum": 30]]
        )
        XCTAssertEqual(
            try JSONDecoder().decode(HoldDepth.self, from: rangeData),
            .range(MillimeterRange(minimum: 25, maximum: 30))
        )
    }

    func testPhysicalContactCanRecordForgeStyleCategoricalDepth() {
        let contact = PhysicalContact(
            id: "forge-large-flat-edge",
            name: "Large flat edge",
            kind: .edge,
            shape: .flat,
            depth: .category(.large)
        )

        XCTAssertEqual(contact.depth, .category(.large))
    }

    func testPlanDecodesRequirementWithoutContactIDs() throws {
        let target = try JSONDecoder().decode(
            ContactRequirement.self,
            from: Data(
                #"{"kind":"edge","depth":{"range":{"minimum":18,"maximum":22}},"selection":"bilateralPair"}"#.utf8
            )
        )

        XCTAssertEqual(target.kind, .edge)
        XCTAssertEqual(
            target.depth,
            .range(MillimeterRange(minimum: 18, maximum: 22))
        )
        XCTAssertEqual(target.selection, .bilateralPair)
    }

    func testContactRequirementRejectsEveryFormerTargetKey() throws {
        let formerKeys = [
            "semantic",
            "semantics",
            "hold" + "IDs",
            "fallback" + "Features"
        ]

        for formerKey in formerKeys {
            let data = try JSONSerialization.data(withJSONObject: [
                formerKey: [],
                "selection": "single"
            ])
            XCTAssertThrowsError(
                try JSONDecoder().decode(ContactRequirement.self, from: data),
                formerKey
            )
        }
    }

    func testPlanLibraryRejectsFormerBoardMappingRoot() throws {
        let data = try JSONSerialization.data(withJSONObject: [
            "metadata": [
                "id": "fixture",
                "title": "Fixture",
                "generatedAt": "2026-09-12"
            ],
            "blocks": [],
            "plans": [],
            "board" + "Mappings": []
        ])

        XCTAssertThrowsError(try JSONDecoder().decode(PlanLibraryDefinition.self, from: data))
    }

    func testMegosRepeaterPlanPreservesStructuredSideSequence() throws {
        let plan = try XCTUnwrap(PlanCatalog.plan(id: "research.megos-one-arm-7-3"))
        // The composed plan starts with source-provided warm-up hangs. The
        // source-order assertions below intentionally cover only the 48
        // unilateral main-set repetitions.
        let workSteps = plan.steps.filter {
            $0.phase == .hang && $0.id.hasPrefix("megos-7-3-set-")
        }

        let expectedSides = (1...6).flatMap { _ in
            Array(repeating: WorkoutSide.left, count: 4)
                + Array(repeating: WorkoutSide.right, count: 4)
        }

        let expectedIDs = (1...6).flatMap { set in
            [WorkoutSide.left, .right].flatMap { side in
                (1...4).map { repetition in
                    "megos-7-3-set-\(set)-\(side.rawValue)-rep-\(repetition).segment-1"
                }
            }
        }

        XCTAssertEqual(workSteps.map(\.side), expectedSides)
        XCTAssertEqual(workSteps.map(\.id), expectedIDs)
        XCTAssertTrue(workSteps.allSatisfy { $0.handUse == .single })
        XCTAssertTrue(workSteps.allSatisfy { $0.action == .hang })
        XCTAssertTrue(workSteps.allSatisfy { $0.activeDuration == 7 })
    }

    func testMegosRepeaterPlanKeepsEveryFourthRecovery() throws {
        let plan = try XCTUnwrap(PlanCatalog.plan(id: "research.megos-one-arm-7-3"))
        let terminalStep = try XCTUnwrap(plan.steps.last)

        XCTAssertEqual(terminalStep.phase, .rest)
        XCTAssertEqual(terminalStep.duration, 3)
        XCTAssertEqual(terminalStep.accessory, "3s rest")
    }

    func testMegosRepeaterPlanPreservesOrderedRestsAndSetRecovery() throws {
        let plan = try XCTUnwrap(PlanCatalog.plan(id: "research.megos-one-arm-7-3"))
        var stepIndex = 0

        for set in 1...6 {
            for side in [WorkoutSide.left, .right] {
                for repetition in 1...4 {
                    let hang = plan.steps[stepIndex]
                    XCTAssertEqual(hang.phase, .hang, "set \(set), \(side), rep \(repetition)")
                    XCTAssertEqual(hang.side, side, "set \(set), \(side), rep \(repetition)")
                    XCTAssertEqual(hang.duration, 7, "set \(set), \(side), rep \(repetition)")
                    stepIndex += 1

                    let repetitionRest = plan.steps[stepIndex]
                    XCTAssertEqual(repetitionRest.phase, .rest, "set \(set), \(side), rep \(repetition)")
                    XCTAssertEqual(repetitionRest.duration, 3, "set \(set), \(side), rep \(repetition)")
                    stepIndex += 1
                }
            }

            if set < 6 {
                let setRecovery = plan.steps[stepIndex]
                XCTAssertEqual(setRecovery.phase, .rest, "set \(set) recovery")
                XCTAssertEqual(setRecovery.duration, 120, "set \(set) recovery")
                stepIndex += 1
            }
        }

        XCTAssertEqual(stepIndex, plan.steps.count)
        XCTAssertEqual(plan.duration, 1_080)
    }

    func testPortraitTimerLayoutKeepsTimerOnOneLineWithoutSupportingStatus() {
        XCTAssertEqual(WorkoutPresentationContent.portraitTimerLineLimit, 1)
    }

    func testMetadataRoundTripsCurrentSchema() throws {
        let metadata = PlanMetadata(
            title: "Test plan",
            subtitle: "Test subtitle",
            level: "Test",
            sourceLabel: "Test fixture",
            sourceURL: URL(string: "https://example.com/test")!,
            provenance: .adapted,
            category: "test",
            tags: [],
            notes: []
        )

        let encoded = try JSONEncoder().encode(metadata)
        let decoded = try JSONDecoder().decode(PlanMetadata.self, from: encoded)

        XCTAssertEqual(decoded, metadata)
    }

    func testMetadataDecodesDocumentsWithUnknownPersistedFields() throws {
        let data = Data(
            #"""
            {
              "title": "Test plan",
              "subtitle": "Test subtitle",
              "level": "Test",
              "sourceLabel": "Test fixture",
              "sourceURL": "https://example.com/test",
              "provenance": "adapted",
              "category": "test",
              "tags": [],
              "retiredMetadataField": "retired value",
              "notes": []
            }
            """#.utf8
        )

        let decoded = try JSONDecoder().decode(PlanMetadata.self, from: data)

        XCTAssertEqual(decoded.title, "Test plan")
        XCTAssertEqual(decoded.category, "test")
    }

    func testLandscapePreStartPresentationKeepsCueContentAndAvailableStopwatch() {
        let step = WorkoutStep(
            id: "stopwatch-step",
            number: 1,
            title: "Maximum hang",
            instruction: "Hang with both hands.",
            accessory: "Record the observed duration.",
            duration: 60,
            phase: .hang,
            segments: [
                WorkoutSegment(kind: .work, target: nil, timing: .stopwatch, duration: nil)
            ]
        )
        let stopwatchKey = WorkoutActivitySegmentKey(stepID: step.id, segmentIndex: 0)

        let presentation = WorkoutLandscapePreStartPresentation.content(
            for: step,
            countdown: 0,
            isResting: false,
            isComplete: false,
            currentStopwatchKey: stopwatchKey
        )

        XCTAssertEqual(
            presentation.cueCardContent?.rows,
            [
                .init(kind: .instruction, text: "Hang with both hands."),
                .init(kind: .accessory, text: "Record the observed duration.")
            ]
        )
        XCTAssertEqual(presentation.cueCardContent?.title, "Instructions")
        XCTAssertEqual(presentation.stopwatchKey, stopwatchKey)
    }

    func testLandscapePreStartPresentationHidesStopwatchOutsideActiveWork() {
        let stopwatchKey = WorkoutActivitySegmentKey(stepID: "stopwatch-step", segmentIndex: 0)
        let step = WorkoutStep(
            id: "stopwatch-step",
            number: 1,
            title: "Maximum hang",
            instruction: "Hang with both hands.",
            accessory: "",
            duration: 60,
            phase: .hang)

        XCTAssertNil(
            WorkoutLandscapePreStartPresentation.content(
                for: step,
                countdown: 3,
                isResting: false,
                isComplete: false,
                currentStopwatchKey: stopwatchKey
            ).stopwatchKey
        )
        XCTAssertNil(
            WorkoutLandscapePreStartPresentation.content(
                for: step,
                countdown: 0,
                isResting: true,
                isComplete: false,
                currentStopwatchKey: stopwatchKey
            ).stopwatchKey
        )
        XCTAssertNil(
            WorkoutLandscapePreStartPresentation.content(
                for: step,
                countdown: 0,
                isResting: false,
                isComplete: true,
                currentStopwatchKey: stopwatchKey
            ).stopwatchKey
        )
    }

    func testLandscapeControlLayoutUsesCompactControlsBeforeTheFirstStart() {
        XCTAssertTrue(
            WorkoutLandscapeControlLayoutPolicy.usesCompactControls(
                isFirstStart: true,
                countdown: 0,
                isComplete: false
            )
        )
        XCTAssertFalse(
            WorkoutLandscapeControlLayoutPolicy.usesCompactControls(
                isFirstStart: false,
                countdown: 0,
                isComplete: false
            )
        )
        XCTAssertFalse(
            WorkoutLandscapeControlLayoutPolicy.usesCompactControls(
                isFirstStart: true,
                countdown: 3,
                isComplete: false
            )
        )
        XCTAssertFalse(
            WorkoutLandscapeControlLayoutPolicy.usesCompactControls(
                isFirstStart: true,
                countdown: 0,
                isComplete: true
            )
        )
    }

    func testPlanLibraryStoreIgnoresFormerSchemaVersionField() throws {
        let data = Data(
            #"""
            {
              "schemaVersion": 3,
              "metadata": {
                "id": "legacy.plan-library",
                "title": "Legacy plan library",
                "generatedAt": "2026-08-24",
                "notes": []
              },
              "blocks": [],
              "plans": []
            }
            """#.utf8
        )

        XCTAssertNoThrow(try PlanLibraryStore(data: data))
    }

    func testPlanLibraryStoreIgnoresFormerMetadataVersionField() throws {
        let data = Data(
            #"""
            {
              "metadata": {
                "id": "legacy.plan-library",
                "version": "3.0.0",
                "title": "Legacy plan library",
                "generatedAt": "2026-08-24",
                "notes": []
              },
              "blocks": [],
              "plans": []
            }
            """#.utf8
        )

        XCTAssertNoThrow(try PlanLibraryStore(data: data))
    }

    func testPlanLibraryStoreEncodingOmitsFormerVersionFields() throws {
        let store = try PlanLibraryStore(
            definition: makeLibrary(
                steps: [
                    makeStep(
                        id: "conditioning",
                        duration: 30,
                        phase: .conditioning,
                        targets: [],
                        segments: []
                    )
                ]
            )
        )
        let document = try XCTUnwrap(
            JSONSerialization.jsonObject(with: try store.encodedData()) as? [String: Any]
        )
        let metadata = try XCTUnwrap(document["metadata"] as? [String: Any])

        XCTAssertNil(document["schemaVersion"])
        XCTAssertNil(metadata["version"])
    }

    func testBundledPlanLibraryUsesOrderedHandTasks() throws {
        let data = try bundledPlanLibraryData()
        let document = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        let metadata = try XCTUnwrap(document["metadata"] as? [String: Any])

        XCTAssertNil(document["schemaVersion"])
        XCTAssertNil(metadata["version"])
        XCTAssertEqual(legacyPlanTargetKeys(in: document), [])
        let blocks = try XCTUnwrap(document["blocks"] as? [[String: Any]])
        let workTargets = blocks.flatMap { block -> [[String: Any]] in
            let steps = block["steps"] as? [[String: Any]] ?? []
            return steps.flatMap { step -> [[String: Any]] in
                let segments = step["segments"] as? [[String: Any]] ?? []
                return segments.compactMap { segment in
                    guard segment["kind"] as? String == "work" else { return nil }
                    return segment["target"] as? [String: Any]
                }
            }
        }
        XCTAssertFalse(workTargets.isEmpty)
        XCTAssertTrue(workTargets.allSatisfy { $0["tasks"] is [[[String: Any]]] })
        XCTAssertNoThrow(
            try PlanLibraryStore(
                builtInData: data,
                packageStore: BoardCatalog.packageStore
            )
        )
    }

    func testMetoliusAnyHoldAndOffsetTasksPreserveSourceOrder() throws {
        let entry = try XCTUnwrap(PlanCatalog.plan(id: "metolius.contact.entry"))
        let anyStep = try XCTUnwrap(entry.steps.first { $0.id == "metolius.contact.entry.minute-4" })
        let anyTasks = try XCTUnwrap(anyStep.segments.first?.target?.planTasks)
        XCTAssertEqual(anyTasks.map(\.count), [2, 2])
        XCTAssertTrue(anyTasks[0].allSatisfy { $0.target == nil })
        XCTAssertEqual(anyTasks[1].compactMap { $0.target?.fingerCapacity }, [2, 2])

        let offset = try XCTUnwrap(entry.steps.first { $0.id == "metolius.contact.entry.minute-9" })
        let offsetTasks = try XCTUnwrap(offset.segments.first?.target?.planTasks)
        XCTAssertEqual(offsetTasks.map(\.count), [2, 2, 2])
        XCTAssertEqual(offsetTasks[0][0].target?.kind, .pinch)
        XCTAssertEqual(offsetTasks[0][1].target?.kind, .pocket)
        XCTAssertEqual(offsetTasks[1][0].target?.kind, .pocket)
        XCTAssertEqual(offsetTasks[1][1].target?.kind, .pinch)
        XCTAssertEqual(offsetTasks[2].map { $0.target?.kind }, [.sloper, .sloper])
    }

    func testBundledPlanLibraryValidatesAgainstPackagedBoards() throws {
        let definition = try JSONDecoder().decode(
            PlanLibraryDefinition.self,
            from: bundledPlanLibraryData()
        )

        XCTAssertEqual(
            definition.validationIssues(availableBoards: BoardCatalog.all),
            []
        )
    }

    func testBuiltInPlanPresentationFieldsUseAthleteFacingCopy() throws {
        let store = try PlanLibraryStore(
            builtInData: bundledPlanLibraryData(),
            packageStore: BoardCatalog.packageStore
        )
        let visibleFields = store.plans.flatMap { plan in
            [plan.subtitle] + plan.steps.flatMap { [$0.instruction, $0.accessory] }
        }
        let auditNarration = [
            "app timer",
            "app default",
            "app-guided",
            "app recovery",
            "source range",
            "no source count",
            "source's",
            "source does not prescribe",
            "source gives no",
            "guided default",
            "adaptation",
            "semantic",
            "app choices",
            "app uses"
        ]

        XCTAssertEqual(
            visibleFields.filter { field in
                let normalized = field.lowercased()
                return auditNarration.contains { normalized.contains($0) }
            },
            [],
            "Built-in plan fields must state the workout, not its audit history."
        )
    }

    func testInstructionAccessoryContentPreservesSourceBackedPlanText() {
        let rows = InstructionAccessoryCardContent.rows(
            instruction: "Nice work on the prescribed 7-second hang.",
            accessory: "Step off and shake out for the prescribed 3-minute recovery."
        )

        XCTAssertEqual(
            rows,
            [
                InstructionAccessoryCardRow(kind: .instruction, text: "Nice work on the prescribed 7-second hang."),
                InstructionAccessoryCardRow(kind: .accessory, text: "Step off and shake out for the prescribed 3-minute recovery.")
            ]
        )
    }

    func testBundledF80PreservesForceFeedbackAndStopRule() throws {
        let store = try PlanLibraryStore(
            builtInData: bundledPlanLibraryData(),
            packageStore: BoardCatalog.packageStore
        )
        let plan = try XCTUnwrap(store.plan(id: "research.force-feedback-f80"))
        let hangSteps = plan.steps.filter {
            $0.id.hasPrefix("f80-set-") && $0.phase == .hang
        }

        XCTAssertEqual(hangSteps.count, 36)
        XCTAssertTrue(hangSteps.allSatisfy { $0.activeDuration == 10 })
        XCTAssertTrue(plan.subtitle.lowercased().contains("three sets"))
        XCTAssertTrue(plan.subtitle.contains("12"))
        XCTAssertTrue(plan.subtitle.contains("80% MFSi"))
        XCTAssertTrue(hangSteps.allSatisfy { $0.instruction.contains("real-time force feedback") })
        XCTAssertTrue(hangSteps.allSatisfy { $0.instruction.contains("instrumented 12 mm edge") })
        XCTAssertTrue(hangSteps.allSatisfy { $0.instruction.contains("Stop the set if force falls below 70% MFSi.") })
    }

    func testBundledF100PreservesForceFeedbackProtocolFacts() throws {
        let store = try PlanLibraryStore(
            builtInData: bundledPlanLibraryData(),
            packageStore: BoardCatalog.packageStore
        )
        let plan = try XCTUnwrap(store.plan(id: "research.force-feedback-f100"))
        let hangSteps = plan.steps.filter {
            $0.id.hasPrefix("f100-set-") && $0.phase == .hang
        }

        XCTAssertEqual(hangSteps.count, 24)
        XCTAssertTrue(hangSteps.allSatisfy { $0.activeDuration == 6 })
        XCTAssertTrue(plan.subtitle.lowercased().contains("two sets"))
        XCTAssertTrue(plan.subtitle.contains("six 6-second hangs per hand"))
        XCTAssertTrue(plan.subtitle.contains("6-second"))
        XCTAssertTrue(hangSteps.allSatisfy { $0.instruction.contains("real-time force feedback") })
        XCTAssertTrue(hangSteps.allSatisfy { $0.instruction.contains("instrumented 12 mm edge") })
    }

    func testBundledEligibilityAuditOptsInOnlyAdaptableLatticeHangs() throws {
        let store = try PlanLibraryStore(
            builtInData: bundledPlanLibraryData(),
            packageStore: BoardCatalog.packageStore
        )

        let eitherStepIDs = store.plans
            .flatMap(\.steps)
            .filter { !$0.isRestStep && $0.handUse == .either }
            .map(\.id)
        XCTAssertEqual(
            Set(eitherStepIDs),
            [
                "advanced.minute-5.task-1",
                "metolius.contact.advanced.minute-6",
                "metolius.simulator-3d.intermediate.minute-9",
                "metolius.simulator-3d.advanced.minute-6"
            ],
            "Only source-prescribed one-arm steps may leave the athlete to choose a side."
        )

        XCTAssertTrue(
            try ["research.max-hangs", "research.abrahangs"].allSatisfy { planID in
                let plan = try XCTUnwrap(store.plan(id: planID))
                return plan.steps.filter { !$0.isRestStep }.allSatisfy {
                    $0.handUse == .double && $0.side == .both
                }
            }
        )

        XCTAssertTrue(
            (try XCTUnwrap(store.plan(id: "research.force-feedback-f80"))).steps
                .allSatisfy { $0.handUse == .double && $0.side == .both }
        )
        XCTAssertTrue(
            (try XCTUnwrap(store.plan(id: "rptc.seven-three-repeaters"))).steps
                .allSatisfy { $0.handUse == .double && $0.side == .both }
        )
        XCTAssertTrue(
            (try XCTUnwrap(store.plan(id: "research.megos-one-arm-7-3"))).steps
                .filter { !$0.isRestStep }
                .allSatisfy { $0.handUse == .single && $0.side != .both }
        )
    }

    func testWorkoutCueCardShowsSourceInstructionDuringCountdown() {
        let step = WorkoutStep(id: "step", number: 1, title: "Source title", instruction: "Source instruction", accessory: "Source accessory", duration: 10, phase: .hang)

        XCTAssertEqual(WorkoutPresentationContent.title(step: step, isComplete: false), "Source title")
        XCTAssertEqual(
            WorkoutPresentationContent.cueCardContent(
                step: step,
                upcomingStep: nil,
                countdown: 3,
                isResting: false,
                isComplete: false
            )?.rows,
            [
                InstructionAccessoryCardRow(kind: .instruction, text: "Source instruction")
            ]
        )
    }

    func testWorkoutCueCardPreviewsUpcomingStepDuringRest() {
        let restingStep = WorkoutStep(
            id: "rest",
            number: 2,
            title: "Rest title",
            instruction: "Rest instruction",
            accessory: "Rest accessory",
            duration: 60,
            phase: .rest
        )
        let upcomingStep = WorkoutStep(
            id: "next-work",
            number: 3,
            title: "Upcoming title",
            instruction: "Upcoming instruction",
            accessory: "Upcoming accessory",
            duration: 7,
            phase: .hang
        )

        XCTAssertEqual(
            WorkoutPresentationContent.cueCardContent(
                step: restingStep,
                upcomingStep: upcomingStep,
                countdown: 0,
                isResting: true,
                isComplete: false
            ),
            WorkoutCueCardContent(
                rows: [
                    InstructionAccessoryCardRow(kind: .instruction, text: "Upcoming instruction"),
                    InstructionAccessoryCardRow(kind: .accessory, text: "Upcoming accessory")
                ],
                title: "Next"
            )
        )

        XCTAssertEqual(
            WorkoutPresentationContent.cueCardContent(
                step: restingStep,
                upcomingStep: nil,
                countdown: 0,
                isResting: true,
                isComplete: false
            ),
            WorkoutCueCardContent(
                rows: [
                    InstructionAccessoryCardRow(kind: .instruction, text: "Rest instruction"),
                    InstructionAccessoryCardRow(kind: .accessory, text: "Rest accessory")
                ],
                title: "Recovery"
            )
        )

        let upcomingStepWithoutCue = WorkoutStep(
            id: "next-work-empty",
            number: 3,
            title: "Upcoming title",
            instruction: " ",
            accessory: "",
            duration: 7,
            phase: .hang
        )

        XCTAssertEqual(
            WorkoutPresentationContent.cueCardContent(
                step: restingStep,
                upcomingStep: upcomingStepWithoutCue,
                countdown: 0,
                isResting: true,
                isComplete: false
            ),
            WorkoutCueCardContent(
                rows: [
                    InstructionAccessoryCardRow(kind: .instruction, text: "Rest instruction"),
                    InstructionAccessoryCardRow(kind: .accessory, text: "Rest accessory")
                ],
                title: "Recovery"
            )
        )
    }

    func testWorkoutCueCardIsOmittedAfterCompletion() {
        let step = WorkoutStep(id: "step", number: 1, title: "Source title", instruction: "Source instruction", accessory: "Source accessory", duration: 10, phase: .hang)

        XCTAssertEqual(WorkoutPresentationContent.title(step: step, isComplete: true), "Session complete")
        XCTAssertNil(
            WorkoutPresentationContent.cueCardContent(
                step: step,
                upcomingStep: nil,
                countdown: 0,
                isResting: false,
                isComplete: true
            )
        )
    }

    func testForceFeedbackPlansAreUnavailableUntilInstrumentedEdgeSetupCanBeVerified() {
        for plan in [CanonicalPlanSourceFixture.plan("research.force-feedback-f80"), CanonicalPlanSourceFixture.plan("research.force-feedback-f100")] {
            XCTAssertEqual(
                PlanStartAvailabilityPolicy.availability(for: plan),
                .unavailable(requirement: "Requires real-time force feedback from an instrumented 12 mm edge.")
            )
        }
    }

    func testOrdinaryPlanRemainsAvailableToStart() {
        XCTAssertEqual(
            PlanStartAvailabilityPolicy.availability(for: CanonicalPlanSourceFixture.plan("research.max-hangs")),
            .available
        )
    }

    func testPlanSourcePresentationContainsOnlySourceName() {
        let plan = CanonicalPlanSourceFixture.plan("research.max-hangs")
        XCTAssertEqual(PlanSourcePresentationContent.label(for: plan), "Source: Eva López · MaxHangs (MAW)")
    }

    func testGripTypeRoundTripsDistinctCurrentRawValues() throws {
        for gripType in GripType.allCases {
            let encoded = try JSONEncoder().encode(gripType)
            let encodedRawValue = try JSONDecoder().decode(String.self, from: encoded)
            let decoded = try JSONDecoder().decode(GripType.self, from: encoded)

            XCTAssertEqual(encodedRawValue, gripType.rawValue)
            XCTAssertEqual(decoded, gripType)
        }
    }

    func testGripTypeRejectsUnknownRawValues() {
        XCTAssertThrowsError(
            try JSONDecoder().decode(GripType.self, from: Data(#""campusing""#.utf8))
        )
    }

    func testFingerConfigurationRejectsEmptyConstructionAndDecodedPayloads() throws {
        XCTAssertNil(FingerConfiguration(engagedFingers: []))

        let emptyPayload = Data(#"{ "engagedFingers": [] }"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(FingerConfiguration.self, from: emptyPayload))
    }

    func testCountOnlyFingerConfigurationRoundTripsWithoutInventingFingerIdentities() throws {
        for count in 1...4 {
            let configuration = try XCTUnwrap(FingerConfiguration(count: count))
            let data = try JSONEncoder().encode(configuration)
            let decoded = try JSONDecoder().decode(FingerConfiguration.self, from: data)

            XCTAssertEqual(decoded, configuration)
            XCTAssertEqual(decoded.count, count)
            XCTAssertTrue(decoded.engagedFingers.isEmpty)
            XCTAssertTrue(decoded.orderedFingers.isEmpty)
            XCTAssertFalse(decoded.hasExactFingers)
            XCTAssertEqual(try JSONSerialization.jsonObject(with: data) as? [String: Int], ["count": count])
        }
    }

    func testCountOnlyFingerConfigurationRejectsInvalidCountsAndAmbiguousPayloads() throws {
        for count in [-1, 0, 5] {
            XCTAssertNil(FingerConfiguration(count: count))
            let data = try JSONSerialization.data(withJSONObject: ["count": count])
            XCTAssertThrowsError(try JSONDecoder().decode(FingerConfiguration.self, from: data))
        }
        let ambiguousPayload = Data(#"{ "count": 2, "engagedFingers": ["index", "middle"] }"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(FingerConfiguration.self, from: ambiguousPayload))
    }

    func testWorkoutStepDefinitionRetainsCountOnlyFingersAndCrimpPosture() throws {
        let data = Data(#"""
            {
              "id": "count-only",
              "title": "My hang",
              "instruction": "",
              "accessory": "",
              "duration": 10,
              "phase": "hang",
              "targets": [],
              "gripType": "halfCrimp",
              "fingerConfiguration": { "count": 3 }
            }
            """#.utf8)
        let decoded = try JSONDecoder().decode(WorkoutStepDefinition.self, from: data)
        let encoded = try JSONEncoder().encode(decoded)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])

        XCTAssertEqual(decoded.gripType, .halfCrimp)
        XCTAssertEqual(decoded.fingerConfiguration?.count, 3)
        XCTAssertEqual(decoded.fingerConfiguration?.hasExactFingers, false)
        XCTAssertEqual(object["fingerConfiguration"] as? [String: Int], ["count": 3])
    }

    func testFingerConfigurationRejectsDuplicateEngagedFingersInDecodedPayload() throws {
        let duplicatePayload = Data(#"{ "engagedFingers": ["index", "index"] }"#.utf8)

        XCTAssertThrowsError(try JSONDecoder().decode(FingerConfiguration.self, from: duplicatePayload)) { error in
            guard case let DecodingError.dataCorrupted(context) = error else {
                return XCTFail("Expected duplicate fingers to produce a data-corrupted decoding error, got: \(error)")
            }

            XCTAssertEqual(context.codingPath.last?.stringValue, "engagedFingers")
            XCTAssertEqual(context.debugDescription, "Finger configuration cannot include duplicate fingers.")
        }
    }

    func testFingerConfigurationRoundTripsExactFingerSetsInSlotOrder() throws {
        let configurations = [
            try XCTUnwrap(FingerConfiguration(engagedFingers: [.pinky])),
            try XCTUnwrap(FingerConfiguration(engagedFingers: [.index, .ring]))
        ]

        let data = try JSONEncoder().encode(configurations)
        let decoded = try JSONDecoder().decode([FingerConfiguration].self, from: data)

        XCTAssertEqual(decoded, configurations)
        XCTAssertEqual(decoded[0].count, 1)
        XCTAssertTrue(decoded[0].hasExactFingers)
        XCTAssertEqual(decoded[0].orderedFingers, [.pinky])
        XCTAssertEqual(decoded[1].count, 2)
        XCTAssertEqual(decoded[1].orderedFingers, [.index, .ring])
        XCTAssertEqual(
            try JSONSerialization.jsonObject(with: data) as? [[String: [String]]],
            [
                ["engagedFingers": ["pinky"]],
                ["engagedFingers": ["index", "ring"]]
            ]
        )
    }

    func testWorkoutStepDefinitionRoundTripsFingerConfigurationWithDistinctPocketGripVocabulary() throws {
        let data = Data(
            #"""
            {
              "id": "exact-fingers",
              "title": "Exact fingers",
              "instruction": "Use index and ring.",
              "accessory": "Test fixture",
              "duration": 10,
              "phase": "hang",
              "targets": [],
              "gripType": "threeFingerPocket",
              "fingerConfiguration": { "engagedFingers": ["index", "ring"] }
            }
            """#.utf8
        )

        let decoded = try JSONDecoder().decode(WorkoutStepDefinition.self, from: data)
        let encoded = try JSONEncoder().encode(decoded)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let fingerConfiguration = try XCTUnwrap(object["fingerConfiguration"] as? [String: [String]])

        XCTAssertEqual(decoded.gripType, .threeFingerPocket)
        XCTAssertEqual(decoded.fingerConfiguration?.orderedFingers, [.index, .ring])
        XCTAssertEqual(object["gripType"] as? String, "threeFingerPocket")
        XCTAssertEqual(fingerConfiguration["engagedFingers"], ["index", "ring"])
    }

    func testInstructionAccessoryCardRowsOmitTrimmedEmptyFieldsWithoutChangingSourceText() {
        XCTAssertEqual(
            InstructionAccessoryCardContent.rows(
                instruction: " \n\t ",
                accessory: "  "
            ),
            []
        )
        XCTAssertEqual(
            InstructionAccessoryCardContent.rows(
                instruction: "Keep shoulders engaged.",
                accessory: "7 seconds on / 3 seconds off"
            ),
            [
                .init(kind: .instruction, text: "Keep shoulders engaged."),
                .init(kind: .accessory, text: "7 seconds on / 3 seconds off")
            ]
        )
    }

    func testUnversionedDefinitionsResolveOrderedSegmentTimingModes() throws {
        let fixedWork = WorkoutSegmentDefinition(
            kind: .work,
            target: .fromLegacyTargets([.edge(depth: .category(.medium))]),
            timing: .fixed,
            duration: 20
        )
        let fixedRest = WorkoutSegmentDefinition(
            kind: .rest,
            target: nil,
            timing: .fixed,
            duration: 40
        )
        let steps = [
            makeStep(
                id: "fixed",
                duration: 60,
                targets: [.edge(depth: .category(.medium))],
                segments: [fixedWork, fixedRest]
            ),
            makeStep(
                id: "stopwatch",
                duration: 60,
                targets: [ContactRequirement(kind: .sloper, shape: .round)],
                segments: [
                    WorkoutSegmentDefinition(
                        kind: .work,
                        target: .fromLegacyTargets([ContactRequirement(kind: .sloper, shape: .round)]),
                        timing: .stopwatch,
                        duration: nil
                    )
                ]
            ),
            makeStep(
                id: "undefined",
                duration: 60,
                phase: .pull,
                targets: [.kind(.jug)],
                segments: [
                    WorkoutSegmentDefinition(
                        kind: .work,
                        target: .fromLegacyTargets([.kind(.jug)]),
                        timing: .undefined,
                        duration: nil
                    )
                ]
            )
        ]

        let store = try PlanLibraryStore(definition: makeLibrary(steps: steps))
        let resolvedSteps = try XCTUnwrap(store.plan(id: "test.plan")).steps

        XCTAssertEqual(resolvedSteps.map(\.id), [
            "fixed.segment-1", "fixed.segment-2", "stopwatch", "undefined"
        ])
        XCTAssertEqual(resolvedSteps.map(\.number), [1, 2, 3, 4])
        XCTAssertEqual(
            resolvedSteps[0].segments,
            [WorkoutSegment(kind: .work, target: .fromLegacyTargets([.edge(depth: .category(.medium))]), timing: .fixed, duration: 20)]
        )
        XCTAssertEqual(
            resolvedSteps[1].segments,
            [WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 40)]
        )
        XCTAssertEqual(
            resolvedSteps[2].segments,
            [WorkoutSegment(kind: .work, target: .fromLegacyTargets([ContactRequirement(kind: .sloper, shape: .round)]), timing: .stopwatch, duration: nil)]
        )
        XCTAssertEqual(
            resolvedSteps[3].segments,
            [WorkoutSegment(kind: .work, target: .fromLegacyTargets([.kind(.jug)]), timing: .undefined, duration: nil)]
        )
    }

    func testSegmentTargetFixturesRoundTripSingularTarget() throws {
        let data = Data(
            #"""
            {
              "metadata": {
                "id": "segment.fixture",
                "title": "Segment fixture",
                "generatedAt": "2026-08-03",
                "notes": []
              },
              "blocks": [{
                "id": "segment.block",
                "title": "Segment fixture",
                "steps": [{
                  "id": "segment.step",
                  "title": "Segment step",
                  "instruction": "Use both holds.",
                  "accessory": "10s",
                  "duration": 20,
                  "phase": "hang",
                  "segments": [
                    {
                      "kind": "work",
                      "target": {
                        "kind": "requirements",
                        "requirements": [
                          { "kind": "edge", "depth": { "category": "medium" }, "selection": "single" },
                          { "kind": "jug", "selection": "single" }
                        ]
                      },
                      "timing": "fixed",
                      "duration": 10
                    },
                    {
                      "kind": "work",
                      "target": {
                        "kind": "requirements",
                        "requirements": [
                          { "kind": "edge", "depth": { "category": "medium" }, "selection": "single" }
                        ]
                      },
                      "timing": "fixed",
                      "duration": 10
                    }
                  ]
                }]
              }],
              "plans": [{
                "id": "segment.plan",
                "metadata": {
                  "title": "Segment plan",
                  "subtitle": "Segment fixture",
                  "level": "Test",
                  "sourceLabel": "Test fixture",
                  "sourceURL": "https://example.com/segment",
                  "provenance": "adapted",
                  "category": "test",
                  "tags": [],
                  "notes": []
                },
                "blocks": [{ "blockID": "segment.block" }]
              }]
            }
            """#.utf8
        )

        let store = try PlanLibraryStore(data: data)
        let resolvedSteps = try XCTUnwrap(store.plan(id: "segment.plan")).steps
        let resolvedSegments = resolvedSteps.flatMap(\.segments)
        XCTAssertEqual(resolvedSteps.map(\.id), ["segment.step.segment-1", "segment.step.segment-2"])
        XCTAssertEqual(resolvedSteps.map(\.number), [1, 2])
        let encoded = try store.encodedData()
        let encodedObject = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let encodedBlocks = try XCTUnwrap(encodedObject["blocks"] as? [[String: Any]])
        let encodedSteps = try XCTUnwrap(encodedBlocks[0]["steps"] as? [[String: Any]])
        let encodedSegments = try XCTUnwrap(encodedSteps[0]["segments"] as? [[String: Any]])
        let roundTripped = try JSONDecoder().decode(PlanLibraryDefinition.self, from: encoded)
        let persistedSegments = roundTripped.blocks[0].steps[0].segments

        XCTAssertNotNil(encodedSegments[0]["target"])
        XCTAssertNil(encodedSegments[0]["targets"])
        XCTAssertNotNil(encodedSegments[1]["target"])
        XCTAssertNil(encodedSegments[1]["targets"])
        XCTAssertEqual(
            resolvedSegments[0].contactRequirements,
            [.edge(depth: .category(.medium)), .kind(.jug)]
        )
        XCTAssertEqual(
            try XCTUnwrap(resolvedSegments[0].target),
            WorkoutSegmentTarget.fromLegacyTargets([
                .edge(depth: .category(.medium)),
                .kind(.jug)
            ])
        )
        XCTAssertEqual(resolvedSegments[1].contactRequirements, [.edge(depth: .category(.medium))])
        XCTAssertEqual(
            try XCTUnwrap(resolvedSegments[1].target),
            WorkoutSegmentTarget.fromLegacyTargets([.edge(depth: .category(.medium))])
        )
        XCTAssertEqual(
            persistedSegments[0].contactRequirements,
            [.edge(depth: .category(.medium)), .kind(.jug)]
        )
        XCTAssertEqual(persistedSegments[1].contactRequirements, [.edge(depth: .category(.medium))])
    }

    func testPlanLibraryStoreRejectsFormerSingularSegmentTarget() {
        let data = Data(
            #"""
            {
              "metadata": {
                "id": "segment.fixture",
                "title": "Segment fixture",
                "generatedAt": "2026-08-24",
                "notes": []
              },
              "blocks": [{
                "id": "segment.block",
                "title": "Segment block",
                "steps": [{
                  "id": "segment.step",
                  "title": "Segment step",
                  "instruction": "Hang.",
                  "accessory": "10s",
                  "duration": 10,
                  "phase": "hang",
                  "targets": [{ "kind": "edge" }],
                  "segments": [{
                    "kind": "work",
                    "target": { "kind": "edge" },
                    "timing": "fixed",
                    "duration": 10
                  }]
                }]
              }],
              "plans": []
            }
            """#.utf8
        )

        XCTAssertThrowsError(try PlanLibraryStore(data: data))
    }

    func testUnversionedDefinitionsWithExplicitSegmentsResolveCompatibilityTiming() throws {
        let data = Data(
            #"""
            {
              "metadata": {
                "id": "legacy.fixture",
                "title": "Legacy fixture",
                "generatedAt": "2026-08-02",
                "notes": []
              },
              "blocks": [{
                "id": "legacy.block",
                "title": "Legacy",
                "steps": [
                  {
                    "id": "rest",
                    "title": "Rest",
                    "instruction": "Rest",
                    "accessory": "30s",
                    "duration": 30,
                    "phase": "rest",
                    "targets": [],
                    "segments": [{
                      "kind": "rest",
                      "targets": [],
                      "timing": "fixed",
                      "duration": 30
                    }]
                  },
                  {
                    "id": "timed",
                    "title": "Timed",
                    "instruction": "Hang",
                    "accessory": "10s",
                    "duration": 30,
                    "phase": "hang",
                    "targets": [{ "kind": "edge", "selection": "single" }],
                    "segments": [
                      {
                        "kind": "work",
                        "targets": [{ "kind": "edge", "selection": "single" }],
                        "timing": "fixed",
                        "duration": 10
                      },
                      {
                        "kind": "rest",
                        "targets": [],
                        "timing": "fixed",
                        "duration": 20
                      }
                    ]
                  },
                  {
                    "id": "untimed",
                    "title": "Untimed",
                    "instruction": "Pull",
                    "accessory": "Repetitions",
                    "duration": 60,
                    "phase": "pull",
                    "targets": [{ "kind": "jug", "selection": "single" }],
                    "segments": [{
                      "kind": "work",
                        "targets": [{ "kind": "jug", "selection": "single" }],
                      "timing": "undefined"
                    }]
                  }
                ]
              }],
              "plans": [{
                "id": "legacy.plan",
                "metadata": {
                  "title": "Legacy plan",
                  "subtitle": "Compatibility fixture",
                  "level": "Test",
                  "sourceLabel": "Test fixture",
                  "sourceURL": "https://example.com/legacy",
                  "provenance": "adapted",
                  "category": "test",
                  "tags": [],
                  "notes": []
                },
                "blocks": [{ "blockID": "legacy.block" }]
              }]
            }
            """#.utf8
        )

        let store = try PlanLibraryStore(data: data)
        let steps = try XCTUnwrap(store.plan(id: "legacy.plan")).steps

        XCTAssertEqual(steps.map(\.id), ["rest", "timed.segment-1", "timed.segment-2", "untimed"])
        XCTAssertEqual(steps.map(\.number), [1, 2, 3, 4])
        XCTAssertEqual(
            steps[0].segments,
            [WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 30)]
        )
        XCTAssertEqual(
            steps[1].segments,
            [WorkoutSegment(kind: .work, target: .fromLegacyTargets([.kind(.edge)]), timing: .fixed, duration: 10)]
        )
        XCTAssertEqual(
            steps[2].segments,
            [WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 20)]
        )
        XCTAssertEqual(
            steps[3].segments,
            [WorkoutSegment(kind: .work, target: .fromLegacyTargets([.kind(.jug)]), timing: .undefined, duration: nil)]
        )
    }

    func testFixedSegmentRequiresDuration() {
        let segment = WorkoutSegmentDefinition(
            kind: .work,
            target: .fromLegacyTargets([.kind(.edge)]),
            timing: .fixed,
            duration: nil
        )

        XCTAssertTrue(validationIssues(for: segment).contains {
            $0.path == "blocks[0].steps[0].segments[0].duration"
        })
    }

    func testCustomWorkSegmentMayUseSelfSelected() {
        let segment = WorkoutSegmentDefinition(
            kind: .work,
            target: .fromLegacyTargets([]),
            timing: .undefined,
            duration: nil
        )

        let issues = makeLibrary(
            steps: [
                makeStep(
                    id: "validation",
                    duration: 30,
                    targets: [.kind(.edge)],
                    segments: [segment]
                )
            ],
            provenance: .custom,
            sourceURL: nil
        ).validationIssues(availableBoards: BoardCatalog.all)

        XCTAssertFalse(issues.contains {
            $0.path == "blocks[0].steps[0].segments[0].target"
        })
    }

    func testRestSegmentCannotTargetAHold() {
        let segment = WorkoutSegmentDefinition(
            kind: .rest,
            target: .fromLegacyTargets([.kind(.edge)]),
            timing: .fixed,
            duration: 30
        )

        XCTAssertTrue(validationIssues(for: segment).contains {
            $0.path == "blocks[0].steps[0].segments[0].target"
        })
    }

    func testRestSegmentRequiresDurationRegardlessOfTiming() {
        let segment = WorkoutSegmentDefinition(
            kind: .rest,
            target: nil,
            timing: .undefined,
            duration: nil
        )

        XCTAssertTrue(validationIssues(for: segment).contains {
            $0.path == "blocks[0].steps[0].segments[0].duration"
        })
    }

    func testRestSegmentRequiresFixedTiming() {
        let segment = WorkoutSegmentDefinition(
            kind: .rest,
            target: nil,
            timing: .undefined,
            duration: 30
        )

        XCTAssertTrue(validationIssues(for: segment).contains {
            $0.path == "blocks[0].steps[0].segments[0].timing"
        })
    }

    func testStopwatchSegmentCannotHaveDuration() {
        let segment = WorkoutSegmentDefinition(
            kind: .work,
            target: .fromLegacyTargets([.kind(.edge)]),
            timing: .stopwatch,
            duration: 10
        )

        XCTAssertTrue(validationIssues(for: segment).contains {
            $0.path == "blocks[0].steps[0].segments[0].duration"
        })
    }

    func testUndefinedSegmentCannotHaveDuration() {
        let segment = WorkoutSegmentDefinition(
            kind: .work,
            target: .fromLegacyTargets([.kind(.edge)]),
            timing: .undefined,
            duration: 10
        )

        XCTAssertTrue(validationIssues(for: segment).contains {
            $0.path == "blocks[0].steps[0].segments[0].duration"
        })
    }

    func testSegmentDurationMustBeFiniteAndNonnegative() {
        for invalidDuration in [-1.0, .infinity] {
            let segment = WorkoutSegmentDefinition(
                kind: .work,
                target: .fromLegacyTargets([.kind(.edge)]),
                timing: .fixed,
                duration: invalidDuration
            )

            XCTAssertTrue(validationIssues(for: segment).contains {
                $0.path == "blocks[0].steps[0].segments[0].duration"
            })
        }
    }

    func testActiveDurationMustBeFiniteAndGreaterThanZero() {
        for invalidDuration in [0.0, -1.0, .infinity] {
            let step = WorkoutStepDefinition(
                id: "active",
                title: "Active",
                instruction: "Hang.",
                accessory: "Test fixture",
                duration: 30,
                phase: .hang,
                activeDuration: invalidDuration
            )

            XCTAssertTrue(makeLibrary(steps: [step]).validationIssues(availableBoards: BoardCatalog.all).contains {
                $0.path == "blocks[0].steps[0].activeDuration" &&
                    $0.message == "Active duration must be finite and greater than zero."
            })
        }
    }

    func testSegmentDurationCannotExceedEnclosingStep() {
        let segment = WorkoutSegmentDefinition(
            kind: .work,
            target: .fromLegacyTargets([.kind(.edge)]),
            timing: .fixed,
            duration: 31
        )

        XCTAssertTrue(validationIssues(for: segment, stepDuration: 30).contains {
            $0.path == "blocks[0].steps[0].segments[0].duration"
        })
    }

    func testCompoundSegmentsMustSumToTheEnclosingStepDuration() {
        let issues = makeLibrary(
            steps: [
                makeStep(
                    id: "compound",
                    duration: 30,
                    targets: [.kind(.edge)],
                    segments: [
                        WorkoutSegmentDefinition(kind: .work, target: .fromLegacyTargets([.kind(.edge)]), timing: .fixed, duration: 20),
                        WorkoutSegmentDefinition(kind: .rest, target: nil, timing: .fixed, duration: 5)
                    ]
                )
            ]
        ).validationIssues(availableBoards: BoardCatalog.all)

        XCTAssertTrue(issues.contains {
            $0.path == "blocks[0].steps[0].duration" &&
                $0.message == "Compound segment durations must equal the total step duration."
        })
    }

    func testCompoundSegmentDurationMustBeGreaterThanZero() {
        let issues = makeLibrary(
            steps: [
                makeStep(
                    id: "compound",
                    duration: 30,
                    targets: [.kind(.edge)],
                    segments: [
                        WorkoutSegmentDefinition(kind: .work, target: .fromLegacyTargets([.kind(.edge)]), timing: .fixed, duration: 0),
                        WorkoutSegmentDefinition(kind: .rest, target: nil, timing: .fixed, duration: 30)
                    ]
                )
            ]
        ).validationIssues(availableBoards: BoardCatalog.all)

        XCTAssertTrue(issues.contains {
            $0.path == "blocks[0].steps[0].segments[0].duration" &&
                $0.message == "Segment duration must be finite and greater than zero."
        })
    }

    func testCompoundEnclosingDurationMustBeGreaterThanZero() {
        let issues = makeLibrary(
            steps: [
                makeStep(
                    id: "compound",
                    duration: 0,
                    targets: [.kind(.edge)],
                    segments: [
                        WorkoutSegmentDefinition(kind: .work, target: .fromLegacyTargets([.kind(.edge)]), timing: .fixed, duration: 5),
                        WorkoutSegmentDefinition(kind: .rest, target: nil, timing: .fixed, duration: 5)
                    ]
                )
            ]
        ).validationIssues(availableBoards: BoardCatalog.all)

        XCTAssertTrue(issues.contains {
            $0.path == "blocks[0].steps[0].duration" &&
                $0.message == "Duration must be finite and greater than zero."
        })
    }

    func testPlanValidationDetectsGeneratedSegmentIDCollisionWithFlatStep() {
        let issues = makeLibrary(
            steps: [
                makeStep(
                    id: "foo",
                    duration: 30,
                    targets: [.kind(.edge)],
                    segments: [
                        WorkoutSegmentDefinition(kind: .work, target: .fromLegacyTargets([.kind(.edge)]), timing: .fixed, duration: 20),
                        WorkoutSegmentDefinition(kind: .rest, target: nil, timing: .fixed, duration: 10)
                    ]
                ),
                makeStep(
                    id: "foo.segment-1",
                    duration: 10,
                    targets: [.kind(.edge)],
                    segments: [
                        WorkoutSegmentDefinition(kind: .work, target: .fromLegacyTargets([.kind(.edge)]), timing: .fixed, duration: 10)
                    ]
                )
            ]
        ).validationIssues(availableBoards: BoardCatalog.all)

        XCTAssertTrue(issues.contains {
            $0.path == "plans[0].blocks[0]" &&
            $0.message == "Expanded step ID \"foo.segment-1\" is repeated in the plan."
        })
    }

    func testCompoundSegmentWithNonFixedTimingReportsTheTimingPath() {
        let issues = makeLibrary(
            steps: [
                makeStep(
                    id: "compound",
                    duration: 30,
                    targets: [.kind(.edge)],
                    segments: [
                        WorkoutSegmentDefinition(kind: .work, target: .fromLegacyTargets([.kind(.edge)]), timing: .stopwatch, duration: nil),
                        WorkoutSegmentDefinition(kind: .rest, target: nil, timing: .fixed, duration: 30)
                    ]
                )
            ]
        ).validationIssues(availableBoards: BoardCatalog.all)

        XCTAssertTrue(issues.contains {
            $0.path == "blocks[0].steps[0].segments[0].timing" &&
                $0.message == "Compound segments must use fixed timing."
        })
    }

    func testPlanDuplicateValidationUsesActiveDurationGeneratedSegmentIDs() {
        let timed = WorkoutStepDefinition(
            id: "timed",
            title: "Timed",
            instruction: "Hang.",
            accessory: "Test fixture",
            duration: 30,
            phase: .hang,
            activeDuration: 10
        )
        let flat = makeStep(
            id: "timed.segment-2",
            duration: 30,
            targets: [.kind(.edge)],
            segments: [
                WorkoutSegmentDefinition(kind: .work, target: .fromLegacyTargets([.kind(.edge)]), timing: .undefined, duration: nil)
            ]
        )

        let issues = makeLibrary(steps: [timed, flat]).validationIssues(availableBoards: BoardCatalog.all)

        XCTAssertTrue(issues.contains {
            $0.path == "plans[0].blocks[0]" &&
                $0.message == "Expanded step ID \"timed.segment-2\" is repeated in the plan."
        })
    }

    func testPlanDuplicateValidationKeepsActiveDurationCollisionDiagnosticAtPlanBlockPath() {
        let timed = WorkoutStepDefinition(
            id: "active-collision",
            title: "Timed",
            instruction: "Hang.",
            accessory: "Test fixture",
            duration: 30,
            phase: .hang,
            activeDuration: 10
        )
        let flat = makeStep(
            id: "active-collision.segment-1",
            duration: 30,
            targets: [.kind(.edge)],
            segments: [
                WorkoutSegmentDefinition(kind: .work, target: .fromLegacyTargets([.kind(.edge)]), timing: .undefined, duration: nil)
            ]
        )

        let issues = makeLibrary(steps: [timed, flat]).validationIssues(availableBoards: BoardCatalog.all)

        XCTAssertTrue(issues.contains {
            $0.path == "plans[0].blocks[0]" &&
                $0.message == "Expanded step ID \"active-collision.segment-1\" is repeated in the plan."
        })
    }

    func testCanonicalPlanSourceClassifiesTimedUntimedAndStopwatchActivities() throws {
        let entry = CanonicalPlanSourceFixture.plan("metolius.generic-ten-minute.entry")
        XCTAssertEqual(entry.steps.count, 10)
        XCTAssertEqual(entry.duration, 600)
        let minuteSix = try XCTUnwrap(entry.steps.first { $0.id == "entry.minute-6.task-1" })
        XCTAssertEqual(minuteSix.duration, 60)
        XCTAssertTrue(minuteSix.restsAfterCompletion)
        let work = try XCTUnwrap(minuteSix.segments.only)
        XCTAssertEqual(work.timing, .undefined)
        XCTAssertNil(work.duration)
        XCTAssertEqual(work.target, .tasks([
            [PlanHandTarget(target: .init(kind: .sloper, shape: .round)),
             PlanHandTarget(target: .init(kind: .sloper, shape: .round))],
            [PlanHandTarget(target: .init(kind: .pocket)),
             PlanHandTarget(target: .init(kind: .pocket))]
        ]))
        XCTAssertEqual(minuteSix.repTargets.first?.minimum, 5)
        XCTAssertTrue(minuteSix.instruction.contains("10 seconds"))
        let final = try XCTUnwrap(entry.steps.last)
        XCTAssertEqual(final.duration, 60)
        XCTAssertEqual(final.segments.first?.timing, .stopwatch)
        XCTAssertNil(final.segments.first?.duration)
    }

    func testUnsupportedSharedWarmUpsAndCooldownsAreAbsent() {
        let unsupportedPhases: Set<WorkoutPhase> = [.warmUp, .coolDown]

        XCTAssertTrue(
            CanonicalPlanSourceFixture.all
                .flatMap(\.steps)
                .allSatisfy { !unsupportedPhases.contains($0.phase) }
        )
    }

    func testSourceBackedAndExplicitlyAdaptedRecoveriesKeepTheirDurations() {
        let recoveryIDs = [
            "horst-753-grip-1-recovery",
            "density-grip-1-rep-1-recovery",
            "density-grip-1-rep-2-recovery",
            "density-grip-2-rep-1-recovery"
        ]
        let recoverySteps = CanonicalPlanSourceFixture.all.flatMap(\.steps).filter {
            recoveryIDs.contains($0.id)
        }

        XCTAssertEqual(recoverySteps.map(\.id), recoveryIDs)
        XCTAssertEqual(recoverySteps.map(\.duration), [300, 180, 180, 180])
    }

    func testBuiltInPlansDoNotEndWithCooldownSteps() throws {
        let data = try bundledPlanLibraryData()
        let definition = try JSONDecoder().decode(PlanLibraryDefinition.self, from: data)
        let store = try PlanLibraryStore(data: data)

        XCTAssertFalse(
            definition.blocks.contains { $0.id == "shared.cool-down" }
        )
        XCTAssertFalse(
            definition.blocks.contains { $0.id == "shared.progressive-warm-up" }
        )
        XCTAssertTrue(
            store.plans.flatMap(\.steps).allSatisfy { $0.phase != .warmUp }
        )
        XCTAssertTrue(
            store.plans.allSatisfy { $0.steps.last?.phase != .coolDown }
        )
    }

    func testPlanLibraryRejectsPlanWhoseImplicitNormalizedStepsEndInRest() {
        let timedWork = WorkoutStepDefinition(
            id: "timed-work",
            title: "Timed work",
            instruction: "Perform the activity.",
            accessory: "8s work · 4s rest",
            duration: 12,
            phase: .hang,
            activeDuration: 8
        )

        let issues = makeLibrary(steps: [timedWork]).validationIssues(availableBoards: BoardCatalog.all)

        XCTAssertTrue(issues.contains {
            $0.path == "plans[0].blocks[0].steps[0]" &&
                $0.message == "A plan cannot end in a rest step."
        })
    }

    func testPlanLibraryRejectsPlanWhoseCompoundStepEndsInRest() {
        let compound = makeStep(
            id: "compound-trailing-rest",
            duration: 12,
            targets: [.kind(.edge)],
            segments: [
                WorkoutSegmentDefinition(kind: .work, target: .fromLegacyTargets([.kind(.edge)]), timing: .fixed, duration: 8),
                WorkoutSegmentDefinition(kind: .rest, target: nil, timing: .fixed, duration: 4)
            ]
        )

        let issues = makeLibrary(steps: [compound]).validationIssues(availableBoards: BoardCatalog.all)

        XCTAssertTrue(issues.contains {
            $0.path == "plans[0].blocks[0].steps[0]" &&
                $0.message == "A plan cannot end in a rest step."
        })
    }

    func testPlanLibraryRejectsBoardAgnosticBuiltInSelfSelectedWorkUnlessAllowlisted() {
        let selfSelectedHang = WorkoutStepDefinition(
            id: "self-selected-hang",
            title: "Self-selected hang",
            instruction: "Hang on a self-selected grip.",
            accessory: "7s hang",
            duration: 7,
            phase: .hang,
            segments: [
                WorkoutSegmentDefinition(
                    kind: .work,
                    target: .selfSelected,
                    timing: .fixed,
                    duration: 7
                )
            ],
            activeDuration: 7
        )

        let rejected = makeLibrary(
            steps: [selfSelectedHang],
            boardID: nil,
            provenance: .official,
            planID: "research.not-allowlisted"
        ).validationIssues(availableBoards: BoardCatalog.all)

        XCTAssertTrue(rejected.contains {
            $0.path == "blocks[0].steps[0].segments[0].target" &&
                $0.message == "Work segments require a target."
        })

        let allowlisted = makeLibrary(
            steps: [selfSelectedHang],
            boardID: nil,
            provenance: .official,
            planID: "rptc.seven-three-repeaters",
            sourceURL: URL(string: "https://cdn.shopify.com/s/files/1/0282/7557/2841/files/RPTC_Use_Instructions.pdf?v=1588608155")
        ).validationIssues(availableBoards: BoardCatalog.all)

        XCTAssertFalse(allowlisted.contains {
            $0.path == "blocks[0].steps[0].segments[0].target" &&
                $0.message == "Work segments require a target."
        })
    }

    func testPlanLibraryAllowsCustomSelfSelectedWork() {
        let selfSelectedHang = WorkoutStepDefinition(
            id: "custom-self-selected-hang",
            title: "Custom hang",
            instruction: "Hang on a self-selected grip.",
            accessory: "7s hang",
            duration: 7,
            phase: .hang,
            segments: [
                WorkoutSegmentDefinition(
                    kind: .work,
                    target: .selfSelected,
                    timing: .fixed,
                    duration: 7
                )
            ],
            activeDuration: 7
        )

        let issues = makeLibrary(
            steps: [selfSelectedHang],
            provenance: .custom,
            sourceURL: nil
        ).validationIssues(availableBoards: BoardCatalog.all)

        XCTAssertFalse(issues.contains {
            $0.path.contains(".target") &&
                $0.message == "Work segments require a target."
        })
    }

    func testPlanLibraryRejectsBoardBoundSourceLinkedUntargetedTimedHang() {
        let untargetedHang = WorkoutStepDefinition(
            id: "board-bound-untargeted-hang",
            title: "Board-bound untargeted hang",
            instruction: "Hang.",
            accessory: "7s hang",
            duration: 7,
            phase: .hang,
            activeDuration: 7
        )

        let issues = makeLibrary(
            steps: [untargetedHang],
            boardID: BoardCatalog.defaultBoard.id,
            provenance: .official
        ).validationIssues(availableBoards: BoardCatalog.all)

        XCTAssertTrue(issues.contains {
            $0.path == "blocks[0].steps[0].target" &&
                $0.message == "Non-rest steps need at least one target."
        })
    }

    func testPlanLibraryRejectsGenericSourceLinkedSelfSelectedCompoundSegment() {
        let compound = makeStep(
            id: "generic-compound",
            duration: 10,
            targets: [.kind(.edge)],
            segments: [
                WorkoutSegmentDefinition(kind: .work, target: .fromLegacyTargets([]), timing: .fixed, duration: 5),
                WorkoutSegmentDefinition(kind: .work, target: .fromLegacyTargets([.kind(.edge)]), timing: .fixed, duration: 5)
            ]
        )

        let issues = makeLibrary(
            steps: [compound],
            boardID: nil,
            provenance: .official
        ).validationIssues(availableBoards: BoardCatalog.all)

        XCTAssertTrue(issues.contains {
            $0.path == "blocks[0].steps[0].segments[0].target" &&
                $0.message == "Work segments require a target."
        })
    }

    func testPlanLibraryRejectsBoardBoundSourceLinkedUntargetedCompoundSegment() {
        let compound = makeStep(
            id: "board-bound-compound",
            duration: 10,
            targets: [.kind(.edge)],
            segments: [
                WorkoutSegmentDefinition(kind: .work, target: .fromLegacyTargets([]), timing: .fixed, duration: 5),
                WorkoutSegmentDefinition(kind: .work, target: .fromLegacyTargets([.kind(.edge)]), timing: .fixed, duration: 5)
            ]
        )

        let issues = makeLibrary(
            steps: [compound],
            boardID: BoardCatalog.defaultBoard.id,
            provenance: .official
        ).validationIssues(availableBoards: BoardCatalog.all)

        XCTAssertTrue(issues.contains {
            $0.path == "blocks[0].steps[0].segments[0].target" &&
                $0.message == "Work segments require a target."
        })
    }

    func testPlanLibraryAllowsUntargetedCustomHang() {
        let step = WorkoutStepDefinition(
            id: "custom-untargeted-hang",
            title: "Custom hang",
            instruction: "Hang.",
            accessory: "7s hang",
            duration: 7,
            phase: .hang,
            activeDuration: 7
        )

        let issues = makeLibrary(
            steps: [step],
            provenance: .custom,
            sourceURL: nil
        ).validationIssues(availableBoards: BoardCatalog.all)

        XCTAssertFalse(issues.contains {
            $0.path == "blocks[0].steps[0].target" &&
                $0.message == "Non-rest steps need at least one target."
        })
    }

    func testPlanLibraryAllowsUntargetedCustomCompoundSegment() {
        let compound = makeStep(
            id: "custom-compound",
            duration: 10,
            targets: [.kind(.edge)],
            segments: [
                WorkoutSegmentDefinition(kind: .work, target: .fromLegacyTargets([]), timing: .fixed, duration: 5),
                WorkoutSegmentDefinition(kind: .work, target: .fromLegacyTargets([.kind(.edge)]), timing: .fixed, duration: 5)
            ]
        )

        let issues = makeLibrary(
            steps: [compound],
            boardID: nil,
            provenance: .custom,
            sourceURL: nil
        ).validationIssues(availableBoards: BoardCatalog.all)

        XCTAssertFalse(issues.contains {
            $0.path == "blocks[0].steps[0].segments[0].target" &&
                $0.message == "Work segments require a target."
        })
    }

    func testPlanLibraryRejectsUntargetedActiveStepInUnreferencedBlock() {
        let untargetedHang = WorkoutStepDefinition(
            id: "unreferenced-self-selected-hang",
            title: "Self-selected hang",
            instruction: "Hang on a self-selected grip.",
            accessory: "7s hang",
            duration: 7,
            phase: .hang,
            activeDuration: 7
        )
        var library = makeLibrary(
            steps: [
                makeStep(
                    id: "referenced-step",
                    duration: 7,
                    targets: [.kind(.edge)],
                    segments: []
                )
            ]
        )
        library = PlanLibraryDefinition(
            metadata: library.metadata,
            blocks: library.blocks + [
                WorkoutBlockDefinition(id: "unreferenced.block", steps: [untargetedHang])
            ],
            plans: library.plans
        )

        let issues = library.validationIssues(availableBoards: BoardCatalog.all)

        XCTAssertTrue(issues.contains {
            $0.path == "blocks[1].steps[0].target" &&
                $0.message == "Non-rest steps need at least one target."
        })
    }

    func testAllowlistedSourceLinkedUntargetedWorkDoesNotDependOnStepIdentifiers() {
        let cases = [
            (id: "rptc-repeaters-set-rep-extra", duration: 10.0, activeDuration: 7.0),
            (id: "rptc-repeaters-set-rep-1", duration: 11.0, activeDuration: 7.0),
            (id: "rptc-repeaters-set-rep-1", duration: 10.0, activeDuration: 6.0)
        ]

        for testCase in cases {
            let step = WorkoutStepDefinition(
                id: testCase.id,
                title: "RPTC repeater",
                instruction: "Hang on the grip you selected.",
                accessory: "7s hang",
                duration: testCase.duration,
                phase: .hang,
                activeDuration: testCase.activeDuration
            )
            let issues = makeLibrary(
                steps: [step],
                provenance: .official,
                planID: "rptc.seven-three-repeaters",
                sourceURL: URL(string: "https://cdn.shopify.com/s/files/1/0282/7557/2841/files/RPTC_Use_Instructions.pdf?v=1588608155")
            ).validationIssues(availableBoards: BoardCatalog.all)

            XCTAssertFalse(issues.contains {
                $0.path == "blocks[0].steps[0].target" &&
                    $0.message == "Non-rest steps need at least one target."
            }, "Expected allowlisted athlete-chosen work to remain valid without step-ID matching.")
        }
    }

    func testCanonicalPlanHandTasksResolveOnCapableFixtures() throws {
        let twelveMM = PlanContactPredicate(kind: .edge, depth: .measured(.init(minimum: 12, maximum: 12)))
        let twentyToTwentyFour = PlanContactPredicate(
            kind: .edge, depth: .measured(.init(minimum: 20, maximum: 24))
        )
        let twentyMM = PlanContactPredicate(kind: .edge, depth: .measured(.init(minimum: 20, maximum: 20)))
        let geometry = [
            "edge-12": [
                BoardContactPiece(
                    id: "edge-12-piece",
                    contactID: "edge-12",
                    frame: CGRect(x: 0.45, y: 0, width: 0.1, height: 0.1),
                    shape: .roundedRect(cornerRadiusFraction: 0),
                    treatment: .surface
                )
            ]
        ]
        let presentation = BoardPresentation(
            id: "front",
            name: "Front",
            aspectRatio: 2,
            isDefault: true,
            media: .raster(BoardRasterMedia(assetPath: "", contactGeometry: geometry))
        )
        let forceBoard = BoardRevision(
            id: "fixture.12mm-edge",
            revisionID: "test-fixture",
            manufacturer: "Fixture Maker",
            name: "12 mm fixture",
            subtitle: "Instrumented 12 mm edge fixture.",
            dimensions: "10 × 5",
            aspectRatio: 2,
            contacts: [
                PhysicalContact(
                    id: "edge-12",
                    name: "12 mm edge",
                    kind: .edge,
                    handCapacity: 2,
                    depth: .range(.init(minimum: 12, maximum: 12))
                )
            ],
            productURL: URL(string: "https://example.com/12mm")!,
            photoAssetName: nil,
            presentations: [presentation],
            positions: [
                BoardPosition(id: "front", presentationID: "front", contactIDs: ["edge-12"])
            ]
        )
        let dual = try XCTUnwrap(BoardCatalog.packageStore.board(id: "captain-fingerfood.dual"))

        let f80Work = try XCTUnwrap(
            CanonicalPlanSourceFixture.plan("research.force-feedback-f80").steps.first { !$0.workRequirements.isEmpty }
        )
        let f80Task = try XCTUnwrap(f80Work.segments.first?.target?.planTasks?.only)
        XCTAssertEqual(f80Task, [PlanHandTarget(target: twelveMM), PlanHandTarget(target: twelveMM)])
        XCTAssertEqual(f80Work.handUse, .double)
        XCTAssertEqual(
            try ContactResolver.resolve(f80Task, step: f80Work, board: forceBoard).map(\.id),
            ["edge-12", "edge-12"]
        )

        let f100Work = try XCTUnwrap(
            CanonicalPlanSourceFixture.plan("research.force-feedback-f100").steps.first { !$0.workRequirements.isEmpty }
        )
        let f100Task = try XCTUnwrap(f100Work.segments.first?.target?.planTasks?.only)
        XCTAssertEqual(f100Task, [PlanHandTarget(target: twelveMM, side: .right)])
        XCTAssertEqual(f100Work.handUse, .single)
        XCTAssertEqual(f100Work.side, .right)
        XCTAssertEqual(
            try ContactResolver.resolve(f100Task, step: f100Work, board: forceBoard).map(\.id),
            ["edge-12"]
        )

        let megosWork = try XCTUnwrap(
            CanonicalPlanSourceFixture.plan("research.megos-one-arm-7-3").steps.first { !$0.workRequirements.isEmpty }
        )
        let megosTask = try XCTUnwrap(megosWork.segments.first?.target?.planTasks?.only)
        XCTAssertEqual(megosTask, [PlanHandTarget(target: twentyToTwentyFour, side: .left)])
        XCTAssertEqual(megosWork.handUse, .single)
        XCTAssertEqual(megosWork.side, .left)
        let megosContacts = try ContactResolver.resolve(megosTask, step: megosWork, board: dual)
        XCTAssertEqual(megosContacts.count, 1)
        XCTAssertTrue(megosContacts.allSatisfy {
            $0.kind == .edge && HoldDepth.range(.init(minimum: 20, maximum: 24)).matches($0.depth)
        })

        let emom20 = try XCTUnwrap(
            CanonicalPlanSourceFixture.plan("method.intermediate-hangboarding.emom").steps.first { $0.id == "method-emom-minute-1" }
        )
        let emomTask = try XCTUnwrap(emom20.segments.first?.target?.planTasks?.only)
        XCTAssertEqual(emomTask, [PlanHandTarget(target: twentyMM), PlanHandTarget(target: twentyMM)])
        XCTAssertEqual(emom20.handUse, .double)
        XCTAssertTrue(dual.isOneHanded)
        let emomContacts = try ContactResolver.resolve(emomTask, step: emom20, board: dual)
        XCTAssertEqual(emomContacts.count, 2)
        XCTAssertEqual(Set(emomContacts.map(\.id)).count, 1)
        XCTAssertTrue(emomContacts.allSatisfy {
            $0.kind == .edge && $0.depth == .range(.init(minimum: 20, maximum: 20))
        })
    }

    func testRPTCRepeatersPreserveTheSourceSetTimingWithoutInventedGripTargets() throws {
        let plan = CanonicalPlanSourceFixture.plan("rptc.seven-three-repeaters")

        XCTAssertEqual(plan.provenance, .official)
        XCTAssertNil(plan.boardID)
        XCTAssertEqual(plan.duration, 420)
        XCTAssertEqual(plan.steps.count, 8)
        for step in plan.steps.dropLast() {
            let work = try XCTUnwrap(step.segments.first)
            XCTAssertEqual(work.target, .tasks([[PlanHandTarget(), PlanHandTarget()]]), step.id)
            XCTAssertTrue(work.target?.isSelfSelected == true, step.id)
            XCTAssertEqual(work.timing, .fixed, step.id)
            XCTAssertEqual(work.duration, 7, step.id)
            XCTAssertEqual(step.handUse, .double, step.id)
            XCTAssertEqual(step.side, .both, step.id)
        }
        XCTAssertEqual(
            plan.steps.prefix(6).map { $0.segments.last },
            Array(repeating: WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 3), count: 6)
        )
        XCTAssertEqual(
            plan.steps[6].segments.last,
            WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 173)
        )
        XCTAssertEqual(plan.steps.prefix(6).map(\.duration), Array(repeating: 10, count: 6))
        XCTAssertEqual(plan.steps.prefix(7).map(\.timedWorkDuration), Array(repeating: 7, count: 7))
        XCTAssertEqual(plan.steps[6].duration, 180)
        XCTAssertTrue(plan.steps[6].instruction.contains("2:53"))
        XCTAssertTrue(plan.steps[6].instruction.contains("do not treat the table recovery as that rest"))
        XCTAssertEqual(plan.steps[7].phase, .rest)
        XCTAssertEqual(plan.steps[7].duration, 180)
        XCTAssertTrue(plan.steps[7].instruction.contains("Rest 3 minutes between sets."))
    }

    func testRoutineCatalogIncludesRPTCAsAnOfficialPlan() throws {
        let plan = try XCTUnwrap(
            CanonicalPlanSourceFixture.all.first { $0.id == "rptc.seven-three-repeaters" }
        )

        XCTAssertEqual(plan.provenance, .official)
    }

    func testBundledPlansKeepAllowlistedWorkSelfSelectedAndEncodePrescribedTargets() throws {
        let allowlistedSelfSelectedPlanIDs: Set<String> = [
            "device.zlagboard-sixty-sixty",
            "coach.bechtel-three-six-nine",
            "rptc.seven-three-repeaters"
        ]
        let newlyPrescribedPlanIDs: Set<String> = [
            "research.megos-one-arm-7-3",
            "research.force-feedback-f80",
            "research.force-feedback-f100",
            "research.seven-three-repeaters",
            "research.abrahangs",
            "coach.horst-seven-fifty-three",
            "coach.density-hangs",
            "research.eva-int-hangs",
            "hoopers-beta.introductory-home-hangboard",
            "method.intermediate-hangboarding.repeaters",
            "method.intermediate-hangboarding.emom",
            "rei.hangboard-sample-workout"
        ]

        for planID in allowlistedSelfSelectedPlanIDs {
            let plan = try XCTUnwrap(
                CanonicalPlanSourceFixture.all.first { $0.id == planID },
                "Missing bundled plan \(planID)."
            )
            let workSteps = plan.steps.filter { step in
                step.phase != .rest && step.phase != .conditioning
            }
            XCTAssertFalse(workSteps.isEmpty, "\(planID) should retain work steps.")
            XCTAssertTrue(
                workSteps.allSatisfy {
                    $0.segments.filter { $0.kind == .work }.allSatisfy {
                        $0.target?.isSelfSelected == true
                    }
                },
                "\(planID) should keep athlete-chosen / unprescribed work as self-selected."
            )
        }

        for planID in newlyPrescribedPlanIDs {
            let plan = try XCTUnwrap(
                CanonicalPlanSourceFixture.all.first { $0.id == planID },
                "Missing bundled plan \(planID)."
            )
            XCTAssertTrue(
                plan.steps.contains { !$0.workRequirements.isEmpty },
                "\(planID) should encode at least one source-backed contact requirement."
            )
        }
    }

    func testMetoliusGenericTermsRetainSourcePrescribedHandTasks() throws {
        let entry = CanonicalPlanSourceFixture.plan("metolius.generic-ten-minute.entry")
        let intermediate = CanonicalPlanSourceFixture.plan("metolius.generic-ten-minute.intermediate")
        let advanced = CanonicalPlanSourceFixture.plan("metolius.generic-ten-minute.advanced")
        let cases: [(plan: TrainingPlan, stepID: String, taskIndex: Int, target: PlanContactPredicate)] = [
            (entry, "entry.minute-1.task-1", 0, .init(kind: .jug)),
            (entry, "entry.minute-2.task-1", 0, .init(kind: .sloper, shape: .round)),
            (entry, "entry.minute-3.task-1", 0, .init(kind: .edge, depth: .category(.medium))),
            (entry, "entry.minute-4.task-1", 0, .init(kind: .pocket)),
            (intermediate, "intermediate.minute-3.task-1", 0, .init(kind: .edge, depth: .category(.small))),
            (advanced, "advanced.minute-1.task-1", 0, .init(kind: .sloper, depth: .category(.large))),
            (advanced, "advanced.minute-1.task-1", 1, .init(kind: .edge, shape: .flat, fingerCapacity: 4))
        ]
        for testCase in cases {
            let step = try XCTUnwrap(testCase.plan.steps.first { $0.id == testCase.stepID })
            let work = try XCTUnwrap(step.segments.filter { $0.kind == .work }.only)
            let tasks = try XCTUnwrap(work.target?.planTasks)
            XCTAssertEqual(tasks[testCase.taskIndex],
                           [PlanHandTarget(target: testCase.target), PlanHandTarget(target: testCase.target)],
                           testCase.stepID)
            XCTAssertEqual(step.handUse, .double, testCase.stepID)
            XCTAssertEqual(step.side, .both, testCase.stepID)
        }
    }

    func testMetoliusIntermediateSmallEdgeNeedsAthleteChoiceOnMeasuredCompactEdges() throws {
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "metolius.wood-grips-compact-ii"))
        for stepID in ["intermediate.minute-3.task-1", "intermediate.minute-6.task-1"] {
            let step = try XCTUnwrap(
                CanonicalPlanSourceFixture.plan("metolius.generic-ten-minute.intermediate").steps.first { $0.id == stepID }
            )

            XCTAssertThrowsError(try ContactResolver.resolve(step.workRequirements, step: step, board: board), stepID)
            if stepID == "intermediate.minute-6.task-1" {
                let jug = try XCTUnwrap(step.workRequirements.first { $0.kind == .jug })
                XCTAssertEqual(try ContactResolver.resolve(jug, step: step, board: board).first?.kind, .jug)
            }
        }
    }

    func testHoopersMinimalEdgeRequiresExplicitChoiceForSimulatorMeasuredEdges() throws {
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "metolius.simulator-3d"))
        let source = CanonicalPlanSourceFixture.plan("hoopers-beta.introductory-home-hangboard")
        let step = try XCTUnwrap(
            source.steps.first {
                $0.id == "hoopers-intro-round-4-set-1-hang"
            }
        )

        XCTAssertEqual(step.workRequirements.first?.depth, .category(.small))
        XCTAssertThrowsError(try ContactResolver.resolve(step.workRequirements, step: step, board: board))
        XCTAssertTrue(WorkoutHighlightResolver.contactIDs(for: step, on: board).isEmpty)

        let oneStepPlan = TrainingPlan(
            id: source.id, title: source.title, subtitle: source.subtitle, level: source.level,
            sourceLabel: source.sourceLabel, sourceURL: source.sourceURL,
            provenance: source.provenance, boardID: source.boardID, steps: [step]
        )
        let prepared = PlanHoldSubstitutions.prepare(for: oneStepPlan, on: board)
        XCTAssertEqual(prepared.requests.count, 1)
        let request = try XCTUnwrap(prepared.requests.first)
        let fourteen = MillimeterRange(minimum: 14, maximum: 14)
        let option = try XCTUnwrap(request.options.first {
            $0.target.planTasks?.first?.first?.target?.depth == .measured(fourteen)
        })
        let session = try XCTUnwrap(PlanHoldSubstitutions.applying(
            [request.id: option.id], to: oneStepPlan, on: board, prepared: prepared
        ))
        let selectedStep = try XCTUnwrap(session.steps.first)
        let contacts = try ContactResolver.resolve(selectedStep.workRequirements, step: selectedStep, board: board)

        XCTAssertEqual(contacts.count, 1)
        XCTAssertEqual(contacts.first?.depth, .range(fourteen))
    }

    func testMetoliusIntermediateUnqualifiedSlopeResolvesCompactSloper() throws {
        let board = try XCTUnwrap(BoardCatalog.packageStore.board(id: "metolius.wood-grips-compact-ii"))
        let step = try XCTUnwrap(
            CanonicalPlanSourceFixture.plan("metolius.generic-ten-minute.intermediate").steps.first {
                $0.id == "intermediate.minute-9.task-1"
            }
        )
        let work = try XCTUnwrap(step.segments.only)
        let tasks = try XCTUnwrap(work.target?.planTasks)
        XCTAssertEqual(tasks.map { $0.first?.target?.kind }, [.sloper, .jug])
        XCTAssertEqual(tasks.first?.first?.target, .init(kind: .sloper))
        let sloper = try XCTUnwrap(step.workRequirements.first { $0.kind == .sloper })
        let contacts = try ContactResolver.resolve(sloper, step: step, board: board)
        XCTAssertEqual(contacts.count, 1)
        XCTAssertEqual(contacts.first?.kind, .sloper)
        let jug = try XCTUnwrap(step.workRequirements.first { $0.kind == .jug })
        XCTAssertFalse(try ContactResolver.resolve(jug, step: step, board: board).isEmpty)
    }

    func testSimulator3DPlansUseSemanticFlatAndRoundSloperTargets() throws {
        let simulatorPlans = CanonicalPlanSourceFixture.all.filter {
            $0.id.hasPrefix("metolius.simulator-3d.")
        }
        XCTAssertEqual(simulatorPlans.count, 3)

        let entry = try XCTUnwrap(
            simulatorPlans.first { $0.id == "metolius.simulator-3d.entry" }
        )
        let outerJugs = ContactRequirement.kind(.jug, selection: .bilateralPair)
        let centerJug = ContactRequirement.kind(.jug)
        let flatSlopers = ContactRequirement(
            kind: .sloper,
            shape: .flat,
            selection: .bilateralPair
        )

        XCTAssertEqual(semanticTargets(entry.steps[1]), semanticTargets([outerJugs]))
        XCTAssertEqual(
            semanticTargets(entry.steps[2]),
            semanticTargets([
                centerJug,
                ContactRequirement(
                    kind: .pocket,
                    depth: .range(.init(minimum: 30, maximum: 30)),
                    fingerCapacity: 3
                )
            ])
        )
        XCTAssertEqual(semanticTargets(entry.steps[4]), semanticTargets([flatSlopers, outerJugs]))
        XCTAssertEqual(semanticTargets(entry.steps[6]), semanticTargets([outerJugs]))
    }

    func testSimulator3DOuterJugRequirementResolvesExactlyTheNumberOnePair() throws {
        let board = try XCTUnwrap(
            BoardCatalog.all.first { $0.id == "metolius.simulator-3d" }
        )
        let sourceStep = try XCTUnwrap(
            CanonicalPlanSourceFixture.plan("metolius.simulator-3d.entry").steps.first {
                $0.id == "metolius.simulator-3d.entry.minute-2"
            }
        )
        let requirement = ContactRequirement.kind(.jug, selection: .bilateralPair)

        XCTAssertEqual(
            Set(try ContactResolver.resolve(requirement, step: sourceStep, board: board).map(\.id)),
            ["jug-1-left", "jug-1-right"]
        )
    }

    func testSimulator3DCenterJugResolvesToTheSingleCenteredJug() throws {
        let board = try XCTUnwrap(
            BoardCatalog.all.first { $0.id == "metolius.simulator-3d" }
        )
        let sourceStep = try XCTUnwrap(
            CanonicalPlanSourceFixture.plan("metolius.simulator-3d.entry").steps.first {
                $0.id == "metolius.simulator-3d.entry.minute-3"
            }
        )
        let requirement = ContactRequirement.kind(.jug)

        XCTAssertEqual(
            try ContactResolver.resolve(requirement, step: sourceStep, board: board).map(\.id),
            ["jug-14-center"]
        )
    }

    func testSimulator3DFlatAndRoundSloperTargetsResolveToTheirFactualZones() throws {
        let board = try XCTUnwrap(
            BoardCatalog.all.first { $0.id == "metolius.simulator-3d" }
        )
        let entryStep = try XCTUnwrap(
            CanonicalPlanSourceFixture.plan("metolius.simulator-3d.entry").steps.first {
                $0.id == "metolius.simulator-3d.entry.minute-5"
            }
        )
        let intermediateStep = try XCTUnwrap(
            CanonicalPlanSourceFixture.plan("metolius.simulator-3d.intermediate").steps.first {
                $0.id == "metolius.simulator-3d.intermediate.minute-2"
            }
        )

        XCTAssertTrue(entryStep.instruction.contains("flat slopers (2)"))
        let entryTasks = try XCTUnwrap(entryStep.segments.first?.target?.planTasks)
        let flatSloper = PlanHandTarget(target: .init(kind: .sloper, shape: .flat))
        let jug = PlanHandTarget(target: .init(kind: .jug))
        XCTAssertEqual(entryTasks, [[flatSloper, flatSloper], [jug, jug]])
        XCTAssertEqual(
            try ContactResolver.resolve(entryTasks[0], step: entryStep, board: board).map(\.id),
            ["flat-sloper-2-left", "flat-sloper-2-right"]
        )
        XCTAssertTrue(intermediateStep.instruction.contains("flat slopers (2)"))
        let intermediateTasks = try XCTUnwrap(intermediateStep.segments.first?.target?.planTasks)
        XCTAssertEqual(intermediateTasks, [[flatSloper, flatSloper]])
        XCTAssertEqual(
            try ContactResolver.resolve(intermediateTasks[0], step: intermediateStep, board: board).map(\.id),
            ["flat-sloper-2-left", "flat-sloper-2-right"]
        )
        let roundRequirement = ContactRequirement(kind: .sloper, shape: .round)
        XCTAssertEqual(
            try ContactResolver.resolve(roundRequirement, step: intermediateStep, board: board).map(\.id),
            ["round-sloper-3-center"]
        )
    }

    func testSimulator3DManufacturerPrescribedJugStepsUseSemanticPairRequirement() throws {
        let outerJugs = ContactRequirement.kind(.jug, selection: .bilateralPair)
        let edge19 = ContactRequirement.edge(depth: .range(.init(minimum: 19, maximum: 19)))
        let pocket17 = ContactRequirement(
            kind: .pocket,
            depth: .range(.init(minimum: 28, maximum: 28)),
            fingerCapacity: 2
        )
        let pocket12 = ContactRequirement(
            kind: .pocket,
            depth: .range(.init(minimum: 30, maximum: 30)),
            fingerCapacity: 2
        )
        let roundSlopers = ContactRequirement(kind: .sloper, shape: .round)
        let flatSlopers = ContactRequirement(
            kind: .sloper,
            shape: .flat,
            selection: .bilateralPair
        )
        let expectedSteps: [(id: String, targets: [ContactRequirement])] = [
            ("metolius.simulator-3d.entry.minute-2", [outerJugs]),
            ("metolius.simulator-3d.entry.minute-5", [flatSlopers, outerJugs]),
            ("metolius.simulator-3d.entry.minute-7", [outerJugs]),
            ("metolius.simulator-3d.intermediate.minute-3", [edge19, outerJugs]),
            ("metolius.simulator-3d.intermediate.minute-5", [outerJugs, pocket17]),
            ("metolius.simulator-3d.intermediate.minute-9", [outerJugs]),
            ("metolius.simulator-3d.advanced.minute-7", [outerJugs, pocket12]),
            ("metolius.simulator-3d.advanced.minute-10", [outerJugs, roundSlopers]),
        ]
        let board = try XCTUnwrap(
            BoardCatalog.all.first { $0.id == "metolius.simulator-3d" }
        )

        for expected in expectedSteps {
            let step = try XCTUnwrap(
                CanonicalPlanSourceFixture.all.lazy.flatMap(\.steps).first { $0.id == expected.id }
            )

            XCTAssertEqual(
                semanticTargets(step),
                semanticTargets(expected.targets),
                "\(expected.id) must retain every manufacturer-prescribed semantic target."
            )
            let workSegments = step.segments.filter { $0.kind == .work }
            let workSegment = try XCTUnwrap(
                workSegments.only,
                "\(expected.id) must retain exactly one work segment."
            )
            XCTAssertEqual(
                semanticTargets(step),
                semanticTargets(expected.targets),
                "\(expected.id) work must retain every manufacturer-prescribed semantic target."
            )
            XCTAssertFalse(
                try ContactResolver.resolve(
                    XCTUnwrap(workSegment.target?.planTasks), step: step, board: board
                ).isEmpty,
                "\(expected.id) must resolve its semantic requirements on the board."
            )
        }
    }

    func testShippedRoutineSeedsExceptRPTCExpandToTerminalWorkSteps() throws {
        let terminalRestPlanIDs = [
            "research.megos-one-arm-7-3",
            "lattice.7-3.aerobic-capacity",
            "lattice.7-3.aerobic-power",
            "lattice.7-3.anaerobic-capacity"
        ]
        let terminalSteps = try CanonicalPlanSourceFixture.all
            .filter {
                $0.id != "rptc.seven-three-repeaters" &&
                    !terminalRestPlanIDs.contains($0.id) &&
                    !["beastmaker-repeaters", "tension-6-and-10", "rock-prodigy.pivot-introductory", "rock-prodigy.pivot-intermediate"].contains($0.id) &&
                    $0.id != "research.abrahangs"
            }
            .map { plan in
                try XCTUnwrap(plan.steps.flatMap(WorkoutStepNormalizer.expand).last)
            }

        XCTAssertTrue(terminalSteps.allSatisfy { $0.phase != .rest })

        for id in terminalRestPlanIDs {
            let terminalStep = try XCTUnwrap(
                CanonicalPlanSourceFixture.plan(id).steps
                    .flatMap(WorkoutStepNormalizer.expand)
                    .last,
                id
            )
            XCTAssertEqual(terminalStep.phase, .rest, id)
            XCTAssertEqual(terminalStep.duration, 3, id)
        }
    }

    func testAbrahangsSecondGripKeepsOriginalThreeFingerPocketCue() throws {
        let step = try XCTUnwrap(
            CanonicalPlanSourceFixture.plan("research.abrahangs").steps.first { $0.id == "abrahangs-grip-2-rep-1" }
        )

        XCTAssertEqual(step.title, "Abrahang · Three-finger drag · deep pocket · rep 1 of 3")
        XCTAssertEqual(
            step.segments,
            [
                WorkoutSegment(
                    kind: .work,
                    target: .tasks([[
                        PlanHandTarget(target: .init(kind: .pocket, fingerCapacity: 3)),
                        PlanHandTarget(target: .init(kind: .pocket, fingerCapacity: 3))
                    ]]),
                    timing: .fixed,
                    duration: 10
                ),
                WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 50)
            ]
        )
        XCTAssertEqual(step.handUse, .double)
        XCTAssertEqual(step.side, .both)
        XCTAssertEqual(step.gripType, .openHand)
        XCTAssertEqual(
            step.fingerConfiguration,
            FingerConfiguration(engagedFingers: [.index, .middle, .ring])
        )
    }

    func testAbrahangsFourthGripKeepsSourceBackedFrontTwoOpenCue() throws {
        let store = try PlanLibraryStore(definition: CanonicalPlanSourceFixture.definition)
        let step = try XCTUnwrap(
            store.plan(id: "research.abrahangs")?.steps.first {
                $0.id == "abrahangs-grip-4-rep-1.segment-1"
            }
        )

        XCTAssertEqual(step.title, "Abrahang · Front-two pocket · rep 1 of 1")
        XCTAssertEqual(step.gripType, .openHand)
        XCTAssertEqual(
            step.fingerConfiguration,
            FingerConfiguration(engagedFingers: [.index, .middle])
        )
        XCTAssertEqual(step.fingerConfiguration?.orderedFingers, [.index, .middle])
    }

    func testMaxHangsUsesLopezMAWTimingAndSource() throws {
        let plan = PlanCatalog.maxHangs
        XCTAssertEqual(plan.sourceURL, URL(string: "https://en-eva-lopez.blogspot.com/2018/05/fingerboard-training-guide-II-Maxhangs-SubHangs-and-Inthangs-methodology.html"))
        XCTAssertEqual(plan.provenance, .adapted)
        let workSteps = plan.steps.filter { !$0.isRestStep }
        let restSteps = plan.steps.filter(\.isRestStep)
        XCTAssertEqual(workSteps.count, 5)
        XCTAssertEqual(restSteps.count, 4)
        XCTAssertTrue(restSteps.allSatisfy { $0.duration == 180 })
        XCTAssertEqual(plan.duration, 770)
        for step in workSteps {
            XCTAssertEqual(step.activeDuration, 10)
            XCTAssertEqual(step.duration, 10)
            XCTAssertEqual(step.gripType, .halfCrimp)
            XCTAssertTrue(step.instruction.contains("3-second margin"))
        }
    }

    func testMaxHangsWorkStepsKeepSourceBackedFourFingerCue() {
        let workSteps = PlanCatalog.maxHangs.steps.filter {
            $0.id.hasPrefix("max-hangs-")
                && $0.segments.contains { $0.kind == .work }
        }

        XCTAssertEqual(workSteps.count, 5)
        XCTAssertTrue(workSteps.allSatisfy {
            $0.fingerConfiguration?.orderedFingers == [.index, .middle, .ring, .pinky]
        })
    }

    func testUnsupportedBuiltInGripAndFingerOverridesAreAbsent() throws {
        let plansWithoutSourceBackedCues = [
            CanonicalPlanSourceFixture.plan("metolius.generic-ten-minute.entry"),
            CanonicalPlanSourceFixture.plan("metolius.generic-ten-minute.intermediate"),
            CanonicalPlanSourceFixture.plan("metolius.generic-ten-minute.advanced"),
            CanonicalPlanSourceFixture.plan("research.force-feedback-f80"),
            CanonicalPlanSourceFixture.plan("device.zlagboard-sixty-sixty"),
            CanonicalPlanSourceFixture.plan("coach.bechtel-three-six-nine")
        ]

        XCTAssertTrue(
            plansWithoutSourceBackedCues
                .flatMap(\.steps)
                .allSatisfy { $0.gripType == nil && $0.fingerConfiguration == nil }
        )

        // Nelson's original Table 2 specifies these grip positions, but no
        // exact finger selection. Retain only the cues supported by that table.
        let densityWork = CanonicalPlanSourceFixture.plan("coach.density-hangs").steps.filter { !$0.isRestStep }
        XCTAssertEqual(densityWork.map(\.gripType), [.openHand, .openHand, .halfCrimp, .halfCrimp])
        XCTAssertTrue(densityWork.allSatisfy { $0.fingerConfiguration == nil })

        let f100Work = CanonicalPlanSourceFixture.plan("research.force-feedback-f100").steps.filter {
            !$0.isRestStep
        }
        XCTAssertEqual(f100Work.count, 24)
        XCTAssertEqual(
            f100Work.map(\.gripType),
            Array(repeating: [.openHand, .openHand, .halfCrimp, .halfCrimp], count: 6).flatMap { $0 }
        )
        XCTAssertTrue(f100Work.allSatisfy { $0.fingerConfiguration == nil })

        let evaWork = CanonicalPlanSourceFixture.plan("research.eva-int-hangs").steps.filter {
            !$0.isRestStep
        }
        XCTAssertEqual(evaWork.count, 15)
        XCTAssertTrue(evaWork.allSatisfy { $0.gripType == .halfCrimp && $0.fingerConfiguration == nil })

        let zlagboard = CanonicalPlanSourceFixture.plan("device.zlagboard-sixty-sixty").steps
        let firstZlagboardStep = try XCTUnwrap(zlagboard.first)
        XCTAssertEqual(
            firstZlagboardStep.instruction,
            "Keep your feet supported and take enough weight off to hang for 60 seconds. Step off and shake out for 60 seconds."
        )
        XCTAssertEqual(firstZlagboardStep.accessory, "60s feet-supported hang · 60s step off and shake out")
        let tenthZlagboardStep = try XCTUnwrap(zlagboard.last)
        XCTAssertEqual(tenthZlagboardStep.instruction, "Keep your feet supported and take enough weight off to hang for 60 seconds.")
        XCTAssertEqual(tenthZlagboardStep.accessory, "60s feet-supported hang")
        XCTAssertFalse(tenthZlagboardStep.segments.contains { $0.kind == .rest })
    }

    func testMetoliusAdvancedMinuteEightKeepsAlternativeDurationUndefined() throws {
        let minute = try XCTUnwrap(
            CanonicalPlanSourceFixture.plan("metolius.generic-ten-minute.advanced").steps.first {
                $0.id == "advanced.minute-8.task-1"
            }
        )
        XCTAssertEqual(minute.duration, 60)
        XCTAssertTrue(minute.restsAfterCompletion)
        let work = try XCTUnwrap(minute.segments.only)
        XCTAssertEqual(work.timing, .undefined)
        XCTAssertNil(work.duration)
        XCTAssertEqual(work.target?.planTasks?.count, 2)
        XCTAssertEqual(minute.repTargets.first?.minimum, 3)
        XCTAssertTrue(minute.instruction.contains("5-second front lever or 15-second straight-arm hang"))
        XCTAssertTrue(minute.instruction.contains("do not perform both"))
    }

    @MainActor
    func testBoardSpecificMetoliusPlansAreOfficialAndVisibleOnlyOnTheirSourceBoard() throws {
        let expectedPlans = [
            ("metolius.contact.entry", "metolius.contact", "https://www.metoliusclimbing.com/pages/contact-training-guide"),
            ("metolius.contact.intermediate", "metolius.contact", "https://www.metoliusclimbing.com/pages/contact-training-guide"),
            ("metolius.contact.advanced", "metolius.contact", "https://www.metoliusclimbing.com/pages/contact-training-guide"),
            ("metolius.simulator-3d.entry", "metolius.simulator-3d", "https://www.metoliusclimbing.com/pages/simulator-3d-training-guide"),
            ("metolius.simulator-3d.intermediate", "metolius.simulator-3d", "https://www.metoliusclimbing.com/pages/simulator-3d-training-guide"),
            ("metolius.simulator-3d.advanced", "metolius.simulator-3d", "https://www.metoliusclimbing.com/pages/simulator-3d-training-guide"),
            ("metolius.rock-rings.ten-minute", "metolius.rock-rings-3d", "https://www.metoliusclimbing.com/pages/rock-ring-training-guide")
        ]
        let expectedIDs = Set(expectedPlans.map(\.0))
        let plans = PlanCatalog.all.filter { expectedIDs.contains($0.id) }
        let boardSpecificFamilyPlans = PlanCatalog.all.filter {
            $0.id.hasPrefix("metolius.contact.") || $0.id.hasPrefix("metolius.simulator-3d.") || $0.id.hasPrefix("metolius.rock-rings.")
        }

        // Detects a missing, cross-board, non-resolvable, or wrong-duration source cycle.
        XCTAssertEqual(Set(plans.map(\.id)), expectedIDs)
        XCTAssertEqual(plans.count, expectedPlans.count)
        XCTAssertEqual(Set(boardSpecificFamilyPlans.map(\.id)), expectedIDs)
        XCTAssertEqual(boardSpecificFamilyPlans.count, 7)

        for (planID, boardID, sourceURL) in expectedPlans {
            let plan = try XCTUnwrap(plans.first { $0.id == planID })
            let board = try XCTUnwrap(BoardCatalog.all.first { $0.id == boardID })

            XCTAssertEqual(plan.boardID, boardID)
            XCTAssertEqual(plan.provenance, .official)
            XCTAssertEqual(plan.sourceURL?.absoluteString, sourceURL)
            if planID == "metolius.simulator-3d.entry" {
                XCTAssertTrue(plan.subtitle.contains("Feet on a chair may lower resistance"))
                XCTAssertTrue(plan.subtitle.contains("1'–3' behind the board plane"))
            }
            XCTAssertEqual(plan.steps.count, 10)
            XCTAssertEqual(plan.duration, 600)
            XCTAssertTrue(plan.steps.allSatisfy { $0.duration == 60 })
            XCTAssertTrue(plan.steps.allSatisfy { $0.restsAfterCompletion })
            XCTAssertTrue(plan.steps.allSatisfy { $0.timedWorkDuration == nil })
            let numberedTargets = plan.steps.flatMap(\.workRequirements)
            XCTAssertFalse(numberedTargets.isEmpty)
            XCTAssertTrue(plan.steps.allSatisfy { step in
                guard !step.workRequirements.isEmpty else { return true }
                guard let resolved = try? ContactResolver.resolve(
                    step.workRequirements,
                    step: step,
                    board: board
                ) else { return false }
                return !resolved.isEmpty && Set(resolved.map(\.id)).isSubset(of: Set(board.contacts.map(\.id)))
            })
            for otherBoard in BoardCatalog.all where otherBoard.id != boardID {
                XCTAssertFalse(
                    plan.boardID == nil || plan.boardID == otherBoard.id,
                    "\(planID) must not be available on \(otherBoard.id)."
                )
            }
        }

        let suiteName = "PlanStorageTests.boardSpecificMetoliusPlans.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = AppStore(defaults: defaults)
        for board in BoardCatalog.all {
            store.selectBoard(board)
            let visiblePlanIDs = Set(store.plans.map(\.id)).intersection(expectedIDs)
            let expectedVisibleIDs = Set(expectedPlans.compactMap { plan in
                plan.1 == board.id ? plan.0 : nil
            })
            XCTAssertEqual(
                visiblePlanIDs,
                expectedVisibleIDs,
                "AppStore must expose only the matching board-specific Metolius plans on \(board.id)."
            )
        }
    }

    func testBoardSpecificMetoliusCompoundCyclesResolveTheirSemanticTargets() throws {
        let anyHold = ContactRequirement(selection: .single)
        let outerJugs = ContactRequirement.kind(.jug, selection: .bilateralPair)
        let flatSloper = ContactRequirement(kind: .sloper, shape: .flat)
        let flatSloperPair = ContactRequirement(
            kind: .sloper,
            shape: .flat,
            selection: .bilateralPair
        )
        let roundSloper = ContactRequirement(kind: .sloper, shape: .round)
        func edge(_ depth: Double) -> ContactRequirement {
            .edge(depth: .range(.init(minimum: depth, maximum: depth)))
        }
        func pocket(_ fingers: Int, _ depth: Double) -> ContactRequirement {
            ContactRequirement(
                kind: .pocket,
                depth: .range(.init(minimum: depth, maximum: depth)),
                fingerCapacity: fingers
            )
        }
        let expectedSteps: [(id: String, targets: [ContactRequirement])] = [
            ("metolius.contact.entry.minute-4", [anyHold, pocket(2, 25)]),
            ("metolius.contact.entry.minute-10", [anyHold, edge(35)]),
            ("metolius.contact.intermediate.minute-4", [anyHold, pocket(2, 25)]),
            ("metolius.contact.intermediate.minute-10", [flatSloper, roundSloper]),
            ("metolius.contact.advanced.minute-4", [anyHold, pocket(2, 25)]),
            ("metolius.contact.advanced.minute-5", [pocket(3, 17), pocket(4, 20), roundSloper]),
            ("metolius.contact.advanced.minute-9", [pocket(3, 30), roundSloper]),
            ("metolius.contact.advanced.minute-10", [flatSloper, roundSloper]),
            ("metolius.simulator-3d.entry.minute-5", [flatSloperPair, outerJugs]),
            ("metolius.simulator-3d.intermediate.minute-3", [edge(19), outerJugs]),
            ("metolius.simulator-3d.intermediate.minute-5", [outerJugs, pocket(2, 28)]),
            ("metolius.simulator-3d.intermediate.minute-10", [edge(36), roundSloper]),
            ("metolius.simulator-3d.advanced.minute-5", [edge(14), pocket(3, 35), edge(19), flatSloperPair]),
            ("metolius.simulator-3d.advanced.minute-7", [outerJugs, pocket(2, 30)]),
            ("metolius.simulator-3d.advanced.minute-8", [pocket(3, 15), pocket(3, 35)]),
            ("metolius.simulator-3d.advanced.minute-10", [outerJugs, roundSloper]),
            ("metolius.contact.intermediate.minute-7", [edge(35), anyHold]),
            ("metolius.simulator-3d.entry.minute-10", [anyHold]),
            ("metolius.simulator-3d.intermediate.minute-7", [edge(25), anyHold]),
            ("metolius.rock-rings.ten-minute.minute-2", [
                ContactRequirement(kind: .pocket, fingerCapacity: 3, selection: .single),
                ContactRequirement(kind: .pocket, fingerCapacity: 2, selection: .single)
            ]),
            ("metolius.rock-rings.ten-minute.minute-3", [
                ContactRequirement(kind: .pocket, fingerCapacity: 4, selection: .single),
                ContactRequirement(kind: .pocket, fingerCapacity: 2, selection: .single)
            ]),
            ("metolius.rock-rings.ten-minute.minute-4", [
                ContactRequirement(kind: .pocket, fingerCapacity: 4, selection: .single),
                ContactRequirement(kind: .pocket, fingerCapacity: 3, selection: .single)
            ]),
        ]

        for expected in expectedSteps {
            let step = try XCTUnwrap(PlanCatalog.all.lazy.flatMap(\.steps).first { $0.id == expected.id })
            let plan = try XCTUnwrap(PlanCatalog.all.first { expected.id.hasPrefix($0.id) })
            let board = try XCTUnwrap(BoardCatalog.all.first { $0.id == plan.boardID })
            let workSegment = try XCTUnwrap(
                step.segments.filter { $0.kind == .work }.only,
                "\(expected.id) must retain exactly one work segment."
            )
            let tasks = try XCTUnwrap(workSegment.target?.planTasks)
            let actualPredicates = tasks.flatMap { task in
                task.map { $0.target?.legacyRequirement ?? ContactRequirement() }
            }
            var orderedDistinctPredicates: [ContactRequirement] = []
            for predicate in actualPredicates {
                if !orderedDistinctPredicates.contains(predicate) {
                    orderedDistinctPredicates.append(predicate)
                }
            }
            let expectedPredicates = expected.targets.map { target in
                ContactRequirement(
                    kind: target.kind, shape: target.shape, depth: target.depth,
                    fingerCapacity: target.fingerCapacity
                )
            }
            XCTAssertEqual(
                orderedDistinctPredicates,
                expectedPredicates,
                "\(expected.id) must retain every source-prescribed semantic target in order."
            )
            XCTAssertFalse(
                try ContactResolver.resolve(tasks, step: step, board: board).isEmpty,
                "\(expected.id) must resolve each hand task on its documented board."
            )
        }
    }

    func testCanonicalPlanSourceClassifiesExplicitWorkRestAndRecovery() throws {
        let maxHang = try XCTUnwrap(
            CanonicalPlanSourceFixture.plan("research.max-hangs").steps.first { $0.id == "max-hangs-1" }
        )
        let recovery = try XCTUnwrap(
            CanonicalPlanSourceFixture.plan("research.force-feedback-f80").steps.first { $0.id == "f80-set-1-recovery" }
        )

        XCTAssertEqual(
            maxHang.segments,
            [
                WorkoutSegment(
                    kind: .work,
                    target: .tasks([[
                        PlanHandTarget(target: .init(kind: .edge, depth: .measured(.init(minimum: 8, maximum: 20)))),
                        PlanHandTarget(target: .init(kind: .edge, depth: .measured(.init(minimum: 8, maximum: 20))))
                    ]]),
                    timing: .fixed,
                    duration: 10
                ),
                WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 180)
            ]
        )
        XCTAssertEqual(
            recovery.segments,
            [WorkoutSegment(kind: .rest, target: nil, timing: .fixed, duration: 480)]
        )
    }

    func testPlanCatalogMatchesLiteralizedCanonicalPlanSource() throws {
        let expectedPlans = try CanonicalPlanSourceFixture.all.map { seedPlan in
            let literalSteps = try seedPlan.steps
                .map(WorkoutStepNormalizer.materializingImplicitSegments)
                .flatMap(WorkoutStepNormalizer.expand)
                .enumerated()
                .map { index, step in
                    step.withNumber(index + 1)
                }

            return TrainingPlan(
                id: seedPlan.id,
                title: seedPlan.title,
                subtitle: seedPlan.subtitle,
                level: seedPlan.level,
                sourceLabel: seedPlan.sourceLabel,
                sourceURL: seedPlan.sourceURL,
                provenance: seedPlan.provenance,
                boardID: seedPlan.boardID,
                steps: literalSteps
            )
        }

        XCTAssertEqual(PlanLibraryStore.builtIn.definition, CanonicalPlanSourceFixture.definition)
        // Repeat metadata is checked separately; this comparison covers the
        // literalized workout and every retained source/metadata field.
        func withoutRepeatMetadata(_ plan: TrainingPlan) -> TrainingPlan {
            TrainingPlan(
                id: plan.id, title: plan.title, subtitle: plan.subtitle, level: plan.level,
                sourceLabel: plan.sourceLabel, sourceURL: plan.sourceURL,
                provenance: plan.provenance, boardID: plan.boardID, steps: plan.steps,
                isFreeWorkout: plan.isFreeWorkout
            )
        }
        XCTAssertEqual(PlanLibraryStore.builtIn.plans.map(withoutRepeatMetadata), expectedPlans)
        XCTAssertEqual(PlanCatalog.all.map(withoutRepeatMetadata), expectedPlans)
    }

    func testBuiltInPlanLibraryVisibleCueFieldsHaveSourceAuditCoverage() throws {
        throw XCTSkip("Historical source-audit records were removed from the repository.")
        let audit = try loadPlanCueAudit()
        let library = CanonicalPlanSourceFixture.definition
        let store = try PlanLibraryStore(definition: library)

        let sourcesByPlanID = Dictionary(grouping: audit.planSources, by: \.planID)
        let builtInPlanIDs = Set(library.plans.map(\.id))

        XCTAssertEqual(
            Set(audit.planSources.map(\.planID)),
            builtInPlanIDs,
            "The source manifest must cover exactly the built-in plans."
        )
        for plan in library.plans {
            let source = try XCTUnwrap(
                sourcesByPlanID[plan.id]?.only,
                "Expected exactly one source-manifest entry for \(plan.id)."
            )
            let sourceURL = try XCTUnwrap(
                plan.metadata.sourceURL,
                "Expected a source URL for \(plan.id)."
            )
            XCTAssertEqual(source.sourceType, plan.metadata.category)
            XCTAssertEqual(source.sourceLabel, plan.metadata.sourceLabel)
            XCTAssertEqual(source.sourceURL, sourceURL.absoluteString)
        }

        let expectedPlanFieldKeys = Set(
            library.plans.flatMap { plan in
                auditedPlanFields.map { field in
                    CueAuditKey(planID: plan.id, stepID: nil, field: field)
                }
            }
        )
        let expectedRetainedPlanFieldKeys = expectedPlanCueAuditKeys(in: store)
        let planRulesByKey = Dictionary(grouping: audit.planFieldRules.flatMap { rule in
            rule.fields.map { field in
                (CueAuditKey(planID: rule.planID, stepID: nil, field: field), rule)
            }
        }, by: { $0.0 })
        let missingPlanFields = expectedRetainedPlanFieldKeys.filter { key in
            !audit.planFieldRules.contains { rule in
                rule.matches(key) && rule.isRetained
            }
        }
        let retainedPlanFieldsWithRemoveRules = expectedRetainedPlanFieldKeys.filter { key in
            audit.planFieldRules.contains { rule in
                rule.matches(key) && rule.decision == "remove"
            }
        }
        let uncategorizedPlanFields = expectedPlanFieldKeys.filter { planRulesByKey[$0] == nil }
        let multiplyCoveredPlanFields = expectedPlanFieldKeys.filter {
            planRulesByKey[$0, default: []].count != 1
        }

        XCTAssertTrue(
            missingPlanFields.isEmpty,
            "Missing retained plan-level cue audit coverage:\n\(missingPlanFields.sorted().map(\.description).joined(separator: "\n"))"
        )
        XCTAssertTrue(
            retainedPlanFieldsWithRemoveRules.isEmpty,
            "Retained plan-level fields must not have remove rules:\n\(retainedPlanFieldsWithRemoveRules.sorted().map(\.description).joined(separator: "\n"))"
        )
        XCTAssertTrue(
            uncategorizedPlanFields.isEmpty,
            "Missing plan-level cue audit decisions:\n\(uncategorizedPlanFields.sorted().map(\.description).joined(separator: "\n"))"
        )
        XCTAssertTrue(
            multiplyCoveredPlanFields.isEmpty,
            "Plan-level fields must have exactly one audit decision:\n\(multiplyCoveredPlanFields.sorted().map(\.description).joined(separator: "\n"))"
        )

        let retainedPlanFieldKeys: Set<CueAuditKey> = Set(planRulesByKey.compactMap { key, entries in
            guard let entry = entries.only else { return nil }
            return entry.1.isRetained ? key : nil
        })
        let removedPlanFieldKeys: Set<CueAuditKey> = Set(planRulesByKey.compactMap { key, entries in
            guard let entry = entries.only else { return nil }
            return entry.1.decision == "remove" ? key : nil
        })
        XCTAssertTrue(
            retainedPlanFieldKeys.isDisjoint(with: removedPlanFieldKeys),
            "Removed plan fields must not be represented as retained."
        )
        XCTAssertEqual(
            retainedPlanFieldKeys.union(removedPlanFieldKeys),
            expectedPlanFieldKeys,
            "Every plan field must be classified as retained (keep/adapt) or removed."
        )

        let expectedStepFieldKeys = try expectedStepCueAuditKeys(in: library)
        let missingStepFields = expectedStepFieldKeys.filter { key in
            !audit.stepFieldRules.contains { rule in
                rule.matches(key) && rule.isRetained
            }
        }
        let retainedStepFieldsWithRemoveRules = expectedStepFieldKeys.filter { key in
            audit.stepFieldRules.contains { rule in
                rule.matches(key) && rule.decision == "remove"
            }
        }

        XCTAssertTrue(
            missingStepFields.isEmpty,
            "Missing step-level cue audit coverage:\n\(missingStepFields.sorted().map(\.description).joined(separator: "\n"))"
        )
        XCTAssertTrue(
            retainedStepFieldsWithRemoveRules.isEmpty,
            "Retained step fields must not have remove rules:\n\(retainedStepFieldsWithRemoveRules.sorted().map(\.description).joined(separator: "\n"))"
        )

        let auditedAdaptations = audit.planFieldRules.map(AnyCueAuditDecision.init) +
            audit.stepFieldRules.map(AnyCueAuditDecision.init)
        let timerOrRangeAdaptationDecisions = auditedAdaptations.filter {
            $0.adaptationType == "timer" || $0.adaptationType == "range"
        }

        XCTAssertFalse(
            timerOrRangeAdaptationDecisions.isEmpty,
            "Expected the cue audit to label app timer/range adaptations explicitly."
        )
        XCTAssertTrue(
            timerOrRangeAdaptationDecisions.allSatisfy { decision in
                decision.decision == "adapt" && decision.sourcePrescription == false
            },
            "Timer/range adaptations must be marked as adapt and not source-prescribed."
        )

        let retainedTimerOrRangeStepRules = expectedStepFieldKeys.flatMap { key in
            audit.stepFieldRules.filter { rule in
                rule.matches(key) && (rule.adaptationType == "timer" || rule.adaptationType == "range")
            }
        }
        XCTAssertTrue(
            retainedTimerOrRangeStepRules.allSatisfy {
                $0.decision == "adapt" && $0.sourcePrescription == false
            },
            "Retained step timer/range adaptations must be adapt rules and not source-prescribed."
        )

        let actualTimerOrRangePlanKeys = expectedRetainedPlanFieldKeys.filter { key in
            audit.planFieldRules.contains { rule in
                rule.matches(key) && rule.isTimerOrRangeAdaptation
            }
        }
        XCTAssertEqual(
            actualTimerOrRangePlanKeys,
            expectedTimerOrRangePlanCueAuditKeys(in: store),
            "Timer/range plan adaptations must match the built-in library's actual retained adaptations."
        )

        let actualTimerOrRangeStepKeys = expectedStepFieldKeys.filter { key in
            audit.stepFieldRules.contains { rule in
                rule.matches(key) && rule.isTimerOrRangeAdaptation
            }
        }
        XCTAssertEqual(
            actualTimerOrRangeStepKeys,
            try expectedTimerOrRangeStepCueAuditKeys(in: library),
            "Timer/range step adaptations must match the built-in library's actual retained adaptations."
        )

        for planID in [
            "metolius.generic-ten-minute.entry",
            "metolius.generic-ten-minute.intermediate",
            "metolius.generic-ten-minute.advanced"
        ] {
            XCTAssertTrue(
                audit.planFieldRules.contains {
                    $0.planID == planID &&
                        $0.fields.contains("interval") &&
                        $0.decision == "adapt" &&
                        $0.adaptationType == "timer" &&
                        $0.sourcePrescription == false
                },
                "Expected \(planID) to record its app-guided interval expansion as a timer adaptation."
            )
        }
    }

    func testLatticeBeginnerGuideIsNotAvailableFromBuiltInCatalog() {
        let removedPlanID = "lattice.beginner-climbers-training-guide"

        XCTAssertFalse(CanonicalPlanSourceFixture.all.contains { $0.id == removedPlanID })
        XCTAssertNil(PlanCatalog.plan(id: removedPlanID))
    }

    func testLatticeLiteHomeAdaptationsIsNotAvailableFromBuiltInCatalog() {
        let removedPlanID = "lattice.lite-home-adaptations"

        XCTAssertFalse(CanonicalPlanSourceFixture.all.contains { $0.id == removedPlanID })
        XCTAssertNil(PlanCatalog.plan(id: removedPlanID))
    }

    func testRequestedSourcePlansAreSeededAndResolved() throws {
        let expectedIDs = [
            "hoopers-beta.introductory-home-hangboard",
            "method.intermediate-hangboarding.repeaters",
            "method.intermediate-hangboarding.emom",
            "rei.hangboard-sample-workout"
        ]

        XCTAssertTrue(expectedIDs.allSatisfy { id in
            CanonicalPlanSourceFixture.all.contains { $0.id == id } && PlanCatalog.plan(id: id) != nil
        })
        XCTAssertEqual(
            expectedIDs.map { PlanCatalog.metadata(for: $0)?.category },
            ["coach", "coach", "coach", "retailer"]
        )
    }

    func testHoopersRoundTwoKeepsFiveRecruitmentRepsPerHandAcrossThreeSets() throws {
        let steps = CanonicalPlanSourceFixture.plan("hoopers-beta.introductory-home-hangboard").steps
        let recruitment = steps.filter { $0.id.contains("hoopers-intro-round-2-set-") && $0.id.contains("-rep-") }
        XCTAssertEqual(recruitment.count, 30)
        XCTAssertEqual(recruitment.filter { $0.id.hasSuffix("-left") }.count, 15)
        XCTAssertEqual(recruitment.filter { $0.id.hasSuffix("-right") }.count, 15)
        XCTAssertEqual(steps.filter { $0.id.contains("round-2-set-") && $0.id.hasSuffix("-kicks") }.count, 3)
    }

    func testHoopersOptionalRoundFiveIsFourPossiblePairedSetsNotEightIndependentSets() throws {
        let steps = CanonicalPlanSourceFixture.plan("hoopers-beta.introductory-home-hangboard").steps
        let pullUps = steps.filter { $0.id.contains("hoopers-intro-round-5-set-") && $0.id.hasSuffix("-pull-ups") }
        let hollow = steps.filter { $0.id.contains("hoopers-intro-round-5-set-") && $0.id.hasSuffix("-hollow") }
        XCTAssertEqual(pullUps.count, 4)
        XCTAssertEqual(hollow.count, 4)
        XCTAssertTrue(pullUps.allSatisfy { $0.instruction.contains("2–4 total") })
        XCTAssertTrue(hollow.allSatisfy { $0.instruction.contains("2–4 total paired sets") })
    }

    func testFeatureTargetValidationRejectsUntaggedSameKindHold() {
        let board = BoardRevision(
            id: "fixture.untagged-edge",
            revisionID: "test-fixture",
            manufacturer: "Fixture Maker",
            name: "Untagged Edge",
            subtitle: "A test board whose edge has no feature metadata.",
            dimensions: "10 × 5",
            aspectRatio: 2,
            contacts: [
                PhysicalContact(
                    id: "fixture.edge",
                    name: "Fixture edge",
                    kind: .edge
                )
            ],
            productURL: URL(string: "https://example.com/untagged-edge")!,
            photoAssetName: nil
        )
        let target = ContactRequirement.edge(depth: .category(.medium))
        let step = makeStep(
            id: "feature-target",
            duration: 10,
            targets: [.edge(depth: .category(.medium))],
            segments: []
        )

        let runtimeStep = WorkoutStep(
            id: step.id,
            number: 1,
            title: step.title,
            instruction: step.instruction,
            accessory: step.accessory,
            duration: step.duration,
            phase: step.phase)
        XCTAssertThrowsError(try ContactResolver.resolve(target, step: runtimeStep, board: board))
        XCTAssertTrue(
            makeLibrary(steps: [step], boardID: board.id)
                .validationIssues(availableBoards: [board])
                .contains {
                    $0.path == "plans[0].blocks[0].steps[0].segments[0].targets[0]" &&
                        $0.message == "The contact requirement cannot resolve on declared board \"fixture.untagged-edge\"."
                }
        )
    }

    func testFeatureTargetValidationRejectsTargetRuntimeCannotResolve() {
        let board = BoardRevision(
            id: "fixture.jug-only",
            revisionID: "test-fixture",
            manufacturer: "Fixture Maker",
            name: "Jug Only",
            subtitle: "A test board with no edge or pocket holds.",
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
        let step = makeStep(
            id: "feature-target",
            duration: 10,
            targets: [.edge(depth: .category(.medium))],
            segments: []
        )

        XCTAssertTrue(
            makeLibrary(steps: [step], boardID: board.id)
                .validationIssues(availableBoards: [board])
                .contains {
                    $0.path == "plans[0].blocks[0].steps[0].segments[0].targets[0]" &&
                        $0.message == "The contact requirement cannot resolve on declared board \"fixture.jug-only\"."
                }
        )
    }

    private func validationIssues(
        for segment: WorkoutSegmentDefinition,
        stepDuration: TimeInterval = 30
    ) -> [PlanValidationIssue] {
        makeLibrary(
            steps: [
                makeStep(
                    id: "validation",
                    duration: stepDuration,
                    targets: [.kind(.edge)],
                    segments: [segment]
                )
            ]
        ).validationIssues(availableBoards: BoardCatalog.all)
    }

    private func makeStep(
        id: String,
        duration: TimeInterval,
        phase: WorkoutPhase = .hang,
        targets: [ContactRequirement],
        segments: [WorkoutSegmentDefinition]
    ) -> WorkoutStepDefinition {
        let resolvedSegments: [WorkoutSegmentDefinition]
        if segments.isEmpty, phase != .rest, !targets.isEmpty {
            resolvedSegments = [
                WorkoutSegmentDefinition(
                    kind: .work,
                    target: .fromLegacyTargets(targets),
                    timing: .undefined,
                    duration: nil
                )
            ]
        } else {
            resolvedSegments = segments
        }
        return WorkoutStepDefinition(
            id: id,
            title: id.capitalized,
            instruction: "Perform the activity.",
            accessory: "Test fixture",
            duration: duration,
            phase: phase,
            segments: resolvedSegments
        )
    }

    private func makeLibrary(
        steps: [WorkoutStepDefinition],
        boardID: String? = nil,
        provenance: RoutineProvenance = .adapted,
        planID: String = "test.plan",
        sourceURL: URL? = URL(string: "https://example.com/test")
    ) -> PlanLibraryDefinition {
        PlanLibraryDefinition(
            metadata: PlanLibraryMetadata(
                id: "test.library",
                title: "Test library",
                generatedAt: "2026-08-02"
            ),
            blocks: [WorkoutBlockDefinition(id: "test.block", steps: steps)],
            plans: [
                PlanDefinition(
                    id: planID,
                    metadata: PlanMetadata(
                        title: "Test plan",
                        subtitle: "Storage tests",
                        level: "Test",
                        sourceLabel: "Test fixture",
                        sourceURL: sourceURL,
                        provenance: provenance
                    ),
                    boardID: boardID,
                    blocks: [WorkoutBlockReference(blockID: "test.block")]
                )
            ]
        )
    }

    private var auditedPlanFields: [String] {
        [
            "title",
            "subtitle",
            "instruction",
            "accessory",
            "target",
            "count",
            "duration",
            "interval",
            "warmUp",
            "cooldown",
            "gripType",
            "fingerConfiguration"
        ]
    }

    private func expectedPlanCueAuditKeys(in store: PlanLibraryStore) -> Set<CueAuditKey> {
        Set(store.plans.flatMap { plan in
            var keys: [CueAuditKey] = []
            if plan.title.hasVisibleText {
                keys.append(CueAuditKey(planID: plan.id, stepID: nil, field: "title"))
            }
            if plan.subtitle.hasVisibleText {
                keys.append(CueAuditKey(planID: plan.id, stepID: nil, field: "subtitle"))
            }
            if plan.steps.contains(where: { $0.instruction.hasVisibleText }) {
                keys.append(CueAuditKey(planID: plan.id, stepID: nil, field: "instruction"))
            }
            if plan.steps.contains(where: { $0.accessory.hasVisibleText }) {
                keys.append(CueAuditKey(planID: plan.id, stepID: nil, field: "accessory"))
            }
            if plan.steps.contains(where: { !$0.workRequirements.isEmpty }) {
                keys.append(CueAuditKey(planID: plan.id, stepID: nil, field: "target"))
            }
            if !plan.steps.isEmpty {
                keys.append(CueAuditKey(planID: plan.id, stepID: nil, field: "count"))
                keys.append(CueAuditKey(planID: plan.id, stepID: nil, field: "interval"))
            }
            if plan.duration > 0 {
                keys.append(CueAuditKey(planID: plan.id, stepID: nil, field: "duration"))
            }
            if plan.steps.contains(where: { $0.phase == .warmUp }) {
                keys.append(CueAuditKey(planID: plan.id, stepID: nil, field: "warmUp"))
            }
            if plan.steps.contains(where: { $0.phase == .coolDown }) {
                keys.append(CueAuditKey(planID: plan.id, stepID: nil, field: "cooldown"))
            }
            if plan.steps.contains(where: { $0.gripType != nil }) {
                keys.append(CueAuditKey(planID: plan.id, stepID: nil, field: "gripType"))
            }
            if plan.steps.contains(where: { $0.fingerConfiguration != nil }) {
                keys.append(CueAuditKey(planID: plan.id, stepID: nil, field: "fingerConfiguration"))
            }
            return keys
        })
    }

    private func expectedTimerOrRangePlanCueAuditKeys(in store: PlanLibraryStore) -> Set<CueAuditKey> {
        Set(store.plans.flatMap { plan in
            timerOrRangePlanFields(for: plan.id).map {
                CueAuditKey(planID: plan.id, stepID: nil, field: $0)
            }
        })
    }

    private func expectedTimerOrRangeStepCueAuditKeys(in library: PlanLibraryDefinition) throws -> Set<CueAuditKey> {
        let blocksByID = Dictionary(uniqueKeysWithValues: library.blocks.map { ($0.id, $0) })

        return try Set(library.plans.flatMap { plan in
            try plan.blocks.flatMap { reference in
                let block = try XCTUnwrap(
                    blocksByID[reference.blockID],
                    "Missing block \(reference.blockID) while building timer/range audit expectations."
                )

                return block.steps.flatMap { step in
                    timerOrRangeStepFields(for: plan.id, step: step).map {
                        CueAuditKey(planID: plan.id, stepID: step.id, field: $0)
                    }
                }
            }
        })
    }

    private func timerOrRangePlanFields(for planID: String) -> [String] {
        switch planID {
        case "metolius.generic-ten-minute.entry",
            "metolius.generic-ten-minute.intermediate",
            "metolius.generic-ten-minute.advanced":
            return ["subtitle", "accessory", "duration", "interval"]
        case "research.max-hangs":
            return ["subtitle", "accessory", "count", "duration", "interval"]
        case "research.eva-int-hangs":
            return ["subtitle", "instruction", "accessory", "count", "duration", "interval"]
        case "research.abrahangs":
            return ["subtitle", "accessory", "duration", "interval"]
        case "coach.horst-seven-fifty-three":
            return ["subtitle", "count", "interval"]
        case "coach.bechtel-three-six-nine":
            return ["subtitle", "accessory", "count", "interval"]
        case "coach.density-hangs":
            return ["subtitle", "accessory", "count", "duration", "interval"]
        default:
            return []
        }
    }

    private func timerOrRangeStepFields(for planID: String, step: WorkoutStepDefinition) -> [String] {
        switch planID {
        case "metolius.generic-ten-minute.entry",
            "metolius.generic-ten-minute.intermediate",
            "metolius.generic-ten-minute.advanced":
            guard step.phase == .rest else { return [] }
            return visibleCueFields(
                instruction: step.instruction,
                accessory: step.accessory
            )
        case "research.max-hangs":
            return visibleCueFields(accessory: step.accessory)
        case "research.eva-int-hangs":
            return visibleCueFields(
                instruction: step.instruction,
                accessory: step.accessory
            )
        case "research.abrahangs",
            "coach.horst-seven-fifty-three",
            "coach.bechtel-three-six-nine",
            "coach.density-hangs":
            return visibleCueFields(accessory: step.accessory)
        default:
            return []
        }
    }

    private func visibleCueFields(
        instruction: String? = nil,
        accessory: String? = nil
    ) -> [String] {
        var fields: [String] = []
        if instruction?.hasVisibleText == true {
            fields.append("instruction")
        }
        if accessory?.hasVisibleText == true {
            fields.append("accessory")
        }
        return fields
    }

    private func expectedStepCueAuditKeys(in library: PlanLibraryDefinition) throws -> Set<CueAuditKey> {
        let blocksByID = Dictionary(uniqueKeysWithValues: library.blocks.map { ($0.id, $0) })

        return try Set(library.plans.flatMap { plan in
            try plan.blocks.flatMap { reference in
                let block = try XCTUnwrap(
                    blocksByID[reference.blockID],
                    "Missing block \(reference.blockID) while building source-audit expectations."
                )

                return block.steps.flatMap { step in
                    var keys: [CueAuditKey] = []
                    if step.instruction.hasVisibleText {
                        keys.append(CueAuditKey(planID: plan.id, stepID: step.id, field: "instruction"))
                    }
                    if step.accessory.hasVisibleText {
                        keys.append(CueAuditKey(planID: plan.id, stepID: step.id, field: "accessory"))
                    }
                    if step.gripType != nil {
                        keys.append(CueAuditKey(planID: plan.id, stepID: step.id, field: "gripType"))
                    }
                    if step.fingerConfiguration != nil {
                        keys.append(CueAuditKey(planID: plan.id, stepID: step.id, field: "fingerConfiguration"))
                    }
                    return keys
                }
            }
        })
    }

    func testPlanResolutionPreservesUnilateralStepSemantics() throws {
        let step = WorkoutStepDefinition(
            id: "left-lift",
            title: "Left lift",
            instruction: "Lift.",
            accessory: "",
            duration: 10,
            phase: .pull,
            segments: [
                WorkoutSegmentDefinition(
                    kind: .work,
                    target: .fromLegacyTargets([.kind(.jug)]),
                    timing: .undefined,
                    duration: nil
                )
            ],
            handUse: .single,
            side: .left,
            action: .loadedLift,
            repetitions: 7,
            externalLoadKGF: -8
        )
        let library = unilateralTestLibrary(step: step)

        let resolved = try PlanDefinitionResolver(library: library).resolve(library.plans[0])

        XCTAssertEqual(resolved.steps[0].handUse, .single)
        XCTAssertEqual(resolved.steps[0].side, .left)
        XCTAssertEqual(resolved.steps[0].action, .loadedLift)
        XCTAssertEqual(resolved.steps[0].repetitions, 7)
        XCTAssertEqual(resolved.steps[0].externalLoadKGF, -8)
    }

    func testPlanValidationRequiresEitherHandStepsToResolveForBothSidesOnDeclaredBoard() throws {
        let step = WorkoutStepDefinition(
            id: "either-hand",
            title: "Either hand",
            instruction: "Hang.",
            accessory: "",
            duration: 10,
            phase: .hang,
            segments: [
                WorkoutSegmentDefinition(
                    kind: .work,
                    target: .fromLegacyTargets([.kind(.edge, selection: .single)]),
                    timing: .undefined,
                    duration: nil
                )
            ],
            handUse: .either,
            side: .both
        )
        let mirroredBoard = handSideBoard(
            id: "fixture.mirrored",
            contacts: [
                PhysicalContact(id: "left-edge", name: "Left edge", kind: .edge, side: .left),
                PhysicalContact(id: "right-edge", name: "Right edge", kind: .edge, side: .right)
            ]
        )
        let library = unilateralTestLibrary(step: step, boardID: mirroredBoard.id)

        XCTAssertEqual(PlanLibraryValidator.issues(for: library, availableBoards: [mirroredBoard]), [])
        let plan = try PlanDefinitionResolver(library: library, availableBoards: [mirroredBoard])
            .resolve(library.plans[0])
        for (side, contactID) in [(WorkoutSide.left, "left-edge"), (.right, "right-edge")] {
            let records = try WorkoutActivityRecorder().segments(
                for: plan, on: mirroredBoard, selectedHandSide: side
            )
            XCTAssertEqual(records.first?.side, side)
            XCTAssertEqual(records.first?.target?.resolvedContactSnapshot?.contactIDs, [contactID])
        }

        let leftOnlyBoard = handSideBoard(id: "fixture.left-only",
            contacts: [PhysicalContact(id: "left-edge", name: "Left edge", kind: .edge, side: .left)])
        let leftOnlyLibrary = unilateralTestLibrary(step: step, boardID: leftOnlyBoard.id)
        let issues = PlanLibraryValidator.issues(for: leftOnlyLibrary, availableBoards: [leftOnlyBoard])
        XCTAssertEqual(issues.map(\.path), ["plans[0].blocks[0].steps[0].segments[0].targets[0]"])
        XCTAssertThrowsError(try PlanDefinitionResolver(library: leftOnlyLibrary, availableBoards: [leftOnlyBoard])
            .resolve(leftOnlyLibrary.plans[0])) { error in
            guard let failure = error as? PlanLibraryStoreError,
                  case .validationFailed(let failures) = failure else {
                return XCTFail("Expected declared-board contact validation to fail, got \(error)")
            }
            XCTAssertEqual(failures, issues)
        }
    }

    func testEitherHandPlanReusesSingleContactOnOneHandedBoard() throws {
        let step = WorkoutStepDefinition(
            id: "either-hand", title: "Either hand", instruction: "Hang.", accessory: "",
            duration: 10, phase: .hang,
            segments: [
                WorkoutSegmentDefinition(
                    kind: .work,
                    target: .fromLegacyTargets([.kind(.edge, selection: .single)]),
                    timing: .undefined,
                    duration: nil
                )
            ],
            handUse: .either, side: .both
        )
        let asymmetricBoard = handSideBoard(
            id: "fixture.one-handed",
            contacts: [PhysicalContact(id: "left-edge", name: "Left edge", kind: .edge, side: .left)],
            handCapacity: 1
        )

        let library = unilateralTestLibrary(step: step, boardID: asymmetricBoard.id)

        // A one-hand board's same physical contact can be used by either hand.
        XCTAssertEqual(PlanLibraryValidator.issues(for: library, availableBoards: [asymmetricBoard]), [])
        let plan = try PlanDefinitionResolver(library: library, availableBoards: [asymmetricBoard])
            .resolve(library.plans[0])
        XCTAssertEqual(plan.steps[0].handUse, .either)
        XCTAssertEqual(plan.steps[0].side, .both)

        for selectedSide in [WorkoutSide.left, .right] {
            let records = try WorkoutActivityRecorder().segments(
                for: plan, on: asymmetricBoard, selectedHandSide: selectedSide
            )
            XCTAssertEqual(records.count, 1)
            let record = try XCTUnwrap(records.first)
            XCTAssertEqual(record.handUse, .single)
            XCTAssertEqual(record.side, selectedSide)
            XCTAssertEqual(record.target?.resolvedContactSnapshot?.contactIDs, ["left-edge"])
        }
    }

    func testPlanValidationRejectsEitherHandStepWithoutMatchingContact() {
        let step = WorkoutStepDefinition(
            id: "either-hand", title: "Either hand", instruction: "Hang.", accessory: "",
            duration: 10, phase: .hang,
            segments: [
                WorkoutSegmentDefinition(
                    kind: .work,
                    target: .fromLegacyTargets([.kind(.edge, selection: .single)]),
                    timing: .undefined,
                    duration: nil
                )
            ],
            handUse: .either, side: .both
        )
        let board = handSideBoard(
            id: "fixture.jug-only",
            contacts: [PhysicalContact(id: "jug", name: "Jug", kind: .jug)]
        )

        XCTAssertEqual(
            PlanLibraryValidator.issues(
                for: unilateralTestLibrary(step: step, boardID: board.id),
                availableBoards: [board]
            ).map(\.path),
            ["plans[0].blocks[0].steps[0].segments[0].targets[0]"]
        )
    }

    func testPlanValidationRejectsEitherHandBilateralPairEvenOnMirroredBoard() {
        let board = handSideBoard(
            id: "fixture.mirrored",
            contacts: [
                PhysicalContact(id: "left-edge", name: "Left edge", kind: .edge, side: .left),
                PhysicalContact(id: "right-edge", name: "Right edge", kind: .edge, side: .right)
            ]
        )

        for handUse in [WorkoutHandUse.double, .either] {
            let step = WorkoutStepDefinition(
                id: "pair", title: "Pair", instruction: "Hang.", accessory: "",
                duration: 10, phase: .hang,
                segments: [
                    WorkoutSegmentDefinition(
                        kind: .work,
                        target: .fromLegacyTargets([.kind(.edge, selection: .bilateralPair)]),
                        timing: .undefined,
                        duration: nil
                    )
                ],
                handUse: handUse, side: .both
            )

            XCTAssertEqual(
                PlanLibraryValidator.issues(
                    for: unilateralTestLibrary(step: step, boardID: board.id),
                    availableBoards: [board]
                ).map(\.path),
                handUse == .double ? [] : ["plans[0].blocks[0].steps[0].segments[0].targets[0]"],
                "A valid bilateral pair requires double-hand work, not an either-hand choice."
            )
        }
    }

    func testPlanValidationAllowsDoubleHandPairOnTwoCopiesOfDeclaredOneHandBoard() throws {
        let board = handSideBoard(id: "fixture.one-hand-unit", contacts: [
            PhysicalContact(id: "unit-edge", name: "Unit edge", kind: .edge, handCapacity: 1)
        ], handCapacity: 1)
        let requirement = ContactRequirement.kind(.edge, selection: .bilateralPair)
        let source = WorkoutStepDefinition(
            id: "pair", title: "Pair", instruction: "My cue", accessory: "My note", duration: 10, phase: .hang,
            segments: [.init(kind: .work, target: .requirements([requirement]), timing: .fixed, duration: 10)],
            handUse: .double, side: .both, externalLoadKGF: 3.5
        )
        let library = unilateralTestLibrary(step: source, boardID: board.id)

        XCTAssertEqual(library.validationIssues(availableBoards: [board]), [])
        let plan = try PlanDefinitionResolver(library: library, availableBoards: [board]).resolve(library.plans[0])
        let step = try XCTUnwrap(plan.steps.first)
        XCTAssertEqual(step.workRequirements, [requirement])
        XCTAssertEqual(step.handUse, .double)
        XCTAssertEqual(step.side, .both)
        XCTAssertEqual(step.instruction, source.instruction)
        XCTAssertEqual(step.accessory, source.accessory)
        XCTAssertEqual(step.externalLoadKGF, source.externalLoadKGF)
        let both = WorkoutSessionHandResolver.materialized(step, preference: .both, boardIsOneHanded: true)
        XCTAssertEqual(both.workRequirements, [requirement.singleHandSelection])
        XCTAssertEqual(both.handUse, .double)
        XCTAssertEqual(both.side, .both)
        XCTAssertEqual(try ContactResolver.resolve(both.workRequirements, step: both, board: board).map(\.id), ["unit-edge"])
        XCTAssertEqual(library.blocks[0].steps, [source])
        XCTAssertEqual(source.workRequirements, [requirement])
    }

    func testPlanValidationRejectsSingleAndEitherHandPairsOnDeclaredOneHandBoard() {
        let board = handSideBoard(id: "fixture.one-hand-unit", contacts: [
            PhysicalContact(id: "unit-edge", name: "Unit edge", kind: .edge, handCapacity: 1)
        ], handCapacity: 1)
        let requirement = ContactRequirement.kind(.edge, selection: .bilateralPair)
        let cases: [(WorkoutHandUse, WorkoutSide)] = [(.single, .left), (.single, .right), (.either, .both)]
        for (handUse, side) in cases {
            let source = WorkoutStepDefinition(
                id: "pair", title: "Pair", instruction: "", accessory: "", duration: 10, phase: .hang,
                segments: [.init(kind: .work, target: .requirements([requirement]), timing: .fixed, duration: 10)],
                handUse: handUse, side: side
            )
            let library = unilateralTestLibrary(step: source, boardID: board.id)
            XCTAssertEqual(library.validationIssues(availableBoards: [board]).map(\.path),
                ["plans[0].blocks[0].steps[0].segments[0].targets[0]"])
            XCTAssertThrowsError(try PlanDefinitionResolver(library: library, availableBoards: [board]))
            XCTAssertEqual(library.blocks[0].steps, [source])
            XCTAssertEqual(source.workRequirements, [requirement])
        }
    }

    func testPlanValidationRejectsEitherHandPullWork() {
        let step = WorkoutStepDefinition(
            id: "either-pull",
            title: "Either pull",
            instruction: "Pull.",
            accessory: "",
            duration: 10,
            phase: .pull,
            segments: [
                WorkoutSegmentDefinition(
                    kind: .work,
                    target: .fromLegacyTargets([.kind(.jug, selection: .single)]),
                    timing: .undefined,
                    duration: nil
                )
            ],
            handUse: .either,
            side: .both
        )

        XCTAssertTrue(
            PlanLibraryValidator.issues(
                for: unilateralTestLibrary(step: step),
                availableBoards: BoardCatalog.all
            ).contains { $0.path.hasSuffix(".side") }
        )
    }

    func testPlanValidationRejectsEitherHandRestStep() {
        let step = WorkoutStepDefinition(
            id: "either-rest",
            title: "Either rest",
            instruction: "Rest.",
            accessory: "",
            duration: 10,
            phase: .rest,
            handUse: .either,
            side: .both
        )

        XCTAssertTrue(
            PlanLibraryValidator.issues(
                for: unilateralTestLibrary(step: step),
                availableBoards: BoardCatalog.all
            ).contains { $0.path.hasSuffix(".side") }
        )
    }

    func testPlanValidationRejectsInvalidUnilateralStepSemantics() {
        let step = WorkoutStepDefinition(id: "invalid", title: "Invalid", instruction: "", accessory: "", duration: 10, phase: .pull, handUse: .single, side: .both, action: .loadedLift, repetitions: 0)

        let issues = PlanLibraryValidator.issues(
            for: unilateralTestLibrary(step: step),
            availableBoards: BoardCatalog.all
        )

        XCTAssertTrue(issues.contains { $0.path.hasSuffix(".side") })
        XCTAssertTrue(issues.contains { $0.path.hasSuffix(".repetitions") })
    }

    func testLegacyStepDefinitionDefaultsToBilateralTimedHang() throws {
        let data = Data(
            #"{"id":"legacy-step","title":"Legacy step","instruction":"Hang.","accessory":"10s","duration":10,"phase":"hang","targets":[]}"#.utf8
        )

        let step = try JSONDecoder().decode(WorkoutStepDefinition.self, from: data)

        XCTAssertEqual(step.handUse, .double)
        XCTAssertEqual(step.side, .both)
        XCTAssertEqual(step.action, .hang)
        XCTAssertNil(step.repetitions)
        XCTAssertNil(step.externalLoadKGF)
    }

    func testSingleArmLoadedLiftRoundTripsSignedLoad() throws {
        let step = WorkoutStepDefinition(id: "single-arm-loaded-lift", title: "Loaded lift", instruction: "Lift.", accessory: "", duration: 20, phase: .pull, handUse: .single, side: .left, action: .loadedLift, repetitions: 7, externalLoadKGF: -8)

        let decoded = try JSONDecoder().decode(WorkoutStepDefinition.self, from: JSONEncoder().encode(step))

        XCTAssertEqual(decoded, step)
    }

    private func unilateralTestLibrary(
        step: WorkoutStepDefinition,
        boardID: String? = nil
    ) -> PlanLibraryDefinition {
        PlanLibraryDefinition(
            metadata: PlanLibraryMetadata(id: "test", title: "Test", generatedAt: "local"),
            blocks: [WorkoutBlockDefinition(id: "block", steps: [step])],
            plans: [PlanDefinition(
                id: "plan",
                metadata: PlanMetadata(title: "Test", subtitle: "", level: "Test", sourceLabel: "Created in Hang Ten", sourceURL: nil, provenance: .custom),
                boardID: boardID,
                blocks: [WorkoutBlockReference(blockID: "block")]
            )]
        )
    }

    private func handSideBoard(id: String, contacts: [PhysicalContact], handCapacity: Int = 2) -> BoardRevision {
        let geometry = Dictionary(uniqueKeysWithValues: contacts.map { contact in
            let x: CGFloat = switch contact.side {
            case .left: 0.125
            case .right: 0.625
            default: 0.375
            }
            return (contact.id, [BoardContactPiece(
                id: "\(contact.id)-piece",
                contactID: contact.id,
                frame: CGRect(x: x, y: 0, width: 0.25, height: 0.1),
                shape: .roundedRect(cornerRadiusFraction: 0),
                treatment: .surface
            )])
        })
        return BoardRevision(
            id: id, revisionID: "test-fixture", manufacturer: "Fixture", name: "Hand-side board",
            subtitle: "", dimensions: "", aspectRatio: 1, handCapacity: handCapacity, contacts: contacts,
            productURL: URL(string: "https://example.com/\(id)")!, photoAssetName: nil,
            presentations: [BoardPresentation(
                id: "front", name: "Front", aspectRatio: 1, isDefault: true,
                media: .raster(BoardRasterMedia(assetPath: "", contactGeometry: geometry))
            )]
        )
    }

    private func loadPlanCueAudit() throws -> CueAuditDocument {
        let fileURL = try planCueAuditURL()
        let markdown = try String(contentsOf: fileURL, encoding: .utf8)
        let jsonFence = try XCTUnwrap(
            markdown.range(
                of: #"```json\s*(\{[\s\S]*?\})\s*```"#,
                options: .regularExpression
            ),
            "Expected a fenced JSON audit block in \(fileURL.path)."
        )
        let fencedText = String(markdown[jsonFence])
        let jsonText = fencedText
            .replacingOccurrences(
                of: #"^```json\s*"#,
                with: "",
                options: .regularExpression
            )
            .replacingOccurrences(
                of: #"\s*```$"#,
                with: "",
                options: .regularExpression
            )

        return try JSONDecoder().decode(CueAuditDocument.self, from: Data(jsonText.utf8))
    }

    private func planCueAuditURL() throws -> URL {
        let testsDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let repoRoot = testsDirectory.deletingLastPathComponent()
        let auditURL = repoRoot
            .appendingPathComponent("docs", isDirectory: true)
            .appendingPathComponent("removed-audit-records", isDirectory: true)
            .appendingPathComponent("2026-08-10-plan-cue-provenance.md")

        XCTAssertTrue(
            FileManager.default.fileExists(atPath: auditURL.path),
            "Expected cue audit at \(auditURL.path)."
        )

        return auditURL
    }

    private func bundledPlanLibraryData() throws -> Data {
        let bundle = Bundle(for: PlanStorageTests.self)
        let url = try XCTUnwrap(
            bundle.url(forResource: "PlanLibrary", withExtension: "json"),
            "Expected PlanLibrary.json in the HangTenTests bundle."
        )
        return try Data(contentsOf: url)
    }

    private func legacyPlanTargetKeys(in value: Any) -> [String] {
        if let object = value as? [String: Any] {
            let prohibited = Set([
                "semantic",
                "semantics",
                "hold" + "IDs",
                "fallback" + "Features",
                "board" + "Mappings"
            ])
            return object.keys.filter(prohibited.contains)
                + object.values.flatMap(legacyPlanTargetKeys)
        }
        if let array = value as? [Any] {
            return array.flatMap(legacyPlanTargetKeys)
        }
        return []
    }
}

/// Reads the canonical bundled source before the resolver expands its segments.
/// Source-prescription tests keep checking the same authored step boundary.
enum CanonicalPlanSourceFixture {
    static let definition: PlanLibraryDefinition = {
        let bundle = Bundle(for: PlanStorageTests.self)
        guard let url = bundle.url(forResource: "PlanLibrary", withExtension: "json") else {
            preconditionFailure("Expected canonical PlanLibrary.json in the test bundle")
        }
        do {
            return try JSONDecoder().decode(PlanLibraryDefinition.self, from: Data(contentsOf: url))
        } catch {
            preconditionFailure("Canonical plan fixture could not be decoded: \(error)")
        }
    }()

    static let all: [TrainingPlan] = {
        let blocks = Dictionary(uniqueKeysWithValues: definition.blocks.map { ($0.id, $0) })
        return definition.plans.map { plan in
            var steps: [WorkoutStep] = []
            for reference in plan.blocks {
                guard let block = blocks[reference.blockID] else {
                    preconditionFailure("Canonical plan fixture is missing block \(reference.blockID)")
                }
                for repetition in 0..<reference.repeatCount {
                    for (index, step) in block.steps.enumerated() {
                        let id: String
                        if reference.repeatCount > 1 && reference.stepIDs.count == block.steps.count * reference.repeatCount {
                            id = reference.stepIDs[repetition * block.steps.count + index]
                        } else {
                            let stem = reference.stepIDs.indices.contains(index) ? reference.stepIDs[index] : step.id
                            id = reference.repeatCount > 1 ? "\(stem)-\(repetition + 1)" : stem
                        }
                        let titleIndex = reference.stepTitles.count == block.steps.count
                            ? index : repetition * block.steps.count + index
                        let title = reference.stepTitles.indices.contains(titleIndex) ? reference.stepTitles[titleIndex] : step.title
                        steps.append(WorkoutStep(
                            id: id, number: steps.count + 1, title: title,
                            instruction: step.instruction, accessory: step.accessory,
                            duration: step.duration, phase: step.phase,
                            segments: step.segments.map {
                                WorkoutSegment(kind: $0.kind, target: $0.target,
                                               timing: $0.timing, duration: $0.duration)
                            },
                            gripType: step.gripType,
                            fingerConfiguration: step.fingerConfiguration,
                            handUse: step.handUse, side: step.side, action: step.action,
                            repetitions: step.repetitions, externalLoadKGF: step.externalLoadKGF,
                            timedWorkDuration: step.activeDuration,
                            repTargets: step.repTargets,
                            restsAfterCompletion: step.restsAfterCompletion
                        ))
                    }
                }
            }
            return TrainingPlan(
                id: plan.id, title: plan.metadata.title, subtitle: plan.metadata.subtitle,
                level: plan.metadata.level, sourceLabel: plan.metadata.sourceLabel,
                sourceURL: plan.metadata.sourceURL, provenance: plan.metadata.provenance,
                boardID: plan.boardID, steps: steps
            )
        }
    }()

    static func plan(_ id: String) -> TrainingPlan {
        guard let plan = all.first(where: { $0.id == id }) else {
            preconditionFailure("Canonical plan fixture is missing plan \(id)")
        }
        return plan
    }
}

private struct CueAuditKey: Hashable, Comparable, CustomStringConvertible {
    let planID: String
    let stepID: String?
    let field: String

    var description: String {
        if let stepID {
            return "\(planID) :: \(stepID) :: \(field)"
        }
        return "\(planID) :: \(field)"
    }

    static func < (lhs: CueAuditKey, rhs: CueAuditKey) -> Bool {
        lhs.description < rhs.description
    }
}

private protocol CueAuditDecision {
    var planID: String { get }
    var field: String { get }
    var decision: String { get }
    var sourcePrescription: Bool { get }
    var adaptationType: String? { get }
}

private extension CueAuditDecision {
    var isRetained: Bool {
        decision == "keep" || decision == "adapt"
    }

    var isTimerOrRangeAdaptation: Bool {
        adaptationType == "timer" || adaptationType == "range"
    }
}

private struct AnyCueAuditDecision: CueAuditDecision {
    let planID: String
    let field: String
    let decision: String
    let sourcePrescription: Bool
    let adaptationType: String?

    init(_ base: some CueAuditDecision) {
        planID = base.planID
        field = base.field
        decision = base.decision
        sourcePrescription = base.sourcePrescription
        adaptationType = base.adaptationType
    }
}

private struct CueAuditDocument: Decodable {
    let planSources: [PlanSourceManifestEntry]
    let planFieldRules: [PlanFieldRule]
    let stepFieldRules: [StepFieldRule]
}

private struct PlanSourceManifestEntry: Decodable {
    let planID: String
    let sourceType: String
    let sourceLabel: String
    let sourceURL: String
}

private extension Collection {
    var only: Element? {
        count == 1 ? first : nil
    }
}

private extension String {
    var hasVisibleText: Bool {
        !trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}


private struct PlanFieldRule: Decodable, CueAuditDecision {
    let planID: String
    let fields: [String]
    let decision: String
    let sourcePrescription: Bool
    let adaptationType: String?

    var field: String {
        fields.first ?? ""
    }

    func matches(_ key: CueAuditKey) -> Bool {
        key.planID == planID && key.stepID == nil && fields.contains(key.field)
    }
}

private struct StepFieldRule: Decodable, CueAuditDecision {
    let planID: String
    let stepID: String?
    let stepIDPattern: String?
    let field: String
    let decision: String
    let sourcePrescription: Bool
    let adaptationType: String?

    func matches(_ key: CueAuditKey) -> Bool {
        guard key.planID == planID, key.field == field else {
            return false
        }
        if let stepID {
            return key.stepID == stepID
        }
        guard let stepIDPattern, let actualStepID = key.stepID else {
            return false
        }
        return actualStepID.range(of: stepIDPattern, options: .regularExpression) != nil
    }

}
