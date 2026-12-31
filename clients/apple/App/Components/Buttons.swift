import SwiftUI

struct Press: ButtonStyle {
    var scale: CGFloat = 0.98
    var brighten = true
    @Environment(\.accessibilityReduceMotion) private var reduced

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed && !reduced ? scale : 1)
            .opacity(configuration.isPressed ? 0.76 : 1)
            .animation(reduced ? nil : Design.pressMotion, value: configuration.isPressed)
            #if os(macOS)
                .modifier(MacHover(brighten: brighten))
            #endif
    }
}

extension View {
    // Keep symbols inside fixed targets as adjacent text grows.
    func controlSymbol() -> some View { fontWeight(.light).dynamicTypeSize(...DynamicTypeSize.xxxLarge) }

    func controlTarget() -> some View {
        frame(width: Design.controlTarget, height: Design.controlTarget).contentShape(Rectangle())
    }

    func formAction(primary: Bool = false) -> some View {
        buttonStyle(FormAction(primary: primary))
    }

    func controlMenu() -> some View {
        #if os(macOS)
        menuStyle(.button).buttonStyle(Press()).menuIndicator(.hidden)
        #else
        buttonStyle(.plain).menuOrder(.fixed)
        #endif
    }
}

struct ControlLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label { configuration.title } icon: { configuration.icon.controlSymbol() }
            .labelStyle(.titleAndIcon)
    }
}

#if os(iOS)
// Match the phone's plain date outline and calendar-plus, without a filled
// title strip or a second, overlapping badge at small sizes.
struct PhoneCalendarSymbol: View {
    var schedule = false

    var body: some View {
        let unit = Design.mobileIcon / 24
        Path { path in
            path.addRoundedRect(in: CGRect(x: 3, y: 5, width: 18, height: 16),
                                cornerSize: CGSize(width: 3.5, height: 3.5))
            path.move(to: CGPoint(x: 3, y: 10))
            path.addLine(to: CGPoint(x: 21, y: 10))
            for x: CGFloat in [8, 16] {
                path.move(to: CGPoint(x: x, y: 3))
                path.addLine(to: CGPoint(x: x, y: 7))
            }
            if schedule {
                path.move(to: CGPoint(x: 9.5, y: 15.5))
                path.addLine(to: CGPoint(x: 14.5, y: 15.5))
                path.move(to: CGPoint(x: 12, y: 13))
                path.addLine(to: CGPoint(x: 12, y: 18))
            }
        }.applying(CGAffineTransform(scaleX: unit, y: unit))
            .stroke(style: StrokeStyle(lineWidth: 1.4 * unit, lineCap: .round, lineJoin: .round))
            .frame(width: Design.mobileIcon, height: Design.mobileIcon)
    }
}
#endif

// Menus and buttons use the same unboxed glyph and hit region. Inherit the
// surrounding font unless a surface specifies a size.
struct ControlIcon: View {
    let symbol: String
    var font: Font?

    var body: some View {
        #if os(iOS)
        if symbol == "calendar" || symbol == "calendar.badge.plus" {
            PhoneCalendarSymbol(schedule: symbol == "calendar.badge.plus").controlTarget()
        } else { nativeIcon }
        #else
        nativeIcon
        #endif
    }

    private var nativeIcon: some View {
        Group {
            if let font { Image(systemName: symbol).font(font) }
            else { Image(systemName: symbol) }
        }.controlSymbol().controlTarget()
    }
}

struct IconButton: View {
    let label: String
    let symbol: String
    var font: Font?
    var hint: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) { ControlIcon(symbol: symbol, font: font) }
            .buttonStyle(Press()).accessibilityLabel(label).help(hint ?? label)
    }
}

struct CompletionButton: View {
    let name: String
    let done: Bool
    var font: Font = .title2
    let action: () -> Void

    var body: some View {
        IconButton(label: (done ? "Reopen " : "Complete ") + name,
                   symbol: done ? "checkmark.circle" : "circle", font: font, action: action)
    }
}

// SF Symbols' ellipsis uses heavy dots even at light weight. Share the
// same face with the moving player so Menu styling cannot change its size.
struct OverflowIcon: View {
    var body: some View {
        HStack(spacing: 4.5) {
            ForEach(0..<3, id: \.self) { _ in Circle().frame(width: 2.6, height: 2.6) }
        }.frame(width: Design.mobileIcon, height: Design.mobileIcon).accessibilityHidden(true)
    }
}

struct BackToPlan: View {
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            Label(Design.backToPlan, systemImage: "chevron.down")
                .labelStyle(ControlLabelStyle())
                .font(typeSize.formFont(Design.actionLabel, size: Design.actionLabelSize))
                .foregroundStyle(Design.muted(scheme))
                .frame(minHeight: Design.controlTarget).contentShape(Rectangle())
        }.buttonStyle(Press())
    }
}

struct PageControls: View {
    let previous: String
    let next: String
    var canAdvance = true
    let browse: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            IconButton(label: previous, symbol: "chevron.backward") { browse(-1) }
            IconButton(label: next, symbol: "chevron.forward") { browse(1) }
                .disabled(!canAdvance).opacity(canAdvance ? 1 : 0.3)
        }
    }
}

private struct FormAction: ButtonStyle {
    let primary: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(typeSize.formFont(Design.actionLabel, size: Design.actionLabelSize))
            #if os(macOS)
            .foregroundStyle(primary && enabled ? Design.canvas(scheme) : Design.muted(scheme))
            .padding(.horizontal, primary ? 20 : 0)
            .frame(minWidth: Design.desktopTarget, minHeight: Design.desktopTarget)
            .background(primary ? (enabled ? Design.focusSignal(scheme) : Design.surface(scheme)) : Color.clear, in: Capsule())
            .opacity(configuration.isPressed ? 0.76 : 1)
            .modifier(MacHover())
            #else
            .foregroundStyle(primary && enabled ? Color.white : Design.muted(scheme))
            .padding(.horizontal, primary ? 14 : 0)
            .padding(.vertical, 7)
            .background(primary ? (enabled ? Design.actionFill(scheme) : Design.canvas(scheme)) : Color.clear, in: Capsule())
            .frame(minWidth: Design.controlTarget, minHeight: Design.controlTarget)
            #endif
            .contentShape(Rectangle())
    }
}
