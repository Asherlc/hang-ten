import SwiftUI

/// Entry for free-workout log mode: resume/discard an active log, or start Empty / Last / Template.
struct FreeWorkoutStartSheet: View {
    @EnvironmentObject private var store: AppStore
    @Binding var isPresented: Bool

    @State private var activeLog: FreeWorkoutLog?
    @State private var latest: FreeWorkoutLog?
    @State private var templates: [FreeWorkoutTemplate] = []
    @State private var path: [FreeWorkoutStartRoute] = []
    @State private var showsPendingDiscardConfirmation = false

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if activeLog != nil {
                    resumeContent
                } else {
                    startChoicesContent
                }
            }
            .background(Color.hangBackground)
            .confirmationDialog("Discard the saved workout snapshot?", isPresented: $showsPendingDiscardConfirmation, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { discardActive() }
                Button("Keep workout", role: .cancel) {}
            } message: {
                Text("This completed snapshot is waiting to be saved.")
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { isPresented = false }
                }
            }
            .navigationTitle("Custom Workout")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: FreeWorkoutStartRoute.self) { route in
                switch route {
                case .session:
                    FreeWorkoutLogSessionView(
                        onFinished: { isPresented = false },
                        onClose: {
                            path.removeAll()
                            activeLog = ActiveFreeWorkoutStore.load()
                        }
                    )
                }
            }
            .onAppear(perform: prepare)
        }
        .accessibilityIdentifier("freeWorkout.start")
    }

    private var resumeContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(title: "In progress")
                Text("You have a custom workout in progress.")
                    .font(.system(.callout, design: .rounded, weight: .bold))
                    .foregroundStyle(Color.hangInk)
                if let activeLog {
                    Text(resumeSubtitle(for: activeLog))
                        .font(.system(.footnote, design: .rounded, weight: .medium))
                        .foregroundStyle(Color.hangMuted)
                }
            }

            VStack(spacing: 12) {
                Button {
                    path = [.session]
                } label: {
                    Label(activeLog?.pendingFinishDate == nil ? "Resume" : "Resume · Save pending", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.hangGreenDark)
                .controlSize(.large)
                .accessibilityIdentifier("freeWorkout.resume")

                Button(role: .destructive) {
                    if activeLog?.pendingFinishDate != nil { showsPendingDiscardConfirmation = true } else { discardActive() }
                } label: {
                    Label("Discard", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .accessibilityIdentifier("freeWorkout.discard")
            }

            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var startChoicesContent: some View {
        List {
            Section {
                Button {
                    startEmpty()
                } label: {
                    Label("Empty workout", systemImage: "plus.circle")
                }
                .accessibilityIdentifier("freeWorkout.empty")

                Button {
                    startFromLatest()
                } label: {
                    Label("Last workout", systemImage: "clock.arrow.circlepath")
                }
                .disabled(latest == nil)
                .accessibilityIdentifier("freeWorkout.last")
            } header: {
                Text("Start")
            } footer: {
                if latest == nil {
                    Text("Your last completed custom workout will appear here.")
                }
            }

            if !templates.isEmpty {
                Section("Templates") {
                    ForEach(templates) { template in
                        Button {
                            startFromTemplate(template)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(template.name)
                                    .font(.system(.callout, design: .rounded, weight: .semibold))
                                    .foregroundStyle(Color.hangInk)
                                Text(templateSubtitle(template))
                                    .font(.system(.footnote, design: .rounded, weight: .medium))
                                    .foregroundStyle(Color.hangMuted)
                            }
                        }
                        .accessibilityIdentifier("freeWorkout.template.\(template.id.uuidString)")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    private func prepare() {
        FreeWorkoutDraftMigration.runIfNeeded()
        refresh()
    }

    private func refresh() {
        activeLog = ActiveFreeWorkoutStore.load()
        latest = FreeWorkoutHistoryStore.latest()
        templates = FreeWorkoutTemplateStore.load()
    }

    private func discardActive() {
        ActiveFreeWorkoutStore.clear()
        activeLog = nil
        path.removeAll()
        refresh()
    }

    private func startEmpty() {
        let log = FreeWorkoutLog(boardID: store.selectedBoard.id)
        ActiveFreeWorkoutStore.save(log)
        activeLog = log
        path = [.session]
    }

    private func startFromLatest() {
        guard let latest else { return }
        let log = Self.resolvedClone(from: latest, selectedBoardID: store.selectedBoard.id)
        ActiveFreeWorkoutStore.save(log)
        activeLog = log
        path = [.session]
    }

    private func startFromTemplate(_ template: FreeWorkoutTemplate) {
        let log = Self.resolvedClone(from: template.log, selectedBoardID: store.selectedBoard.id)
        ActiveFreeWorkoutStore.save(log)
        activeLog = log
        path = [.session]
    }

    static func resolvedClone(from source: FreeWorkoutLog, selectedBoardID: String) -> FreeWorkoutLog {
        var log = source.uncheckedClone()
        let sourceBoardID = source.boardID
        let hasExactHolds = source.exercises.contains { exercise in
            if case .exact = exercise.holdSelection { return true }
            return false
        }

        // Exact holds are board-specific. Keep the original board (or the
        // selected board when the source had none) so resume/start resolves
        // them strictly; never invent a generic/jug fallback.
        if hasExactHolds {
            log.boardID = sourceBoardID ?? selectedBoardID
            return log
        }

        // Generic-only clones are pinned to the currently selected board.
        log.boardID = selectedBoardID
        return log
    }

    private func resumeSubtitle(for log: FreeWorkoutLog) -> String {
        let exerciseCount = log.exercises.count
        let completedSets = log.exercises.reduce(0) { partial, exercise in
            partial + exercise.sets.filter(\.isCompleted).count
        }
        let exerciseWord = exerciseCount == 1 ? "exercise" : "exercises"
        let setWord = completedSets == 1 ? "set" : "sets"
        return "\(exerciseCount) \(exerciseWord) · \(completedSets) completed \(setWord)"
    }

    private func templateSubtitle(_ template: FreeWorkoutTemplate) -> String {
        let count = template.log.exercises.count
        return count == 1 ? "1 exercise" : "\(count) exercises"
    }
}

private enum FreeWorkoutStartRoute: Hashable {
    case session
}
