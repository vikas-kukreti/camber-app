import SwiftUI

struct Press: ButtonStyle {
    var radius: CGFloat = 12
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            #if os(macOS)
                .modifier(MacHover(radius: radius))
            #endif
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed && !reduced ? 0.97 : 1)
            .animation(reduced ? nil : .easeOut(duration: 0.13), value: configuration.isPressed)
    }
}

struct WeekStrip: View {
    let date: Date
    let tasks: [Item]
    let choose: (Date) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    private let calendar = Calendar.current
    private func shift(_ n: Int) {
        if let next = calendar.date(byAdding: .day, value: n, to: date) { choose(next) }
    }

    var body: some View {
        let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date
        let busy = Set(tasks.lazy.filter { !$0.done }.map(\.day))
        let accent = scheme == .dark ? lime : forest
        HStack(spacing: 2) {
            #if os(macOS)
                Button {
                    shift(-7)
                } label: {
                    Image(systemName: "chevron.left").frame(width: 28, height: 42)
                }.buttonStyle(Press()).help("Previous week")
            #endif
            ForEach(0..<7, id: \.self) { offset in
                if let value = calendar.date(byAdding: .day, value: offset, to: start) {
                    let active = calendar.isDate(date, inSameDayAs: value)
                    let today = calendar.isDateInToday(value)
                    let dot = busy.contains(value.day)
                    Button {
                        choose(value)
                    } label: {
                        VStack(spacing: 4) {
                            Text(value, format: .dateTime.weekday(.abbreviated))
                                .font(.caption.weight(.medium)).opacity(active ? 0.9 : 0.75)
                            Text(value, format: .dateTime.day()).font(
                                .system(size: 17, weight: .semibold))
                            Circle().fill(active ? lime : accent).frame(width: 4, height: 4).opacity(
                                dot ? 1 : 0)
                        }.lineLimit(1).minimumScaleFactor(0.7).padding(.top, 9).padding(.bottom, 6)
                            .frame(maxWidth: .infinity)
                            .foregroundStyle(
                                active ? Color.white : (today ? accent : Design.ink(scheme))
                            )
                            .background(
                                active ? forest : .clear,
                                in: RoundedRectangle(cornerRadius: Design.dayRadius)
                            )
                            .contentShape(Rectangle())
                    }.buttonStyle(Press(radius: Design.dayRadius)).accessibilityLabel(
                        value.formatted(date: .complete, time: .omitted)
                    )
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            #if os(macOS)
                Button {
                    shift(7)
                } label: {
                    Image(systemName: "chevron.right").frame(width: 28, height: 42)
                }.buttonStyle(Press()).help("Next week")
            #endif
        }.animation(reduced ? nil : .snappy(duration: 0.2), value: date.day)
            .simultaneousGesture(
                DragGesture(minimumDistance: 26).onEnded { drag in
                    if abs(drag.translation.width) > abs(drag.translation.height) {
                        shift(drag.translation.width < 0 ? 7 : -7)
                    }
                }
            )
            .accessibilityAction(named: "Next week") { shift(7) }
            .accessibilityAction(named: "Previous week") { shift(-7) }
    }
}

@Observable
final class Draft {
    var title = ""
    var minutes = Design.defaultMinutes
    var recurrence = "none"

    func task(on day: String) -> Item {
        Item(title: title, day: day, minutes: minutes, repeat: recurrence)
    }

    func clearTask() {
        title = ""
        recurrence = "none"
    }
}

struct QuickEntry: View {
    @ObservedObject var store: Store
    let day: String
    @Bindable var draft: Draft
    @State private var saving = false
    @State private var configuring: Item?
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var valid: Bool {
        !saving && !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private func save() {
        guard valid else { return }
        saving = true
        let submitted = draft.task(on: day)
        store.save(submitted) {
            if draft.title == submitted.title { draft.clearTask() }
            saving = false
        }
    }
    var body: some View {
        HStack(spacing: 6) {
            TextField(Design.quickAdd, text: $draft.title).textFieldStyle(.plain)
                .font(.system(size: Design.taskTitle)).focused($focused).onSubmit(save).submitLabel(
                    .done)
            // A Picker inside a Menu becomes another submenu on macOS.
            Menu {
                ForEach(Design.quickMinutes, id: \.self) { minutes in
                    let selected = draft.minutes == minutes
                    Button {
                        draft.minutes = minutes
                        focused = true
                    } label: {
                        if selected {
                            Label("\(minutes) min", systemImage: "checkmark")
                        } else {
                            Text("\(minutes) min")
                        }
                    }.accessibilityAddTraits(selected ? .isSelected : [])
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "timer")
                    Text("\(draft.minutes) min").monospacedDigit()
                }.font(.subheadline.weight(.medium)).frame(minHeight: Design.desktopTarget)
            }.menuOrder(.fixed)
                #if os(macOS)
                    .menuStyle(.borderlessButton)
                    .modifier(MacHover())
                #endif
                .fixedSize().accessibilityLabel(Design.focusDuration)
                .accessibilityValue("\(draft.minutes) minutes").help(Design.focusDuration)
            #if os(macOS)
                Menu {
                    ForEach(Item.repeatOptions, id: \.self) { option in
                        Button {
                            draft.recurrence = option
                            focused = true
                        } label: {
                            let name = Item.repeatLabel(option)
                            if draft.recurrence == option {
                                Label(name, systemImage: "checkmark")
                            } else {
                                Text(name)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "repeat")
                        Text(draft.recurrence == "none" ? "Repeat" : Item.repeatLabel(draft.recurrence))
                    }.font(.subheadline.weight(.medium)).frame(minHeight: Design.desktopTarget)
                }.menuOrder(.fixed).menuStyle(.borderlessButton).modifier(MacHover())
                    .fixedSize().accessibilityLabel("Repeat")
                    .accessibilityValue(Item.repeatLabel(draft.recurrence)).help("Repeat task")
                Button {
                    configuring = draft.task(on: day)
                } label: {
                    Image(systemName: "calendar.badge.clock")
                        .frame(width: Design.desktopTarget, height: Design.desktopTarget)
                }.buttonStyle(Press()).disabled(saving)
                    .accessibilityLabel("Task details").help("Set date, time, duration and repeat")
                    .sheet(item: $configuring, onDismiss: { focused = true }) { task in
                        Editor(store: store, item: task, sourceDay: day, onSaved: draft.clearTask)
                    }
            #endif
            Button(action: save) {
                Image(systemName: "arrow.up").font(.headline).foregroundStyle(.white)
                    .frame(width: 36, height: 36).background(forest, in: Circle())
                    .frame(width: Design.desktopTarget, height: Design.desktopTarget)
            }.buttonStyle(Press(radius: 22)).disabled(!valid).opacity(valid ? 1 : 0.38)
                .accessibilityLabel("Save task")
        }.padding(.leading, 19).padding(.trailing, 8).padding(.vertical, 8)
            .overlay {
                RoundedRectangle(cornerRadius: Design.cardRadius)
                    .strokeBorder(.tint.opacity(focused ? 1 : 0)).allowsHitTesting(false)
            }
            .animation(reduced ? nil : .easeOut(duration: 0.15), value: focused)
            .onChange(of: store.error) { _, error in if !error.isEmpty { saving = false } }
    }
}

private func artwork(_ name: String) -> Image? {
    guard let url = Bundle.main.url(forResource: name, withExtension: "png") else { return nil }
    #if os(macOS)
        guard let bitmap = NSImage(contentsOf: url) else { return nil }
        return Image(nsImage: bitmap)
    #else
        guard let bitmap = UIImage(contentsOfFile: url.path) else { return nil }
        return Image(uiImage: bitmap)
    #endif
}

private struct Horizon: View {
    private static let landscape = artwork("horizon")

    var body: some View {
        GeometryReader { geo in
            let edge = Color(red: 12 / 255, green: 74 / 255, blue: 64 / 255)
            let width = geo.size.height * 480 / 216
            edge.overlay(alignment: .trailing) {
                if let landscape = Self.landscape {
                    landscape.renderingMode(.original).resizable().frame(
                        width: width, height: geo.size.height
                    )
                    .offset(x: max(0, width * 0.275 - geo.size.width * 0.21))
                }
            }.overlay {
                LinearGradient(
                    stops: [
                        .init(color: edge, location: 0),
                        .init(color: edge.opacity(0.9), location: 0.48),
                        .init(color: edge.opacity(0), location: 0.86),
                    ], startPoint: .leading, endPoint: .trailing)
            }.clipped()
        }.accessibilityHidden(true)
    }
}

struct OpenDay: View {
    private static let meadow = artwork("meadow")
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(spacing: 10) {
            if let meadow = Self.meadow {
                meadow.renderingMode(.original).resizable().scaledToFit()
                    .frame(maxWidth: 248, maxHeight: 154).accessibilityHidden(true)
            }
            Text(Design.emptyDay)
                .font(.system(size: Design.emptyTitle, weight: .bold, design: .rounded))
            Text(Design.dayHint)
                .font(.body).foregroundStyle(Design.muted(scheme))
        }.multilineTextAlignment(.center).padding(.vertical, 22).frame(maxWidth: .infinity)
    }
}

private struct Dial: View {
    let fraction: Double
    let weight: CGFloat
    var body: some View {
        ZStack {
            Circle().strokeBorder(lime.opacity(0.21), lineWidth: weight)
            Circle().inset(by: weight / 2).trim(from: 0, to: CGFloat(max(0, min(fraction, 1))))
                .stroke(lime, style: StrokeStyle(lineWidth: weight, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }.accessibilityHidden(true)
    }
}

struct Overview: View {
    let count: Int
    let total: Int
    let remaining: Int
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var duration: String {
        if remaining < 60 { return "\(remaining) min" }
        return "\(remaining / 60) hr" + (remaining % 60 == 0 ? "" : " \(remaining % 60) min")
    }

    var body: some View {
        let fraction = Double(count) / Double(max(total, 1))
        HStack(spacing: 16) {
            Dial(fraction: fraction, weight: 5).frame(
                width: Design.summaryDial, height: Design.summaryDial
            )
            .animation(reduced ? nil : .easeOut(duration: 0.28), value: fraction)
            .overlay {
                Text(fraction, format: .percent.precision(.fractionLength(0))).font(
                    .headline.monospacedDigit()
                ).minimumScaleFactor(0.7)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(count == total ? "All caught up" : "\(count) of \(total) done")
                    .font(.system(size: Design.summaryTitle, weight: .bold, design: .rounded))
                Text(count == total ? "No tasks left" : "\(duration) left").foregroundStyle(lime).font(
                    .callout)
            }
        }.padding(20).padding(.trailing, 38).foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 110, alignment: .leading).background(Horizon())
    }
}

// Keep the one-second refresh local to the clock or progress indicator. No ticks while paused.
private struct SessionTime<Content: View>: View {
    let session: Session
    let end: Date
    @ViewBuilder let content: (TimeInterval) -> Content

    var body: some View {
        if let pause = session.pause {
            content(max(0, Double(session.end - pause) / 1000))
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                content(max(0, end.timeIntervalSince(context.date)))
            }
        }
    }
}

struct Clock: View {
    let session: Session
    let end: Date

    var body: some View {
        SessionTime(session: session, end: end) { remaining in
            Text(verbatim: Session.clockText(Int(ceil(remaining))))
        }.monospacedDigit().fixedSize()
    }
}

struct TimerCard: View {
    @ObservedObject var store: Store
    let session: Session
    let expanded: Bool
    var expand: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var controls: some View {
        let running = session.pause == nil
        return HStack(spacing: 10) {
            Button {
                store.send(running ? "pause" : "resume", ["target": session.id])
            } label: {
                Label(running ? "Pause" : "Resume", systemImage: running ? "pause.fill" : "play.fill")
                    .foregroundStyle(forest).padding(.horizontal, 18).frame(minHeight: 44)
                    .background(lime, in: Capsule())
            }
            Button {
                store.send("stop", ["target": session.id])
            } label: {
                Text(session.resting ? "Skip break" : "Stop").padding(.horizontal, 18).frame(
                    minHeight: 44
                )
                .background(.black.opacity(0.32), in: Capsule())
            }
        }.buttonStyle(Press(radius: 22)).font(.headline)
    }

    private var clock: some View {
        Clock(session: session, end: store.plan.end(session))
            .font(.system(size: expanded ? 60 : 38, weight: .semibold, design: .rounded))
    }
    private var duration: TimeInterval { max(1, Double(session.end - session.start) / 1000) }
    private var progress: some View {
        SessionTime(session: session, end: store.plan.end(session)) { remaining in
            let fraction = max(0, 1 - remaining / duration)
            if expanded {
                Dial(fraction: fraction, weight: 8)
            } else {
                ProgressView(value: fraction).progressViewStyle(.linear).tint(lime)
                    .frame(maxWidth: 200).accessibilityLabel("Session progress")
            }
        }
    }
    var body: some View {
        let running = session.pause == nil
        VStack(alignment: expanded ? .center : .leading, spacing: 10) {
            HStack {
                if !expanded {
                    Label(session.phase, systemImage: session.resting ? "cup.and.saucer.fill" : "timer")
                        .foregroundStyle(lime).font(.headline)
                }
                if let expand {
                    if !expanded { Spacer() }
                    Button(action: expand) {
                        if expanded {
                            Label(Design.backToPlan, systemImage: "chevron.down").frame(
                                minHeight: Design.desktopTarget)
                        } else {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .frame(width: 38, height: 38).background(
                                    .black.opacity(0.25), in: Circle())
                        }
                    }.buttonStyle(Press(radius: 19)).accessibilityLabel(
                        expanded ? Design.backToPlan : Design.expandTimer)
                    if expanded { Spacer() }
                }
            }
            Text(session.title).font(expanded ? .largeTitle.bold() : .title3.bold()).lineLimit(2)
                .padding(.trailing, expanded ? 0 : 64)
                .multilineTextAlignment(expanded ? .center : .leading)
            if expanded {
                ZStack {
                    progress
                    VStack(spacing: 10) {
                        Text(session.phase).foregroundStyle(lime).font(.headline)
                        clock.frame(maxWidth: 236).minimumScaleFactor(0.65)
                        Text("\(Int(duration / 60)) min").font(.callout)
                    }
                }.aspectRatio(1, contentMode: .fit).frame(maxWidth: 310).padding(.vertical, 14)
                controls
                if !session.resting, let task = store.plan.tasks.first(where: { $0.id == session.task })
                {
                    Button(Design.finishTask) { store.act("done", task) }.buttonStyle(Press()).frame(
                        minHeight: 40)
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 20) {
                        clock
                        controls
                    }.fixedSize().padding(.trailing, 54)
                    VStack(alignment: .leading, spacing: 12) {
                        clock
                        controls
                    }
                }
                progress
            }
        }.frame(maxWidth: .infinity, alignment: expanded ? .center : .leading)
            .foregroundStyle(.white).padding(20)
            .background { if !expanded { Horizon().overlay(.black.opacity(0.18)) } }
            .clipShape(RoundedRectangle(cornerRadius: expand == nil ? 18 : 0))
            .animation(reduced ? nil : .easeInOut(duration: 0.16), value: running)
    }
}

struct TaskRow: View {
    let task: Item
    let overdue: Bool
    let session: Session?
    let edit: () -> Void
    let act: (String) -> Void
    @State private var hovered = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        let active = session?.task == task.id && session?.resting == false
        HStack(spacing: 5) {
            Button {
                act("done")
            } label: {
                Image(systemName: task.done ? "checkmark.circle.fill" : "circle")
                    .font(.title2).foregroundStyle(.tint).frame(width: 44, height: 44)
            }.buttonStyle(Press(radius: 22)).accessibilityLabel((task.done ? "Reopen " : "Complete ") + task.title)
            Button(action: edit) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(task.title).font(.system(size: Design.taskTitle, weight: .semibold))
                        .strikethrough(task.done)
                        .foregroundStyle(task.done ? Design.muted(scheme) : Design.ink(scheme))
                    Text((overdue ? task.day + "   ·   " : "") + task.details)
                        .font(.system(size: Design.metadata)).foregroundStyle(Design.muted(scheme))
                }.multilineTextAlignment(.leading).frame(
                    maxWidth: .infinity, minHeight: 44, alignment: .leading
                )
                .contentShape(Rectangle())
            }.help("Edit task")
            if !task.done && session == nil {
                Button {
                    act("start")
                } label: {
                    Image(systemName: "play.fill").frame(width: 38, height: 38)
                        .background(Design.selection(scheme), in: Circle()).foregroundStyle(.tint)
                        .frame(width: 44, height: 44)
                }.buttonStyle(Press(radius: 22)).accessibilityLabel("Start \(task.title)").help("Start focus")
            } else if active {
                Image(systemName: "timer").foregroundStyle(.tint).padding(.trailing, 12)
            }
        }.buttonStyle(Press()).padding(10)
            .background(
                Design.selection(scheme).opacity(active ? 1 : hovered ? 0.5 : 0),
                in: RoundedRectangle(cornerRadius: Design.cardRadius)
            )
            .onHover { hovered = $0 }.animation(reduced ? nil : .easeOut(duration: 0.14), value: hovered)
    }
}
