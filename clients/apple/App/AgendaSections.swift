import SwiftUI

enum Destination: String, CaseIterable {
    case day = "Today"
    case inbox = "Inbox"
    case upcoming = "Upcoming"
    case progress = "Progress"

    var symbol: String {
        switch self {
        case .day: return "sun.max"
        case .inbox: return "tray"
        case .upcoming: return "calendar"
        case .progress: return "chart.bar"
        }
    }
}

#if os(iOS)
    private struct RowNamespace: EnvironmentKey {
        static let defaultValue: Namespace.ID? = nil
    }

    private extension EnvironmentValues {
        var rowNamespace: Namespace.ID? {
            get { self[RowNamespace.self] }
            set { self[RowNamespace.self] = newValue }
        }
    }

    // A namespace per page keeps a real task separate from its representations
    // on the other mounted tabs. Only realized lazy rows participate.
    struct AgendaMoves: ViewModifier {
        let sections: AgendaSections
        let completed: Bool
        let enabled: Bool
        @Namespace private var namespace

        private var groups: [[String]] {
            guard enabled else { return [] }
            if !sections.upcoming.isEmpty {
                return sections.upcoming.map { [$0.id] + $0.rows.map(\.id) }
            }
            return [sections.open.map(\.id), sections.overdue.map(\.id),
                    completed ? sections.completed.map(\.id) : []]
        }

        func body(content: Content) -> some View {
            content.environment(\.rowNamespace, namespace)
                .animation(enabled ? .smooth(duration: 0.26) : nil, value: groups)
        }
    }

    struct RowMove: ViewModifier {
        let id: String
        @Environment(\.rowNamespace) private var namespace
        func body(content: Content) -> some View {
            if let namespace {
                content.matchedGeometryEffect(id: id, in: namespace, properties: .position)
            } else { content }
        }
    }

    private struct DockBounds: PreferenceKey {
        static let defaultValue: [Destination: Anchor<CGRect>] = [:]
        static func reduce(value: inout [Destination: Anchor<CGRect>], nextValue: () -> [Destination: Anchor<CGRect>]) {
            value.merge(nextValue()) { _, new in new }
        }
    }
#endif

#if os(macOS)
struct DesktopLayout {
    let sidebar: CGFloat
    let gutter: CGFloat
    let content: CGFloat

    init(width: CGFloat) {
        switch width {
        case ..<Design.sidebarThreshold: (sidebar, gutter) = (Design.railWidth, 16)
        case ..<Design.sidebarMedium: (sidebar, gutter) = (Design.sidebarWidth, 20)
        case ..<Design.sidebarWide: (sidebar, gutter) = (184, 28)
        default: (sidebar, gutter) = (200, Design.desktopGutter)
        }
        content = max(0, min(Design.workspaceWidth, width - sidebar - 2 * gutter))
    }
}

struct PlanSidebar: View {
    let width: CGFloat
    let short: Bool
    let destination: Destination
    let today: Bool
    let inboxCount: Int
    let open: (Destination) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Namespace private var selection
    @State private var hovered: Destination?

    var body: some View {
        let iconsOnly = width == Design.railWidth
        let accent = Design.focusSignal(scheme)
        VStack(spacing: 4) {
            ForEach(Destination.allCases, id: \.self) { item in
                let active = destination == item
                let count = item == .inbox && inboxCount > 0
                let name = count ? "Inbox, \(inboxCount) open" : item.rawValue
                Button { open(item) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.symbol).font(.system(size: 17)).frame(width: 20)
                        if !iconsOnly {
                            Text(item.rawValue).lineLimit(1)
                            Spacer(minLength: 0)
                            if count {
                                Text(inboxCount > 999 ? "999+" : "\(inboxCount)")
                                    .font(.subheadline).monospacedDigit()
                            }
                        }
                    }.font(.custom("GoogleSans-Regular", size: Design.metadata))
                        .foregroundStyle(active ? accent : Design.muted(scheme))
                        .padding(.horizontal, iconsOnly ? 0 : 10)
                        .frame(maxWidth: .infinity, minHeight: Design.controlTarget)
                        .background {
                            if active {
                                RoundedRectangle(cornerRadius: 9).fill(accent.opacity(0.13))
                                    .matchedGeometryEffect(id: "selected", in: selection)
                            } else if hovered == item {
                                RoundedRectangle(cornerRadius: 9).fill(Design.selection(scheme))
                            }
                        }.contentShape(Rectangle())
                }.buttonStyle(Press()).help(name)
                    .onHover { inside in
                        if inside { hovered = item } else if hovered == item { hovered = nil }
                    }
                    .accessibilityLabel("Open \(name)")
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .accessibilityHint(active && item == .day && !today ? "Return to Today" : "")
            }
        }.padding(.horizontal, 8).padding(.top, short ? 12 : 22)
            .frame(width: width).frame(maxHeight: .infinity, alignment: .top)
            .background(Design.surface(scheme).ignoresSafeArea())
            .overlay(alignment: .trailing) {
                Rectangle().fill(Design.edge(scheme)).frame(width: 1).ignoresSafeArea()
            }
            .animation(reduced ? nil : Design.arrivalMotion, value: destination)
    }
}
#else
struct PlanDock: View {
    let destination: Destination
    let today: Bool
    let inboxCount: Int
    let desktop: Bool
    let open: (Destination) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced

    @Environment(TabDrag.self) private var drag
    @Environment(\.layoutDirection) private var direction
    private let height = Design.mobileTarget
    private var position: CGFloat {
        if reduced { return CGFloat(Destination.allCases.firstIndex(of: destination)!) }
        return drag.selection(from: destination, rtl: direction == .rightToLeft)
    }

    // The selected label makes the slots unequal. Follow their actual
    // centers and widths without moving the buttons under the user's hand.
    private func indicator(_ bounds: DockBounds.Value) -> some View {
        let pages = Destination.allCases
        let lower = Int(position)
        let upper = min(lower + 1, pages.count - 1)
        let fraction = position - CGFloat(lower)
        return GeometryReader { geometry in
            if let start = bounds[pages[lower]], let end = bounds[pages[upper]] {
                let a = geometry[start]
                let b = geometry[end]
                Capsule().fill(Design.focusSignal(scheme).opacity(0.13))
                    .frame(width: a.width + (b.width - a.width) * fraction, height: a.height)
                    .position(x: a.midX + (b.midX - a.midX) * fraction, y: a.midY)
            }
        }.environment(\.layoutDirection, .leftToRight)
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func label(_ item: Destination, active: Bool) -> some View {
        let name = item == .day && active && !today ? "Day" : item.rawValue
        let icon = Image(systemName: item.symbol)
            .font(.title3).controlSymbol()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                icon
                if desktop || active {
                    Text(name)
                        .font(Design.actionLabel)
                        .lineLimit(1).transition(.opacity)
                }
            }.padding(.horizontal, 6)
            icon
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Destination.allCases, id: \.self) { item in
                let active = destination == item
                let restoresDay = UIDevice.current.userInterfaceIdiom == .phone && item == .day && !today
                let tinted = Destination.allCases[Int(position.rounded())] == item
                let name = item == .inbox && inboxCount > 0 ? "Inbox, \(inboxCount) open" :
                    restoresDay ? "Day" : item.rawValue
                Button { open(item) } label: {
                    label(item, active: active)
                        .foregroundStyle(tinted ? Design.focusSignal(scheme) : Design.muted(scheme))
                        .frame(minWidth: Design.controlTarget, maxWidth: active && !desktop ? 126 : .infinity,
                               minHeight: height)
                        .contentShape(Rectangle())
                }.buttonStyle(Press(scale: 0.95))
                    .anchorPreference(key: DockBounds.self, value: .bounds) { [item: $0] }
                    .layoutPriority(active && !desktop ? 1 : 0)
                    .accessibilityLabel("Open \(name)").help(name)
                    .accessibilityHint(active && restoresDay ? "Return to Today" : "")
                    .accessibilityAddTraits(active && (item != .day || today || restoresDay) ? .isSelected : [])
            }
        }
            .backgroundPreferenceValue(DockBounds.self) { indicator($0) }
            .padding(4).background(Design.surface(scheme), in: Capsule())
            .animation(reduced ? nil : .smooth(duration: 0.26), value: destination)
    }
}
#endif

extension Item {
    // Keep open IDs for search and distinguish a completed row from its
    // outgoing timer when LazyVStack reuses the same task.
    var agendaRowID: String { done ? "completed:\(id)" : id }
}

struct AgendaChoice: Identifiable {
    let task: Item
    // Only Upcoming can show multiple dates of one series at once. Never
    // change the stored task's ID or date to represent a repeat preview.
    var projectedDay: String?
    var id: String { projectedDay.map { "preview:\($0):\(task.id)" } ?? task.agendaRowID }
}

struct UpcomingDay: Identifiable {
    let id: String
    let rows: [AgendaChoice]
    var minutes: Int { rows.reduce(0) { $0 + $1.task.minutes } }
}

// A live occurrence has exactly one home, in the pinned timer. Keep the same
// partition for mouse, VoiceOver and arrow-key navigation.
struct AgendaSections {
    var open = [Item]()
    var overdue = [Item]()
    private(set) var featured: Item?
    var remaining: [Item] { featured == nil ? open : Array(open.dropFirst()) }
    var completed = [Item]()
    let previews: Set<String>
    private(set) var upcoming = [UpcomingDay]()

    init(_ plan: Plan, destination: Destination, day: String, today: String,
         previews: Set<String> = [], history: [Item] = [], suggested: String? = nil,
         futureRepeats: [String: Set<String>] = [:]) {
        self.previews = destination == .day && day != today ? previews : []
        var future = [String: [AgendaChoice]]()
        for item in plan.tasks {
            let projected = self.previews.contains(item.id)
            let active = plan.session?.isActive(item) == true
            if active && !projected && destination != .upcoming { continue }
            switch destination {
            case .progress: continue
            case .upcoming:
                guard !item.done, !item.day.isEmpty else { continue }
                // The timer owns this occurrence, not later dates in the series.
                if !active && item.day > today {
                    future[item.day, default: []].append(AgendaChoice(task: item))
                }
                if item.repeat != "none" {
                    for (date, ids) in futureRepeats where date > item.day && ids.contains(item.id) {
                        future[date, default: []].append(AgendaChoice(task: item, projectedDay: date))
                    }
                }
                continue
            case .inbox:
                guard item.day.isEmpty else { continue }
            case .day:
                if day == today && !item.day.isEmpty && item.day < today && !item.done {
                    overdue.append(item)
                    continue
                }
                guard item.day == day || projected else { continue }
            }
            if item.done { completed.append(item) } else { open.append(item) }
        }
        if destination == .upcoming {
            upcoming = future.keys.sorted().map { date in
                let rows = future[date, default: []].sorted { ($0.task.minute ?? 1440) < ($1.task.minute ?? 1440) }
                return UpcomingDay(id: date, rows: rows)
            }
            open = upcoming.flatMap { $0.rows.compactMap { $0.projectedDay == nil ? $0.task : nil } }
        }
        if destination == .day { completed += history }
        if !self.previews.isEmpty {
            open.sort { ($0.minute ?? 1440, $0.title) < ($1.minute ?? 1440, $1.title) }
        }
        // Promote one real task in the shared reading and keyboard order.
        // Keep every other row in its original order, including projections.
        if destination == .day, plan.session == nil {
            let preferred = day == today ? suggested.flatMap { id in open.firstIndex { $0.id == id } } : nil
            if let index = preferred ?? open.firstIndex(where: { !self.previews.contains($0.id) }) {
                if index > 0 {
                    let next = open.remove(at: index)
                    open.insert(next, at: 0)
                }
                featured = open.first
            }
        }
    }

    func visible(completedExpanded: Bool) -> [AgendaChoice] {
        if !upcoming.isEmpty { return upcoming.flatMap(\.rows) }
        var tasks = open
        tasks.insert(contentsOf: overdue, at: featured == nil ? 0 : 1)
        if completedExpanded { tasks += completed }
        return tasks.map { AgendaChoice(task: $0) }
    }
}

struct WeekReport {
    struct Day: Identifiable {
        let date: Date
        let log: DayLog
        var id: Date { date }
    }
    struct Row: Identifiable {
        let id: String
        var title: String
        var milliseconds: Int64 = 0
        var running = false
    }
    let days: [Day]
    let rows: [Row]
    let total: Int64
    let completed: Int

    init(days: [Day], tasks: [Item]) {
        self.days = days
        total = days.reduce(0) { $0 + $1.log.total }
        let dates = Set(days.map { $0.date.day })
        completed = tasks.filter { $0.done && dates.contains($0.day) }.count
            + days.reduce(0) { $0 + $1.log.completed.count }
        var byTask = [String: Row]()
        for day in days {
            for entry in day.log.entries {
                // A completed repeat uses its historical snapshot ID for the
                // day. Link it to its series before adding it to the week.
                let id = day.log.completed.first { $0.id == entry.task }?.series ?? entry.task
                var row = byTask[id] ?? Row(id: id, title: entry.title)
                row.title = id.isEmpty ? "Without a task" : entry.title
                row.milliseconds += entry.ms
                row.running = row.running || entry.running
                byTask[id] = row
            }
        }
        rows = byTask.values.sorted {
            if $0.milliseconds != $1.milliseconds { return $0.milliseconds > $1.milliseconds }
            return ($0.title, $0.id) < ($1.title, $1.id)
        }
    }
}

struct WeekProgress: View {
    @ObservedObject var store: Store
    let open: (Date) -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var weeksBack = 0
    private var muted: Color { Design.muted(scheme) }
    private var accent: Color { Design.focusSignal(scheme) }

    private var report: WeekReport {
        let calendar = Calendar.current
        let date = calendar.date(byAdding: .weekOfYear, value: -weeksBack, to: .now) ?? .now
        let first = calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date
        let days: [WeekReport.Day] = (0..<7).compactMap { index in
            guard let date = calendar.date(byAdding: .day, value: index, to: first) else { return nil }
            return WeekReport.Day(date: date, log: store.dayLog(date))
        }
        return WeekReport(days: days, tasks: store.plan.tasks)
    }

    private func duration(_ ms: Int64) -> String {
        if ms > 0 && ms < 60_000 { return "<1 min" }
        return Design.durationText(Int(ms / 60_000))
    }

    private func period(_ week: WeekReport) -> some View {
        let first = week.days.first?.date ?? Date.now
        let last = week.days.last?.date ?? first
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(weeksBack == 0 ? "This week" : weeksBack == 1 ? "Last week" : first.formatted(.dateTime.year()))
                    .font(Design.sectionHeading)
                Text(first.formatted(.dateTime.month().day()) + " – " + last.formatted(.dateTime.month().day()))
                    .font(.subheadline).foregroundStyle(muted)
            }
            Spacer()
            Button { weeksBack += 1 } label: {
                Image(systemName: "chevron.backward").frame(width: Design.controlTarget, height: Design.controlTarget)
            }.accessibilityLabel("Previous week").help("Previous week")
            Button { weeksBack -= 1 } label: {
                Image(systemName: "chevron.forward").frame(width: Design.controlTarget, height: Design.controlTarget)
            }.accessibilityLabel("Next week").help("Next week").disabled(weeksBack == 0).opacity(weeksBack == 0 ? 0.3 : 1)
        }.buttonStyle(Press())
    }

    private func chart(_ week: WeekReport, delta: Int64) -> some View {
        let peak = max(60_000, week.days.map { $0.log.total }.max() ?? 0)
        return HStack(alignment: .bottom, spacing: 0) {
            ForEach(week.days) { day in
                let today = Calendar.current.isDateInToday(day.date)
                let time = day.log.total + (day.log.entries.contains(where: \.running) ? delta : 0)
                let label = day.date.formatted(.dateTime.weekday(.wide).month().day()) + ", " + duration(time)
                Button { open(day.date) } label: {
                    VStack(spacing: 7) {
                        Capsule().fill(time > 0 ? accent.opacity(today ? 1 : 0.54) : Design.divider(scheme))
                            .frame(width: 14, height: max(2, min(76, 76 * CGFloat(time) / CGFloat(peak))))
                        Text(day.date.formatted(.dateTime.weekday(.narrow))).font(.caption)
                            .foregroundStyle(today ? accent : muted)
                        Text(day.date.formatted(.dateTime.day())).font(.subheadline)
                    }.frame(maxWidth: .infinity, minHeight: 120, alignment: .bottom).contentShape(Rectangle())
                }.buttonStyle(Press()).accessibilityLabel(label).accessibilityHint("Open day").help(label)
            }
        }
    }

    var body: some View {
        let week = report
        let live = week.days.first { $0.log.entries.contains(where: \.running) }
        VStack(alignment: .leading, spacing: 18) {
            period(week)
            LedgerTime(running: live != nil, log: live?.log ?? DayLog(), offset: store.plan.offset) { delta in
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(duration(week.total + delta)) focused").font(Design.summaryHeading).monospacedDigit()
                    Text("\(week.completed) completed").foregroundStyle(muted)
                    chart(week, delta: delta)
                }.padding(18).background(Design.surface(scheme), in: RoundedRectangle(cornerRadius: Design.cardRadius))
                Text("Focus by task").font(Design.sectionHeading).accessibilityAddTraits(.isHeader)
                if week.rows.isEmpty {
                    Text("No focus time recorded this week.").foregroundStyle(muted)
                }
                ForEach(week.rows) { row in
                    HStack(alignment: .firstTextBaseline) {
                        Text(row.title).font(Design.actionLabel)
                        Spacer()
                        Text(duration(row.milliseconds + (row.running ? delta : 0))).monospacedDigit()
                            .foregroundStyle(row.running ? accent : muted).fixedSize()
                    }
                }
            }
        }
    }
}
