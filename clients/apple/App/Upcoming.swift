import SwiftUI

// An implicit selection follows tomorrow across midnight. An explicit one
// keeps its local date, independently of the range being browsed.
struct UpcomingCalendar: Equatable {
    private(set) var selected: String?
    private(set) var choosingDate = false
    private var page: String?

    static func tomorrow(from now: Date = .now) -> Date {
        Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now
    }

    var captureDay: String { selected ?? Self.tomorrow().day }

    var anchor: Date {
        (page ?? selected).flatMap { Date.localDay.date(from: $0) } ?? Self.tomorrow()
    }

    mutating func chooseDate() {
        guard selected == nil else { return }
        page = nil
        choosingDate = true
    }

    mutating func browse(_ step: Int, expanded: Bool) {
        #if os(macOS)
        guard choosingDate || selected != nil else { return }
        #endif
        let unit: Calendar.Component = expanded ? .month : .weekOfYear
        guard let next = Calendar.current.date(byAdding: unit, value: step, to: anchor) else { return }
        // Month arithmetic can clamp the 31st to the 28th. Returning to the
        // original range should collapse onto the same week as before paging.
        let home = selected.flatMap { Date.localDay.date(from: $0) } ?? Self.tomorrow()
        page = Calendar.current.isDate(next, equalTo: home, toGranularity: unit) ? nil : next.day
    }

    mutating func select(_ date: Date?) {
        selected = date?.day
        choosingDate = false
        page = nil
    }
}

extension Item {
    func recurrenceLabel(preview: Bool) -> String {
        self.repeat.capitalized + (preview ? " " + Design.preview : "")
    }
}

#if os(macOS)
extension View {
    // These controls are keyboard return destinations even when the system
    // skips activation-only buttons during keyboard navigation.
    func keyboardActivation<Value: Hashable>(_ focus: FocusState<Value>.Binding, equals value: Value,
                                             action: @escaping () -> Void) -> some View {
        focusable(true, interactions: .edit)
            .focused(focus, equals: value)
            .focusEffectDisabled()
            .onKeyPress(keys: [.return, .space], phases: .down) { key in
                guard focus.wrappedValue == value, key.modifiers.isEmpty else { return .ignored }
                action()
                return .handled
            }
    }

    func upcomingFocus<Value: Hashable>(_ focus: FocusState<Value>.Binding, equals value: Value,
                                        accent: Color, horizontalOutset: CGFloat = 0,
                                        action: @escaping () -> Void) -> some View {
        keyboardActivation(focus, equals: value, action: action)
            .overlay {
                if focus.wrappedValue == value {
                    RoundedRectangle(cornerRadius: Design.sidebarRowRadius, style: .continuous)
                        .strokeBorder(accent, lineWidth: 2)
                        .padding(.horizontal, -horizontalOutset)
                        .allowsHitTesting(false)
                }
            }
    }
}
#endif

struct UpcomingList: View {
    let days: [UpcomingDay]
    let height: CGFloat
    let highlighted: String?
    let visible: Bool
    let open: (Date) -> Void
    let edit: (Item) -> Void
    var session: Session?
    #if os(macOS)
    @State private var opened: String?
    #endif
    @FocusState private var keyboardFocus: String?
    @AccessibilityFocusState private var voiceFocus: String?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    private var muted: Color { Design.muted(scheme) }
    private var accent: Color { Design.focusSignal(scheme) }
    private var detail: Font { Design.detailLabel }
    private var titleInset: CGFloat {
        #if os(iOS)
        TaskRow.titleInset
        #else
        Design.groupInset
        #endif
    }

    var body: some View {
        if days.isEmpty {
            Text("No upcoming tasks")
                .font(Design.summaryHeading).foregroundStyle(muted)
                .multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, minHeight: max(80, height - 240))
        } else {
            LazyVStack(alignment: .leading, spacing: Design.rowGap) {
                ForEach(days) { day in
                    if let date = Date.localDay.date(from: day.id) {
                        header(date, count: day.rows.count, minutes: day.minutes)
                            #if os(macOS)
                            .upcomingFocus($keyboardFocus, equals: day.id, accent: accent, horizontalOutset: 9) {
                                openGroup(date)
                            }
                            #if FOCUS_SMOKE_TEST
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                                ClockRenderProbe.groupFrames[day.id] = $0
                            }
                            #endif
                            #else
                            .focused($keyboardFocus, equals: day.id)
                            #endif
                            .accessibilityFocused($voiceFocus, equals: day.id)
                            .padding(.top, day.id == days.first?.id ? 0 : groupGap)
                        ForEach(day.rows) { row in
                            taskRow(row, day: day, date: date)
                                .focused($keyboardFocus, equals: row.id)
                                .accessibilityFocused($voiceFocus, equals: row.id)
                                #if os(iOS)
                                .modifier(RowMove(id: row.id))
                                #endif
                                .id(row.id)
                        }
                    }
                }
            }
            #if os(macOS)
            .task(id: visible) {
                guard visible, let opened else { return }
                // Let the retained list rejoin the focus chain after the
                // selected agenda releases it. Leave the scroll offset alone.
                await Task.yield()
                guard !Task.isCancelled else { return }
                keyboardFocus = opened
                voiceFocus = opened
                self.opened = nil
            }
            #if FOCUS_SMOKE_TEST
            .onChange(of: keyboardFocus, initial: true) { _, id in ClockRenderProbe.groupFocus = id }
            #endif
            #endif
        }
    }

    private var groupGap: CGFloat {
        #if os(iOS)
        6
        #else
        12
        #endif
    }

    private func dateText(_ date: Date) -> String {
        Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
            ? date.formatted(.dateTime.month(.abbreviated).day())
            : date.formatted(.dateTime.month(.abbreviated).day().year())
    }

    private func openGroup(_ date: Date) {
        #if os(macOS)
        opened = date.day
        #endif
        open(date)
    }

    private func header(_ date: Date, count: Int, minutes: Int) -> some View {
        let tomorrow = Calendar.current.isDateInTomorrow(date)
        let name = tomorrow ? "Tomorrow" : date.formatted(.dateTime.weekday(.wide))
        let stamp = dateText(date)
        let title = Text(name).font(Design.sectionHeading.weight(.medium)).foregroundStyle(accent)
        let planned = count > 1 && minutes > 0 ? Design.plannedDuration(minutes) : ""
        let tasks = count == 1 ? "1 task" : "\(count) tasks"
        let estimate = minutes > 0 ? ", \(Design.durationText(minutes)) planned" : ""
        return Button { openGroup(date) } label: {
            HStack(spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        title
                        Text(stamp)
                        Spacer(minLength: 0)
                        if !planned.isEmpty { Text(planned).monospacedDigit() }
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        title
                        Text(planned.isEmpty ? stamp : "\(stamp) · \(planned)")
                    }.padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                }
                Image(systemName: "chevron.forward").font(.caption).controlSymbol().foregroundStyle(accent)
            }
            .font(detail).foregroundStyle(muted).multilineTextAlignment(.leading)
            #if os(iOS)
            .padding(.top, 10)
            #endif
            .frame(maxWidth: .infinity, minHeight: Design.controlTarget, alignment: .leading)
            #if os(iOS)
            .contentShape(Rectangle())
            #endif
        }
        .buttonStyle(Press()).accessibilityAddTraits(.isHeader)
        .accessibilityLabel("\(name), \(stamp)")
        .accessibilityValue(tasks + estimate)
        .accessibilityHint("Open day").help("Open day")
    }

    private func taskRow(_ row: AgendaChoice, day: UpcomingDay, date: Date) -> some View {
        let task = row.task
        let preview = row.projectedDay != nil
        let selected = highlighted == row.id
        let details = metadata(task, preview: preview)
        #if os(iOS)
        let action = "Open \(date.formatted(date: .long, time: .omitted))"
        let inset: CGFloat = height < 350 ? 6 : 10
        let lift: CGFloat = row.id == day.rows.first?.id ? 6 : 0
        #else
        let action = preview ? "Open \(date.formatted(date: .long, time: .omitted))" : "Edit task"
        #endif
        return Button {
            #if os(iOS)
            open(date)
            #else
            if preview { opened = row.id; open(date) } else { edit(task) }
            #endif
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(task.title).font(Design.taskHeading).foregroundStyle(Design.ink(scheme))
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                if !details.isEmpty {
                    Text(details).font(detail).monospacedDigit().foregroundStyle(Design.detailInk(scheme))
                }
            }
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            #if os(macOS)
            .padding(.horizontal, Design.groupInset).padding(.vertical, Design.groupVerticalInset)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            #else
            .padding(.leading, titleInset).padding(.trailing, Design.groupInset)
            .padding(.top, inset - lift).padding(.bottom, inset + lift)
            .frame(maxWidth: .infinity, minHeight: Design.controlTarget + (height < 350 ? 0 : 8), alignment: .leading)
            #endif
            .modifier(GroupedRowSurface(first: row.id == day.rows.first?.id, last: row.id == day.rows.last?.id,
                                       titleInset: titleInset, selected: selected))
        }.buttonStyle(Press()).accessibilityHint(action).help(action)
            #if os(macOS) && FOCUS_SMOKE_TEST
            .onChange(of: details, initial: true) { _, value in
                if !preview, session?.isActive(task) == true { ClockRenderProbe.upcomingDetails = value }
            }
            #endif
    }

    private func metadata(_ task: Item, preview: Bool) -> String {
        var parts = [String]()
        #if os(macOS)
            if !preview, let session, session.isActive(task) {
                parts.append(session.desktopRowPhase)
            }
        #endif
        if let minute = task.minute {
            // Format a wall-clock minute with the user's hour cycle, even
            // if that time falls in a daylight-saving gap on the task date.
            let time = Date(timeIntervalSinceReferenceDate: Double(minute * 60))
            parts.append(time.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: .gmt)))
        }
        if task.minutes > 0 { parts.append(Design.durationText(task.minutes)) }
        if task.repeat != "none" { parts.append(task.recurrenceLabel(preview: preview)) }
        return parts.joined(separator: " · ")
    }
}
