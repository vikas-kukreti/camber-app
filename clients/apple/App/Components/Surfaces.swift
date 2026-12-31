import SwiftUI

// Composite once, inside the existing filtered bounds, after the blur and
// before any controls. The native backdrop retains scrolling and hit testing.
struct BarCanvas: View {
    var header = false
    @Environment(\.colorScheme) private var scheme
    #if os(macOS)
    @Environment(\.opaquePlan) private var opaque
    #if FOCUS_SMOKE_TEST
    @Environment(\.planTransparency) private var transparency
    #endif
    #endif

    var body: some View {
        let percent = header ? Design.headerCanvasPercent : Design.barCanvasPercent
        let tint = Design.canvas(scheme).opacity(Double(percent) / 100)
            .allowsHitTesting(false).accessibilityHidden(true)
        #if os(macOS)
        #if FOCUS_SMOKE_TEST
        if !opaque && transparency != .unshaded { tint }
        #else
        if !opaque { tint }
        #endif
        #else
        tint
        #endif
    }
}

extension View {
    func controlCapsule(_ fill: Color, scheme: ColorScheme, primary: Bool = false) -> some View {
        background(fill.opacity(primary ? 1 : 0.92), in: Capsule())
            .overlay {
                Capsule().strokeBorder(primary ? Color.clear : Design.edge(scheme), lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }

    func primaryCapsule(_ scheme: ColorScheme) -> some View {
        #if os(macOS)
        foregroundStyle(Design.canvas(scheme)).background(Design.focusSignal(scheme), in: Capsule())
        #else
        foregroundStyle(Color.white).background(Design.actionFill(scheme), in: Capsule())
        #endif
    }

    func floatingCapsule(focused: Bool = false) -> some View {
        background { FloatingPlanSurface() }
            .overlay {
                if focused { Capsule().strokeBorder(.tint).allowsHitTesting(false) }
            }
    }

    func fieldSurface(_ scheme: ColorScheme, focused: Bool? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: Design.fieldRadius)
        return background(Design.surface(scheme), in: shape)
            .overlay {
                if let focused {
                    shape.strokeBorder(focused ? Design.focusSignal(scheme) : Design.edge(scheme))
                        .allowsHitTesting(false)
                }
            }
    }

    func cardSurface(_ fill: Color, radius: CGFloat = Design.cardRadius) -> some View {
        background(fill, in: RoundedRectangle(cornerRadius: radius))
    }
}

#if os(macOS)
// Preserve the same two controls as their text grows. Measure the whole
// title/metadata block and the trailing action before deciding to stack.
private struct FittingRow: Layout {
    let spacing: CGFloat
    let verticalSpacing: CGFloat
    let centered: Bool

    private func frames(_ views: Subviews, width: CGFloat?) -> [CGRect] {
        guard let first = views.first else { return [] }
        let ideal = first.sizeThatFits(.unspecified)
        let trailing = views.dropFirst().first?.sizeThatFits(.unspecified)
        let total = ideal.width + (trailing.map { spacing + $0.width } ?? 0)
        let available = width.flatMap { $0.isFinite ? $0 : nil } ?? total
        let stacked = total > available
        // Transport controls share spare space, keeping room for both
        // reserved verbs. Let them use separate lines only as a last resort.
        if centered, let trailing {
            if stacked {
                return [CGRect(x: 0, y: 0, width: available, height: ideal.height),
                        CGRect(x: 0, y: ideal.height + verticalSpacing, width: available, height: trailing.height)]
            }
            let equal = (available - spacing) / 2
            let firstWidth = min(max(ideal.width, equal), available - spacing - trailing.width)
            let height = max(ideal.height, trailing.height)
            return [CGRect(x: 0, y: 0, width: firstWidth, height: height),
                    CGRect(x: firstWidth + spacing, y: 0, width: available - firstWidth - spacing, height: height)]
        }
        let room = stacked ? available : available - (total - ideal.width)
        let leading = first.sizeThatFits(.init(width: max(0, room), height: nil))
        guard let trailing else { return [CGRect(origin: .zero, size: leading)] }
        if stacked {
            return [CGRect(origin: .zero, size: leading),
                    CGRect(origin: CGPoint(x: 0, y: leading.height + verticalSpacing), size: trailing)]
        }
        let height = max(leading.height, trailing.height)
        return [CGRect(origin: CGPoint(x: 0, y: (height - leading.height) / 2), size: leading),
                CGRect(origin: CGPoint(x: available - trailing.width, y: (height - trailing.height) / 2), size: trailing)]
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        frames(subviews, width: proposal.width).reduce(CGRect.zero) { $0.union($1) }.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + frame.midX, y: bounds.minY + frame.midY),
                       anchor: .center, proposal: ProposedViewSize(frame.size))
        }
    }
}
#endif

// A single stack switches axis without rebuilding its focusable children.
struct AdaptiveRow<Content: View>: View {
    var spacing: CGFloat = Design.groupActionGap
    var verticalSpacing: CGFloat? = nil
    var alignment: HorizontalAlignment = .leading
    var stacks = true
    var measureFit = false
    @ViewBuilder let content: () -> Content
    @Environment(\.dynamicTypeSize) private var typeSize

    private var layout: AnyLayout {
        #if os(macOS)
        if stacks && measureFit && (typeSize.isAccessibilitySize || alignment == .center) {
            return AnyLayout(FittingRow(spacing: spacing, verticalSpacing: verticalSpacing ?? spacing,
                                        centered: alignment == .center))
        }
        #endif
        return stacks && typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: alignment, spacing: verticalSpacing ?? spacing))
            : AnyLayout(HStackLayout(spacing: spacing))
    }

    var body: some View {
        layout { content() }
    }
}

extension Design {
    static func detailRowInset(disclosure: Bool) -> CGFloat {
        #if os(macOS)
        groupInset
        #else
        disclosure ? 12 : 14
        #endif
    }
}

// The trailing accessory can be a disclosure or its own button. The caller
// owns interaction and identity so lazy lists can address each result.
struct DetailRow<Content: View, Trailing: View>: View {
    var disclosure = false
    var fixedAccessory = false
    @ViewBuilder let content: () -> Content
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        #if os(macOS)
        let stacks = !disclosure && !fixedAccessory
        #else
        let stacks = false
        #endif
        AdaptiveRow(stacks: stacks, measureFit: true) {
            VStack(alignment: .leading, spacing: 4) { content() }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            trailing()
        }
        #if os(macOS)
        .frame(minHeight: Design.desktopTarget)
        .padding(.horizontal, Design.groupInset).padding(.vertical, Design.groupVerticalInset)
        #else
        .padding(.vertical, disclosure ? 12 : 4)
        .padding(.leading, Design.detailRowInset(disclosure: disclosure)).padding(.trailing, disclosure ? 12 : 8)
        .frame(minHeight: Design.controlTarget)
        #endif
    }
}

// Draw into the existing gap without sizing the row or its hit region.
struct TaskSeparator: View {
    var titleInset: CGFloat = Design.groupInset
    var gap: CGFloat = Design.rowGap
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var displayScale

    private var color: Color {
        #if os(iOS)
        Design.divider(scheme)
        #else
        Design.taskSeparator(scheme)
        #endif
    }

    var body: some View {
        Rectangle().fill(color, style: FillStyle(antialiased: false))
            .frame(height: 1 / displayScale)
            .padding(.leading, titleInset).padding(.trailing, Design.groupInset)
            .offset(y: gap / 2)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

// Keep the original contours for interaction feedback and Up next.
struct GroupedRowSurface: ViewModifier {
    let first: Bool
    let last: Bool
    var titleInset: CGFloat = Design.groupInset
    var hovered = false
    var selected = false
    var featured = false
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let top = featured ? Design.bannerRadius : first ? Design.rowOuter : Design.rowInner
        let bottom = featured ? Design.bannerRadius : last ? Design.rowOuter : Design.rowInner
        let shape = UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom,
                                           bottomTrailingRadius: bottom, topTrailingRadius: top)
        let accent = featured ? Design.featuredSignal(scheme) : Design.focusSignal(scheme)
        let ordinary = hovered ? Design.selection(scheme) : Color.clear
        content
            .background(featured ? Design.featuredField(scheme) : ordinary, in: shape)
            .overlay {
                if featured { shape.fill(accent.opacity(hovered ? 0.07 : 0)).allowsHitTesting(false) }
                if selected { shape.strokeBorder(accent, lineWidth: 2).allowsHitTesting(false) }
            }
            .overlay(alignment: .bottom) {
                if !featured && !last { TaskSeparator(titleInset: titleInset) }
            }
    }
}

struct RoundActionIcon: View {
    var symbol = "play.fill"
    var font: Font = .system(size: 13)
    var target = Design.controlTarget
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Image(systemName: symbol).font(font)
            .foregroundStyle(Design.taskPlayInk(scheme))
            .frame(width: 36, height: 36)
            .background(Design.taskPlay(scheme), in: Circle())
            .frame(width: target, height: target)
    }
}
