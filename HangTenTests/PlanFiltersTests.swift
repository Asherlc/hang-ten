import Foundation
import XCTest
@testable import HangTen

final class PlanFiltersTests: XCTestCase {
    func testUnknownRepTimingDoesNotMakePublishedMinuteCyclesApproximate() throws {
        let store = try PlanLibraryStore(definition: canonicalPlanDefinition())
        for id in ["metolius.generic-ten-minute.entry", "method.intermediate-hangboarding.emom"] {
            let plan = try XCTUnwrap(store.plan(id: id))
            XCTAssertEqual(plan.duration, 600)
            XCTAssertFalse(plan.hasEstimatedDuration)
            XCTAssertEqual(plan.browserDurationLabel, "10 min")
        }
    }
    func testSelfPacedConditioningHasHonestDurationLabels() {
        let manual = WorkoutStep(id: "manual", number: 1, title: "Warm-up",
            instruction: "Test conditioning task.", accessory: "", duration: 0, phase: .conditioning)
        let timed = WorkoutStep(id: "timed", number: 1, title: "Timed task",
            instruction: "Test conditioning task.", accessory: "", duration: 900, phase: .conditioning)
        func plan(_ steps: [WorkoutStep]) -> TrainingPlan {
            TrainingPlan(id: "custom.test-warmup", title: "Warm-up", subtitle: "", level: "",
                sourceLabel: "", sourceURL: nil, provenance: .custom, boardID: nil, steps: steps)
        }
        let selfPaced = plan([manual])
        XCTAssertTrue(selfPaced.matchesWorkoutSearch("warm-up", metadata: nil))
        XCTAssertTrue(selfPaced.matchesWorkoutSearch("warmup", metadata: nil))
        XCTAssertTrue(WorkoutBrowserFilters().matches(selfPaced, metadata: nil))
        XCTAssertEqual(selfPaced.durationLabel, "Self-paced")
        XCTAssertEqual(selfPaced.browserDurationLabel, "Self-paced")
        var filters = WorkoutBrowserFilters()
        filters.duration = .underTenMinutes
        XCTAssertFalse(filters.matches(selfPaced, metadata: nil), "Unknown duration is not under ten minutes.")
        XCTAssertEqual(plan([timed, manual]).browserDurationLabel, "15 min + self-paced")
    }
    private func canonicalPlanDefinition() throws -> PlanLibraryDefinition {
        let bundle = Bundle(for: PlanFiltersTests.self)
        let url = try XCTUnwrap(
            bundle.url(forResource: "PlanLibrary", withExtension: "json"),
            "Expected canonical PlanLibrary.json in the test bundle."
        )
        return try JSONDecoder().decode(PlanLibraryDefinition.self, from: Data(contentsOf: url))
    }

    private func metadata(
        level: String = "Intermediate",
        provenance: RoutineProvenance = .official,
        category: String = "manufacturer",
        workoutLabels: [String] = [],
        tags: [String] = ["built-in", "manufacturer"],
        groupID: String? = nil,
        groupTitle: String? = nil,
        targetPercentOfMax: Int? = nil
    ) -> PlanMetadata {
        PlanMetadata(
            title: "Test plan",
            subtitle: "Test subtitle",
            level: level,
            sourceLabel: "Test source",
            sourceURL: URL(string: "https://example.com/source")!,
            provenance: provenance,
            category: category,
            workoutLabels: workoutLabels,
            tags: tags,
            groupID: groupID,
            groupTitle: groupTitle,
            targetPercentOfMax: targetPercentOfMax
        )
    }

    func testCatalogMetadataPreservesBundledFilterFields() {
        let metadata = PlanCatalog.metadata(for: "research.max-hangs")

        XCTAssertEqual(metadata?.level, "Advanced")
        XCTAssertEqual(metadata?.provenance, .adapted)
        XCTAssertEqual(metadata?.category, "research")
        XCTAssertEqual(metadata?.tags, ["built-in", "research"])
    }

    func testWorkoutLabelPresentationUsesDisplayLabelsForVisualAndAccessibilityContent() {
        XCTAssertEqual(
            WorkoutLabelPresentationContent.displayLabels(for: ["max-effort", "repeaters"]),
            ["Max Effort", "Repeaters"]
        )
    }

    func testMetadataLookupMapPreservesFirstEntryForDuplicateIDs() {
        let first = metadata(level: "Entry")
        let second = metadata(level: "Advanced")
        let lookup = PlanLibraryStore.metadataByPlanID([
            PlanDefinition(id: "duplicate", metadata: first, boardID: nil, blocks: []),
            PlanDefinition(id: "duplicate", metadata: second, boardID: nil, blocks: [])
        ])

        XCTAssertEqual(lookup["duplicate"], first)
    }

    private func workout(
        id: String = "test",
        title: String = "Test workout",
        subtitle: String = "Source-backed description",
        duration: TimeInterval = 600,
        phase: WorkoutPhase = .hang,
        stepTitle: String = "Hang",
        timing: WorkoutSegmentTiming = .fixed,
        instruction: String = "Complete this task."
    ) -> TrainingPlan {
        TrainingPlan(
            id: id, title: title, subtitle: subtitle,
            level: "Intermediate", sourceLabel: "Test", sourceURL: nil,
            provenance: .custom, boardID: nil,
            steps: [WorkoutStep(
                id: "step", number: 1, title: stepTitle, instruction: instruction,
                accessory: "", duration: duration, phase: phase,
                segments: [WorkoutSegment(kind: .work, target: .selfSelected, timing: timing, duration: timing == .fixed ? duration : nil)]
            )]
        )
    }

    func testWorkoutDurationBoundariesDoNotOverlap() {
        for duration in [0.0, 599, 600, 1199, 1200, 1800] {
            let matches = WorkoutDurationFilter.allCases.filter { $0 != .any && $0.matches(duration) }
            XCTAssertEqual(matches.count, 1, "Duration \(duration) belongs to exactly one range")
        }
        XCTAssertTrue(WorkoutDurationFilter.underTenMinutes.matches(599))
        XCTAssertTrue(WorkoutDurationFilter.tenToTwentyMinutes.matches(600))
        XCTAssertFalse(WorkoutDurationFilter.tenToTwentyMinutes.matches(1200))
        XCTAssertTrue(WorkoutDurationFilter.twentyMinutesOrMore.matches(1200))
    }

    func testExerciseDetectionDistinguishesCoreFromPullUpsInPullPhase() {
        XCTAssertEqual(workout(phase: .pull, stepTitle: "Jug knee raises").workoutExercises, [.core])
        XCTAssertEqual(workout(phase: .pull, stepTitle: "Hangboard pull-ups").workoutExercises, [.pullUps])
        XCTAssertEqual(workout(phase: .conditioning, stepTitle: "Warm-up · normal pull-ups").workoutExercises, [.pullUps])
        XCTAssertEqual(workout(phase: .conditioning, stepTitle: "Side plank").workoutExercises, [.core])
        XCTAssertEqual(workout(phase: .conditioning, stepTitle: "Push-ups").workoutExercises, [])
        XCTAssertEqual(workout(phase: .hang, stepTitle: "20mm hang + jug knee raises").workoutExercises, [.hangs, .core])
    }

    func testExerciseDetectionReadsSourceTasksWithGenericMinuteTitlesAndExcludesNegativeCues() throws {
        let definitions = try canonicalPlanDefinition()
        let store = try PlanLibraryStore(definition: definitions)
        let contact = try XCTUnwrap(store.plan(id: "metolius.contact.entry"))
        let rings = try XCTUnwrap(store.plan(id: "metolius.rock-rings.ten-minute"))
        XCTAssertTrue(contact.workoutExercises.contains(.pullUps))
        XCTAssertTrue(contact.workoutExercises.contains(.core))
        XCTAssertTrue(rings.workoutExercises.contains(.pullUps))
        XCTAssertTrue(rings.workoutExercises.contains(.core))
        XCTAssertEqual(workout(phase: .conditioning, stepTitle: "Choose one: front lever or straight-arm hang").workoutExercises, [.hangs, .core])
        XCTAssertEqual(workout(instruction: "Dead-hang. Do not pull up or lock off.").workoutExercises, [.hangs])
        XCTAssertEqual(workout(instruction: "Dead-hang. Don’t pull up or lock off.").workoutExercises, [.hangs])
        XCTAssertEqual(workout(phase: .conditioning, stepTitle: "Task", instruction: "No pull-ups today. Perform a plank.").workoutExercises, [.core])
    }

    func testExerciseDetectionRetainsAffirmativeClausesAfterNegation() {
        XCTAssertEqual(
            workout(phase: .conditioning, stepTitle: "Task", instruction: "Hang 20 mm; no rest, then 5 pull-ups.").workoutExercises,
            [.hangs, .pullUps]
        )
        XCTAssertEqual(
            workout(phase: .conditioning, stepTitle: "Task", instruction: "No swings today; hold a plank.").workoutExercises,
            [.core]
        )
        XCTAssertEqual(
            workout(phase: .conditioning, stepTitle: "Task", instruction: "Don't do pull-ups, but hold a plank.").workoutExercises,
            [.core]
        )
        XCTAssertEqual(
            workout(phase: .conditioning, stepTitle: "Task", instruction: "No plank today, instead do 5 pull-ups.").workoutExercises,
            [.pullUps]
        )
        XCTAssertEqual(
            workout(phase: .conditioning, stepTitle: "Task", instruction: "No hangs, pull-ups or core today.").workoutExercises,
            []
        )
    }

    func testWorkoutFiltersCombineGroupsAndAllowAnySelectedExerciseAndLevel() {
        var filters = WorkoutBrowserFilters()
        filters.duration = .tenToTwentyMinutes
        filters.exercises = [.pullUps, .core]
        filters.levels = ["Intermediate", "Advanced"]
        XCTAssertTrue(filters.matches(workout(phase: .pull, stepTitle: "Pull-ups"), metadata: nil))
        XCTAssertTrue(filters.matches(workout(phase: .pull, stepTitle: "Knee raises"), metadata: nil))
        XCTAssertFalse(filters.matches(workout(), metadata: nil))
        XCTAssertFalse(filters.matches(workout(duration: 599, phase: .pull, stepTitle: "Pull-ups"), metadata: nil))
        XCTAssertFalse(filters.matches(workout(phase: .pull, stepTitle: "Pull-ups"), metadata: metadata(level: "Entry")))
        XCTAssertEqual(filters.activeFacetCount, 3)
        filters.clear()
        XCTAssertTrue(filters.isEmpty)
    }

    func testSearchFindsDescriptionsAndDisplayedLabelsAndPreservesOrder() {
        let routines = [workout(title: "First"), workout(title: "Second")]
        XCTAssertEqual(routines.filter { $0.matchesWorkoutSearch("source description", metadata: nil) }.map(\.title), ["First", "Second"])
        XCTAssertTrue(workout().matchesWorkoutSearch(" HANGS ", metadata: nil))
        XCTAssertTrue(workout().matchesWorkoutSearch("REPEATERS", metadata: metadata(workoutLabels: ["repeaters"])))
        XCTAssertFalse(workout().matchesWorkoutSearch("built-in", metadata: metadata()))
        XCTAssertFalse(workout().matchesWorkoutSearch("missing", metadata: nil))
        XCTAssertTrue(workout().matchesWorkoutSearch("  ", metadata: nil))
    }

    func testVariableAndUntimedDurationIsExplicitlyEstimated() {
        XCTAssertFalse(workout().hasEstimatedDuration)
        XCTAssertEqual(workout().browserDurationLabel, "10 min")
        XCTAssertTrue(workout(timing: .stopwatch).hasEstimatedDuration)
        XCTAssertTrue(workout(timing: .undefined).hasEstimatedDuration)
        XCTAssertFalse(workout(instruction: "Hang for 7–10 seconds; this session uses 7 seconds.").hasEstimatedDuration)
        XCTAssertTrue(workout(timing: .undefined, instruction: "Hang for 7–10 seconds.").hasEstimatedDuration)
        XCTAssertTrue(workout(instruction: "This fourth set is optional.").hasEstimatedDuration)
        XCTAssertTrue(workout(timing: .undefined).browserDurationLabel.hasPrefix("Approx."))
    }

    func testSourceRangesDoNotMakeFixedNelsonTimerDefaultsEstimated() throws {
        let store = try PlanLibraryStore(definition: canonicalPlanDefinition())
        for id in [
            "coach.nelson-recruitment-pulls.beginner",
            "coach.nelson-recruitment-pulls.expert",
            "coach.nelson-velocity-pulls.beginner",
            "coach.nelson-velocity-pulls.expert"
        ] {
            let plan = try XCTUnwrap(store.plan(id: id))
            XCTAssertFalse(plan.hasEstimatedDuration, plan.id)
            XCTAssertEqual(plan.browserDurationLabel, plan.durationLabel, plan.id)
        }
        let density = try XCTUnwrap(store.plan(id: "coach.nelson-density-hangs.expert"))
        XCTAssertTrue(density.hasEstimatedDuration)
    }

    func testOptionalFocusMetadataDecodesLegacyAndRoundTrips() throws {
        let original = metadata()
        let legacy = try JSONEncoder().encode(original)
        XCTAssertNil(try JSONDecoder().decode(PlanMetadata.self, from: legacy).focus)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: legacy) as? [String: Any])
        json["focus"] = WorkoutFocus.fingerStrength.rawValue
        let classified = try JSONDecoder().decode(PlanMetadata.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(classified.focus, .fingerStrength)
        XCTAssertEqual(try JSONDecoder().decode(PlanMetadata.self, from: JSONEncoder().encode(classified)), classified)
    }

    func testFocusClassificationUsesAuditedGoalsAndLeavesUnsupportedGoalsAbsent() throws {
        let lookup = PlanLibraryStore.metadataByPlanID(try canonicalPlanDefinition().plans)
        XCTAssertEqual(lookup["research.max-hangs"]?.focus, .fingerStrength)
        XCTAssertEqual(lookup["research.force-feedback-f80"]?.focus, .fingerEndurance)
        XCTAssertEqual(lookup["method.intermediate-hangboarding.emom"]?.focus, .mixed)
        XCTAssertNil(lookup["research.abrahangs"]?.focus)
        XCTAssertFalse(lookup.values.contains { $0.focus == .pullingStrength })
    }

    func testGroupMetadataDecodesRoundTripWithDefaults() throws {
        let decoded = try JSONDecoder().decode(PlanMetadata.self, from: JSONEncoder().encode(
            metadata(groupID: "lattice.7-3", groupTitle: "Lattice · 7/3 Repeaters", targetPercentOfMax: 30)
        ))
        XCTAssertEqual(decoded.groupID, "lattice.7-3")
        XCTAssertEqual(decoded.groupTitle, "Lattice · 7/3 Repeaters")
        XCTAssertEqual(decoded.targetPercentOfMax, 30)
        XCTAssertEqual(try JSONDecoder().decode(PlanMetadata.self, from: JSONEncoder().encode(decoded)), decoded)
    }

    func testGroupMetadataOmitsEmptyFieldsOnEncode() throws {
        let empty = metadata()
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(empty)) as? [String: Any])
        XCTAssertNil(encoded["groupID"])
        XCTAssertNil(encoded["groupTitle"])
        XCTAssertNil(encoded["targetPercentOfMax"])
    }

    func testInvalidTargetPercentOfMaxDoesNotYieldLoad() throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(metadata())) as? [String: Any])
        json["targetPercentOfMax"] = 0
        XCTAssertNil(try JSONDecoder().decode(PlanMetadata.self, from: JSONSerialization.data(withJSONObject: json)).targetPercentOfMax)
        json["targetPercentOfMax"] = 101
        XCTAssertNil(try JSONDecoder().decode(PlanMetadata.self, from: JSONSerialization.data(withJSONObject: json)).targetPercentOfMax)
        json["targetPercentOfMax"] = 30
        XCTAssertEqual(try JSONDecoder().decode(PlanMetadata.self, from: JSONSerialization.data(withJSONObject: json)).targetPercentOfMax, 30)
    }

    func testWorkoutSearchMatchesGroupTitle() throws {
        let plan = workout(title: "Aerobic Capacity", subtitle: "5 × 18 reps · 30% max")
        XCTAssertTrue(plan.matchesWorkoutSearch("Aerobic", metadata: nil))
        XCTAssertTrue(plan.matchesWorkoutSearch("Lattice capacity", metadata: metadata(groupTitle: "Lattice · Aerobic Capacity")))
        XCTAssertFalse(plan.matchesWorkoutSearch("lattice", metadata: metadata(groupID: "lattice.7-3")))
    }

    func testOrderedBrowserEntriesKeepFirstOccurrenceAndGroupMembers() {
        let first = workout(id: "first", title: "First", subtitle: "")
        let second = workout(id: "second", title: "Second", subtitle: "")
        let middle = workout(id: "middle", title: "Middle", subtitle: "")
        let last = workout(id: "last", title: "Last", subtitle: "")
        let values: [String: PlanMetadata] = [
            first.id: metadata(groupID: "a", groupTitle: "Group A"),
            second.id: metadata(groupID: "a", groupTitle: "Group A"),
            middle.id: metadata(),
            last.id: metadata(groupID: "b", groupTitle: "Group B")
        ]

        let entries = WorkoutBrowserEntry.ordered([first, middle, second, last]) { values[$0.id] ?? metadata() }

        XCTAssertEqual(entries.map(\.id), ["group:a", "plan:\(middle.id)", "group:b"])
        XCTAssertEqual(entries[0].plans.map(\.id), [first.id, second.id])
        XCTAssertEqual(entries[2].groupTitle, "Group B")
        XCTAssertTrue(first.matchesWorkoutSearch("Lattice capacity", metadata: metadata(groupTitle: "Lattice · Aerobic Capacity")))
    }

    func testTargetTotalLoadRequiresPositiveFiniteTestedMaximum() {
        let target = metadata(targetPercentOfMax: 30)
        XCTAssertEqual(target.targetTotalLoad(from: 100), 30)
        XCTAssertNil(target.targetTotalLoad(from: 0))
        XCTAssertNil(target.targetTotalLoad(from: -10))
        XCTAssertNil(target.targetTotalLoad(from: .infinity))
        XCTAssertNil(metadata().targetTotalLoad(from: 100))
    }

}
