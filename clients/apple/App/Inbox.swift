import SwiftUI

struct InboxList: View {
    @ObservedObject var store: Store
    let items: [Item]
    let date: Date
    let sidebar: Bool
    let edit: (Item) -> Void
    let schedule: (Item) -> Void
    let start: (Item) -> Void
    @State private var completed = false
    @Environment(\.colorScheme) private var scheme
    private var target: String {
        Calendar.current.isDateInToday(date) ? "Today" : date.formatted(.dateTime.month().day())
    }
    private var background: Color { sidebar ? Design.canvas(scheme) : Design.surface(scheme) }
    private var controlSize: CGFloat { sidebar ? 34 : Design.mobileTarget }

    var body: some View {
        let open = items.filter { !$0.done }
        let done = items.filter(\.done)
        LazyVStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label(Design.inbox, systemImage: "tray").font(.title3.bold())
                Text("\(open.count)").font(.headline).foregroundStyle(Design.muted(scheme))
                Spacer()
                if sidebar {
                    Button { edit(Item()) } label: {
                        Image(systemName: "plus").font(.headline).frame(width: 34, height: 34)
                            .background(Design.selection(scheme), in: Circle())
                    }.buttonStyle(Press(radius: 17)).accessibilityLabel(Design.addToInbox)
                        .help(Design.addToInbox)
                }
            }.padding(.leading, 6)
            if open.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(Design.emptyInbox).font(.headline)
                    Text(Design.inboxHint).foregroundStyle(Design.muted(scheme))
                }.fixedSize(horizontal: false, vertical: true).padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(background, in: RoundedRectangle(cornerRadius: Design.dayRadius))
            }
            ForEach(open) { row($0) }
            if !done.isEmpty {
                DisclosureGroup("Completed · \(done.count)", isExpanded: $completed) {
                    ForEach(done) { row($0) }
                }.font(.headline).padding(.vertical, 8)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ task: Item) -> some View {
        let active = store.plan.session?.task == task.id && store.plan.session?.resting == false
        return VStack(spacing: 4) {
            HStack(spacing: 4) {
                Button { store.act("done", task) } label: {
                    Image(systemName: task.done ? "checkmark.circle.fill" : "circle")
                        .font(.title3).frame(width: controlSize, height: controlSize)
                }.accessibilityLabel((task.done ? "Reopen " : "Complete ") + task.title)
                Button { edit(task) } label: {
                    Text(task.title).font(.body.weight(.semibold)).strikethrough(task.done)
                        .lineLimit(4).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: controlSize, alignment: .leading)
                }.help(task.title)
                if !task.done && store.plan.session == nil {
                    Button { start(task) } label: {
                        Image(systemName: "play.fill").frame(width: controlSize, height: controlSize)
                    }.accessibilityLabel("Start \(task.title)").help("Start focus")
                }
            }
            if !task.done {
                HStack {
                    Text("\(task.minutes) min").font(.subheadline).foregroundStyle(Design.muted(scheme))
                    Spacer(minLength: 2)
                    Button { schedule(task) } label: {
                        Label(target, systemImage: "calendar.badge.plus")
                            .font(.subheadline.weight(.semibold)).padding(.horizontal, 10)
                            .frame(minHeight: sidebar ? 30 : Design.mobileTarget)
                            .background(Design.selection(scheme), in: Capsule())
                    }.accessibilityLabel("Schedule \(task.title) for \(target)").help("Add to \(target)")
                }.padding(.horizontal, 6)
            }
        }.buttonStyle(Press()).padding(7)
            .background(active ? Design.selection(scheme) : background,
                        in: RoundedRectangle(cornerRadius: Design.dayRadius))
    }
}
