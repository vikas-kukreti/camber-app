import SwiftUI

/// Shared by the plan, menu bar and Live Activity. Seconds are already rounded at the deadline.
struct TimerStyle {
    let paused: Bool
    let resting: Bool
    var phase: String { paused ? Design.paused : resting ? Design.onBreak : Design.focusing }
    var symbol: String { paused ? "pause.fill" : resting ? "sun.max" : "clock" }
    func signal(_ scheme: ColorScheme) -> Color {
        if paused { return Design.pauseSignal(scheme) }
        return resting ? Design.breakSignal(scheme) : Design.focusSignal(scheme)
    }
    func field(_ scheme: ColorScheme) -> Color {
        if paused { return Design.pauseField(scheme) }
        return resting ? Design.breakField(scheme) : Design.focusField(scheme)
    }
    static func clockText(_ seconds: Int) -> String {
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
        }
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
    static func remainingDescription(_ seconds: Int) -> String {
        let time = Duration.seconds(seconds).formatted(
            .units(allowed: [.hours, .minutes, .seconds], width: .wide)
        )
        return "\(time) remaining"
    }
    static func elapsedDescription(_ seconds: Int) -> String {
        let time = Duration.seconds(seconds).formatted(
            .units(allowed: [.hours, .minutes, .seconds], width: .wide)
        )
        return "\(time) elapsed"
    }
}
