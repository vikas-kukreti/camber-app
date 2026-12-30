#if os(macOS)
    import AppKit
    import CoreImage
    import QuartzCore
    import SwiftUI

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

    struct MacScrollDocument: NSViewRepresentable {
        var active = true
        var revision: Int64 = 0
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

    @MainActor private final class MacScrollSource: NSObject {
        weak var header: MacBackdrop.Backdrop?
        weak var footer: MacBackdrop.Backdrop?
        private weak var marker: NSView?
        private weak var clip: NSClipView?
        private var scheduled = false

        func attach(_ view: NSView) {
            marker = view
            let next = view.enclosingScrollView?.contentView
            if next !== clip {
                NotificationCenter.default.removeObserver(self)
                clip = next
                if let next {
                    next.postsBoundsChangedNotifications = true
                    NotificationCenter.default.addObserver(self, selector: #selector(scrolled),
                                                           name: NSView.boundsDidChangeNotification, object: next)
                    if let document = next.documentView {
                        document.postsFrameChangedNotifications = true
                        NotificationCenter.default.addObserver(self, selector: #selector(scrolled),
                                                               name: NSView.frameDidChangeNotification, object: document)
                    }
                }
            }
            invalidate()
        }

        func remove(_ view: NSView) {
            guard marker === view else { return }
            NotificationCenter.default.removeObserver(self)
            marker = nil
            clip = nil
            invalidate()
        }

        @objc private func scrolled(_ notification: Notification) { invalidate() }

        func scrollWheel(_ event: NSEvent) {
            marker?.enclosingScrollView?.scrollWheel(with: event)
        }

        // Coalesce invalidations, including live resize, after the scroll
        // transaction. No display link, timer, per-row work or polling.
        func invalidate() {
            guard !scheduled, header?.live == true || footer?.live == true else { return }
            scheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60) { [weak self] in
                guard let self else { return }
                let scroll = self.marker?.enclosingScrollView
                if self.clip !== scroll?.contentView, let marker = self.marker { self.attach(marker) }
                self.scheduled = false
                self.header?.sample(scroll)
                self.footer?.sample(scroll)
            }
        }
    }

    // NSView.backgroundFilters can leave the underlying SwiftUI pixels
    // untouched on a software compositor. Render only the bar's intersection
    // with the live scroll layer, then filter that small bitmap explicitly.
    // Neither the controls nor this backdrop are descendants of that layer.
    private struct MacBackdrop: NSViewRepresentable {
        let source: MacScrollSource
        let top: Bool
        @Environment(\.colorScheme) private var scheme
        @Environment(\.opaquePlan) private var opaque

        final class Backdrop: NSView {
            private static let renderer = CIContext(options: [
                .useSoftwareRenderer: true, .cacheIntermediates: false, .workingColorSpace: NSNull()
            ])
            private static let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
            weak var source: MacScrollSource?
            var live = false
            var canvas = NSColor.black.cgColor
            private var image: CGImage?
            // Keep the native hit target across the whole band, including
            // gaps between controls. Only wheel gestures reach the list.
            override func scrollWheel(with event: NSEvent) { source?.scrollWheel(event) }
            override var mouseDownCanMoveWindow: Bool { true }
            override var wantsUpdateLayer: Bool { true }

            override func updateLayer() {
                layer?.backgroundColor = canvas
                layer?.contents = live ? image : nil
                layer?.contentsGravity = .resize
                layer?.magnificationFilter = .linear
            }

            override func setFrameSize(_ newSize: NSSize) {
                let changed = newSize != frame.size
                super.setFrameSize(newSize)
                if changed { source?.invalidate() }
            }

            func clear() {
                image = nil
                needsDisplay = true
            }

            func sample(_ scroll: NSScrollView?) {
                guard live, let window, !bounds.isEmpty, !isHiddenOrHasHiddenAncestor else { return }
                guard let scroll, scroll.window === window, let layer = scroll.layer,
                      !isDescendant(of: scroll) else { clear(); return }
                let area = scroll.convert(bounds, from: self)
                guard area.intersects(scroll.bounds) else { clear(); return }

                // A Gaussian of 18 points needs no Retina-resolution input.
                // Limit each strip even on a very wide external display.
                let scale = min(0.25, 768 / area.width, 192 / area.height)
                let w = Int(ceil(area.width * scale)), h = Int(ceil(area.height * scale))
                guard w > 0, h > 0, let bitmap = CGContext(
                    data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                    space: Self.rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { clear(); return }
                bitmap.setFillColor(canvas)
                bitmap.fill(CGRect(x: 0, y: 0, width: w, height: h))
                if scroll.isFlipped {
                    bitmap.translateBy(x: 0, y: CGFloat(h))
                    bitmap.scaleBy(x: 1, y: -1)
                }
                bitmap.scaleBy(x: CGFloat(w) / area.width, y: CGFloat(h) / area.height)
                bitmap.translateBy(x: -area.minX, y: -area.minY)
                layer.render(in: bitmap)
                guard let frame = bitmap.makeImage() else { clear(); return }
                let input = CIImage(cgImage: frame)
                let blurred = input.clampedToExtent().applyingGaussianBlur(sigma: 18 * Double(scale))
                image = Self.renderer.createCGImage(blurred, from: input.extent, format: .RGBA8, colorSpace: Self.rgb)
                needsDisplay = true
                #if FOCUS_SMOKE_TEST
                passes += 1
                sampleInfo = "scroll=\(type(of: scroll)) flipped=\(scroll.isFlipped) area=\(area) raster=\(w)x\(h) output=\(image != nil)"
                #endif
            }

            #if FOCUS_SMOKE_TEST
            var diagnostics = ""
            var sampleInfo = ""
            var passes = 0
            #endif
        }

        func makeNSView(context: Context) -> Backdrop {
            let view = Backdrop()
            view.wantsLayer = true
            view.setAccessibilityElement(false)
            return view
        }

        func updateNSView(_ view: Backdrop, context: Context) {
            if top { source.header = view } else { source.footer = view }
            view.source = source
            let canvas = NSColor(Design.canvas(scheme)).cgColor
            if opaque || canvas != view.canvas {
                view.canvas = canvas
                view.clear()
            }
            view.live = !opaque
            if view.live { source.invalidate() }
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
                          "passes=\(bar.passes) image=\(bar.layer?.contents != nil)", bar.sampleInfo)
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
        @State private var source = MacScrollSource()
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
                    .environment(\.scrollSource, source)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentMargins(.top, above, for: .scrollContent)
                    .contentMargins(.bottom, bottom, for: .scrollContent)
                    .contentMargins(.top, above, for: .scrollIndicators)
                    .contentMargins(.bottom, bottom, for: .scrollIndicators)
                    .ignoresSafeArea(.container, edges: .top)
            }
            .overlay(alignment: .top) {
                header().frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true)
                    .background { MacBackdrop(source: source, top: true).ignoresSafeArea(.container, edges: .top) }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { top = $0 }
                    .accessibilitySortPriority(1)
            }
            .overlay(alignment: .bottom) {
                footer().frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true)
                    .background { MacBackdrop(source: source, top: false) }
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
        @Environment(\.dynamicTypeSize) private var typeSize

        var body: some View {
            Button(action: choose) {
                Text(label).font(typeSize.formFont(Design.actionLabel, size: 15))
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
