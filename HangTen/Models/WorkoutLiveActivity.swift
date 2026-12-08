import ActivityKit
import Foundation

struct WorkoutLiveActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let interval: ClosedRange<Date>
    }

    let planTitle: String
    let launchID: UUID
}
