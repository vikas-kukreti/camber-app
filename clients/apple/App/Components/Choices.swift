import SwiftUI

// Native Picker semantics with a full-height menu label. Plain menu-style
// Pickers shrink the hit target to the height of the selected text.
struct ChoiceRow<Value: Hashable>: View {
    let label: String
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    @Environment(\.colorScheme) private var scheme
    #if os(iOS)
    @Environment(\.dynamicTypeSize) private var typeSize
    #endif

    var body: some View {
        Menu {
            Picker(label, selection: $selection) {
                ForEach(options, id: \.self) { value in Text(title(value)).tag(value) }
            }.labelsHidden().pickerStyle(.inline)
        } label: {
            #if os(macOS)
            HStack(spacing: Design.controlGap) {
                Text(label).foregroundStyle(Design.ink(scheme))
                Spacer(minLength: 4)
                Text(title(selection)).font(Design.detailLabel)
                Image(systemName: "chevron.down").font(.system(size: 12)).controlSymbol()
            }.foregroundStyle(Design.muted(scheme))
                .frame(minHeight: Design.desktopTarget).contentShape(Rectangle())
            #else
            let value = HStack(spacing: 5) {
                Text(title(selection))
                Image(systemName: "chevron.up.chevron.down").font(.caption).controlSymbol()
            }.foregroundStyle(Design.muted(scheme))
            Group {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(label).foregroundStyle(Design.ink(scheme))
                        value
                    }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                } else {
                    LabeledContent(label) { value }
                }
            }.frame(maxWidth: .infinity, minHeight: Design.mobileTarget, alignment: .leading)
                .contentShape(Rectangle())
            #endif
        }.controlMenu().accessibilityLabel(label).accessibilityValue(title(selection))
    }
}

struct DetailDisclosure: View {
    let title: String
    let symbol: String
    var expanded = false
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: Design.controlGap) {
                Image(systemName: symbol).controlSymbol()
                Text(title).multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: expanded ? "chevron.up" : "chevron.down").controlSymbol()
            }.frame(minHeight: Design.controlTarget).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(Design.focusSignal(scheme))
    }
}

struct PresetButton: View {
    let label: String
    let selected: Bool
    #if os(macOS)
    var keyboardSelectable = false
    #endif
    let choose: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    #if os(macOS)
    @FocusState private var focused: Bool
    #endif

    var body: some View {
        let button = Button(action: choose) {
            Text(label).font(typeSize.formFont(Design.actionLabel, size: Design.actionLabelSize))
                .frame(maxWidth: .infinity, minHeight: 38)
                #if os(macOS)
                .foregroundStyle(selected ? Design.canvas(scheme) : Design.ink(scheme))
                .background(selected ? Design.focusSignal(scheme) : Design.canvas(scheme), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(selected ? Color.clear : Design.edge(scheme)).allowsHitTesting(false)
                }
                #else
                .foregroundStyle(selected ? Color.white : Design.ink(scheme))
                .controlCapsule(selected ? Design.actionFill(scheme) : Design.canvas(scheme), scheme: scheme, primary: selected)
                #endif
                .frame(minHeight: Design.controlTarget)
        }.buttonStyle(Press()).accessibilityAddTraits(selected ? .isSelected : [])
        #if os(macOS)
        Group {
            if keyboardSelectable {
                button.keyboardActivation($focused, equals: true, action: choose)
            } else {
                button.focused($focused).focusEffectDisabled()
            }
        }.overlay {
            if focused {
                Capsule().strokeBorder(Design.focusSignal(scheme), lineWidth: 2)
                    .padding(.horizontal, -3).allowsHitTesting(false)
            }
        }
        #else
        button
        #endif
    }
}

struct DurationPresets: View {
    let label: String
    let options: [Int]
    let minutes: Int?
    let choose: (Int) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let columns = typeSize.isAccessibilitySize ? 2 : 4
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: columns)) {
            ForEach(options, id: \.self) { value in
                PresetButton(label: "\(value)m", selected: minutes == value) { choose(value) }
                    .accessibilityLabel("\(value) minutes")
            }
        }.accessibilityElement(children: .contain).accessibilityLabel(label)
    }
}

struct ChoiceSegments<Value: Hashable>: View {
    let label: String
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        #if os(macOS)
        let gap = Design.controlGap
        let vertical: CGFloat = 4
        #else
        let gap: CGFloat = 2
        let vertical = gap
        #endif
        AdaptiveRow(spacing: gap, verticalSpacing: vertical, alignment: .center) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                #if os(macOS)
                PresetButton(label: title(option), selected: selected) {
                    if !selected { selection = option }
                }
                #else
                Button { if !selected { selection = option } } label: {
                    Text(title(option)).font(Design.actionLabel)
                        .foregroundStyle(selected ? Color.white : Design.ink(scheme))
                        .frame(maxWidth: .infinity, minHeight: Design.controlTarget)
                        .background(selected ? Design.actionFill(scheme) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(Press()).accessibilityAddTraits(selected ? .isSelected : [])
                #endif
            }
        }
        #if os(iOS)
        .padding(3).cardSurface(Design.selection(scheme), radius: 12)
        #endif
        .accessibilityElement(children: .contain).accessibilityLabel(label)
    }
}
