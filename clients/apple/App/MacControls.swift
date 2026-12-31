#if os(macOS)
    import AppKit
    import SwiftUI

    struct MacSidebarMaterial: NSViewRepresentable {
        func makeNSView(context: Context) -> NSVisualEffectView {
            let view = NSVisualEffectView()
            view.material = .sidebar
            view.blendingMode = .behindWindow
            view.state = .followsWindowActiveState
            view.setAccessibilityElement(false)
            return view
        }

        func updateNSView(_ view: NSVisualEffectView, context: Context) {}
    }

    // A marker inside the active document identifies its own native scroll
    // view, even with a second page, sheet or Settings mounted over the plan.
    private enum ScrollSourceKey: EnvironmentKey {
        static let defaultValue: MacScrollSource? = nil
    }

    private extension EnvironmentValues {
        var scrollSource: MacScrollSource? {
            get { self[ScrollSourceKey.self] }
            set { self[ScrollSourceKey.self] = newValue }
        }
    }

    // Keep wheel routing independent of the material. A stage can have more
    // than one mounted page, but only the active document receives events.
    @MainActor private final class MacScrollSource {
        private weak var marker: NSView?
        var scrollView: NSScrollView? { marker?.enclosingScrollView }
        func attach(_ view: NSView) { marker = view }
        func remove(_ view: NSView) {
            if marker === view { marker = nil }
        }
    }

    struct MacScrollDocument: NSViewRepresentable {
        var active = true
        @Environment(\.scrollSource) private var source

        final class Marker: NSView {
            fileprivate weak var source: MacScrollSource?
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                if window == nil { source?.remove(self) } else { source?.attach(self) }
            }
        }

        func makeNSView(context: Context) -> Marker {
            let view = Marker()
            view.setAccessibilityElement(false)
            return view
        }

        func updateNSView(_ view: Marker, context: Context) {
            let next = active ? source : nil
            if view.source !== next { view.source?.remove(view) }
            view.source = next
            if view.window != nil { next?.attach(view) }
        }
    }

    // This view draws nothing. Keep clicks off covered rows and let the
    // window drag and scroll gestures work even between the controls.
    private struct MacScrollShield: NSViewRepresentable {
        let source: MacScrollSource
        let header: Bool

        final class Shield: NSView {
            weak var source: MacScrollSource?
            var header = false
            override var mouseDownCanMoveWindow: Bool { true }
            override func scrollWheel(with event: NSEvent) {
                source?.scrollView?.scrollWheel(with: event)
            }
        }

        func makeNSView(context: Context) -> Shield {
            let view = Shield()
            view.setAccessibilityElement(false)
            return view
        }

        func updateNSView(_ view: Shield, context: Context) {
            view.source = source
            view.header = header
        }
    }

    extension View {
        @MainActor @ViewBuilder func sheetFrame(_ name: String) -> some View {
            #if FOCUS_SMOKE_TEST
            onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                ClockRenderProbe.sheetFrames[name] = $0
            }
            #else
            self
            #endif
        }
    }

    #if FOCUS_SMOKE_TEST
    struct MacRowProbe: NSViewRepresentable {
        let id: String
        final class Row: NSView {
            var id = ""
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
        }
        func makeNSView(context: Context) -> Row { Row() }
        func updateNSView(_ view: Row, context: Context) { view.id = id }
    }

    extension ClockRenderProbe {
        static func rowBounds(in scroll: NSScrollView, id: String) -> (row: CGRect, header: CGRect, footer: CGRect)? {
            guard let root = scroll.window?.contentView else { return nil }
            var row, header, footer: CGRect?
            func inspect(_ view: NSView) {
                if let task = view as? MacRowProbe.Row, task.id == id, task.enclosingScrollView === scroll {
                    row = task.convert(task.bounds, to: nil)
                } else if let shield = view as? MacScrollShield.Shield, shield.source?.scrollView === scroll {
                    let frame = shield.convert(shield.bounds, to: nil)
                    if shield.header { header = frame } else { footer = frame }
                }
                for child in view.subviews { inspect(child) }
            }
            inspect(root)
            guard let row, let header, let footer else { return nil }
            return (row, header, footer)
        }

        static func lastRowClear(in scroll: NSScrollView, id: String) -> Bool {
            guard let (frame, top, bottom) = rowBounds(in: scroll, id: id) else {
                print("Missing last row or fixed bars:", id)
                return false
            }
            print("Last row:", id, frame, "header:", top, "notice and player:", bottom, "gap:", frame.minY - bottom.maxY)
            return frame.height >= Design.desktopTarget && frame.maxY <= top.minY &&
                frame.minY > bottom.maxY && bottom.height >= player.height + Design.desktopTarget
        }
    }
    #endif

    // Reserve only the measured occlusion in the list. In particular a notice
    // or a draft above a live timer changes the last row's clearance, without
    // moving the timer or remounting the scroll view.
    struct MacScrollStage<Header: View, Footer: View, Pages: View>: View {
        var reservesFooter = false
        @ViewBuilder let header: () -> Header
        @ViewBuilder let footer: () -> Footer
        @ViewBuilder let pages: (CGSize) -> Pages
        @State private var source = MacScrollSource()
        @State private var top: CGFloat = 0
        @State private var bottom: CGFloat = 0

        var body: some View {
            GeometryReader { safe in
                let visible = CGSize(width: safe.size.width, height: max(0, safe.size.height - top - bottom))
                let above = top + safe.safeAreaInsets.top
                // End the scroll viewport above pinned sheet or timer actions,
                // including the gaps between buttons.
                let inset = reservesFooter ? bottom : 0
                pages(visible)
                    .environment(\.scrollSource, source)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentMargins(.top, above, for: .scrollContent)
                    .contentMargins(.bottom, bottom - inset, for: .scrollContent)
                    .contentMargins(.top, above, for: .scrollIndicators)
                    .contentMargins(.bottom, bottom - inset, for: .scrollIndicators)
                    .padding(.bottom, inset)
                    .ignoresSafeArea(.container, edges: .top)
            }
            .overlay(alignment: .top) {
                header().frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true)
                    .background {
                        MacScrollShield(source: source, header: true)
                            .background { MacBarMaterial(header: true) }
                            .ignoresSafeArea(.container, edges: .top)
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { top = $0 }
                    .accessibilitySortPriority(1)
            }
            .overlay(alignment: .bottom) {
                footer().frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true)
                    .background { MacScrollShield(source: source, header: false) }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bottom = $0 }
                    .accessibilitySortPriority(-1)
            }
            .modifier(MacScrollEdges())
        }
    }

    // Tahoe's automatic edge treatment would apply a second tint and blur.
    private struct MacScrollEdges: ViewModifier {
        func body(content: Content) -> some View {
            if #available(macOS 26, *) {
                content.scrollEdgeEffectHidden(true, for: .vertical)
            } else {
                content
            }
        }
    }

    // Outside a native Form, AppKit puts the switch next to its label.
    // Keep every switch aligned with the other values, including long labels.
    struct MacFormSwitch: ToggleStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 12) {
                configuration.label
                    .frame(maxWidth: .infinity, minHeight: Design.desktopTarget, alignment: .leading)
                    .contentShape(Rectangle()).onTapGesture { configuration.isOn.toggle() }
                    .accessibilityHidden(true)
                Toggle(configuration).labelsHidden().toggleStyle(.switch)
            }
        }
    }

    struct MacFormGroup<Fields: View>: View {
        @ViewBuilder let fields: () -> Fields
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            VStack(alignment: .leading, spacing: 4) { fields() }
                .font(Design.actionLabel).toggleStyle(MacFormSwitch())
                .padding(.horizontal, Design.groupInset).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardSurface(Design.surface(scheme))
        }
    }

    struct MacFormDivider: View {
        @Environment(\.colorScheme) private var scheme
        var body: some View {
            Rectangle().fill(Design.edge(scheme)).frame(height: 1)
                .accessibilityHidden(true)
        }
    }

    // Only the plan window controls its ticks. Menus, panels and alerts
    // have independent visibility notifications.
    struct PlanVisibility: NSViewRepresentable {
        let clock: MenuClock
        final class Probe: NSView {
            weak var clock: MenuClock?
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                let center = NotificationCenter.default
                center.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
                guard let window else { return }
                // Only the sidebar exposes the desktop. The document and
                // full-window presentations paint their own opaque canvas.
                window.isOpaque = false
                window.backgroundColor = .clear
                center.addObserver(self, selector: #selector(updateVisibility),
                                   name: NSWindow.didChangeOcclusionStateNotification, object: window)
                updateVisibility()
            }
            @objc func updateVisibility() {
                guard let window else { return }
                clock?.setWindowVisible(window.occlusionState.contains(.visible))
            }
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
        }
        func makeNSView(context: Context) -> Probe {
            let view = Probe()
            view.clock = clock
            return view
        }
        func updateNSView(_ view: Probe, context: Context) {}
    }

    struct MacHover: ViewModifier {
        var brighten = true
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduced
        @State private var hovering = false

        func body(content: Content) -> some View {
            let control = content.contentShape(Rectangle())
                .brightness(brighten && hovering && enabled ? 0.09 : 0)
                .onHover { hovering = $0 }
                .animation(reduced ? nil : Design.pressMotion, value: hovering)
            if #available(macOS 15, *) {
                control.pointerStyle(enabled ? .link : .default)
            } else {
                control.background { if enabled { HandCursor() } }
            }
        }
    }

    // Sonoma predates pointerStyle. Let AppKit restore the cursor even if a button disappears.
    private struct HandCursor: NSViewRepresentable {
        final class Area: NSView {
            override func resetCursorRects() { addCursorRect(visibleRect, cursor: .pointingHand) }
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
        }
        func makeNSView(context: Context) -> Area { Area() }
        func updateNSView(_ view: Area, context: Context) {}
    }

    struct MacDayPicker: View {
        @Binding var selection: Date
        var inbox = false
        var clear: (() -> Void)?
        var field = false
        @State private var open = false
        @Environment(\.colorScheme) private var scheme
        @Environment(\.dynamicTypeSize) private var typeSize

        var body: some View {
            Button { open.toggle() } label: {
                HStack(spacing: 7) {
                    if !field { Image(systemName: inbox ? "tray" : "calendar").controlSymbol() }
                    if inbox {
                        Text(Design.inbox)
                    } else {
                        Text(selection, format: .dateTime.month(.abbreviated).day().year())
                    }
                    if field { Spacer(minLength: 0) }
                    Image(systemName: "chevron.down").font(.system(size: 12)).controlSymbol()
                }.font(field ? typeSize.formFont(Design.detailLabel, size: Design.metadata) : Design.detailLabel)
                    .foregroundStyle(field ? Design.ink(scheme) : Design.muted(scheme))
                    .frame(minHeight: Design.desktopTarget)
            }.buttonStyle(Press())
                .accessibilityLabel(field ? "Date" : "Day")
                .accessibilityValue(inbox ? Design.inbox : selection.formatted(date: .complete, time: .omitted))
                .help("Change day")
                .popover(isPresented: $open, arrowEdge: .top) {
                    MonthPicker(selection: selection, clear: clear.map { action in
                        { action(); open = false }
                    }) { day in
                        selection = day
                        open = false
                    }
                }
        }
    }

    private struct MonthPicker: View {
        let selection: Date
        let clear: (() -> Void)?
        let choose: (Date) -> Void
        @State private var cursor: Date
        @State private var navigating = false
        @Environment(\.calendar) private var calendar
        @Environment(\.colorScheme) private var scheme
        @FocusState private var focused: Bool

        init(selection: Date, clear: (() -> Void)?, choose: @escaping (Date) -> Void) {
            self.selection = selection
            self.clear = clear
            self.choose = choose
            _cursor = State(initialValue: selection)
        }

        private func move(_ component: Calendar.Component, _ amount: Int) {
            if let next = calendar.date(byAdding: component, value: amount, to: cursor) {
                cursor = next
                navigating = component == .day
                focused = true
            }
        }

        private var header: some View {
            HStack(spacing: 4) {
                let year = calendar.component(.year, from: cursor)
                Menu {
                    ForEach((year - 10)...(year + 10), id: \.self) { value in
                        Button { move(.year, value - year) } label: {
                            if value == year {
                                Label(String(value), systemImage: "checkmark")
                            } else {
                                Text(String(value))
                            }
                        }
                    }
                } label: {
                    Text(cursor, format: .dateTime.month(.wide).year())
                        .font(Design.taskHeading)
                }.menuStyle(.borderlessButton).menuOrder(.fixed).fixedSize()
                    .frame(minHeight: Design.desktopTarget).modifier(MacHover()).help("Change year")
                Spacer()
                PageControls(previous: "Previous month", next: "Next month") { move(.month, $0) }
                    .font(.body)
            }
        }

        private func cell(_ date: Date) -> some View {
            let selected = calendar.isDate(date, inSameDayAs: selection)
            let today = calendar.isDateInToday(date)
            let local = calendar.isDate(date, equalTo: cursor, toGranularity: .month)
            let highlighted = navigating && focused && calendar.isDate(date, inSameDayAs: cursor)
            let accent = Design.focusSignal(scheme)
            return Button { choose(date) } label: {
                Text(date, format: .dateTime.day())
                    .font(.body.monospacedDigit())
                    .foregroundStyle(selected ? Color.white : local ? Design.ink(scheme) : Design.calendarMuted(scheme))
                    .frame(width: 34, height: 34)
                    .background(selected ? actionFill : .clear, in: Circle())
                    .overlay {
                        if highlighted { Circle().strokeBorder(accent, lineWidth: 1.5) }
                    }
                    .overlay(alignment: .bottom) {
                        if today { Circle().fill(selected ? Color.white : accent).frame(width: 4, height: 4).padding(.bottom, 3) }
                    }
                    .frame(width: Design.desktopTarget, height: Design.desktopTarget)
            }.buttonStyle(Press())
                .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
                .accessibilityAddTraits(selected ? .isSelected : [])
        }

        var body: some View {
            VStack(spacing: 12) {
                header
                if let month = calendar.dateInterval(of: .month, for: cursor),
                    let week = calendar.dateInterval(of: .weekOfYear, for: month.start)
                {
                    Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                        GridRow {
                            ForEach(0..<7) { column in
                                let index = (calendar.firstWeekday - 1 + column) % 7
                                Text(calendar.veryShortStandaloneWeekdaySymbols[index])
                                    .font(.caption).foregroundStyle(Design.calendarMuted(scheme))
                                    .padding(.bottom, 4)
                            }
                        }
                        ForEach(0..<6) { row in
                            GridRow {
                                ForEach(0..<7) { column in
                                    if let day = calendar.date(byAdding: .day, value: row * 7 + column, to: week.start) {
                                        cell(day)
                                    }
                                }
                            }
                        }
                    }
                    .focusable().focused($focused).focusEffectDisabled()
                    .onMoveCommand { direction in
                        switch direction {
                        case .left: move(.day, -1)
                        case .right: move(.day, 1)
                        case .up: move(.day, -7)
                        case .down: move(.day, 7)
                        default: break
                        }
                    }
                    .onKeyPress(.return) { choose(cursor); return .handled }
                    .onAppear { focused = true }
                }
                Divider()
                HStack(spacing: 8) {
                    if let clear {
                        Button(action: clear) {
                            Text(Design.inbox).font(Design.actionLabel)
                                .frame(maxWidth: .infinity, minHeight: 32)
                                .controlCapsule(Design.selection(scheme), scheme: scheme)
                                .frame(minHeight: Design.desktopTarget)
                        }.buttonStyle(Press()).help("Remove date, time and repeat")
                    }
                    ForEach(0...1, id: \.self) { offset in
                        Button {
                            if let day = calendar.date(byAdding: .day, value: offset, to: .now) { choose(day) }
                        } label: {
                            Text(offset == 0 ? "Today" : "Tomorrow").font(Design.actionLabel)
                                .frame(maxWidth: .infinity, minHeight: 32)
                                .controlCapsule(Design.selection(scheme), scheme: scheme)
                                .frame(minHeight: Design.desktopTarget)
                        }.buttonStyle(Press())
                    }
                }
            }.frame(width: 7 * Design.desktopTarget).padding(16).foregroundStyle(Design.ink(scheme))
                .background(Design.surface(scheme))
        }
    }
#endif
