import ActivityKit
import SwiftUI
import WidgetKit

private extension Countdown.ContentState {
    var style: TimerStyle { TimerStyle(paused: paused != nil, resting: resting) }
    var heading: String {
        guard resting else { return title }
        return nextTask.map { "\(Design.nextUp) · \($0)" } ?? "Completed · \(title)"
    }
    var length: String {
        guard let duration else { return resting ? "Break" : "Focus" }
        let minutes = Int(duration / 60)
        let hours = minutes / 60
        let time = hours == 0 ? "\(minutes) min" : "\(hours) hr" + (minutes % 60 == 0 ? "" : " \(minutes % 60) min")
        return time + (resting ? " break" : " focus")
    }
    func detail(_ stale: Bool) -> String {
        guard paused == nil, start == nil || stale else { return length }
        let finish = end.formatted(date: .omitted, time: .shortened)
        if !resting, let minutes = breakMinutes, minutes > 0 { return "\(minutes) min break at \(finish)" }
        return "Ends at \(finish)"
    }
    func phase(_ stale: Bool) -> String {
        if start != nil && !stale && paused == nil { return resting ? Design.breakIn : Design.focusIn }
        return style.phase
    }
}

@main
struct LiveTimer: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: Countdown.self) { context in
            TimerSummary(context: context, clock: remaining(context))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        symbol(context.state)
                        Text(context.state.phase(context.isStale)).font(.subheadline.weight(.medium))
                    }.foregroundStyle(context.state.style.signal(.dark))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    remaining(context).font(.title2.monospacedDigit().weight(.medium))
                        .foregroundStyle(context.state.style.signal(.dark))
                        .multilineTextAlignment(.trailing).frame(width: 112)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.state.heading).font(.headline).lineLimit(2)
                        Text(context.state.detail(context.isStale)).font(.subheadline).foregroundStyle(.secondary)
                        progress(context, .dark).padding(.top, 5)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                }
            } compactLeading: {
                symbol(context.state)
            } compactTrailing: {
                remaining(context).font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(context.state.style.signal(.dark))
                    .multilineTextAlignment(.trailing).frame(width: (context.state.duration ?? 0) >= 3600 ? 62 : 44)
            } minimal: {
                symbol(context.state)
            }.keylineTint(context.state.style.signal(.dark))
        }
    }

    private struct TimerSummary<Clock: View>: View {
        let context: ActivityViewContext<Countdown>
        let clock: Clock
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            let style = context.state.style
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Label(context.state.phase(context.isStale), systemImage: style.symbol)
                        .font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
                    Spacer(minLength: 0)
                    clock.font(.title.monospacedDigit().weight(.medium))
                        .multilineTextAlignment(.trailing).frame(width: 126)
                }.foregroundStyle(style.signal(scheme))
                Text(context.state.heading).font(.headline).lineLimit(2).foregroundStyle(Design.ink(scheme))
                Text(context.state.detail(context.isStale)).font(.subheadline).foregroundStyle(Design.muted(scheme))
                progress(context, scheme).padding(.top, 4)
            }.padding().activityBackgroundTint(Design.canvas(scheme))
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
    }

    @ViewBuilder private func symbol(_ state: Countdown.ContentState) -> some View {
        Image(systemName: state.paused != nil ? "pause.circle.fill" : state.resting ? "sun.max.fill" : "scope")
            .font(.body.weight(.medium)).foregroundStyle(state.style.signal(.dark))
            .accessibilityLabel(state.style.phase)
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

// Let the system advance the bar while Camber is suspended. A paused phase has no wall-clock deadline.
@ViewBuilder private func progress(_ context: ActivityViewContext<Countdown>, _ scheme: ColorScheme) -> some View {
    let state = context.state
    if let duration = state.duration, duration > 0 {
        Group {
            if state.start != nil && !context.isStale {
                ProgressView(value: 0.0)
            } else if let frozen = state.paused {
                ProgressView(value: max(0, 1 - Double(frozen) / duration))
            } else {
                ProgressView(timerInterval: state.end.addingTimeInterval(-duration)...state.end, countsDown: false) {
                    EmptyView()
                } currentValueLabel: { EmptyView() }
            }
        }.progressViewStyle(.linear).tint(state.style.signal(scheme)).accessibilityHidden(true)
    }
}
