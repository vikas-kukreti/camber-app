import SwiftUI

struct Press: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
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
                            Text(value, format: .dateTime.day()).font(.system(size: 17, weight: .semibold))
                            Circle().fill(active ? lime : accent).frame(width: 4, height: 4).opacity(
                                dot ? 1 : 0)
                        }.lineLimit(1).minimumScaleFactor(0.7).padding(.top, 9).padding(.bottom, 6)
                            .frame(maxWidth: .infinity)
                            .foregroundStyle(active ? Color.white : (today ? accent : Color.primary))
                            .background(active ? forest : .clear, in: RoundedRectangle(cornerRadius: 15))
                            .contentShape(Rectangle())
                    }.buttonStyle(Press()).accessibilityLabel(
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
    var minutes = 25
}

struct QuickEntry: View {
    @ObservedObject var store: Store
    let day: String
    @Bindable var draft: Draft
    @State private var saving = false
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var valid: Bool {
        !saving && !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private func save() {
        guard valid else { return }
        saving = true
        let submitted = draft.title
        store.save(Item(title: submitted, day: day, minutes: draft.minutes)) {
            if draft.title == submitted { draft.title = "" }
            saving = false
        }
    }
    var body: some View {
        HStack(spacing: 10) {
            TextField("Quick add a task…", text: $draft.title).textFieldStyle(.plain)
                .font(.system(size: 16)).focused($focused).onSubmit(save).submitLabel(.done)
            Menu {
                Picker("Focus length", selection: $draft.minutes) {
                    ForEach([5, 10, 15, 25, 30, 45, 60, 90], id: \.self) { Text("\($0) min").tag($0) }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "timer")
                    Text("\(draft.minutes)m").monospacedDigit()
                }.font(.subheadline.weight(.medium)).frame(minHeight: 44)
            }
            #if os(macOS)
                .menuStyle(.borderlessButton)
            #endif
            .fixedSize().accessibilityLabel("Focus length, \(draft.minutes) minutes")
            Button(action: save) {
                Image(systemName: "arrow.up.circle.fill").font(.system(size: 30)).frame(
                    width: 44, height: 44)
            }.buttonStyle(Press()).disabled(!valid).opacity(valid ? 1 : 0.35).foregroundStyle(.tint)
                .accessibilityLabel("Save task")
        }.padding(.leading, 19).padding(.trailing, 8).padding(.vertical, 8)
            .background(Color.primary.opacity(focused ? 0.035 : 0))
            .animation(reduced ? nil : .easeOut(duration: 0.15), value: focused)
            .onChange(of: store.error) { _, error in if !error.isEmpty { saving = false } }
    }
}

private struct Horizon: View {
    // This is a shared PNG file, not an asset-catalog image.
    private static let landscape: Image? = {
        guard let url = Bundle.main.url(forResource: "horizon", withExtension: "png") else { return nil }
        #if os(macOS)
            guard let bitmap = NSImage(contentsOf: url) else { return nil }
            return Image(nsImage: bitmap)
        #else
            guard let bitmap = UIImage(contentsOfFile: url.path) else { return nil }
            return Image(uiImage: bitmap)
        #endif
    }()

    var body: some View {
        GeometryReader { geo in
            let edge = Color(red: 12 / 255, green: 74 / 255, blue: 64 / 255)
            let width = geo.size.height * 480 / 216
            edge.overlay(alignment: .trailing) {
                if let landscape = Self.landscape {
                    landscape.renderingMode(.original).resizable().frame(width: width, height: geo.size.height)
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

struct Overview: View {
    let next: Item?
    let count: Int
    let inbox: Bool
    let future: Bool
    let start: (Item) -> Void
    private var headline: String {
        if let next { return next.title }
        if count > 0 { return "All caught up" }
        return inbox ? "Inbox clear" : "Your day is open"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if next != nil {
                Label(future ? "Planned" : "Up next", systemImage: "timer").foregroundStyle(lime)
                    .font(.subheadline.bold())
            } else {
                Image(systemName: count > 0 ? "checkmark.circle" : (inbox ? "tray" : "sun.horizon"))
                    .foregroundStyle(lime).font(.title2)
            }
            Text(headline).font(.system(size: 23, weight: .bold, design: .rounded)).lineLimit(2)
                .shadow(color: .black.opacity(0.16), radius: 1, y: 1)
            if let next {
                Button {
                    start(next)
                } label: {
                    Label("Start · \(next.minutes) min", systemImage: "play.fill")
                        .font(.subheadline.bold()).padding(.horizontal, 15).frame(minHeight: 40)
                        .foregroundStyle(forest).background(lime, in: Capsule())
                }.buttonStyle(Press()).help("Start \(next.title)")
            } else {
                Text(
                    count > 0
                        ? "All tasks complete."
                        : (inbox ? "Capture a task now. Plan it later." : "Add a task below to get started.")
                )
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }.foregroundStyle(.white).padding(.trailing, 86).padding(21)
            .frame(maxWidth: .infinity, minHeight: 152, alignment: .leading).background(Horizon())
    }
}

struct Clock: View {
    let session: Session
    let end: Date
    var body: some View {
        Group {
            if let n = session.frozen {
                Text(String(format: "%02d:%02d", n / 60, n % 60))
            } else {
                Text(timerInterval: Date.distantPast...end, countsDown: true, showsHours: false)
            }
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
                Text(session.resting ? "Skip break" : "Stop").padding(.horizontal, 18).frame(minHeight: 44)
                    .background(.black.opacity(0.32), in: Capsule())
            }
        }.buttonStyle(Press()).font(.headline)
    }

    private var clock: some View {
        Clock(session: session, end: store.plan.end(session))
            .font(.system(size: expanded ? 72 : 40, weight: .semibold, design: .rounded))
    }
    @ViewBuilder private var progress: some View {
        let duration = Double(session.end - session.start) / 1000
        if let pause = session.pause {
            ProgressView(value: Double(pause - session.start) / 1000, total: duration)
        } else {
            let end = store.plan.end(session)
            ProgressView(timerInterval: end.addingTimeInterval(-duration)...end, countsDown: false) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
        }
    }
    var body: some View {
        let running = session.pause == nil
        VStack(alignment: expanded ? .center : .leading, spacing: 10) {
            HStack {
                Label(session.phase, systemImage: session.resting ? "cup.and.saucer.fill" : "timer")
                    .foregroundStyle(lime).font(.headline)
                if let expand {
                    Spacer()
                    Button(action: expand) {
                        Image(
                            systemName: expanded
                                ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
                        )
                        .frame(width: 38, height: 38).background(.black.opacity(0.25), in: Circle())
                    }.buttonStyle(Press()).accessibilityLabel(expanded ? "Back to plan" : "Expand")
                }
            }
            Text(session.title).font(expanded ? .largeTitle.bold() : .title3.bold()).lineLimit(2)
                .padding(.trailing, expanded ? 0 : 64)
                .multilineTextAlignment(expanded ? .center : .leading)
            let bar = progress.progressViewStyle(.linear).tint(lime)
                .frame(maxWidth: expanded ? 330 : 200).accessibilityLabel("Session progress")
            if expanded {
                clock
                bar
                controls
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
                bar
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
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        let active = session?.task == task.id && session?.resting == false
        HStack(spacing: 5) {
            Button {
                act("done")
            } label: {
                Image(systemName: task.done ? "checkmark.circle.fill" : "circle")
                    .font(.title2).foregroundStyle(.tint).frame(width: 44, height: 44)
            }.accessibilityLabel((task.done ? "Reopen " : "Complete ") + task.title)
            Button(action: edit) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(task.title).font(.system(size: 16, weight: .semibold)).strikethrough(task.done)
                        .foregroundStyle(task.done ? Color.secondary : Color.primary)
                    Text((overdue ? task.day + "   ·   " : "") + task.details)
                        .font(.subheadline).foregroundStyle(.secondary)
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
                        .background(.tint.opacity(0.11), in: Circle()).foregroundStyle(.tint)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel("Start \(task.title)").help("Start focus")
            } else if active {
                Image(systemName: "timer").foregroundStyle(.tint).padding(.trailing, 12)
            }
        }.buttonStyle(Press()).padding(10)
            .background(
                .tint.opacity(active ? 0.1 : hovered ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 16)
            )
            .onHover { hovered = $0 }.animation(reduced ? nil : .easeOut(duration: 0.14), value: hovered)
    }
}
