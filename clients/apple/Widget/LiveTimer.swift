import ActivityKit
import SwiftUI
import WidgetKit

private extension Countdown.ContentState {
    var style: TimerStyle { TimerStyle(paused: paused != nil, resting: resting) }
    var heading: String {
        guard resting else { return title }
        return nextTask.map { "\(Design.nextUp) · \($0)" } ?? Design.breakTitle
    }
    var length: String {
        guard let duration else { return resting ? "Break" : "Focus" }
        let minutes = Int(duration / 60)
        let hours = minutes / 60
        let time = hours == 0 ? "\(minutes) min" : "\(hours) hr" + (minutes % 60 == 0 ? "" : " \(minutes % 60) min")
        return time + (resting ? " break" : " focus")
    }
    func detail(_ stale: Bool) -> String {
        if hideTime == true { return "Time hidden" }
        if countUp == true { return "Count up" }
        let remaining = remainingFocus ?? 0
        let next = min(30, remaining)
        guard paused == nil, start == nil || stale else {
            if resting && remaining > 0 { return "\(length) · Next: \(next) min focus" }
            return length
        }
        let finish = end.formatted(date: .omitted, time: .shortened)
        let transition = end.addingTimeInterval(leadIn ?? 0).formatted(date: .omitted, time: .shortened)
        if resting && remaining > 0 { return "\(next) min focus resumes at \(transition)" }
        if !resting, let minutes = breakMinutes, minutes > 0 {
            let detail = "\(minutes) min break at \(transition)"
            return remaining > 0 ? "\(detail) · \(remaining) min focus left after break" : detail
        }
        return "Ends at \(finish)"
    }
    func phase(_ stale: Bool) -> String {
        if start != nil && !stale && paused == nil && hideTime != true { return resting ? Design.breakIn : Design.focusIn }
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
                        phaseDial(context, size: 26).accessibilityHidden(true)
                        Text(context.state.phase(context.isStale)).font(.subheadline)
                            .lineLimit(1).minimumScaleFactor(0.75)
                    }.foregroundStyle(context.state.style.signal(.dark))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    remaining(context).font(.title2.monospacedDigit())
                        .foregroundStyle(context.state.style.signal(.dark))
                        .multilineTextAlignment(.trailing).frame(width: 112)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.state.heading).font(.title3).lineLimit(2)
                        Text(context.state.detail(context.isStale)).font(.subheadline).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                }
            } compactLeading: {
                phaseDial(context, size: 21)
            } compactTrailing: {
                remaining(context).font(.subheadline.monospacedDigit())
                    .foregroundStyle(context.state.style.signal(.dark))
                    .multilineTextAlignment(.trailing).frame(width: (context.state.duration ?? 0) >= 3600 ? 62 : 44)
            } minimal: {
                phaseDial(context, size: 24)
            }.keylineTint(context.state.style.signal(.dark))
        }
    }

    private struct TimerSummary<Clock: View>: View {
        let context: ActivityViewContext<Countdown>
        let clock: Clock
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            let style = context.state.style
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Label(context.state.phase(context.isStale), systemImage: style.symbol)
                        .font(.subheadline).foregroundStyle(style.signal(scheme))
                        .lineLimit(1).minimumScaleFactor(0.75)
                    Text(context.state.heading).font(.title3).lineLimit(2).foregroundStyle(Design.ink(scheme))
                    Text(context.state.detail(context.isStale)).font(.subheadline)
                        .lineLimit(2).foregroundStyle(Design.muted(scheme))
                }.frame(maxWidth: .infinity, alignment: .leading)
                ZStack {
                    progress(context, scheme)
                    clock.font(.system(size: (context.state.duration ?? 0) >= 3600 ? 21 : 28).monospacedDigit())
                        .multilineTextAlignment(.center).frame(width: 84)
                        .foregroundStyle(style.signal(scheme))
                }.frame(width: 108, height: 108).background(style.field(scheme), in: Circle())
            }.padding(.horizontal, 16).padding(.vertical, 12).activityBackgroundTint(Design.canvas(scheme))
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
    }

    private func phaseDial(_ context: ActivityViewContext<Countdown>, size: CGFloat) -> some View {
        let state = context.state
        return ZStack {
            progress(context, .dark)
            if state.paused != nil || state.resting {
                Image(systemName: state.style.symbol).font(.system(size: size * 0.51))
            } else {
                Circle().frame(width: size * 0.29, height: size * 0.29)
            }
        }.frame(width: size, height: size).foregroundStyle(state.style.signal(.dark))
            .accessibilityElement(children: .ignore).accessibilityLabel(state.phase(context.isStale))
    }

    @ViewBuilder private func remaining(_ context: ActivityViewContext<Countdown>) -> some View {
        let state = context.state
        if state.hideTime == true {
            Image(systemName: "eye.slash").accessibilityLabel("Time hidden")
        } else if let seconds = state.paused {
            Text(verbatim: TimerStyle.clockText(seconds)).lineLimit(1).minimumScaleFactor(0.6)
                .accessibilityLabel(Text(verbatim: state.countUp == true
                    ? TimerStyle.elapsedDescription(seconds) : TimerStyle.remainingDescription(seconds)))
        } else if state.countUp == true {
            Text(timerInterval: state.end...Date.distantFuture, countsDown: false, showsHours: true)
                .lineLimit(1).minimumScaleFactor(0.6)
        } else {
            // The stale transition also runs when the phone suspends the app during preparation.
            let end = context.isStale ? state.end : (state.start ?? state.end)
            Text(timerInterval: min(Date.now, end)...end, countsDown: true, showsHours: true)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
    }
}

// WidgetKit advances the ring while Camber is suspended. Preparation hasn't spent any focus time.
@ViewBuilder private func progress(_ context: ActivityViewContext<Countdown>, _ scheme: ColorScheme) -> some View {
    let state = context.state
    if state.countUp == true || state.hideTime == true {
        Circle().stroke(state.style.signal(scheme).opacity(0.36), lineWidth: 2)
    } else if let duration = state.duration, duration > 0 {
        Group {
            if state.start != nil && !context.isStale {
                ProgressView(value: 1.0)
            } else if let frozen = state.paused {
                ProgressView(value: min(1, max(0, Double(frozen) / duration)))
            } else {
                ProgressView(timerInterval: state.end.addingTimeInterval(-duration)...state.end, countsDown: true) {
                    EmptyView()
                } currentValueLabel: { EmptyView() }
            }
        }.progressViewStyle(.circular).tint(state.style.signal(scheme)).accessibilityHidden(true)
    }
}
