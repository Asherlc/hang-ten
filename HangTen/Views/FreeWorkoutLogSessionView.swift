import SwiftUI

private struct FreeWorkoutSetTarget: Identifiable, Hashable {
    let exerciseID: UUID
    let setID: UUID

    var id: UUID { setID }
}

/// Live Strong-style free-workout log: exercises, sets, board highlight, rest timer.
struct FreeWorkoutLogSessionView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    /// Called after Finish confirm so the parent start sheet can dismiss entirely.
    var onFinished: (() -> Void)?
    /// Pops back to the start sheet (Resume / Discard) without clearing the active log.
    var onClose: (() -> Void)?

    @State private var log: FreeWorkoutLog
    @State private var restTimer = FreeWorkoutRestTimer()
    @State private var showsFinishConfirm = false
    @State private var showsDiscardAlert = false
    @State private var showsTemplatePrompt = false
    @State private var showsTemplateNamePrompt = false
    @State private var templateName = ""
    @State private var finishedForTemplate: FreeWorkoutLog?
    @State private var didFinish = false
    @State private var showsAddExercise = false
    @State private var guidedHangTarget: FreeWorkoutSetTarget?
    @State private var logSetTarget: FreeWorkoutSetTarget?
    @FocusState private var focusedSetField: String?
    @State private var validationMessage: String?
    @State private var showsValidationAlert = false

    init(onFinished: (() -> Void)? = nil, onClose: (() -> Void)? = nil) {
        self.onFinished = onFinished
        self.onClose = onClose
        let loaded = ActiveFreeWorkoutStore.load() ?? FreeWorkoutLog()
        _log = State(initialValue: loaded)
        if let restEndsAt = loaded.restEndsAt {
            let remaining = restEndsAt.timeIntervalSince(Date())
            var timer = FreeWorkoutRestTimer()
            timer.start(duration: max(0, remaining), at: Date())
            _restTimer = State(initialValue: timer)
        } else {
            _restTimer = State(initialValue: FreeWorkoutRestTimer())
        }
    }

    private var board: BoardRevision {
        Self.resolvedBoard(for: log.boardID, selectedBoard: store.selectedBoard) ?? store.selectedBoard
    }

    /// Strict board resolution: nil saved ID uses selected board; any non-nil ID must resolve exactly.
    static func resolvedBoard(for boardID: String?, selectedBoard: BoardRevision) -> BoardRevision? {
        guard let boardID else { return selectedBoard }
        // Do not use BoardCatalog.board(for:) here: it silently falls back to default.
        return BoardCatalog.all.first(where: { $0.id == boardID })
    }

    private var focusedTarget: (exerciseID: UUID, setID: UUID)? {
        for exercise in log.exercises {
            if let set = exercise.sets.first(where: { !$0.isCompleted }) {
                return (exercise.id, set.id)
            }
        }
        return nil
    }

    private var focusedExercise: FreeExercise? {
        guard let focusedTarget else { return nil }
        return log.exercises.first { $0.id == focusedTarget.exerciseID }
    }

    private var highlightedHoldIDs: Set<String> {
        guard let exercise = focusedExercise else { return [] }
        return Self.contactIDs(for: exercise.holdSelection, hand: exercise.hand, on: board)
    }

    private var showsRestBar: Bool {
        restTimer.isActive || restTimer.isCompleted
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            let now = context.date
            VStack(spacing: 0) {
                header(at: log.pendingFinishDate ?? now)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if !log.exercises.isEmpty {
                            BoardMapView(
                                board: board,
                                highlightedHoldIDs: highlightedHoldIDs,
                                maximumMapHeight: 160
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .accessibilityIdentifier("freeWorkout.boardMap")
                        }

                        if showsRestBar {
                            restBar(at: now)
                        }

                        exercisesSection

                        Button {
                            showsAddExercise = true
                        } label: {
                            Label("Add exercise", systemImage: "plus.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .accessibilityIdentifier("freeWorkout.addExercise.button")
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                    .disabled(didFinish || log.pendingFinishDate != nil)
                }
                .scrollDismissesKeyboard(.immediately)
                .accessibilityIdentifier("freeWorkout.log.scroll")
            }
            .background(Color.hangBackground)
            .onChange(of: now) { _, date in
                guard !didFinish, log.pendingFinishDate == nil else { return }
                var timer = restTimer
                timer.tick(at: date)
                if timer != restTimer {
                    if timer.isActive == false {
                        // preserve completed state, clear running end only when dismissed
                        if case .inactive = timer.phase {
                            if log.restEndsAt != nil {
                                mutate { $0.restEndsAt = nil }
                            }
                        }
                    }
                    restTimer = timer
                }
            }
        }
        .navigationTitle("Custom Workout")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focusedSetField = nil }
                    .accessibilityIdentifier("freeWorkout.keyboard.done")
            }
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") {
                    guard !didFinish else { return }
                    if let onClose {
                        onClose()
                    } else {
                        dismiss()
                    }
                }
                .disabled(didFinish)
                .accessibilityIdentifier("freeWorkout.close")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(log.pendingFinishDate == nil ? "Finish" : "Retry save") {
                    if log.pendingFinishDate != nil { performFinish() } else { showsFinishConfirm = true }
                }
                .disabled(didFinish)
                    .fontWeight(.semibold)
                    .buttonStyle(.borderedProminent)
                    .tint(.hangGreenDark)
                    .accessibilityIdentifier("freeWorkout.finish")
            }
        }
        .sheet(isPresented: $showsAddExercise) {
            FreeWorkoutAddExerciseSheet(
                board: board,
                onAdd: { type, hold, hand in
                    addExercise(type: type, holdSelection: hold, hand: hand)
                    showsAddExercise = false
                },
                onCancel: { showsAddExercise = false }
            )
        }
        .fullScreenCover(item: $guidedHangTarget) { target in
            guidedHangCover(for: target)
        }
        .sheet(item: $logSetTarget) { target in
            logSetSheet(for: target)
        }
        .confirmationDialog(
            "End this custom workout?",
            isPresented: $showsFinishConfirm,
            titleVisibility: .visible
        ) {
            Button("Finish") {
                confirmFinish()
            }
            .accessibilityIdentifier("freeWorkout.finish.confirm")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Save completed sets to history and Apple Health.")
        }
        .alert("No completed sets", isPresented: $showsDiscardAlert) {
            Button("Discard", role: .destructive) {
                discardAndDismiss()
            }
            .accessibilityIdentifier("freeWorkout.finish.discard")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Finish needs at least one completed set. Discard this workout without saving history?")
        }
        .alert("Can't finish yet", isPresented: $showsValidationAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(validationMessage ?? "Fix invalid set values before finishing.")
        }
        .alert("Save as template?", isPresented: $showsTemplatePrompt) {
            Button("Save as template") {
                showsTemplateNamePrompt = true
            }
            Button("Skip", role: .cancel) {
                dismissAfterFinish()
            }
            .accessibilityIdentifier("freeWorkout.template.skip")
        } message: {
            Text("Save completed sets as a reusable unchecked template.")
        }
        .alert("Name template", isPresented: $showsTemplateNamePrompt) {
            TextField("Template name", text: $templateName)
            Button("Save") {
                saveTemplateAndDismiss()
            }
            .disabled(templateName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("freeWorkout.template.save")
            Button("Skip", role: .cancel) {
                dismissAfterFinish()
            }
            .accessibilityIdentifier("freeWorkout.template.name.skip")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("freeWorkout.log")
    }

    @ViewBuilder
    private func guidedHangCover(for target: FreeWorkoutSetTarget) -> some View {
        if let exercise = log.exercises.first(where: { $0.id == target.exerciseID }),
           let set = exercise.sets.first(where: { $0.id == target.setID })
        {
            let duration = FreeWorkoutGuidedHangCountdown.resolvedDuration(set.duration)
            FreeWorkoutGuidedHangView(
                board: board,
                holdName: holdSubtitle(exercise.holdSelection),
                weightKGF: set.weightKGF,
                duration: duration,
                highlightedHoldIDs: Self.contactIDs(for: exercise.holdSelection, hand: exercise.hand, on: board),
                onComplete: { elapsed, completionDate in
                    completeGuidedHang(
                        exerciseID: target.exerciseID,
                        setID: target.setID,
                        plannedDuration: duration,
                        elapsed: elapsed,
                        completionDate: completionDate
                    )
                    guidedHangTarget = nil
                },
                onCancel: {
                    guidedHangTarget = nil
                }
            )
        } else {
            Color.hangBackground
                .onAppear { guidedHangTarget = nil }
        }
    }

    @ViewBuilder
    private func logSetSheet(for target: FreeWorkoutSetTarget) -> some View {
        if let exercise = log.exercises.first(where: { $0.id == target.exerciseID }),
           let set = exercise.sets.first(where: { $0.id == target.setID })
        {
            FreeWorkoutLogSetSheet(
                exerciseType: exercise.type,
                holdName: holdSubtitle(exercise.holdSelection),
                initialWeightKGF: set.weightKGF,
                initialDuration: set.duration,
                initialReps: set.reps,
                onSave: { weight, duration, reps in
                    completeLoggedSet(
                        exerciseID: target.exerciseID,
                        setID: target.setID,
                        weightKGF: weight,
                        duration: duration,
                        reps: reps
                    )
                    logSetTarget = nil
                },
                onCancel: {
                    logSetTarget = nil
                }
            )
        } else {
            Color.clear
                .onAppear { logSetTarget = nil }
        }
    }

    // MARK: - Header / rest

    private func header(at date: Date) -> some View {
        Text(elapsedLabel(at: date))
            .font(.system(.subheadline, design: .rounded, weight: .medium))
            .foregroundStyle(Color.hangMuted)
            .monospacedDigit()
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("freeWorkout.elapsed")
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private func restBar(at now: Date) -> some View {
        let remaining = log.restEndsAt.map { max(0, $0.timeIntervalSince(now)) } ?? restTimer.remaining(at: now)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionLabel(title: restTimer.isCompleted ? "Rest complete" : "Rest", tint: .restBlueDeep)
                Spacer()
                if restTimer.isActive {
                    Text(countdownLabel(remaining))
                        .font(.system(.title, design: .rounded, weight: .bold))
                        .foregroundStyle(Color.restBlueDeep)
                        .monospacedDigit()
                        .accessibilityIdentifier("freeWorkout.rest.remaining")
                } else {
                    restDismissButton
                }
            }
            if restTimer.isActive {
                HStack(spacing: 8) {
                    restAdjustmentButton("−30s", seconds: -30, at: now)
                        .accessibilityIdentifier("freeWorkout.rest.minus30")
                    restAdjustmentButton("+30s", seconds: 30, at: now)
                        .accessibilityIdentifier("freeWorkout.rest.plus30")
                    restAdjustmentButton("+1m", seconds: 60, at: now)
                        .accessibilityIdentifier("freeWorkout.rest.plus60")
                    Spacer()
                    restDismissButton
                }
                .buttonStyle(.bordered)
                .tint(.restBlueDeep)
            }
        }
        .hangCard(padding: 14)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("freeWorkout.restBar")
    }

    private var restDismissButton: some View {
        Button(action: dismissRest) {
            Text(restTimer.isCompleted ? "Dismiss" : "Skip rest")
                .frame(minHeight: 32)
        }
        .buttonStyle(.bordered)
        .tint(.restBlueDeep)
        .accessibilityIdentifier(restTimer.isCompleted ? "freeWorkout.rest.dismiss" : "freeWorkout.rest.skip")
    }

    private func restAdjustmentButton(_ title: String, seconds: TimeInterval, at now: Date) -> some View {
        Button {
            adjustRest(by: seconds, at: now)
        } label: {
            Text(title).frame(minWidth: 30, minHeight: 32)
        }
        .accessibilityLabel("\(seconds < 0 ? "Subtract" : "Add") \(Int(abs(seconds))) seconds of rest")
    }

    // MARK: - Exercises

    private var exercisesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: "Exercises")
            if log.exercises.isEmpty {
                Text("Add a hang or pull-up to start logging sets.")
                    .font(.system(.subheadline, design: .rounded, weight: .medium))
                    .foregroundStyle(Color.hangMuted)
                    .hangCard(padding: 14)
            } else {
                ForEach(Array(log.exercises.enumerated()), id: \.element.id) { index, exercise in
                    exerciseCard(exercise, at: index)
                }
            }
        }
    }

    private func exerciseCard(_ exercise: FreeExercise, at index: Int) -> some View {
        let isFocusedExercise = focusedTarget?.exerciseID == exercise.id
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(exercise.title)
                        .font(.system(.body, design: .rounded, weight: .bold))
                        .foregroundStyle(Color.hangInk)
                    Text(holdSubtitle(exercise.holdSelection))
                        .font(.system(.caption, design: .rounded, weight: .medium))
                        .foregroundStyle(Color.hangMuted)
                }
                Spacer()
                Menu {
                    if index > 0 {
                        Button("Move up") { moveExercise(exercise.id, toOffset: index - 1) }
                    }
                    if index < log.exercises.count - 1 {
                        Button("Move down") { moveExercise(exercise.id, toOffset: index + 1) }
                    }
                    Button("Delete", role: .destructive) { deleteExercise(exercise.id) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(Color.hangMuted)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Options for \(exercise.title)")
                .accessibilityIdentifier("freeWorkout.exercise.menu.\(exercise.id.uuidString)")
            }

            setHeaderRow(for: exercise)

            ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { setIndex, set in
                setRow(
                    exercise: exercise,
                    set: set,
                    number: setIndex + 1,
                    isFocused: focusedTarget?.exerciseID == exercise.id
                        && focusedTarget?.setID == set.id
                )
            }

            HStack(spacing: 10) {
                Button {
                    addSet(to: exercise.id)
                } label: {
                    Label("Add set", systemImage: "plus")
                }
                .accessibilityIdentifier("freeWorkout.addSet.\(exercise.id.uuidString)")

                if isFocusedExercise, let focused = focusedTarget, focused.exerciseID == exercise.id {
                    focusedSetActions(exercise: exercise, setID: focused.setID)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .hangCard(padding: 14)
        .overlay {
            if isFocusedExercise {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(Color.hangGreenDark.opacity(0.55), lineWidth: 2)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("freeWorkout.exercise.\(exercise.id.uuidString)")
    }

    private func setHeaderRow(for exercise: FreeExercise) -> some View {
        HStack(spacing: 8) {
            Text("#")
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 28, alignment: .leading)
            Text("kg")
                .frame(maxWidth: .infinity)
            if exercise.type == .hang {
                Text("sec")
                    .frame(maxWidth: .infinity)
            } else {
                Text("reps")
                    .frame(maxWidth: .infinity)
            }
            Text("✓")
                .frame(width: 44, alignment: .center)
        }
        .font(.system(.caption2, design: .rounded, weight: .bold))
        .foregroundStyle(Color.hangMuted)
    }

    private func setRow(
        exercise: FreeExercise,
        set: FreeSet,
        number: Int,
        isFocused: Bool
    ) -> some View {
        HStack(spacing: 8) {
            Text("\(number)")
                .font(.system(.subheadline, design: .rounded, weight: .bold))
                .foregroundStyle(isFocused ? Color.hangGreenDark : Color.hangInk)
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: 28, alignment: .leading)

            TextField(
                "kg",
                value: weightBinding(exerciseID: exercise.id, setID: set.id),
                format: .number.precision(.fractionLength(0...1))
            )
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.center)
            .font(.system(.subheadline, design: .rounded, weight: .medium))
            .padding(.vertical, 6)
            .padding(.horizontal, 4)
            .background(Color.hangBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityLabel("\(exercise.title), set \(number), weight in kilograms")
            .accessibilityIdentifier("freeWorkout.set.weight.\(set.id.uuidString)")
            .focused($focusedSetField, equals: "weight.\(set.id.uuidString)")

            if exercise.type == .hang {
                TextField(
                    "sec",
                    value: durationBinding(exerciseID: exercise.id, setID: set.id),
                    format: .number.precision(.fractionLength(0...0))
                )
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .font(.system(.subheadline, design: .rounded, weight: .medium))
                .padding(.vertical, 6)
                .padding(.horizontal, 4)
                .background(Color.hangBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityLabel("\(exercise.title), set \(number), duration in seconds")
                .accessibilityIdentifier("freeWorkout.set.duration.\(set.id.uuidString)")
                .focused($focusedSetField, equals: "duration.\(set.id.uuidString)")
            } else {
                TextField(
                    "reps",
                    value: repsBinding(exerciseID: exercise.id, setID: set.id),
                    format: .number
                )
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .font(.system(.subheadline, design: .rounded, weight: .medium))
                .padding(.vertical, 6)
                .padding(.horizontal, 4)
                .background(Color.hangBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityLabel("\(exercise.title), set \(number), repetitions")
                .accessibilityIdentifier("freeWorkout.set.reps.\(set.id.uuidString)")
                .focused($focusedSetField, equals: "reps.\(set.id.uuidString)")
            }

            Button {
                toggleSetCompletion(exerciseID: exercise.id, setID: set.id)
            } label: {
                Image(systemName: set.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(set.isCompleted ? Color.hangGreenDark : Color.hangMuted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(exercise.title), set \(number), \(set.isCompleted ? "mark incomplete" : "mark complete")")
            .accessibilityValue(set.isCompleted ? "Completed" : "Not completed")
            // Focused row keeps a stable id for UITests; others retain per-set ids.
            .accessibilityIdentifier(
                isFocused
                    ? "freeWorkout.set.complete"
                    : "freeWorkout.set.complete.\(set.id.uuidString)"
            )
        }
        .padding(.vertical, 2)
        .background(isFocused ? Color.hangGreen.opacity(0.12) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("freeWorkout.set.\(set.id.uuidString)")
    }

    @ViewBuilder
    private func focusedSetActions(exercise: FreeExercise, setID: UUID) -> some View {
        switch exercise.type {
        case .hang:
            Button("Start set") {
                ensureHangDuration(exerciseID: exercise.id, setID: setID)
                guidedHangTarget = FreeWorkoutSetTarget(exerciseID: exercise.id, setID: setID)
            }
            .buttonStyle(.borderedProminent)
            .tint(.hangGreenDark)
            .accessibilityIdentifier("freeWorkout.startSet")

            Button("Log set") {
                logSetTarget = FreeWorkoutSetTarget(exerciseID: exercise.id, setID: setID)
            }
            .accessibilityIdentifier("freeWorkout.logSet")

        case .pullUp:
            Button("Log set") {
                logSetTarget = FreeWorkoutSetTarget(exerciseID: exercise.id, setID: setID)
            }
            .accessibilityIdentifier("freeWorkout.logSet")
        }
    }

    // MARK: - Bindings

    private func weightBinding(exerciseID: UUID, setID: UUID) -> Binding<Double?> {
        Binding(
            get: { currentSet(exerciseID: exerciseID, setID: setID)?.weightKGF },
            set: { newValue in
                guard !didFinish else { return }
                guard let set = currentSet(exerciseID: exerciseID, setID: setID) else { return }
                mutate { log in
                    log.updateSet(
                        exerciseID: exerciseID,
                        setID: setID,
                        weightKGF: newValue,
                        duration: set.duration,
                        reps: set.reps,
                        tag: set.tag
                    )
                }
            }
        )
    }

    private func durationBinding(exerciseID: UUID, setID: UUID) -> Binding<Double?> {
        Binding(
            get: { currentSet(exerciseID: exerciseID, setID: setID)?.duration },
            set: { newValue in
                guard !didFinish else { return }
                guard let set = currentSet(exerciseID: exerciseID, setID: setID) else { return }
                mutate { log in
                    log.updateSet(
                        exerciseID: exerciseID,
                        setID: setID,
                        weightKGF: set.weightKGF,
                        duration: newValue,
                        reps: set.reps,
                        tag: set.tag
                    )
                }
            }
        )
    }

    private func repsBinding(exerciseID: UUID, setID: UUID) -> Binding<Int?> {
        Binding(
            get: { currentSet(exerciseID: exerciseID, setID: setID)?.reps },
            set: { newValue in
                guard !didFinish else { return }
                guard let set = currentSet(exerciseID: exerciseID, setID: setID) else { return }
                mutate { log in
                    log.updateSet(
                        exerciseID: exerciseID,
                        setID: setID,
                        weightKGF: set.weightKGF,
                        duration: set.duration,
                        reps: newValue,
                        tag: set.tag
                    )
                }
            }
        )
    }

    private func currentSet(exerciseID: UUID, setID: UUID) -> FreeSet? {
        guard let exercise = log.exercises.first(where: { $0.id == exerciseID }) else { return nil }
        return exercise.sets.first { $0.id == setID }
    }

    // MARK: - Mutations

    private func mutate(_ body: (inout FreeWorkoutLog) -> Void) {
        guard !didFinish, log.pendingFinishDate == nil else { return }
        body(&log)
        ActiveFreeWorkoutStore.save(log)
    }

    private func showValidation(_ message: String) {
        validationMessage = message
        showsValidationAlert = true
    }

    private func addExercise(type: FreeExerciseType, holdSelection: FreeWorkoutHoldSelection, hand: WorkoutSide) {
        mutate { log in
            log.addExercise(type: type, holdSelection: holdSelection, hand: hand)
        }
    }

    private func addSet(to exerciseID: UUID) {
        mutate { log in
            _ = log.addSet(toExerciseID: exerciseID)
        }
    }

    private func deleteExercise(_ id: UUID) {
        mutate { log in
            log.removeExercise(id: id)
        }
    }

    private func moveExercise(_ id: UUID, toOffset: Int) {
        mutate { log in
            log.moveExercise(id: id, toOffset: toOffset)
        }
    }

    private func toggleSetCompletion(exerciseID: UUID, setID: UUID) {
        guard let exercise = log.exercises.first(where: { $0.id == exerciseID }),
              let set = exercise.sets.first(where: { $0.id == setID }) else { return }
        if set.isCompleted {
            mutate { log in
                log.uncompleteSet(exerciseID: exerciseID, setID: setID)
            }
            return
        }
        guard let validationError = validationErrorForCompletion(exercise: exercise, set: set) else {
            completeSet(exerciseID: exerciseID, setID: setID, mode: .manual)
            return
        }
        showValidation(validationError)
    }

    private func validationErrorForCompletion(exercise: FreeExercise, set: FreeSet) -> String? {
        if let weight = set.weightKGF, (!weight.isFinite || weight < 0) {
            return "Enter a valid weight."
        }
        switch exercise.type {
        case .hang:
            guard let duration = set.duration, FreeWorkoutGuidedHangCountdown.isValidDurationInput(duration) else {
                return "Enter a valid hang duration before completing this set."
            }
            return nil
        case .pullUp:
            guard let reps = set.reps else {
                return "Enter reps before completing this pull-up set."
            }
            guard reps >= 0 else {
                return "Enter valid reps (0 or more)."
            }
            if let duration = set.duration, (!duration.isFinite || duration <= 0) {
                return "Enter a valid pull-up duration."
            }
            return nil
        }
    }

    /// Persists default hang duration when the set has none, before starting guided hang.
    private func ensureHangDuration(exerciseID: UUID, setID: UUID) {
        guard let set = currentSet(exerciseID: exerciseID, setID: setID),
              set.duration == nil
        else { return }
        mutate { log in
            log.updateSet(
                exerciseID: exerciseID,
                setID: setID,
                weightKGF: set.weightKGF,
                duration: FreeWorkoutGuidedHangCountdown.defaultDuration,
                reps: set.reps,
                tag: set.tag
            )
        }
    }

    private func completeGuidedHang(
        exerciseID: UUID,
        setID: UUID,
        plannedDuration: TimeInterval,
        elapsed: TimeInterval,
        completionDate: Date?
    ) {
        guard let set = currentSet(exerciseID: exerciseID, setID: setID) else { return }
        // Complete-early records actual hang time; natural end keeps planned duration.
        let recordedDuration = elapsed + 0.5 < plannedDuration ? elapsed : plannedDuration
        let normalized = FreeWorkoutGuidedHangCountdown.resolvedDuration(recordedDuration)
        let completedAt = completionDate ?? Date()
        mutate { log in
            log.updateSet(
                exerciseID: exerciseID,
                setID: setID,
                weightKGF: set.weightKGF,
                duration: normalized,
                reps: set.reps,
                tag: set.tag
            )
        }
        completeSet(exerciseID: exerciseID, setID: setID, mode: .guided, completedAt: completedAt)
    }

    private func completeLoggedSet(
        exerciseID: UUID,
        setID: UUID,
        weightKGF: Double?,
        duration: TimeInterval?,
        reps: Int?
    ) {
        guard let set = currentSet(exerciseID: exerciseID, setID: setID) else { return }
        mutate { log in
            log.updateSet(
                exerciseID: exerciseID,
                setID: setID,
                weightKGF: weightKGF,
                duration: duration,
                reps: reps,
                tag: set.tag
            )
        }
        completeSet(exerciseID: exerciseID, setID: setID, mode: .manual)
    }

    private func completeSet(exerciseID: UUID, setID: UUID, mode: FreeSetMode, completedAt: Date = Date()) {
        // Completing / starting the next set dismisses any active rest, then starts a new one.
        dismissRest()
        let restSeconds = log.exercises.first(where: { $0.id == exerciseID })?.restAfterSeconds
            ?? FreeExercise.defaultRestAfterSeconds
        mutate { log in
            log.completeSet(exerciseID: exerciseID, setID: setID, mode: mode, completedAt: completedAt)
        }
        startRest(duration: restSeconds, at: completedAt)
    }

    private func startRest(duration: TimeInterval, at now: Date) {
        let clamped = max(0, duration)
        guard clamped > 0 else {
            mutate { $0.restEndsAt = nil }
            restTimer.start(duration: 0, at: now)
            return
        }
        let endsAt = now.addingTimeInterval(clamped)
        mutate { $0.restEndsAt = endsAt }
        restTimer = FreeWorkoutRestTimer()
        restTimer.start(duration: clamped, at: now)
    }

    private func adjustRest(by delta: TimeInterval, at now: Date) {
        guard let restEndsAt = log.restEndsAt else { return }
        let newRemaining = max(0, restEndsAt.timeIntervalSince(now) + delta)
        if newRemaining == 0 {
            mutate { $0.restEndsAt = nil }
            restTimer = FreeWorkoutRestTimer()
            restTimer.start(duration: 0, at: now)
            return
        }
        let newEndsAt = now.addingTimeInterval(newRemaining)
        mutate { $0.restEndsAt = newEndsAt }
        restTimer = FreeWorkoutRestTimer()
        restTimer.start(duration: newRemaining, at: now)
    }

    private func dismissRest() {
        mutate { $0.restEndsAt = nil }
        restTimer.dismiss()
    }

    private func confirmFinish() {
        guard !didFinish, log.pendingFinishDate == nil else { return }
        switch FreeWorkoutFinish.validateForFinish(log) {
        case .success:
            performFinish()
        case .failure(let error):
            switch error {
            case .noCompletedSets:
                showsDiscardAlert = true
            case .invalidCompletedSets:
                showValidation(error.localizedDescription ?? "Fix invalid set values before finishing.")
            }
        }
    }

    private func discardAndDismiss() {
        guard !didFinish, log.pendingFinishDate == nil else { return }
        didFinish = true
        FreeWorkoutFinish.discardActive()
        dismissAfterFinish()
    }

    private func performFinish() {
        guard !didFinish else { return }
        // Validate against the actual board before persistToHistory clears active log.
        guard let resolved = Self.resolvedBoard(for: log.boardID, selectedBoard: store.selectedBoard) else {
            showValidation("The board saved for this workout is missing. Choose a matching board before finishing.")
            return
        }

        switch FreeWorkoutFinish.validateForFinish(log) {
        case .success:
            break
        case .failure(let error):
            switch error {
            case .noCompletedSets:
                showsDiscardAlert = true
            case .invalidCompletedSets:
                showValidation(error.localizedDescription ?? "Fix invalid set values before finishing.")
            }
            return
        }

        let finishDate = log.pendingFinishDate ?? Date()
        guard let pending = log.pendingFinishSnapshot(boardID: resolved.id, finishDate: finishDate) else {
            showsDiscardAlert = true
            return
        }
        let finished = pending.finishedLog()

        // Validate contacts only for completed work saved by finishedLogForSave.
        guard Self.boardContainsRequiredContacts(for: finished, on: resolved) else {
            showValidation("The selected board is missing holds used by this workout. Choose a board with those holds before finishing.")
            return
        }

        let health = FreeWorkoutFinish.healthRecordingInput(from: finished, endDate: finishDate)
        do {
            _ = try WorkoutActivityRecorder().metadata(
                for: health.plan,
                on: resolved,
                sessionSteps: health.sessionSteps,
                stepMeasurements: health.session.steps
            )
        } catch {
            showValidation("This workout can't be saved with the selected board. \(error.localizedDescription)")
            return
        }

        guard ActiveFreeWorkoutStore.savePendingFinishSnapshot(pending) else {
            showValidation("Couldn't preserve this workout for saving. Please try again.")
            return
        }
        log = pending

        didFinish = true
        store.markSessionComplete(
            health.plan,
            board: resolved,
            stopwatchDurations: [:],
            startDate: health.startDate,
            endDate: health.endDate,
            sessionSteps: health.sessionSteps,
            session: health.session,
            onLocalSave: { didPersist in
                guard didPersist else {
                    DispatchQueue.main.async {
                        self.didFinish = false
                        self.showValidation("Couldn't save this workout. Please try again.")
                    }
                    return
                }
                DispatchQueue.main.async {
                    // Persist custom history only after local session save succeeds.
                    guard FreeWorkoutFinish.persistFinishedToHistory(finished) != nil else {
                        self.didFinish = false
                        self.showValidation("Couldn't save this workout. Please try again.")
                        return
                    }
                    self.finishedForTemplate = finished
                    self.log = finished
                    self.templateName = ""
                    self.showsTemplatePrompt = true
                }
            }
        )
    }

    static func boardContainsRequiredContacts(for log: FreeWorkoutLog, on board: BoardRevision) -> Bool {
        let available = Set(board.contacts.map(\.id))
        for exercise in log.exercises {
            guard case let .exact(contact) = exercise.holdSelection else { continue }
            if !available.contains(contact.contactID) {
                return false
            }
        }
        return true
    }

    private func saveTemplateAndDismiss() {
        if let finished = finishedForTemplate {
            _ = FreeWorkoutFinish.saveTemplate(name: templateName, finished: finished)
        }
        dismissAfterFinish()
    }

    private func dismissAfterFinish() {
        finishedForTemplate = nil
        if let onFinished {
            onFinished()
        } else {
            dismiss()
        }
    }

    // MARK: - Labels / highlight

    private func elapsedLabel(at date: Date) -> String {
        let elapsed = max(0, date.timeIntervalSince(log.startedAt))
        let totalSeconds = Int(exactly: elapsed.rounded(.down)) ?? 0
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "Elapsed %d:%02d", minutes, seconds)
    }

    private func countdownLabel(_ remaining: TimeInterval) -> String {
        let safe = remaining.isFinite ? max(0, remaining) : 0
        let totalSeconds = Int(min(safe, 86_400).rounded(.up))
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%d:%02d", minutes, seconds)
    }

    private func holdSubtitle(_ selection: FreeWorkoutHoldSelection) -> String {
        switch selection {
        case .generic(let kind):
            return kind.label
        case .exact(let exact):
            if let contact = board.contacts.first(where: { $0.id == exact.contactID }) {
                return contact.name
            }
            return exact.kind?.label ?? "Hold"
        }
    }

    /// Resolves hold highlight via the same ContactResolver path as timeline sessions,
    /// driven by the focused exercise’s hold — not WorkoutTimeline.
    static func contactIDs(for selection: FreeWorkoutHoldSelection, hand: WorkoutSide, on board: BoardRevision) -> Set<String> {
        let requirements: [ContactRequirement]
        switch selection {
        case .generic(let kind):
            requirements = [.kind(kind)]
        case .exact(let exact):
            requirements = [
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
        let handUse: WorkoutHandUse = hand == .both ? .double : .single
        let step = WorkoutStep(
            id: "free-log-highlight",
            number: 1,
            title: "",
            instruction: "",
            accessory: "",
            duration: 1,
            phase: .hang,
            segments: [
                WorkoutSegment(
                    kind: .work,
                    target: .fromLegacyTargets(requirements),
                    timing: .fixed,
                    duration: 1
                )
            ],
            handUse: handUse,
            side: hand,
            action: .hang
        )
        return Set(WorkoutHighlightResolver.contactIDs(for: step, on: board))
    }
}
