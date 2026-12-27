import Combine
import SwiftUI
import UIKit

struct WorkoutView: View {
    private enum PendingCountdownStart: Equatable {
        case initial
        case skip(targetElapsed: TimeInterval)

        var kind: WorkoutCountdownKind {
            switch self {
            case .initial: .initial
            case .skip: .skip
            }
        }
    }

    private enum EndSessionResume {
        case paused
        case running
        case countdown(PendingCountdownStart)
    }

    private struct RendererPreparationContent: Equatable {
        let presentationID: String
        let contactIDs: Set<String>
        let taskIndex: Int
        let selectedSide: WorkoutSide?
        let pose: GripHandPose
        let viewport: CGSize
        let isLandscape: Bool
    }

    private enum LandscapeLayout {
        static let sideCueSlotWidth: CGFloat = 142
        static let boardMaxHeight: CGFloat = 132
        static let normalCueRowHeight: CGFloat = 149
        // A segmented selector plus its spacing must not consume the board viewport.
        static let presentationSelectorHeight: CGFloat = 40
        static let previewLabelHeight: CGFloat = 13
    }

    @EnvironmentObject private var store: AppStore
	@EnvironmentObject private var motherboardBluetoothService: MotherboardBluetoothService
	@EnvironmentObject private var motherboardSettingsStore: MotherboardSettingsStore
	@EnvironmentObject private var audioCoach: WorkoutAudioCoach
	@Environment(\.dismiss) private var dismiss
	@Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage("workoutAudioCuesEnabled") private var audioCuesEnabled = true

    let plan: TrainingPlan
    let initialWeight: WorkoutInitialWeightConfiguration
    @State private var frozenBoard: BoardRevision?
    private let isRecovering: Bool
    @State private var checkpointID = UUID()
    @State private var checkpointError: String?
    @State private var checkpointClosed = false
    @State private var isSavingSession = false
    @State private var lastCheckpointUptime: TimeInterval = 0

    init(
        plan: TrainingPlan,
        initialWeight: WorkoutInitialWeightConfiguration = .untracked
    ) {
        self.plan = plan
        self.initialWeight = initialWeight
        self._frozenBoard = State(initialValue: nil)
        self.isRecovering = false
    }

    init(recovering snapshot: GuidedWorkoutCheckpoint, board: BoardRevision) {
        self.plan = snapshot.plan
        self.initialWeight = snapshot.initialWeight
        self._frozenBoard = State(initialValue: board)
        self.isRecovering = true
        self._checkpointID = State(initialValue: snapshot.id)
        self._sessionState = State(initialValue: snapshot.sessionState)
        self._activityProgress = State(initialValue: snapshot.activityProgress)
        self._handPreference = State(initialValue: snapshot.handPreference)
        self._sessionSteps = State(initialValue: snapshot.sessionSteps)
        self._taskCursor = State(initialValue: snapshot.taskCursor)
        self._liftCompletion = State(initialValue: snapshot.liftCompletion)
        self._repProgress = State(initialValue: snapshot.repProgress)
        self._cycleCompletion = State(initialValue: snapshot.cycleCompletion)
        self._stopwatches = State(initialValue: snapshot.stopwatches)
        self._bodyweightKGF = State(initialValue: snapshot.bodyweightKGF)
        self._recorder = State(initialValue: snapshot.recorder)
        self._motherboardMeasurementCollector = State(initialValue: snapshot.motherboardMeasurementCollector)
        self._originalDeviceID = State(initialValue: snapshot.originalDeviceID)
        self._originalProfile = State(initialValue: snapshot.originalProfile)
        self._completedSession = State(initialValue: snapshot.completedSession)
        self._completedRecordingElapsed = State(initialValue: snapshot.completedRecordingElapsed)
        self._completedActivityIntervals = State(initialValue: snapshot.completedActivityIntervals)
        self._completedStopwatchDurations = State(initialValue: snapshot.completedStopwatchDurations ?? [:])
        self._didComplete = State(initialValue: snapshot.completedSession != nil)
        self._didCompleteWorkoutPreparation = State(initialValue: true)
        self._summarySession = State(initialValue: snapshot.completedSession)
    }

    @State private var sessionState = WorkoutSessionState()
    @State private var liveActivity = WorkoutLiveActivityController()
    @State private var activityProgress = WorkoutActivityProgress()
    @State private var didAutoStart = false
    @State private var showEndConfirmation = false
    @State private var endSessionResume = EndSessionResume.paused
    @State private var endSessionRunningStopwatches: Set<WorkoutActivitySegmentKey> = []
    @State private var endSessionDate: Date?
    @State private var showsStepPicker = false
    @State private var showsReportProblem = false
    @State private var didComplete = false
    @State private var didApplyReviewStep = false
	    @State private var recorder = MotherboardWorkoutRecorder()
	@State private var completedSession: WorkoutSessionRecord?
	@State private var completedRecordingElapsed: TimeInterval?
    @State private var completedActivityIntervals: [Range<TimeInterval>]?
	@State private var summarySession: WorkoutSessionRecord?
    @State private var didSaveSession = false
    @State private var didInterruptRecorder = false
	@State private var showsWorkoutPreparation = false
	@State private var didCompleteWorkoutPreparation = false
	    @State private var workoutPreparationHandoff = MotherboardWorkoutPreparationHandoff()
	    @State private var bodyweightKGF: Double?
	    @State private var motherboardMeasurementCollector = MotherboardWorkoutMeasurementCollector()
	    @State private var stopwatches: [WorkoutActivitySegmentKey: WorkoutStopwatch] = [:]
	    @State private var completedStopwatchDurations: [WorkoutActivitySegmentKey: TimeInterval] = [:]
	    @State private var liftCompletion = WorkoutLiftCompletion()
        @State private var repProgress = WorkoutRepProgress()
        @State private var cycleCompletion = WorkoutCycleCompletion()
        @FocusState private var focusedRepField: String?
	    @State private var pendingCountdownStart: PendingCountdownStart?
	    @State private var countdownArmTask: Task<Void, Never>?
        @State private var rendererStartGate = WorkoutRendererStartGate()
	    @State private var handPreference: WorkoutSessionHandPreference?
	    /// Preference-expanded steps; source of truth for timeline once set.
	    @State private var sessionSteps: [WorkoutStep]?
	    @State private var taskCursor = WorkoutTaskCursor()
	    @State private var bothHandsResolvable = true
	    /// Original sensor identity captured when the guided session starts
	    /// binding to it; kept for recording even if the device disconnects.
	    @State private var originalDeviceID: UUID?
	    @State private var originalProfile: ForceSensorProfile?

    private var board: BoardRevision {
        frozenBoard ?? store.board(for: plan)
    }

    private var boardIsOneHanded: Bool {
        board.isOneHanded
    }

    private var planNeedsHandChoice: Bool {
        WorkoutSessionHandResolver.needsHandChoice(plan: plan, board: board)
    }

	/// Session-expanded steps when a preference is chosen; otherwise authored plan steps.
	private var activeSteps: [WorkoutStep] {
		sessionSteps ?? plan.steps
	}

	private var sessionDuration: TimeInterval {
		timeline.duration
	}

	private var timeline: WorkoutTimeline {
		WorkoutTimeline(steps: activeSteps)
	}

    var body: some View {
		GeometryReader { geometry in
			TimelineView(.periodic(from: .now, by: 0.25)) { _ in
				let monotonicTime = WorkoutClock.continuousTime
				let elapsed = currentElapsed(at: monotonicTime)
				let step = step(at: elapsed)
				// Session steps are already preference-materialized / alternate-expanded.
				let presentedStep = step
				let stepElapsed = elapsedInStep(at: elapsed)
				let countdown = countdownRemaining(at: monotonicTime)
				let canNavigate = canNavigate(at: monotonicTime)
				let isComplete = elapsed >= sessionDuration
				let isTimedResting = isRestInterval(step: step, stepElapsed: stepElapsed)
				let boardCue = timeline.boardCue(
					currentStep: step,
					stepElapsed: stepElapsed,
					countdown: countdown,
					isComplete: isComplete,
                    isRestingOverride: isTimedResting
				)
				let isResting = boardCue.isResting
				let highlightedStep = boardCue.step
				let resolvedHighlightedStep = highlightedStep
				let highlightedTaskIndex = resolvedHighlightedStep.map {
					$0.id == step.id ? taskCursor.index(for: $0) : 0
				} ?? 0
				let highlightedSelectedHandSide = resolvedHighlightedStep.flatMap {
					$0.id == step.id ? taskCursor.selectedSide(for: $0) : nil
				}
				let previewHoldIDs = resolvedHighlightedStep.map {
					WorkoutHighlightResolver.contactIDs(
						for: $0, on: board,
						taskIndex: highlightedTaskIndex,
						selectedHandSide: highlightedSelectedHandSide
					)
				} ?? []
				let highlightedHoldIDs = boardCue.isSuppressed ? [] : Set(previewHoldIDs)
				let highlightMode = boardCue.mode
				let showsHoldPreview = highlightMode == .preview && !highlightedHoldIDs.isEmpty
				let activeHold = resolvedHighlightedStep.flatMap {
					WorkoutHighlightResolver.contacts(for: $0, on: board,
						taskIndex: highlightedTaskIndex,
						selectedHandSide: highlightedSelectedHandSide).first {
							highlightedHoldIDs.contains($0.id)
						}
				}
				let holdCue = WorkoutHoldCuePolicy.resolve(
					step: resolvedHighlightedStep,
					hold: activeHold,
					on: board,
					taskIndex: highlightedTaskIndex,
					selectedHandSide: highlightedSelectedHandSide
				)
                let preparationSelection = BoardMapPresentationSelection(
                    board: board,
                    requestedPresentationID: WorkoutHighlightResolver.presentationID(
                        for: resolvedHighlightedStep, on: board,
                        taskIndex: highlightedTaskIndex,
                        selectedHandSide: highlightedSelectedHandSide),
                    activeHoldID: holdCue?.hold?.id,
                    highlightedHoldIDs: highlightedHoldIDs)
                // Keyboard avoidance shortens the content without rotating the window.
                // Include its safe area so editing reps keeps the same view identity.
                let windowHeight = geometry.size.height + geometry.safeAreaInsets.top + geometry.safeAreaInsets.bottom
				let isLandscape = geometry.size.width > windowHeight && !dynamicTypeSize.isAccessibilitySize
                let requiresPreparedHands = holdCue != nil && (
                    (!isLandscape && holdCue?.hold != nil)
                    || WorkoutHoldCueVisibilityPolicy.showsCue(
                        for: .left, step: resolvedHighlightedStep,
                        taskIndex: highlightedTaskIndex,
                        selectedHandSide: highlightedSelectedHandSide)
                    || WorkoutHoldCueVisibilityPolicy.showsCue(
                        for: .right, step: resolvedHighlightedStep,
                        taskIndex: highlightedTaskIndex,
                        selectedHandSide: highlightedSelectedHandSide))
                let preparationContent = RendererPreparationContent(
                    presentationID: preparationSelection.presentationID,
                    contactIDs: highlightedHoldIDs,
                    taskIndex: highlightedTaskIndex,
                    selectedSide: highlightedSelectedHandSide,
                    pose: GripHandPose(posture: holdCue?.gripType,
                                      fingerConfiguration: holdCue?.fingerConfiguration),
                    viewport: geometry.size,
                    isLandscape: isLandscape)
				let audioMoment = scenePhase == .active ? audioMoment(
					step: step,
					stepElapsed: stepElapsed,
					elapsed: elapsed,
					countdown: countdown,
					isTimedResting: isTimedResting,
					isComplete: isComplete
				) : nil
				let audioCountdownStartUptime = audioCountdownStartUptime(
					step: step,
					elapsed: elapsed,
					countdown: countdown,
					isTimedResting: isTimedResting,
					moment: audioMoment
				)

				Group {
					if isLandscape {
						landscapeSession(
							step: presentedStep,
							stepElapsed: stepElapsed,
							elapsed: elapsed,
							monotonicTime: monotonicTime,
							countdown: countdown,
							canNavigate: canNavigate,
							isResting: isResting,
							isComplete: isComplete,
							highlightedHoldIDs: highlightedHoldIDs,
							highlightMode: highlightMode,
							showsHoldPreview: showsHoldPreview,
							holdCue: holdCue,
							cueStep: resolvedHighlightedStep,
							highlightedTaskIndex: highlightedTaskIndex,
							highlightedSelectedHandSide: highlightedSelectedHandSide,
							isSkipCountdown: sessionState.countdownKind == .skip
						)
					} else {
						portraitSession(
							step: presentedStep,
							stepElapsed: stepElapsed,
							elapsed: elapsed,
							monotonicTime: monotonicTime,
							countdown: countdown,
							canNavigate: canNavigate,
							isResting: isResting,
							isComplete: isComplete,
							highlightedHoldIDs: highlightedHoldIDs,
							highlightMode: highlightMode,
							showsHoldPreview: showsHoldPreview,
							holdCue: holdCue,
							cueStep: resolvedHighlightedStep,
							highlightedTaskIndex: highlightedTaskIndex,
							highlightedSelectedHandSide: highlightedSelectedHandSide,
							isSkipCountdown: sessionState.countdownKind == .skip
						)
					}
				}
				.frame(maxWidth: .infinity, maxHeight: .infinity)
				.background(Color.hangBackground)
                .environment(\.workoutRendererPreparationID, rendererStartGate.requestID)
                .onPreferenceChange(WorkoutRendererReadinessKey.self) { readiness in
                    guard rendererStartGate.consume(readiness, requiresBoard: true,
                                                    requiresHands: requiresPreparedHands) else { return }
                    requestCountdownStart(.initial)
                }
                .onChange(of: preparationContent) { _, _ in
                    guard sessionState.routineStartedAt == nil,
                          rendererStartGate.requestID != nil else { return }
                    cancelPendingCountdownArm()
                    audioCoach.stop()
                    requestCountdownStart(.initial)
                }
				.onChange(of: isComplete) { _, routineComplete in
					guard routineComplete else { return }
					finalizeRoutine()
				}
				.onChange(of: step.id) { _, _ in
					recorder.pause(at: elapsed)
				}
				.onChange(of: isResting) { _, resting in
					guard resting else { return }
					recorder.pause(at: elapsed)
				}
                .onChange(of: liveActivityWindow(at: monotonicTime), initial: true) { _, window in
                    liveActivity.sync(window: window, planTitle: plan.title, canStart: scenePhase == .active)
                }
				.onChange(of: audioMoment, initial: true) { previousMoment, moment in
					guard audioCuesEnabled else {
						audioCoach.stop()
						return
					}

				_ = WorkoutAudioCueRouter.route(
					WorkoutAudioCuePolicy.action(
						previous: previousMoment,
						current: moment,
						countdownStartUptime: audioCountdownStartUptime.map(WorkoutClock.audioUptime(for:))
					),
					to: audioCoach
				)
				}
				.onChange(of: countdown, initial: true) { _, countdown in
					guard countdown == 0 else { return }
					sessionState.transitionExpiredCountdown(at: monotonicTime)
					if sessionState.routineStartedAt != nil { saveCheckpoint(at: monotonicTime) }
				}
				.onChange(of: isComplete, initial: true) { _, complete in
					guard complete else { return }
					finalizeAllStopwatches(at: monotonicTime)
				}
				.onChange(of: step.id) { previousStepID, _ in
					finalizeStopwatches(for: previousStepID, at: monotonicTime)
					if sessionState.routineStartedAt != nil { saveCheckpoint(at: monotonicTime) }
				}
				.onChange(of: isResting) { wasResting, resting in
					guard resting, !wasResting else { return }
					finalizeCurrentStopwatch(at: monotonicTime)
				}
				.sheet(isPresented: $showsStepPicker) {
					WorkoutStepPickerView(
						steps: activeSteps,
						currentStepID: step.id
					) { selectedStep in
						jump(to: selectedStep)
					}
				}
			}
		}
        .navigationTitle(plan.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
		.toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focusedRepField = nil }
                    .accessibilityIdentifier("workout.dismissRepKeyboard")
            }
            ToolbarItem(placement: .topBarLeading) {
                Button("End") {
                    requestEndConfirmation()
                }
                .accessibilityIdentifier("workout.end")
            }
			ToolbarItemGroup(placement: .topBarTrailing) {
				Button {
					audioCuesEnabled.toggle()
					if !audioCuesEnabled {
						audioCoach.stop()
					}
				} label: {
					Image(systemName: audioCuesEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
				}
				.accessibilityLabel(audioCuesEnabled ? "Turn off audio cues" : "Turn on audio cues")
                .accessibilityValue(audioCuesEnabled ? "On" : "Off")
                .accessibilityIdentifier("workout.spokenCues")

				Menu {
                    Button("Report a problem", systemImage: "exclamationmark.bubble") {
                        showsReportProblem = true
                    }
                    .accessibilityIdentifier("workout.reportProblem")
				} label: {
					Image(systemName: "ellipsis.circle")
				}
				.accessibilityLabel("Workout options")
				.accessibilityIdentifier("workout.options")
			}
        }
        .sheet(isPresented: $showsReportProblem) {
            ReportProblemView(
                source: .workout,
                boardID: board.id,
                planID: plan.id,
                stepID: step(at: currentElapsed(at: WorkoutClock.continuousTime)).id
            )
            .environmentObject(store)
        }
        .alert("End this session?", isPresented: $showEndConfirmation) {
            Button("Save session") {
                saveEndedSession()
            }
            .disabled(sessionState.routineStartedAt == nil || !hasRecordedActivity)
            .accessibilityIdentifier("workout.end.save")
            Button("Discard session", role: .destructive) {
                endSession()
            }
            .accessibilityIdentifier("workout.end.discard")
            Button("Keep training", role: .cancel) {
                keepTraining()
            }
        } message: {
            Text("Save your progress to history and Apple Health, if connected, or discard this session.")
        }
		.sheet(item: $summarySession) { session in
			WorkoutSummaryView(
				session: session,
				unit: motherboardSettingsStore.forceUnit,
				loadAdjustmentUnit: motherboardSettingsStore.loadAdjustmentUnit,
				onSave: { save(session) },
				onDiscard: { discard(session) }
			)
			.disabled(isSavingSession)
			.alert("Could not save workout", isPresented: Binding(
				get: { checkpointError != nil && summarySession != nil },
				set: { if !$0 { checkpointError = nil } }
			)) {
				Button("OK") { checkpointError = nil }
			} message: {
				Text(checkpointError ?? "The workout could not be saved.")
			}
		}
		.sheet(isPresented: $showsWorkoutPreparation) {
			MotherboardWorkoutPreparationView(
				service: motherboardBluetoothService,
				unit: motherboardSettingsStore.forceUnit,
				bodyweightCaptureDuration: motherboardSettingsStore.bodyweightCaptureDuration,
				onComplete: { baseline in
					guard workoutPreparationHandoff.accept() else { return }
					bodyweightKGF = baseline
					didCompleteWorkoutPreparation = true
					showsWorkoutPreparation = false
					toggleRunning()
				},
				onSkip: {
					guard workoutPreparationHandoff.accept() else { return }
					bodyweightKGF = nil
					didCompleteWorkoutPreparation = true
					showsWorkoutPreparation = false
					toggleRunning()
				}
			)
		}
		.onAppear {
			if isRecovering {
				UIApplication.shared.isIdleTimerDisabled = true
				if let originalDeviceID, let originalProfile {
					motherboardBluetoothService.bindSession(deviceID: originalDeviceID, profile: originalProfile)
					motherboardBluetoothService.markSoftwareTareRequired()
				}
				if completedSession != nil { saveCheckpoint() }
				return
			}
			if frozenBoard == nil { frozenBoard = store.board(for: plan) }
			sessionState.manualStepStartOffsets = timeline.manualStepStartOffsets
			UIApplication.shared.isIdleTimerDisabled = true
			configureRecorder()
			if planNeedsHandChoice {
				bothHandsResolvable = WorkoutSessionHandResolver.bothHandsResolve(plan: plan, board: board)
				if handPreference == nil {
					applyHandPreference(
						WorkoutSessionHandResolver.defaultPreference(plan: plan, board: board)
					)
				}
			}
			#if DEBUG
			if !didApplyReviewStep {
				didApplyReviewStep = true
				if let rawStep = ProcessInfo.processInfo.environment["HANGTEN_REVIEW_STEP"],
				   let requestedStep = Int(rawStep),
				   requestedStep > 1 {
						sessionState.pausedElapsed = activeSteps
							.prefix(min(requestedStep - 1, activeSteps.count))
							.reduce(0) { $0 + $1.timelineDuration }
                    // The completion fixture represents a fully performed workout.
                    // Ordinary step previews do not simulate earlier activity.
                    if requestedStep > activeSteps.count, sessionDuration > 0 {
                        activityProgress = WorkoutActivityProgress(intervals: [0..<sessionDuration])
                    }
				}
			}

				if ProcessInfo.processInfo.environment["HANGTEN_REVIEW_AUTOSTART"] == "1",
				   sessionState.activeStartUptime == nil {
					didCompleteWorkoutPreparation = true
					toggleRunning()
				}
			#endif
			if !planNeedsHandChoice,
			   WorkoutSessionPolicy.shouldAutoStart(
				didAutoStart: didAutoStart,
				isRunning: sessionState.activeStartUptime != nil,
				routineStartedAt: sessionState.routineStartedAt
			) {
				didAutoStart = true
				toggleRunning()
			}
			initializeStopwatches()
		}
		.onChange(of: scenePhase) { _, phase in
            let uptime = WorkoutClock.continuousTime
            if phase != .active {
                // Stopping audio resets preparation. Take ownership of any
                // waiting countdown before its task or preparation callback can start it.
                let pending = pendingCountdownStart
                countdownArmTask?.cancel()
                countdownArmTask = nil
                pendingCountdownStart = nil
                recorder.pause(at: currentElapsed(at: uptime))
                pauseStopwatches(at: uptime)
                audioCoach.stop()
                if let pending {
                    beginVisibleCountdown(pending, at: uptime)
                }
				if sessionState.routineStartedAt != nil || didComplete { saveCheckpoint(at: uptime) }
            }
            liveActivity.sync(window: liveActivityWindow(at: uptime), planTitle: plan.title, canStart: phase == .active)
		}
		.onReceive(Timer.publish(every: 3, on: .main, in: .common).autoconnect()) { _ in
			guard scenePhase == .active, !didComplete,
			      (sessionState.activeStartUptime != nil || stopwatches.values.contains(where: \.isRunning)),
			      sessionState.routineStartedAt != nil else { return }
			let now = WorkoutClock.continuousTime
			guard now - lastCheckpointUptime >= 3 else { return }
			saveCheckpoint(at: now)
		}
		.interactiveDismissDisabled(!didSaveSession && (sessionState.routineStartedAt != nil || completedSession != nil))
		.alert("Could not save workout", isPresented: Binding(
			get: { checkpointError != nil && summarySession == nil },
			set: { if !$0 { checkpointError = nil } }
		)) {
			Button("OK") { checkpointError = nil }
		} message: {
			Text(checkpointError ?? "The workout could not be saved.")
		}
		.onChange(of: audioCoach.countdownPreparationState) { _, state in
			guard let pendingCountdownStart else { return }
			switch WorkoutSessionPolicy.consumePendingCountdown(
				&self.pendingCountdownStart,
				afterPreparationState: state
			) {
			case .none:
				return
			case .beginVisibly:
				beginVisibleCountdown(pendingCountdownStart, at: WorkoutClock.continuousTime)
			case .requestAudioCountdown:
				requestCountdownStart(pendingCountdownStart)
			}
		}
		.onReceive(motherboardBluetoothService.timedMeasurementUpdates) { sample in
			guard scenePhase == .active,
                  sessionState.activeStartUptime != nil, isScaleTrackingReady else { return }
			let continuousNow = WorkoutClock.continuousTime
			let monotonicNow = WorkoutClock.monotonicTime
			guard let activeStart = sessionState.activeStartUptime else { return }
			let sampleContinuous = WorkoutSessionPolicy.projectedContinuousSampleTime(
				continuousNow: continuousNow,
				monotonicNow: monotonicNow,
				sampleUptime: sample.receivedAtUptime
			)
			guard WorkoutSessionPolicy.isProjectedSampleEligible(
				sampleContinuous: sampleContinuous,
				continuousNow: continuousNow,
				activeStartUptime: activeStart
			),
				sessionState.isMeasurementEligible(sampleContinuous: sampleContinuous),
				motherboardBluetoothService.isMeasurementEligibleForBoundSession,
				!motherboardBluetoothService.isTaring else { return }
			let projectedElapsed = currentElapsed(at: sampleContinuous)
			sessionState.markMeasurementAccepted(at: sampleContinuous)
			consume(sample.measurement, at: sampleContinuous, projectedElapsed: projectedElapsed)
			capture(sample.measurement, at: sampleContinuous)
		}
		.onReceive(motherboardBluetoothService.$state) { state in
			guard isScaleTrackingReady,
			      state != .streaming else { return }
			interruptRecorderForSensorLoss()
		}
        .onDisappear {
            liveActivity.end()
            rendererStartGate.cancel()
			countdownArmTask?.cancel()
			countdownArmTask = nil
			pendingCountdownStart = nil
			interruptRecorderIfNeeded()
			clearSensorSessionBinding()
			finalizeAllStopwatches(at: WorkoutClock.continuousTime)
			UIApplication.shared.isIdleTimerDisabled = false
			audioCoach.stop()
		}
    }

	private func portraitSession(
		step: WorkoutStep,
		stepElapsed: TimeInterval,
		elapsed: TimeInterval,
		monotonicTime: TimeInterval,
		countdown: Int,
		canNavigate: Bool,
		isResting: Bool,
		isComplete: Bool,
		highlightedHoldIDs: Set<String>,
		highlightMode: BoardHighlightMode,
		showsHoldPreview: Bool,
		holdCue: WorkoutHoldCue?,
		cueStep: WorkoutStep?,
		highlightedTaskIndex: Int,
		highlightedSelectedHandSide: WorkoutSide?,
		isSkipCountdown: Bool
	) -> some View {
		ScrollView(showsIndicators: false) {
			VStack(alignment: .leading, spacing: 19) {
				sessionHeader(
					step: step,
					stepElapsed: stepElapsed,
					elapsed: elapsed,
					countdown: countdown,
					canNavigate: canNavigate,
					isResting: isResting,
					isComplete: isComplete
				)
				controlGroup(step: step, isResting: isResting, isComplete: isComplete, countdown: countdown, monotonicTime: monotonicTime, canNavigate: canNavigate)
                if !isComplete {
                    if showsHoldPreview {
                        SectionLabel(title: "Next hold preview", tint: WorkoutPhase.rest.textTint)
                    }
                    BoardMapView(
                        board: board,
                        highlightedHoldIDs: highlightedHoldIDs,
                        highlightMode: highlightMode,
                        selectedPresentationID: WorkoutHighlightResolver.presentationID(
                            for: cueStep, on: board, taskIndex: highlightedTaskIndex,
                            selectedHandSide: highlightedSelectedHandSide),
                        activeHoldID: holdCue?.hold?.id
                    )
                    .padding(.horizontal, 2)
                    taskControls(for: step, cueStep: cueStep, countdown: countdown, isResting: isResting)
                }
				if let holdCue, WorkoutHoldCueVisibilityPolicy.showsCue(
					holdCue: holdCue,
					countdown: mountedCueCountdown(countdown),
					isComplete: isComplete,
					isSkipCountdown: isSkipCountdown
				) {
                    Group {
					if let hold = holdCue.hold {
						GripDiagramView(
							hold: hold,
							gripType: holdCue.gripType,
							fingerConfiguration: holdCue.fingerConfiguration,
							resolvedHandSide: resolvedHandSide(for: cueStep ?? step),
                            handUse: (cueStep ?? step).handUse
						)
					} else {
						portraitHandCueCards(
							holdCue: holdCue,
							cueStep: cueStep,
							taskIndex: highlightedTaskIndex,
							selectedHandSide: highlightedSelectedHandSide
						)
					}
                    }
                    .opacity(isInitialCountdown && countdown > 0 ? 0 : 1)
                    .allowsHitTesting(!(isInitialCountdown && countdown > 0))
                    .accessibilityHidden(isInitialCountdown && countdown > 0)
				}
				if let cueCardContent = WorkoutPresentationContent.cueCardContent(
					step: step,
					upcomingStep: cueStep,
					countdown: countdown,
					isResting: isResting,
					isComplete: isComplete
				) {
					cueCard(
						content: cueCardContent,
						step: step,
						isResting: isResting
					)
				}
				if isScaleTrackingReady, motherboardBluetoothService.state.showsWorkoutMeter || canReconnectRecoveredSensor {
					meter(step: step)
				}
			}
			.padding(.horizontal, 20)
			.padding(.top, 16)
			.padding(.bottom, 34)
		}
	}

	@ViewBuilder
	private func taskControls(
		for step: WorkoutStep,
		cueStep: WorkoutStep?,
		countdown: Int,
		isResting: Bool
	) -> some View {
		if let cueStep {
			let taskCount = taskCursor.count(for: cueStep)
			let taskIndex = cueStep.id == step.id ? taskCursor.index(for: cueStep) : 0
			let tasks = cueStep.segments.lazy.compactMap { $0.target?.planTasks }.first
			if WorkoutTaskPresentationPolicy.requiresTwoBoards(
				for: cueStep, on: board, taskIndex: taskIndex
			) {
				Text("Use two boards, one hand on each.")
					.font(.system(.footnote, design: .rounded, weight: .medium))
					.foregroundStyle(Color.hangInk)
			}
			if cueStep.id == step.id, !isResting, countdown == 0,
			   let tasks, tasks.indices.contains(taskIndex),
			   tasks[taskIndex].count == 1, tasks[taskIndex][0].side == nil {
				HStack(spacing: 10) {
					Text("Choose a hand")
						.font(.system(.footnote, design: .rounded, weight: .semibold))
					ForEach([WorkoutSide.left, .right], id: \.self) { side in
						Button(side == .left ? "Left" : "Right") {
							taskCursor.choose(side, in: step)
							saveCheckpoint()
						}
						.accessibilityIdentifier("workout.taskHand.\(side.rawValue)")
							.buttonStyle(.bordered)
							.tint(taskCursor.selectedSide(for: step) == side ? Color.hangGreenDark : Color.hangMuted)
					}
				}
			}
			if cueStep.id == step.id, !isResting, countdown == 0, taskCount > 1 {
				HStack(spacing: 12) {
					Button("Previous hold") { taskCursor.retreat(in: step); saveCheckpoint() }
						.disabled(taskIndex == 0)
						.accessibilityIdentifier("workout.previousHold")
					Spacer(minLength: 4)
					Text("Hold \(taskIndex + 1) of \(taskCount)")
						.font(.system(.footnote, design: .rounded, weight: .semibold))
					Spacer(minLength: 4)
					Button("Next hold") { taskCursor.advance(in: step); saveCheckpoint() }
						.disabled(taskIndex + 1 == taskCount)
						.accessibilityIdentifier("workout.nextHold")
				}
				.buttonStyle(.bordered)
			}
		}
	}

    private var isInitialCountdown: Bool { sessionState.countdownKind == .initial }

    private func mountedCueCountdown(_ countdown: Int) -> Int {
        isInitialCountdown ? 0 : countdown
    }

	@ViewBuilder
	private func portraitHandCueCards(
		holdCue: WorkoutHoldCue,
		cueStep: WorkoutStep?,
		taskIndex: Int,
		selectedHandSide: WorkoutSide?
	) -> some View {
		let showsLeft = WorkoutHoldCueVisibilityPolicy.showsCue(
			for: .left, step: cueStep, taskIndex: taskIndex, selectedHandSide: selectedHandSide
		)
		let showsRight = WorkoutHoldCueVisibilityPolicy.showsCue(
			for: .right, step: cueStep, taskIndex: taskIndex, selectedHandSide: selectedHandSide
		)
		if showsLeft && showsRight {
			GripHandPairCueCards(posture: holdCue.gripType,
								fingerConfiguration: holdCue.fingerConfiguration)
		} else {
			HStack(spacing: 12) {
				if showsLeft {
					GripHandCueCard(posture: holdCue.gripType,
									fingerConfiguration: holdCue.fingerConfiguration, side: .left)
				}
				if showsRight {
					GripHandCueCard(posture: holdCue.gripType,
									fingerConfiguration: holdCue.fingerConfiguration, side: .right)
				}
			}
		}
	}

    private func landscapeSession(
        step: WorkoutStep,
        stepElapsed: TimeInterval,
        elapsed: TimeInterval,
        monotonicTime: TimeInterval,
        countdown: Int,
        canNavigate: Bool,
        isResting: Bool,
        isComplete: Bool,
        highlightedHoldIDs: Set<String>,
        highlightMode: BoardHighlightMode,
        showsHoldPreview: Bool,
        holdCue: WorkoutHoldCue?,
        cueStep: WorkoutStep?,
        highlightedTaskIndex: Int,
        highlightedSelectedHandSide: WorkoutSide?,
        isSkipCountdown: Bool
    ) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 9) {
                landscapeHeader(
                    step: step,
                    stepElapsed: stepElapsed,
                    countdown: countdown,
                    canNavigate: canNavigate,
                    isResting: isResting,
                    isComplete: isComplete
                )

                if !isComplete {
                    ProgressView(value: min(elapsed, sessionDuration), total: sessionDuration)
                        .tint(Color.hangGreenDark)

                    HStack(spacing: 12) {
                        landscapeHandCueSlot(
                            holdCue: holdCue,
                            cueStep: cueStep,
                            countdown: countdown,
                            isComplete: isComplete,
                            isSkipCountdown: isSkipCountdown,
                            taskIndex: highlightedTaskIndex,
                            selectedHandSide: highlightedSelectedHandSide,
                            side: .left
                        )

                        VStack(alignment: .leading, spacing: 4) {
                            SectionLabel(title: "Next hold preview", tint: WorkoutPhase.rest.textTint)
                                .frame(maxWidth: .infinity, minHeight: LandscapeLayout.previewLabelHeight, alignment: .center)
                                .opacity(showsHoldPreview ? 1 : 0)
                                .accessibilityHidden(!showsHoldPreview)
                            BoardMapView(
                                board: board,
                                highlightedHoldIDs: highlightedHoldIDs,
                                highlightMode: highlightMode,
                                selectedPresentationID: WorkoutHighlightResolver.presentationID(
                                    for: cueStep, on: board, taskIndex: highlightedTaskIndex,
                                    selectedHandSide: highlightedSelectedHandSide),
                                activeHoldID: holdCue?.hold?.id,
                                maximumMapHeight: LandscapeLayout.boardMaxHeight
                            )
                            .frame(maxWidth: .infinity)
                            taskControls(for: step, cueStep: cueStep, countdown: countdown, isResting: isResting)
                        }
                        .frame(maxWidth: .infinity)

                        landscapeHandCueSlot(
                            holdCue: holdCue,
                            cueStep: cueStep,
                            countdown: countdown,
                            isComplete: isComplete,
                            isSkipCountdown: isSkipCountdown,
                            taskIndex: highlightedTaskIndex,
                            selectedHandSide: highlightedSelectedHandSide,
                            side: .right
                        )
                    }
                    .frame(maxHeight: LandscapeLayout.normalCueRowHeight
                        + (board.presentations.count > 1 ? LandscapeLayout.presentationSelectorHeight : 0))
                }

                if isComplete {
                    controlButton(isComplete: true, countdown: 0)
                } else if WorkoutLandscapeControlLayoutPolicy.usesCompactControls(
                    isFirstStart: WorkoutSessionPolicy.isFirstStart(routineStartedAt: sessionState.routineStartedAt),
                    countdown: countdown,
                    isComplete: isComplete
                ) {
                    landscapePreStartControls(
                        step: step,
                        cueStep: cueStep,
                        isResting: isResting,
                        isComplete: isComplete,
                        countdown: countdown,
                        monotonicTime: monotonicTime,
                        canNavigate: canNavigate,
                        currentStopwatchKey: currentStopwatchKey(for: step)
                    )
                } else {
                    HStack(alignment: .center, spacing: 12) {
                        if let cueCardContent = WorkoutPresentationContent.cueCardContent(
                            step: step,
                            upcomingStep: cueStep,
                            countdown: countdown,
                            isResting: isResting,
                            isComplete: isComplete
                        ) {
                            cueCard(
                                content: cueCardContent,
                                step: step,
                                isResting: isResting,
                                compact: true
                            )
                        }
                        controlGroup(
                            step: step,
                            isResting: isResting,
                            isComplete: isComplete,
                            countdown: countdown,
                            monotonicTime: monotonicTime,
                            canNavigate: canNavigate
                        )
                        .frame(width: 224)
                    }
                }
                if !isComplete, isScaleTrackingReady,
                   motherboardBluetoothService.state.showsWorkoutMeter || canReconnectRecoveredSensor {
                    meter(step: step)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

	private func landscapeHandCueSlot(
		holdCue: WorkoutHoldCue?,
		cueStep: WorkoutStep?,
		countdown: Int,
		isComplete: Bool,
		isSkipCountdown: Bool,
		taskIndex: Int,
		selectedHandSide: WorkoutSide?,
		side: GripCueSide,
		usesSharedPairPreview: Bool = false
	) -> some View {
		ZStack {
			Color.clear
				.accessibilityHidden(true)
			if let holdCue, WorkoutLandscapeHandCuePolicy.showsHandCue(
				for: side == .left ? .left : .right,
				holdCue: holdCue,
				cueStep: cueStep,
				countdown: mountedCueCountdown(countdown),
				isComplete: isComplete,
				isSkipCountdown: isSkipCountdown,
				taskIndex: taskIndex,
				selectedHandSide: selectedHandSide
			) {
				GripHandCueCard(
					posture: holdCue.gripType,
					fingerConfiguration: holdCue.fingerConfiguration,
					side: side,
					usesSharedPairPreview: usesSharedPairPreview
				)
                .opacity(isInitialCountdown && countdown > 0 ? 0 : 1)
                .allowsHitTesting(!(isInitialCountdown && countdown > 0))
                    .accessibilityHidden(isInitialCountdown && countdown > 0)
			}
		}
		.frame(width: LandscapeLayout.sideCueSlotWidth)
		.frame(maxHeight: LandscapeLayout.normalCueRowHeight)
	}

    private func landscapeHeader(
        step: WorkoutStep,
        stepElapsed: TimeInterval,
        countdown: Int,
        canNavigate: Bool,
        isResting: Bool,
        isComplete: Bool
    ) -> some View {
        HStack(alignment: .center, spacing: 16) {
            if isComplete {
                Text("Session complete")
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .foregroundStyle(Color.hangInk)
            } else {
                routinePicker(step: step, canNavigate: canNavigate, includesTitle: true)
                Spacer(minLength: 12)
                phaseIndicator(step: step, countdown: countdown, isResting: isResting)
                WorkoutTimerView(
                    remaining: timerRemaining(step: step, stepElapsed: stepElapsed, countdown: countdown, isComplete: false),
                    compact: true,
                    isUntimed: step.requiresManualAdvance && countdown == 0
                )
                if planNeedsHandChoice {
                    handPreferenceMenu()
                }
            }
        }
    }

	private func landscapePreStartControls(
		step: WorkoutStep,
		cueStep: WorkoutStep?,
		isResting: Bool,
		isComplete: Bool,
		countdown: Int,
		monotonicTime: TimeInterval,
		canNavigate: Bool,
		currentStopwatchKey: WorkoutActivitySegmentKey?
	) -> some View {
		let presentation = WorkoutLandscapePreStartPresentation.content(
			for: step,
			upcomingStep: cueStep,
			countdown: countdown,
			isResting: isResting,
			isComplete: isComplete,
			currentStopwatchKey: currentStopwatchKey
		)
		return HStack(alignment: .center, spacing: 12) {
			if let cueCardContent = presentation.cueCardContent {
				cueCard(
					content: cueCardContent,
					step: step,
					isResting: isResting,
					compact: true
				)
				.frame(minWidth: 156, maxWidth: .infinity)
			}

			VStack(spacing: 6) {
				HStack(spacing: 10) {
					Spacer(minLength: 0)

					controlButton(isComplete: isComplete, countdown: countdown)
						.frame(maxWidth: 164)
					skipStepButton(step: step, canNavigate: canNavigate, compact: true)
				}

				if let stopwatchKey = presentation.stopwatchKey {
					stopwatchControl(for: stopwatchKey, at: monotonicTime, compact: true)
				}

				if countdown == 0, !isResting, !isComplete, step.action == .loadedLift {
					liftCompletionControl(for: step, sessionCanNavigate: canNavigate)
				}
                if countdown == 0, !isResting, !isComplete, !step.displayedRepTargets.isEmpty {
                    repetitionControls(for: step, canNavigate: canNavigate)
                }
			}
			.frame(maxWidth: 400)
			.layoutPriority(1)
		}
	}

    private func routinePicker(step: WorkoutStep, canNavigate: Bool, includesTitle: Bool = false) -> some View {
        Button {
            showsStepPicker = true
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Step \(step.number) of \(activeSteps.count)")
                        .font(.system(.footnote, design: .rounded, weight: .bold))
                        .foregroundStyle(Color.hangGreenDark)
                    if includesTitle {
                        Text(step.title)
                            .font(.system(.title2, design: .rounded, weight: .bold))
                            .foregroundStyle(Color.hangInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Image(systemName: "chevron.down")
                    .font(.system(.caption, weight: .bold))
                    .foregroundStyle(Color.hangGreenDark)
            }
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canNavigate)
        .accessibilityLabel(includesTitle
            ? "Step \(step.number) of \(activeSteps.count), \(step.title)"
            : "Step \(step.number) of \(activeSteps.count)")
        .accessibilityHint("Shows all steps")
        .accessibilityIdentifier("workout.routinePicker")
    }

    @ViewBuilder
    private func phaseIndicator(step: WorkoutStep, countdown: Int, isResting: Bool) -> some View {
        let title = rendererStartGate.isPending ? "Preparing" : countdown > 0 ? "Ready" : isResting ? "Rest" : intervalLabel(for: step)
        if rendererStartGate.isPending || countdown > 0 || step.title.caseInsensitiveCompare(title) != .orderedSame {
            Pill(
                title: title,
                tint: countdown > 0 ? Color.hangInk : isResting ? WorkoutPhase.rest.textTint : step.phase.textTint,
                fill: (countdown > 0 ? Color.warmUp : isResting ? Color.restBlue : step.phase.tint).opacity(0.19)
            )
        }
    }

    private func sessionHeader(
        step: WorkoutStep,
        stepElapsed: TimeInterval,
        elapsed: TimeInterval,
        countdown: Int,
        canNavigate: Bool,
        isResting: Bool,
        isComplete: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            if !isComplete {
                HStack {
                    routinePicker(step: step, canNavigate: canNavigate)
                    Spacer()
                    phaseIndicator(step: step, countdown: countdown, isResting: isResting)
                }

                if planNeedsHandChoice {
                    handPreferenceMenu()
                }
            }

            Text(WorkoutPresentationContent.title(step: step, isComplete: isComplete))
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
                .foregroundStyle(Color.hangInk)

            if !isComplete {
                if rendererStartGate.isPending {
                    Text("Preparing 3D views…")
                        .font(.subheadline)
                        .accessibilityIdentifier("workout.preparingRenderers")
                }
                if !step.isRestStep {
                    let labels = WorkoutStepFormatting.labels(
                        for: step,
                        taskIndex: taskCursor.index(for: step),
                        selectedHandSide: taskCursor.selectedSide(for: step)
                    ).filter { $0.caseInsensitiveCompare(intervalLabel(for: step)) != .orderedSame }
                    if !labels.isEmpty {
                        Text(labels.joined(separator: " • "))
                            .font(.system(.footnote, design: .rounded, weight: .bold))
                            .foregroundStyle(step.phase.textTint)
                    }
                }

                portraitTimerLabel(step: step, stepElapsed: stepElapsed, countdown: countdown, isComplete: false)
                ProgressView(value: min(elapsed, sessionDuration), total: sessionDuration)
                    .tint(Color.hangGreenDark)
            }
        }
    }

    private func portraitTimerLabel(
        step: WorkoutStep,
        stepElapsed: TimeInterval,
        countdown: Int,
        isComplete: Bool
    ) -> some View {
        WorkoutTimerView(remaining: timerRemaining(step: step, stepElapsed: stepElapsed, countdown: countdown, isComplete: isComplete),
            isUntimed: step.requiresManualAdvance && countdown == 0 && !isComplete)
    }

    private func timerRemaining(step: WorkoutStep, stepElapsed: TimeInterval, countdown: Int, isComplete: Bool) -> TimeInterval {
        isComplete ? 0 : countdown > 0 ? TimeInterval(countdown) : intervalRemaining(step: step, stepElapsed: stepElapsed)
    }

    private func cueCard(
        content: WorkoutCueCardContent,
        step: WorkoutStep,
        isResting: Bool,
        compact: Bool = false
    ) -> some View {
        WorkoutCueCard(
            rows: content.rows,
            title: content.title,
            tint: isResting && !compact ? WorkoutPhase.rest.textTint : step.phase.textTint,
            compact: compact
        )
    }

	private func controlGroup(
		step: WorkoutStep,
		isResting: Bool,
		isComplete: Bool,
		countdown: Int,
		monotonicTime: TimeInterval,
		canNavigate: Bool
	) -> some View {
        VStack(spacing: 10) {
			controlButton(isComplete: isComplete, countdown: countdown)

			if countdown == 0, !isResting, !isComplete, step.action == .loadedLift {
				liftCompletionControl(for: step, sessionCanNavigate: canNavigate)
			}
            if countdown == 0, !isResting, !isComplete, !step.displayedRepTargets.isEmpty {
                repetitionControls(for: step, canNavigate: canNavigate)
            }

            if countdown == 0, !isResting, !isComplete, let key = currentStopwatchKey(for: step) {
                stopwatchControl(for: key, at: monotonicTime)
            }

            if !isComplete {
                skipStepButton(step: step, canNavigate: canNavigate)
            }
		}
	}

	private func liftCompletionControl(
		for step: WorkoutStep,
		sessionCanNavigate: Bool
	) -> some View {
		let prescribed = step.repetitions ?? 0
		let completed = repProgress.results(for: step).first?.completed ?? liftCompletion.completedRepetitions(for: step)
		let unit = motherboardSettingsStore.forceUnit
		return VStack(spacing: 6) {
			HStack(spacing: 8) {
				Text("External load")
					.font(.system(.footnote, design: .rounded, weight: .bold))
					.foregroundStyle(Color.hangMuted)
				TextField(
					"0",
					value: loadedLiftExternalLoadBinding(for: step, unit: unit),
					format: .number.precision(.fractionLength(1))
				)
				.keyboardType(.numbersAndPunctuation)
				.multilineTextAlignment(.center)
				.frame(maxWidth: 100)
				.textFieldStyle(.roundedBorder)
				.accessibilityIdentifier("workout.loadedLiftExternalLoad")
				Text(unit.label)
					.font(.system(.footnote, design: .rounded, weight: .bold))
					.foregroundStyle(Color.hangMuted)
			}
			Text("\(completed) of \(prescribed) lifts complete")
				.font(.system(.footnote, design: .rounded, weight: .bold))
				.foregroundStyle(Color.hangMuted)
			Button("Complete lift") {
				liftCompletion.completeLift(for: step)
                if let target = step.displayedRepTargets.first {
                    repProgress.setValue(completed + 1, target: target, in: step)
                }
				saveCheckpoint()
			}
			.frame(maxWidth: .infinity)
			.font(.system(.subheadline, design: .rounded, weight: .bold))
			.foregroundStyle(Color.hangGreenDark)
			.padding(.vertical, 10)
			.background(Color.hangGreen.opacity(0.16), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
			.disabled(
				!WorkoutLiftCompletionPolicy.isEnabled(
					completedRepetitions: completed,
					prescribedRepetitions: prescribed,
					sessionCanNavigate: sessionCanNavigate
				)
			)
			.accessibilityIdentifier("workout.completeLift")
		}
	}

    private func repetitionControls(for step: WorkoutStep, canNavigate: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Reps").font(.footnote.bold()).foregroundStyle(.secondary)
            ForEach(step.displayedRepTargets) { target in
                if target.isOptional {
                    Toggle(target.title, isOn: Binding(
                        get: { repProgress.isSelected(target, in: step) },
                        set: { repProgress.select($0, target: target, in: step) }
                    ))
                    .font(.subheadline)
                    .accessibilityIdentifier("workout.repOption.\(target.id)")
                }
                if repProgress.isSelected(target, in: step) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(target.title).font(.subheadline.bold())
                            Text(target.targetLabel.map { "Target: \($0)" } ?? "No prescribed count")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        TextField("Reps", value: Binding<Int?>(
                            get: { repProgress.value(for: target, in: step) },
                            set: { repProgress.setValue($0, target: target, in: step) }
                        ), format: .number)
                        .keyboardType(.numberPad)
                        .focused($focusedRepField, equals: "\(step.id).\(target.id)")
                        .multilineTextAlignment(.center)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 82)
                        .accessibilityLabel("Reps, \(target.title)")
                        .accessibilityIdentifier("workout.actualReps.\(target.id)")
                    }
                }
            }
            if !step.requiresManualAdvance && !step.restsAfterCompletion {
                Button("Record reps") { repProgress.confirm(step); saveCheckpoint() }
                    .disabled(!canNavigate || !repProgress.canConfirm(step))
                    .accessibilityIdentifier("workout.recordReps")
            }
            if !repProgress.canConfirm(step) {
                Text("Enter zero or more completed reps to continue.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .disabled(!canNavigate)
        .padding(12)
        .background(Color.hangGreen.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
    }

	private func loadedLiftExternalLoadBinding(
		for step: WorkoutStep,
		unit: MotherboardForceUnit
	) -> Binding<Double> {
		Binding(
			get: {
				unit.value(fromKilogramsForce: liftCompletion.externalLoadKGF(for: step) ?? 0)
			},
			set: { displayedValue in
				liftCompletion.setExternalLoadKGF(
					unit.kilogramsForce(fromDisplayedForce: displayedValue),
					for: step
				)
			}
		)
	}

    private func skipStepButton(step: WorkoutStep, canNavigate: Bool, compact: Bool = false) -> some View {
        let isCycleWork = step.restsAfterCompletion && !cycleCompletion.isResting(step,
            at: elapsedInStep(at: currentElapsed(at: WorkoutClock.continuousTime)))
        return WorkoutSkipControl(
            stepLabel: "\(step.number): \(step.title)",
            isEnabled: canNavigate && (step.isRestStep || repProgress.canConfirm(step)),
            compact: compact,
            title: isCycleWork ? "Done — rest" : step.requiresManualAdvance
                ? (step.id == activeSteps.last?.id ? "Finish" : "Next step") : "Skip step",
            action: { isCycleWork ? completeCycleWork(step) : skipCurrentStep() }
        )
    }

    @ViewBuilder
    private func controlButton(isComplete: Bool, countdown: Int) -> some View {
        if rendererStartGate.isPending {
            Button {
                cancelPendingCountdownArm()
                audioCoach.stop()
            } label: {
                Label("Cancel preparation", systemImage: "xmark")
                    .frame(maxWidth: .infinity)
                    .font(.system(.callout, design: .rounded, weight: .bold))
                    .foregroundStyle(Color.hangInk)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 16)
                    .background(Color.hangGreen, in: RoundedRectangle(cornerRadius: 17))
            }
            .buttonStyle(.plain)
        } else {
        WorkoutPrimaryControl(
            isComplete: isComplete,
            countdown: countdown,
            isRunning: sessionState.activeStartUptime != nil,
            isFirstStart: WorkoutSessionPolicy.isFirstStart(routineStartedAt: sessionState.routineStartedAt)
        ) {
            if isComplete {
                completeSession()
            } else {
                // Resolve countdown cancellation or pause at tap time: the
                // rendered countdown may have expired since this frame.
                toggleRunning()
            }
        }
        }
    }

    private func stopwatchControl(
        for key: WorkoutActivitySegmentKey,
        at monotonicTime: TimeInterval,
        compact: Bool = false
    ) -> some View {
        let stopwatch = stopwatches[key] ?? WorkoutStopwatch()
        return WorkoutStopwatchControl(
            stopwatch: stopwatch,
            elapsed: stopwatch.elapsed(at: monotonicTime) ?? 0,
            compact: compact
        ) {
            toggleStopwatch(for: key, at: WorkoutClock.continuousTime)
        }
    }

	private func handPreferenceMenu() -> some View {
		Menu {
			handPreferenceMenuButton(.left, title: "Left hand", accessibilityID: "handSide.left")
			handPreferenceMenuButton(.right, title: "Right hand", accessibilityID: "handSide.right")
			handPreferenceMenuButton(.alternate, title: "Alternate hands", accessibilityID: "handSide.alternate")
			handPreferenceMenuButton(
				.both,
				title: HandChoiceCopy.bothHandsTitle(boardIsOneHanded: boardIsOneHanded),
				accessibilityID: "handSide.both",
				disabled: !bothHandsResolvable,
				hint: HandChoiceCopy.bothHandsHint(boardIsOneHanded: boardIsOneHanded)
			)
		} label: {
			HStack(spacing: 6) {
				Image(systemName: "hand.raised")
				Text(handChoiceLabel)
			}
			.font(.system(.footnote, design: .rounded, weight: .bold))
			.foregroundStyle(Color.hangGreenDark)
		}
		.disabled(!WorkoutSessionPolicy.isFirstStart(routineStartedAt: sessionState.routineStartedAt))
		.accessibilityLabel("Hand choice, \(handChoiceLabel)")
		.accessibilityIdentifier("workout.handPicker")
	}

	@ViewBuilder
	private func handPreferenceMenuButton(
		_ preference: WorkoutSessionHandPreference,
		title: String,
		accessibilityID: String,
		disabled: Bool = false,
		hint: String? = nil
	) -> some View {
		let button = Button {
			applyHandPreference(preference)
		} label: {
			if handPreference == preference {
				Label(title, systemImage: "checkmark")
			} else {
				Text(title)
			}
		}
		.disabled(disabled)
		.accessibilityIdentifier(accessibilityID)

		if let hint {
			button.accessibilityHint(Text(hint))
		} else {
			button
		}
	}

	private var handChoiceLabel: String {
		switch handPreference {
		case .left: "Left hand"
		case .right: "Right hand"
		case .alternate: "Alternate hands"
		case .both, .none: HandChoiceCopy.bothHandsTitle(boardIsOneHanded: boardIsOneHanded)
		}
	}

	private func applyHandPreference(_ preference: WorkoutSessionHandPreference) {
		handPreference = preference
		sessionSteps = WorkoutSessionHandResolver.sessionSteps(
			from: plan.steps,
			preference: preference,
			boardIsOneHanded: boardIsOneHanded
		)
		initializeStopwatches()
	}

	private func resolvedHandSide(for step: WorkoutStep) -> WorkoutSide? {
		if let selectedTaskSide = taskCursor.selectedSide(for: step) {
			return selectedTaskSide
		}
		if step.side == .left || step.side == .right {
			return step.side
		}
		return handPreference?.selectedHandSide
	}

    private func toggleRunning() {
		if initialWeight.source == .sensor,
		   sessionState.activeStartUptime == nil {
			bindOriginalSensorSessionIfNeeded()
		}
		if sessionState.activeStartUptime == nil,
		   WorkoutSessionPolicy.isFirstStart(routineStartedAt: sessionState.routineStartedAt),
		   planNeedsHandChoice,
		   handPreference == nil {
			applyHandPreference(
				WorkoutSessionHandResolver.defaultPreference(plan: plan, board: board)
			)
		}
		let monotonicTime = WorkoutClock.continuousTime
		activityProgress.capture(sessionState, planDuration: sessionDuration, at: monotonicTime)
		if rendererStartGate.isPending || pendingCountdownStart != nil || countdownArmTask != nil {
            let shouldPause = WorkoutSessionPolicy.shouldPauseAfterCancellingPendingCountdown(
                kind: pendingCountdownStart?.kind,
                isRunning: sessionState.activeStartUptime != nil
            )
			countdownArmTask?.cancel()
			countdownArmTask = nil
			pendingCountdownStart = nil
            rendererStartGate.cancel()
			audioCoach.stop()
            guard shouldPause else { return }
		}
		if sessionState.activeStartUptime != nil {
			if countdownRemaining(at: monotonicTime) > 0 {
				rendererStartGate.cancel()
				sessionState.cancelCountdown(at: monotonicTime)
				audioCoach.stop()
				return
			}
			recorder.pause(at: currentElapsed(at: monotonicTime))
			pauseStopwatches(at: monotonicTime)
			sessionState.toggleRunning(uptime: monotonicTime)
			audioCoach.stop()
			if sessionState.routineStartedAt != nil { saveCheckpoint(at: monotonicTime) }
		} else if needsWorkoutPreparation {
			showsWorkoutPreparation = true
		} else {
			let isFirstStart = WorkoutSessionPolicy.isFirstStart(
				routineStartedAt: sessionState.routineStartedAt
			)
			if isFirstStart {
				motherboardMeasurementCollector.reset()
				requestCountdownStart(.initial)
				return
			}
			sessionState.toggleRunning(
				uptime: monotonicTime,
				now: nil
			)
			if sessionState.routineStartedAt != nil { saveCheckpoint(at: monotonicTime) }
		}
    }

	private func requestCountdownStart(_ countdown: PendingCountdownStart) {
        if countdown == .initial, !rendererStartGate.requestFirstStart() { return }
        guard scenePhase == .active else {
            beginVisibleCountdown(countdown, at: WorkoutClock.continuousTime)
            return
        }
		if audioCuesEnabled,
		   WorkoutSessionPolicy.shouldPrepareCountdownAudio(
			preparationState: audioCoach.countdownPreparationState
		   ) {
			audioCoach.prepareCountdownAudio()
		}
		if audioCuesEnabled,
		   WorkoutSessionPolicy.shouldDeferCountdownStart(
			isFirstStart: countdown == .initial,
			preparationState: audioCoach.countdownPreparationState
		   ) {
			pendingCountdownStart = countdown
			return
		}

		let now = WorkoutClock.continuousTime
		guard audioCuesEnabled, audioCoach.countdownPreparationState == .ready else {
			beginVisibleCountdown(countdown, at: now)
			return
		}

		let armUptime = now + WorkoutSessionPolicy.countdownAudioArmLead(
			environment: ProcessInfo.processInfo.environment
		)
		let targetElapsed: TimeInterval
		switch countdown {
		case .initial:
			targetElapsed = 0
		case .skip(let elapsed):
			targetElapsed = elapsed
		}
		let schedule = CountdownAudioSchedule(remainingFrom: "3")
			.appendingShortIntervals(
				WorkoutCountdownIntervalPolicy.shortIntervals(
					in: activeSteps,
					startingAt: targetElapsed
				),
				startingAt: 3
			)
		_ = audioCoach.startCountdown(schedule, startUptime: WorkoutClock.audioUptime(for: armUptime))
		countdownArmTask?.cancel()
        pendingCountdownStart = countdown
		countdownArmTask = Task { @MainActor in
			do {
				try await Task.sleep(for: .seconds(max(0, armUptime - WorkoutClock.continuousTime)))
			} catch {
				return
			}
			guard !Task.isCancelled else { return }
			countdownArmTask = nil
            pendingCountdownStart = nil
			beginVisibleCountdown(countdown, at: armUptime)
		}
	}

	private func beginVisibleCountdown(
		_ countdown: PendingCountdownStart,
		at armUptime: TimeInterval
	) {
        // Audio and the destination clock are scheduled from armUptime. A late
        // MainActor wake must not also count that countdown as the previous step.
        let captureUptime = min(WorkoutClock.continuousTime, armUptime)
        activityProgress.capture(sessionState, planDuration: sessionDuration, at: captureUptime)
        recorder.pause(at: currentElapsed(at: captureUptime))
		switch countdown {
		case .initial:
            rendererStartGate.finishPreparation()
			sessionState.toggleRunning(uptime: armUptime, now: Date())
		case .skip(let targetElapsed):
			sessionState.startSkipCountdown(to: targetElapsed, at: armUptime)
		}
	}

    private func requestEndConfirmation() {
        let monotonicTime = WorkoutClock.continuousTime
        endSessionDate = Date()
        endSessionRunningStopwatches = Set(stopwatches.compactMap { key, stopwatch in
            stopwatch.isRunning ? key : nil
        })
        if let pendingCountdownStart {
            endSessionResume = .countdown(pendingCountdownStart)
        } else if sessionState.countdownRemaining(at: monotonicTime) > 0 {
            endSessionResume = .countdown(sessionState.countdownKind == .skip
                ? .skip(targetElapsed: sessionState.pausedElapsed) : .initial)
        } else if rendererStartGate.isPending || countdownArmTask != nil {
            endSessionResume = .countdown(.initial)
        } else {
            endSessionResume = sessionState.activeStartUptime == nil ? .paused : .running
        }
        pauseForInterruption(at: monotonicTime)
        showEndConfirmation = true
    }

    private func keepTraining() {
        guard scenePhase == .active else { return }
        switch endSessionResume {
        case .paused: break
        case .running: toggleRunning()
        case .countdown(let countdown): requestCountdownStart(countdown)
        }
        let monotonicTime = WorkoutClock.continuousTime
        for key in endSessionRunningStopwatches {
            stopwatches[key]?.start(at: monotonicTime)
        }
        endSessionRunningStopwatches = []
        endSessionDate = nil
    }

    private func saveEndedSession() {
        let monotonicTime = WorkoutClock.continuousTime
        let elapsed = currentElapsed(at: monotonicTime)
        let recordedAt = endSessionDate ?? Date()
        guard hasRecordedActivity, let startedAt = sessionState.routineStartedAt,
              startedAt < recordedAt else { return }
        finalizeRoutine(monotonicTime: monotonicTime, elapsed: elapsed,
                        recordedAt: recordedAt, presentsSummary: false)
        if let completedSession { save(completedSession) }
    }

	private func endSession() {
		guard clearCheckpoint() else { return }
		cancelPendingCountdownArm()
		interruptRecorderIfNeeded()
        finalizeAllStopwatches(at: WorkoutClock.continuousTime)
		sessionState.activeStartUptime = nil
		audioCoach.stop()
        dismiss()
    }

	private func pauseForInterruption(at monotonicTime: TimeInterval = WorkoutClock.continuousTime) {
		activityProgress.capture(sessionState, planDuration: sessionDuration, at: monotonicTime)
		cancelPendingCountdownArm()
		pauseStopwatches(at: monotonicTime)
		guard sessionState.activeStartUptime != nil else {
			audioCoach.stop()
			return
		}
		if countdownRemaining(at: monotonicTime) == 0 {
			recorder.pause(at: currentElapsed(at: monotonicTime))
		}
		sessionState.pauseForInterruption(at: monotonicTime)
		audioCoach.stop()
		saveCheckpoint(at: monotonicTime)
	}

	private func completeSession() {
		cancelPendingCountdownArm()
		finalizeRoutine(monotonicTime: WorkoutClock.continuousTime)
		if let completedSession {
			summarySession = completedSession
		}
		audioCoach.stop()
	}

	private func cancelPendingCountdownArm() {
        rendererStartGate.cancel()
		countdownArmTask?.cancel()
		countdownArmTask = nil
		pendingCountdownStart = nil
	}

	@ViewBuilder
	private func meter(step: WorkoutStep) -> some View {
		if isRecovering, initialWeight.source == .sensor,
		   let originalDeviceID, let originalProfile,
		   motherboardBluetoothService.state == .streaming,
		   (motherboardBluetoothService.connectedDeviceID != originalDeviceID
			|| motherboardBluetoothService.connectedProfile != originalProfile)
		{
			VStack(spacing: 8) {
				Text("A different scale is connected. Disconnect it, then reconnect the scale used for this workout.")
					.font(.system(.footnote, design: .rounded, weight: .medium))
					.foregroundStyle(Color.hangMuted)
					.multilineTextAlignment(.center)
				Button("Disconnect scale") { motherboardBluetoothService.disconnect() }
					.buttonStyle(.bordered)
					.accessibilityIdentifier("workout.sensor.disconnectWrongDevice")
			}
		} else if canReconnectRecoveredSensor {
			Button {
				if let originalProfile { motherboardBluetoothService.connect(profile: originalProfile) }
			} label: {
				Label("Reconnect scale", systemImage: "arrow.clockwise")
			}
			.buttonStyle(.borderedProminent)
			.accessibilityIdentifier("workout.sensor.reconnect")
		} else {
			MotherboardMeterView(
				measurement: motherboardBluetoothService.isMeasurementEligibleForBoundSession
					&& !motherboardBluetoothService.isTaring
					? motherboardBluetoothService.latestMeasurement : nil,
				measurementUpdates: motherboardBluetoothService.timedMeasurementUpdates
					.filter { _ in motherboardBluetoothService.isMeasurementEligibleForBoundSession && !motherboardBluetoothService.isTaring }
					.map { Optional($0.measurement) }
					.eraseToAnyPublisher(),
				peakLoadKGF: recorder.currentStepID == step.id ? recorder.currentPeakLoadKGF : nil,
				actualLoadedTime: recorder.currentStepID == step.id ? recorder.currentLoadedDuration : 0,
				plannedActiveDuration: step.activeDuration,
				bodyweightKGF: bodyweightKGF,
				unit: motherboardSettingsStore.forceUnit,
				state: motherboardBluetoothService.state,
				thresholdKGF: motherboardSettingsStore.thresholdKGF
			)
			.overlay(alignment: .bottom) {
				if motherboardBluetoothService.requiresSoftwareTare,
				   motherboardBluetoothService.state == .streaming,
				   motherboardBluetoothService.connectedDeviceID == originalDeviceID,
				   motherboardBluetoothService.connectedProfile == originalProfile {
					Button(motherboardBluetoothService.isTaring ? "Taring scale…" : "Zero scale") {
						motherboardBluetoothService.tare()
					}
					.buttonStyle(.borderedProminent)
					.disabled(motherboardBluetoothService.isTaring)
					.accessibilityIdentifier("workout.sensor.zeroScale")
					.padding(.bottom, 8)
				}
			}
		}
	}

	private var canReconnectRecoveredSensor: Bool {
		guard isRecovering, initialWeight.source == .sensor,
		      originalDeviceID != nil, originalProfile != nil else { return false }
		switch motherboardBluetoothService.state {
		case .idle, .disconnected, .failed: return true
		default: return false
		}
	}

	private func consume(_ measurement: MotherboardMeasurement, at sampleContinuous: TimeInterval, projectedElapsed: TimeInterval) {
		guard countdownRemaining(at: sampleContinuous) == 0,
			  WorkoutSessionPolicy.isMeasurementEligible(
				routineStartedAt: sessionState.routineStartedAt,
              measurementTimestamp: measurement.timestamp
              ) else { return }

		guard projectedElapsed < sessionDuration else { return }
		let currentStep = step(at: projectedElapsed)
		guard !currentStep.isRestStep, !currentStep.isGeneralActivity,
			  !isRestInterval(step: currentStep, stepElapsed: elapsedInStep(at: projectedElapsed)) else { return }

		recorder.consume(
			measurement,
			stepID: currentStep.id,
			plannedActiveDuration: currentStep.activeDuration,
			workoutElapsed: projectedElapsed,
			stepStartElapsed: stepStartElapsed(at: projectedElapsed),
			isActive: true
		)
	}

	private func capture(_ measurement: MotherboardMeasurement, at sampleContinuous: TimeInterval) {
		guard motherboardBluetoothService.connectedProfile == .motherboard else { return }
		motherboardMeasurementCollector.capture(
			measurement,
			startedAt: sessionState.routineStartedAt,
			countdownRemaining: countdownRemaining(at: sampleContinuous),
			workoutElapsed: currentElapsed(at: sampleContinuous),
			planDuration: sessionDuration
		)
	}

	private func finalizeRoutine(
        monotonicTime: TimeInterval = WorkoutClock.continuousTime,
        elapsed: TimeInterval? = nil,
        recordedAt: Date = Date(),
        presentsSummary: Bool = true
    ) {
		guard !didComplete else { return }
		activityProgress.capture(sessionState, planDuration: sessionDuration, at: monotonicTime)
		didComplete = true
		let correctedMonotonicTime = WorkoutSessionAutomaticOverrun.correctedEndUptime(
			at: monotonicTime,
			activeStartUptime: sessionState.activeStartUptime,
			pausedElapsed: sessionState.pausedElapsed,
			elapsedLimit: sessionState.elapsedLimit(planDuration: sessionDuration),
			planDuration: sessionDuration,
			isAutomaticFinalize: elapsed == nil
		)
		let recordingElapsed = elapsed ?? currentElapsed(at: correctedMonotonicTime)
		completedStopwatchDurations = WorkoutStopwatchLifecycle.finalizeAndSnapshotStopwatches(
			at: correctedMonotonicTime,
			in: &stopwatches
		)
		completedRecordingElapsed = recordingElapsed
        completedActivityIntervals = activityProgress.intervals
        var stepStart: TimeInterval = 0
        let recordingSteps = activeSteps.filter { step in
            defer { stepStart += step.timelineDuration }
            return WorkoutActivityProgress.duration(
                in: stepStart..<(stepStart + step.timelineDuration), intervals: activityProgress.intervals
            ) > 0 || completedStopwatchDurations.contains { key, duration in
                key.stepID == step.id && duration > 0
            } || liftCompletion.completedRepetitions(for: step) > 0 || !repProgress.results(for: step).isEmpty
                || recorder.recordedWorkStepIDs.contains(step.id)
        }
		recorder.pause(at: recordingElapsed)

		let completedMeasurements = Dictionary(
			uniqueKeysWithValues: recorder.finish(at: recordingElapsed).map { ($0.stepID, $0) }
		)
		// Session steps already carry resolved handUse/side (left/right/both/alternate expansion).
		let steps = recordingSteps.map { step in
			let measurement = completedMeasurements[step.id] ?? WorkoutStepMeasurement(
				stepID: step.id,
				plannedActiveDuration: step.activeDuration,
				intervals: [],
				peakLoadKGF: nil,
				sampleCount: 0,
				status: .unmeasured
			)
			return WorkoutStepMeasurement(
				stepID: measurement.stepID,
				plannedActiveDuration: step.restsAfterCompletion ? 0 : measurement.plannedActiveDuration,
				intervals: measurement.intervals,
				peakLoadKGF: measurement.peakLoadKGF,
				sampleCount: measurement.sampleCount,
				status: measurement.status,
				handUse: step.handUse,
				side: step.side,
				action: step.action,
				repetitions: step.repetitions,
				completedRepetitions: step.action == .loadedLift
					? (repProgress.results(for: step).first?.completed ?? liftCompletion.completedRepetitions(for: step))
					: nil,
				externalLoadKGF: step.action == .loadedLift
					? liftCompletion.externalLoadKGF(for: step)
					: step.externalLoadKGF,
				isRest: step.isRestStep,
				isGeneralActivity: step.isGeneralActivity,
                repResults: repProgress.results(for: step),
                cycleWorkEnd: cycleCompletion.workEndByStepID[step.id],
                cycleRestDuration: step.restsAfterCompletion ? activityProgress.cycleRestDurations[step.id, default: 0] : nil,
                cycleDuration: step.restsAfterCompletion ? step.duration : nil
			)
		}
		let startDate = sessionState.routineStartedAt ?? recordedAt.addingTimeInterval(-recordingElapsed)
		let endDate = WorkoutSessionPolicy.completedWorkoutInterval(
			sessionStartedAt: startDate,
			recordedAt: recordedAt.addingTimeInterval(correctedMonotonicTime - monotonicTime)
		).end
		let session = WorkoutSessionRecord(
			id: checkpointID,
			planID: plan.id,
			planTitle: plan.title,
			recordedAt: recordedAt,
			startDate: startDate,
			endDate: endDate,
			motherboardIdentifier: initialWeight.source == .sensor ? originalDeviceID?.uuidString : nil,
			batteryValue: initialWeight.source == .sensor ? motherboardBluetoothService.batteryValue : nil,
			steps: steps,
			stepTitles: recordingSteps.map(\.title),
			forceSensorProfile: WorkoutSessionPolicy.recordedForceSensorProfile(
				source: initialWeight.source,
				connectedProfile: originalProfile,
				configuredProfile: motherboardSettingsStore.forceSensorProfile
			),
			bodyweightKGF: initialWeight.source == .sensor ? bodyweightKGF : nil,
			initialWeight: initialWeight,
			loadAdjustmentKGF: 0,
			loadAdjustmentDisplayUnit: motherboardSettingsStore.loadAdjustmentUnit,
			motherboardMeasurements: initialWeight.source == .sensor
				? motherboardMeasurementCollector.measurements
				: [],
			motherboardMeasurementsTruncated: initialWeight.source == .sensor
				&& motherboardMeasurementCollector.didTruncate
		)
		completedSession = session
		if presentsSummary { summarySession = session }
		saveCheckpoint(at: monotonicTime)
	}

	private func configureRecorder() {
		guard sessionState.activeStartUptime == nil, sessionState.pausedElapsed == 0, !didComplete else { return }
		let profile = originalProfile
			?? motherboardBluetoothService.connectedProfile
			?? motherboardSettingsStore.forceSensorProfile
		recorder = MotherboardWorkoutRecorder(configuration: .init(
			thresholdKGF: motherboardSettingsStore.thresholdKGF
		), streamGapTimeout: FreeformWorkout.recordingGapTimeout(for: profile))
	}

	/// Binds guided ingestion to the original sensor when a session is
	/// starting on an already-connected device. The original identity is
	/// preserved in @State even if the device later disconnects.
	private func bindOriginalSensorSessionIfNeeded() {
		guard originalDeviceID == nil,
			  let deviceID = motherboardBluetoothService.connectedDeviceID,
			  let profile = motherboardBluetoothService.connectedProfile else { return }
		originalDeviceID = deviceID
		originalProfile = profile
		motherboardBluetoothService.bindSession(deviceID: deviceID, profile: profile)
		configureRecorder()
	}

	/// Clears the service session binding; the view teardown path.
	private func clearSensorSessionBinding() {
		motherboardBluetoothService.clearSessionBinding()
	}

	private var needsWorkoutPreparation: Bool {
		initialWeight.source == .sensor && MotherboardWorkoutPreparation.requiresPreparation(
			isInitialStart: sessionState.activeStartUptime == nil
				&& sessionState.pausedElapsed == 0
				&& !didCompleteWorkoutPreparation,
			isStreaming: motherboardBluetoothService.state == .streaming
		)
	}

	private var isScaleTrackingReady: Bool {
		WorkoutSessionPolicy.isScaleTrackingReady(
			source: initialWeight.source,
			didCompleteInitialPreparation: didCompleteWorkoutPreparation
		)
	}

	private func save(_ session: WorkoutSessionRecord) {
		guard !didSaveSession, !isSavingSession, completedSession?.id == session.id else { return }
		isSavingSession = true
		store.markSessionComplete(
			plan,
			board: board,
			stopwatchDurations: completedStopwatchDurations,
			startDate: session.startDate,
			endDate: session.endDate,
			handPreference: planNeedsHandChoice ? handPreference : nil,
			sessionSteps: planNeedsHandChoice ? sessionSteps : nil,
			performedTaskIndicesByStepID: taskCursor.performedTaskIndicesByStepID,
			selectedTaskSidesByStepID: taskCursor.selectedTaskSidesByStepID,
			session: session,
            elapsed: completedRecordingElapsed,
			activityIntervals: completedActivityIntervals,
			onLocalSave: { succeeded in
				isSavingSession = false
				guard !checkpointClosed, completedSession?.id == session.id else { return }
				guard succeeded else {
					checkpointError = "The session could not be saved. Try again to keep it in history."
					summarySession = session
					saveCheckpoint()
					return
				}
				guard clearCheckpoint() else { return }
				didSaveSession = true
				summarySession = nil
				dismiss()
			}
		)
	}

	private func discard(_ session: WorkoutSessionRecord) {
		guard completedSession?.id == session.id else { return }
		guard clearCheckpoint() else { return }
		summarySession = nil
		completedSession = nil
		sessionState = WorkoutSessionState()
		audioCoach.stop()
		dismiss()
	}

	private func saveCheckpoint(at uptime: TimeInterval = WorkoutClock.continuousTime) {
		guard !checkpointClosed else { return }
		lastCheckpointUptime = uptime
		let snapshot = GuidedWorkoutCheckpoint(
			id: checkpointID,
			plan: plan,
			boardID: board.id,
			initialWeight: initialWeight,
			sessionState: sessionState,
			activityProgress: activityProgress,
			handPreference: handPreference,
			sessionSteps: sessionSteps,
			taskCursor: taskCursor,
			liftCompletion: liftCompletion,
			repProgress: repProgress,
			cycleCompletion: cycleCompletion,
			stopwatches: stopwatches,
			bodyweightKGF: bodyweightKGF,
			recorder: recorder,
			motherboardMeasurementCollector: motherboardMeasurementCollector,
			originalDeviceID: originalDeviceID,
			originalProfile: originalProfile,
			completedSession: completedSession,
			completedRecordingElapsed: completedRecordingElapsed,
			completedActivityIntervals: completedActivityIntervals,
			completedStopwatchDurations: completedStopwatchDurations
		).paused(at: uptime, planDuration: sessionDuration)
		guard snapshot.sessionState.routineStartedAt != nil || snapshot.completedSession != nil else { return }
		WorkoutCheckpointStore.shared.save(.guided(snapshot)) { result in
			guard !checkpointClosed, checkpointID == snapshot.id else { return }
			if case .failure(let error) = result { checkpointError = error.localizedDescription }
		}
	}

	private func clearCheckpoint() -> Bool {
		guard !checkpointClosed else { return true }
		do {
			try WorkoutCheckpointStore.shared.clear(id: checkpointID)
			checkpointClosed = true
			return true
		} catch {
			checkpointError = error.localizedDescription
			return false
		}
	}

	private func interruptRecorderForSensorLoss() {
		guard isScaleTrackingReady else { return }
		let monotonicTime = sessionState.lastAcceptedMeasurementUptime ?? WorkoutClock.continuousTime
		sessionState.resetMeasurementAcceptance(after: monotonicTime)
		guard sessionState.activeStartUptime != nil,
			  countdownRemaining(at: monotonicTime) == 0,
			  !didComplete else { return }

		let elapsed = currentElapsed(at: monotonicTime)
		let currentStep = step(at: elapsed)
		guard !currentStep.isRestStep,
			  !isRestInterval(step: currentStep, stepElapsed: elapsedInStep(at: elapsed)) else { return }

		recorder.interrupt(
			stepID: currentStep.id,
			plannedActiveDuration: currentStep.activeDuration,
			stepStartElapsed: stepStartElapsed(at: elapsed),
			at: elapsed
		)
	}

	private func interruptRecorderIfNeeded() {
		guard isScaleTrackingReady else { return }
		let monotonicTime = WorkoutClock.continuousTime
		let hasStartedActiveWork = sessionState.activeStartUptime != nil && countdownRemaining(at: monotonicTime) == 0
		let hasElapsedWork = currentElapsed(at: monotonicTime) > 0
		guard !didComplete, !didInterruptRecorder, hasStartedActiveWork || hasElapsedWork else { return }
		recorder.interrupt(at: currentElapsed(at: monotonicTime))
		didInterruptRecorder = true
	}

    private func liveActivityWindow(at uptime: TimeInterval) -> WorkoutLiveActivityWindow? {
        guard !didComplete else { return nil }
        return sessionState.liveActivityWindow(in: timeline, at: uptime)
    }

    private func currentElapsed(at uptime: TimeInterval) -> TimeInterval {
        sessionState.currentElapsed(planDuration: sessionDuration, at: uptime)
    }

    private var hasRecordedActivity: Bool {
        let uptime = WorkoutClock.continuousTime
        return activityProgress.hasActivity || !recorder.recordedWorkStepIDs.isEmpty || stopwatches.values.contains {
            ($0.elapsed(at: uptime) ?? 0) > 0
        } || activeSteps.contains { liftCompletion.completedRepetitions(for: $0) > 0 || !repProgress.results(for: $0).isEmpty }
    }

    private func countdownRemaining(at uptime: TimeInterval) -> Int {
        sessionState.countdownRemaining(at: uptime)
    }

    private func step(at elapsed: TimeInterval) -> WorkoutStep {
        guard let step = timeline.step(at: elapsed) ?? activeSteps.last else {
            preconditionFailure("A workout session requires at least one step.")
        }
        return step
    }

    private func elapsedInStep(at elapsed: TimeInterval) -> TimeInterval {
        timeline.elapsedInStep(at: elapsed)
    }

    private func canNavigate(at uptime: TimeInterval) -> Bool {
        sessionState.canNavigate(planDuration: sessionDuration, at: uptime)
    }

    private func seek(to targetElapsed: TimeInterval, at uptime: TimeInterval) {
        activityProgress.capture(sessionState, planDuration: sessionDuration, at: uptime)
        cycleCompletion.restart(from: targetElapsed, in: timeline)
        sessionState.cycleRestWindows = sessionState.cycleRestWindows.filter { id, _ in
            (timeline.startOffset(for: id) ?? targetElapsed) < targetElapsed
        }
        recorder.pause(at: currentElapsed(at: uptime))
        sessionState.seek(to: targetElapsed, planDuration: sessionDuration, at: uptime)
        audioCoach.stop()
        saveCheckpoint(at: uptime)
    }

    private func jump(to step: WorkoutStep) {
        let monotonicTime = WorkoutClock.continuousTime
        guard canNavigate(at: monotonicTime) else { return }

        let elapsed = currentElapsed(at: monotonicTime)
        guard let target = timeline.selectionTarget(for: step.id, at: elapsed) else { return }
		finalizeCurrentStopwatch(at: monotonicTime)
		seek(to: target, at: monotonicTime)
    }

    private func skipCurrentStep() {
        let monotonicTime = WorkoutClock.continuousTime
        guard let decision = sessionState.skipDecision(
            timeline: timeline, planDuration: sessionDuration, at: monotonicTime
        ) else { return }
        let elapsed = currentElapsed(at: monotonicTime)
        let current = step(at: elapsed)
        if current.requiresManualAdvance { repProgress.confirm(current) }
        focusedRepField = nil
        if current.requiresManualAdvance,
           let offset = timeline.startOffset(for: current.id) {
            activityProgress.completeManualStep(at: offset)
        }
        finalizeCurrentStopwatch(at: monotonicTime)
        audioCoach.stop()
        switch decision {
        case .seek(let target):
            seek(to: target, at: monotonicTime)
        case .countdown(let target):
            requestCountdownStart(.skip(targetElapsed: target))
        }
    }

    private func completeCycleWork(_ step: WorkoutStep) {
        let uptime = WorkoutClock.continuousTime
        let elapsed = currentElapsed(at: uptime)
        guard canNavigate(at: uptime), repProgress.canConfirm(step),
              let restWindow = WorkoutCycleCompletion.restWindow(for: step, in: timeline, at: elapsed)
        else { return }
        activityProgress.capture(sessionState, planDuration: sessionDuration, at: uptime)
        repProgress.confirm(step)
        focusedRepField = nil
        cycleCompletion.complete(step, at: elapsedInStep(at: elapsed))
        sessionState.cycleRestWindows[step.id] = restWindow
        finalizeCurrentStopwatch(at: uptime)
        recorder.pause(at: elapsed)
        audioCoach.stop()
		saveCheckpoint(at: uptime)
    }

	private func stepStartElapsed(at elapsed: TimeInterval) -> TimeInterval {
		var cursor: TimeInterval = 0
        for step in activeSteps {
            if elapsed < cursor + step.timelineDuration {
                return cursor
            }
            cursor += step.timelineDuration
		}
		return max(0, cursor - (activeSteps.last?.timelineDuration ?? 0))
	}
	private func initializeStopwatches() {
		sessionState.manualStepStartOffsets = timeline.manualStepStartOffsets
		for step in activeSteps {
			for (index, segment) in step.segments.enumerated() where segment.kind == .work && segment.timing == .stopwatch {
				let key = WorkoutActivitySegmentKey(stepID: step.id, segmentIndex: index)
				if stopwatches[key] == nil { stopwatches[key] = WorkoutStopwatch() }
			}
		}
	}

	private func currentStopwatchKey(for step: WorkoutStep) -> WorkoutActivitySegmentKey? {
		let keys = step.segments.enumerated().compactMap { index, segment -> WorkoutActivitySegmentKey? in
			guard segment.kind == .work, segment.timing == .stopwatch else { return nil }
			return WorkoutActivitySegmentKey(stepID: step.id, segmentIndex: index)
		}
		return keys.first(where: { !(stopwatches[$0]?.isFinalized ?? false) }) ?? keys.last
	}

	private func toggleStopwatch(for key: WorkoutActivitySegmentKey, at monotonicTime: TimeInterval) {
		guard var stopwatch = stopwatches[key], !stopwatch.isFinalized else { return }
		if stopwatch.isRunning {
			stopwatch.pause(at: monotonicTime)
		} else {
			stopwatch.start(at: monotonicTime)
		}
		stopwatches[key] = stopwatch
		saveCheckpoint(at: monotonicTime)
	}

	private func pauseStopwatches(at monotonicTime: TimeInterval) {
		for key in stopwatches.keys {
			guard var stopwatch = stopwatches[key], stopwatch.isRunning else { continue }
			stopwatch.pause(at: monotonicTime)
			stopwatches[key] = stopwatch
		}
	}

	private func finalizeCurrentStopwatch(at monotonicTime: TimeInterval) {
		let elapsed = currentElapsed(at: monotonicTime)
		let step = step(at: elapsed)
		guard let key = currentStopwatchKey(for: step) else { return }
		WorkoutStopwatchLifecycle.finalizeStopwatch(for: key, at: monotonicTime, in: &stopwatches)
	}

	private func finalizeStopwatches(for stepID: String, at monotonicTime: TimeInterval) {
		WorkoutStopwatchLifecycle.finalizeStopwatches(for: stepID, at: monotonicTime, in: &stopwatches)
	}

	private func finalizeAllStopwatches(at monotonicTime: TimeInterval) {
		for key in stopwatches.keys {
			WorkoutStopwatchLifecycle.finalizeStopwatch(for: key, at: monotonicTime, in: &stopwatches)
		}
	}

    private func isRestInterval(step: WorkoutStep, stepElapsed: TimeInterval) -> Bool {
        step.phase == .rest || (step.hasRestInterval && stepElapsed >= step.activeDuration)
            || cycleCompletion.isResting(step, at: stepElapsed)
    }

    private func intervalRemaining(step: WorkoutStep, stepElapsed: TimeInterval) -> TimeInterval {
        if isRestInterval(step: step, stepElapsed: stepElapsed) {
            return max(0, step.duration - stepElapsed)
        }
        return max(0, step.activeDuration - stepElapsed)
    }

    private func intervalLabel(for step: WorkoutStep) -> String {
        if step.requiresManualAdvance { return "Self-paced" }
        if step.phase == .conditioning { return "Conditioning" }
        if step.phase == .rest {
            return step.phase.label
        }
        if step.timedWorkDuration != nil {
            switch step.phase {
            case .hang:
                return "Hang"
            case .pull:
                return "Pull"
            case .conditioning:
                return "Conditioning"
            default:
                break
            }
        }
        return step.hasRestInterval ? "Hang" : "Cycle"
    }

	private func audioMoment(
		step: WorkoutStep,
		stepElapsed: TimeInterval,
		elapsed: TimeInterval,
		countdown: Int,
		isTimedResting: Bool,
		isComplete: Bool
	) -> WorkoutAudioMoment? {
		guard sessionState.activeStartUptime != nil else { return nil }
		let segmentName = isTimedResting ? "rest" : "active"

		if countdown > 0 {
			return WorkoutAudioCuePolicy.moment(
				stepID: step.id,
				segmentName: segmentName,
				initialCountdown: countdown,
				intervalSecondsRemaining: 0,
				isComplete: isComplete,
				countdownKind: sessionState.countdownKind
			)
		}
		guard !step.requiresManualAdvance else { return nil }
		let secondsRemaining = Int(
			ceil(intervalRemaining(step: step, stepElapsed: stepElapsed))
		)
		let intervalDuration = isTimedResting && step.restsAfterCompletion
            ? step.duration - (cycleCompletion.workEndByStepID[step.id] ?? step.duration)
            : WorkoutCountdownIntervalPolicy.duration(for: step, isTimedResting: isTimedResting)
		let intervalEndElapsed = stepStartElapsed(at: elapsed)
			+ (isTimedResting ? step.duration : step.activeDuration)

		return WorkoutAudioCuePolicy.scheduledMoment(
			stepID: step.id,
			segmentName: segmentName,
			initialCountdown: countdown,
			intervalSecondsRemaining: secondsRemaining,
			intervalDuration: intervalDuration,
			endsWork: !isTimedResting,
			followingShortIntervals: WorkoutCountdownIntervalPolicy.shortIntervals(
				in: activeSteps,
				startingAt: intervalEndElapsed
			),
			isComplete: isComplete,
			countdownSound: audioCoach.countdownSound
		)
	}

	private func audioCountdownStartUptime(
		step: WorkoutStep,
		elapsed: TimeInterval,
		countdown: Int,
		isTimedResting: Bool,
		moment: WorkoutAudioMoment?
	) -> TimeInterval? {
		guard let activeStartUptime = sessionState.activeStartUptime,
		      let moment,
		      let remaining = Int(moment.phrase),
		      (1...3).contains(remaining) else { return nil }

		if countdown > 0 {
			return activeStartUptime - TimeInterval(remaining)
		}

		let intervalEndElapsed = stepStartElapsed(at: elapsed)
			+ (isTimedResting ? step.duration : step.activeDuration)
		return activeStartUptime
			+ intervalEndElapsed
			- sessionState.pausedElapsed
			- TimeInterval(remaining)
	}
}

/// Current mounted hosts, not cached resources or proof of a displayed frame.
struct WorkoutRendererReadiness: Equatable {
    enum Kind: Equatable { case board, hand }
    struct Renderer: Equatable {
        enum Status: Equatable { case loading, ready, unavailable }
        let kind: Kind
        let status: Status
        let preparationID: UUID?
        var isReady: Bool { status == .ready }

        init(kind: Kind, isReady: Bool, preparationID: UUID? = nil) {
            self.init(kind: kind, status: isReady ? .ready : .loading, preparationID: preparationID)
        }

        init(kind: Kind, status: Status, preparationID: UUID? = nil) {
            self.kind = kind
            self.status = status
            self.preparationID = preparationID
        }
    }
    var renderers: [UUID: Renderer] = [:]
    func isReady(requiresBoard: Bool, requiresHands: Bool) -> Bool {
        (!requiresBoard || renderers.values.contains { $0.kind == .board })
            && (!requiresHands || renderers.values.contains { $0.kind == .hand })
            && renderers.values.allSatisfy(\.isReady)
    }

    /// Terminal load failures use the existing unavailable fallback. They
    /// finish preparation without certifying successful renderer setup.
    func isResolved(requiresBoard: Bool, requiresHands: Bool) -> Bool {
        (!requiresBoard || renderers.values.contains { $0.kind == .board })
            && (!requiresHands || renderers.values.contains { $0.kind == .hand })
            && renderers.values.allSatisfy { $0.status != .loading }
    }
}

struct WorkoutRendererReadinessKey: PreferenceKey {
    static var defaultValue: WorkoutRendererReadiness { .init() }
    static func reduce(value: inout WorkoutRendererReadiness,
                       nextValue: () -> WorkoutRendererReadiness) {
        value.renderers.merge(nextValue().renderers) { _, current in current }
    }
}

private struct WorkoutRendererPreparationIDKey: EnvironmentKey {
    static let defaultValue: UUID? = nil
}

extension EnvironmentValues {
    /// A new start intent requires fresh synchronization of the mounted hosts.
    /// Nil leaves non-workout renderers outside the preparation protocol.
    var workoutRendererPreparationID: UUID? {
        get { self[WorkoutRendererPreparationIDKey.self] }
        set { self[WorkoutRendererPreparationIDKey.self] = newValue }
    }
}

/// First-start intent is consumed once. Late host changes cannot restart a
/// cancelled preparation, and resume/Skip never enter this policy.
struct WorkoutRendererStartGate {
    private(set) var requestID: UUID?
    private(set) var isPending = false
    private var isReleased = false

    mutating func requestFirstStart() -> Bool {
        if isReleased { return true }
        if !isPending { requestID = UUID() }
        isPending = true
        return false
    }

    mutating func consume(_ readiness: WorkoutRendererReadiness,
                          requiresBoard: Bool, requiresHands: Bool) -> Bool {
        guard isPending,
              readiness.renderers.values.allSatisfy({ $0.preparationID == requestID }),
              readiness.isResolved(requiresBoard: requiresBoard,
                                   requiresHands: requiresHands) else { return false }
        isPending = false
        isReleased = true
        return true
    }

    mutating func finishPreparation() {
        // Once the initial countdown starts, later phase/camera changes use
        // the normal renderer path without preparation-driven invalidations.
        requestID = nil
        isPending = false
    }

    mutating func cancel() {
        requestID = nil
        isPending = false
        isReleased = false
    }
}
