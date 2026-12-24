import ActivityKit
import SwiftUI
import WidgetKit

@main
struct WorkoutLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutLiveActivityAttributes.self) { context in
            HStack(spacing: 14) {
                ringView(context, size: 32)
                Text(context.attributes.planTitle)
                    .font(.headline)
                    .lineLimit(2)
                Spacer(minLength: 8)
                countdownView(context)
                    .font(.title3.weight(.semibold))
                    .frame(minWidth: 60)
            }
            .padding()
        } dynamicIsland: { context in
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ringView(context, size: 32)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    countdownView(context)
                        .font(.title3.weight(.semibold))
                        .frame(width: 64)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.attributes.planTitle)
                        .font(.headline)
                        .lineLimit(1)
                }
            } compactLeading: {
                ringView(context, size: 18)
            } compactTrailing: {
                countdownView(context)
                    .font(.caption2.weight(.semibold))
                    .frame(width: 43)
            } minimal: {
                ringView(context, size: 18)
            }
            .keylineTint(.green)
        }
    }

    private func ringView(_ context: ActivityViewContext<WorkoutLiveActivityAttributes>, size: CGFloat) -> some View {
        phaseView(context) { interval in
            ProgressView(timerInterval: interval, countsDown: true) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .progressViewStyle(.circular)
            .tint(.green)
            .frame(width: size, height: size)
            .accessibilityLabel("Phase time remaining")
        }
    }

    private func countdownView(_ context: ActivityViewContext<WorkoutLiveActivityAttributes>) -> some View {
        phaseView(context) { interval in
            Text(timerInterval: interval, countsDown: true)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
        }
    }

    @ViewBuilder
    private func phaseView<Content: View>(
        _ context: ActivityViewContext<WorkoutLiveActivityAttributes>,
        @ViewBuilder content: @escaping (ClosedRange<Date>) -> Content
    ) -> some View {
        let phases = [context.state.interval] + (context.state.following ?? [])
        let visible = phases.first(where: { $0.upperBound > Date.now }) ?? phases.last
        ZStack {
            ForEach(phases, id: \.lowerBound) { phase in
                content(phase)
                    .mask {
                        if phase == phases.first {
                            Color.white
                        } else {
                            phaseMask(at: phase.lowerBound, countsDown: false)
                        }
                    }
                    .mask {
                        if phase == phases.last {
                            Color.white
                        } else {
                            phaseMask(at: phase.upperBound, countsDown: true)
                        }
                    }
                    .accessibilityHidden(phase != visible)
            }
        }
    }

    private func phaseMask(at boundary: Date, countsDown: Bool) -> some View {
        ProgressView(timerInterval: boundary...boundary.addingTimeInterval(0.05), countsDown: countsDown) {
            EmptyView()
        } currentValueLabel: {
            EmptyView()
        }
        .progressViewStyle(.linear)
        .tint(.white)
        .background(.black)
        .compositingGroup()
        .contrast(5)
        .luminanceToAlpha()
        .scaleEffect(x: 2, y: 24)
        .accessibilityHidden(true)
    }
}
