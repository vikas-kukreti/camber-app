import ActivityKit
import SwiftUI
import WidgetKit

private extension Countdown.ContentState {
    var style: TimerStyle { TimerStyle(paused: paused != nil, resting: resting) }
    var heading: String { resting ? Design.breakTitle : title }
    func phase(_ stale: Bool) -> String {
        if start != nil && !stale && paused == nil { return resting ? Design.breakIn : Design.focusIn }
        return style.phase
    }
}

@main
struct LiveTimer: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: Countdown.self) { context in
            LockScreenTimer(context: context, clock: remaining(context))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.state.phase(context.isStale), systemImage: context.state.style.symbol)
                        .foregroundStyle(context.state.style.signal(.dark))
                }
                DynamicIslandExpandedRegion(.trailing) { remaining(context).monospacedDigit() }
                DynamicIslandExpandedRegion(.bottom) { Text(context.state.heading).lineLimit(1) }
            } compactLeading: {
                symbol(context.state)
            } compactTrailing: {
                remaining(context).monospacedDigit().frame(width: 58)
            } minimal: {
                symbol(context.state)
            }
        }
    }

    private struct LockScreenTimer<Clock: View>: View {
        let context: ActivityViewContext<Countdown>
        let clock: Clock
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            let style = context.state.style
            HStack(spacing: 12) {
                VStack(alignment: .leading) {
                    Label(context.state.phase(context.isStale), systemImage: style.symbol)
                        .font(.subheadline.weight(.medium)).foregroundStyle(style.signal(scheme))
                    Text(context.state.heading).lineLimit(2).foregroundStyle(Design.ink(scheme))
                }
                Spacer()
                clock.font(.title2.monospacedDigit()).frame(width: 112).foregroundStyle(style.signal(scheme))
            }.padding().activityBackgroundTint(Design.canvas(scheme))
        }
    }

    @ViewBuilder private func symbol(_ state: Countdown.ContentState) -> some View {
        Image(systemName: state.style.symbol)
            .foregroundStyle(state.style.signal(.dark)).accessibilityLabel(state.style.phase)
    }

    @ViewBuilder private func remaining(_ context: ActivityViewContext<Countdown>) -> some View {
        let state = context.state
        if let seconds = state.paused {
            Text(verbatim: TimerStyle.clockText(seconds)).lineLimit(1).minimumScaleFactor(0.6)
                .accessibilityLabel(Text(verbatim: TimerStyle.remainingDescription(seconds)))
        } else {
            // The stale transition also runs when the phone suspends the app during preparation.
            let end = context.isStale ? state.end : (state.start ?? state.end)
            Text(timerInterval: min(Date.now, end)...end, countsDown: true, showsHours: true)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
    }
}
