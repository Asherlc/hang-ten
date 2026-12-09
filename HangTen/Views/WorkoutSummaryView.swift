import SwiftUI

enum WorkoutSummaryMode: Equatable {
    case pending
    case history

    var isReadOnly: Bool {
        self == .history
    }
}

enum WorkoutSummaryFormatting {
    static func initialWeightText(
        for initialWeight: WorkoutInitialWeightConfiguration,
        unit: WorkoutLoadAdjustmentDisplayUnit
    ) -> String? {
        switch initialWeight.source {
        case .untracked:
            return nil
        case .sensor:
            return "Supported scale"
        case .manual:
            let weightKGF = initialWeight.manualWeightKGF ?? 0
            let displayedValue = unit.value(fromKilogramsForce: weightKGF)
            let value = String(format: "%.1f %@", displayedValue, unit.label)
            return initialWeight.manualWeightIncludesBodyweight
                ? "Manual weight: +\(value) plus bodyweight"
                : "Manual weight: \(value) standalone"
        }
    }

    static func stepRowTitle(for session: WorkoutSessionRecord, at index: Int) -> String {
        session.stepTitle(at: index)
    }

    static func granularSampleCountText(
        for measurements: [MotherboardMeasurement],
        profile: ForceSensorProfile = .motherboard,
        wasTruncated: Bool = false
    ) -> String? {
        guard !measurements.isEmpty else { return nil }
        let label = measurements.count == 1 ? "sample" : "samples"
        let cappedMessage = wasTruncated ? " (capture capped; some samples may be missing)" : ""
        return "\(measurements.count) granular \(profile.label) \(label)\(cappedMessage)"
    }

    static func bodyweightBaselineText(
        for bodyweightKGF: Double?,
        unit: MotherboardForceUnit
    ) -> String? {
        guard let bodyweightKGF,
              bodyweightKGF.isFinite,
              bodyweightKGF > 0 else {
            return nil
        }

        let displayedValue = unit.value(fromKilogramsForce: bodyweightKGF)
        guard displayedValue.isFinite, displayedValue >= 0 else { return nil }
        return "Captured baseline: \(String(format: "%.1f %@", displayedValue, unit.label))"
    }

    static func loadAdjustmentText(
        for loadAdjustmentKGF: Double,
        unit: WorkoutLoadAdjustmentDisplayUnit
    ) -> String? {
        guard loadAdjustmentKGF.isFinite, loadAdjustmentKGF != 0 else { return nil }
        let displayedValue = unit.value(fromKilogramsForce: abs(loadAdjustmentKGF))
        guard displayedValue.isFinite else { return nil }

        if loadAdjustmentKGF > 0 {
            return "Added weight: +\(String(format: "%.1f %@", displayedValue, unit.label))"
        }
        return "Pulley assistance: -\(String(format: "%.1f %@", displayedValue, unit.label))"
    }

    static func semanticText(
        for step: WorkoutStepMeasurement,
        unit: MotherboardForceUnit
    ) -> String {
        guard !step.isRest else { return "Rest" }
        if step.isGeneralActivity { return "General activity" }
        let side: String
        switch step.side {
        case .left: side = "Left hand"
        case .right: side = "Right hand"
        case .both: side = "Both hands"
        }
        switch step.action {
        case .hang:
            return "Hang • \(side)"
        case .isometricPull:
            return "Isometric pull • \(side)"
        case .loadedLift:
            let completed = step.completedRepetitions ?? 0
            let prescribed = step.repetitions ?? 0
            let load = step.externalLoadKGF.map {
                " • \(WorkoutStepFormatting.externalLoadText($0, unit: unit))"
            } ?? ""
            return "Loaded lift • \(side) • \(completed) of \(prescribed) lifts complete\(load)"
        }
    }
}

struct WorkoutSummaryView: View {
    let session: WorkoutSessionRecord
    let unit: MotherboardForceUnit
    let loadAdjustmentUnit: WorkoutLoadAdjustmentDisplayUnit
    let onSave: () -> Void
    let onDiscard: () -> Void
    let mode: WorkoutSummaryMode
    @State private var showsDiscardConfirmation = false

    init(
        session: WorkoutSessionRecord,
        unit: MotherboardForceUnit,
        loadAdjustmentUnit: WorkoutLoadAdjustmentDisplayUnit,
        onSave: @escaping () -> Void,
        onDiscard: @escaping () -> Void
    ) {
        self.session = session
        self.unit = unit
        self.loadAdjustmentUnit = loadAdjustmentUnit
        self.onSave = onSave
        self.onDiscard = onDiscard
        mode = .pending
    }

    var body: some View {
        NavigationStack {
            WorkoutSummaryContent(
                session: session,
                unit: unit,
                loadAdjustmentUnit: loadAdjustmentUnit,
                showsSaveGuidance: true
            )
            .navigationTitle("Summary")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !mode.isReadOnly {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Discard", role: .destructive) {
                            showsDiscardConfirmation = true
                        }
                        .tint(Color.holdActiveDeep)
                        .accessibilityIdentifier("workout.summary.discard")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save session", action: onSave)
                            .buttonStyle(.borderedProminent)
                            .tint(.hangGreenDark)
                            .foregroundStyle(.white)
                            .accessibilityIdentifier("workout.summary.save")
                    }
                }
            }
            .alert("Discard this session?", isPresented: $showsDiscardConfirmation) {
                Button("Discard session", role: .destructive, action: onDiscard)
                    .accessibilityIdentifier("workout.summary.discardConfirm")
                Button("Keep reviewing", role: .cancel) {}
            } message: {
                Text("This session will not be saved to history or Apple Health.")
            }
        }
        .interactiveDismissDisabled(!mode.isReadOnly)
        .preferredColorScheme(.light)
    }
}

struct HistoryView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var settings: MotherboardSettingsStore
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            WorkoutSessionHistoryView(
                sessions: store.sessionHistory,
                unit: settings.forceUnit,
                loadAdjustmentUnit: settings.loadAdjustmentUnit,
                persistenceError: store.sessionPersistenceError
            )
        }
        .onAppear {
            store.refreshHealthAuthorization()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                store.refreshHealthAuthorization()
            }
        }
    }
}

struct WorkoutSessionHistoryView: View {
    let sessions: [WorkoutSessionRecord]
    let unit: MotherboardForceUnit
    let loadAdjustmentUnit: WorkoutLoadAdjustmentDisplayUnit
    var persistenceError: String? = nil

    var body: some View {
        List {
            if let persistenceError {
                Label(persistenceError, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(.footnote, design: .rounded, weight: .semibold))
                    .foregroundStyle(Color.holdActiveDeep)
            }

            if sessions.isEmpty {
                ContentUnavailableView(
                    "No saved sessions",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Save a completed workout to review it here.")
                )
                .listRowBackground(Color.hangCream)
            } else {
                ForEach(sessions) { session in
                    NavigationLink {
                        WorkoutSummaryContent(
                            session: session,
                            unit: unit,
                            loadAdjustmentUnit: loadAdjustmentUnit
                        )
                        .navigationTitle("Session summary")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbarBackground(Color.hangBackground, for: .navigationBar)
                        .toolbarBackground(.visible, for: .navigationBar)
                        .toolbarColorScheme(.light, for: .navigationBar)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(session.planTitle)
                                .font(.system(.subheadline, design: .rounded, weight: .bold))
                                .foregroundStyle(Color.hangInk)
                            Text(session.recordedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.system(.caption, design: .rounded, weight: .medium))
                                .foregroundStyle(Color.hangMuted)
                            if session.initialWeight.source != .untracked {
                                Text(session.initialWeight.source.label)
                                    .font(.system(.caption, design: .rounded, weight: .medium))
                                    .foregroundStyle(Color.hangMuted)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                    .listRowBackground(Color.hangCream)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.hangBackground)
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct WorkoutSummaryContent: View {
    let session: WorkoutSessionRecord
    let unit: MotherboardForceUnit
    let loadAdjustmentUnit: WorkoutLoadAdjustmentDisplayUnit
    var showsSaveGuidance = false

    var body: some View {
        List {
            VStack(alignment: .leading, spacing: 4) {
                Text(session.planTitle)
                    .font(.system(.title, design: .rounded, weight: .bold))
                    .foregroundStyle(Color.hangInk)
                    .accessibilityAddTraits(.isHeader)
                Text(session.recordedAt.formatted(date: .long, time: .shortened))
                    .font(.system(.footnote, design: .rounded, weight: .medium))
                    .foregroundStyle(Color.hangMuted)
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            if let edgeDepthMM = session.edgeDepthMM, edgeDepthMM.isFinite, edgeDepthMM > 0 {
                Section("Edge depth") {
                    Text(FreeformWorkout.depthText(edgeDepthMM))
                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                        .foregroundStyle(Color.hangInk)
                        .accessibilityIdentifier("summary.edgeDepth")
                        .listRowBackground(Color.hangCream)
                }
            }

            Section(session.initialWeight.source == .sensor ? "Measured load" : "Workout steps") {
                ForEach(Array(session.steps.enumerated()), id: \.element.stepID) { index, step in
                    stepRow(
                        step,
                        title: WorkoutSummaryFormatting.stepRowTitle(for: session, at: index),
                        showsMeasuredLoad: session.initialWeight.source == .sensor,
                        isFreeformSession: session.planID == FreeformWorkout.planID
                    )
                    .listRowBackground(Color.hangCream)
                }
            }

            if session.initialWeight.source == .sensor {
                Section("Scale") {
                    Text(session.forceSensorProfile.label)
                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                        .foregroundStyle(Color.hangInk)
                        .listRowBackground(Color.hangCream)
                }
            }

            if let initialWeightText = WorkoutSummaryFormatting.initialWeightText(
                for: session.initialWeight,
                unit: loadAdjustmentUnit
            ) {
                Section("Initial weight") {
                    Text(initialWeightText)
                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                        .foregroundStyle(Color.hangInk)
                        .listRowBackground(Color.hangCream)
                }
            }

            if let loadAdjustmentText = WorkoutSummaryFormatting.loadAdjustmentText(
                for: session.loadAdjustmentKGF,
                unit: loadAdjustmentUnit
            ) {
                Section("Load adjustment") {
                    Text(loadAdjustmentText)
                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                        .foregroundStyle(Color.hangInk)
                        .listRowBackground(Color.hangCream)
                }
            }

            if session.initialWeight.source == .sensor,
               let bodyweightBaselineText = WorkoutSummaryFormatting.bodyweightBaselineText(
                for: session.bodyweightKGF,
                unit: unit
            ) {
                Section("Bodyweight baseline") {
                    Text(bodyweightBaselineText)
                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                        .foregroundStyle(Color.hangInk)
                        .listRowBackground(Color.hangCream)
                }
            }

            if session.initialWeight.source == .sensor,
               let granularSampleCountText = WorkoutSummaryFormatting.granularSampleCountText(
                for: session.motherboardMeasurements,
                profile: session.forceSensorProfile,
                wasTruncated: session.motherboardMeasurementsTruncated
            ) {
                Section("Granular scale data") {
                    Text(granularSampleCountText)
                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                        .foregroundStyle(Color.hangInk)
                        .listRowBackground(Color.hangCream)
                }
            }

            if showsSaveGuidance {
                Text("Saving adds this session to history and Apple Health, if connected.")
                    .font(.system(.caption, design: .rounded))
                    .foregroundStyle(Color.hangMuted)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(12)
        .contentMargins(.top, 12, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .background(Color.hangBackground)
        .environment(\.colorScheme, .light)
    }

    @ViewBuilder
    private func stepRow(
        _ step: WorkoutStepMeasurement,
        title: String,
        showsMeasuredLoad: Bool,
        isFreeformSession: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                    .foregroundStyle(Color.hangInk)
                Spacer()
                if showsMeasuredLoad {
                    Text(statusText(for: step.status))
                        .font(.system(.caption2, design: .rounded, weight: .bold))
                        .foregroundStyle(statusTint(for: step.status))
                }
            }

            HStack {
                if !isFreeformSession {
                    summaryValue(title: "Planned", value: step.plannedActiveDuration == 0 ? "Unspecified" : step.plannedActiveDuration.durationText)
                }
                if let cycle = step.cycleDuration {
                    Spacer()
                    summaryValue(title: "Cycle", value: cycle.durationText)
                }
                if showsMeasuredLoad {
                    Spacer()
                    summaryValue(title: "Loaded", value: step.actualLoadedDuration.durationText)
                    Spacer()
                    summaryValue(title: "Peak", value: peakText(for: step))
                }
            }

            // Only Freeform's scale-only efforts have no side, grip or
            // prescription. Other plans keep their existing semantic text even
            // when a step is flagged as general activity.
            let semanticText = WorkoutSummaryFormatting.semanticText(for: step, unit: unit)
            if !isFreeformSession,
               semanticText.caseInsensitiveCompare(title) != .orderedSame {
                Text(semanticText)
                    .font(.system(.caption, design: .rounded, weight: .bold))
                    .foregroundStyle(Color.hangMuted)
            }
            ForEach(step.repResults) { result in
                Text("\(result.target.title): \(result.completed) reps" +
                    (result.target.targetLabel.map { " · target \($0)" } ?? ""))
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    .foregroundStyle(Color.hangInk)
                    .accessibilityIdentifier("summary.actualReps.\(result.id)")
            }

            if step.intervals.count > 1 {
                Text("\(step.intervals.count) intervals: \(step.intervals.map { $0.duration.durationText }.joined(separator: ", "))")
                    .font(.system(.caption, design: .rounded, weight: .medium))
                    .foregroundStyle(Color.hangMuted)
            }
        }
        .padding(.vertical, 4)
    }

    private func summaryValue(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(.system(.caption2, design: .rounded, weight: .bold))
                .foregroundStyle(Color.hangMuted)
            Text(value)
                .font(.system(.footnote, design: .rounded, weight: .semibold))
                .foregroundStyle(Color.hangInk)
        }
    }

    private func peakText(for step: WorkoutStepMeasurement) -> String {
        guard let peakLoadKGF = step.peakLoadKGF else { return "Not measured" }
        return String(format: "%.1f %@", unit.value(fromKilogramsForce: peakLoadKGF), unit.label)
    }

    private func statusText(for status: WorkoutStepMeasurement.Status) -> String {
        switch status {
        case .measured: "Measured"
        case .unmeasured: "Not measured"
        case .interrupted: "Interrupted"
        }
    }

    private func statusTint(for status: WorkoutStepMeasurement.Status) -> Color {
        switch status {
        case .measured: .hangGreenDark
        case .unmeasured: .hangMuted
        case .interrupted: .holdActiveDeep
        }
    }
}

private extension TimeInterval {
    var durationText: String {
        "\(formatted(.number.precision(.fractionLength(0...1))))s"
    }
}
