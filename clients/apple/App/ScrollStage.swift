import SwiftUI

#if os(iOS)
    // Keep the controls in the keyboard-safe region. Only the scrolling layer
    // extends to the screen/sheet edges. Its margins include the system insets
    // exactly once (the keyboard replaces the home indicator).
    struct ScrollStage<Header: View, Footer: View, Pages: View>: View {
        @ViewBuilder let header: () -> Header
        @ViewBuilder let footer: () -> Footer
        @ViewBuilder let pages: (CGSize) -> Pages
        @State private var top: CGFloat = 0
        @State private var bottom: CGFloat = 0
        @Environment(\.colorScheme) private var scheme
        @Environment(\.accessibilityReduceTransparency) private var opaque

        var body: some View {
            GeometryReader { safe in
                let above = safe.safeAreaInsets.top + top
                let below = safe.safeAreaInsets.bottom + bottom
                let visible = CGSize(width: safe.size.width, height: max(0, safe.size.height - top - bottom))
                pages(visible)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentMargins(.top, above, for: .scrollContent)
                    .contentMargins(.bottom, below, for: .scrollContent)
                    .contentMargins(.top, above, for: .scrollIndicators)
                    .contentMargins(.bottom, below, for: .scrollIndicators)
                    .ignoresSafeArea(.all, edges: .vertical)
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
                .background(Design.canvas(scheme).opacity(opaque ? 1 : 0.8), ignoresSafeAreaEdges: edge)
                .background(.regularMaterial, ignoresSafeAreaEdges: edge)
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

// Sheets share the same scrolling and keyboard behavior, including when
// switching detents. Keep the Mac window's original stacked layout.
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
            VStack(alignment: .leading, spacing: spacing) {
                header()
                ScrollView { content() }.scrollBounceBehavior(.basedOnSize)
                footer()
            }.padding(.horizontal, horizontal).padding(.vertical, vertical)
        #endif
    }
}
