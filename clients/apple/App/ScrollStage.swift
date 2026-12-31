import SwiftUI

#if os(macOS)
    #if FOCUS_SMOKE_TEST
        enum PlanTransparency: String, EnvironmentKey {
            case system, transparent, opaque, unshaded
            static let defaultValue = PlanTransparency.system
        }
    #endif

    extension EnvironmentValues {
        #if FOCUS_SMOKE_TEST
            var planTransparency: PlanTransparency {
                get { self[PlanTransparency.self] }
                set { self[PlanTransparency.self] = newValue }
            }
        #endif

        var opaquePlan: Bool {
            #if FOCUS_SMOKE_TEST
            if planTransparency != .system { return planTransparency == .opaque }
            #endif
            return accessibilityReduceTransparency || colorSchemeContrast == .increased
        }
    }

    // SwiftUI samples the composited content underneath each surface. Apply
    // the canvas tint once, before the control's own color and outline.
    struct MacBarMaterial: View {
        var header = false
        @Environment(\.opaquePlan) private var opaque
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            Group {
                if opaque {
                    Design.canvas(scheme)
                } else if header {
                    // Keep the blur local to the row passing under the header.
                    // Expand the material's compressed range around the canvas
                    // endpoint before tinting, including the first scroll pixel.
                    let gain = 4.0
                    let shift = 0.5 - 0.5 / gain - 0.13
                    GeometryReader { area in
                        Rectangle().fill(.ultraThinMaterial)
                            .frame(width: area.size.width * 2, height: area.size.height * 2)
                            .scaleEffect(0.5, anchor: .topLeading)
                            .brightness(scheme == .dark ? shift : -shift)
                            .contrast(gain)
                    }
                    .overlay { BarCanvas(header: true) }
                } else {
                    Rectangle().fill(.ultraThinMaterial)
                        .overlay { BarCanvas() }
                }
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
    }
#endif

private struct PlanMaterial<S: InsettableShape>: ViewModifier {
    let color: Color
    let shape: S
    let tint: Double
    #if os(macOS)
    @Environment(\.opaquePlan) private var opaque
    #else
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    #endif
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        #if os(iOS)
            content.background {
                if opaque || contrast == .increased {
                    shape.fill(color)
                } else {
                    shape.fill(.thinMaterial)
                        .overlay { shape.fill(color.opacity(tint)) }
                        .overlay { shape.strokeBorder(Design.edge(scheme).opacity(0.48), lineWidth: 0.75) }
                }
            }
        #else
            content.background {
                shape.fill(color.opacity(opaque ? 1 : tint))
                    .background {
                        if !opaque { MacBarMaterial().clipShape(shape) }
                    }
                    .overlay { shape.strokeBorder(Design.edge(scheme).opacity(0.48), lineWidth: 0.75) }
                    .allowsHitTesting(false)
            }
        #endif
    }
}

extension View {
    func planMaterial<S: InsettableShape>(_ color: Color, in shape: S, tint: Double = 0.32) -> some View {
        modifier(PlanMaterial(color: color, shape: shape, tint: tint))
    }
}

// The Mac toolbar already provides material under its capsules.
struct FloatingPlanSurface: View {
    @Environment(\.colorScheme) private var scheme
    #if os(macOS)
    @Environment(\.opaquePlan) private var solid
    #else
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    private var solid: Bool { opaque || contrast == .increased }
    #endif

    var body: some View {
        Capsule().fill(Design.surface(scheme).opacity(solid ? 1 : 0.60))
            #if os(iOS)
            .background {
                if !solid { PhoneBackdrop(header: false).clipShape(Capsule()) }
            }
            #endif
            .overlay { Capsule().strokeBorder(Design.ink(scheme).opacity(0.05), lineWidth: 1) }
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

#if os(iOS)
    private struct PhoneBackdrop: View {
        let header: Bool
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            // Undo the compression of thin material around the light/dark
            // canvas endpoint before compositing the bar's canvas tint.
            let gain = 3.0
            let shift = 0.5 - 0.5 / gain
            Rectangle().fill(.thinMaterial)
                .saturation(0.55)
                .brightness(scheme == .dark ? shift - 0.125 : 0.04 - shift)
                .contrast(gain)
                .overlay { BarCanvas(header: header) }
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private enum ProgressClearance: EnvironmentKey {
        static let defaultValue: CGFloat = 0
    }

    extension EnvironmentValues {
        var progressClearance: CGFloat {
            get { self[ProgressClearance.self] }
            set { self[ProgressClearance.self] = newValue }
        }
    }

    // Keep controls keyboard-safe. Extend the scroll view and backdrop to
    // the edges; the content margins count the system insets exactly once.
    struct ScrollStage<Header: View, Footer: View, Pages: View>: View {
        var tabDrag: TabDrag?
        var captureSpace: CGFloat = 0
        // Reserve a known control height before the first measurement so
        // newly mounted timer anchors start at their actual positions.
        var minimumHeaderHeight: CGFloat = 0
        var reservesFooter = false
        @ViewBuilder let header: () -> Header
        @ViewBuilder let footer: () -> Footer
        @ViewBuilder let pages: (CGSize) -> Pages
        @State private var top: CGFloat = 0
        @State private var bottom: CGFloat = 0
        @Environment(\.colorScheme) private var scheme
        @Environment(\.accessibilityReduceTransparency) private var opaque
        @Environment(\.colorSchemeContrast) private var contrast

        var body: some View {
            GeometryReader { safe in
                let top = max(minimumHeaderHeight, self.top)
                let above = safe.safeAreaInsets.top + top
                // A sheet stops at its action row. The keyboard and home
                // inset already constrain this geometry; don't add them twice.
                let below = reservesFooter ? 0 : safe.safeAreaInsets.bottom + bottom
                let visible = CGSize(width: safe.size.width, height: max(0, safe.size.height - top - bottom))
                pages(visible)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .environment(\.progressClearance, max(0, below - captureSpace))
                    .contentMargins(.top, above, for: .scrollContent)
                    .contentMargins(.bottom, below, for: .scrollContent)
                    .contentMargins(.top, above, for: .scrollIndicators)
                    .contentMargins(.bottom, below, for: .scrollIndicators)
                    .padding(.bottom, reservesFooter ? bottom : 0)
                    .ignoresSafeArea(.all, edges: reservesFooter ? .top : .vertical)
            }
            .background { Design.canvas(scheme).ignoresSafeArea(.container, edges: .vertical) }
            .overlay {
                if !opaque && contrast != .increased {
                    // Measure the container inset independently of the keyboard.
                    // Leave every pixel above the home area unmodified.
                    GeometryReader { safe in
                        let canvas = Design.canvas(scheme)
                        LinearGradient(colors: [canvas.opacity(0), canvas], startPoint: .top, endPoint: .bottom)
                            .frame(height: safe.safeAreaInsets.bottom)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                            .ignoresSafeArea(.container, edges: [.horizontal, .bottom])
                    }
                    .ignoresSafeArea(.keyboard, edges: .bottom)
                    .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .overlay(alignment: .top) {
                bar(header(), edge: .top)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { top = $0 }
                    .accessibilitySortPriority(1)
            }
            .overlay(alignment: .bottom) {
                bar(footer(), edge: .bottom)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bottom = $0 }
                    .accessibilitySortPriority(-1)
            }
        }

        private func bar(_ controls: some View, edge: Edge.Set) -> some View {
            VStack(spacing: 0) { controls }
                .frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true)
                .background {
                    if opaque || contrast == .increased {
                        Design.canvas(scheme)
                            .padding(.top, edge == .bottom ? captureSpace * (tabDrag?.frame[.progress] ?? 0) : 0)
                            .ignoresSafeArea(.container, edges: edge.union(.horizontal))
                    } else if edge == .top {
                        PhoneBackdrop(header: true)
                            .ignoresSafeArea(.container, edges: [.top, .horizontal])
                    }
                }
        }
    }

    // On iOS 17 a Form doesn't expose its scroll offset in SwiftUI. Read the
    // enclosing scroll view's actual inset, including the current header, so
    // pulling down midway through Settings or the timer never closes the page.
    struct ScrollTop: UIViewRepresentable {
        @Binding var atTop: Bool

        final class Reader: UIView {
            var changed: ((Bool) -> Void)?
            private var observation: NSKeyValueObservation?
            private var last: Bool?

            override func didMoveToWindow() {
                super.didMoveToWindow()
                observation = nil
                last = nil
                guard window != nil else { return }
                var parent = superview
                while let view = parent, !(view is UIScrollView) { parent = view.superview }
                guard let scroll = parent as? UIScrollView else { return }
                observation = scroll.observe(\.contentOffset, options: [.initial, .new]) { [weak self] scroll, _ in
                    let top = scroll.contentOffset.y <= -scroll.adjustedContentInset.top + 1
                    guard let self, top != last else { return }
                    last = top
                    DispatchQueue.main.async { [weak self] in
                        if self?.last == top { self?.changed?(top) }
                    }
                }
            }
        }

        func makeUIView(context: Context) -> Reader { Reader() }
        func updateUIView(_ reader: Reader, context: Context) {
            reader.changed = { if atTop != $0 { atTop = $0 } }
        }
    }
#endif

// Sheets reserve space for their own controls, independently of the plan.
struct ScrollSheet<Header: View, Footer: View, Content: View>: View {
    var horizontal: CGFloat = 20
    var vertical: CGFloat = 20
    var spacing: CGFloat = 8
    #if os(iOS)
    var viewportHeight: Binding<CGFloat>?
    var allowsScrollingHeader = false
    @State private var headerHeight: CGFloat = 0
    @State private var actionsHeight: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    #endif
    @ViewBuilder let header: () -> Header
    @ViewBuilder let footer: () -> Footer
    @ViewBuilder let content: () -> Content

    var body: some View {
        #if os(iOS)
            GeometryReader { safe in
                // With a landscape keyboard there may be room for only one
                // fixed bar. Keep the focused field mounted as actions move.
                let hasActions = Footer.self != EmptyView.self
                let rows: CGFloat = hasActions && typeSize.isAccessibilitySize ? 6 : 4
                let short = safe.size.height < rows * Design.mobileTarget + 2 * vertical
                let inset = short ? min(vertical, 6) : vertical
                let pinned = !short && hasActions
                // Measure the same controls in either position. Measuring the
                // empty overlay after moving the header would pin it again.
                let heading = header().onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                    if allowsScrollingHeader { headerHeight = $0 }
                }
                let scrollsHeader = allowsScrollingHeader && short &&
                    headerHeight + spacing + actionsHeight + 2 * inset > safe.size.height
                // Even when actions move into the scroll view, its bottom
                // edge stays above the keyboard for native focus scrolling.
                ScrollStage(reservesFooter: hasActions) {
                    if !scrollsHeader {
                        heading.padding(.horizontal, horizontal).padding(.top, inset).padding(.bottom, spacing)
                    }
                } footer: {
                    if pinned {
                        footer().padding(.horizontal, horizontal).padding(.top, spacing).padding(.bottom, inset)
                    }
                } pages: { visible in
                    ScrollView {
                        VStack(spacing: spacing) {
                            if scrollsHeader { heading.padding(.top, inset) }
                            content()
                            if !pinned {
                                footer().onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                                    if allowsScrollingHeader { actionsHeight = $0 }
                                }
                            }
                        }.padding(.horizontal, horizontal).padding(.bottom, pinned ? 0 : inset)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollDismissesKeyboard(.interactively)
                    // Use the stage's measurement directly. A preference
                    // from the scroll view can be reset by the bar overlays.
                    .onChange(of: visible.height, initial: true) { _, height in
                        viewportHeight?.wrappedValue = height
                    }
                }
            }
        #else
            // A sheet footer owns the entire action row, including the gaps.
            // Leave the planner's floating controls on their full-height stage.
            MacScrollStage(reservesFooter: Footer.self != EmptyView.self) {
                header().padding(.horizontal, horizontal).padding(.top, vertical).padding(.bottom, spacing)
                    .sheetFrame("header")
            } footer: {
                if Footer.self != EmptyView.self {
                    footer().padding(.horizontal, horizontal).padding(.top, spacing).padding(.bottom, vertical)
                        .sheetFrame("footer")
                }
            } pages: { _ in
                ScrollView {
                    content().padding(.horizontal, horizontal)
                        .padding(.bottom, Footer.self == EmptyView.self ? vertical : spacing)
                        .background { MacScrollDocument().frame(width: 1, height: 1) }
                }.scrollBounceBehavior(.basedOnSize).sheetFrame("viewport")
            }
        #endif
    }
}
