import SwiftUI

enum FocusScene: String, CaseIterable {
    case automatic = "Time of day"
    case blossom = "Blossom"
    case summit = "Summit"
    case aurora = "Aurora"
    #if os(macOS)
    case plain = "Plain"
    #endif

    func resolved(_ date: Date, zone: TimeZone) -> FocusScene {
        guard self == .automatic else { return self }
        var calendar = Calendar.autoupdatingCurrent
        calendar.timeZone = zone
        switch calendar.component(.hour, from: date) {
        case Design.blossomHour..<Design.summitHour: return .blossom
        case Design.summitHour..<Design.auroraHour: return .summit
        default: return .aurora
        }
    }
}

struct ScenePicker: View {
    @AppStorage("focusScene") private var scene = FocusScene.automatic
    var body: some View {
        Picker("Focus scenery", selection: $scene) {
            ForEach(FocusScene.allCases, id: \.rawValue) { option in
                Text(option.rawValue).tag(option)
            }
        }.pickerStyle(.menu)
    }
}

#if os(macOS)
// Keep the center clear for the dial. The view follows wall time independently
// of the synced session; it never subscribes to per-second ticks.
struct FocusLandscape: View {
    @AppStorage("focusScene") private var scene = FocusScene.automatic
    @Environment(\.colorScheme) private var scheme
    @Environment(\.timeZone) private var zone

    var body: some View {
        TimelineView(.everyMinute) { tick in
            let style = scene.resolved(tick.date, zone: zone)
            let ink = style == .blossom ? Design.pauseSignal(scheme)
                : style == .summit ? Design.breakSignal(scheme) : Design.focusSignal(scheme)
            ZStack {
                Design.canvas(scheme)
                if style != .plain {
                    LinearGradient(colors: [ink.opacity(0.09), .clear, ink.opacity(0.06)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Canvas { context, size in
                        let w = size.width, h = size.height
                        let r = min(w, h) * 0.047
                        let sun = CGRect(x: w * 0.85 - r, y: h * 0.3 - r, width: 2 * r, height: 2 * r)
                        context.fill(Path(ellipseIn: sun.insetBy(dx: -r * 0.35, dy: -r * 0.35)), with: .color(ink.opacity(0.045)))
                        context.fill(Path(ellipseIn: sun), with: .color(ink.opacity(0.16)))
                        if style == .aurora {
                            for i in 0..<24 {
                                let x = CGFloat((i * 37 + 7) % 100) / 100
                                let y = CGFloat((i * 53 + 13) % 40) / 100
                                if x < 0.25 || x > 0.75 {
                                    let star = CGRect(x: w * x, y: h * y, width: 2, height: 2)
                                    context.fill(Path(ellipseIn: star), with: .color(ink.opacity(0.38)))
                                }
                            }
                        }
                        for layer in 0..<3 {
                            let offset = CGFloat(layer) * 0.09
                            var ridge = Path()
                            ridge.move(to: CGPoint(x: 0, y: h))
                            for i in 0...100 {
                                let x = CGFloat(i) / 100
                                let wave = sin(14 * x + CGFloat(layer) * 2) * 0.052
                                let crag = style == .summit ? abs(sin(31 * x + offset * 41)) * 0.052 : 0
                                let y = 0.9 - abs(x - 0.5) * 0.58 + wave + offset - crag
                                ridge.addLine(to: CGPoint(x: w * x, y: h * y))
                            }
                            ridge.addLine(to: CGPoint(x: w, y: h))
                            ridge.closeSubpath()
                            context.fill(ridge, with: .color(ink.opacity(0.065 + Double(layer) * 0.018)))
                        }
                    }
                }
            }
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}
#endif
