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
    // The stage already filters the list. Keep these shapes and their
    // contents in front of that single pass, including the moving selection.
    struct FloatingPlanSurface: View {
        @Environment(\.colorScheme) private var scheme
        @Environment(\.accessibilityReduceTransparency) private var opaque
        @Environment(\.colorSchemeContrast) private var contrast

        var body: some View {
            Capsule().fill(Design.surface(scheme).opacity(opaque || contrast == .increased ? 1 : 0.60))
                .overlay { Capsule().strokeBorder(Design.ink(scheme).opacity(0.05), lineWidth: 1) }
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

        @ViewBuilder private var backdrop: some View {
            if opaque || contrast == .increased {
                Design.canvas(scheme)
            } else {
                // SwiftUI's live material shifts the canvas to ~32/255 or
                // ~245/255 and retains about a third of the source contrast.
                // Undo that compression around the corresponding endpoint.
                // Only the two strips are filtered, never the controls.
                let gain = 3.0
                let shift = 0.5 - 0.5 / gain
                Rectangle().fill(.thinMaterial)
                    .saturation(0.55)
                    .brightness(scheme == .dark ? shift - 0.125 : 0.04 - shift)
                    .contrast(gain)
            }
        }

        private func bar(_ controls: some View, edge: Edge.Set) -> some View {
            VStack(spacing: 0) { controls }
                .frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true)
                .background {
                    // Move only the upper boundary. The bottom still covers
                    // the home indicator, and scroll insets stay page-local.
                    backdrop
                        .padding(.top, edge == .bottom ? captureSpace * (tabDrag?.frame[.progress] ?? 0) : 0)
                        .ignoresSafeArea(.container, edges: edge.union(.horizontal))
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
