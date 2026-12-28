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
    static func plannedDuration(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes)m" }
        return "\(minutes / 60)h" + (minutes % 60 == 0 ? "" : " \(minutes % 60)m")
    }
    static var pageHeading: Font { .custom("GoogleSans-Regular", size: pageTitle, relativeTo: .largeTitle) }
    static var sectionHeading: Font { .custom("GoogleSans-Regular", size: sectionTitle, relativeTo: .body) }
    #if os(iOS)
        static var taskHeading: Font { .custom("GoogleSans-Regular", size: mobileTaskTitle, relativeTo: .body) }
        static let taskGap: CGFloat = 4
        static func detailInk(_ scheme: ColorScheme) -> Color { taskDetail(scheme) }
    #else
        static var taskHeading: Font { .custom("GoogleSans-Regular", size: taskTitle, relativeTo: .body) }
        static let taskGap: CGFloat = 5
        static func detailInk(_ scheme: ColorScheme) -> Color { muted(scheme) }
    #endif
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

#if os(macOS)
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

#endif

struct DayProgress: View {
    let count: Int
    let total: Int
    let remaining: Int
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme
    private var summary: String { count == 0 ? "\(total) tasks" : "\(count) of \(total) completed" }
    private var detail: String { "\(Design.plannedDuration(remaining)) planned" }

    var body: some View {
        VStack(spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    Text(summary).fixedSize()
                    Spacer(minLength: 12)
                    Text(detail).fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(summary)
                    Text(detail)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.font(.custom("GoogleSans-Regular", size: Design.metadata, relativeTo: .subheadline))
                .foregroundStyle(Design.muted(scheme))
            if count > 0 {
                ProgressView(value: Double(count), total: Double(total))
                    .transition(.scale(scale: 0, anchor: .leading))
                    .accessibilityLabel("Day progress")
            }
        }
        .animation(reduced ? nil : Design.phaseMotion, value: count)
        #if os(iOS)
        // Expose the whole summary instead of a separate four-point bar.
            .accessibilityRepresentation {
                ProgressView("Day progress", value: Double(count), total: Double(total))
                    .accessibilityValue("\(summary), \(Design.durationText(remaining)) planned")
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

extension Plan {
    func phaseDetail(_ session: Session) -> String {
        let minutes = Int((session.end - session.start) / 60_000)
        let next = min(30, session.remainingFocus)
        let detail: String
        if session.pause != nil || session.preparing {
            detail = "\(minutes) min " + (session.resting ? "break" : "focus")
        } else {
            let transition = session.intermediateBreak || (!session.resting && session.rest > 0)
            let time = end(session).addingTimeInterval(transition ? session.leadIn : 0)
                .formatted(date: .omitted, time: .shortened)
            if session.intermediateBreak { return "\(next) min focus resumes at \(time)" }
            detail = transition ? "\(session.rest) min break at \(time)" : "Ends \(time)"
        }
        if session.intermediateBreak { return "\(detail) · Next: \(next) min focus" }
        if session.remainingFocus > 0 { return "\(detail) · \(session.remainingFocus) min focus left after break" }
        if session.keepOpen && !session.resting { return "\(detail) · Task stays open" }
        return detail
    }
}

struct NextStep: View {
    let title: String
    let complete: () -> Void

    var body: some View {
        Button(action: complete) {
            Label("\(Design.nextStep) · \(title)", systemImage: "circle")
                .font(.subheadline).lineLimit(2).multilineTextAlignment(.leading)
                .frame(minHeight: Design.controlTarget).contentShape(Rectangle())
        }.buttonStyle(Press()).accessibilityLabel("\(Design.nextStep): \(title)")
            .accessibilityHint("Marks this step complete").help("Complete step: \(title)")
    }
}

struct TimerCard: View {
    @ObservedObject var store: Store
    let session: Session
    #if os(macOS)
        let expanded: Bool
        var dialSize: CGFloat = Design.dialSize
    #else
        var trail: Trail? = nil
        private var expanded: Bool { trail != nil }
        var viewport: CGSize = .zero
    #endif
    var expand: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    private var signal: Color { session.style.signal(scheme) }
    private var field: Color { session.style.field(scheme) }
    private var detail: String { store.plan.phaseDetail(session) }
    private var step: NextStep? {
        guard !session.resting, !session.task.isEmpty,
              let task = store.plan.tasks.first(where: { $0.id == session.task && !$0.done }),
              let step = task.subtasks.first(where: { !$0.done }) else { return nil }
        return NextStep(title: step.title) { store.act("step", task, session: session) }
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
    #if os(macOS)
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

    #endif

    private func digits(_ remaining: TimeInterval) -> some View {
        let seconds = Int(ceil(remaining))
        let label = TimerStyle.clockText(seconds)
        #if FOCUS_SMOKE_TEST
            let _ = ClockRenderProbe.window(label, expanded: expanded)
        #endif
        #if os(iOS)
            let digits = session.preparing && session.pause == nil
                ? "\(session.resting ? Design.breakIn : Design.focusIn) \(seconds)s" : label
            let size = Design.mobileClock
        #else
            let digits = label
            let size: CGFloat = expanded ? Design.timerDigits : 21
        #endif
        return Text(verbatim: digits).monospacedDigit()
            .font(.custom("GoogleSans-Regular", fixedSize: size))
            .lineLimit(1).minimumScaleFactor(0.5)
            .accessibilityLabel(Text(verbatim: TimerStyle.remainingDescription(seconds)))
    }
    private var clock: some View {
        SessionTime(session: session, end: store.plan.clockEnd(session)) { digits($0) }
    }
    private var duration: TimeInterval { max(1, Double(session.end - session.start) / 1000) }
    #if os(macOS)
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
            Dial(fraction: fraction, expanded: expanded, signal: signal).id(session.phase).transition(.identity)
        }
    }
    private var compactTime: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            clock
            Text(session.phase).foregroundStyle(signal).contentTransition(.identity)
                .animation(reduced ? nil : Design.phaseMotion, value: session.phase)
                .font(Design.actionLabel).fixedSize()
        }
    }
    #else
    private var stripCaption: some View {
        Text(session.resting ? session.breakCaption : session.title)
            .font(.custom("GoogleSans-Regular", size: Design.metadata, relativeTo: .subheadline))
            .lineLimit(typeSize >= .xxxLarge ? 2 : 1).foregroundStyle(Design.ink(scheme))
            .accessibilityLabel("\(session.phase) · \(session.intermediateBreak ? session.breakCaption : session.displayTitle)")
    }
    #endif
    private var strip: some View {
        HStack(spacing: Design.controlGap) {
            Button { expand?() } label: {
                HStack(spacing: stripGap) {
                    #if os(macOS)
                        progress.frame(width: 44, height: 44)
                            .overlay(Image(systemName: "chevron.up").controlSymbol().foregroundStyle(signal))
                    #else
                        Image(systemName: "chevron.up").controlSymbol().foregroundStyle(Design.ink(scheme))
                            .frame(width: Design.mobileTarget, height: Design.mobileTarget).accessibilityHidden(true)
                    #endif
                    VStack(alignment: .leading, spacing: 2) {
                        #if os(iOS)
                            clock.foregroundStyle(signal)
                            stripCaption
                        #else
                            compactTime.foregroundStyle(signal)
                            Text(session.intermediateBreak ? session.breakCaption : session.displayTitle)
                                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1).font(.subheadline)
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
                        .font(.system(size: 18)).controlSymbol()
                        .foregroundStyle(Design.canvas(scheme)).frame(width: Design.mobileTarget, height: Design.mobileTarget)
                        .background(signal, in: Circle())
                        .contentTransition(reduced ? .identity : .symbolEffect(.replace))
                        .animation(reduced ? nil : Design.arrivalMotion, value: running)
                }.accessibilityLabel(running ? "Pause" : "Resume")
                Button(action: finish) {
                    Image(systemName: session.resting ? "forward.end" : session.task.isEmpty ? "stop" : "checkmark")
                        .font(.system(size: 18)).controlSymbol()
                        .foregroundStyle(Design.ink(scheme)).frame(width: Design.mobileTarget, height: Design.mobileTarget)
                        .controlCapsule(Design.selection(scheme), scheme: scheme)
                }.accessibilityLabel(finishLabel).accessibilityRemoveTraits(.isSelected)
            #endif
        }.buttonStyle(Press())
            #if os(iOS)
                .padding(.leading, 4).padding(.trailing, Design.controlGap)
            #else
                .padding(.horizontal, 10)
            #endif
            .padding(.vertical, 10)
    }
    private var stripGap: CGFloat {
        #if os(iOS)
            2
        #else
            Design.controlGap
        #endif
    }
    #if os(macOS)
    private var labelsOutside: Bool { typeSize.isAccessibilitySize }
    private var clockFace: some View {
        ZStack {
            progress
            VStack(spacing: 10) {
                if !labelsOutside { phaseBadge }
                clock
                if !labelsOutside { phaseDetail }
            }.padding(.horizontal, 34)
        }.aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: step == nil ? dialSize : max(220, dialSize - 50))
    }
    private var sessionDetails: some View {
        VStack(spacing: 10) {
            Text(session.displayTitle)
                .font(.custom("GoogleSans-Regular", size: Design.timerTitle, relativeTo: .title))
                .multilineTextAlignment(.center)
                .lineLimit(typeSize.isAccessibilitySize ? 3 : 5)
                .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : 0.88)
            if session.resting {
                VStack(spacing: 4) {
                    Text(Design.breakHint)
                    if let next = store.plan.afterBreak(session) {
                        Text("\(Design.nextUp) · \(next)").font(.subheadline).lineLimit(1)
                    }
                }.foregroundStyle(Design.muted(scheme))
            } else { step }
            if labelsOutside { phaseBadge }
            clockFace.padding(.vertical, 14)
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
    #endif

    var body: some View {
        #if os(macOS)
            Group {
                if expanded { sessionDetails } else { strip }
            }.foregroundStyle(Design.ink(scheme))
        #else
            if let trail {
                TrailTimer(session: session, plan: store.plan, trail: trail, viewport: viewport, step: step, detail: detail,
                           finishLabel: finishLabel, collapse: { expand?() }, toggle: {
                               store.send(session.pause == nil ? "pause" : "resume", ["target": session.id])
                           }, finish: finish, stop: { store.stop(session) })
            } else { strip }
        #endif
    }
}

// Only these small labels subscribe to clock ticks, and only while their
// ledger entry is running. On Mac they share the visible window's clock.
private struct LedgerTime<Content: View>: View {
    let running: Bool
    let log: DayLog
    let offset: Int64
    let content: (Int64) -> Content

    #if os(macOS)
        private struct Live<Label: View>: View {
            @EnvironmentObject private var clock: MenuClock.WindowFace
            let content: (Date) -> Label
            var body: some View { content(clock.date) }
        }
    #endif

    var body: some View {
        if running {
            #if os(macOS)
                Live { time(at: $0) }
            #else
                TimelineView(.periodic(from: .now, by: 1)) { time(at: $0.date) }
            #endif
        } else {
            content(0)
        }
    }

    private func time(at date: Date) -> Content {
        let now = Int64(date.timeIntervalSince1970 * 1000) + offset
        return content(max(0, min(now, log.until) - log.asOf))
    }
}

struct WorkedTime: View {
    @Environment(\.colorScheme) private var scheme
    let entry: DayLog.Entry
    let log: DayLog
    let offset: Int64

    var body: some View {
        LedgerTime(running: entry.running, log: log, offset: offset) { delta in
            Text(Design.focused + " " + TimerStyle.clockText(Int((entry.displayMs + delta) / 1000)))
                .font(.subheadline).monospacedDigit().foregroundStyle(Design.detailInk(scheme))
        }
    }
}

struct FocusGoal: View {
    let goal: Int
    let log: DayLog
    let offset: Int64
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        LedgerTime(running: log.entries.contains(where: \.running), log: log, offset: offset) { delta in
            let minutes = Int((log.total + delta) / 60_000)
            let progress = min(1, Double(log.total + delta) / Double(goal * 60_000))
            return HStack(spacing: 7) {
                ZStack {
                    Circle().stroke(Design.divider(scheme), lineWidth: 3)
                    Circle().trim(from: 0, to: CGFloat(progress))
                        .stroke(Design.focusSignal(scheme), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    if minutes >= goal {
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Design.focusSignal(scheme))
                    }
                }.frame(width: 22, height: 22).padding(2)
                Text("\(minutes) / \(goal) min focused").font(.subheadline).monospacedDigit()
                    .foregroundStyle(Design.muted(scheme))
            }.accessibilityElement(children: .ignore).accessibilityLabel("Daily focus goal")
                .accessibilityValue("\(minutes) of \(goal) minutes focused")
        }
    }
}

struct TaskRow: View {
    let task: Item
    let preview: Bool
    let overdue: Bool
    let next: Bool
    let session: Session?
    let suggested: Bool
    let previewText: String?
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
        let active = !preview && session?.task == task.id &&
            (session?.resting == false || session?.intermediateBreak == true)
        #if os(iOS)
            let primary = false
            let playTint = session != nil ? Design.muted(scheme) : next ? Design.focusSignal(scheme) : Design.ink(scheme)
        #else
            let primary = next && session == nil
            let playTint = primary ? Color.white : session == nil ? Design.ink(scheme) : Design.muted(scheme)
        #endif
        let details = task.done && !showCompletedDetails ? task.contentSummary :
            (overdue ? task.dateLabel + "   ·   " : "") + task.details(duration: previewText)
        let field = active ? session?.style.field(scheme) ?? Design.selection(scheme)
                           : primary ? Design.taskField(scheme) : Design.selection(scheme)
        HStack(spacing: Design.taskGap) {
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
            VStack(alignment: .leading, spacing: 0) {
                Button(action: edit) {
                    VStack(alignment: .leading, spacing: Design.taskGap) {
                        if suggested {
                            Text(Design.suggested).font(.subheadline).foregroundStyle(Design.focusSignal(scheme))
                        }
                        Text(task.title).font(Design.taskHeading).lineSpacing(2)
                            .strikethrough(task.done)
                            .foregroundStyle(task.done ? Design.muted(scheme) : Design.ink(scheme))
                        if !details.isEmpty {
                            Text(details)
                                .font(.custom("GoogleSans-Regular", fixedSize: detailSize)).monospacedDigit().foregroundStyle(Design.detailInk(scheme))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        worked
                    }.multilineTextAlignment(.leading).frame(
                        maxWidth: .infinity, minHeight: Design.controlTarget, alignment: .leading
                    )
                    .contentShape(Rectangle())
                }.help(preview ? Design.viewTask : task.archived ? "Edit series" : "Edit task")
                if overdue {
                    Button { act("moveToday") } label: {
                        Text("Move to today").font(Design.actionLabel).foregroundStyle(Design.focusSignal(scheme))
                            .frame(minHeight: Design.controlTarget)
                    }
                    .accessibilityLabel("Move to today: \(task.title)")
                }
            }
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
                            #if os(iOS)
                                .font(.system(size: 18))
                            #endif
                        if primary && typeSize < .xxxLarge {
                            Text(Design.startFocus).font(Design.actionLabel).fixedSize()
                        }
                    }.padding(.horizontal, 11).frame(minWidth: 38, minHeight: 38)
                        .background(primary ? actionFill : Color.clear, in: Capsule())
                        .foregroundStyle(playTint)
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
        }.buttonStyle(Press())
            #if os(iOS)
                .padding(.horizontal, Design.taskGap).padding(.vertical, Design.controlGap)
            #else
                .padding(.horizontal, 10).padding(.vertical, primary ? 14 : 10)
            #endif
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
