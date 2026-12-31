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

    extension AgendaSections {
        // Feed the existing fade the requested destination immediately. Only
        // project the last task, while its exact completed version is live.
        func previewingUndo(_ versions: [String: String]) -> Self {
            guard !versions.isEmpty, finished,
                  let index = completed.firstIndex(where: { versions[$0.id] == $0.version }) else { return self }
            var result = self
            var task = result.completed.remove(at: index)
            task.done = false
            result.open = [task]
            result.featured = task
            return result
        }
    }

    private struct TodaySnapshot: Equatable {
        enum Scene: Hashable { case open, tasks, finished }
        let sections: AgendaSections
        let animate: Bool

        var scene: Scene {
            if !sections.open.isEmpty || !sections.overdue.isEmpty { return .tasks }
            return sections.completed.isEmpty ? .open : .finished
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.animate == rhs.animate && lhs.sections.open == rhs.sections.open &&
                lhs.sections.overdue == rhs.sections.overdue && lhs.sections.completed == rhs.sections.completed
        }
    }

    // Keep one list mounted. A transition between two SwiftUI subtrees can
    // retain departing rows and match them to Completed across the heading.
    struct TodayList<Content: View>: View {
        let sections: AgendaSections
        let animate: Bool
        @ViewBuilder let content: (AgendaSections) -> Content
        @State private var displayed: TodaySnapshot?
        @State private var pending: TodaySnapshot?
        @State private var opacity = 1.0
        @State private var revision = 0
        private var fade: Animation { .easeInOut(duration: Double(Design.phaseMs) / 2000) }

        var body: some View {
            let live = TodaySnapshot(sections: sections, animate: animate)
            let previous = displayed ?? live
            let changing = previous.scene != live.scene
            let leaving = animate && previous.animate && changing
            let visible = leaving ? previous : live
            VStack(spacing: 0) {
                content(visible.sections)
                    .id(visible.scene)
                    .transition(.identity)
            }
            .transaction { transaction in
                if changing || opacity == 0 {
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
            }
            .opacity(animate ? opacity : 1)
            .allowsHitTesting(!leaving)
            .accessibilityHidden(leaving)
            .onChange(of: live, initial: true) { _, next in update(next) }
            .onChange(of: opacity == 0 && pending == nil && !leaving) { _, ready in
                // Reveal only after the new list has mounted, even if several
                // updates coalesce into the frame where the old one retired.
                if ready { withAnimation(animate ? fade : nil) { opacity = 1 } }
            }
        }

        private func update(_ next: TodaySnapshot) {
            guard next.animate, let current = displayed, current.animate, current.scene != next.scene else {
                // Undo can arrive before the fade finishes. Invalidate that
                // completion and reverse from the current presentation opacity.
                revision += 1
                pending = nil
                displayed = next
                if opacity == 0 { withAnimation(next.animate ? fade : nil) { opacity = 1 } }
                return
            }
            if pending != nil {
                pending = next
                return
            }
            if opacity == 0 {
                // Another edit landed exactly between removal and reveal.
                displayed = next
                return
            }
            pending = next
            revision += 1
            let ticket = revision
            withAnimation(fade, completionCriteria: .removed) {
                opacity = 0
            } completion: {
                guard ticket == revision, let latest = pending else { return }
                var swap = Transaction(animation: nil)
                swap.disablesAnimations = true
                withTransaction(swap) {
                    displayed = latest
                    pending = nil
                }
            }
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
struct PlanSidebar: View {
    let width: CGFloat
    let short: Bool
    let destination: Destination
    let settings: Bool
    let inboxCount: Int
    let open: (Destination) -> Void
    let showingTool: Bool
    let suggest: () -> Void
    let preferences: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.opaquePlan) private var opaque
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.controlActiveState) private var windowState
    @Environment(\.isEnabled) private var enabled
    @Environment(\.dynamicTypeSize) private var typeSize
    @Namespace private var selection
    @FocusState private var focused: String?
    @State private var returnFocus: String?

    private func row(_ item: NavigationItem, presentation: SidebarPresentation,
                     selected: Bool? = nil, action: @escaping () -> Void) -> some View {
        SidebarButton(item: item, presentation: presentation, selected: selected,
                      selection: selection, focus: $focused) {
            if selected == nil { returnFocus = focused == item.title ? item.title : nil }
            action()
        }
    }

    private var canRestore: Bool { !showingTool && enabled && windowState == .key }

    var body: some View {
        let presentation = SidebarPresentation(width: width, typeSize: typeSize)
        VStack(spacing: Design.sidebarItemGap) {
            ForEach(Destination.allCases, id: \.self) { item in
                row(item.navigationItem(inboxCount: inboxCount), presentation: presentation,
                    selected: !settings && item == destination) { open(item) }
            }
            Spacer(minLength: Design.sidebarInset)
            row(NavigationItem(title: SidebarPresentation.suggestions, symbol: "lightbulb", hint: "Suggestions for Today"),
                presentation: presentation, action: suggest)
            row(NavigationItem(title: "Settings", symbol: "slider.horizontal.3"), presentation: presentation,
                selected: settings, action: preferences)
        }.padding(.horizontal, presentation.inset)
            .padding(.top, short ? 12 : 22)
            .padding(.bottom, short ? 8 : 16)
            .frame(width: width).frame(maxHeight: .infinity, alignment: .top)
            .background {
                // Mix the dock neutral in sRGB before the display profile is
                // applied. Only the remaining transparency reveals the sidebar.
                let surface = Design.sidebarSurfacePercent / 100
                let material = (1 - surface) * (1 - Design.sidebarCanvasPercent / 100)
                ZStack {
                    if !opaque { MacSidebarMaterial() }
                    Design.canvas(scheme).toward(Design.surface(scheme), by: surface)
                        .opacity(opaque ? 1 : Double(1 - material))
                }
                .ignoresSafeArea(.container, edges: .vertical)
                .allowsHitTesting(false).accessibilityHidden(true)
            }
            .overlay(alignment: .trailing) {
                Rectangle().fill(Design.edge(scheme)).frame(width: 1).ignoresSafeArea()
            }
            .onChange(of: showingTool) { _, showing in
                if showing && returnFocus != nil { focused = nil }
            }
            .task(id: canRestore) {
                // A sheet can still own the key window when its presentation
                // binding clears.
                guard canRestore, let returnFocus else { return }
                await Task.yield()
                guard !Task.isCancelled, canRestore else { return }
                focused = returnFocus
                self.returnFocus = nil
            }
            #if FOCUS_SMOKE_TEST
            .onChange(of: settings ? "Settings" : destination.rawValue, initial: true) { _, selected in
                ClockRenderProbe.selectedTab = selected
            }
            .overlayPreferenceValue(SidebarAnchors.self) { anchors in
                GeometryReader { proxy in
                    let measurement = SidebarMeasurement(anchors, in: proxy, presentation: presentation, typeSize: typeSize)
                    Color.clear.onChange(of: measurement, initial: true) { _, current in
                        ClockRenderProbe.sidebar = current
                    }
                }.allowsHitTesting(false).accessibilityHidden(true)
            }
            .onReceive(ClockRenderProbe.requestSidebarFocus) { focused = $0 }
            .onChange(of: focused, initial: true) { _, item in
                ClockRenderProbe.sidebarFocus = item
                print("Sidebar keyboard focus:", item ?? "none", "key:", windowState == .key, "enabled:", enabled)
            }
            #endif
            .animation(reduced ? nil : Design.arrivalMotion, value: settings ? nil : destination)
    }
}
#else
struct PlanDock: View {
    let destination: Destination
    let inboxCount: Int
    let desktop: Bool
    let open: (Destination) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(TabDrag.self) private var drag
    @ScaledMetric(relativeTo: .callout) private var labelSize = Design.actionLabelSize
    private let iconWidth: CGFloat = 26
    private let gap: CGFloat = 5

    private func label(_ item: Destination, tab: CGRect, word: CGFloat, frame: TabFrame, capsule: CGRect) -> some View {
        let emphasis = frame[item]
        let extra = gap + word
        let shift = (desktop ? 1 : emphasis) * extra / 2
        let alpha = frame.captionOpacity(item, tab: tab, capsule: capsule, iconWidth: iconWidth, extra: extra)
        return Group {
            if item == .upcoming { PhoneCalendarSymbol() }
            else { Image(systemName: item.symbol).font(.system(size: Design.mobileIcon)).controlSymbol() }
        }
            .frame(width: iconWidth, height: Design.mobileTarget)
            .overlay(alignment: .leading) {
                Text(item.rawValue).font(Design.actionLabel).lineLimit(1)
                    .minimumScaleFactor(0.25).allowsTightening(true)
                    .frame(width: word).padding(.leading, iconWidth + gap)
                    .opacity(desktop ? 1 : alpha)
            }
            .padding(.trailing, 2 * shift)
            .foregroundStyle(Design.muted(scheme).toward(Design.focusSignal(scheme), by: emphasis))
            .frame(width: tab.width, height: Design.mobileTarget)
            .contentShape(Rectangle())
    }

    var body: some View {
        let pages = Destination.allCases
        let font = UIFont(name: "GoogleSans-Regular", size: labelSize) ?? .systemFont(ofSize: labelSize)
        let ideal = pages.map { ceil(($0.rawValue as NSString).size(withAttributes: [.font: font]).width) }
        return GeometryReader { bounds in
            let width = bounds.size.width
            let equal = width / CGFloat(pages.count)
            let limit = min(142, width - CGFloat(pages.count - 1) * Design.mobileTarget)
            let widths = ideal.map { desktop ? equal : min(limit, max(equal, $0 + iconWidth + gap + 20)) }
            let frame = drag.frame
            let dock = frame.dock(width: width, selectedWidths: widths)
            HStack(spacing: 0) {
                ForEach(pages.indices, id: \.self) { i in
                    let item = pages[i]
                    let word = max(1, min(ideal[i], widths[i] - iconWidth - gap - 8))
                    let tab = CGRect(x: dock.tabs.prefix(i).reduce(0, +), y: 0,
                                     width: dock.tabs[i], height: Design.mobileTarget)
                    Button { open(item) } label: {
                        label(item, tab: tab, word: word, frame: frame, capsule: dock.selection)
                    }.buttonStyle(Press(scale: 1))
                        .navigationLabel(item.navigationItem(inboxCount: inboxCount), selected: destination == item)
                }
            }
            .background(alignment: .leading) {
                Capsule().fill(Design.focusSignal(scheme).opacity(0.13))
                    .frame(width: dock.selection.width, height: dock.selection.height)
                    .padding(.leading, dock.selection.minX)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }.frame(minWidth: CGFloat(pages.count) * Design.mobileTarget).frame(height: Design.mobileTarget)
            .padding(4)
            .floatingCapsule()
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

// Keep the same partition for mouse, VoiceOver and arrow-key navigation.
// On desktop the current task leads Today and its own list, independently
// of the player. A projected repeat never represents the running occurrence.
struct AgendaSections {
    private(set) var current: Item?
    var open = [Item]()
    var overdue = [Item]()
    private(set) var featured: Item?
    var remaining: [Item] { featured == nil ? open : Array(open.dropFirst()) }
    var completed = [Item]()
    let previews: Set<String>
    private(set) var upcoming = [UpcomingDay]()

    init(_ plan: Plan, destination: Destination, day: String, today: String,
          previews: Set<String> = [], history: [Item] = [], suggested: String? = nil,
          futureRepeats: [String: Set<String>] = [:], planning: Bool = false) {
        self.previews = destination == .day && day != today ? previews : []
        var future = [String: [AgendaChoice]]()
        for item in plan.tasks {
            let projected = self.previews.contains(item.id)
            let active = plan.session?.isActive(item) == true
            #if os(macOS)
                if active && !projected {
                    let home = destination == .day && !planning && day == today
                    let source = destination == .inbox && item.day.isEmpty || destination == .day && item.day == day
                    if home || source {
                        current = item
                        continue
                    }
                }
                let includeFuture = true
            #else
                if active && !projected && destination != .upcoming { continue }
                let includeFuture = !active
            #endif
            switch destination {
            case .progress: continue
            case .upcoming:
                guard !item.done, !item.day.isEmpty else { continue }
                if includeFuture && item.day > today {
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
                if !planning && day == today && !item.day.isEmpty && item.day < today && !item.done {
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
        if destination == .day, !planning, day == today, plan.session == nil {
            let preferred = suggested.flatMap { id in open.firstIndex { $0.id == id } }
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
        if let current { tasks.insert(current, at: 0) }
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
    @Binding var weeksBack: Int
    @Binding var selectedDay: Date?
    let open: (Date) -> Void
    @Environment(\.colorScheme) private var scheme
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
            PageControls(previous: "Previous week", next: "Next week", canAdvance: weeksBack > 0) {
                selectedDay = nil
                weeksBack -= $0
            }
        }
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
                    .cardSurface(Design.surface(scheme))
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
