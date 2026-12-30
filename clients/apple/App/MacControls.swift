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

    // Some SwiftUI renderers submit their display lists directly to the
    // compositor. Keep the actual SwiftUI value for each mounted row as a
    // second source when AppKit cannot read the document's backing store.
    // The marker has no drawing, input, accessibility or layout of its own.
    private final class ScrollFragment: NSView {
        weak var source: MacScrollSource?
        var render: (scheme: ColorScheme, draw: (CGSize, CGFloat) -> CGImage?)? { didSet { cached = nil } }
        private var cached: (size: CGSize, scale: CGFloat, scheme: ColorScheme, image: CGImage)?
        #if FOCUS_SMOKE_TEST
        var rowID: String?
        #endif
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func image(scale: CGFloat, scheme: ColorScheme) -> CGImage? {
            // A row's fills can already be resolved in the captured SwiftUI
            // value. Wait for its own update before rendering the new scheme.
            guard let render, render.scheme == scheme else { return nil }
            if let cached, cached.size == bounds.size, cached.scale == scale, cached.scheme == scheme {
                return cached.image
            }
            guard let image = render.draw(bounds.size, scale) else { return nil }
            cached = (bounds.size, scale, scheme, image)
            return image
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            cached = nil
            source?.invalidate()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                cached = nil
                source?.fragments.remove(self)
            } else {
                source?.fragments.add(self)
                source?.invalidate()
            }
        }
    }

    private struct FragmentMarker<Content: View>: NSViewRepresentable {
        let content: Content
        let rowID: String?
        @Environment(\.scrollSource) private var source
        @Environment(\.colorScheme) private var scheme

        func makeNSView(context: Context) -> ScrollFragment {
            let view = ScrollFragment()
            view.setAccessibilityElement(false)
            return view
        }

        func updateNSView(_ view: ScrollFragment, context: Context) {
            #if FOCUS_SMOKE_TEST
            view.rowID = rowID
            #endif
            if source !== view.source {
                view.source?.fragments.remove(view)
                view.source = source
                if view.window != nil { source?.fragments.add(view) }
            }
            var environment = context.environment
            environment.colorScheme = scheme
            view.render = (scheme, { [content, environment] size, scale in
                let tile = content.frame(width: size.width, height: size.height).clipped()
                    .environment(\.self, environment)
                let renderer = ImageRenderer(content: tile)
                renderer.proposedSize = ProposedViewSize(size)
                renderer.scale = scale
                return renderer.cgImage
            })
            source?.invalidate()
        }
    }

    private enum ScrollSpace: Hashable { case viewport }

    extension View {
        func macScrollFragment(rowID: String? = nil) -> some View {
            background {
                GeometryReader { proxy in
                    // Scroll content margins can exclude a whole row behind a
                    // bar. Keep markers through the physical edges of the stage.
                    let frame = CGRect(origin: .zero, size: proxy.size)
                    let viewport = proxy.bounds(of: .named(ScrollSpace.viewport)) ?? proxy.bounds(of: .scrollView)
                    if viewport?.intersects(frame) != false {
                        FragmentMarker(content: self, rowID: rowID)
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
    }

    @MainActor private final class MacScrollSource: NSObject {
        weak var header: MacBackdrop.Backdrop?
        weak var footer: MacBackdrop.Backdrop?
        let fragments = NSHashTable<ScrollFragment>.weakObjects()
        private weak var marker: NSView?
        private weak var clip: NSClipView?
        private var scheduled = false
        private var appearanceRevision = 0
        private var retriedStaleLayers = false
        private enum AppearancePhase { case displaying, settling, ready }
        private var appearancePhase = AppearancePhase.ready
        var canReadLayers: Bool { appearancePhase == .ready }
        var scrollView: NSScrollView? { marker?.enclosingScrollView }
        #if FOCUS_SMOKE_TEST
        var settled: Bool { canReadLayers && !scheduled }
        #endif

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

        // SwiftUI's environment and AppKit's effective appearance can arrive
        // in either order. Retire both strips immediately and fence off any
        // queued scroll sample until the document has displayed its new layers.
        func appearanceChanged() {
            header?.clear()
            footer?.clear()
            appearanceRevision &+= 1
            retriedStaleLayers = false
            scheduled = false
            let revision = appearanceRevision
            guard header?.live == true || footer?.live == true else {
                appearancePhase = .ready
                return
            }
            appearancePhase = .displaying
            DispatchQueue.main.async { [weak self] in
                guard let self, self.appearanceRevision == revision else { return }
                CATransaction.begin()
                CATransaction.setCompletionBlock { [weak self] in
                    DispatchQueue.main.async { [weak self] in self?.appearanceCommitted(revision) }
                }
                self.marker?.enclosingScrollView?.displayIfNeeded()
                CATransaction.commit()
            }
        }

        private func appearanceCommitted(_ revision: Int) {
            guard appearanceRevision == revision else { return }
            deferLayerRead()
            invalidate()
        }

        // A stale native capture already falls back to fragments in this
        // pass. Allow just one further native retry per appearance, shared
        // by both edges, even if AppKit keeps returning the same pixels.
        func retryStaleLayers() {
            guard !retriedStaleLayers else { return }
            retriedStaleLayers = true
            deferLayerRead()
        }

        private func deferLayerRead() {
            let revision = appearanceRevision
            appearancePhase = .settling
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                guard let self, self.appearanceRevision == revision else { return }
                self.appearancePhase = .ready
                self.invalidate()
            }
        }

        // Coalesce invalidations, including live resize, after the scroll
        // transaction. No display link, timer or polling.
        func invalidate() {
            guard !scheduled, appearancePhase != .displaying, header?.live == true || footer?.live == true else { return }
            scheduled = true
            let revision = appearanceRevision
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60) { [weak self] in
                guard let self, self.appearanceRevision == revision else { return }
                let scroll = self.scrollView
                if self.clip !== scroll?.contentView, let marker = self.marker { self.attach(marker) }
                self.scheduled = false
                self.header?.sample(scroll)
                self.footer?.sample(scroll)
            }
        }
    }

    // Read the document directly, below the clip view and any window-level
    // compositing masks. The stationary bars are siblings of the scroll view
    // and can never be part of the input to their own blur.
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
            var scheme: ColorScheme = .light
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

            override func viewDidChangeEffectiveAppearance() {
                super.viewDidChangeEffectiveAppearance()
                if window != nil { source?.appearanceChanged() }
            }

            override func setFrameSize(_ newSize: NSSize) {
                let changed = newSize != frame.size
                super.setFrameSize(newSize)
                if changed { source?.invalidate() }
            }

            func clear() {
                image = nil
                needsDisplay = true
                #if FOCUS_SMOKE_TEST
                sampleInfo = "source=canvas"
                #endif
            }

            private func draw(_ view: NSView, in bitmap: CGContext, area: CGRect) {
                guard let layer = view.layer else { return }
                bitmap.saveGState()
                if view.isFlipped {
                    bitmap.translateBy(x: 0, y: CGFloat(bitmap.height))
                    bitmap.scaleBy(x: 1, y: -1)
                }
                bitmap.scaleBy(x: CGFloat(bitmap.width) / area.width, y: CGFloat(bitmap.height) / area.height)
                bitmap.translateBy(x: -area.minX, y: -area.minY)
                layer.render(in: bitmap)
                bitmap.restoreGState()
            }

            // Some hosts return transparent pixels, others return just the
            // canvas. Compare premultiplied green with the corresponding
            // canvas value, excluding the overlay scrollers on either side.
            private func hasContent(_ bitmap: CGContext) -> Bool {
                guard let bytes = bitmap.data?.assumingMemoryBound(to: UInt8.self) else { return false }
                let margin = bitmap.width / 12
                var needed = max(1, bitmap.width * bitmap.height / 100)
                for y in 0..<bitmap.height {
                    let row = bytes.advanced(by: y * bitmap.bytesPerRow)
                    for x in margin..<(bitmap.width - margin) {
                        let canvas = scheme == .dark ? 0 : Int(row[4 * x + 3])
                        if abs(Int(row[4 * x + 1]) - canvas) > 2 {
                            needed -= 1
                            if needed == 0 { return true }
                        }
                    }
                }
                return false
            }

            // Effective appearance can change before the model layer's pixels.
            // Look for broad, nearly opaque neutral fills across two scanlines,
            // ignoring localized text and controls. Compare premultiplied RGB
            // against alpha so transparent canvas never looks like a dark row.
            private func hasOppositeFill(_ bitmap: CGContext, scale: CGFloat) -> Bool {
                guard let bytes = bitmap.data?.assumingMemoryBound(to: UInt8.self) else { return false }
                let span = min(bitmap.width * 5 / 6, Int(Design.desktopWidth * scale))
                guard span >= 16 else { return false }
                let left = (bitmap.width - span) / 2
                var lines = 0
                for y in stride(from: 0, to: bitmap.height, by: max(1, bitmap.height / 16)) {
                    let row = bytes.advanced(by: y * bitmap.bytesPerRow)
                    var hits = 0
                    for column in 0..<16 {
                        let i = 4 * (left + (2 * column + 1) * span / 32)
                        let a = Int(row[i + 3])
                        guard a >= 192 else { continue }
                        let low = Int(min(row[i], row[i + 1], row[i + 2]))
                        let high = Int(max(row[i], row[i + 1], row[i + 2]))
                        guard (high - low) * 8 <= a else { continue }
                        let opposite = scheme == .dark ? low * 8 >= a * 7 : high * 5 <= a
                        if opposite { hits += 1 }
                    }
                    if hits >= 10 { lines += 1 }
                    if lines == 2 { return true }
                }
                return false
            }

            // Use the active document's current markers, never a snapshot of
            // a row left behind by a previous page or appearance.
            func forEachFragment(in scroll: NSScrollView, _ visit: (ScrollFragment, CGRect) -> Void) {
                guard let source, scroll.window === window else { return }
                for fragment in source.fragments.allObjects where fragment.enclosingScrollView === scroll {
                    guard fragment.render?.scheme == scheme else { continue }
                    let frame = convert(fragment.bounds, from: fragment)
                    if !frame.isEmpty, frame.intersects(bounds) { visit(fragment, frame) }
                }
            }

            private func drawFragments(_ scroll: NSScrollView, in bitmap: CGContext, scale: CGFloat) -> Int {
                var count = 0
                bitmap.saveGState()
                defer { bitmap.restoreGState() }
                bitmap.scaleBy(x: CGFloat(bitmap.width) / bounds.width, y: CGFloat(bitmap.height) / bounds.height)
                // Backdrop is an unflipped NSView, like the bitmap. Convert
                // from each fragment's live position, including scroll insets.
                forEachFragment(in: scroll) { fragment, frame in
                    let resolution = min(scale, 768 / frame.width, 192 / frame.height)
                    if let tile = fragment.image(scale: resolution, scheme: scheme) {
                        bitmap.draw(tile, in: frame)
                        count += 1
                    }
                }
                return count
            }

            func sample(_ scroll: NSScrollView?) {
                guard live, let window, !bounds.isEmpty, !isHiddenOrHasHiddenAncestor else { return }
                guard let scroll, scroll.window === window, let document = scroll.documentView,
                      !isDescendant(of: scroll) else { clear(); return }
                let area = document.convert(bounds, from: self)
                guard area.intersects(document.bounds) else { clear(); return }

                // A Gaussian of 18 points needs no Retina-resolution input.
                // Limit each strip even on a very wide external display.
                let scale = min(0.25, 768 / area.width, 192 / area.height)
                let w = Int(ceil(area.width * scale)), h = Int(ceil(area.height * scale))
                guard w > 0, h > 0, let bitmap = CGContext(
                    data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                    space: Self.rgb, bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { clear(); return }
                let extent = CGRect(x: 0, y: 0, width: w, height: h)
                let appearance: NSAppearance.Name = scheme == .dark ? .darkAqua : .aqua
                var useLayers = source?.canReadLayers == true &&
                    document.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == appearance &&
                    scroll.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == appearance
                func readLayer(_ view: NSView, area: CGRect) -> Bool {
                    guard useLayers else { return false }
                    bitmap.clear(extent)
                    draw(view, in: bitmap, area: area)
                    guard hasContent(bitmap) else { return false }
                    guard hasOppositeFill(bitmap, scale: scale) else { return true }
                    useLayers = false // The enclosing tree includes this same stale layer.
                    source?.retryStaleLayers()
                    #if FOCUS_SMOKE_TEST
                    if view === document { rejectedDocument += 1 } else { rejectedScroll += 1 }
                    #endif
                    return false
                }
                #if FOCUS_SMOKE_TEST
                var method = "document"
                #endif
                if !readLayer(document, area: area) {
                    // Some AppKit hosts install content on the enclosing clip
                    // tree instead. This is also the path used by native sheets.
                    #if FOCUS_SMOKE_TEST
                    method = "scroll"
                    #endif
                    if !readLayer(scroll, area: scroll.convert(bounds, from: self)) {
                        bitmap.clear(extent)
                        let count = drawFragments(scroll, in: bitmap, scale: scale)
                        #if FOCUS_SMOKE_TEST
                        method = "SwiftUI(\(count)/\(source?.fragments.count ?? 0))"
                        #endif
                        guard count > 0 else {
                            clear()
                            #if FOCUS_SMOKE_TEST
                            sampleInfo = "source=\(method) area=\(area) bounds=\(document.bounds) clip=\(scroll.contentView.bounds)"
                            #endif
                            return
                        }
                    }
                }
                bitmap.setBlendMode(.destinationOver)
                bitmap.setFillColor(canvas)
                bitmap.fill(extent)
                guard let frame = bitmap.makeImage() else { clear(); return }
                let input = CIImage(cgImage: frame)
                let blurred = input.clampedToExtent().applyingGaussianBlur(sigma: 18 * Double(scale))
                image = Self.renderer.createCGImage(blurred, from: input.extent, format: .RGBA8, colorSpace: Self.rgb)
                needsDisplay = true
                #if FOCUS_SMOKE_TEST
                passes += 1
                let children = document.layer?.sublayers?.count ?? 0
                sampleInfo = "source=\(method) ink=\(hasContent(bitmap)) document=\(type(of: document)) layers=\(children) flipped=\(document.isFlipped) area=\(area) bounds=\(document.bounds) clip=\(scroll.contentView.bounds) raster=\(w)x\(h) output=\(image != nil)"
                #endif
            }

            #if FOCUS_SMOKE_TEST
            var diagnostics = ""
            var sampleInfo = ""
            var passes = 0
            var rejectedDocument = 0
            var rejectedScroll = 0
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
            let changed = view.source === source && view.scheme != scheme
            // The first edge leaving opaque mode starts one shared post-commit
            // refresh. The initial sample can be empty even in the same scheme.
            let resuming = view.source === source && !opaque &&
                source.header?.live != true && source.footer?.live != true
            view.source = source
            view.scheme = scheme
            let canvas = NSColor(Design.canvas(scheme)).cgColor
            if opaque || canvas != view.canvas {
                view.canvas = canvas
                view.clear()
            }
            view.live = !opaque
            if changed || resuming { source.appearanceChanged() }
            else if view.live { source.invalidate() }
            #if FOCUS_SMOKE_TEST
            let env = context.environment
            view.diagnostics = "scheme=\(scheme) mode=\(env.planTransparency.rawValue) accessibilityReduceTransparency=\(env.accessibilityReduceTransparency) colorSchemeContrast=\(env.colorSchemeContrast) opaquePlan=\(opaque)"
            #endif
        }
    }

    #if FOCUS_SMOKE_TEST
    extension ClockRenderProbe {
        static func hasHeaderFragment(in window: NSWindow) -> Bool {
            guard let root = window.contentView else { return false }
            func find(_ view: NSView) -> Bool {
                if let bar = view as? MacBackdrop.Backdrop, let source = bar.source,
                   source.header === bar, bar.live, !bar.bounds.isEmpty, !bar.isHiddenOrHasHiddenAncestor,
                   let scroll = source.scrollView {
                    var found = false
                    let scale = min(0.25, 768 / bar.bounds.width, 192 / bar.bounds.height)
                    bar.forEachFragment(in: scroll) { fragment, frame in
                        guard !found, fragment.rowID != nil,
                              bar.bounds.contains(CGPoint(x: frame.midX, y: frame.midY)) else { return }
                        let resolution = min(scale, 768 / frame.width, 192 / frame.height)
                        if let tile = fragment.image(scale: resolution, scheme: bar.scheme) {
                            found = tile.width > 0 && tile.height > 0
                        }
                    }
                    if found { return true }
                }
                for child in view.subviews where find(child) { return true }
                return false
            }
            return find(root)
        }

        // Reading readiness must never force a display, invalidation or sample.
        static func liveBackdropsReady(in window: NSWindow, dark: Bool, requireFooter: Bool = true) -> Bool {
            guard let root = window.contentView else { return false }
            let scheme: ColorScheme = dark ? .dark : .light
            func ready(_ bar: MacBackdrop.Backdrop) -> Bool {
                bar.window === window && bar.live && bar.scheme == scheme && !bar.bounds.isEmpty &&
                    !bar.isHiddenOrHasHiddenAncestor && !bar.needsDisplay && bar.layer?.contents != nil
            }
            func find(_ view: NSView) -> Bool {
                if let bar = view as? MacBackdrop.Backdrop, let source = bar.source,
                   source.header === bar, source.settled, ready(bar) {
                    // Settings spans the window and can have a safe-area footer.
                    // The mounted plan header starts beside the sidebar.
                    if !requireFooter {
                        let frame = bar.convert(bar.bounds, to: root)
                        return abs(frame.minX - root.bounds.minX) <= 1 && abs(frame.maxX - root.bounds.maxX) <= 1
                    }
                    if let footer = source.footer, ready(footer) { return true }
                }
                for child in view.subviews where find(child) { return true }
                return false
            }
            return find(root)
        }

        static func lastRowClear(in scroll: NSScrollView, id: String) -> Bool {
            guard let document = scroll.documentView else { return false }
            func find(_ view: NSView) -> ScrollFragment? {
                if let row = view as? ScrollFragment, row.rowID == id { return row }
                for child in view.subviews {
                    if let row = find(child) { return row }
                }
                return nil
            }
            guard let row = find(document), let header = row.source?.header, let footer = row.source?.footer else {
                print("Missing last row or fixed bars:", id)
                return false
            }
            let frame = row.convert(row.bounds, to: nil)
            let top = header.convert(header.bounds, to: nil)
            let bottom = footer.convert(footer.bounds, to: nil)
            print("Last row:", id, frame, "header:", top, "notice and player:", bottom, "gap:", frame.minY - bottom.maxY)
            return frame.height >= Design.desktopTarget && frame.maxY <= top.minY &&
                frame.minY > bottom.maxY && bottom.height >= player.height + Design.desktopTarget
        }

        static func inspectBackdrops(in window: NSWindow, name: String) {
            print("Backdrop \(name): NSWorkspace.accessibilityDisplayShouldReduceTransparency=\(NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)")
            func inspect(_ view: NSView) {
                if let bar = view as? MacBackdrop.Backdrop, !bar.bounds.isEmpty {
                    print("  \(bar.diagnostics) frame=\(bar.convert(bar.bounds, to: nil))",
                          "staleRejected(document=\(bar.rejectedDocument) scroll=\(bar.rejectedScroll))",
                          "settled=\(bar.source?.settled == true) passes=\(bar.passes) image=\(bar.layer?.contents != nil)", bar.sampleInfo)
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
                    .coordinateSpace(name: ScrollSpace.viewport)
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
                .macScrollFragment()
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
