import SwiftUI

private struct PlanMaterial<S: InsettableShape>: ViewModifier {
    let color: Color
    let shape: S
    let tint: Double
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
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
            content.background(color, in: shape)
        #endif
    }
}

extension View {
    func planMaterial<S: InsettableShape>(_ color: Color, in shape: S, tint: Double = 0.32) -> some View {
        modifier(PlanMaterial(color: color, shape: shape, tint: tint))
    }
}

#if os(iOS)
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
                let above = safe.safeAreaInsets.top + top
                let below = safe.safeAreaInsets.bottom + bottom
                let visible = CGSize(width: safe.size.width, height: max(0, safe.size.height - top - bottom))
                pages(visible)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .environment(\.progressClearance, max(0, below - captureSpace))
                    .contentMargins(.top, above, for: .scrollContent)
                    .contentMargins(.bottom, below, for: .scrollContent)
                    .contentMargins(.top, above, for: .scrollIndicators)
                    .contentMargins(.bottom, below, for: .scrollIndicators)
                    .ignoresSafeArea(.all, edges: .vertical)
            }
            .background { Design.canvas(scheme).ignoresSafeArea(.container, edges: .vertical) }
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

        @ViewBuilder private func backdrop(_ edge: Edge.Set) -> some View {
            let canvas = Design.canvas(scheme)
            if opaque || contrast == .increased {
                canvas
            } else {
                // Thin material adds a gray wash even over a blank canvas.
                // Offset that bias on the live backdrop alone. Scrolling
                // content stays blurred and the controls above stay sharp.
                Rectangle().fill(.thinMaterial)
                    .brightness(scheme == .dark ? -0.125 : 0.04)
                    .overlay { canvas.opacity(0.36) }
                    .mask {
                        // Mirror the short fade at the list-facing edges.
                        VStack(spacing: 0) {
                            if edge == .top { Color.black }
                            LinearGradient(colors: [.clear, .black],
                                           startPoint: edge == .top ? .bottom : .top,
                                           endPoint: edge == .top ? .top : .bottom)
                                .frame(height: 12)
                            if edge == .bottom { Color.black }
                        }
                    }
            }
        }

        private func bar(_ controls: some View, edge: Edge.Set) -> some View {
            VStack(spacing: 0) { controls }
                .frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true)
                .background {
                    // Move only the upper boundary. The bottom still covers
                    // the home indicator, and scroll insets stay page-local.
                    backdrop(edge)
                        .padding(.top, edge == .bottom ? captureSpace * (tabDrag?.frame[.progress] ?? 0) : 0)
                        .ignoresSafeArea(.container, edges: edge)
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
    @ViewBuilder let header: () -> Header
    @ViewBuilder let footer: () -> Footer
    @ViewBuilder let content: () -> Content

    var body: some View {
        #if os(iOS)
            GeometryReader { safe in
                // With a landscape keyboard there may be room for only one
                // fixed bar. Keep the focused field mounted as actions move.
                let short = safe.size.height < 4 * Design.mobileTarget + 2 * vertical
                let inset = short ? min(vertical, 6) : vertical
                let pinned = !short && Footer.self != EmptyView.self
                ScrollStage {
                    header().padding(.horizontal, horizontal).padding(.top, inset).padding(.bottom, spacing)
                } footer: {
                    if pinned {
                        footer().padding(.horizontal, horizontal).padding(.top, spacing).padding(.bottom, inset)
                    }
                } pages: { _ in
                    ScrollView {
                        VStack(spacing: spacing) {
                            content()
                            if !pinned { footer() }
                        }.padding(.horizontal, horizontal).padding(.bottom, pinned ? 0 : inset)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollDismissesKeyboard(.interactively)
                }
            }
        #else
            MacScrollStage {
                header().padding(.horizontal, horizontal).padding(.top, vertical).padding(.bottom, spacing)
            } footer: {
                if Footer.self != EmptyView.self {
                    footer().padding(.horizontal, horizontal).padding(.top, spacing).padding(.bottom, vertical)
                }
            } pages: { _ in
                ScrollView {
                    content().padding(.horizontal, horizontal)
                        .padding(.bottom, Footer.self == EmptyView.self ? vertical : spacing)
                }.scrollBounceBehavior(.basedOnSize)
            }
        #endif
    }
}
