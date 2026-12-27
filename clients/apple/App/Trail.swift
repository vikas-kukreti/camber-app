#if os(iOS)
import SwiftUI

private struct MobileTrailKey: EnvironmentKey {
    static let defaultValue = Trail.summit
}

extension EnvironmentValues {
    var mobileTrail: Trail {
        get { self[MobileTrailKey.self] }
        set { self[MobileTrailKey.self] = newValue }
    }
}

private func rgb(_ value: Int) -> Color {
    Color(red: Double(value >> 16) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
}

struct Trail: Equatable {
    static func at(_ date: Date, zone: TimeZone) -> Trail {
        var calendar = Calendar.autoupdatingCurrent
        calendar.timeZone = zone
        switch calendar.component(.hour, from: date) {
        case Design.blossomHour..<Design.summitHour: return .blossom
        case Design.summitHour..<Design.auroraHour: return .summit
        default: return .aurora
        }
    }

    static let footerInk = rgb(0xfff5e5)
    static let secondary = Color.white.opacity(0.125)

    let name: String
    let sky, ink, ground, accent, line: Color
    static let blossom = Trail(name: "blossom", sky: rgb(0xffede5), ink: rgb(0x54273a), ground: rgb(0x48283d),
                               accent: rgb(0xffd4cc), line: rgb(0xbb253f))
    static let summit = Trail(name: "summit", sky: rgb(0xf4f1dc), ink: rgb(0x19382c), ground: rgb(0x19382c),
                              accent: rgb(0xe1f09e), line: rgb(0xda612d))
    static let aurora = Trail(name: "aurora", sky: rgb(0x0b112b), ink: rgb(0xfff8e5), ground: rgb(0x09172c),
                              accent: rgb(0xffcf84), line: rgb(0xffbf62))

    struct AgendaColors {
        let sky, soft, accent: Color
    }

    func agenda(_ scheme: ColorScheme) -> AgendaColors {
        switch self {
        case .blossom:
            return AgendaColors(sky: Design.blossomSky(scheme), soft: Design.blossomSoft(scheme),
                                accent: Design.blossomAccent(scheme))
        case .aurora:
            return AgendaColors(sky: Design.auroraSky(scheme), soft: Design.auroraSoft(scheme),
                                accent: Design.auroraAccent(scheme))
        default:
            return AgendaColors(sky: Design.summitSky(scheme), soft: Design.summitSoft(scheme),
                                accent: Design.summitAccent(scheme))
        }
    }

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
    let settled: Bool
    let waypoint: Bool
    let beat: CGFloat
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    private func drawPip(_ context: inout GraphicsContext) {
        if waypoint && beat < 1 {
            let rx = 14 + 31 * beat, ry = 5 + 9 * beat
            let oval = CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2)
            context.stroke(Path(ellipseIn: oval), with: .color(trail.accent.opacity(0.84 * Double(1 - beat))),
                           lineWidth: 2.4)
        }
        let t = min(1, beat * (waypoint ? 1.6 : 1))
        let stretch: CGFloat
        if settled { stretch = -0.085 * sin(t * .pi) }
        else if t < 0.25 { stretch = -0.06 * sin(t * 4 * .pi) }
        else { stretch = 0.09 * sin((t - 0.25) / 0.75 * .pi) }
        context.scaleBy(x: 1 - 0.55 * stretch, y: 1 + stretch)
        let smiling = progress >= 1 || (waypoint && (0.12...0.78).contains(beat))
        let pose = settled ? "rest" : smiling ? "done" : "focus"
        context.draw(Image("trail_\(trail.name)_\(pose)"), in: CGRect(x: -34, y: -63, width: 68, height: 70))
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
            context.translateBy(x: pip.x, y: pip.y)
            context.scaleBy(x: unit, y: unit)
            drawPip(&context)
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
    @Environment(\.scenePhase) private var scenePhase
    @State private var waypoint = false
    @State private var reaction = 0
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
                Label(session.phase, systemImage: session.style.symbol).font(Design.sectionHeading)
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(trail.ink.opacity(0.09), in: Capsule())
                Spacer()
                Color.clear.frame(width: Design.mobileTarget, height: Design.mobileTarget)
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

    private func react(checkpoint: Bool) {
        guard !reduced, scenePhase == .active else { return }
        waypoint = checkpoint
        reaction += 1
    }

    private var scenery: some View {
        SessionTime(session: session, end: plan.clockEnd(session)) { remaining in
            let duration = max(1, Double(session.end - session.start) / 1000)
            let elapsed = session.resting ? 1.0 : session.preparing ? 0.0 : max(0, 1 - remaining / duration)
            let still = reduced || scenePhase != .active
            Color.clear.keyframeAnimator(initialValue: CGFloat(1), trigger: reaction) { _, beat in
                TrailArt(trail: trail, settled: session.resting || session.pause != nil, waypoint: waypoint,
                         beat: still ? 1 : beat, progress: CGFloat(elapsed))
                    .animation(still || session.pause != nil ? nil : .easeInOut(duration: 0.32), value: elapsed)
            } keyframes: { _ in
                MoveKeyframe(CGFloat.zero)
                LinearKeyframe(CGFloat(1), duration: waypoint ? 0.82 : 0.36)
            }
                .onChange(of: elapsed) { old, new in
                    guard !session.resting, session.pause == nil, new < 1,
                          (new - old) * duration <= 1.5, Int(old * 4) < Int(new * 4) else { return }
                    react(checkpoint: true)
                }
                .id(session.id)
        }
        .onChange(of: session.phase) { react(checkpoint: false) }
    }

    private var footer: some View {
        let running = session.pause == nil
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
        return VStack(spacing: wide ? 2 : 8) {
            Text(detail).font(.subheadline).multilineTextAlignment(.center)
            layout {
                Button(action: toggle) {
                    Label(running ? "Pause" : "Resume", systemImage: running ? "pause" : "play")
                        .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: Design.mobileTarget)
                        .foregroundStyle(trail.ground).background(trail.accent, in: Capsule())
                }
                Button(action: finish) {
                    Label(finishLabel, systemImage: session.resting ? "forward.end" : session.task.isEmpty ? "stop" : "checkmark")
                        .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: Design.mobileTarget)
                        .background(Trail.secondary, in: Capsule())
                }
            }
            if !session.resting && !session.task.isEmpty {
                Button(action: stop) { Text(Design.endSession).frame(minHeight: Design.mobileTarget) }
            }
        }.buttonStyle(Press()).foregroundStyle(Trail.footerInk).font(Design.actionLabel)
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
        .background(trail.ground)
    }
}
#endif
