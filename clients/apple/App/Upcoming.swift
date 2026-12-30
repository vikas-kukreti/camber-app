import SwiftUI

extension Item {
    func recurrenceLabel(preview: Bool) -> String {
        self.repeat.capitalized + (preview ? " " + Design.preview : "")
    }
}

struct UpcomingList: View {
    let days: [UpcomingDay]
    let height: CGFloat
    let highlighted: String?
    let open: (Date) -> Void
    let edit: (Item) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    private var muted: Color { Design.muted(scheme) }
    private var accent: Color { Design.focusSignal(scheme) }
    private var detail: Font { Design.detailLabel }

    var body: some View {
        if days.isEmpty {
            VStack(spacing: 14) {
                Text("No upcoming tasks")
                    .font(height < 350 ? Design.summaryHeading : Design.emptyHeading)
                    .multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                planTomorrow
            }
            .frame(maxWidth: .infinity, minHeight: max(0, height - 120))
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                // When tomorrow already has work, its header is the shortcut.
                if days.first?.id != tomorrow.day {
                    planTomorrow
                }
                ForEach(days) { day in
                    if let date = Date.localDay.date(from: day.id) {
                        header(date, count: day.rows.count, minutes: day.minutes)
                            .padding(.top, day.id == days.first?.id ? 0 : 12)
                        ForEach(day.rows) { row in
                            taskRow(row, day: day, date: date)
                                #if os(iOS)
                                .modifier(RowMove(id: row.id))
                                #endif
                                .id(row.id)
                        }
                    }
                }
            }
        }
    }

    private var tomorrow: Date { Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now }

    private func dateText(_ date: Date) -> String {
        Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
            ? date.formatted(.dateTime.month(.abbreviated).day())
            : date.formatted(.dateTime.month(.abbreviated).day().year())
    }

    private var planTomorrow: some View {
        Button { open(tomorrow) } label: {
            Label("Plan tomorrow  ·  \(dateText(tomorrow))", systemImage: "calendar")
                .font(Design.actionLabel).foregroundStyle(accent)
                .padding(.horizontal, 16).padding(.vertical, 9)
                .background(Design.focusField(scheme), in: RoundedRectangle(cornerRadius: Design.cardRadius))
                .frame(minHeight: Design.controlTarget)
        }.buttonStyle(Press()).accessibilityLabel("Plan tomorrow")
            .accessibilityValue(tomorrow.formatted(date: .complete, time: .omitted))
            .accessibilityHint("Open tomorrow’s agenda")
    }

    private func header(_ date: Date, count: Int, minutes: Int) -> some View {
        let tomorrow = Calendar.current.isDateInTomorrow(date)
        let name = tomorrow ? "Tomorrow" : date.formatted(.dateTime.weekday(.wide))
        let stamp = dateText(date)
        let title = Text(name).font(Design.sectionHeading.weight(.medium)).foregroundStyle(accent)
        let planned = count > 1 && minutes > 0 ? Design.plannedDuration(minutes) : ""
        let tasks = count == 1 ? "1 task" : "\(count) tasks"
        let estimate = minutes > 0 ? ", \(Design.durationText(minutes)) planned" : ""
        return Button { open(date) } label: {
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
                Image(systemName: "chevron.forward").font(.caption.weight(.medium)).foregroundStyle(accent)
            }
            .font(detail).foregroundStyle(muted).multilineTextAlignment(.leading)
            .frame(minHeight: Design.controlTarget)
        }
        .buttonStyle(Press()).accessibilityAddTraits(.isHeader)
        .accessibilityLabel("\(name), \(stamp)")
        .accessibilityValue(tasks + estimate)
        .accessibilityHint("Open day").help(tomorrow ? "Plan tomorrow" : "Open day")
    }

    private func taskRow(_ row: AgendaChoice, day: UpcomingDay, date: Date) -> some View {
        let task = row.task
        let preview = row.projectedDay != nil
        let selected = highlighted == row.id
        let details = metadata(task, preview: preview)
        let action = preview ? "Open \(date.formatted(date: .long, time: .omitted))" : "Edit task"
        return Button {
            if preview { open(date) } else { edit(task) }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(task.title).font(Design.taskHeading).foregroundStyle(Design.ink(scheme))
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                if !details.isEmpty {
                    Text(details).font(detail).monospacedDigit().foregroundStyle(Design.detailInk(scheme))
                }
            }
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16).padding(.vertical, height < 350 ? 6 : 10)
            .frame(maxWidth: .infinity, minHeight: Design.controlTarget + (height < 350 ? 0 : 8), alignment: .leading)
            .modifier(AgendaRowSurface(first: row.id == day.rows.first?.id, last: row.id == day.rows.last?.id,
                                       inset: 16, hovered: selected))
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: Design.cardRadius).strokeBorder(accent, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
        }.buttonStyle(Press()).accessibilityHint(action).help(action)
    }

    private func metadata(_ task: Item, preview: Bool) -> String {
        var parts = [String]()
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
