import SwiftUI

#if os(iOS)
    import UIKit
#elseif os(macOS)
    import AppKit
#endif

@MainActor
enum Feedback {
    static func focusStarted() {
        #if os(iOS)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #elseif os(macOS)
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        #endif
    }

    static func phase() {
        #if os(iOS)
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        #elseif os(macOS)
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        #endif
    }

    static func success() {
        #if os(iOS)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        #elseif os(macOS)
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        #endif
    }
}

extension Design {
    static let textSizes = DynamicTypeSize.small ... DynamicTypeSize.accessibility2
    #if os(macOS)
        static let controlTarget = desktopTarget
    #else
        static let controlTarget = mobileTarget
    #endif
    static func durationText(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60) hr" + (minutes % 60 == 0 ? "" : " \(minutes % 60) min")
    }
    static var pageHeading: Font { .custom("GoogleSans-Regular", size: pageTitle, relativeTo: .largeTitle) }
    static var sectionHeading: Font { .custom("GoogleSans-Regular", size: sectionTitle, relativeTo: .body) }
    static var taskHeading: Font { .custom("GoogleSans-Regular", size: taskTitle, relativeTo: .body) }
    static var summaryHeading: Font { .custom("GoogleSans-Regular", size: summaryTitle, relativeTo: .title3) }
    static var actionLabel: Font { .custom("GoogleSans-Regular", size: 15, relativeTo: .callout) }
    static var pressMotion: Animation { .easeOut(duration: Double(pressMs) / 1000) }
    static var arrivalMotion: Animation { .snappy(duration: Double(arrivalMs) / 1000) }
    static var phaseMotion: Animation { .easeOut(duration: Double(phaseMs) / 1000) }
}

extension Notification.Name {
    static let newTaskRequest = Notification.Name("Camber.newTaskRequest")
}

struct BackToPlan: View {
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            Label(Design.backToPlan, systemImage: "chevron.down")
                .font(Design.actionLabel).foregroundStyle(Design.muted(scheme))
                .frame(minHeight: Design.controlTarget).contentShape(Rectangle())
        }.buttonStyle(Press())
    }
}

struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            #if os(macOS)
                .modifier(MacHover())
            #endif
    }
}

extension View {
    // Keep symbols inside their fixed touch surfaces as adjacent text grows.
    func controlSymbol() -> some View { fontWeight(.light).dynamicTypeSize(...DynamicTypeSize.xxxLarge) }

    func controlCapsule(_ fill: Color, scheme: ColorScheme, primary: Bool = false) -> some View {
        background(fill.opacity(primary ? 1 : 0.92), in: Capsule())
            .overlay {
                Capsule().strokeBorder(primary ? Color.clear : Design.edge(scheme), lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }

    #if os(iOS)
        // Measure whole lines so a long name can scroll without moving the controls.
        func timerTitleLines(_ lines: Int, for session: Session) -> some View {
            lineLimit(lines).fixedSize(horizontal: false, vertical: true).hidden().overlay {
                ScrollView { self }.scrollBounceBehavior(.basedOnSize).id(session.id)
            }
        }
    #endif

    @ViewBuilder func formAction(primary: Bool = false) -> some View {
        #if os(iOS)
            buttonStyle(FormAction(primary: primary))
        #else
            if primary { buttonStyle(.borderedProminent).tint(actionFill) }
            else { self }
        #endif
    }
}

// Keep the visible capsule compact while making the full action row tappable.
private struct FormAction: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Design.actionLabel)
            .foregroundStyle(primary && enabled ? Color.white : Design.muted(scheme))
            .padding(.horizontal, primary ? 14 : 0)
            .padding(.vertical, 7)
            .background(primary ? (enabled ? actionFill : Design.canvas(scheme)) : Color.clear, in: Capsule())
            .frame(minWidth: Design.controlTarget, minHeight: Design.controlTarget)
            .contentShape(Rectangle())
    }
}

@Observable
final class CalendarPull {
    private(set) var expanded = false
    private(set) var progress: CGFloat = 0
    private let travel = Design.controlTarget * 5

    func drag(_ distance: CGFloat, reduced: Bool) {
        guard !reduced else { return }
        progress = min(1, max(0, (expanded ? 1 : 0) + distance / travel))
    }

    func finish(_ distance: CGFloat, reduced: Bool) {
        let open = expanded ? distance > -travel / 4 : distance > travel / 4
        expanded = open
        withAnimation(reduced ? nil : .easeOut(duration: Double(Design.arrivalMs) / 1000)) {
            progress = open ? 1 : 0
        }
    }

    func toggle(reduced: Bool) {
        finish(expanded ? -travel : travel, reduced: reduced)
    }
}

#if os(iOS)
    // Resolve both axes in one recognizer. A second drag on the date buttons
    // can win the upward gesture before the scroll view sees it.
    private struct CalendarPan: UIViewRepresentable {
        let pull: CalendarPull
        let reduced: Bool
        let page: (CGFloat) -> Void

        final class Anchor: UIView, UIGestureRecognizerDelegate {
            var pull: CalendarPull?
            var reduced = false
            var page: ((CGFloat) -> Void)?
            private var horizontal = false
            private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(handleCalendarPan(_:)))

            override func didMoveToWindow() {
                super.didMoveToWindow()
                pan.view?.removeGestureRecognizer(pan)
                guard window != nil else { return }
                var parent = superview
                while let view = parent, !(view is UIScrollView) { parent = view.superview }
                guard let scroll = parent as? UIScrollView else { return }
                pan.maximumNumberOfTouches = 1
                pan.delegate = self
                scroll.addGestureRecognizer(pan)
                scroll.panGestureRecognizer.require(toFail: pan)
            }

            override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
                guard let scroll = pan.view as? UIScrollView, let pull else { return false }
                let velocity = pan.velocity(in: scroll)
                horizontal = abs(velocity.x) > abs(velocity.y)
                if horizontal {
                    let point = pan.location(in: self)
                    let delta = pan.translation(in: self)
                    return bounds.contains(CGPoint(x: point.x - delta.x, y: point.y - delta.y))
                }
                guard scroll.contentOffset.y <= -scroll.adjustedContentInset.top + 1 else { return false }
                // Let short windows scroll to the final week rather than
                // intercepting every upward swipe as a request to collapse.
                if pull.expanded && convert(bounds, to: scroll).maxY > scroll.bounds.maxY - scroll.adjustedContentInset.bottom {
                    return false
                }
                return pull.expanded ? velocity.y < 0 : velocity.y > 0
            }

            @objc private func handleCalendarPan(_ gesture: UIPanGestureRecognizer) {
                let translation = gesture.translation(in: window)
                if horizontal {
                    if gesture.state == .ended && abs(translation.x) > 26 { page?(translation.x) }
                    return
                }
                let dy = translation.y
                switch gesture.state {
                case .began, .changed: pull?.drag(dy, reduced: reduced)
                case .ended: pull?.finish(dy, reduced: reduced)
                case .cancelled, .failed: pull?.finish(0, reduced: reduced)
                default: break
                }
            }
        }

        func makeUIView(context: Context) -> Anchor { Anchor() }
        func updateUIView(_ view: Anchor, context: Context) {
            view.pull = pull
            view.reduced = reduced
            view.page = page
        }
    }
#endif

// Only the clip and offset depend on the finger position. Keep the calendar
// arithmetic, task lookup and date buttons out of per-frame gesture updates.
private struct WeekWindow: ViewModifier {
    let pull: CalendarPull
    let anchor: Int

    func body(content: Content) -> some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            .offset(y: CGFloat(anchor) * Design.controlTarget * (pull.progress - 1))
            .frame(height: Design.controlTarget * (1 + 5 * pull.progress), alignment: .top)
            .clipped()
            .contentShape(Rectangle())
    }
}

struct WeekStrip: View {
    let date: Date
    let tasks: [Item]
    let repeats: Set<String>
    let pull: CalendarPull
    let choose: (Date) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.layoutDirection) private var direction
    private let calendar = Calendar.current
    private func shift(_ step: Int) {
        let unit: Calendar.Component = pull.expanded ? .month : .weekOfYear
        guard let next = calendar.date(byAdding: unit, value: step, to: date) else { return }
        if !pull.expanded, let week = calendar.dateInterval(of: .weekOfYear, for: next) {
            choose(week.contains(.now) ? .now : week.start)
        } else { choose(next) }
    }

    private func cell(_ value: Date, busy: Bool, visible: Bool) -> some View {
        let active = calendar.isDate(date, inSameDayAs: value)
        let today = calendar.isDateInToday(value)
        let local = calendar.isDate(value, equalTo: date, toGranularity: .month)
        let accent = Design.focusSignal(scheme)
        let ink = local ? Design.ink(scheme) : Design.calendarMuted(scheme)
        return Button {
            if active { pull.toggle(reduced: reduced) } else { choose(value) }
        } label: {
            Text(value, format: .dateTime.day())
                .font(.system(size: Design.dayNumber).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.75)
                .foregroundStyle(active ? Color.white : today ? Design.canvas(scheme) : ink)
                .frame(width: Design.dayCircle, height: Design.dayCircle)
                .background(active ? actionFill : today ? accent : .clear, in: Circle())
                .overlay {
                    if today && !active { Circle().strokeBorder(accent) }
                    if busy && !active {
                        Circle().fill(today ? Design.canvas(scheme) : local ? accent : Design.calendarMuted(scheme))
                            .frame(width: Design.dayDot, height: Design.dayDot).offset(y: 13)
                    }
                }
                .frame(maxWidth: .infinity).frame(height: Design.controlTarget)
                .contentShape(Rectangle())
        }.buttonStyle(Press())
            .accessibilityElement(children: .combine)
            .accessibilityLabel(value.formatted(date: .complete, time: .omitted))
            .accessibilityHidden(!visible)
            .disabled(!visible)
            .accessibilityAddTraits(active ? .isSelected : [])
            .accessibilityValue(busy ? "Has open tasks" : "")
            .accessibilityHint(active ? (pull.expanded ? Design.showWeek : Design.showMonth) : "Show tasks")
    }

    var body: some View {
        let month = calendar.dateInterval(of: .month, for: date)?.start ?? date
        let start = calendar.dateInterval(of: .weekOfYear, for: month)?.start ?? month
        let anchor = (calendar.dateComponents([.day], from: start, to: date).day ?? 0) / 7
        let busy = repeats.union(tasks.lazy.filter { !$0.done }.map(\.day))
        let previous = pull.expanded ? "Previous month" : "Previous week"
        let next = pull.expanded ? "Next month" : "Next week"
        HStack(spacing: 0) {
            #if os(macOS)
                Button {
                    shift(-1)
                } label: {
                    Image(systemName: "chevron.backward").controlSymbol().frame(width: Design.desktopTarget, height: Design.desktopTarget)
                        .contentShape(Rectangle())
                }.buttonStyle(Press()).accessibilityLabel(previous).help(previous)
            #endif
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(0..<7) { column in
                        Text(calendar.shortStandaloneWeekdaySymbols[(calendar.firstWeekday - 1 + column) % 7])
                            .font(.system(size: Design.weekday)).lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(Design.calendarMuted(scheme)).frame(maxWidth: .infinity)
                    }
                }.frame(height: Design.weekdayHeight).accessibilityHidden(true)
                VStack(spacing: 0) {
                    ForEach(0..<6) { row in
                        let visible = pull.expanded || row == anchor
                        HStack(spacing: 0) {
                            ForEach(0..<7) { column in
                                if let day = calendar.date(byAdding: .day, value: row * 7 + column, to: start) {
                                    cell(day, busy: busy.contains(day.day), visible: visible)
                                }
                            }
                        }
                        // Recreate newly revealed controls so accessibility uses
                        // their visible hit areas. Keep the anchor row stable.
                        .id(visible ? row : row + 6).transition(.identity)
                    }
                }
                .modifier(WeekWindow(pull: pull, anchor: anchor))
            }
            #if os(macOS)
                Button {
                    shift(1)
                } label: {
                    Image(systemName: "chevron.forward").controlSymbol().frame(width: Design.desktopTarget, height: Design.desktopTarget)
                        .contentShape(Rectangle())
                }.buttonStyle(Press()).accessibilityLabel(next).help(next)
            #endif
        }.contentShape(Rectangle())
            #if os(iOS)
                .background(CalendarPan(pull: pull, reduced: reduced) { dx in
                    shift((dx < 0) != (direction == .rightToLeft) ? 1 : -1)
                })
            #else
                .simultaneousGesture(
                    DragGesture(minimumDistance: 12, coordinateSpace: .global)
                    .onChanged { drag in
                        if abs(drag.translation.height) > abs(drag.translation.width) {
                            pull.drag(drag.translation.height, reduced: reduced)
                        }
                    }.onEnded { drag in
                        pull.finish(abs(drag.translation.height) > abs(drag.translation.width) ? drag.translation.height : 0, reduced: reduced)
                        if abs(drag.translation.width) > abs(drag.translation.height) {
                            guard abs(drag.translation.width) > 26 else { return }
                            shift((drag.translation.width < 0) != (direction == .rightToLeft) ? 1 : -1)
                        }
                    }
                )
            #endif
            .accessibilityAction(named: Text(next)) { shift(1) }
            .accessibilityAction(named: Text(previous)) { shift(-1) }
            .accessibilityAction(named: Text(pull.expanded ? Design.showWeek : Design.showMonth)) {
                pull.toggle(reduced: reduced)
            }
    }
}

// The book, head and accent settle independently over a stationary desk.
struct Companions: View {
    var finished = false
    var compact = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var appeared = false

    // These shared PNGs are loose bundle resources, outside the asset catalog.
    private static func layer(_ name: String) -> Image {
        if let url = Bundle.main.url(forResource: "companion_" + name, withExtension: "png") {
            #if os(macOS)
                if let image = NSImage(contentsOf: url) { return Image(nsImage: image) }
            #else
                if let image = UIImage(contentsOfFile: url.path) { return Image(uiImage: image) }
            #endif
        }
        return Image(systemName: "book")
    }
    private static let artwork = Dictionary(uniqueKeysWithValues:
        ["desk", "plan", "done", "open", "closed", "check", "rays", "header"].flatMap { name in
            [name, name + "_dark"].map { ($0, layer($0)) }
        })
    private func image(_ name: String) -> some View {
        Self.artwork[name + (scheme == .dark ? "_dark" : "")]!
            .renderingMode(.original).resizable().scaledToFit()
    }

    var body: some View {
        if compact {
            image("header").frame(width: 62, height: 53).accessibilityHidden(true)
        } else {
            let settled = appeared || reduced
            let origin = finished ? UnitPoint(x: 323.0 / 480, y: 45.0 / 144) : UnitPoint(x: 150.0 / 480, y: 65.0 / 144)
            ZStack {
                image("desk")
                image(finished ? "done" : "plan")
                    .keyframeAnimator(initialValue: 0.0, trigger: appeared) { head, angle in
                        head.rotationEffect(.degrees(reduced ? 0 : angle), anchor: UnitPoint(x: 0.5, y: 0.63))
                    } keyframes: { _ in
                        MoveKeyframe(finished ? 6.0 : -10.0)
                        CubicKeyframe(finished ? -3.0 : 0.0, duration: finished ? 0.32 : 0.7)
                        CubicKeyframe(finished ? 1.0 : -8.0, duration: finished ? 0.32 : 1.1)
                        CubicKeyframe(0.0, duration: finished ? 0.3 : 0.8)
                    }
                image(finished ? "closed" : "open")
                    .scaleEffect(x: 1, y: settled ? 1 : (finished ? 1.42 : 0.8), anchor: UnitPoint(x: 0.5, y: 0.86))
                    .animation(reduced ? nil : .easeInOut(duration: 0.43), value: appeared)
                image(finished ? "check" : "rays")
                    .scaleEffect(settled ? 1 : 0, anchor: origin)
                    .animation(reduced ? nil : .spring(duration: 0.48, bounce: 0.22).delay(finished ? 0.35 : 0.15), value: appeared)
            }
            .aspectRatio(10.0 / 3.0, contentMode: .fit)
            .frame(maxWidth: 480)
            .accessibilityHidden(true)
            .onAppear { if !reduced { appeared = true } }
        }
    }
}

struct OpenDay: View {
    var completed = 0
    var focused = 0
    var showTasks: (() -> Void)?
    @Environment(\.colorScheme) private var scheme
    private var summary: String {
        let count = completed == 1 ? "1 task" : "\(completed) tasks"
        #if os(macOS)
        return count + " completed" + (focused > 0 ? " · \(Design.durationText(focused)) focused" : "")
        #else
        return count + (focused > 0 ? " · \(Design.durationText(focused)) focused" : "")
        #endif
    }
    var body: some View {
        VStack(spacing: 6) {
            Companions(finished: completed > 0).id(completed > 0).padding(.bottom, 8)
            Text(completed > 0 ? Design.allDone : Design.emptyDay)
                .font(.custom("GoogleSans-Regular", size: Design.emptyTitle, relativeTo: .title2))
            if let showTasks {
                Button(action: showTasks) {
                    HStack(spacing: 6) {
                        Text(summary).font(Design.actionLabel)
                        Image(systemName: "chevron.down").font(.caption).controlSymbol()
                    }.foregroundStyle(Design.focusSignal(scheme))
                        .padding(.horizontal, 12).frame(minHeight: Design.controlTarget)
                }.buttonStyle(Press()).help("Show completed tasks").accessibilityHint("Show completed tasks")
            } else if completed == 0 {
                Text(Design.dayHint).font(.body).foregroundStyle(Design.muted(scheme))
            } else if focused > 0 {
                Text("\(Design.durationText(focused)) focused").font(.subheadline).foregroundStyle(Design.muted(scheme))
            }
        }.multilineTextAlignment(.center).padding(.vertical, completed > 0 && showTasks == nil ? 8 : 16)
            .frame(maxWidth: .infinity)
    }
}

#if os(iOS)
private struct FocusDial: View {
    let fraction: Double
    let signal: Color
    let paused: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var revealed = false

    var body: some View {
        FocusFace(fraction: fraction, signal: signal, paper: Design.canvas(scheme),
                  reveal: revealed || reduced || paused ? 1 : 0)
            .accessibilityHidden(true)
            .onAppear {
                withAnimation(reduced || paused ? nil : .linear(duration: Double(Design.dialMs) / 1000)) {
                    revealed = true
                }
            }
    }
}

/// Only the marks animate on entry. The arc and its endpoint always follow the session clock.
private struct FocusFace: View, Animatable {
    let fraction: Double
    let signal: Color
    let paper: Color
    var reveal: Double
    var animatableData: Double {
        get { reveal }
        set { reveal = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(center.x, center.y) - Design.dialInset
            guard radius > 0 else { return }
            context.translateBy(x: center.x, y: center.y)
            let rim = Path(ellipseIn: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius))
            context.fill(rim, with: .radialGradient(
                Gradient(colors: [signal.opacity(0), signal.opacity(0.063)]),
                center: .zero, startRadius: radius * 0.58, endRadius: radius))
            context.stroke(rim, with: .color(signal.opacity(0.16)), lineWidth: Design.mobileDialStroke)
            var arc = Path()
            let angle = Angle.degrees(360 * fraction - 90)
            arc.addArc(center: .zero, radius: radius, startAngle: .degrees(-90), endAngle: angle, clockwise: false)
            if fraction > 0 {
                context.stroke(fraction >= 1 ? rim : arc, with: .color(signal),
                               style: StrokeStyle(lineWidth: Design.mobileDialStroke, lineCap: .round))
            }
            let step = size.width >= 270 ? 1 : 5
            for i in stride(from: 0, to: 60, by: step) {
                let quarter = i.isMultiple(of: 15)
                let hour = i.isMultiple(of: 5)
                let t = min(1, max(0, reveal * 2 - Double(min(i, 60 - i)) / 30))
                let edge = -radius + 12 + CGFloat(6 * (1 - t) * (1 - t))
                let length: CGFloat = quarter ? 7 : hour ? 5 : 2
                let intensity = quarter ? 0.65 : hour ? 0.43 : 0.25
                let opacity = intensity * t * (Double(i) < fraction * 60 ? 1 : 0.42)
                var tick = Path()
                tick.move(to: CGPoint(x: 0, y: edge))
                tick.addLine(to: CGPoint(x: 0, y: edge + length))
                context.stroke(tick, with: .color(signal.opacity(opacity)),
                               style: StrokeStyle(lineWidth: hour ? 2 : 1.5, lineCap: .round))
                context.rotate(by: .degrees(Double(6 * step)))
            }
            if fraction > 0 {
                context.rotate(by: angle)
                context.translateBy(x: radius, y: 0)
                func dot(_ r: CGFloat) -> Path {
                    Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))
                }
                context.fill(dot(11), with: .color(paper))
                context.fill(dot(6 + CGFloat(reveal) * 2), with: .color(signal))
                context.fill(dot(3), with: .color(paper))
            }
        }
    }
}
#endif

private struct Dial: View {
    let fraction: Double
    let expanded: Bool
    let signal: Color
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var revealed = false

    var body: some View {
        let weight: CGFloat = expanded ? Design.dialStroke : 3
        let inset = expanded ? Design.dialInset : weight / 2
        let progress = min(1, max(0, fraction))
        ZStack {
            Circle().inset(by: inset).stroke(signal.opacity(0.21), lineWidth: weight)
            Circle().inset(by: inset).trim(from: 0, to: CGFloat(progress))
                .stroke(signal, style: StrokeStyle(lineWidth: weight, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if expanded {
                GeometryReader { proxy in
                    let radius = proxy.size.width / 2 - inset
                    ForEach(0..<12, id: \.self) { i in
                        let major = i.isMultiple(of: 3)
                        Capsule().fill(signal.opacity(major ? 0.49 : 0.27))
                            .frame(width: 2, height: major ? 8 : 5)
                            .offset(y: -radius + (major ? 15 : 13.5) + (revealed ? 0 : 6))
                            .rotationEffect(.degrees(Double(i * 30)))
                            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                            .opacity(revealed ? 1 : 0)
                    }
                    if progress > 0 {
                        Circle().fill(signal).frame(width: 12, height: 12)
                            .scaleEffect(revealed ? 1 : 0.67)
                            .background(Design.canvas(scheme), in: Circle().inset(by: -3))
                            .offset(y: -radius).rotationEffect(.degrees(360 * progress))
                            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                    }
                }
            }
        }.accessibilityHidden(true).onAppear {
            guard expanded else { return }
            withAnimation(reduced ? nil : .easeOut(duration: Double(Design.dialMs) / 1000)) {
                revealed = true
            }
        }
    }
}

struct DayProgress: View {
    let count: Int
    let total: Int
    let remaining: Int
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme
    private var summary: String { "\(count) of \(total) done" }
    private var detail: String { "\(Design.durationText(remaining)) left" }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(summary)
                Spacer()
                Text(detail)
            }.font(.subheadline).foregroundStyle(Design.muted(scheme))
            if count > 0 {
                ProgressView(value: Double(count), total: Double(total))
                    .animation(reduced ? nil : Design.phaseMotion, value: count)
                    .accessibilityLabel("Day progress")
            }
        }
        #if os(iOS)
            // Expose the whole summary instead of a separate four-point bar.
            .accessibilityRepresentation {
                ProgressView("Day progress", value: Double(count), total: Double(total))
                    .accessibilityValue("\(summary), \(detail)")
            }
        #endif
    }
}

// Keep the one-second refresh local to the clock or progress indicator. No ticks while paused.
struct SessionTime<Content: View>: View {
    let session: Session
    let end: Date
    @ViewBuilder let content: (TimeInterval) -> Content
    #if os(macOS)
        @EnvironmentObject private var clock: MenuClock.WindowFace
    #endif

    var body: some View {
        #if os(macOS)
            content(clock.remaining)
        #else
            if let pause = session.pause {
                content(max(0, Double(session.clockEnd - pause) / 1000))
            } else {
                // Anchor both views to the deadline, even after returning to the
                // plan partway through a second or resuming a remote session.
                let tick = end.addingTimeInterval(-ceil(max(0, end.timeIntervalSinceNow)))
                TimelineView(.periodic(from: tick, by: 1)) { context in
                    content(max(0, end.timeIntervalSince(context.date)))
                }
            }
        #endif
    }
}

struct TimerCard: View {
    @ObservedObject var store: Store
    let session: Session
    let expanded: Bool
    var dialSize: CGFloat = Design.dialSize
    var sideBySide = false
    var expand: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    private var signal: Color { session.style.signal(scheme) }
    private var field: Color { session.style.field(scheme) }
    private var detail: String {
        if session.pause != nil || session.preparing {
            return "\(Int(duration / 60)) min " + (session.resting ? "break" : "focus")
        }
        let time = store.plan.end(session).formatted(date: .omitted, time: .shortened)
        return session.resting || session.rest == 0 ? "Ends \(time)" : "\(session.rest) min break at \(time)"
    }
    private var finishLabel: String {
        session.resting ? Design.skipBreak : session.task.isEmpty ? Design.endSession : Design.finishTask
    }
    private var finish: () -> Void {
        if session.resting || session.task.isEmpty {
            return { store.stop(session) }
        }
        // Capture the displayed version when building the button. An update
        // between rendering and activation must not retarget the action.
        let task = store.plan.tasks.first { $0.id == session.task && !$0.done }
        return {
            if let task { store.act("finish", task, session: session) }
        }
    }
    private var controls: some View {
        let running = session.pause == nil
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Button {
                store.send(running ? "pause" : "resume", ["target": session.id])
            } label: {
                Label(running ? "Pause" : "Resume", systemImage: running ? "pause" : "play")
                    .foregroundStyle(field).padding(.horizontal, 16).frame(minHeight: 42)
                    .controlCapsule(signal, scheme: scheme, primary: true)
                    .frame(minHeight: Design.mobileTarget)
            }
            Button(action: finish) {
                Text(finishLabel).padding(.horizontal, 18).frame(minHeight: 42)
                    .foregroundStyle(signal).controlCapsule(field, scheme: scheme)
                    .frame(minHeight: Design.mobileTarget)
            }
        }.buttonStyle(Press()).font(Design.actionLabel)
    }

    private func digits(_ remaining: TimeInterval) -> some View {
        let seconds = Int(ceil(remaining))
        let label = TimerStyle.clockText(seconds)
        #if FOCUS_SMOKE_TEST
            let _ = ClockRenderProbe.window(label, expanded: expanded)
        #endif
        #if os(iOS)
            let size = Design.mobileTimerDigits
            let scale: CGFloat = sideBySide ? 0.27 : expanded ? 0.4 : 0.56
        #else
            let size = Design.timerDigits
            let scale: CGFloat = 0.56
        #endif
        return Text(verbatim: label).monospacedDigit()
            .font(.custom("GoogleSans-Regular", fixedSize: expanded ? size : 21))
            .lineLimit(1).minimumScaleFactor(scale)
            .accessibilityLabel(Text(verbatim: TimerStyle.remainingDescription(seconds)))
    }
    private var clock: some View {
        SessionTime(session: session, end: store.plan.clockEnd(session)) { digits($0) }
    }
    private var duration: TimeInterval { max(1, Double(session.end - session.start) / 1000) }
    private var phaseBadge: some View {
        Label(session.phase, systemImage: session.style.symbol).foregroundStyle(signal)
            .font(Design.sectionHeading).padding(.horizontal, 14).padding(.vertical, 7)
            .background {
                Capsule().fill(field).animation(reduced ? nil : Design.phaseMotion, value: session.phase)
            }
    }
    private var phaseDetail: some View {
        Text(detail).font(.subheadline).foregroundStyle(Design.muted(scheme))
            .multilineTextAlignment(.center)
    }
    private var progress: some View {
        SessionTime(session: session, end: store.plan.clockEnd(session)) { remaining in
            let fraction = min(1, remaining / (session.preparing ? 5 : duration))
            Group {
                #if os(iOS)
                    if expanded {
                        FocusDial(fraction: fraction, signal: signal, paused: session.pause != nil)
                    } else {
                        Dial(fraction: fraction, expanded: false, signal: signal)
                    }
                #else
                    Dial(fraction: fraction, expanded: expanded, signal: signal)
                #endif
            }.id(session.phase).transition(.identity)
        }
    }
    private func inlineTime(_ digits: some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            digits
            compactPhase.font(Design.actionLabel).fixedSize()
        }
    }
    @ViewBuilder private var compactPhase: some View {
        let phase = Text(session.phase).foregroundStyle(signal).contentTransition(.identity)
            .animation(reduced ? nil : Design.phaseMotion, value: session.phase)
        #if os(iOS)
            // Keep the controls and scroll viewport still through Pause and Resume.
            ZStack(alignment: .leading) {
                Text(Design.focusing).lineLimit(1).hidden()
                phase.lineLimit(1).minimumScaleFactor(0.4)
            }
        #else
            phase
        #endif
    }
    @ViewBuilder private var compactTime: some View {
        #if os(macOS)
            // The minimum window width fits this row. Probing alternate layouts
            // remeasures the live clock many times before the menu bar can draw.
            inlineTime(clock)
        #else
            // Measure both layouts with one snapshot instead of two live clocks.
            SessionTime(session: session, end: store.plan.clockEnd(session)) { remaining in
                let time = digits(remaining)
                ViewThatFits(in: .horizontal) {
                    inlineTime(time).fixedSize()
                    VStack(alignment: .leading, spacing: 1) {
                        time
                        compactPhase.font(.caption)
                    }
                }
            }
        #endif
    }
    private var strip: some View {
        HStack(spacing: 8) {
            Button { expand?() } label: {
                HStack(spacing: 8) {
                    progress.frame(width: 44, height: 44)
                        .overlay(Image(systemName: "chevron.up").controlSymbol().foregroundStyle(signal))
                    VStack(alignment: .leading, spacing: 2) {
                        compactTime.foregroundStyle(signal)
                        #if os(iOS)
                            if !typeSize.isAccessibilitySize { stripTitle }
                        #else
                            stripTitle
                        #endif
                    }
                }.frame(maxWidth: .infinity, minHeight: Design.controlTarget, alignment: .leading)
                    .contentShape(Rectangle())
            }.accessibilityHint(Design.expandTimer).help(Design.expandTimer)
            #if os(macOS)
                controls
            #else
                let running = session.pause == nil
                Button {
                    store.send(running ? "pause" : "resume", ["target": session.id])
                } label: {
                    Image(systemName: running ? "pause" : "play")
                        .controlSymbol()
                        .foregroundStyle(signal).frame(width: Design.mobileTarget, height: Design.mobileTarget)
                        .background(field, in: Circle())
                }.accessibilityLabel(running ? "Pause" : "Resume")
                Button(action: finish) {
                    Image(systemName: session.resting ? "forward.end" : session.task.isEmpty ? "stop" : "checkmark")
                        .controlSymbol()
                        .foregroundStyle(signal).frame(width: Design.mobileTarget, height: Design.mobileTarget)
                        .background(field, in: Circle())
                }.accessibilityLabel(finishLabel).accessibilityRemoveTraits(.isSelected)
            #endif
        }.buttonStyle(Press()).padding(.horizontal, 10).padding(.vertical, 10)
    }
    private var stripTitle: some View {
        Text(session.displayTitle)
            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1).font(.subheadline)
    }
    private var labelsOutside: Bool {
        #if os(iOS)
            sideBySide || dialSize < 310 || typeSize >= .xxLarge || (dialSize < 336 && typeSize >= .xLarge)
        #else
            typeSize.isAccessibilitySize
        #endif
    }
    private var clockFace: some View {
        ZStack {
            progress
            VStack(spacing: 10) {
                if !labelsOutside { phaseBadge }
                clock
                if !labelsOutside { phaseDetail }
            }.padding(.horizontal, 34)
        }.aspectRatio(1, contentMode: .fit).frame(maxWidth: dialSize)
    }
    #if os(iOS)
    func trailTimer(_ trail: Trail, viewport: CGSize) -> some View {
        TrailTimer(session: session, plan: store.plan, trail: trail, viewport: viewport, detail: detail,
                   finishLabel: finishLabel, collapse: { expand?() }, toggle: {
                       store.send(session.pause == nil ? "pause" : "resume", ["target": session.id])
                   }, finish: finish, stop: { store.stop(session) })
    }
    #endif
    var body: some View {
        Group {
            if expanded {
                if sideBySide {
                    HStack(spacing: 16) {
                        clockFace.frame(width: dialSize)
                        sessionDetails
                    }
                } else {
                    sessionDetails
                }
            } else { strip }
        }.foregroundStyle(Design.ink(scheme))
    }
    private var sessionDetails: some View {
        VStack(spacing: sideBySide ? 6 : 10) {
            #if os(iOS)
                HStack {
                    BackToPlan { expand?() }
                    Spacer()
                    TimerViewMenu().tint(Design.ink(scheme))
                }
            #endif
            Text(session.displayTitle)
                .font(.custom("GoogleSans-Regular", size: Design.timerTitle, relativeTo: .title))
                .multilineTextAlignment(.center)
                #if os(iOS)
                    .frame(maxWidth: .infinity)
                    .timerTitleLines(sideBySide || typeSize.isAccessibilitySize ? 2 : 5, for: session)
                #else
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : 5)
                    .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : 0.88)
                #endif
            #if os(iOS)
                if !session.resting, !session.task.isEmpty,
                   let task = store.plan.tasks.first(where: { $0.id == session.task }),
                   let step = task.subtasks.first(where: { !$0.done }) {
                    Text("\(Design.nextStep) · \(step.title)").font(.subheadline)
                        .foregroundStyle(Design.muted(scheme)).multilineTextAlignment(.center).lineLimit(2)
                }
            #endif
            if session.resting {
                VStack(spacing: 4) {
                    Text(Design.breakHint)
                    if let next = store.plan.upcomingOpenTasks().first {
                        Text("\(Design.nextUp) · \(next.title)").font(.subheadline).lineLimit(1)
                    }
                }.foregroundStyle(Design.muted(scheme))
            }
            if labelsOutside { phaseBadge }
            if !sideBySide {
                #if os(iOS)
                    clockFace.padding(.vertical, labelsOutside ? 0 : 14)
                #else
                    clockFace.padding(.vertical, 14)
                #endif
            }
            if labelsOutside { phaseDetail }
            controls
            if !session.resting && !session.task.isEmpty {
                Button {
                    store.stop(session)
                } label: {
                    Text(Design.endSession).frame(minHeight: Design.controlTarget)
                }.buttonStyle(Press()).foregroundStyle(Design.muted(scheme))
            }
        }
    }
}

struct WorkedTime: View {
    @Environment(\.colorScheme) private var scheme
    let entry: DayLog.Entry
    let log: DayLog
    let offset: Int64

    #if os(macOS)
        private struct Live<Content: View>: View {
            @EnvironmentObject private var clock: MenuClock.WindowFace
            let content: (Date) -> Content
            var body: some View { content(clock.date) }
        }
    #endif

    var body: some View {
        if entry.running {
            #if os(macOS)
                Live { time(at: $0) }
            #else
                TimelineView(.periodic(from: .now, by: 1)) { time(at: $0.date) }
            #endif
        } else {
            time(at: nil)
        }
    }

    private func time(at date: Date?) -> some View {
        let delta = date.map { max(0, min(Int64($0.timeIntervalSince1970 * 1000) + offset, log.until) - log.asOf) } ?? 0
        let seconds = Int((entry.displayMs + delta) / 1000)
        return Text(Design.focused + " " + TimerStyle.clockText(seconds))
            .font(.subheadline).monospacedDigit().foregroundStyle(Design.muted(scheme))
    }
}

struct TaskRow: View {
    let task: Item
    let preview: Bool
    let overdue: Bool
    let next: Bool
    let session: Session?
    let worked: WorkedTime?
    let showCompletedDetails: Bool
    let edit: () -> Void
    let act: (String) -> Void
    @State private var hovered = false
    @ScaledMetric(relativeTo: .subheadline) private var detailSize = Design.metadata
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        let active = !preview && session?.task == task.id && session?.resting == false
        let primary = next && session == nil
        let details = task.done && !showCompletedDetails ? task.contentSummary :
            (overdue ? task.dateLabel + "   ·   " : "") + task.details
        let field = active ? session?.style.field(scheme) ?? Design.selection(scheme)
                           : primary ? Design.taskField(scheme) : Design.selection(scheme)
        HStack(spacing: 5) {
            if preview {
                Image(systemName: "repeat").controlSymbol().foregroundStyle(Design.muted(scheme))
                    .frame(width: Design.controlTarget, height: Design.controlTarget)
            } else {
                Button {
                    act("done")
                } label: {
                    Image(systemName: task.done ? "checkmark.circle" : "circle")
                        .font(.title2).controlSymbol().foregroundStyle(task.done ? Design.focusSignal(scheme) : Design.muted(scheme)).frame(width: Design.controlTarget, height: Design.controlTarget)
                }.buttonStyle(Press()).accessibilityLabel((task.done ? "Reopen " : "Complete ") + task.title)
            }
            Button(action: edit) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(task.title).font(Design.taskHeading).lineSpacing(2)
                        .strikethrough(task.done)
                        .foregroundStyle(task.done ? Design.muted(scheme) : Design.ink(scheme))
                    if !details.isEmpty {
                        Text(details)
                            .font(.custom("GoogleSans-Regular", fixedSize: detailSize)).monospacedDigit().foregroundStyle(Design.muted(scheme))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    worked
                }.multilineTextAlignment(.leading).frame(
                    maxWidth: .infinity, minHeight: Design.controlTarget, alignment: .leading
                )
                .contentShape(Rectangle())
            }.help(preview ? Design.viewTask : task.archived ? "Edit series" : "Edit task")
            if preview {
                Button(action: edit) {
                    Text(Design.viewTask).font(Design.actionLabel).foregroundStyle(.tint)
                        .frame(minHeight: Design.controlTarget)
                }
            } else if !task.done && !active {
                Button {
                    act("start")
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "play").controlSymbol()
                        if primary && typeSize < .xxxLarge {
                            Text(Design.startFocus).font(Design.actionLabel).fixedSize()
                        }
                    }.padding(.horizontal, 11).frame(minWidth: 38, minHeight: 38)
                        .background(primary ? actionFill : Color.clear, in: Capsule())
                        .foregroundStyle(primary ? Color.white : session == nil ? Design.ink(scheme) : Design.muted(scheme))
                        .frame(minWidth: Design.controlTarget, minHeight: Design.controlTarget)
                }.buttonStyle(Press())
                    .accessibilityLabel((session == nil ? "Start " : "Switch focus to ") + task.title)
                    .help(session == nil ? Design.startFocus : Design.switchFocus)
            } else if active, let session {
                Button { act("expand") } label: {
                    Image(systemName: session.style.symbol).controlSymbol().foregroundStyle(session.style.signal(scheme))
                        .frame(width: Design.controlTarget, height: Design.controlTarget)
                }.accessibilityLabel("\(session.phase) · \(task.title). \(Design.expandTimer)").help(Design.expandTimer)
            }
        }.buttonStyle(Press()).padding(.horizontal, 10).padding(.vertical, primary ? 14 : 10)
            .background(
                field.opacity(active || primary ? 1 : hovered ? 0.5 : 0),
                in: RoundedRectangle(cornerRadius: Design.cardRadius)
            )
            .overlay {
                if primary {
                    RoundedRectangle(cornerRadius: Design.cardRadius).strokeBorder(Design.edge(scheme))
                        .allowsHitTesting(false)
                }
            }
            .animation(reduced ? nil : Design.phaseMotion, value: primary)
            .onHover { hovered = $0 }.animation(reduced ? nil : Design.pressMotion, value: hovered)
    }
}
