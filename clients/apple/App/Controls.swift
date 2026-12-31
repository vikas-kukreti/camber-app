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
    #if os(macOS)
        static var agendaHeading: Font { .system(size: dayTitle, weight: .semibold, design: .rounded) }
    #else
        static var agendaHeading: Font { .system(.largeTitle, design: .rounded, weight: .semibold) }
    #endif
    static var emptyHeading: Font { .custom("GoogleSans-Regular", size: emptyTitle, relativeTo: .title2) }
    static var detailLabel: Font { .custom("GoogleSans-Regular", size: metadata, relativeTo: .subheadline) }
    static func captureLabel(day: String, upcoming: Bool = false, selected: Bool = false) -> String {
        if day.isEmpty { return addToInbox }
        guard let date = Date.localDay.date(from: day), selected || !Calendar.current.isDateInToday(date) else { return addTask }
        if upcoming && Calendar.current.isDateInTomorrow(date) { return addToTomorrow }
        let stamp = Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
            ? date.formatted(.dateTime.month().day()) : date.formatted(.dateTime.month().day().year())
        return "Add to \(stamp)"
    }
    static var sectionHeading: Font { .custom("GoogleSans-Regular", size: sectionTitle, relativeTo: .body) }
    #if os(iOS)
        static var taskHeading: Font { .custom("GoogleSans-Regular", size: mobileTaskTitle, relativeTo: .body) }
        static let taskGap: CGFloat = 4
    #else
        static var taskHeading: Font { .custom("GoogleSans-Regular", size: taskTitle, relativeTo: .body) }
        static let taskGap: CGFloat = 5
    #endif
    static func detailInk(_ scheme: ColorScheme) -> Color { taskDetail(scheme) }
    static var summaryHeading: Font { .custom("GoogleSans-Regular", size: summaryTitle, relativeTo: .title3) }
    static var actionLabel: Font { .custom("GoogleSans-Regular", size: actionLabelSize, relativeTo: .callout) }
    static var pressMotion: Animation { .easeOut(duration: Double(pressMs) / 1000) }
    static var arrivalMotion: Animation { .snappy(duration: Double(arrivalMs) / 1000) }
    static var phaseMotion: Animation { .easeOut(duration: Double(phaseMs) / 1000) }
    #if os(macOS)
        @MainActor static func timerPhaseMotion(reduced: Bool) -> Animation? {
            #if FOCUS_SMOKE_TEST
            // Stretch the same easing curve for the composited mid-phase captures.
            if ClockRenderProbe.slowPhase { return phaseMotion.speed(0.16) }
            #endif
            return reduced ? nil : phaseMotion
        }
    #endif
}

extension Notification.Name {
    static let newTaskRequest = Notification.Name("Camber.newTaskRequest")
    static let settingsRequest = Notification.Name("Camber.settingsRequest")
    static let monthRequest = Notification.Name("Camber.monthRequest")
}

extension Color {
    func toward(_ color: Color, by fraction: CGFloat) -> Color {
        if fraction == 0 { return self }
        if fraction == 1 { return color }
        let a = resolve(in: EnvironmentValues())
        let b = color.resolve(in: EnvironmentValues())
        func channel(_ from: Float, _ to: Float) -> Double { Double(from + (to - from) * Float(fraction)) }
        return Color(red: channel(a.red, b.red), green: channel(a.green, b.green), blue: channel(a.blue, b.blue))
    }
}

extension View {
    #if os(iOS)
        // Measure whole lines so a long name can scroll without moving the controls.
        func timerTitleLines(_ lines: Int, for session: Session) -> some View {
            lineLimit(lines).fixedSize(horizontal: false, vertical: true).hidden().overlay {
                ScrollView { self }.contentMargins(.vertical, 0).scrollBounceBehavior(.basedOnSize).id(session.id)
            }
        }
    #endif

}

// macOS can keep custom fonts at their base size even when the layout has
// switched to the accessibility categories. Keep the native scaling on iOS.
extension DynamicTypeSize {
    #if os(macOS)
    func desktopPointSize(_ size: CGFloat) -> CGFloat {
        let scale: CGFloat
        switch self {
        case .accessibility1: scale = 1.3
        case .accessibility2: scale = 1.4
        case .accessibility3: scale = 1.55
        case .accessibility4: scale = 1.75
        case .accessibility5: scale = 2
        default: return size
        }
        return (size * scale).rounded()
    }
    #endif

    func formFont(_ font: Font, size: CGFloat) -> Font {
        #if os(macOS)
        guard isAccessibilitySize else { return font }
        return .custom("GoogleSans-Regular", fixedSize: desktopPointSize(size))
        #else
        return font
        #endif
    }
}

#if os(macOS)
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
#endif

#if os(iOS)
    private enum TabPanKey: EnvironmentKey {
        static let defaultValue: ((UIPanGestureRecognizer) -> Void)? = nil
    }

    extension EnvironmentValues {
        var tabPan: ((UIPanGestureRecognizer) -> Void)? {
            get { self[TabPanKey.self] }
            set { self[TabPanKey.self] = newValue }
        }
    }

    // Resolve both axes in one recognizer. A second drag on the date buttons
    // can win the upward gesture before the scroll view sees it.
    struct CalendarPan: UIViewRepresentable {
        var pull: CalendarPull?
        let reduced: Bool
        var visibleHeight: CGFloat = .infinity
        var page: ((CGFloat) -> Void)?
        @Environment(\.tabPan) private var tabPan

        final class Anchor: UIView, UIGestureRecognizerDelegate {
            var pull: CalendarPull?
            var reduced = false
            var visibleHeight: CGFloat = .infinity
            var page: ((CGFloat) -> Void)?
            var tabPan: ((UIPanGestureRecognizer) -> Void)?
            private var horizontal = false
            private var pagingTabs = false
            private var tracking = false
            private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(handleCalendarPan(_:)))

            override func didMoveToWindow() {
                super.didMoveToWindow()
                if tracking || horizontal && !pagingTabs { pull?.cancel(reduced: true); tracking = false }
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
                guard let scroll = pan.view as? UIScrollView else { return false }
                let velocity = pan.velocity(in: scroll)
                horizontal = abs(velocity.x) > abs(velocity.y)
                let point = pan.location(in: self)
                let delta = pan.translation(in: self)
                let onCalendar = pull != nil && bounds.contains(CGPoint(x: point.x - delta.x, y: point.y - delta.y))
                if horizontal {
                    pagingTabs = !onCalendar
                    return onCalendar || (tabPan != nil && abs(velocity.x) > 1.35 * abs(velocity.y))
                }
                guard let pull, scroll.contentOffset.y <= -scroll.adjustedContentInset.top + 1 else { return false }
                // The native scroll view extends under the player. Check the
                // measured space between bars too, so a short month viewport
                // can scroll all the way to its last row.
                if velocity.y < 0 && pull.expanded {
                    let bottom = scroll.bounds.maxY - scroll.adjustedContentInset.bottom
                    if bounds.height > visibleHeight || convert(bounds, to: scroll).maxY > bottom { return false }
                }
                if pull.moving { return true }
                return velocity.y > 0 ? !pull.expanded : pull.expanded
            }

            @objc private func handleCalendarPan(_ gesture: UIPanGestureRecognizer) {
                let translation = gesture.translation(in: window)
                if horizontal {
                    if pagingTabs { tabPan?(gesture); return }
                    if gesture.state == .began || gesture.state == .changed {
                        pull?.pageDrag(translation.x, reduced: reduced)
                        return
                    }
                    pull?.endPage(reduced: reduced)
                    if gesture.state == .ended, pull != nil,
                       CalendarTravel.commitsPage(translation.x, velocity: gesture.velocity(in: window).x) {
                        page?(translation.x)
                    }
                    return
                }
                let dy = translation.y
                switch gesture.state {
                case .began:
                    tracking = pull?.begin() == true
                    if tracking { pull?.drag(dy, reduced: reduced) }
                case .changed:
                    if tracking { pull?.drag(dy, reduced: reduced) }
                case .ended:
                    if tracking { pull?.finish(dy, velocity: gesture.velocity(in: window).y, reduced: reduced) }
                    tracking = false
                case .cancelled, .failed:
                    if tracking { pull?.cancel(reduced: reduced) }
                    tracking = false
                default: break
                }
            }
        }

        func makeUIView(context: Context) -> Anchor { Anchor() }
        func updateUIView(_ view: Anchor, context: Context) {
            view.pull = pull
            view.reduced = reduced
            view.visibleHeight = visibleHeight
            view.page = page
            view.tabPan = tabPan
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
            #if os(iOS)
                .offset(x: pull.shift)
                .disabled(pull.moving)
            #endif
            .offset(y: CGFloat(anchor) * Design.controlTarget * (pull.progress - 1))
            .frame(height: Design.controlTarget * (1 + 5 * pull.progress), alignment: .top)
            .clipped()
            .contentShape(Rectangle())
    }
}

struct WeekStrip: View {
    let date: Date
    let selection: String?
    let tasks: [Item]
    let repeats: Set<String>
    let pull: CalendarPull
    let browse: (Int) -> Void
    let choose: (Date) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.layoutDirection) private var direction
    #if os(macOS)
        @GestureState private var dragging = false
    #endif
    private let calendar = Calendar.current
    private func cell(_ value: Date, busy: Bool, visible: Bool) -> some View {
        let active = selection == value.day
        let today = calendar.isDateInToday(value)
        let local = calendar.isDate(value, equalTo: date, toGranularity: .month)
        let accent = Design.focusSignal(scheme)
        let ink = local ? Design.ink(scheme) : Design.calendarMuted(scheme)
        return Button { choose(value) } label: {
            Text(value, format: .dateTime.day())
                .font(.system(size: Design.dayNumber).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.75)
                .foregroundStyle(active ? Color.white : today ? accent : ink)
                .frame(width: Design.dayCircle, height: Design.dayCircle)
                .background(active ? actionFill : .clear, in: Circle())
                .overlay {
                    if busy && !active {
                        Circle().fill(local || today ? accent : Design.calendarMuted(scheme))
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
            .accessibilityValue([today ? "Today" : "", busy ? "Has open tasks" : ""].filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityHint("Open day")
    }

    var body: some View {
        let month = calendar.dateInterval(of: .month, for: date)?.start ?? date
        let start = calendar.dateInterval(of: .weekOfYear, for: month)?.start ?? month
        let anchor = (calendar.dateComponents([.day], from: start, to: date).day ?? 0) / 7
        let busy = repeats.union(tasks.lazy.filter { !$0.done }.map(\.day))
        let previous = pull.expanded ? "Previous month" : "Previous week"
        let next = pull.expanded ? "Next month" : "Next week"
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
        }.contentShape(Rectangle())
            #if os(macOS)
                .highPriorityGesture(
                    DragGesture(minimumDistance: 12, coordinateSpace: .global)
                    .updating($dragging) { _, value, _ in value = true }
                    .onChanged { drag in
                        if abs(drag.translation.height) > abs(drag.translation.width) {
                            pull.drag(drag.translation.height, reduced: reduced)
                        }
                    }.onEnded { drag in
                        pull.finish(abs(drag.translation.height) > abs(drag.translation.width) ? drag.translation.height : 0, reduced: reduced)
                        if abs(drag.translation.width) > abs(drag.translation.height) {
                            let dx = drag.translation.width
                            guard abs(dx) > 26, dx * drag.predictedEndTranslation.width > 0 else { return }
                            browse((dx < 0) != (direction == .rightToLeft) ? 1 : -1)
                        }
                    }
                )
                .onChange(of: dragging) { _, active in
                    if !active { pull.finish(0, reduced: reduced) }
                }
                .onDisappear { pull.finish(0, reduced: true) }
            #endif
            .accessibilityAction(named: Text(next)) { browse(1) }
            .accessibilityAction(named: Text(previous)) { browse(-1) }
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
                #if os(iOS)
                // The first bar measurement can resize the desk on the same
                // update as onAppear. Animate only local scales, never the
                // images' layout frames. Both books meet the desk at y=125
                // in the shared 480 × 144 artwork.
                let bookScale: CGFloat = reduced ? 1 : (finished ? 1.42 : 0.8)
                image(finished ? "closed" : "open")
                    .keyframeAnimator(initialValue: bookScale, trigger: appeared) { book, scale in
                        book.scaleEffect(x: 1, y: reduced ? 1 : scale, anchor: UnitPoint(x: 0.5, y: 125.0 / 144))
                    } keyframes: { _ in
                        LinearKeyframe(CGFloat(1), duration: 0.43, timingCurve: .easeInOut)
                    }
                image(finished ? "check" : "rays")
                    .keyframeAnimator(initialValue: CGFloat(reduced ? 1 : 0), trigger: appeared) { accent, scale in
                        accent.scaleEffect(reduced ? 1 : scale, anchor: origin)
                    } keyframes: { _ in
                        LinearKeyframe(CGFloat.zero, duration: finished ? 0.35 : 0.15)
                        SpringKeyframe(CGFloat(1), spring: Spring(duration: 0.48, bounce: 0.22))
                    }
                #else
                let settled = appeared || reduced
                image(finished ? "closed" : "open")
                    .scaleEffect(x: 1, y: settled ? 1 : (finished ? 1.42 : 0.8), anchor: UnitPoint(x: 0.5, y: 0.86))
                    .animation(reduced ? nil : .easeInOut(duration: 0.43), value: appeared)
                image(finished ? "check" : "rays")
                    .scaleEffect(settled ? 1 : 0, anchor: origin)
                    .animation(reduced ? nil : .spring(duration: 0.48, bounce: 0.22).delay(finished ? 0.35 : 0.15), value: appeared)
                #endif
            }
            .aspectRatio(10.0 / 3.0, contentMode: .fit)
            .frame(maxWidth: 480)
            .accessibilityHidden(true)
            .onAppear { if !reduced { appeared = true } }
        }
    }
}

struct OpenDay: View {
    let completed: Int
    let focused: Int64
    let timerLabel: String
    let today: Bool
    let start: () -> Void
    var short = false
    @Environment(\.colorScheme) private var scheme
    private var startLabel: String {
        timerLabel == "Count up" ? "Count up" : "Start \(timerLabel)"
    }
    var body: some View {
        VStack(spacing: 8) {
            if today {
                Companions(finished: completed > 0).id(completed > 0)
                    .frame(maxWidth: short ? 152 : nil).padding(.bottom, short ? 0 : 8)
            }
            Text(completed > 0 ? Design.allDone : today ? Design.emptyDay : "No tasks scheduled")
                .font(today ? Design.emptyHeading : Design.summaryHeading)
                #if os(iOS)
                .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                #endif
            if focused > 0 {
                let amount = focused < 60_000 ? "<1 min" : Design.durationText(Int(focused / 60_000))
                Text("\(amount) focused" + (today ? " today" : ""))
                    .font(Design.detailLabel).foregroundStyle(Design.muted(scheme))
                    #if os(iOS)
                    .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                    #endif
            }
            if today && completed == 0 {
                Button(action: start) {
                    Label(startLabel, systemImage: "play.fill")
                        .font(Design.actionLabel).foregroundStyle(Design.focusSignal(scheme))
                        .padding(.horizontal, 16).frame(minHeight: Design.controlTarget)
                        .background(Design.focusField(scheme), in: Capsule())
                }.buttonStyle(Press()).accessibilityHint("Start focus now without a task")
                    .help("Start focus now without a task")
            }
        }.multilineTextAlignment(.center).padding(.vertical, 8)
            .frame(maxWidth: .infinity)
    }
}

// Keep the one-second refresh local to the clock or progress indicator. No ticks while paused.
struct SessionTime<Content: View>: View {
    let session: Session
    let end: Date
    @ViewBuilder let content: (TimeInterval) -> Content
    #if os(macOS)
        @EnvironmentObject private var clock: MenuClock.WindowFace
    #else
        @Environment(\.liveTimerFace) private var live
    #endif

    var body: some View {
        #if os(macOS)
            content(clock.remaining)
        #else
            if let pause = session.pause {
                content(session.clockValue(Double(session.clockEnd - pause) / 1000))
            } else if !live {
                // An inactive layout supplies anchors, never a second timeline.
                content(session.clockValue(end.timeIntervalSinceNow))
            } else {
                // Anchor both views to the deadline, even after returning to the
                // plan partway through a second or resuming a remote session.
                let tick = end.addingTimeInterval(-ceil(max(0, end.timeIntervalSinceNow)))
                TimelineView(.periodic(from: tick, by: 1)) { context in
                    content(session.clockValue(end.timeIntervalSince(context.date)))
                }
            }
        #endif
    }
}

extension Plan {
    var syncSymbol: String {
        switch status {
        case "Check token": return "key"
        case "Offline": return "icloud.slash"
        case "Sending": return "arrow.triangle.2.circlepath"
        default: return "exclamationmark.circle"
        }
    }

    func phaseDetail(_ session: Session) -> String {
        phaseDetail(session, projecting: session.pause == nil && !session.preparing)
    }

    func phaseDetail(_ session: Session, projecting: Bool) -> String {
        if session.countUp { return "Count up" }
        let minutes = Int((session.end - session.start) / 60_000)
        let next = min(30, session.remainingFocus)
        let detail: String
        if !projecting {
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
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: complete) {
            Label("\(Design.nextStep) · \(title)", systemImage: "circle")
                .labelStyle(ControlLabelStyle())
                .font(typeSize.formFont(Design.detailLabel, size: Design.metadata))
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2).multilineTextAlignment(.leading)
                .frame(minHeight: Design.controlTarget).contentShape(Rectangle())
        }.buttonStyle(Press()).accessibilityLabel("\(Design.nextStep): \(title)")
            .accessibilityHint("Marks this step complete").help("Complete step: \(title)")
    }
}

#if os(macOS)
struct TimerCard: View {
    @ObservedObject var store: Store
    let session: Session
    var viewport: CGSize? = nil
    var size: PlayerSize = .standard
    var expand: (() -> Void)?
    var edit: (() -> Void)?
    var add: TimerAdd?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.liveTimerFace) private var live
    private var signal: Color { session.style.signal(scheme) }
    private var detail: String { store.hideTime ? "" : store.plan.phaseDetail(session) }
    private var phase: String { session.desktopPhase(hideTime: store.hideTime) }
    private var task: Item? {
        guard !session.resting, !session.task.isEmpty else { return nil }
        return store.plan.tasks.first { session.isActive($0) }
    }
    private var step: NextStep? {
        guard let task, let step = task.subtasks.first(where: { !$0.done }) else { return nil }
        return NextStep(title: step.title) { store.act("step", task, session: session) }
    }
    private var clockFont: Font {
        typeSize.formFont(.custom("GoogleSans-Regular", fixedSize: PlayerSize.clockSize), size: PlayerSize.clockSize)
    }

    private func digits(_ remaining: TimeInterval) -> some View {
        let seconds = session.seconds(remaining)
        let label = TimerStyle.clockText(seconds)
        #if FOCUS_SMOKE_TEST
            let _ = live ? ClockRenderProbe.window(label, expanded: false) : ()
        #endif
        // Core Text can round the last glyph's bounds differently even with
        // tabular advances. Pin the live string's origin to a stable template
        // so ticking from 02:31 to 02:30 cannot shift the unchanged prefix.
        let template = label.map { $0 == ":" ? ":" : "8" }.joined()
        return Text(verbatim: template).fixedSize().hidden()
            .overlay(alignment: .leading) {
                Text(verbatim: label).fixedSize().contentTransition(.identity)
                    #if FOCUS_SMOKE_TEST
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                        ClockRenderProbe.stripReading = $0
                    }
                    #endif
            }
            .font(clockFont).monospacedDigit().lineLimit(1)
            .playerPart(.digits, full: false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: session.timeDescription(seconds)))
            #if FOCUS_SMOKE_TEST
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                ClockRenderProbe.stripDigits = $0
            }
            #endif
    }
    @ViewBuilder private var clock: some View {
        if !store.hideTime {
            if live {
                SessionTime(session: session, end: store.plan.clockEnd(session)) { digits($0) }
                    .transition(.identity)
            } else {
                // Keep only the measured slot while the other face is live.
                digits(store.menuClock.window.remaining).transition(.identity)
            }
        }
    }
    @ViewBuilder private var progress: some View {
        if !store.hideTime && !session.countUp {
            Group {
                if live {
                    SessionTime(session: session, end: store.plan.clockEnd(session)) { remaining in
                        TimerProgress(session: session, remaining: remaining)
                    }
                } else { Color.clear }
            }.frame(height: 2).playerPart(.progress, full: false).transition(.identity)
        }
    }
    private var reservedTime: some View {
        let gap: CGFloat = size == .compact ? 5 : Design.controlGap
        let font = typeSize.formFont(Design.detailLabel, size: Design.metadata)
        return ZStack(alignment: .leading) {
            // Size the two longest combinations, including the hour boundary.
            // Keep these probes out of the timeline and accessibility tree.
            if store.hideTime {
                Text(Session.startingFocus).font(font)
                Text(Session.startingBreak).font(font)
                Text(Session.breakPaused).font(font)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: gap) {
                    Text(Design.focusing).font(font).frame(minWidth: 62)
                    Text("88:88:88").monospacedDigit().font(clockFont)
                }
                HStack(alignment: .firstTextBaseline, spacing: gap) {
                    Text(Session.breakPaused).font(font)
                    Text("88:88").monospacedDigit().font(clockFont)
                }
            }
        }.fixedSize().hidden().accessibilityHidden(true)
    }
    private var compactTime: some View {
        let gap: CGFloat = size == .compact ? 5 : Design.controlGap
        let font = typeSize.formFont(Design.detailLabel, size: Design.metadata)
        return HStack(spacing: gap) {
            VStack(alignment: .leading, spacing: 2) {
                // Reserve space inside the phase column as well as around
                // the readout, so freezing a break can't move its digits.
                ZStack(alignment: .leading) {
                    if session.resting {
                        Text(Session.breakPaused).hidden().accessibilityHidden(true)
                    }
                    DesktopPhaseLabel(session: session, showsTime: !store.hideTime)
                        .playerPart(.phase, full: false)
                }.foregroundStyle(signal).font(font).lineLimit(1).fixedSize()
                    .frame(minWidth: 62, alignment: .leading)
                    #if FOCUS_SMOKE_TEST
                    .onChange(of: phase, initial: true) { _, value in ClockRenderProbe.stripPhase = value }
                    #endif
                Text(session.stripTitle(in: store))
                    .font(.custom("GoogleSans-Regular", fixedSize: typeSize.desktopPointSize(Design.taskTitle)))
                    .foregroundStyle(Design.ink(scheme)).lineLimit(1)
                    .playerPart(.title, full: false)
            }.frame(maxWidth: .infinity, alignment: .leading)
            clock
        }
    }
    private var strip: some View {
        PlayerRow {
            Button { expand?() } label: {
                VStack(alignment: .leading, spacing: 4) {
                    compactTime.foregroundStyle(signal)
                        #if FOCUS_SMOKE_TEST
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                            ClockRenderProbe.stripTime = $0
                        }
                        #endif
                    progress
                }.frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                    .multilineTextAlignment(.leading).contentShape(Rectangle())
            }.accessibilityHint(Design.expandTimer).help("\(Design.expandTimer) · \(session.displayTitle)")
            HStack(spacing: 6) {
                TimerActions(session: session, size: size, toggle: { store.togglePause(session) },
                             finish: session.finishAction(store, task: task))
                    .fixedSize()
                TimerTools(store: store, session: session, edit: edit, add: add).foregroundStyle(signal)
                    .playerPart(.more, full: false)
                    #if FOCUS_SMOKE_TEST
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                        ClockRenderProbe.moreFrame = $0
                    }
                    #endif
            }
            reservedTime.allowsHitTesting(false)
        }.buttonStyle(Press())
            .padding(.leading, Design.groupInset).padding(.trailing, Design.controlGap)
            .padding(.vertical, 8)
    }
    var body: some View {
        if let viewport {
            FocusScreen(store: store, session: session, viewport: viewport, step: step, detail: detail)
        } else {
            strip.foregroundStyle(Design.ink(scheme))
                .animation(Design.timerPhaseMotion(reduced: reduced), value: phase)
                .animation(nil, value: store.hideTime)
        }
    }
}

#endif

// Only these small labels subscribe to clock ticks, and only while their
// ledger entry is running. On Mac they share the visible window's clock.
struct LedgerTime<Content: View>: View {
    let running: Bool
    let log: DayLog
    let offset: Int64
    @ViewBuilder let content: (Int64) -> Content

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
    let entry: DayLog.Entry
    let log: DayLog
    let offset: Int64

    var body: some View {
        LedgerTime(running: entry.running, log: log, offset: offset) { delta in
            Text(Design.focused + " " + TimerStyle.clockText(Int((entry.displayMs + delta) / 1000)))
                .font(Design.detailLabel).monospacedDigit()
        }
    }
}

struct FocusGoal: View {
    let goal: Int
    let log: DayLog
    let offset: Int64
    @Environment(\.colorScheme) private var scheme
    @State private var showing = false

    var body: some View {
        LedgerTime(running: log.entries.contains(where: \.running), log: log, offset: offset) { delta in
            let minutes = Int((log.total + delta) / 60_000)
            let progress = min(1, Double(log.total + delta) / Double(goal * 60_000))
            let value = "\(minutes) of \(goal) minutes focused"
            Button { showing.toggle() } label: {
                ZStack {
                    Circle().stroke(Design.muted(scheme).opacity(0.7), lineWidth: 3)
                    Circle().trim(from: 0, to: CGFloat(progress))
                        .stroke(Design.focusSignal(scheme), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    if minutes >= goal {
                        Image(systemName: "checkmark").font(.system(size: 11)).controlSymbol()
                            .foregroundStyle(Design.focusSignal(scheme))
                    } else {
                        Circle().fill(Design.focusSignal(scheme)).frame(width: 6, height: 6)
                    }
                }.frame(width: 21, height: 21)
                    .frame(width: Design.controlTarget, height: Design.controlTarget)
            }.buttonStyle(Press()).accessibilityLabel("Daily focus goal").accessibilityValue(value)
                .help(value)
                .popover(isPresented: $showing) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Daily focus goal").font(Design.sectionHeading)
                        Text(value).font(Design.detailLabel).monospacedDigit().foregroundStyle(Design.muted(scheme))
                    }.padding()
                        #if os(iOS)
                            .presentationCompactAdaptation(.popover)
                        #endif
                }
        }
    }
}

struct MoveToToday: View {
    let task: Item
    let move: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        #if os(macOS)
        let font = Font.system(size: 18)
        #else
        let font = Font.title3
        #endif
        IconButton(label: Design.moveToToday, symbol: "calendar.badge.plus", font: font, action: move)
            .foregroundStyle(Design.focusSignal(scheme)).accessibilityValue(task.title)
    }
}

// The completion ring follows the first line of the task name when actions
// move below the text. Captions and metadata can each span multiple lines.
private extension VerticalAlignment {
    enum TaskName: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[VerticalAlignment.center] }
    }
    static let taskName = VerticalAlignment(TaskName.self)
}

struct TaskRow: View {
    private static let leadingInset: CGFloat = 4
    static var titleInset: CGFloat { leadingInset + Design.controlTarget + Design.taskGap }
    let task: Item
    let preview: Bool
    let overdue: Bool
    let schedule: String?
    let switching: Bool
    let suggested: Bool
    let focusMinutes: Int?
    let compact: Bool
    let first: Bool
    let last: Bool
    let selected: Bool
    let breakMinutes: Int
    let worked: WorkedTime?
    let edit: () -> Void
    let act: (String) -> Void
    var active: Session?
    @State private var hovered = false
    #if os(macOS)
    private var titleSize: CGFloat { typeSize.desktopPointSize(20) }
    private var rowHeight: CGFloat {
        if featured { return 80 }
        return overdue || !metadata.isEmpty || !task.notes.isEmpty || worked != nil || !task.resumeNote.isEmpty ? 64 : 52
    }
    #else
    @ScaledMetric(relativeTo: .title3) private var titleSize: CGFloat = 21
    private var playWidth: CGFloat {
        featured ? (small ? 54 : Design.mobileTarget + 2 * Design.controlGap) : Design.mobileTarget
    }
    #endif
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    private var featured: Bool { focusMinutes != nil }
    private var detailInk: Color { featured ? Design.featuredDetail(scheme) : Design.detailInk(scheme) }
    private var titleInk: Color {
        if featured { return Design.featuredInk(scheme) }
        return task.done ? Design.muted(scheme) : Design.ink(scheme)
    }
    private var small: Bool { compact || typeSize >= .xxLarge }
    private var estimate: String {
        guard let minutes = focusMinutes else { return "" }
        if minutes == 0 { return "Count up" }
        return Design.durationText(minutes) + (task.minutes == minutes ? "" : " timer")
    }
    private var metadata: String {
        var parts = [String]()
        #if os(macOS)
            if active != nil && !overdue && task.day != Date.now.day { parts.append(task.dateLabel) }
        #endif
        if suggested { parts.append(Design.suggested) }
        if let range = task.timeRange { parts.append(range) }
        let minutes = focusMinutes ?? task.minutes
        if task.minutes > 0 && task.minutes != minutes {
            parts.append("\(Design.durationText(task.minutes)) planned")
        }
        if minutes > 0 && breakMinutes > 0 {
            let prefix = featured ? "" : "\(minutes)m + "
            parts.append(prefix + "\((minutes + 29) / 30) × \(breakMinutes)m breaks")
        } else if task.minute == nil && !task.done && task.minutes > 0 && !featured {
            parts.append(Design.durationText(task.minutes))
        }
        if task.repeat != "none" { parts.append(task.recurrenceLabel(preview: preview)) }
        if !task.subtasks.isEmpty {
            let total = task.subtasks.count
            parts.append("\(task.subtasks.filter(\.done).count)/\(total) " + (total == 1 ? "step" : "steps"))
        }
        return parts.joined(separator: " · ")
    }

    private func detailText(_ detail: String) -> Text {
        guard overdue, let due = Date.localDay.date(from: task.day) else { return Text(detail) }
        let calendar = Calendar.current
        let date = calendar.isDateInYesterday(due) ? Design.yesterday :
            calendar.isDate(due, equalTo: .now, toGranularity: .year) ?
                due.formatted(.dateTime.month().day()) : task.dateLabel
        var line = AttributedString(date)
        line.foregroundColor = Design.danger(scheme)
        if !detail.isEmpty { line.append(AttributedString(" · " + detail)) }
        return Text(line)
    }

    private var title: some View {
        let detail = metadata
        let action = preview ? Design.viewTask : task.archived ? "Edit series" : Design.editTask
        return Button(action: edit) {
            VStack(alignment: .leading, spacing: featured ? 5 : 3) {
                if featured {
                    Text("\(Design.nextUp) · \(estimate)")
                        .font(typeSize.formFont(Design.detailLabel, size: Design.metadata).weight(.medium))
                        .foregroundStyle(Design.featuredSignal(scheme))
                        #if FOCUS_SMOKE_TEST
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                            ClockRenderProbe.featuredCaption = $0
                        }
                        #endif
                }
                Text(task.title)
                    .font(featured ? .system(size: titleSize, weight: .semibold, design: .rounded)
                                   : typeSize.formFont(Design.taskHeading, size: Design.taskTitle))
                    .lineSpacing(2).strikethrough(task.done)
                    .foregroundStyle(titleInk)
                    #if os(iOS)
                    .alignmentGuide(.taskName) {
                        ($0.height - ($0[.lastTextBaseline] - $0[.firstTextBaseline])) / 2
                    }
                    #endif
                    .accessibilityLabel("\(action): \(task.title)")
                    #if FOCUS_SMOKE_TEST
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                        if featured { ClockRenderProbe.featuredTitle = $0 }
                    }
                    #endif
                if overdue || !detail.isEmpty || !task.notes.isEmpty {
                    HStack(spacing: 5) {
                        if overdue || !detail.isEmpty {
                            detailText(detail).monospacedDigit()
                                .accessibilityLabel(overdue ? "\(Design.overdue), \(task.dateLabel) \(detail)" : detail)
                        }
                        if !task.notes.isEmpty {
                            Image(systemName: "note.text").controlSymbol().accessibilityLabel("Notes")
                        }
                    }.font(typeSize.formFont(Design.detailLabel, size: Design.metadata))
                        .foregroundStyle(detailInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !task.resumeNote.isEmpty && !task.done {
                    Label(task.resumeNote, systemImage: "note.text").lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        .labelStyle(ControlLabelStyle())
                        .font(typeSize.formFont(Design.detailLabel, size: Design.metadata))
                        .foregroundStyle(featured ? Design.featuredDetail(scheme) : Design.focusSignal(scheme))
                }
                if let worked { worked.foregroundStyle(detailInk) }
            }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: Design.controlTarget, alignment: .leading)
                .contentShape(Rectangle())
        }.help(action)
    }

    @ViewBuilder private var play: some View {
        if featured {
            let size = small ? Design.compactPlay : Design.featuredPlay
            let target: CGFloat = small ? 54 : 66
            Image(systemName: "play.fill").resizable().scaledToFit()
                .frame(width: small ? 13 : 15, height: small ? 15 : 17)
                .foregroundStyle(Design.featuredPlayInk(scheme)).offset(x: 1)
                .frame(width: size, height: size)
                .background(Design.featuredSignal(scheme), in: Circle())
                #if os(iOS)
                .frame(width: playWidth, height: target)
                #else
                .frame(width: target, height: target)
                #endif
                #if FOCUS_SMOKE_TEST
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                    ClockRenderProbe.featuredPlay = $0
                }
                #endif
        } else {
            RoundActionIcon(target: Design.mobileTarget)
        }
    }

    @ViewBuilder private var scheduling: some View {
        if overdue {
            MoveToToday(task: task) { act("moveToday") }
        } else {
            #if os(macOS)
            if schedule != nil {
                MoveToToday(task: task) { act("schedule") }
            }
            #else
            if let target = schedule {
                Button { act("schedule") } label: {
                    Group {
                        if small && (target != "Today" || typeSize.isAccessibilitySize) {
                            PhoneCalendarSymbol(schedule: true)
                        } else {
                            Text(target).font(Design.actionLabel)
                        }
                    }.foregroundStyle(Design.focusSignal(scheme))
                        .frame(minWidth: Design.controlTarget, minHeight: Design.controlTarget)
                }.accessibilityLabel("Move \(task.title) to \(target)").help("Move to \(target)")
            }
            #endif
        }
    }

    @ViewBuilder private var actions: some View {
        #if os(macOS)
            if let active {
                let phase = active.desktopRowPhase
                HStack(spacing: Design.groupActionGap) {
                    scheduling
                        #if FOCUS_SMOKE_TEST
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                            if overdue { ClockRenderProbe.scheduleFrame = frame }
                        }
                        #endif
                    Button { act("expand") } label: {
                        HStack(spacing: 6) {
                            // Measure the longest visible and hidden-time phases
                            // so neither the calendar nor the chevron shifts.
                            ZStack(alignment: .trailing) {
                                Text(Session.startingFocus).hidden().accessibilityHidden(true)
                                Text(Session.startingBreak).hidden().accessibilityHidden(true)
                                Text(Session.breakPaused).hidden().accessibilityHidden(true)
                                DesktopPhaseLabel(session: active, showsTime: false)
                                    #if FOCUS_SMOKE_TEST
                                    .onChange(of: phase, initial: true) { _, label in
                                        ClockRenderProbe.rowPhase = label
                                    }
                                    #endif
                            }.font(typeSize.formFont(Design.detailLabel, size: Design.metadata))
                            #if FOCUS_SMOKE_TEST
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                                ClockRenderProbe.rowPhaseFrame = $0
                            }
                            #endif
                            Image(systemName: "chevron.up").font(.system(size: 14)).controlSymbol()
                        }
                        .foregroundStyle(active.style.signal(scheme))
                        .fixedSize().frame(minHeight: Design.desktopTarget)
                        .animation(Design.timerPhaseMotion(reduced: reduced), value: phase)
                    }.accessibilityLabel("\(Design.expandTimer): \(task.title)")
                        .accessibilityValue(phase).help(Design.expandTimer)
                }
            } else {
                idleActions
            }
        #else
            idleActions
        #endif
    }

    private var idleActions: some View {
        HStack(spacing: Design.taskGap) {
            scheduling
            if preview {
                Button(action: edit) {
                    Group {
                        if small {
                            Image(systemName: "arrow.up.forward").controlSymbol()
                        } else {
                            Text(Design.viewTask).font(Design.actionLabel)
                        }
                    }.foregroundStyle(.tint).frame(minWidth: Design.controlTarget, minHeight: Design.controlTarget)
                }.accessibilityLabel(Design.viewTask).accessibilityValue(task.title).help(Design.viewTask)
            } else if !task.done {
                Button { act("start") } label: { play }
                    .buttonStyle(Press(scale: 0.96))
                    .accessibilityLabel((switching ? "Switch focus to " : "Start ") + task.title)
                    .accessibilityValue(estimate)
                    .help(switching ? Design.switchFocus : Design.startFocus)
            }
        }
    }

    private var content: some View {
        let muted = featured ? Design.featuredDetail(scheme) : Design.muted(scheme)
        #if os(macOS)
        let stacked = false
        #else
        let stacked = typeSize.isAccessibilitySize
        #endif
        return HStack(alignment: stacked ? .taskName : .center, spacing: Design.taskGap) {
            if active?.resting == true {
                Image(systemName: "clock").font(.title2).controlSymbol().foregroundStyle(muted)
                    .frame(width: Design.controlTarget, height: Design.controlTarget)
                    .accessibilityHidden(true)
            } else if preview {
                Image(systemName: "repeat").controlSymbol().foregroundStyle(muted)
                    .frame(width: Design.controlTarget, height: Design.controlTarget)
            } else {
                CompletionButton(name: task.title, done: task.done) { act("done") }
                    .foregroundStyle(muted)
            }
            AdaptiveRow(spacing: Design.taskGap, alignment: .trailing, measureFit: true) {
                title
                if !task.done { actions }
            }
        }.buttonStyle(Press())
            .padding(.leading, Self.leadingInset)
            #if os(macOS)
            .padding(.trailing, active != nil || preview || task.done ? Design.groupInset : 10)
            .padding(.vertical, featured ? 7 : rowHeight > 52 ? 6 : 2)
            #else
            .padding(.trailing, Design.controlGap + (Design.mobileTarget - playWidth) / 2)
            .padding(.vertical, featured ? 12 : 6)
            #endif
    }

    var body: some View {
        content
            #if os(macOS)
            .frame(minHeight: rowHeight)
            #else
            .frame(minHeight: featured ? (small ? 88 : 110) : nil)
            #endif
            .modifier(GroupedRowSurface(first: first, last: last, titleInset: Self.titleInset,
                                        hovered: hovered, selected: selected, featured: featured))
            #if os(macOS) && FOCUS_SMOKE_TEST
            .background { MacRowProbe(id: task.id).accessibilityHidden(true) }
            #endif
            .contextMenu {
                Button(preview ? Design.viewTask : Design.editTask, systemImage: "pencil", action: edit)
                if overdue { Button(Design.moveToToday, systemImage: "calendar.badge.plus") { act("moveToday") } }
                if !task.done && !preview && !switching {
                    Button("Start 5 minutes", systemImage: "play.fill") { act("five") }
                    Button("Count up", systemImage: "stopwatch") { act("countUp") }
                }
            }
            .onHover { hovered = $0 }.animation(reduced ? nil : Design.pressMotion, value: hovered)
    }
}
