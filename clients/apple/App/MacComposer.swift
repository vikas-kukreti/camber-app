#if os(macOS)
import SwiftUI

// Keep the original destination even when the user changes the date in the
// card. Explicit choices override only the corresponding parsed title fields.
@Observable
final class MacCaptureDraft {
    let source: String
    var title = ""
    var day: String?
    var time: Int?
    var timeEdited = false
    var rule: String?
    var estimate: String?
    var notes = ""
    var steps = ""
    var saving = false

    init(source: String) { self.source = source }

    var minutes: Int? {
        guard let estimate else { return nil }
        let value = estimate.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return 0 }
        guard let number = Int(value), (1...1440).contains(number) else { return nil }
        return number
    }

    var schedulePreview: Item {
        var item = Store.parseCapture(title, day: source)
        if let day { item.day = day }
        if timeEdited { item.minute = time }
        if let rule { item.repeat = rule }
        if item.day.isEmpty { item.moveToInbox() }
        if estimate != nil { item.minutes = minutes ?? 0 }
        return item
    }

    var task: Item {
        var item = schedulePreview
        item.notes = notes
        item.subtasks = steps.split(whereSeparator: \.isNewline).map { Subtask(title: String($0)) }
        return item.cleaned
    }

    func schedule(_ value: String) {
        day = value
        if value.isEmpty {
            time = nil
            timeEdited = true
            rule = "none"
        }
    }

    func setTime(_ value: Int?) {
        if value != nil && task.day.isEmpty { day = Date.now.day }
        time = value
        timeEdited = true
    }

    func setRepeat(_ value: String) {
        if value != "none" && task.day.isEmpty { day = Date.now.day }
        rule = value
    }

    func reset() {
        title = ""
        day = nil
        time = nil
        timeEdited = false
        rule = nil
        estimate = nil
        notes = ""
        steps = ""
    }
}

// Keep the controls mounted when a large label needs a second line.
private struct ComposerChoices: Layout {
    private func frames(_ views: Subviews, width: CGFloat) -> [CGRect] {
        var point = CGPoint.zero
        var bottom: CGFloat = 0
        return views.map { view in
            let size = view.sizeThatFits(.unspecified)
            if point.x > 0 && point.x + size.width > width {
                point = CGPoint(x: 0, y: bottom)
            }
            let rect = CGRect(origin: point, size: size)
            point.x = rect.maxX + Design.controlGap
            bottom = max(bottom, rect.maxY)
            return rect
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        let rects = frames(subviews, width: width ?? .infinity)
        let bounds = rects.reduce(CGRect.zero) { $0.union($1) }
        return CGSize(width: width ?? bounds.width, height: bounds.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, rect) in zip(subviews, frames(subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + rect.minX, y: bounds.minY + rect.minY),
                       proposal: ProposedViewSize(rect.size))
        }
    }
}

private extension View {
    @MainActor @ViewBuilder func composerFrame(_ key: String) -> some View {
        #if FOCUS_SMOKE_TEST
        onGeometryChange(for: CGRect.self) { $0.frame(in: .named("composerWindow")) } action: {
            ClockRenderProbe.composerFrames[key] = $0
        }
        #else
        self
        #endif
    }
}

struct MacComposer: View {
    enum Panel: String, CaseIterable { case date, estimate, details }
    let store: Store
    @Bindable var draft: MacCaptureDraft
    let label: String
    let focused: FocusState<Bool>.Binding
    let choiceFocus: FocusState<Panel?>.Binding
    @Binding var panel: Panel?
    let dismiss: () -> Void
    let escape: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AccessibilityFocusState private var voiceFocus: Bool
    @FocusState private var field: Field?
    @FocusState private var presetFocus: String?
    enum Field { case notes, steps, minutes }
    @State private var optionsHeight: CGFloat = 1
    @State private var error = ""
    @State private var review: Item?
    @State private var repeatEntry = false

    private var signal: Color { Design.focusSignal(scheme) }
    private var muted: Color { Design.muted(scheme) }
    private var neutral: Color { scheme == .dark ? Design.selection(scheme) : Design.surface(scheme) }
    private var blank: Bool { draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var tomorrow: String { Calendar.current.date(byAdding: .day, value: 1, to: .now)!.day }
    private var font: Font { typeSize.formFont(Design.detailLabel, size: Design.metadata) }

    private func submit(again: Bool) {
        guard !blank, !draft.saving else { return }
        if draft.estimate != nil && draft.minutes == nil {
            #if FOCUS_SMOKE_TEST
            ClockRenderProbe.rejectedEstimates += 1
            print("Composer rejected invalid estimate:", draft.estimate as Any)
            #endif
            panel = .estimate
            field = .minutes
            return
        }
        let task = draft.task
        if task.nameTooLong { error = Design.shortenTitle; return }
        if let issue = task.contentError { panel = .details; error = issue; return }
        if task.needsDateReview {
            repeatEntry = again
            review = task
        } else {
            save(task, again: again)
        }
    }

    private func save(_ task: Item, again: Bool) {
        guard !draft.saving else { return }
        #if FOCUS_SMOKE_TEST
        print("Composer submit: source", draft.source, "day", task.day, "minutes", task.minutes,
              "notes length", task.notes.count, "steps", task.subtasks.count, "again", again)
        #endif
        draft.saving = true
        store.save(task, failure: { message in
            draft.saving = false
            error = message
        }) {
            draft.saving = false
            draft.reset()
            if task.day != draft.source { store.destination(task.day) }
            if again {
                panel = nil
                focused.wrappedValue = true
                voiceFocus = true
            } else { dismiss() }
        }
    }

    private var name: some View {
        HStack(spacing: Design.controlGap) {
            TextField(label, text: $draft.title, prompt: Text(""))
                .textFieldStyle(.plain).focused(focused)
                .accessibilityLabel(label).accessibilityFocused($voiceFocus)
                .accessibilityHint("Return adds a task and keeps this window open.")
                .onSubmit { submit(again: true) }
                .overlay(alignment: .leading) {
                    if draft.title.isEmpty {
                        Text(Design.titleHint).foregroundStyle(muted).lineLimit(1)
                            .minimumScaleFactor(0.8).allowsHitTesting(false).accessibilityHidden(true)
                            .composerFrame("prompt")
                    }
                }
                .font(.custom("GoogleSans-Regular", fixedSize: typeSize.desktopPointSize(18)))
                .frame(maxWidth: .infinity, minHeight: Design.desktopTarget)
                .background {
                    Color.clear.contentShape(Rectangle()).onTapGesture { focused.wrappedValue = true }
                        .accessibilityHidden(true)
                }
                .composerFrame("name")
            Button { submit(again: false) } label: {
                Image(systemName: "arrow.up").font(.system(size: 19)).controlSymbol()
                    .foregroundStyle(Design.canvas(scheme))
                    .frame(width: 36, height: 36).background(signal, in: Circle())
                    .opacity(blank || draft.saving ? 0.42 : 1).controlTarget()
            }.accessibilityLabel(Design.addTask).help("Add task and close (⌘Return)")
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(blank).composerFrame("submit")
        }
    }

    @ViewBuilder private func chip(_ text: String, symbol: String? = nil, panel: Panel? = nil,
                                   selected: Bool, action: @escaping () -> Void) -> some View {
        let hasFocus = panel.map { choiceFocus.wrappedValue == $0 } ?? (presetFocus == text)
        let button = Button(action: action) {
            HStack(spacing: 6) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 15)).controlSymbol()
                        .frame(width: 17).accessibilityHidden(true)
                }
                Text(text).lineLimit(1)
            }.fixedSize().padding(.horizontal, 11).padding(.vertical, 4)
                .frame(minWidth: Design.desktopTarget, minHeight: 30)
                .foregroundStyle(selected ? signal : muted)
                .background(selected ? signal.opacity(0.11) : neutral, in: Capsule())
                .overlay {
                    if hasFocus {
                        Capsule().strokeBorder(signal, lineWidth: 2).padding(-3).allowsHitTesting(false)
                    }
                }
                .frame(minHeight: Design.desktopTarget)
                .contentShape(Rectangle())
        }.accessibilityAddTraits(selected ? .isSelected : [])
        if let panel {
            button.keyboardActivation(choiceFocus, equals: panel, action: action)
        } else {
            button.focused($presetFocus, equals: text).focusEffectDisabled()
        }
    }

    private func choices(_ item: Item) -> some View {
        let date = item.day == tomorrow ? "Tomorrow" : item.dateLabel
        let duration = item.minutes == 0 ? "Estimate" : "\(item.minutes)m"
        return ComposerChoices {
            ForEach(Panel.allCases, id: \.self) { option in
                let title = option == .date ? date : option == .estimate ? duration : "Details"
                let symbol = option == .date ? "calendar" : option == .estimate ? "clock" : "checklist"
                let toggle = {
                    panel = panel == option ? nil : option
                    if panel == nil { focused.wrappedValue = true }
                }
                chip(title, symbol: symbol, panel: option, selected: panel == option, action: toggle)
                .accessibilityLabel(option == .date ? "Date, \(title)" : option == .estimate ? "Estimate, \(duration)" : title)
                .accessibilityValue(panel == option ? "Expanded" : "Collapsed")
                .composerFrame(option.rawValue)
            }
        }
        #if FOCUS_SMOKE_TEST
        .onChange(of: date, initial: true) { _, value in ClockRenderProbe.composerDateLabel = value }
        #endif
    }

    private func fieldBox<Content: View>(_ label: String, active: Bool = false, inset: CGFloat = 8,
                                         @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).foregroundStyle(muted)
            content().padding(.horizontal, inset)
                .frame(maxWidth: .infinity, minHeight: Design.desktopTarget, alignment: .leading)
                .background(neutral, in: RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(active ? signal : Design.edge(scheme), lineWidth: active ? 2 : 1)
                        .allowsHitTesting(false)
                }
                .composerFrame(label)
        }
    }

    private func schedule(_ item: Item) -> some View {
        let today = Date.now.day
        let tomorrow = self.tomorrow
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        return VStack(alignment: .leading, spacing: 8) {
            ComposerChoices {
                chip("Today", selected: item.day == today) { draft.schedule(today) }
                chip("Tomorrow", selected: item.day == tomorrow) { draft.schedule(tomorrow) }.composerFrame("tomorrow")
                chip(Design.inbox, selected: item.day.isEmpty) { draft.schedule("") }.composerFrame("inbox")
            }
            layout {
                fieldBox("Date") {
                    MacDayPicker(selection: Binding(
                        get: { Date.localDay.date(from: draft.schedulePreview.day) ?? .now },
                        set: { draft.schedule($0.day) }
                    ), inbox: item.day.isEmpty, clear: { draft.schedule("") })
                }
                fieldBox("Time") {
                    if let minute = item.minute {
                        HStack(spacing: 0) {
                            DatePicker("Time", selection: Binding(get: {
                                Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: .now) ?? .now
                            }, set: {
                                let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
                                draft.setTime((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
                            }), displayedComponents: .hourAndMinute)
                            .labelsHidden().datePickerStyle(.field).fixedSize()
                            IconButton(label: "Clear time", symbol: "xmark.circle") { draft.setTime(nil) }
                        }
                    } else {
                        Button { draft.setTime(540) } label: {
                            HStack { Text("Anytime"); Spacer(); Image(systemName: "clock").controlSymbol() }
                                .frame(minHeight: Design.desktopTarget)
                        }.accessibilityLabel("Set time")
                    }
                }
                fieldBox("Repeat") {
                    Menu {
                        ForEach(Item.repeatOptions, id: \.self) { rule in
                            Button { draft.setRepeat(rule) } label: {
                                if item.repeat == rule { Label(Item.repeatLabel(rule), systemImage: "checkmark") }
                                else { Text(Item.repeatLabel(rule)) }
                            }
                        }
                    } label: {
                        HStack {
                            Text(item.repeat == "none" ? "Never" : Item.repeatLabel(item.repeat))
                            Spacer(minLength: 2)
                            Image(systemName: "chevron.down").controlSymbol()
                        }.frame(minHeight: Design.desktopTarget)
                    }.controlMenu().accessibilityLabel("Repeat").accessibilityValue(Item.repeatLabel(item.repeat))
                }
            }
        }
    }

    private func estimate(_ item: Item) -> some View {
        let invalid = draft.estimate != nil && draft.minutes == nil
        let value = Binding(get: { draft.estimate ?? (item.minutes > 0 ? String(item.minutes) : "") },
                            set: { draft.estimate = $0 })
        return VStack(alignment: .leading, spacing: 8) {
            ComposerChoices {
                ForEach([0] + Design.presets, id: \.self) { minutes in
                    chip(minutes == 0 ? "None" : "\(minutes)m", selected: !invalid && item.minutes == minutes) {
                        draft.estimate = minutes == 0 ? "" : String(minutes)
                        panel = nil
                        focused.wrappedValue = true
                    }.composerFrame("preset-\(minutes)")
                }
            }
            fieldBox("Custom minutes", active: field == .minutes) {
                TextField("Custom minutes", text: value, prompt: Text("1–1,440"))
                    .textFieldStyle(.plain).focused($field, equals: .minutes)
                    .accessibilityHint(invalid ? Design.durationRange : "")
                    .onSubmit {
                        if !invalid { panel = nil; focused.wrappedValue = true }
                    }
            }
            if invalid {
                Text(Design.durationRange).foregroundStyle(Design.danger(scheme)).composerFrame("estimateError")
            }
        }
    }

    private func multiline(_ label: String, text: Binding<String>, input: Field, lines: Int) -> some View {
        fieldBox(label, active: field == input, inset: 5) {
            // Use an invisible copy to measure wrapping. The native editor
            // keeps Return, undo and scrolling after the field reaches its cap.
            Text(text.wrappedValue + " ").lineLimit(lines...7).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 5).hidden()
                .accessibilityHidden(true)
                .overlay {
                    TextEditor(text: text).font(font).scrollContentBackground(.hidden)
                        .scrollIndicators(.never).multilineTextAlignment(.leading)
                        .focused($field, equals: input).accessibilityLabel(label)
                        .overlay(alignment: .topLeading) {
                            if input == .steps && text.wrappedValue.isEmpty {
                                Text("One step per line").foregroundStyle(muted)
                                    .composerFrame("stepsPrompt").padding(.leading, 5)
                                    .allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                }.padding(.vertical, 10)
        }
    }

    @ViewBuilder private func options(_ panel: Panel, item: Item) -> some View {
        switch panel {
        case .date: schedule(item)
        case .estimate: estimate(item)
        case .details:
            VStack(spacing: 8) {
                multiline("Notes", text: $draft.notes, input: .notes, lines: 2)
                multiline("Subtasks", text: $draft.steps, input: .steps, lines: 3)
            }
            .task {
                // Wait until AppKit has installed the editor and finished
                // handling the mouse-up or key press on the Details chip.
                await Task.yield()
                guard !Task.isCancelled, self.panel == .details else { return }
                field = .notes
            }
        }
    }

    private var card: some View {
        let item = draft.schedulePreview
        let shape = RoundedRectangle(cornerRadius: 20)
        return VStack(alignment: .leading, spacing: 0) {
            name.padding(.trailing, 13).padding(.bottom, 2)
            choices(item).padding(.trailing, 20)
            if item.minute != nil || item.repeat != "none" {
                Text([item.timeRange, item.repeat == "none" ? nil : Item.repeatLabel(item.repeat)]
                    .compactMap { $0 }.joined(separator: " · "))
                    .foregroundStyle(muted).padding(.trailing, 20)
            }
            if let panel {
                Design.edge(scheme).frame(height: 1).padding(.trailing, 20).padding(.top, 7)
                ScrollView {
                    options(panel, item: item)
                        .id(panel)
                        .padding(.vertical, 9).padding(.trailing, 20)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { optionsHeight = $0 }
                }.frame(maxHeight: optionsHeight).scrollBounceBehavior(.basedOnSize)
                    .composerFrame("options")
            }
        }
        .padding(.leading, 20).padding(.top, 13).padding(.bottom, 11)
        .font(font).buttonStyle(Press()).foregroundStyle(Design.ink(scheme))
        .background {
            shape.fill(scheme == .dark ? Design.surface(scheme) : Design.canvas(scheme))
                .shadow(color: .black.opacity(0.11), radius: 23, y: 14)
                .onTapGesture { }
                .accessibilityHidden(true)
        }
        .overlay { shape.strokeBorder(Design.edge(scheme)).allowsHitTesting(false) }
        .contentShape(shape).disabled(draft.saving)
        .animation(reduced ? nil : Design.arrivalMotion, value: panel)
        .animation(reduced ? nil : Design.arrivalMotion, value: optionsHeight)
        .composerFrame("card")
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape, escape)
    }

    var body: some View {
        GeometryReader { window in
            let layout = DesktopLayout(width: window.size.width)
            let top = max(12, (window.size.height * 0.36 - 57).rounded())
            Color.black.opacity(0.12).contentShape(Rectangle())
                .onTapGesture { if !draft.saving { dismiss() } }.accessibilityHidden(true)
            card.frame(width: min(layout.content, 504))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.leading, layout.sidebar).padding(.top, top).padding(.bottom, 12)
        }
        .coordinateSpace(name: "composerWindow").ignoresSafeArea()
        #if FOCUS_SMOKE_TEST
        .onChange(of: field, initial: true) { _, active in
            ClockRenderProbe.composerField = active
            print("Composer input:", active as Any)
        }
        .onChange(of: draft.task, initial: true) { _, item in
            ClockRenderProbe.composerTask = item
            print("Composer draft: explicit day", draft.day as Any, "effective day", item.day, "minutes", item.minutes,
                  "notes length", item.notes.count, "steps", item.subtasks.count)
        }
        .onChange(of: draft.estimate, initial: true) { _, value in
            ClockRenderProbe.composerEstimate = value
            print("Composer estimate:", value as Any, "parsed:", draft.minutes as Any)
        }
        .onDisappear {
            ClockRenderProbe.composerField = nil
            ClockRenderProbe.composerTask = nil
            ClockRenderProbe.composerDateLabel = ""
            ClockRenderProbe.composerEstimate = nil
        }
        #endif
        .onAppear {
            focused.wrappedValue = true
            voiceFocus = true
            #if FOCUS_SMOKE_TEST
            ClockRenderProbe.captureLabel = label
            #endif
        }
        .background {
            Button("Close and keep draft", action: escape).keyboardShortcut(.cancelAction)
                .frame(width: 0, height: 0).clipped().allowsHitTesting(false).accessibilityHidden(true)
        }
        .alert("Add a task in the past?", isPresented: Binding(
            get: { review != nil }, set: { if !$0 { review = nil } }
        ), presenting: review) { item in
            Button(Design.addTask) { save(item, again: repeatEntry) }
            Button("Cancel", role: .cancel) { panel = .date }
        } message: { item in
            Text("“\(item.title)” will be scheduled for \(item.dateLabel) and appear as overdue on Today.")
        }
        .alert("Couldn’t add task", isPresented: Binding(
            get: { !error.isEmpty }, set: { if !$0 { error = "" } }
        )) { Button("OK") { error = "" } } message: { Text(error) }
    }
}
#endif
