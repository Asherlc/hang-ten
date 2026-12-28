import SwiftUI
import UIKit

struct MotherboardWorkoutPreparationHandoff {
    private(set) var didAccept = false

    mutating func accept() -> Bool {
        guard !didAccept else { return false }
        didAccept = true
        return true
    }
}

@MainActor
protocol RootViewBackgroundTaskApplication: AnyObject {
	func beginBackgroundTask(withName taskName: String?, expirationHandler handler: (@MainActor @Sendable () -> Void)?) -> UIBackgroundTaskIdentifier
	func endBackgroundTask(_ identifier: UIBackgroundTaskIdentifier)
}

extension UIApplication: RootViewBackgroundTaskApplication {}

@MainActor
final class RootViewSessionPersistenceCoordinator {
	private let application: RootViewBackgroundTaskApplication
	private var backgroundTaskIdentifier = UIBackgroundTaskIdentifier.invalid

	init(application: RootViewBackgroundTaskApplication) {
		self.application = application
	}

	func flush(store: AppStore) {
		backgroundTaskIdentifier = application.beginBackgroundTask(
			withName: "Persist workout sessions",
			expirationHandler: { [weak self] in
				self?.finish()
			}
		)
		store.flushSessionPersistence { [self] in
			finish()
		}
	}

	private func finish() {
		guard backgroundTaskIdentifier != .invalid else { return }
		let identifier = backgroundTaskIdentifier
		backgroundTaskIdentifier = .invalid
		application.endBackgroundTask(identifier)
	}
}

@MainActor
private enum WorkoutRecoveryLaunchBehavior {
	static func shouldRestore(environment: [String: String]) -> Bool {
		#if DEBUG
		let hasReviewFlag = environment.keys.contains { $0.hasPrefix("HANGTEN_REVIEW_") }
		guard hasReviewFlag else { return true }
		return environment["HANGTEN_REVIEW_RECOVERY"] == "1"
		#else
		return true
		#endif
	}

	static func shouldResetOwnedCheckpointOnLaunch(environment: [String: String]) -> Bool {
		#if DEBUG
		environment["HANGTEN_REVIEW_RESET_RECOVERY"] == "1"
		#else
		return false
		#endif
	}
}

enum RootTab: Hashable, CaseIterable {
    case train
    case plans
    case history

    static func initial(environment: [String: String]) -> RootTab {
        #if DEBUG
        if environment["HANGTEN_REVIEW_HISTORY"] == "1" {
            return .history
        }
        if environment["HANGTEN_REVIEW_PLANS"] == "1"
            || environment["HANGTEN_REVIEW_CHOOSER_RESULTS"] == "1"
            || environment["HANGTEN_REVIEW_CHOOSER_FILTERS"] == "1"
            || environment["HANGTEN_REVIEW_CHOOSER_MY_ROUTINES"] == "1" {
            return .plans
        }
        #endif
        return .train
    }
}

struct RootView: View {
    private struct MissingRecoveryContext: Identifiable {
        let id: UUID
        let boardName: String
    }

    @EnvironmentObject private var store: AppStore
    @StateObject private var workoutAudioCoach = WorkoutAudioCoach()
    @StateObject private var deepLinkManager = DeepLinkManager()
    @AppStorage(WorkoutCountdownSound.storageKey) private var countdownSound = WorkoutCountdownSound.voice
    @State private var selectedTab = RootTab.initial(
        environment: ProcessInfo.processInfo.environment
    )
    @State private var recoveryCheckpoint: WorkoutCheckpoint?
    @State private var recoveryGuidedBoard: BoardRevision?
    @State private var missingRecovery: MissingRecoveryContext?
    @State private var recoveryErrorMessage: String?
    @State private var recoveryLoadError: WorkoutCheckpointLoadError?
    @State private var didLoadRecoveryCheckpoint = false

    private var workoutTabs: some View {
		TabView(selection: $selectedTab) {
			TrainView { selectedTab = .plans }
				.tabItem { Label("Train", systemImage: "figure.climbing") }
				.tag(RootTab.train)

			PlansView()
				.tabItem {
					Label("Plans", systemImage: "list.bullet.rectangle.portrait.fill")
				}
				.tag(RootTab.plans)

			HistoryView()
				.tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
				.tag(RootTab.history)
		}
		.tint(selectedTab == .plans ? .workoutBrowserAccent : .hangGreenDark)
		.environmentObject(workoutAudioCoach)
		.environmentObject(deepLinkManager)
        .task {
            await WorkoutLiveActivityController.endPreviousLaunchActivities()
            loadRecoveryCheckpointIfNeeded()
        }
		.onChange(of: countdownSound) { _, sound in
			workoutAudioCoach.setCountdownSound(sound)
		}
		.onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
			flushForBackground()
		}
		.onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
			flushForTermination()
		}
        .fullScreenCover(item: $recoveryCheckpoint, onDismiss: clearRecoveryPresentationState) { checkpoint in
            recoveryContent(for: checkpoint)
        }
    }

    var body: some View {
        workoutTabs
        .alert(
            "Workout can’t be restored",
            isPresented: Binding(
                get: { missingRecovery != nil },
                set: { if !$0 { missingRecovery = nil } }
            ),
            presenting: missingRecovery
        ) { context in
            Button("Discard workout", role: .destructive) {
                discardMissingBoardRecovery(checkpointID: context.id)
            }
        } message: { context in
            Text("The saved board “\(context.boardName)” isn’t available on this device. Discard the interrupted workout to continue.")
        }
        .alert("Workout can’t be restored",
            isPresented: Binding(
                get: { recoveryLoadError != nil },
                set: { if !$0 { recoveryLoadError = nil } }
            ),
            presenting: recoveryLoadError
        ) { failure in
            Button("OK", role: .cancel) {}
            Button("Discard workout", role: .destructive) {
                do {
                    try WorkoutCheckpointStore.shared.discardCorrupted(failure.tokenData)
                } catch {
                    recoveryErrorMessage = "Couldn’t discard the interrupted workout. \(error.localizedDescription)"
                }
            }
        } message: { _ in
            Text("The saved checkpoint is unreadable. Discard the interrupted workout to continue.")
        }
        .alert("Couldn’t restore workout", isPresented: Binding(
            get: { recoveryErrorMessage != nil },
            set: { if !$0 { recoveryErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(recoveryErrorMessage ?? "Try again later.")
        }
        .onAppear {
            #if DEBUG
            let environment = ProcessInfo.processInfo.environment
            let orientationMask: UIInterfaceOrientationMask?
            if environment["HANGTEN_REVIEW_LANDSCAPE"] == "1" {
                orientationMask = .landscapeRight
            } else if environment["HANGTEN_REVIEW_PORTRAIT"] == "1" {
                orientationMask = .portrait
            } else {
                orientationMask = nil
            }

            guard let orientationMask,
                  let windowScene = UIApplication.shared.connectedScenes
                    .compactMap({ $0 as? UIWindowScene })
                    .first else { return }

            windowScene.requestGeometryUpdate(
                .iOS(interfaceOrientations: orientationMask)
            )
            #endif
        }
        .onOpenURL { url in
            deepLinkManager.handle(url: url)
            if let boardID = deepLinkManager.pendingBoardID,
               let board = BoardCatalog.all.first(where: { $0.id == boardID }) {
                store.selectBoard(board)
                selectedTab = .train
            } else if deepLinkManager.pendingWorkoutPlanID != nil {
                selectedTab = .train
            }
        }
    }

    @ViewBuilder
    private func recoveryContent(for checkpoint: WorkoutCheckpoint) -> some View {
        switch checkpoint {
        case .guided(let snapshot):
            if let board = recoveryGuidedBoard {
                NavigationStack {
                    WorkoutView(recovering: snapshot, board: board)
                }
                .environmentObject(store)
                .environmentObject(workoutAudioCoach)
            } else {
                Color.hangBackground
            }
        case .freeform(let workout, let summary):
            FreeformWorkoutView(
                isPresented: recoveryBinding(for: checkpoint),
                recovering: workout,
                summary: summary
            )
            .environmentObject(store)
        }
    }

    private func recoveryBinding(for checkpoint: WorkoutCheckpoint) -> Binding<Bool> {
        Binding(
            get: { recoveryCheckpoint?.id == checkpoint.id },
            set: { isPresented in
                if !isPresented, recoveryCheckpoint?.id == checkpoint.id {
                    recoveryCheckpoint = nil
                }
            }
        )
    }

    private func loadRecoveryCheckpointIfNeeded() {
        guard !didLoadRecoveryCheckpoint else { return }
        didLoadRecoveryCheckpoint = true

        let environment = ProcessInfo.processInfo.environment

        #if DEBUG
        if WorkoutRecoveryLaunchBehavior.shouldResetOwnedCheckpointOnLaunch(environment: environment) {
            do {
                if let checkpoint = try WorkoutCheckpointStore.shared.load() {
                    try WorkoutCheckpointStore.shared.clear(id: checkpoint.id)
                }
            } catch {
                recoveryErrorMessage = "Couldn’t clear the test recovery checkpoint. \(error.localizedDescription)"
            }
            return
        }
        #endif

        guard WorkoutRecoveryLaunchBehavior.shouldRestore(environment: environment) else { return }

        let checkpoint: WorkoutCheckpoint?
        do {
            checkpoint = try WorkoutCheckpointStore.shared.load()
        } catch let error as WorkoutCheckpointLoadError {
            recoveryLoadError = error
            return
        } catch {
            recoveryErrorMessage = "Couldn’t load the interrupted workout. \(error.localizedDescription)"
            return
        }

        guard let checkpoint else { return }

        switch checkpoint {
        case .guided(let snapshot):
            guard let board = BoardCatalog.all.first(where: { $0.id == snapshot.boardID }) else {
                missingRecovery = MissingRecoveryContext(
                    id: checkpoint.id,
                    boardName: snapshot.boardID
                )
                recoveryGuidedBoard = nil
                recoveryCheckpoint = nil
                return
            }
            recoveryGuidedBoard = board
            recoveryCheckpoint = checkpoint
        case .freeform:
            recoveryGuidedBoard = nil
            recoveryCheckpoint = checkpoint
        }
    }

    private func clearRecoveryPresentationState() {
        recoveryCheckpoint = nil
        recoveryGuidedBoard = nil
    }

    private func discardMissingBoardRecovery(checkpointID: UUID) {
        do {
            try WorkoutCheckpointStore.shared.clear(id: checkpointID)
            missingRecovery = nil
        } catch {
            recoveryErrorMessage = "Couldn’t discard the interrupted workout. \(error.localizedDescription)"
        }
    }

    private func flushForBackground() {
        RootViewSessionPersistenceCoordinator(application: UIApplication.shared).flush(store: store)
        WorkoutCheckpointStore.shared.flush()
    }

    private func flushForTermination() {
        store.flushSessionPersistenceSynchronously()
        WorkoutCheckpointStore.shared.flush()
    }
}
