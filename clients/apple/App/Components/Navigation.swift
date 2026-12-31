import SwiftUI

struct NavigationItem {
    let title: String
    let symbol: String
    var hint: String?
    var count: Int = 0

    var name: String { count > 0 ? "\(title), \(count) open" : hint ?? title }
    var badge: String? { count > 0 ? (count > 999 ? "999+" : String(count)) : nil }
}

extension Destination {
    func navigationItem(inboxCount: Int) -> NavigationItem {
        NavigationItem(title: rawValue, symbol: symbol, count: self == .inbox ? inboxCount : 0)
    }
}

extension View {
    func navigationLabel(_ item: NavigationItem, selected: Bool?) -> some View {
        accessibilityLabel(selected == nil ? item.name : "Open \(item.name)")
            .help(item.name)
            .accessibilityAddTraits(selected == true ? .isSelected : [])
    }
}

#if os(macOS)
import AppKit

struct DesktopLayout {
    let sidebar: CGFloat
    let gutter: CGFloat
    let content: CGFloat
    let contentLeading: CGFloat
    var contentTrailing: CGFloat { contentLeading + content }

    init(width: CGFloat) {
        switch width {
        case ..<Design.sidebarThreshold: (sidebar, gutter) = (Design.railWidth, 16)
        case ..<Design.sidebarMedium: (sidebar, gutter) = (Design.sidebarWidth, 20)
        case ..<Design.sidebarWide: (sidebar, gutter) = (Design.sidebarMediumWidth, 28)
        default: (sidebar, gutter) = (Design.sidebarWideWidth, Design.desktopGutter)
        }
        content = max(0, min(Design.workspaceWidth, width - sidebar - 2 * gutter))
        contentLeading = sidebar + (width - sidebar - content) / 2
    }

    var narrow: Bool { content < Design.playerCompactWidth }
}

// Choose one treatment for the entire column. Measuring the longest name
// keeps short destinations aligned with both utilities when type grows.
enum SidebarPresentation {
    case rail, inline, stacked

    static let suggestions = "Suggestions"
    static let tracking: CGFloat = -0.5
    static let iconWidth: CGFloat = 22
    // Keep the hit region, hover fill and keyboard ring inside both insets.
    static let railTileWidth = min(52, Design.railWidth - 2 * Design.railInset)

    init(width: CGFloat, typeSize: DynamicTypeSize) {
        if width == Design.railWidth { self = .rail; return }
        guard typeSize.isAccessibilitySize else { self = .inline; return }
        let size = typeSize.desktopPointSize(Design.sidebarLabelSize)
        let font = NSFont(name: "GoogleSans-Regular", size: size) ?? .systemFont(ofSize: size)
        let name = (Self.suggestions as NSString).size(withAttributes: [.font: font, .kern: Self.tracking])
        let available = width - 4 * Design.sidebarInset - Self.iconWidth - Design.sidebarIconGap
        self = ceil(name.width) > available ? .stacked : .inline
    }

    var inset: CGFloat {
        switch self {
        case .rail: return Design.railInset
        case .inline: return Design.sidebarInset
        case .stacked: return 6
        }
    }
}

// Suggestions shares the destination columns and focus ring without taking
// selection. On the rail, the button and its visible tile share bounds.
struct SidebarButton: View {
    let item: NavigationItem
    let presentation: SidebarPresentation
    let selected: Bool?
    let selection: Namespace.ID
    let focus: FocusState<String?>.Binding
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var hovered = false
    private var focused: Bool { focus.wrappedValue == item.title }

    private var tile: RoundedRectangle { RoundedRectangle(cornerRadius: Design.sidebarRowRadius, style: .continuous) }
    private var tileWidth: CGFloat? { presentation == .rail ? SidebarPresentation.railTileWidth : nil }

    private var title: some View {
        Text(item.title)
            .font(typeSize.formFont(.custom("GoogleSans-Regular", size: Design.sidebarLabelSize),
                                    size: Design.sidebarLabelSize))
            .tracking(typeSize.isAccessibilitySize ? SidebarPresentation.tracking : 0)
            .lineLimit(1).fixedSize()
            #if FOCUS_SMOKE_TEST
            .anchorPreference(key: SidebarAnchors.self, value: .bounds) {
                [SidebarAnchors(presentation: presentation, part: .label(item.title), bounds: $0)]
            }
            #endif
    }

    private func badge(_ value: String) -> some View {
        Text(value).font(typeSize.formFont(Design.detailLabel, size: Design.metadata))
            .monospacedDigit().fixedSize()
            #if FOCUS_SMOKE_TEST
            .anchorPreference(key: SidebarAnchors.self, value: .bounds) {
                [SidebarAnchors(presentation: presentation, part: .badge(value), bounds: $0)]
            }
            #endif
    }

    private var icon: some View {
        Image(systemName: item.symbol).font(.system(size: Design.sidebarIconSize)).controlSymbol()
            .frame(width: SidebarPresentation.iconWidth)
    }

    @ViewBuilder private var label: some View {
        switch presentation {
        case .rail:
            icon
                #if FOCUS_SMOKE_TEST
                .anchorPreference(key: SidebarAnchors.self, value: .bounds) {
                    [SidebarAnchors(presentation: presentation, part: .icon(item.title), bounds: $0)]
                }
                #endif
        case .inline:
            HStack(spacing: Design.sidebarIconGap) {
                icon
                HStack(spacing: 0) {
                    title
                    Spacer(minLength: item.badge == nil ? 0 : Design.controlGap)
                    if let value = item.badge { badge(value) }
                }
            }
            .padding(.horizontal, Design.sidebarInset)
        case .stacked:
            VStack(spacing: 2) {
                icon
                HStack(alignment: .firstTextBaseline, spacing: Design.controlGap) {
                    title
                    if let value = item.badge { badge(value) }
                }
            }
            .padding(.vertical, 2)
        }
    }

    var body: some View {
        let accent = Design.focusSignal(scheme)
        Button(action: action) {
            label
            .foregroundStyle(selected == true ? accent : Design.muted(scheme))
            .frame(minWidth: tileWidth, maxWidth: tileWidth ?? .infinity, minHeight: Design.desktopTarget)
            .background {
                if selected == true {
                    tile.fill(accent.opacity(0.13)).frame(width: tileWidth)
                        .matchedGeometryEffect(id: "selected", in: selection)
                } else {
                    tile.fill(Design.selection(scheme)).frame(width: tileWidth)
                        .opacity(hovered ? 1 : 0)
                        .animation(reduced ? nil : Design.pressMotion, value: hovered)
                }
            }
        }
        .buttonStyle(Press(scale: 1, brighten: false))
        // The default activation-only focus policy excludes buttons when
        // macOS Keyboard Navigation is off. Make the sidebar a keyboard
        // selection surface and bind focus to each row's own focus node.
        .focusable(true, interactions: .edit)
        .focused(focus, equals: item.title)
        .focusEffectDisabled()
        .onKeyPress(keys: [.return, .space], phases: .down) { key in
            guard focused, key.modifiers.isEmpty else { return .ignored }
            action()
            return .handled
        }
        .overlay {
            if focused {
                tile.strokeBorder(accent, lineWidth: 2).frame(width: tileWidth).allowsHitTesting(false)
            }
        }
        .onHover { hovered = $0 }
        .navigationLabel(item, selected: selected)
        #if FOCUS_SMOKE_TEST
        .onReceive(ClockRenderProbe.previewSidebarHover) { hovered = $0 == item.title }
        .transformAnchorPreference(key: SidebarAnchors.self, value: .bounds) { anchors, bounds in
            anchors.append(SidebarAnchors(presentation: presentation, part: .row(item.title), bounds: bounds))
        }
        #endif
    }
}
#endif
