import Foundation

/// Pure finish pipeline for free-workout logs: history, discard, template, Health inputs.
///
/// Health segments are derived from completed hang/pull sets only (no rest steps).
/// Hang duration uses the set's duration (default 10s). Pull-ups use `set.duration`
/// when present, otherwise a fixed 5s work marker so `markSessionComplete` can
/// record activity without inventing a parallel Health path.
enum FreeWorkoutFinish {
    /// UI title for newly saved custom-workout sessions. Previously saved
    /// records keep their stored title; no migration is performed.
    static let defaultTitle = "Custom Workout"
    /// Pull-up work marker when the set has no explicit duration (matches Metolius pull-up timing).
    static let defaultPullUpWorkDuration: TimeInterval = 5
    static let planID = "free.workout.log"

    static func completedSetCount(in log: FreeWorkoutLog) -> Int {
        log.exercises.reduce(0) { partial, exercise in
            partial + exercise.sets.filter(\.isCompleted).count
        }
    }

    /// Clears the active log without writing history.
    static func discardActive(defaults: UserDefaults = .standard) {
        ActiveFreeWorkoutStore.clear(defaults: defaults)
    }

    /// Appends `finishedLog()` to history and clears active. Returns `nil` when
    /// there are zero completed sets (active is left unchanged).
    @discardableResult
    static func persistToHistory(
        _ log: FreeWorkoutLog,
        defaults: UserDefaults = .standard
    ) -> FreeWorkoutLog? {
        guard let finished = log.finishedLogForSave() else { return nil }
        return persistFinishedToHistory(finished, defaults: defaults)
    }

    /// Persists an already-validated finished log after the session record saved successfully.
    /// Idempotent by log ID and does not clear active state unless history append succeeds.
    @discardableResult
    static func persistFinishedToHistory(
        _ finished: FreeWorkoutLog,
        defaults: UserDefaults = .standard
    ) -> FreeWorkoutLog? {
        guard !finished.exercises.isEmpty else { return nil }
        guard FreeWorkoutHistoryStore.appendIfMissing(finished, defaults: defaults) else { return nil }
        // Clear active only when the persisted log matches the loaded active
        // log; a different (newer) active log must be preserved.
        if let loaded = ActiveFreeWorkoutStore.load(defaults: defaults),
           loaded.id == finished.id {
            ActiveFreeWorkoutStore.clear(defaults: defaults)
        }
        return finished
    }

    /// Saves a named template from a finished log via `finished.templateClone()`.
    /// Returns `nil` when the trimmed name is empty.
    @discardableResult
    static func saveTemplate(
        name: String,
        finished: FreeWorkoutLog,
        defaults: UserDefaults = .standard
    ) -> FreeWorkoutTemplate? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let template = FreeWorkoutTemplate(
            name: trimmed,
            log: finished.templateClone()
        )
        FreeWorkoutTemplateStore.save(template, defaults: defaults)
        return template
    }

    /// Inputs for `AppStore.markSessionComplete` — session bounds + work steps
    /// derived from completed sets (simplified: no inter-set rest segments).
    struct HealthRecordingInput: Equatable {
        let plan: TrainingPlan
        let sessionSteps: [WorkoutStep]
        let session: WorkoutSessionRecord
        let startDate: Date
        let endDate: Date
    }

    enum FinishValidationError: LocalizedError, Equatable {
        case noCompletedSets
        case invalidCompletedSets

        var errorDescription: String? {
            switch self {
            case .noCompletedSets:
                return "Finish needs at least one completed set."
            case .invalidCompletedSets:
                return "Some completed sets have invalid values. Fix them before finishing."
            }
        }
    }

    static func validateForFinish(_ log: FreeWorkoutLog) -> Result<Void, FinishValidationError> {
        guard completedSetCount(in: log) > 0 else { return .failure(.noCompletedSets) }
        guard FreeWorkoutInputValidation.invalidCompletedSetIDs(in: log).isEmpty else {
            return .failure(.invalidCompletedSets)
        }
        return .success(())
    }

    static func healthRecordingInput(
        from finished: FreeWorkoutLog,
        title: String = defaultTitle,
        endDate: Date = Date()
    ) -> HealthRecordingInput {
        let resolvedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? defaultTitle
            : title.trimmingCharacters(in: .whitespacesAndNewlines)
        let steps = workoutSteps(from: finished)
        let plan = TrainingPlan(
            id: planID,
            title: resolvedTitle,
            subtitle: "Logged on the fly",
            level: "Custom",
            sourceLabel: "Created in Hang Ten",
            sourceURL: nil,
            provenance: .custom,
            boardID: finished.boardID,
            steps: steps,
            isFreeWorkout: true
        )
        let measurements = steps.map { step in
            WorkoutStepMeasurement(
                stepID: step.id,
                plannedActiveDuration: step.activeDuration,
                intervals: [],
                peakLoadKGF: nil,
                sampleCount: 0,
                status: .unmeasured,
                handUse: step.handUse,
                side: step.side,
                action: step.action,
                repetitions: step.repetitions,
                completedRepetitions: step.repetitions,
                externalLoadKGF: step.externalLoadKGF,
                isRest: step.isRestStep
            )
        }
        let record = WorkoutSessionRecord(
            id: finished.id,
            planID: plan.id,
            planTitle: plan.title,
            recordedAt: endDate,
            startDate: finished.startedAt,
            endDate: endDate,
            motherboardIdentifier: nil,
            batteryValue: nil,
            steps: measurements,
            stepTitles: steps.map(\.title),
            startUTCOffsetSeconds: finished.startUTCOffsetSeconds
        )
        return HealthRecordingInput(
            plan: plan,
            sessionSteps: steps,
            session: record,
            startDate: finished.startedAt,
            endDate: endDate
        )
    }

    // MARK: - Step derivation

    static func workoutSteps(from finished: FreeWorkoutLog) -> [WorkoutStep] {
        var steps: [WorkoutStep] = []
        var number = 1
        for exercise in finished.exercises {
            for set in exercise.sets where set.isCompleted {
                guard let step = step(for: exercise, set: set, number: number) else { continue }
                steps.append(step)
                number += 1
            }
        }
        return steps
    }

    private static func step(
        for exercise: FreeExercise,
        set: FreeSet,
        number: Int
    ) -> WorkoutStep? {
        let workDuration: TimeInterval
        let phase: WorkoutPhase
        let action: WorkoutAction
        let reps: Int?
        let instruction: String
        let accessory: String

        switch exercise.type {
        case .hang:
            guard let duration = set.duration, FreeWorkoutGuidedHangCountdown.isValidDurationInput(duration) else { return nil }
            workDuration = duration
            phase = .hang
            action = .hang
            reps = nil
            let seconds = Int(exactly: workDuration.rounded()) ?? 0
            instruction = "Hang for \(seconds) seconds."
            accessory = "\(seconds)s hang"
        case .pullUp:
            let explicitDuration = set.duration
            if let explicitDuration {
                guard explicitDuration.isFinite, explicitDuration > 0 else { return nil }
                workDuration = explicitDuration
            } else {
                workDuration = defaultPullUpWorkDuration
            }
            phase = .pull
            action = .loadedLift
            // Preserve explicit zero reps; do not invent completed reps.
            guard let repsValue = set.reps, repsValue >= 0 else { return nil }
            reps = repsValue
            instruction = "Do \(repsValue) pull-ups."
            accessory = "\(repsValue) reps"
        }

        let safeWeight = set.weightKGF.flatMap { ($0.isFinite && $0 >= 0) ? $0 : nil }
        let load = (safeWeight ?? 0) == 0 ? nil : safeWeight
        let handUse: WorkoutHandUse = exercise.hand == .both ? .double : .single
        return WorkoutStep(
            id: "free.log.\(set.id.uuidString)",
            number: number,
            title: exercise.title,
            instruction: instruction,
            accessory: accessory,
            duration: workDuration,
            phase: phase,
            segments: [
                WorkoutSegment(
                    kind: .work,
                    target: .fromLegacyTargets(workRequirements(for: exercise.holdSelection)),
                    timing: .fixed,
                    duration: workDuration
                )
            ],
            handUse: handUse,
            side: exercise.hand,
            action: action,
            repetitions: reps,
            externalLoadKGF: load
        )
    }

    private static func workRequirements(
        for selection: FreeWorkoutHoldSelection
    ) -> [ContactRequirement] {
        switch selection {
        case .generic:
            return []
        case .exact(let exact):
            return [
                ContactRequirement(
                    contactID: exact.contactID,
                    kind: exact.kind,
                    shape: exact.shape,
                    depth: exact.depth,
                    fingerCapacity: exact.fingerCapacity,
                    handCapacity: nil,
                    selection: .single
                )
            ]
        }
    }
}
