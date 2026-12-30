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
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(accent).frame(width: 3, height: 20).padding(.leading, 4)
                                    }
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

    private func label(_ item: Destination, highlighted: Bool) -> some View {
        let name = item == .day && highlighted && !today ? "Day" : item.rawValue
        let index = CGFloat(Destination.allCases.firstIndex(of: item)!)
        let emphasis = max(0, 1 - abs(position - index))
        return HStack(spacing: 5) {
            Image(systemName: item.symbol)
                .font(.system(size: Design.mobileIcon)).controlSymbol()
            if desktop || highlighted {
                Text(name).font(Design.actionLabel).lineLimit(1)
                    .minimumScaleFactor(0.4).allowsTightening(true)
                    .transition(.opacity)
            }
        }.padding(.horizontal, 4)
            .foregroundStyle(highlighted ? Design.focusSignal(scheme) : Design.muted(scheme))
            .frame(minWidth: Design.controlTarget, maxWidth: highlighted && !desktop ? 142 : .infinity,
                   minHeight: height)
            .background(Design.focusSignal(scheme).opacity(0.13 * Double(emphasis)), in: Capsule())
    }

    var body: some View {
        let preview = Destination.allCases[Int(position.rounded())]
        HStack(spacing: 0) {
            ForEach(Destination.allCases, id: \.self) { item in
                let active = destination == item
                let restoresDay = UIDevice.current.userInterfaceIdiom == .phone && item == .day && !today
                let name = item == .inbox && inboxCount > 0 ? "Inbox, \(inboxCount) open" :
                    restoresDay ? "Day" : item.rawValue
                Button { open(item) } label: {
                    label(item, highlighted: active)
                        .opacity(preview == destination ? 1 : 0)
                        .contentShape(Rectangle())
                }.buttonStyle(Press(scale: 0.95))
                    .layoutPriority(active && !desktop ? 1 : 0)
                    .accessibilityLabel("Open \(name)").help(name)
                    .accessibilityHint(active && restoresDay ? "Return to Today" : "")
                    .accessibilityAddTraits(active && (item != .day || today || restoresDay) ? .isSelected : [])
            }
        }
            // Preview the destination without changing any hit bounds. A
            // cancelled pan simply reveals the original controls again.
            .overlay {
                if preview != destination {
                    HStack(spacing: 0) {
                        ForEach(Destination.allCases, id: \.self) { item in
                            label(item, highlighted: item == preview)
                                .layoutPriority(item == preview && !desktop ? 1 : 0)
                        }
                    }.allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .padding(4).background(Design.surface(scheme), in: Capsule())
            .animation(reduced ? nil : .smooth(duration: 0.2), value: destination)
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
    @State private var selectedDay: Date?
    private var muted: Color { Design.muted(scheme) }
    private var accent: Color { Design.focusSignal(scheme) }
    private var detail: Font { Design.detailLabel }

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
        let crossYear = !Calendar.current.isDate(first, equalTo: last, toGranularity: .year)
        let start = crossYear ? first.formatted(.dateTime.month().day().year()) : first.formatted(.dateTime.month().day())
        let end = crossYear ? last.formatted(.dateTime.month().day().year()) : last.formatted(.dateTime.month().day())
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(weeksBack == 0 ? "This week" : weeksBack == 1 ? "Last week" : first.formatted(.dateTime.year()))
                    .font(Design.sectionHeading)
                Text("\(start) – \(end)").font(detail).foregroundStyle(muted)
            }
            Spacer()
            Button { selectedDay = nil; weeksBack += 1 } label: {
                Image(systemName: "chevron.backward").controlSymbol().frame(width: Design.controlTarget, height: Design.controlTarget)
            }.accessibilityLabel("Previous week").help("Previous week")
            Button { selectedDay = nil; weeksBack -= 1 } label: {
                Image(systemName: "chevron.forward").controlSymbol().frame(width: Design.controlTarget, height: Design.controlTarget)
            }.accessibilityLabel("Next week").help("Next week").disabled(weeksBack == 0).opacity(weeksBack == 0 ? 0.3 : 1)
        }.buttonStyle(Press())
    }

    private func column(_ day: WeekReport.Day, time: Int64, peak: Int64) -> some View {
        let today = Calendar.current.isDateInToday(day.date)
        let selected = selectedDay == day.date
        let label = day.date.formatted(.dateTime.weekday(.wide).month().day()) + ", " + duration(time)
        return Button { selectedDay = selected ? nil : day.date } label: {
            VStack(spacing: 6) {
                Capsule().fill(time > 0 ? accent : muted)
                    .frame(width: 14, height: time == 0 ? 2 : max(5, 76 * CGFloat(time) / CGFloat(peak)))
                    .frame(height: 76, alignment: .bottom)
                Text(day.date.formatted(.dateTime.weekday(.narrow)))
                    .font(.custom("GoogleSans-Regular", size: Design.weekday, relativeTo: .caption))
                    .foregroundStyle(today || selected ? accent : muted)
                Text(day.date.formatted(.dateTime.day())).font(detail)
                    .foregroundStyle(selected ? Design.canvas(scheme) : today ? accent : Design.ink(scheme))
                    .padding(.horizontal, 4).frame(minWidth: 26, minHeight: 26)
                    .background { if selected { Capsule().fill(accent) } }
            }.lineLimit(1).minimumScaleFactor(0.55)
                .frame(maxWidth: .infinity, alignment: .bottom).contentShape(Rectangle())
        }.buttonStyle(Press()).accessibilityLabel(label)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityHint(selected ? Design.showWeek : "Filter focus by task for this day").help(label)
    }

    private func chart(_ week: WeekReport, live: Date?, delta: Int64) -> some View {
        let peak = max(60_000, week.days.map { $0.log.total + ($0.date == live ? delta : 0) }.max() ?? 0)
        return HStack(alignment: .bottom, spacing: 0) {
            ForEach(week.days) { day in
                column(day, time: day.log.total + (day.date == live ? delta : 0), peak: peak)
            }
        }
    }

    private func dayActions(_ date: Date, time: Int64) -> some View {
        let title = Text(date.formatted(.dateTime.weekday(.abbreviated).month().day()) + " · " + duration(time))
            .font(detail).monospacedDigit()
        let actions = HStack(spacing: 16) {
            Button { selectedDay = nil } label: {
                Text(Design.showWeek).frame(minHeight: Design.controlTarget)
            }
            Button { open(date) } label: {
                Text(Design.openDay).frame(minHeight: Design.controlTarget)
            }
        }.font(Design.actionLabel).foregroundStyle(accent).buttonStyle(Press())
        return ViewThatFits(in: .horizontal) {
            HStack { title; Spacer(minLength: 12); actions }
            VStack(alignment: .leading, spacing: 0) { title; actions }
        }
    }

    var body: some View {
        let week = report
        let live = week.days.first { $0.log.entries.contains(where: \.running) }
        let selected = week.days.first { $0.date == selectedDay }
        let breakdown = selected.map { WeekReport(days: [$0], tasks: store.plan.tasks) } ?? week
        VStack(alignment: .leading, spacing: 18) {
            period(week)
            LedgerTime(running: live != nil, log: live?.log ?? DayLog(), offset: store.plan.offset) { delta in
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(duration(week.total + delta)) focused").font(Design.summaryHeading).monospacedDigit()
                        Text("\(week.completed) completed").font(detail).foregroundStyle(muted)
                    }.padding(.horizontal, 14)
                    chart(week, live: live?.date, delta: delta)
                }.padding(.vertical, 16).padding(.horizontal, 4)
                    .background(Design.surface(scheme), in: RoundedRectangle(cornerRadius: Design.cardRadius))
                VStack(alignment: .leading, spacing: 4) {
                    Text(Design.focusByTask).font(Design.sectionHeading).accessibilityAddTraits(.isHeader)
                    if let selected {
                        dayActions(selected.date, time: selected.log.total + (selected.date == live?.date ? delta : 0))
                    }
                }
                if breakdown.rows.isEmpty {
                    Text(selected == nil ? "No focus time recorded this week." : "No focus time recorded on this day.")
                        .font(detail).foregroundStyle(muted)
                }
                ForEach(breakdown.rows) { row in
                    HStack(alignment: .firstTextBaseline) {
                        Text(row.title).font(Design.actionLabel)
                        Spacer()
                        Text(duration(row.milliseconds + (row.running ? delta : 0))).font(detail).monospacedDigit()
                            .foregroundStyle(row.running ? accent : muted).fixedSize()
                    }
                }
            }
        }
    }
}
