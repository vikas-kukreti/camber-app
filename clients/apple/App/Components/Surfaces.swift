import SwiftUI

// Composite once, inside the existing filtered bounds, after the blur and
// before any controls. The native backdrop retains scrolling and hit testing.
struct BarCanvas: View {
    @Environment(\.colorScheme) private var scheme
    #if os(macOS)
    @Environment(\.opaquePlan) private var opaque
    #if FOCUS_SMOKE_TEST
    @Environment(\.planTransparency) private var transparency
    #endif
    #endif

    var body: some View {
        let tint = Design.canvas(scheme).opacity(Double(Design.barCanvasPercent) / 100)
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

// A single stack switches axis without rebuilding its focusable children.
struct AdaptiveRow<Content: View>: View {
    var spacing: CGFloat = Design.groupActionGap
    var verticalSpacing: CGFloat? = nil
    var alignment: HorizontalAlignment = .leading
    var stacks = true
    @ViewBuilder let content: () -> Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = stacks && typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: alignment, spacing: verticalSpacing ?? spacing))
            : AnyLayout(HStackLayout(spacing: spacing))
        layout { content() }
    }
}

// The trailing accessory can be a disclosure or its own button. The caller
// owns interaction and identity so lazy lists can address each result.
struct DetailRow<Content: View, Trailing: View>: View {
    var disclosure = false
    @ViewBuilder let content: () -> Content
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        #if os(macOS)
        let stacks = !disclosure
        #else
        let stacks = false
        #endif
        AdaptiveRow(stacks: stacks) {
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
        .padding(.leading, disclosure ? 12 : 14).padding(.trailing, disclosure ? 12 : 8)
        .frame(minHeight: Design.controlTarget)
        #endif
    }
}

// Only ends of a group get outer corners; each item stays a separate row.
struct GroupedRowSurface: ViewModifier {
    let first: Bool
    let last: Bool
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
        let ordinary = hovered ? Design.selection(scheme) : Design.taskField(scheme)
        content
            .background(featured ? Design.featuredField(scheme) : ordinary, in: shape)
            .overlay {
                if featured { shape.fill(accent.opacity(hovered ? 0.07 : 0)).allowsHitTesting(false) }
                if selected { shape.strokeBorder(accent, lineWidth: 2).allowsHitTesting(false) }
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
