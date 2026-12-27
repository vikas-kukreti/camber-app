#if os(iOS)
import SwiftUI

enum TimerViewChoice: String, CaseIterable {
    case dial, auto, blossom, summit, aurora

    var label: String {
        switch self {
        case .dial: Design.timerDial
        case .auto: Design.autoTrail
        case .blossom: Design.blossomSteps
        case .summit: Design.summitTrail
        case .aurora: Design.auroraCamp
        }
    }

    func trail(at date: Date) -> Trail {
        switch self {
        case .auto:
            switch Calendar.autoupdatingCurrent.component(.hour, from: date) {
            case Design.blossomHour..<Design.summitHour: return .blossom
            case Design.summitHour..<Design.auroraHour: return .summit
            default: return .aurora
            }
        case .blossom: return .blossom
        case .aurora: return .aurora
        default: return .summit
        }
    }
}

struct TimerViewMenu: View {
    @AppStorage("timerView") private var choice = TimerViewChoice.dial

    var body: some View {
        Menu {
            Picker(Design.timerView, selection: $choice) {
                ForEach(TimerViewChoice.allCases, id: \.self) { option in
                    Text(option.label).tag(option)
                }
            }
        } label: {
            Image(systemName: "mountain.2").controlSymbol()
                .frame(width: Design.mobileTarget, height: Design.mobileTarget)
        }
        .accessibilityLabel(Design.timerView).accessibilityValue(choice.label)
    }
}

private func rgb(_ value: Int) -> Color {
    Color(red: Double(value >> 16) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
}

struct Trail {
    let name: String
    let sky, ink, ground, accent, line: Color
    static let blossom = Trail(name: "blossom", sky: rgb(0xffede5), ink: rgb(0x54273a), ground: rgb(0x48283d),
                               accent: rgb(0xffd4cc), line: rgb(0xbb253f))
    static let summit = Trail(name: "summit", sky: rgb(0xf4f1dc), ink: rgb(0x19382c), ground: rgb(0x19382c),
                              accent: rgb(0xe1f09e), line: rgb(0xda612d))
    static let aurora = Trail(name: "aurora", sky: rgb(0x0b112b), ink: rgb(0xfff8e5), ground: rgb(0x09172c),
                              accent: rgb(0xffcf84), line: rgb(0xffbf62))

    private static let routes: [String: [CGPoint]] = {
        guard let url = Bundle.main.url(forResource: "trails", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let paths = try? JSONDecoder().decode([String: [[CGFloat]]].self, from: data) else { return [:] }
        return paths.mapValues { points in points.map { CGPoint(x: $0[0], y: $0[1]) } }
    }()

    var points: [CGPoint] { Self.routes[name] ?? [] }
}

/// Interpolate the filled trail and Pip together, using the same distance samples as Android.
private struct TrailArt: View, Animatable {
    let trail: Trail
    let resting: Bool
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let sx = size.width / 390, sy = size.height / 460
            let unit = min(sx, sy * 1.35)
            let route = trail.points
            let image = "trail_\(trail.name)"
            context.draw(Image(image), in: CGRect(origin: .zero, size: size))
            guard route.count > 1 else { return }
            let last = route.count - 1
            let pos = min(1, max(0, progress)) * CGFloat(last)
            let index = min(last - 1, Int(pos))
            let a = route[index], b = route[index + 1], t = pos - CGFloat(index)
            let pip = CGPoint(x: (a.x + (b.x - a.x) * t) * sx, y: (a.y + (b.y - a.y) * t) * sy)
            var path = Path()
            path.move(to: CGPoint(x: route[0].x * sx, y: route[0].y * sy))
            for p in route.prefix(index + 1).dropFirst() {
                path.addLine(to: CGPoint(x: p.x * sx, y: p.y * sy))
            }
            path.addLine(to: pip)
            context.stroke(path, with: .color(trail.line),
                           style: StrokeStyle(lineWidth: 5.4 * min(sx, sy), lineCap: .round, lineJoin: .round))
            for i in 1...4 {
                let p = route[last * i / 4]
                var mark = context
                mark.translateBy(x: p.x * sx, y: p.y * sy)
                mark.scaleBy(x: unit, y: unit)
                let reached = progress * 4 >= CGFloat(i)
                if trail.name == "aurora" {
                    if reached {
                        mark.fill(Path(ellipseIn: CGRect(x: -17, y: -17, width: 34, height: 34)),
                                  with: .color(trail.line.opacity(0.28)))
                    }
                    mark.fill(Path(ellipseIn: CGRect(x: -4, y: -11, width: 8, height: 8)), with: .color(trail.ground))
                    mark.fill(Path(roundedRect: CGRect(x: -6, y: -7, width: 12, height: 14), cornerRadius: 3),
                              with: .color(trail.accent))
                    mark.fill(Path(roundedRect: CGRect(x: -4, y: -5, width: 8, height: 10), cornerRadius: 2),
                              with: .color(reached ? trail.line : trail.ground))
                } else {
                    mark.fill(Path(ellipseIn: CGRect(x: -7.5, y: -7.5, width: 15, height: 15)), with: .color(trail.line))
                    mark.fill(Path(ellipseIn: CGRect(x: -5, y: -5, width: 10, height: 10)),
                              with: .color(reached ? trail.accent : trail.sky))
                }
            }
            let pose = resting ? "rest" : progress >= 1 ? "done" : "focus"
            context.draw(Image("\(image)_\(pose)"), in: CGRect(x: pip.x - 34 * unit, y: pip.y - 63 * unit,
                                                               width: 68 * unit, height: 70 * unit))
        }.accessibilityHidden(true)
    }
}

struct TrailTimer: View {
    let session: Session
    let plan: Plan
    let trail: Trail
    let viewport: CGSize
    let detail, finishLabel: String
    let collapse, toggle, finish, stop: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    private var wide: Bool { viewport.height < 480 && viewport.width >= 520 }

    private var header: some View {
        VStack(spacing: wide ? 0 : 6) {
            HStack {
                Button(action: collapse) {
                    Image(systemName: "chevron.down").controlSymbol()
                        .frame(width: Design.mobileTarget, height: Design.mobileTarget)
                }.accessibilityLabel(Design.backToPlan)
                Spacer()
                Text(session.phase).font(Design.sectionHeading)
                Spacer()
                TimerViewMenu()
            }.buttonStyle(Press()).tint(trail.ink)
            Text(session.displayTitle)
                .font(.custom("GoogleSans-Regular", size: wide ? 21 : 28, relativeTo: .title))
                .timerTitleLines(wide ? 1 : 2, for: session)
            if session.resting, let next = plan.upcomingOpenTasks().first {
                Text("\(Design.nextUp) · \(next.title)").font(.subheadline).lineLimit(1)
            } else if !session.resting, !session.task.isEmpty,
                      let task = plan.tasks.first(where: { $0.id == session.task }),
                      let step = task.subtasks.first(where: { !$0.done }) {
                Text("\(Design.nextStep) · \(step.title)").font(.subheadline).lineLimit(1)
            }
            SessionTime(session: session, end: plan.clockEnd(session)) { remaining in
                let seconds = Int(ceil(remaining))
                Text(verbatim: TimerStyle.clockText(seconds)).monospacedDigit()
                    .font(.custom("GoogleSans-Regular", fixedSize: wide ? 50 : 76))
                    .lineLimit(1).minimumScaleFactor(0.32)
                    .accessibilityLabel(TimerStyle.remainingDescription(seconds))
            }
        }.multilineTextAlignment(.center).foregroundStyle(trail.ink)
            .padding(.horizontal, 14).padding(.top, wide ? 0 : 6)
            .frame(maxWidth: .infinity).background(trail.sky)
    }

    private var scenery: some View {
        SessionTime(session: session, end: plan.clockEnd(session)) { remaining in
            let duration = max(1, Double(session.end - session.start) / 1000)
            let elapsed = session.resting ? 1.0 : session.preparing ? 0.0 : max(0, 1 - remaining / duration)
            TrailArt(trail: trail, resting: session.resting, progress: CGFloat(elapsed))
                .id(session.id)
                .animation(reduced || session.pause != nil ? nil : .easeInOut(duration: 0.32), value: elapsed)
        }
    }

    private var footer: some View {
        let running = session.pause == nil
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
        return VStack(spacing: wide ? 2 : 8) {
            Text(detail).font(.subheadline).multilineTextAlignment(.center)
            layout {
                Button(action: toggle) {
                    Label(running ? "Pause" : "Resume", systemImage: running ? "pause" : "play")
                        .padding(.horizontal, 18).frame(minHeight: Design.mobileTarget)
                        .foregroundStyle(trail.ground).background(trail.accent, in: Capsule())
                }
                Button(action: finish) {
                    Label(finishLabel, systemImage: session.resting ? "forward.end" : session.task.isEmpty ? "stop" : "checkmark")
                        .padding(.horizontal, 8).frame(minHeight: Design.mobileTarget)
                }
            }
            if !session.resting && !session.task.isEmpty {
                Button(action: stop) { Text(Design.endSession).frame(minHeight: Design.mobileTarget) }
            }
        }.buttonStyle(Press()).foregroundStyle(rgb(0xfff5e5)).font(Design.actionLabel)
            .padding(.horizontal, 12).padding(.vertical, wide ? 2 : 8)
            .frame(maxWidth: .infinity).background(trail.ground)
    }

    var body: some View {
        Group {
            if wide {
                HStack(spacing: 0) {
                    scenery.frame(width: min(360, viewport.width * 0.45))
                    VStack(spacing: 0) { header; footer }
                }
            } else {
                VStack(spacing: 0) {
                    header
                    scenery.frame(minHeight: 238, maxHeight: .infinity)
                    footer
                }
            }
        }
        .frame(maxWidth: wide ? 800 : 680, minHeight: viewport.height)
        .background(trail.ground.ignoresSafeArea(edges: .bottom))
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: Design.bannerRadius, topTrailingRadius: Design.bannerRadius))
    }
}
#endif
