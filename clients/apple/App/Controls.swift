import SwiftUI

extension Design {
    static let textSizes = DynamicTypeSize.small ... DynamicTypeSize.accessibility2
    #if os(macOS)
        static let controlTarget = desktopTarget
    #else
        static let controlTarget = mobileTarget
    #endif
    static var pageHeading: Font { .custom("Manrope-ExtraBold", size: pageTitle, relativeTo: .largeTitle) }
    static var sectionHeading: Font { .custom("Manrope-SemiBold", size: sectionTitle, relativeTo: .headline) }
    static var taskHeading: Font { .custom("Manrope-SemiBold", size: taskTitle, relativeTo: .body) }
    static var summaryHeading: Font { .custom("Manrope-ExtraBold", size: summaryTitle, relativeTo: .title3) }
    static var pressMotion: Animation { .easeOut(duration: Double(pressMs) / 1000) }
    static var arrivalMotion: Animation { .snappy(duration: Double(arrivalMs) / 1000) }
    static var phaseMotion: Animation { .easeOut(duration: Double(phaseMs) / 1000) }
}

extension Notification.Name {
    static let focusQuickEntry = Notification.Name("Camber.focusQuickEntry")
}

struct Press: ButtonStyle {
    var radius: CGFloat = 12
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            #if os(macOS)
                .modifier(MacHover(radius: radius))
            #endif
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed && !reduced ? 0.97 : 1)
            .animation(reduced ? nil : Design.pressMotion, value: configuration.isPressed)
    }
}

extension View {
    // Keep symbols inside their fixed touch surfaces as adjacent text grows.
    func controlSymbol() -> some View { dynamicTypeSize(...DynamicTypeSize.xxxLarge) }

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
            if primary { buttonStyle(.borderedProminent).tint(forest) }
            else { self }
        #endif
    }
}

// Keep the visible capsule compact while making the full action row tappable.
private struct FormAction: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(primary ? .semibold : .regular)
            .foregroundStyle(primary && enabled ? Color.white : Design.muted(scheme))
            .padding(.horizontal, primary ? 14 : 0)
            .padding(.vertical, 7)
            .background(primary ? (enabled ? forest : Design.canvas(scheme)) : Color.clear, in: Capsule())
            .frame(minWidth: Design.controlTarget, minHeight: Design.controlTarget)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.72 : 1)
            .animation(reduced ? nil : Design.pressMotion, value: configuration.isPressed)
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
        if let next = calendar.date(byAdding: unit, value: step, to: date) { choose(next) }
    }

    private func cell(_ value: Date, busy: Bool, visible: Bool) -> some View {
        let active = calendar.isDate(date, inSameDayAs: value)
        let today = calendar.isDateInToday(value)
        let local = calendar.isDate(value, equalTo: date, toGranularity: .month)
        let accent = scheme == .dark ? lime : forest
        let ink = local ? Design.ink(scheme) : Design.muted(scheme)
        return Button {
            if active { pull.toggle(reduced: reduced) } else { choose(value) }
        } label: {
            Text(value, format: .dateTime.day())
                .font(.system(size: Design.dayNumber, weight: .medium).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.75)
                .foregroundStyle(active ? Color.white : today ? accent : ink)
                .frame(width: Design.dayCircle, height: Design.dayCircle)
                .background(active ? forest : today ? Design.selection(scheme) : .clear, in: Circle())
                .overlay {
                    if busy && !active {
                        Circle().fill(local ? accent : Design.muted(scheme))
                            .frame(width: Design.dayDot, height: Design.dayDot).offset(y: 13)
                    }
                }
                .frame(maxWidth: .infinity).frame(height: Design.controlTarget)
                .contentShape(Rectangle())
        }.buttonStyle(Press(radius: Design.dayRadius))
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
                    Image(systemName: "chevron.backward").frame(width: Design.desktopTarget, height: Design.desktopTarget)
                        .contentShape(Rectangle())
                }.buttonStyle(Press()).accessibilityLabel(previous).help(previous)
            #endif
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(0..<7) { column in
                        Text(calendar.shortStandaloneWeekdaySymbols[(calendar.firstWeekday - 1 + column) % 7])
                            .font(.system(size: Design.weekday)).lineLimit(1).minimumScaleFactor(0.7)
                            .foregroundStyle(Design.muted(scheme)).frame(maxWidth: .infinity)
                    }
                }.frame(height: 21).accessibilityHidden(true)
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
                    Image(systemName: "chevron.forward").frame(width: Design.desktopTarget, height: Design.desktopTarget)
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

@Observable
final class Draft {
    var title = ""
    var minute: Int?
    var minutes = Design.defaultMinutes
    var recurrence = "none"

    func task(on day: String) -> Item {
        Item(title: title, day: day, minute: minute, minutes: minutes, repeat: recurrence)
    }

    func clearTask() {
        title = ""
        minute = nil
        recurrence = "none"
    }
}

struct QuickEntry: View {
    @ObservedObject var store: Store
    let day: String
    @Bindable var draft: Draft
    let focusEntry: Bool
    @State private var saving = false
    @State private var choosingTime = false
    @State private var time = Date()
    @State private var configuring: Item?
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var valid: Bool {
        !saving && !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private func save() {
        guard valid else { return }
        saving = true
        let submitted = draft.task(on: day)
        store.save(submitted, failure: { message in
            saving = false
            store.error = message
        }) {
            if draft.task(on: day) == submitted { draft.clearTask() }
            saving = false
        }
    }
    private var timeSlot: some View {
        let label = draft.minute.map { String(format: "%02d:%02d", $0 / 60, $0 % 60) } ?? "Anytime"
        return Button {
            let minutes = draft.minute ?? 540
            time = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
            choosingTime = true
        } label: {
            HStack(spacing: 4) {
                Text(label).monospacedDigit()
                Image(systemName: "chevron.down").font(.caption)
            }.font(.subheadline.weight(.medium)).frame(minHeight: Design.desktopTarget)
        }.buttonStyle(Press()).fixedSize().accessibilityLabel("Start time").accessibilityValue(label)
            .help("Choose a start time")
            .popover(isPresented: $choosingTime) {
                VStack(spacing: 14) {
                    DatePicker("Start", selection: $time, displayedComponents: .hourAndMinute)
                    HStack {
                        Button("Anytime") { draft.minute = nil; choosingTime = false }
                        Spacer()
                        Button("Set time") {
                            draft.minute = Calendar.current.component(.hour, from: time) * 60
                                + Calendar.current.component(.minute, from: time)
                            choosingTime = false
                        }.keyboardShortcut(.defaultAction)
                    }
                }.padding().frame(minWidth: 220)
            }
    }
    var body: some View {
        HStack(spacing: 6) {
            TextField(Design.quickAdd, text: $draft.title).textFieldStyle(.plain)
                .accessibilityLabel("Quick add a task")
                .font(.system(size: Design.taskTitle)).focused($focused).onSubmit(save).submitLabel(
                    .done)
                .onChange(of: focusEntry) { _, _ in focused = true }
            timeSlot
            // A Picker inside a Menu becomes another submenu on macOS.
            Menu {
                ForEach(Design.quickMinutes, id: \.self) { minutes in
                    let selected = draft.minutes == minutes
                    Button {
                        draft.minutes = minutes
                        focused = true
                    } label: {
                        if selected {
                            Label("\(minutes) min", systemImage: "checkmark")
                        } else {
                            Text("\(minutes) min")
                        }
                    }.accessibilityAddTraits(selected ? .isSelected : [])
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "timer")
                    Text("\(draft.minutes) min").monospacedDigit()
                }.font(.subheadline.weight(.medium)).frame(minHeight: Design.desktopTarget)
            }.menuOrder(.fixed)
                #if os(macOS)
                    .menuStyle(.borderlessButton)
                    .modifier(MacHover())
                #endif
                .fixedSize().accessibilityLabel(Design.focusDuration)
                .accessibilityValue("\(draft.minutes) minutes").help(Design.focusDuration)
            #if os(macOS)
                Menu {
                    ForEach(Item.repeatOptions, id: \.self) { option in
                        Button {
                            draft.recurrence = option
                            focused = true
                        } label: {
                            let name = Item.repeatLabel(option)
                            if draft.recurrence == option {
                                Label(name, systemImage: "checkmark")
                            } else {
                                Text(name)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "repeat")
                        if draft.recurrence != "none" { Text(Item.repeatLabel(draft.recurrence)) }
                    }.font(.subheadline.weight(.medium)).frame(minHeight: Design.desktopTarget)
                }.menuOrder(.fixed).menuStyle(.borderlessButton).modifier(MacHover())
                    .fixedSize().accessibilityLabel("Repeat")
                    .accessibilityValue(Item.repeatLabel(draft.recurrence)).help("Repeat task")
            #endif
            Button {
                configuring = draft.task(on: day)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .frame(width: Design.desktopTarget, height: Design.desktopTarget)
            }.buttonStyle(Press()).disabled(saving)
                .accessibilityLabel("Task details").help("Set date, time, duration and repeat")
                .sheet(item: $configuring, onDismiss: { focused = true }) { task in
                    Editor(store: store, item: task, sourceDay: day, onSaved: draft.clearTask)
                }
            Button(action: save) {
                Image(systemName: "arrow.up").font(.headline).foregroundStyle(.white)
                    .frame(width: 36, height: 36).background(forest, in: Circle())
                    .frame(width: Design.desktopTarget, height: Design.desktopTarget)
            }.buttonStyle(Press(radius: 22)).disabled(!valid).opacity(valid ? 1 : 0.38)
                .accessibilityLabel("Save task")
        }.padding(.leading, 19).padding(.trailing, 8).padding(.vertical, 8)
            .overlay {
                RoundedRectangle(cornerRadius: Design.cardRadius)
                    .strokeBorder(.tint.opacity(focused ? 1 : 0)).allowsHitTesting(false)
            }
            .animation(reduced ? nil : Design.pressMotion, value: focused)
    }
}

private func artwork(_ name: String) -> Image? {
    guard let url = Bundle.main.url(forResource: name, withExtension: "png") else { return nil }
    #if os(macOS)
        guard let bitmap = NSImage(contentsOf: url) else { return nil }
        return Image(nsImage: bitmap)
    #else
        guard let bitmap = UIImage(contentsOfFile: url.path) else { return nil }
        return Image(uiImage: bitmap)
    #endif
}

struct OpenDay: View {
    static let meadow = artwork("meadow")
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(spacing: 10) {
            if let meadow = Self.meadow {
                meadow.renderingMode(.original).resizable().scaledToFit()
                    .frame(maxWidth: 248, maxHeight: 154).accessibilityHidden(true)
            }
            Text(Design.emptyDay)
                .font(.custom("Manrope-ExtraBold", size: Design.emptyTitle, relativeTo: .title2))
            Text(Design.dayHint)
                .font(.body).foregroundStyle(Design.muted(scheme))
        }.multilineTextAlignment(.center).padding(.vertical, 22).frame(maxWidth: .infinity)
    }
}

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
    private var duration: String {
        if remaining < 60 { return "\(remaining) min" }
        return "\(remaining / 60) hr" + (remaining % 60 == 0 ? "" : " \(remaining % 60) min")
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text("\(count) of \(total) done").fontWeight(.semibold)
                Spacer()
                Text("\(duration) left")
            }.font(.subheadline).foregroundStyle(Design.muted(scheme))
            ProgressView(value: Double(count), total: Double(total))
                .animation(reduced ? nil : Design.phaseMotion, value: count)
                .accessibilityLabel("Day progress")
        }
        #if os(iOS)
            // Expose the whole summary instead of a separate four-point bar.
            .accessibilityRepresentation {
                ProgressView("Day progress", value: Double(count), total: Double(total))
                    .accessibilityValue("\(count) of \(total) done, \(duration) left")
            }
        #endif
    }
}

// Keep the one-second refresh local to the clock or progress indicator. No ticks while paused.
private struct SessionTime<Content: View>: View {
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
                content(max(0, Double(session.end - pause) / 1000))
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
    var expand: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    private var signal: Color { session.style.signal(scheme) }
    private var field: Color { session.style.field(scheme) }
    private var detail: String {
        if session.pause != nil {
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
                Label(running ? "Pause" : "Resume", systemImage: running ? "pause.fill" : "play.fill")
                    .foregroundStyle(field).padding(.horizontal, 16).frame(minHeight: Design.mobileTarget)
                    .background(signal, in: Capsule())
            }
            Button(action: finish) {
                Text(finishLabel).padding(.horizontal, 18).frame(minHeight: Design.mobileTarget)
                    .foregroundStyle(signal).background(field, in: Capsule())
            }
        }.buttonStyle(Press(radius: 22)).font(.headline)
    }

    private func digits(_ remaining: TimeInterval) -> some View {
        let seconds = Int(ceil(remaining))
        let label = TimerStyle.clockText(seconds)
        #if FOCUS_SMOKE_TEST
            let _ = ClockRenderProbe.window(label)
        #endif
        return Text(verbatim: label).monospacedDigit()
            .font(.system(size: expanded ? Design.timerDigits : 21, weight: .semibold, design: .rounded))
            .lineLimit(1).minimumScaleFactor(0.56)
            .accessibilityLabel(Text(verbatim: TimerStyle.remainingDescription(seconds)))
    }
    private var clock: some View {
        SessionTime(session: session, end: store.plan.end(session)) { digits($0) }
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
        SessionTime(session: session, end: store.plan.end(session)) { remaining in
            let fraction = min(1, remaining / duration)
            Dial(fraction: fraction, expanded: expanded, signal: signal).id(session.phase).transition(.identity)
        }
    }
    private func inlineTime(_ digits: some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            digits
            compactPhase.font(.subheadline.bold()).fixedSize()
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
            SessionTime(session: session, end: store.plan.end(session)) { remaining in
                let time = digits(remaining)
                ViewThatFits(in: .horizontal) {
                    inlineTime(time).fixedSize()
                    VStack(alignment: .leading, spacing: 1) {
                        time
                        compactPhase.font(.caption.bold())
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
                    Image(systemName: running ? "pause.fill" : "play.fill")
                        .controlSymbol()
                        .foregroundStyle(signal).frame(width: Design.mobileTarget, height: Design.mobileTarget)
                        .background(field, in: Circle())
                }.accessibilityLabel(running ? "Pause" : "Resume")
                Button(action: finish) {
                    Image(systemName: session.resting ? "forward.end.fill" : session.task.isEmpty ? "stop.fill" : "checkmark")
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
    var body: some View {
        Group {
            if expanded {
                VStack(spacing: 10) {
                    HStack {
                        Button { expand?() } label: {
                            Label(Design.backToPlan, systemImage: "chevron.down")
                                .frame(minHeight: Design.controlTarget)
                        }.buttonStyle(Press())
                        Spacer()
                    }
                    Text(session.displayTitle)
                        .font(.custom("Manrope-ExtraBold", size: Design.timerTitle, relativeTo: .title))
                        .multilineTextAlignment(.center)
                        #if os(iOS)
                            .frame(maxWidth: .infinity)
                            .timerTitleLines(typeSize.isAccessibilitySize ? 2 : 5, for: session)
                        #else
                            .lineLimit(typeSize.isAccessibilitySize ? 3 : 5)
                            .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : 0.88)
                        #endif
                    if session.resting { Text(Design.breakHint).foregroundStyle(Design.muted(scheme)) }
                    if typeSize.isAccessibilitySize { phaseBadge }
                    ZStack {
                        progress
                        VStack(spacing: 10) {
                            if !typeSize.isAccessibilitySize { phaseBadge }
                            clock
                            if !typeSize.isAccessibilitySize { phaseDetail }
                        }.padding(.horizontal, 34)
                    }.aspectRatio(1, contentMode: .fit).frame(maxWidth: Design.dialSize).padding(.vertical, 14)
                    if typeSize.isAccessibilitySize { phaseDetail }
                    controls
                    if !session.resting && !session.task.isEmpty {
                        Button { store.stop(session) } label: {
                            Text(Design.endSession).frame(minHeight: Design.controlTarget)
                        }.buttonStyle(Press()).foregroundStyle(Design.muted(scheme))
                    }
                }
            } else { strip }
        }.foregroundStyle(Design.ink(scheme))
    }
}

private struct FocusBreakdown: View {
    let log: DayLog
    let delta: Int64
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    private struct Segment {
        let title: String
        let displayMs: Int64
        let share: CGFloat
        let color: Color

        var percent: String {
            let n = Int((share * 100).rounded())
            if n == 0 && share > 0 { return "<1%" }
            if n == 100 && share < 1 { return ">99%" }
            return "\(n)%"
        }
    }

    private var segments: [Segment] {
        let palette = [Design.chartPine(scheme), Design.chartSky(scheme), Design.chartClay(scheme),
                       Design.chartIris(scheme), Design.chartMoss(scheme)]
        var task = 0
        return log.entries.map { entry in
            let color = entry.free ? Design.chartFree(scheme) : palette[task % palette.count]
            if !entry.free { task += 1 }
            let advance = entry.running ? delta : 0
            return Segment(title: entry.title, displayMs: entry.displayMs + advance,
                           share: CGFloat(entry.ms + advance) / CGFloat(max(1, log.total + delta)), color: color)
        }
    }

    var body: some View {
        let parts = segments
        VStack(spacing: 12) {
            Canvas { context, size in
                var x: CGFloat = 0
                for i in parts.indices {
                    let span = size.width * parts[i].share
                    let inset = min(1, span / 5)
                    let left = i == 0 ? x : x + inset
                    let right = i == parts.count - 1 ? x + span : x + span - inset
                    let rect = CGRect(x: left, y: 0, width: right - left, height: size.height)
                    context.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(parts[i].color))
                    x += span
                }
            }.frame(height: 16).accessibilityHidden(true)
            Grid(horizontalSpacing: 10, verticalSpacing: 12) {
                ForEach(parts.indices, id: \.self) { i in
                    let part = parts[i]
                    GridRow(alignment: .firstTextBaseline) {
                        let name = Text(part.title).font(.callout.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        let share = Text(part.percent).font(.subheadline).foregroundStyle(Design.muted(scheme))
                        let time = Text(FocusTime.duration(part.displayMs)).font(.callout)
                        if typeSize >= .xxLarge {
                            VStack(alignment: .leading, spacing: 3) {
                                name
                                HStack(alignment: .firstTextBaseline) { share; Spacer(); time }
                            }.padding(.leading, 20)
                                .overlay(alignment: .leading) { Circle().fill(part.color).frame(width: 10, height: 10) }
                        } else {
                            name.padding(.leading, 20)
                                .overlay(alignment: .leading) { Circle().fill(part.color).frame(width: 10, height: 10) }
                            share.fixedSize().gridColumnAlignment(.trailing)
                            time.fixedSize().gridColumnAlignment(.trailing)
                        }
                    }.accessibilityElement(children: .combine)
                }
            }.monospacedDigit()
        }.padding(16).background(Design.surface(scheme), in: RoundedRectangle(cornerRadius: Design.cardRadius))
    }
}

struct FocusTime: View {
    let log: DayLog
    let offset: Int64
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var expanded = false
    #if os(macOS)
        // Subscribe only for days with a running entry. The menu's window
        // tick stops when covered, unlike an independent TimelineView.
        private struct LiveSummary<Content: View>: View {
            @EnvironmentObject private var clock: MenuClock.WindowFace
            let content: (Date) -> Content
            var body: some View { content(clock.date) }
        }
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduced
    fileprivate static func duration(_ ms: Int64) -> String {
        let s = ms / 1000
        return s >= 3600 ? String(format: "%lld:%02lld:%02lld", s / 3600, s / 60 % 60, s % 60)
            : String(format: "%02lld:%02lld", s / 60, s % 60)
    }
    var body: some View {
        let live = log.entries.contains { $0.running }
        if live {
            #if os(macOS)
                LiveSummary { summary(at: $0) }
            #else
                TimelineView(.periodic(from: .now, by: 1)) { summary(at: $0.date) }
            #endif
        } else {
            summary(at: nil)
        }
    }
    private func summary(at date: Date?) -> some View {
        let delta = date.map { max(0, min(Int64($0.timeIntervalSince1970 * 1000) + offset, log.until) - log.asOf) } ?? 0
        return VStack(spacing: 0) {
            Button { expanded.toggle() } label: {
                HStack {
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                        : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
                    layout {
                        Text(Design.focusTime).font(Design.sectionHeading)
                        if !typeSize.isAccessibilitySize { Spacer() }
                        Text(Self.duration(log.total + delta)).monospacedDigit().foregroundStyle(.tint)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.down").controlSymbol().rotationEffect(.degrees(expanded ? 0 : -90))
                }.frame(minHeight: Design.controlTarget)
            }.buttonStyle(Press()).accessibilityHint(expanded ? "Hide breakdown" : "Show breakdown")
            if expanded {
                FocusBreakdown(log: log, delta: delta)
                    .transition(.opacity.combined(with: .offset(y: -5)))
            }
        }.animation(reduced ? nil : Design.arrivalMotion, value: expanded)
    }
}

struct TaskRow: View {
    let task: Item
    let preview: Bool
    let overdue: Bool
    let next: Bool
    let session: Session?
    let edit: () -> Void
    let act: (String) -> Void
    @State private var hovered = false
    @ScaledMetric(relativeTo: .subheadline) private var detailSize = Design.metadata
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        let active = !preview && session?.task == task.id && session?.resting == false
        HStack(spacing: 5) {
            if task.archived {
                Image(systemName: "checkmark.circle.fill").font(.title2).controlSymbol().foregroundStyle(.tint)
                    .frame(width: Design.controlTarget, height: Design.controlTarget).accessibilityLabel("Completed")
            } else if preview {
                Image(systemName: "repeat").controlSymbol().foregroundStyle(Design.muted(scheme))
                    .frame(width: Design.controlTarget, height: Design.controlTarget)
            } else {
                Button {
                    act("done")
                } label: {
                    Image(systemName: task.done ? "checkmark.circle.fill" : "circle")
                        .font(.title2).controlSymbol().foregroundStyle(.tint).frame(width: Design.controlTarget, height: Design.controlTarget)
                }.buttonStyle(Press(radius: 22)).accessibilityLabel((task.done ? "Reopen " : "Complete ") + task.title)
            }
            Button(action: edit) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(task.title).font(Design.taskHeading).lineSpacing(2)
                        .strikethrough(task.done)
                        .foregroundStyle(task.done ? Design.muted(scheme) : Design.ink(scheme))
                    Text((overdue ? task.dateLabel + "   ·   " : "") + task.details)
                        .font(.system(size: detailSize)).monospacedDigit().foregroundStyle(Design.muted(scheme))
                }.multilineTextAlignment(.leading).frame(
                    maxWidth: .infinity, minHeight: Design.controlTarget, alignment: .leading
                )
                .contentShape(Rectangle())
            }.disabled(task.archived).help(task.archived ? "Completed" : preview ? Design.viewTask : "Edit task")
            if preview {
                Button(action: edit) {
                    Text(Design.viewTask).font(.subheadline.bold()).foregroundStyle(.tint)
                        .frame(minHeight: Design.controlTarget)
                }
            } else if !task.done && !active {
                let primary = next && session == nil
                Button {
                    act("start")
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "play.fill").controlSymbol()
                        if primary && typeSize < .xxxLarge {
                            Text(Design.startFocus).font(.subheadline.weight(.semibold)).fixedSize()
                        }
                    }.padding(.horizontal, 11).frame(minWidth: 38, minHeight: 38)
                        .background(primary ? Design.selection(scheme) : Color.clear, in: Capsule())
                        .foregroundStyle(session == nil ? Design.focusSignal(scheme) : Design.muted(scheme))
                        .frame(minWidth: Design.controlTarget, minHeight: Design.controlTarget)
                }.buttonStyle(Press(radius: 22))
                    .accessibilityLabel((session == nil ? "Start " : "Switch focus to ") + task.title)
                    .help(session == nil ? Design.startFocus : Design.switchFocus)
            } else if active, let session {
                Button { act("expand") } label: {
                    Image(systemName: session.style.symbol).controlSymbol().foregroundStyle(session.style.signal(scheme))
                        .frame(width: Design.controlTarget, height: Design.controlTarget)
                }.accessibilityLabel("\(session.phase) · \(task.title). \(Design.expandTimer)").help(Design.expandTimer)
            }
        }.buttonStyle(Press()).padding(10)
            .background(
                (active ? session?.style.field(scheme) ?? Design.selection(scheme) : Design.selection(scheme))
                    .opacity(active ? 1 : hovered ? 0.5 : 0),
                in: RoundedRectangle(cornerRadius: Design.cardRadius)
            )
            .onHover { hovered = $0 }.animation(reduced ? nil : Design.pressMotion, value: hovered)
    }
}
