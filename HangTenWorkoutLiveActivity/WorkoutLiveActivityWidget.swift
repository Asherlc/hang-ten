import ActivityKit
import SwiftUI
import WidgetKit

@main
struct WorkoutLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutLiveActivityAttributes.self) { context in
            HStack(spacing: 14) {
                ring(context.state.interval, size: 32)
                Text(context.attributes.planTitle)
                    .font(.headline)
                    .lineLimit(2)
                Spacer(minLength: 8)
                countdown(context.state.interval)
                    .font(.title3.weight(.semibold))
                    .frame(minWidth: 60)
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ring(context.state.interval, size: 32)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    countdown(context.state.interval)
                        .font(.title3.weight(.semibold))
                        .frame(width: 64)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.attributes.planTitle)
                        .font(.headline)
                        .lineLimit(1)
                }
            } compactLeading: {
                ring(context.state.interval, size: 18)
            } compactTrailing: {
                countdown(context.state.interval)
                    .font(.caption2.weight(.semibold))
                    .frame(width: 43)
            } minimal: {
                ring(context.state.interval, size: 18)
            }
            .keylineTint(.green)
        }
    }

    private func ring(_ interval: ClosedRange<Date>, size: CGFloat) -> some View {
        ProgressView(timerInterval: interval, countsDown: true) {
            EmptyView()
        } currentValueLabel: {
            EmptyView()
        }
        .progressViewStyle(.circular)
        .tint(.green)
        .frame(width: size, height: size)
        .accessibilityLabel("Workout time remaining")
    }

    private func countdown(_ interval: ClosedRange<Date>) -> some View {
        Text(timerInterval: interval, pauseTime: interval.upperBound, countsDown: true)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
    }
}
