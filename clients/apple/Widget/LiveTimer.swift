import ActivityKit
import SwiftUI
import WidgetKit

private extension Countdown.ContentState {
    var style: TimerStyle { TimerStyle(paused: paused != nil, resting: resting) }
    var heading: String { resting ? Design.breakTitle : title }
}

@main
struct LiveTimer: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: Countdown.self) { context in
            let style = context.state.style
            HStack(spacing: 12) {
                VStack(alignment: .leading) {
                    Label(style.phase, systemImage: style.symbol)
                        .font(.subheadline.bold()).foregroundStyle(style.signal(.dark))
                    Text(context.state.heading).bold().lineLimit(2).foregroundStyle(Design.ink(.dark))
                }
                Spacer()
                remaining(context.state).font(.title2.monospacedDigit()).frame(width: 112)
                    .foregroundStyle(style.signal(.dark))
            }.padding().activityBackgroundTint(Design.surface(.dark))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.state.style.phase, systemImage: context.state.style.symbol)
                        .foregroundStyle(context.state.style.signal(.dark))
                }
                DynamicIslandExpandedRegion(.trailing) { remaining(context.state).monospacedDigit() }
                DynamicIslandExpandedRegion(.bottom) { Text(context.state.heading).lineLimit(1) }
            } compactLeading: {
                symbol(context.state)
            } compactTrailing: {
                remaining(context.state).monospacedDigit().frame(width: 58)
            } minimal: {
                symbol(context.state)
            }
        }
    }

    @ViewBuilder private func symbol(_ state: Countdown.ContentState) -> some View {
        Image(systemName: state.style.symbol)
            .foregroundStyle(state.style.signal(.dark)).accessibilityLabel(state.style.phase)
    }

    @ViewBuilder private func remaining(_ state: Countdown.ContentState) -> some View {
        if let seconds = state.paused {
            Text(verbatim: TimerStyle.clockText(seconds)).lineLimit(1).minimumScaleFactor(0.6)
                .accessibilityLabel(Text(verbatim: TimerStyle.remainingDescription(seconds)))
        } else {
            let start = min(Date.now, state.end)
            Text(timerInterval: start...state.end, countsDown: true, showsHours: true)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
    }
}
