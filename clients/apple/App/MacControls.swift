#if os(macOS)
    import AppKit
    import CoreImage
    import QuartzCore
    import SwiftUI

    // The two stationary bars sample the same scrolling layer. AppKit's
    // background filter leaves a blank canvas unchanged and does not filter
    // controls above it. Keep the view hit-testable over covered task buttons.
    private struct MacBackdrop: NSViewRepresentable {
        @Environment(\.colorScheme) private var scheme
        @Environment(\.opaquePlan) private var opaque

        final class Backdrop: NSView {
            let blur = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: 18])
            var fill: CGColor?
            override var mouseDownCanMoveWindow: Bool { true }
            override var wantsUpdateLayer: Bool { true }

            // updateNSView can precede attachment of AppKit's backing layer.
            // Install through NSView once it exists (AppKit handles in-process
            // CI rendering), and confine filtering to the bar's own bounds.
            override func updateLayer() {
                guard let layer else { return }
                layer.masksToBounds = true
                layer.backgroundColor = fill
                if fill == nil, let blur {
                    if backgroundFilters.isEmpty { backgroundFilters = [blur] }
                } else if !backgroundFilters.isEmpty {
                    backgroundFilters = []
                }
            }

            #if FOCUS_SMOKE_TEST
            var diagnostics = ""
            #endif
        }

        func makeNSView(context: Context) -> Backdrop {
            let view = Backdrop()
            view.wantsLayer = true
            view.setAccessibilityElement(false)
            return view
        }

        func updateNSView(_ view: Backdrop, context: Context) {
            view.fill = opaque || view.blur == nil ? NSColor(Design.canvas(scheme)).cgColor : nil
            view.needsDisplay = true
            #if FOCUS_SMOKE_TEST
            let env = context.environment
            view.diagnostics = "mode=\(env.planTransparency.rawValue) accessibilityReduceTransparency=\(env.accessibilityReduceTransparency) colorSchemeContrast=\(env.colorSchemeContrast) opaquePlan=\(opaque)"
            #endif
        }
    }

    #if FOCUS_SMOKE_TEST
    extension ClockRenderProbe {
        static func inspectBackdrops(in window: NSWindow, name: String) {
            print("Backdrop \(name): NSWorkspace.accessibilityDisplayShouldReduceTransparency=\(NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)")
            func inspect(_ view: NSView) {
                if let bar = view as? MacBackdrop.Backdrop, !bar.bounds.isEmpty {
                    print("  \(bar.diagnostics) frame=\(bar.convert(bar.bounds, to: nil))",
                          "filters=\(bar.backgroundFilters.map(\.name)) layerFilters=\(bar.layer?.backgroundFilters?.count ?? 0)",
                          "clipped=\(bar.layer?.masksToBounds == true) fillAlpha=\(bar.layer?.backgroundColor?.alpha ?? 0)")
                }
                for child in view.subviews { inspect(child) }
            }
            if let root = window.contentView { inspect(root) }
        }
    }
    #endif

    // Reserve only the measured occlusion in the list. In particular a notice
    // or a draft above a live timer changes the last row's clearance, without
    // moving the timer or remounting the scroll view.
    struct MacScrollStage<Header: View, Footer: View, Pages: View>: View {
        @ViewBuilder let header: () -> Header
        @ViewBuilder let footer: () -> Footer
        @ViewBuilder let pages: (CGSize) -> Pages
        @State private var top: CGFloat = 0
        @State private var bottom: CGFloat = 0
        #if FOCUS_SMOKE_TEST
        @State private var transparency = PlanTransparency.system
        #endif

        var body: some View {
            GeometryReader { safe in
                let visible = CGSize(width: safe.size.width, height: max(0, safe.size.height - top - bottom))
                let above = top + safe.safeAreaInsets.top
                pages(visible)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentMargins(.top, above, for: .scrollContent)
                    .contentMargins(.bottom, bottom, for: .scrollContent)
                    .contentMargins(.top, above, for: .scrollIndicators)
                    .contentMargins(.bottom, bottom, for: .scrollIndicators)
                    .ignoresSafeArea(.container, edges: .top)
            }
            .overlay(alignment: .top) {
                header().frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true)
                    .background { MacBackdrop().ignoresSafeArea(.container, edges: .top) }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { top = $0 }
                    .accessibilitySortPriority(1)
            }
            .overlay(alignment: .bottom) {
                footer().frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true)
                    .background { MacBackdrop() }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bottom = $0 }
                    .accessibilitySortPriority(-1)
            }
            .modifier(MacScrollEdges())
            #if FOCUS_SMOKE_TEST
            .environment(\.planTransparency, transparency)
            .onReceive(ClockRenderProbe.transparency) { transparency = $0 }
            #endif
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
                .padding(.horizontal, 16).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Design.surface(scheme), in: RoundedRectangle(cornerRadius: Design.cardRadius))
        }
    }

    struct MacFormDivider: View {
        @Environment(\.colorScheme) private var scheme
        var body: some View {
            Rectangle().fill(Design.edge(scheme)).frame(height: 1)
                .accessibilityHidden(true)
        }
    }

    struct MacChoiceRow<Value: Hashable>: View {
        let label: String
        let options: [Value]
        @Binding var selection: Value
        let title: (Value) -> String
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            Menu {
                Picker(label, selection: $selection) {
                    ForEach(options, id: \.self) { value in Text(title(value)).tag(value) }
                }.labelsHidden().pickerStyle(.inline)
            } label: {
                HStack(spacing: 8) {
                    Text(label).foregroundStyle(Design.ink(scheme))
                    Spacer(minLength: 4)
                    Text(title(selection)).font(Design.detailLabel)
                    Image(systemName: "chevron.down").font(.system(size: 12)).controlSymbol()
                }.foregroundStyle(Design.muted(scheme))
                    .frame(minHeight: Design.desktopTarget).contentShape(Rectangle())
            }.menuStyle(.button).buttonStyle(Press()).menuIndicator(.hidden)
                .accessibilityLabel(label).accessibilityValue(title(selection))
        }
    }

    struct MacPreset: View {
        let label: String
        let selected: Bool
        let choose: () -> Void
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            Button(action: choose) {
                Text(label).font(Design.actionLabel)
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .foregroundStyle(selected ? Design.canvas(scheme) : Design.ink(scheme))
                    .background(selected ? Design.focusSignal(scheme) : Design.canvas(scheme), in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(selected ? Color.clear : Design.edge(scheme))
                            .allowsHitTesting(false)
                    }
                    .frame(minHeight: Design.desktopTarget)
            }.buttonStyle(Press()).accessibilityAddTraits(selected ? .isSelected : [])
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
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduced
        @State private var hovering = false

        func body(content: Content) -> some View {
            let control = content.contentShape(Rectangle())
                .brightness(hovering && enabled ? 0.09 : 0)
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
        @State private var open = false
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            Button { open.toggle() } label: {
                HStack(spacing: 7) {
                    Image(systemName: inbox ? "tray" : "calendar").controlSymbol()
                    if inbox {
                        Text(Design.inbox)
                    } else {
                        Text(selection, format: .dateTime.month(.abbreviated).day().year())
                    }
                    Image(systemName: "chevron.down").font(.system(size: 12)).controlSymbol()
                }.font(Design.detailLabel).foregroundStyle(Design.muted(scheme))
                    .frame(minHeight: Design.desktopTarget)
            }.buttonStyle(Press())
                .accessibilityLabel("Day")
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
                ForEach([-1, 1], id: \.self) { direction in
                    Button { move(.month, direction) } label: {
                        Image(systemName: direction < 0 ? "chevron.backward" : "chevron.forward")
                            .font(.body).controlSymbol().frame(width: Design.desktopTarget, height: Design.desktopTarget)
                    }.buttonStyle(Press())
                        .accessibilityLabel(direction < 0 ? "Previous month" : "Next month")
                }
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
