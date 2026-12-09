import ActivityKit
import Foundation
import OSLog

@MainActor
final class WorkoutLiveActivityController {
    private static let launchID = UUID()
    private static let logger = Logger(subsystem: "com.hangten.training", category: "WorkoutLiveActivity")
    private var activity: Activity<WorkoutLiveActivityAttributes>?
    private var publishedWindow: ClosedRange<TimeInterval>?
    private var pendingUpdate: Task<Void, Never>?

    static func endPreviousLaunchActivities() async {
        for activity in Activity<WorkoutLiveActivityAttributes>.activities
            where activity.attributes.launchID != launchID {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    func sync(window: ClosedRange<TimeInterval>?, planTitle: String, canStart: Bool) {
        guard let window else {
            end()
            return
        }
        if let activity {
            let state = activity.activityState
            if state == .ended || state == .dismissed {
                pendingUpdate?.cancel()
                pendingUpdate = nil
                // Honor dismissal until this timer run ends.
                guard state == .ended else { return }
                self.activity = nil
                publishedWindow = nil
            }
        }
        guard publishedWindow != window else { return }

        let now = Date()
        let uptime = WorkoutClock.continuousTime
        guard window.upperBound > uptime else {
            end()
            return
        }
        let start = now.addingTimeInterval(window.lowerBound - uptime)
        let end = now.addingTimeInterval(window.upperBound - uptime)
        let interval = start...end
        let content = ActivityContent(
            state: WorkoutLiveActivityAttributes.ContentState(interval: interval),
            staleDate: interval.upperBound
        )

        if let activity {
            let previousUpdate = pendingUpdate
            previousUpdate?.cancel()
            pendingUpdate = Task {
                await previousUpdate?.value
                guard !Task.isCancelled else { return }
                await activity.update(content)
            }
        } else {
            guard canStart, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            do {
                activity = try Activity.request(
                    attributes: WorkoutLiveActivityAttributes(planTitle: planTitle, launchID: Self.launchID),
                    content: content,
                    pushType: nil
                )
            } catch {
                Self.logger.error("Unable to start workout Live Activity: \(error.localizedDescription, privacy: .public)")
                return
            }
        }
        publishedWindow = window
    }

    func end() {
        pendingUpdate?.cancel()
        pendingUpdate = nil
        publishedWindow = nil
        guard let activity else { return }
        self.activity = nil
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }
}
