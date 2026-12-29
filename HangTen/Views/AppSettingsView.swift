import SwiftUI
import UIKit

private struct SettingsSegmentedControl<Choice: Equatable>: UIViewRepresentable {
    let choices: [Choice]
    @Binding var selection: Choice
    let label: KeyPath<Choice, String>
    let accessibilityIdentifier: String
    let accessibilityLabel: String

    func makeUIView(context: Context) -> UISegmentedControl {
        let control = UISegmentedControl(items: choices.map { $0[keyPath: label] })
        control.selectedSegmentTintColor = UIColor(Color.hangGreenDark)
        control.setTitleTextAttributes([.foregroundColor: UIColor.white], for: .selected)
        control.setTitleTextAttributes([.foregroundColor: UIColor(Color.hangInk)], for: .normal)
        control.accessibilityIdentifier = accessibilityIdentifier
        control.accessibilityLabel = self.accessibilityLabel
        control.addAction(
            UIAction { [choices, selection = $selection] action in
                guard let control = action.sender as? UISegmentedControl,
                      choices.indices.contains(control.selectedSegmentIndex) else { return }
                selection.wrappedValue = choices[control.selectedSegmentIndex]
            },
            for: .valueChanged
        )
        return control
    }

    func updateUIView(_ uiView: UISegmentedControl, context: Context) {
        uiView.selectedSegmentIndex = choices.firstIndex(of: selection) ?? UISegmentedControl.noSegment
    }
}

struct AppSettingsView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var motherboardBluetoothService: MotherboardBluetoothService
    @EnvironmentObject private var motherboardSettingsStore: MotherboardSettingsStore
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var stravaService: StravaService
    @AppStorage(WorkoutCountdownSound.storageKey) private var countdownSound = WorkoutCountdownSound.voice

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 21) {
                VStack(alignment: .leading, spacing: 12) {
                    MotherboardCard(
                        service: motherboardBluetoothService,
                        settings: motherboardSettingsStore
                    )
                    sensorSettingsLink
                }

                VStack(alignment: .leading, spacing: 12) {
                    SectionLabel(title: "Workout audio")
                    workoutAudioCard
                }

                VStack(alignment: .leading, spacing: 12) {
                    SectionLabel(title: "Units")
                    unitsCard
                }

                healthCard

                if stravaService.isConfigured {
                    StravaCard(service: stravaService)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 30)
        }
        .background(Color.hangBackground)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            store.refreshHealthAuthorization()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                store.refreshHealthAuthorization()
            }
        }
    }

    private var sensorSettingsLink: some View {
        NavigationLink {
            MotherboardSettingsView(
                service: motherboardBluetoothService,
                settings: motherboardSettingsStore
            )
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Color.hangGreenDark)
                    .frame(width: 34, height: 34)
                    .background(
                        Color.hangGreen.opacity(0.22),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                Text("Sensor settings")
                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                    .foregroundStyle(Color.hangInk)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.hangMuted)
            }
        }
        .buttonStyle(.plain)
        .hangCard()
        .accessibilityIdentifier("settings.sensor")
    }

    private var unitsCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Weight unit")
                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                    .foregroundStyle(Color.hangInk)
                SettingsSegmentedControl(
                    choices: WorkoutLoadAdjustmentDisplayUnit.allCases,
                    selection: $motherboardSettingsStore.loadAdjustmentUnit,
                    label: \.label,
                    accessibilityIdentifier: "settings.loadAdjustmentUnit",
                    accessibilityLabel: "Weight unit"
                )
                .frame(maxWidth: .infinity)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Force unit")
                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                    .foregroundStyle(Color.hangInk)
                SettingsSegmentedControl(
                    choices: MotherboardForceUnit.allCases,
                    selection: $motherboardSettingsStore.forceUnit,
                    label: \.label,
                    accessibilityIdentifier: "settings.forceUnit",
                    accessibilityLabel: "Force unit"
                )
                .frame(maxWidth: .infinity)
            }
        }
        .hangCard()
    }

    private var workoutAudioCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Countdown sound")
                .font(.system(.subheadline, design: .rounded, weight: .bold))
                .foregroundStyle(Color.hangInk)
            SettingsSegmentedControl(
                choices: WorkoutCountdownSound.allCases,
                selection: $countdownSound,
                label: \.label,
                accessibilityIdentifier: "settings.countdownSound",
                accessibilityLabel: "Countdown sound"
            )
            .frame(maxWidth: .infinity)
            Text("Other workout cues still use voice.")
                .font(.system(.footnote, design: .rounded, weight: .medium))
                .foregroundStyle(Color.hangMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .hangCard()
    }

    private var healthCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "heart.text.square.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Color.holdActiveDeep)
                    .frame(width: 34, height: 34)
                    .background(
                        Color.holdActive.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 5) {
                    CardStatusHeading(
                        title: "Apple Health",
                        status: store.healthAuthorizationState.statusLabel,
                        tint: healthStatusTint
                    )

                    Text(store.healthAuthorizationState.detail)
                        .font(.system(.footnote, design: .rounded, weight: .medium))
                        .foregroundStyle(Color.hangMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let healthAuthorizationError = store.healthAuthorizationError {
                Text(healthAuthorizationError)
                    .font(.system(.caption, design: .rounded, weight: .semibold))
                    .foregroundStyle(Color.holdActiveDeep)
            }

            Text(historySourceMessage)
                .font(.system(.footnote, design: .rounded, weight: .medium))
                .foregroundStyle(Color.hangMuted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("health.historySource")

            if let healthAction {
                Button(
                    action: { handleHealthAuthorization(healthAction) },
                    label: {
                        HStack {
                            Image(systemName: healthAction == .settings ? "gear" : "heart.fill")
                            Text(healthAction == .settings ? "Open app settings" : "Connect Apple Health")
                            Spacer()
                            Image(systemName: "arrow.right")
                        }
                        .font(.system(.subheadline, design: .rounded, weight: .bold))
                        .foregroundStyle(Color.hangInk)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(
                            Color.hangCream,
                            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                        )
                    }
                )
                .buttonStyle(.plain)
                .accessibilityIdentifier(
                    healthAction == .connect ? "health.connect" : "health.settings"
                )
            }
        }
        .padding(16)
        .background(
            Color.holdActive.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
    }

    private var healthStatusTint: Color {
        switch store.healthAuthorizationState {
        case .authorized:
            .hangGreenDark
        case .denied:
            .holdActiveDeep
        case .notDetermined, .unavailable:
            .hangMuted
        }
    }

    private func handleHealthAuthorization(_ healthAction: HealthAction) {
        if healthAction == .settings,
           let settingsURL = URL(string: UIApplication.openSettingsURLString) {
            openURL(settingsURL)
        } else {
            store.requestHealthAuthorization()
        }
    }

    private var historySourceMessage: String {
        switch store.workoutHistory.source {
        case .healthKit:
            "History synced from Apple Health."
        case .localFallback:
            "History stored on this device until Apple Health is connected."
        case .syncing:
            "Syncing Hang Ten history with Apple Health…"
        case .unavailable:
            "Apple Health history is unavailable; completed sessions stay on this device."
        }
    }

    private var healthAction: HealthAction? {
        guard store.healthAuthorizationState != .unavailable else { return nil }
        if store.healthAuthorizationState == .denied {
            return .settings
        }
        if store.shouldShowConnectAppleHealth {
            return .connect
        }
        if store.workoutHistory.source == .localFallback {
            return .settings
        }
        return nil
    }

    private enum HealthAction {
        case connect
        case settings
    }
}

private struct StravaCard: View {
    @ObservedObject var service: StravaService

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "figure.run")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Color.hangGreenDark)
                    .frame(width: 34, height: 34)
                    .background(
                        Color.hangGreen.opacity(0.22),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 5) {
                    CardStatusHeading(
                        title: "Strava",
                        status: service.connectionState.label,
                        tint: stravaStatusTint
                    )

                    if let message = service.statusMessage {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(Color.hangMuted)
                    }

                    Text("Automatically post new workouts with their title, start time and duration. Your Strava privacy settings control who can see them.")
                        .font(.system(.footnote, design: .rounded, weight: .medium))
                        .foregroundStyle(Color.hangMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !service.isSyncing && service.hasUncertainUpload {
                Text("A recent upload may already exist on Strava. Check Strava before retrying, or discard pending uploads.")
                    .font(.system(.caption, design: .rounded, weight: .semibold))
                    .foregroundStyle(Color.holdActiveDeep)
            }

            if service.isConnected {
                if !service.isSyncing && service.hasPendingUploads {
                    Button {
                        Task { await service.retryPendingUploads() }
                    } label: {
                        actionLabel("Retry pending uploads", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings.strava.retry")

                    Button {
                        service.discardPendingUploads()
                    } label: {
                        actionLabel("Discard pending uploads", systemImage: "trash")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings.strava.discard")
                }

                Button(role: .destructive) {
                    Task { await service.disconnect() }
                } label: {
                    actionLabel("Disconnect Strava", systemImage: "xmark.circle")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.strava.disconnect")
            } else {
                Button {
                    Task { await service.connect() }
                } label: {
                    actionLabel("Connect with Strava", systemImage: "link")
                }
                .buttonStyle(.plain)
                .disabled(service.connectionState == .connecting)
                .accessibilityIdentifier("settings.strava.connect")
            }
        }
        .hangCard()
    }

    private var stravaStatusTint: Color {
        switch service.connectionState {
        case .connected: .hangGreenDark
        case .error, .needsReconnect: .holdActiveDeep
        case .notConnected, .connecting: .hangMuted
        }
    }

    private func actionLabel(_ title: String, systemImage: String) -> some View {
        HStack {
            Image(systemName: systemImage)
            Text(title)
            Spacer()
            Image(systemName: "arrow.right")
        }
        .font(.system(.subheadline, design: .rounded, weight: .bold))
        .foregroundStyle(Color.hangInk)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            Color.hangCream,
            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
        )
    }
}
