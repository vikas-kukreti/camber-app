import ActivityKit
import SwiftUI
import WidgetKit

@main
struct LiveTimer: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: Countdown.self) { context in
            HStack {
                VStack(alignment: .leading) {
                    Text(context.state.resting ? "Break" : "Focus").foregroundStyle(.secondary)
                    Text(context.state.title).bold().lineLimit(1)
                }
                Spacer()
                remaining(context.state).font(.title2.monospacedDigit()).frame(width: 106)
            }.padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { symbol(context.state) }
                DynamicIslandExpandedRegion(.trailing) { remaining(context.state) }
                DynamicIslandExpandedRegion(.bottom) { Text(context.state.title).lineLimit(1) }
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
        if state.resting {
            Image(systemName: "cup.and.saucer").accessibilityLabel("Break")
        } else {
            Image("BrandMark").accessibilityLabel("Focus")
        }
    }

    @ViewBuilder private func remaining(_ state: Countdown.ContentState) -> some View {
        if let seconds = state.paused {
            Text(String(format: "%02d:%02d", seconds / 60, seconds % 60))
        } else {
            let start = min(Date.now, state.end)
            Text(timerInterval: start...state.end, countsDown: true, showsHours: false)
        }
    }
}
