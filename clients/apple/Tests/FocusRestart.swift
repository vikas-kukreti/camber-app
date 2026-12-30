#if FOCUS_SMOKE_TEST
    import AppKit
    import Combine
    import SwiftUI
    import UserNotifications

    // Observe both SwiftUI render paths. Reading the shared model twice would
    // miss repeated layout of the compact clock delaying the status label.
    @MainActor
    enum ClockRenderProbe {
        // Deliver actions to the rendered Agenda, not the copy retained by
        // the startup task before SwiftUI installed the new page's focus.
        enum Navigation {
            case choose(Date), reveal(Date), back
            case suggestions(Bool, enlarged: Bool), draft(String), lift(CGFloat)
            case editor(Item?), enlargeDuration
        }
        static let navigation = PassthroughSubject<Navigation, Never>()
        static let scroll = PassthroughSubject<String, Never>()
        static let transparency = CurrentValueSubject<PlanTransparency, Never>(.system)
        static var slowPhase = false
        static var suggestionLine: CGFloat = 0
        static var player = CGSize.zero
        static var pauseFrame = CGRect.zero
        static var scheduleFrame = CGRect.zero
        static var durationPreview = CGRect.zero
        static var durationStart = CGRect.zero
        static var upcomingDetails = ""
        static var rowPhase = ""
        static var draft = ""
        static var captureFocused = false
        static var selectedRow: String?
        static var page: Destination?
        static var calendarHeight: CGFloat?
        static var detailDay: String?
        static private(set) var windowLabels = [String: Int]()
        static private(set) var expanded = false
        static private(set) var menuLabels = Set<String>()
        private static var widths = [String: CGFloat]()

        static func window(_ label: String, expanded: Bool) {
            self.expanded = expanded
            windowLabels[label, default: 0] += 1
        }
        static func menu(_ icon: NSImage, label: String, phase: String, title: String) {
            precondition(icon.isTemplate && icon.size.width > 0)
            let key = "\(phase)-\(title)-\(label.count)"
            precondition(widths[key, default: icon.size.width] == icon.size.width, "Menu digits moved")
            widths[key] = icon.size.width
            menuLabels.insert(label)
        }
    }

    private let linear = (0...255).map { channel -> Double in
        let s = Double(channel) / 255
        return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
    }

    private func luminance(_ pixels: UnsafePointer<UInt8>, _ i: Int) -> Double {
        0.2126 * linear[Int(pixels[i])] + 0.7152 * linear[Int(pixels[i + 1])]
            + 0.0722 * linear[Int(pixels[i + 2])]
    }

    // Identify solid date glyphs independently on the opaque reference, then
    // check their actual contrast against the nearby blur in each live frame.
    private struct DatePatch {
        let values: [Double]

        init(_ pixels: UnsafePointer<UInt8>, width: Int, height: Int) {
            var samples = [Double]()
            for y in 89..<104 {
                for x in 176..<341 {
                    let i = 4 * ((y * height / 628) * width + x * width / 735)
                    samples.append(luminance(pixels, i) + 0.05)
                }
            }
            values = samples
        }

        func contrast(reference: DatePatch, dark: Bool) -> Double {
            let cutoff = dark ? reference.values.max()! * 0.94 : reference.values.min()! * 1.06
            var worst = 21.0
            for (i, ref) in reference.values.enumerated() {
                guard (dark ? ref >= cutoff : ref <= cutoff) else { continue }
                let x = i % 165, y = i / 165
                var field = values[i]
                for row in max(0, y - 4)...min(14, y + 4) {
                    for col in max(0, x - 4)...min(164, x + 4) {
                        let v = values[row * 165 + col]
                        field = dark ? min(field, v) : max(field, v)
                    }
                }
                worst = min(worst, dark ? values[i] / field : field / values[i])
            }
            return worst
        }
    }

    // Sample the 735 × 628 pt window composite at native resolution. Use
    // solid glyph interiors and the least favorable adjacent background.
    private func textContrast(_ pixels: UnsafePointer<UInt8>, width: Int, height: Int,
                              dark: Bool, back: Bool, inbox: Bool) -> Double {
        // Isolate "Back" above the moving switch, or the prompt without
        // the plus, caret or shortcut. Check the word "Inbox" separately.
        let xs = back ? 590...624 : (inbox ? 268...305 : 224...279)
        let ys = back ? 57...76 : 585...605
        let left = xs.lowerBound * width / 735, right = xs.upperBound * width / 735
        let top = ys.lowerBound * height / 628, bottom = ys.upperBound * height / 628
        var glyphs = [Double]()
        var background = dark ? 0.0 : 1.0
        for y in top...bottom {
            var gap = dark ? 1.0 : 0.0
            for x in left...right {
                let i = 4 * (y * width + x)
                let luma = luminance(pixels, i)
                if y == top || y == bottom {
                    background = dark ? max(background, luma) : min(background, luma)
                } else {
                    glyphs.append(luma)
                }
                // Find clear space after "Back" even with fractional glyph placement.
                if back && x >= 620 * width / 735 {
                    gap = dark ? min(gap, luma) : max(gap, luma)
                }
            }
            if back { background = dark ? max(background, gap) : min(background, gap) }
        }
        glyphs.sort()
        // Require multiple solid pixels so a single outlier cannot pass.
        let ink = glyphs[dark ? glyphs.count - 4 : 3]
        return dark ? (ink + 0.05) / (background + 0.05) : (background + 0.05) / (ink + 0.05)
    }

    // Measure the window-server composite, including the strip *outside*
    // the capsules. Filter installation alone cannot prove live sampling.
    private struct EdgeSample {
        let header, footer, featuredField, greenPeak, sharpestStep, playerRed: Int
        let peakX, shiftedPeak, shiftedX, shiftedStep, idleFooterStep: Int
        let footerStep, settingsStep, headingStep: Int

        init(_ pixels: UnsafePointer<UInt8>, width: Int, height: Int, dark: Bool, timer: Bool) {
            // The scroll fixtures use a 735 × 628 pt window at either scale.
            func channel(_ x: Int, _ y: Int, _ c: Int) -> Int {
                Int(pixels[4 * ((y * height / 628) * width + x * width / 735) + c])
            }
            func distance(_ x: Int, _ y: Int) -> Int {
                let value = channel(x, y, dark ? 1 : 0)
                return dark ? value : 255 - value
            }
            func contrast(_ xs: ClosedRange<Int>, _ ys: ClosedRange<Int>) -> Int {
                var step = 0
                for y in ys {
                    for x in xs { step = max(step, abs(distance(x, y) - distance(x - 1, y))) }
                }
                return step
            }
            header = distance(500, 68)
            footer = distance(480, timer ? 547 : 569)
            featuredField = distance(500, 103)
            playerRed = channel(395, 583, 0)
            // The featured play circle moves from below Search to above it.
            // A sharp circle has a steep edge; a solid bar has no peak.
            func signal(_ y: Int) -> (peak: Int, x: Int, step: Int) {
                let base = distance(636, y)
                var previous = base, peak = base, position = 636, step = 0
                for x in 637...706 {
                    let value = distance(x, y)
                    if value > peak { peak = value; position = x }
                    step = max(step, abs(value - previous))
                    previous = value
                }
                return (peak - base, position, step)
            }
            let lower = signal(103), upper = signal(50)
            greenPeak = lower.peak
            peakX = lower.x
            sharpestStep = lower.step
            shiftedPeak = upper.peak
            shiftedX = upper.x
            shiftedStep = upper.step
            idleFooterStep = contrast(216...390, 565...572)
            // Row text under the player and Settings heading must diffuse;
            // foreground Today text above the filter must remain sharp.
            footerStep = contrast(216...390, 544...550)
            settingsStep = contrast(240...540, 78...85)
            headingStep = contrast(185...248, 56...76)
        }
    }

    private func checkUpcoming(active: Session) {
        let today = "2026-12-31", tomorrow = "2027-01-01", saturday = "2027-01-02"
        var plan = Plan()
        plan.session = active
        plan.tasks = [
            Item(id: "inbox"), Item(id: "today", day: today), Item(id: "past", day: "2026-12-30"),
            Item(id: "closed", day: tomorrow, minutes: 90, done: true),
            Item(id: active.task, day: tomorrow, minutes: 60, repeat: "daily"),
        ]
        precondition(AgendaSections(plan, destination: .upcoming, day: saturday, today: today).open.map(\.id) == [active.task])
        let running = AgendaSections(plan, destination: .upcoming, day: saturday, today: today,
                                     futureRepeats: [saturday: [active.task]])
        precondition(running.open.map(\.id) == [active.task] && running.upcoming.map(\.id) == [tomorrow, saturday])
        let previews = running.visible(completedExpanded: false)
        precondition(previews.count == 2 && previews[0].task.id == active.task && previews[0].projectedDay == nil)
        precondition(previews[1].task.id == active.task && previews[1].projectedDay == saturday)
        let activeDay = AgendaSections(plan, destination: .day, day: tomorrow, today: today, planning: true)
        precondition(activeDay.current?.id == active.task && activeDay.visible(completedExpanded: false).count == 1)
        plan.tasks.removeAll { $0.id == active.task }
        plan.tasks += [
            Item(id: "later", day: "2027-03-01", minute: 0),
            Item(id: "anytime", day: tomorrow, minutes: 25),
            Item(id: "afternoon", day: tomorrow, minute: 840),
            Item(id: "series", day: tomorrow, minute: 540, minutes: 45, repeat: "daily"),
            Item(id: "midnight", day: saturday, minute: 0, minutes: 5),
        ]
        let sections = AgendaSections(plan, destination: .upcoming, day: saturday, today: today,
                                      futureRepeats: [tomorrow: ["series"], saturday: ["series"]])
        precondition(sections.upcoming.map(\.id) == [tomorrow, saturday, "2027-03-01"])
        precondition(sections.upcoming.map(\.minutes) == [70, 50, 0])
        precondition(sections.open.map(\.id) == ["series", "afternoon", "anytime", "midnight", "later"])
        let choices = sections.visible(completedExpanded: true)
        precondition(choices.map(\.task.id) == ["series", "afternoon", "anytime", "midnight", "series", "later"])
        precondition(Set(choices.map(\.id)).count == choices.count)
        precondition(choices.compactMap(\.projectedDay) == [saturday] && choices[4].task.day == tomorrow)
        precondition(choices[0].task.recurrenceLabel(preview: false) == "Daily")
        precondition(choices[4].task.recurrenceLabel(preview: true) == "Daily preview")
        plan.session = nil
        let selected = AgendaSections(plan, destination: .day, day: saturday, today: today,
                                      previews: ["series"], suggested: "midnight", planning: true)
        precondition(selected.featured == nil && selected.overdue.isEmpty)
        precondition(selected.visible(completedExpanded: false).map(\.id) == ["midnight", "series"])
        let past = AgendaSections(plan, destination: .day, day: "2026-12-30", today: today)
        precondition(past.featured == nil && past.remaining.map(\.id) == ["past"])
        let sameDay = AgendaSections(plan, destination: .day, day: today, today: today, planning: true)
        precondition(sameDay.featured == nil && sameDay.overdue.isEmpty && sameDay.remaining.map(\.id) == ["today"])
        var calendar = UpcomingCalendar()
        let tomorrowDate = Date.localDay.date(from: tomorrow)!
        precondition(UpcomingCalendar.tomorrow(from: Date.localDay.date(from: today)!).day == tomorrow)
        precondition(calendar.selected == nil && calendar.captureDay == calendar.anchor(detail: false).day)
        calendar.browse(1, expanded: false)
        let overview = calendar.anchor(detail: false).day
        precondition(calendar.selected == nil && overview != calendar.captureDay)
        calendar.select(tomorrowDate)
        calendar.browse(1, expanded: true)
        precondition(calendar.anchor(detail: true).day == "2027-02-01" && calendar.captureDay == tomorrow)
        calendar.browse(-1, expanded: true)
        precondition(calendar.anchor(detail: true).day == tomorrow && calendar.selected == tomorrow)
        let monthEnd = Date.localDay.date(from: "2027-01-31")!
        calendar.select(monthEnd)
        calendar.browse(1, expanded: true)
        calendar.browse(-1, expanded: true)
        precondition(calendar.anchor(detail: true).day == monthEnd.day)
        calendar.select(nil)
        precondition(calendar.selected == nil && calendar.anchor(detail: false).day == overview)
    }

    private func checkWeekReport() {
        let first = Date.localDay.date(from: "2026-12-31")!
        let second = Date.localDay.date(from: "2027-01-01")!
        let before = DayLog(
            completed: [Item(id: "history:read", day: first.day, done: true, series: "read")],
            entries: [.init(task: "history:read", title: "Read", ms: 60_000, displayMs: 60_000, running: false)],
            total: 60_000)
        let after = DayLog(entries: [
            .init(task: "read", title: "Read", ms: 20_000, displayMs: 20_000, running: true),
            .init(task: "", title: "Other", ms: 30_000, displayMs: 30_000, running: false)
        ], total: 50_000)
        let tasks = [Item(id: "single", day: second.day, done: true), Item(id: "read", day: second.day)]
        let days = [WeekReport.Day(date: first, log: before), WeekReport.Day(date: second, log: after)]
        let week = WeekReport(days: days, tasks: tasks)
        precondition(week.total == 110_000 && week.completed == 2)
        precondition(week.rows.map(\.id) == ["read", ""] && week.rows[0].milliseconds == 80_000)
        precondition(week.rows[0].running && !week.rows[1].running)
        let filtered = WeekReport(days: [days[0]], tasks: tasks)
        precondition(filtered.total == 60_000 && filtered.completed == 1)
        precondition(filtered.rows.count == 1 && !filtered.rows[0].running)
    }

    private func checkFocusOptions() {
        checkWeekReport()
        for (width, sidebar, content) in [(560, 88, 440), (640, 88, 520), (700, 156, 504), (740, 156, 544),
                                          (900, 184, 660), (1100, 200, 836), (1440, 200, 840)] {
            let layout = DesktopLayout(width: CGFloat(width))
            precondition(layout.sidebar == CGFloat(sidebar) && layout.content == CGFloat(content))
        }
        let today = "2026-12-13"
        var plan = Plan()
        precondition(!plan.intervals && plan.goal == 0)
        plan.tasks = [
            Item(id: "late", day: "2026-12-12"), Item(id: "timed", day: today, minute: 540),
            Item(id: "closed", day: today, done: true), Item(id: "open", day: today), Item(id: "inbox")
        ]
        precondition(plan.anytimeSuggestion(today: today)?.id == "open")
        let home = AgendaSections(plan, destination: .day, day: today, today: today)
        precondition(!home.finished && home.splitRemaining == nil)
        var mixed = plan
        mixed.tasks.insert(Item(id: "noon", day: today, minute: 720), at: 2)
        let groups = AgendaSections(mixed, destination: .day, day: today, today: today).splitRemaining
        precondition(groups?.scheduled.map(\.id) == ["noon"] && groups?.anytime.map(\.id) == ["open"])
        mixed.tasks = home.completed
        precondition(AgendaSections(mixed, destination: .day, day: today, today: today).finished)
        mixed.tasks += home.overdue
        precondition(!AgendaSections(mixed, destination: .day, day: today, today: today).finished)
        precondition(home.visible(completedExpanded: false).map(\.id) == ["timed", "late", "open"])
        precondition(home.overdue.map(\.id) == ["late"] && home.completed.map(\.id) == ["closed"])
        precondition(home.visible(completedExpanded: true).map(\.id) == ["timed", "late", "open", "completed:closed"])
        let ranked = AgendaSections(plan, destination: .day, day: today, today: today, suggested: "open")
        precondition(ranked.visible(completedExpanded: false).map(\.id) == ["open", "late", "timed"])
        let tomorrow = AgendaSections(plan, destination: .day, day: "2026-12-14", today: today)
        precondition(tomorrow.overdue.isEmpty)
        let rollover = AgendaSections(plan, destination: .day, day: "2026-12-14", today: "2026-12-14")
        precondition(rollover.featured == nil && rollover.open.isEmpty)
        precondition(rollover.visible(completedExpanded: false).map(\.id) == ["late", "timed", "open"])
        precondition(plan.nextChoices(today: today, suggested: "open").first?.id == ranked.open.first?.id)
        let quick = Store.parseCapture("Buy groceries tomorrow at 6pm", day: today, today: today)
        precondition(quick.title == "Buy groceries" && quick.day == "2026-12-14" && quick.minute == 1080)
        precondition(quick.minutes == 0 && quick.timeRange == "18:00" && quick.details == "18:00")
        let estimate = Store.parseCapture("Write 45m", day: today, today: today)
        precondition(estimate.title == "Write" && estimate.minutes == 45 && estimate.day == today)
        precondition(Store.parseCapture("Read", day: "", today: today).day.isEmpty)
        let upcomingDay = Calendar.current.date(byAdding: .day, value: 1, to: Date.now)!.day
        precondition(Design.captureLabel(day: upcomingDay, upcoming: true) == "Add to tomorrow")
        precondition(Design.captureLabel(day: upcomingDay).hasPrefix("Add to "))
        precondition(Design.captureLabel(day: Date.now.day) == Design.addTask)
        precondition(Design.captureLabel(day: Date.now.day, selected: true).hasPrefix("Add to "))
        precondition(Design.captureLabel(day: "") == Design.addToInbox)
        let pastDay = Calendar.current.date(byAdding: .day, value: -1, to: Date.now)!.day
        precondition(Store.parseCapture("Review", day: pastDay).needsDateReview)
        precondition(!Store.parseCapture("Review", day: upcomingDay).needsDateReview)
        precondition(!Store.parseCapture("Review", day: "").needsDateReview)
        plan.continueTask = "open"
        precondition(plan.nextChoices(today: today).map(\.id) == ["open", "timed", "late"])
        plan.continueTask = "inbox"
        precondition(plan.nextChoices(today: today).first?.id == "inbox")
        plan.intervals = true
        precondition(plan.focusPreview(60) == "60 min focus + 2 × 5 min breaks")
        precondition(plan.focusPreview(60, skipBreaks: true) == "60 min focus · No break")

        let now = Date(timeIntervalSince1970: 0)
        func session(_ id: String, start: Int, end: Int, resting: Bool = false, paused: Bool = false) -> Session {
            let json = """
                {"id":"\(id)","task":"open","title":"Writing","start":\(start * 1000),"end":\(end * 1000),
                 "pause":\(paused ? "1000" : "null"),"rest":5,"resting":\(resting),"preparing":true,"countdown":true}
                """
            return try! JSONDecoder().decode(Session.self, from: Data(json.utf8))
        }
        plan.session = session("first", start: 5, end: 1805)
        precondition(plan.session?.desktopPhase(hideTime: true) == "Starting soon")
        precondition(plan.session?.desktopPhase(hideTime: false) == Design.focusIn)
        precondition(plan.session?.desktopRowPhase == "Starting soon")
        precondition(plan.session?.toggleSymbol == "pause.fill" && plan.session?.toggleLabel == "Pause")
        precondition(plan.session?.finishSymbol == "checkmark" && plan.session?.finishLabel == Design.finishTask)
        checkUpcoming(active: plan.session!)
        precondition(plan.session?.remainingFocus == 0 && plan.session?.keepOpen == false)
        let active = Item(id: "open", day: today)
        precondition(plan.session?.isActive(active) == true)
        let focusing = AgendaSections(plan, destination: .day, day: today, today: today)
        precondition(focusing.open.map(\.id) == ["timed"] && focusing.featured == nil)
        precondition(focusing.current?.id == "open" && !focusing.finished)
        precondition(focusing.visible(completedExpanded: false).map(\.id) == ["open", "late", "timed"])
        var only = Plan()
        only.tasks = [Item(id: "open", day: pastDay, minutes: 60, repeat: "daily")]
        only.session = plan.session
        let activeLate = AgendaSections(only, destination: .day, day: Date.now.day, today: Date.now.day)
        precondition(activeLate.current?.day == pastDay && activeLate.overdue.isEmpty && activeLate.featured == nil)
        precondition(activeLate.visible(completedExpanded: true).map(\.id) == ["open"])
        only.tasks = [Item(id: "open")]
        let activeInbox = AgendaSections(only, destination: .inbox, day: today, today: today)
        precondition(activeInbox.current?.id == "open" && activeInbox.visible(completedExpanded: true).count == 1)
        precondition(plan.session?.isActive(Item(id: "open", day: today, done: true)) == false)
        precondition(plan.session?.isActive(Item(id: "other", day: today)) == false)
        plan.session?.remainingFocus = 15
        let chain = AnytimeReminders.timerRequests(plan, now: now)
        let times = chain.map { ($0.trigger as! UNTimeIntervalNotificationTrigger).timeInterval }
        precondition(times == [1810, 2115, 3020, 3320])
        precondition(chain.map(\.content.title) == [Design.breakTitle, "Focus resumes", Design.breakTitle, Design.breakComplete])
        plan.session = session("first-rest", start: 1810, end: 2110, resting: true)
        precondition(AgendaSections(plan, destination: .day, day: today, today: today).current == nil)
        precondition(plan.session?.finishSymbol == "forward.end" && plan.session?.finishLabel == Design.skipBreak)
        precondition(plan.session?.isActive(active) == false)
        plan.session?.remainingFocus = 15
        precondition(plan.session?.isActive(active) == true)
        precondition(plan.session?.rootID == "first")
        precondition(plan.afterBreak(plan.session!) == "Writing")
        precondition(plan.session?.breakCaption(hideTime: true, next: "Writing") == "\(Design.nextUp) · Writing")
        precondition(plan.session?.breakCaption(hideTime: true, next: nil) == nil)
        precondition(plan.session?.breakCaption(hideTime: false, next: "Writing")?.contains("15 min") == true)
        let preparing = AnytimeReminders.timerRequests(plan, now: now.addingTimeInterval(1805))
        precondition(preparing.map(\.identifier) == chain.map(\.identifier))
        plan.session = session("first:15", start: 2115, end: 3015)
        precondition(plan.session?.rootID == "first")
        let continuation = AnytimeReminders.timerRequests(plan, now: now.addingTimeInterval(2110))
        precondition(continuation.map(\.identifier) == chain.dropFirst().map(\.identifier))
        plan.session = session("first", start: 5, end: 1805, paused: true)
        precondition(plan.session?.toggleSymbol == "play.fill" && plan.session?.toggleLabel == "Resume")
        precondition(AnytimeReminders.timerRequests(plan, now: now).isEmpty)

        plan.session = session("first", start: 5, end: 1805)
        plan.session?.remainingFocus = 1410
        let fullDay = AnytimeReminders.timerRequests(plan, now: now)
        let morning = Date.localDay.date(from: today)!
        for day in 0..<70 {
            plan.anytime[Calendar.current.date(byAdding: .day, value: day, to: morning)!.day] = 1
        }
        let reminders = AnytimeReminders.requests(plan, now: morning, excluding: nil)
        let budget = AnytimeReminders.budget(fullDay, anytime: reminders, slots: 64)
        precondition(fullDay.count == 96 && Set(budget.map(\.identifier)).count == 64 && budget.count == 64)
        precondition(budget.first?.identifier == fullDay.first?.identifier)
        precondition(budget.contains { $0.identifier == fullDay.last?.identifier })
        precondition(budget.contains { $0.identifier == "anytime." + today })
    }

    // Run in the actual SwiftUI window with the menu bar item installed. A timeout in the
    // parent process also detects a main thread that can no longer service its own timers.
    @MainActor
    func checkFocusRestart(_ store: Store, expanded: Binding<Bool>, settings: Binding<Bool>, calendar: CalendarPull,
                           upcoming: Binding<UpcomingCalendar>, destination: Binding<Destination>,
                           openPlan: () -> Void, prompt: (Item) -> Void) async {
        // Release assertions trap without a message. Keep the last native
        // checkpoint in the smoke log, including when AppKit terminates early.
        setbuf(stdout, nil)
        func waitFor(_ condition: () -> Bool, line: Int = #line) async {
            let deadline = Date().addingTimeInterval(5)
            while !condition() && Date() < deadline {
                try! await Task.sleep(for: .milliseconds(50))
            }
            if !condition() {
                print("Focus timeout at line \(line): \(store.error), clock \(store.menuClock.label)")
                print("Page:", ClockRenderProbe.page as Any, "day:", ClockRenderProbe.detailDay as Any,
                      "calendar:", ClockRenderProbe.calendarHeight as Any, "progress:", calendar.progress)
                for window in NSApp.windows {
                    print(type(of: window), window.title, window.isVisible, window.isMiniaturized, window.isKeyWindow)
                }
                preconditionFailure("Focus operation failed")
            }
        }
        await waitFor { store.plan.serial > 0 }
        precondition(store.plan.keepOpen, "New plans should leave a task open after focus")
        checkFocusOptions()
        var sample = Plan()
        sample.anytime = ["2026-12-12": 1, "2026-12-13": 2, "2026-12-14": 1]
        let morning = Date.localDay.date(from: "2026-12-13")!
        let requests = AnytimeReminders.requests(sample, now: morning, excluding: nil)
        precondition(store.plan.reminder == 540 && requests.count == 2)
        let trigger = requests[0].trigger as! UNCalendarNotificationTrigger
        precondition(trigger.dateComponents.hour == 9 && trigger.dateComponents.minute == 0 && !trigger.repeats)
        precondition(requests[0].content.title == "2 Anytime tasks today")
        sample.reminder = 525
        let later = AnytimeReminders.requests(sample, now: morning.addingTimeInterval(9 * 3600), excluding: nil)
        precondition(later.count == 1 && later[0].identifier == "anytime.2026-12-14")
        sample.reminder = -1
        precondition(AnytimeReminders.requests(sample, now: morning, excluding: nil).isEmpty)
        for name in ["cue_focus", "cue_break", "cue_complete"] {
            precondition(Bundle.main.url(forResource: name, withExtension: "wav") != nil, "Missing timer sound")
        }
        for layer in ["desk", "plan", "done", "open", "closed", "check", "rays", "header"] {
            for suffix in ["", "_dark"] {
                let file = "companion_" + layer + suffix
                precondition(Bundle.main.url(forResource: file, withExtension: "png") != nil, "Missing \(file)")
            }
        }
        // Reopen through the same SwiftUI scene as the menu bar's Open plan action.
        func activatePlan() async -> NSWindow {
            openPlan()
            NSApp.activate(ignoringOtherApps: true)
            // AppKit can restore this test window miniaturized after the minimize check.
            let deadline = Date().addingTimeInterval(5)
            while Date() < deadline {
                for window in NSApp.windows where window.isMiniaturized { window.deminiaturize(nil) }
                if let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeKey }) {
                    window.makeKeyAndOrderFront(nil)
                }
                if NSApp.keyWindow?.occlusionState.contains(.visible) == true { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            await waitFor { NSApp.keyWindow?.occlusionState.contains(.visible) == true }
            return NSApp.keyWindow!
        }
        precondition(TimerStyle.clockText(3599) == "59:59")
        precondition(TimerStyle.clockText(3600) == "1:00:00")
        precondition(TimerStyle.clockText(86400) == "24:00:00")
        let restarting = ProcessInfo.processInfo.arguments.contains("--restart")
        let window = await activatePlan()
        var samplesByName = [String: EdgeSample]()
        var datesByName = [String: DatePatch]()
        var contrastVerified = true
        var backdropsReady = true
        let originalAppAppearance = NSApp.appearance
        let originalWindowAppearance = window.appearance
        func restoreAppearance() {
            window.appearance = originalWindowAppearance
            NSApp.appearance = originalAppAppearance
        }

        func capturePlan(_ name: String, _ appearance: NSAppearance.Name, settle: Int = 330, sheet: Bool = false) async {
            guard let folder = ProcessInfo.processInfo.environment["TEST_SCREENS"] else { return }
            // Keep both overrides through the action between captures. Restoring
            // just the app here can animate Resume from the light paused field.
            if sheet { await waitFor { window.attachedSheet != nil } }
            let target = sheet ? window.attachedSheet! : window
            let requested = NSAppearance(named: appearance)!
            if NSApp.appearance?.name != appearance { NSApp.appearance = requested }
            if window.appearance?.name != appearance { window.appearance = requested }
            if sheet && target.appearance?.name != appearance { target.appearance = requested }
            await waitFor { target.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == appearance }
            // Let the appearance change and finite entrance animations settle.
            let artwork = name == "empty" || name.hasPrefix("finished")
            try! await Task.sleep(for: .milliseconds(artwork ? 950 : settle))
            let dark = appearance == .darkAqua
            let back = name.hasPrefix("settings-scroll-")
            let shifted = name.hasPrefix("idle-under-header-")
            let liveScroll = ["scroll-light", "scroll-dark", "scroll-dark-next"].contains(name)
            if back || name.hasPrefix("idle-half-green-") || shifted || liveScroll {
                // Observe the production commit without forcing a redraw. Keep
                // the failing composite and the remaining evidence on timeout.
                func ready() -> Bool {
                    ClockRenderProbe.liveBackdropsReady(in: target, dark: dark, requireFooter: !back)
                }
                let deadline = Date().addingTimeInterval(0.5)
                if (shifted || liveScroll) && !ready() {
                    ClockRenderProbe.inspectBackdrops(in: target, name: "\(name) before settling")
                }
                while !ready() && Date() < deadline {
                    try! await Task.sleep(for: .milliseconds(16))
                }
                if shifted || liveScroll {
                    print("Backdrop \(name) ready=\(ready()) extra ms:", Int((0.5 - deadline.timeIntervalSinceNow) * 1000))
                }
                if !ready() {
                    print("Backdrop appearance did not settle:", name)
                    backdropsReady = false
                }
            }
            // NSView.cacheDisplay leaves the layer-backed scroll area transparent.
            // Capture only this smoke-test window, including its composited layers.
            let url = URL(fileURLWithPath: folder).appendingPathComponent(name + ".png")
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-o", "-l\(target.windowNumber)", url.path]
            try! capture.run()
            capture.waitUntilExit()
            precondition(capture.terminationStatus == 0)
            if shifted {
                let covered = ClockRenderProbe.hasHeaderFragment(in: target)
                print("Shifted \(name) renderable covered task:", covered)
                if !covered { backdropsReady = false }
            }
            if name == "settings" {
                precondition(window.isKeyWindow && window.attachedSheet == nil)
                return
            }
            if name == "month" {
                // In a short window the six weeks can push every task below the fold.
                precondition(ClockRenderProbe.calendarHeight == Design.weekdayHeight + 6 * Design.controlTarget)
                return
            }
            // Verify the first task and compact timer have a tinted surface,
            // and that Pip appears on empty and finished days.
            guard let image = NSBitmapImageRep(data: try! Data(contentsOf: url))?.cgImage else {
                preconditionFailure("Missing plan screenshot")
            }
            // Normalize the capture to top-down RGBA bytes.
            let width = image.width, height = image.height
            let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
            if shifted || name.hasPrefix("idle-half-green-") || name.hasPrefix("idle-opaque-") {
                datesByName[name] = withExtendedLifetime(context) { DatePatch(pixels, width: width, height: height) }
            }
            let inbox = name.hasPrefix("inbox-opaque-") || name.hasPrefix("inbox-live-") || name == "inbox-finished-task"
            if back || inbox || name.hasPrefix("idle-") {
                let ratio = withExtendedLifetime(context) {
                    textContrast(pixels, width: width, height: height, dark: dark, back: back, inbox: inbox)
                }
                print("Text contrast \(name):", ratio)
                if ratio < 4.5 { contrastVerified = false }
            }
            if sheet && (name.contains("scroll") || name == "focus-controls-enlarged-end") {
                ClockRenderProbe.inspectBackdrops(in: target, name: name)
            }
            if !sheet && (name.hasPrefix("scroll-") || name.hasPrefix("idle-") || inbox || name == "capture-dark" || name.hasPrefix("settings-scroll-")
                || name.hasSuffix("-transition") || name == "active-sole-dark" || name == "active-paused" || name == "active-resumed") {
                ClockRenderProbe.inspectBackdrops(in: target, name: name)
                let sample = withExtendedLifetime(context) {
                    EdgeSample(pixels, width: width, height: height, dark: dark, timer: name.hasPrefix("scroll-"))
                }
                print("Composite \(name):", sample)
                samplesByName[name] = sample
                if back && !(3..<128).contains(sample.header) { backdropsReady = false }
            }
            let featured = name == "today" || name.hasPrefix("sidebar-")
            let tinted = name == "active" || featured
            let xs = width / 20 ..< width * 19 / 20
            let ys = height / 12 ..< height * 97 / 100
            let samples = withExtendedLifetime(context) {
                let canvas = Int(pixels[(height / 2 * width + width / 30) * 4])
                let night = canvas < 128
                var matches = 0
                for y in ys {
                    for x in xs {
                        let i = (y * width + x) * 4
                        let red = Int(pixels[i]), green = Int(pixels[i + 1])
                        if featured {
                            let field = night ? (3, 24, 12) : (241, 248, 243)
                            if abs(red - field.0) <= 2 && abs(green - field.1) <= 2 && abs(Int(pixels[i + 2]) - field.2) <= 2 {
                                matches += 1
                            }
                        } else if tinted || artwork {
                            if green - red > (tinted ? 9 : 50) { matches += 1 }
                        } else if night ? red > 130 : red < 125 { matches += 1 }
                    }
                }
                return matches
            }
            print("Foreground samples in \(name), dark: \(dark): \(samples)")
            precondition(samples > (tinted ? 3000 : 350))
        }
        func scrollView(in target: NSWindow) -> NSScrollView? {
            func find(_ view: NSView) -> NSScrollView? {
                guard !view.isHiddenOrHasHiddenAncestor else { return nil }
                if let scroll = view as? NSScrollView, scroll.bounds.width > 350,
                   let document = scroll.documentView,
                   document.bounds.height + scroll.contentInsets.top + scroll.contentInsets.bottom > scroll.contentView.bounds.height {
                    return scroll
                }
                for child in view.subviews.reversed() {
                    if let result = find(child) { return result }
                }
                return nil
            }
            return target.contentView.flatMap(find)
        }
        // Offset an already visible row by points to put a play control
        // across the edge. ScrollViewReader only aligns whole rows.
        func scrollBy(_ distance: CGFloat, in target: NSWindow? = nil) -> Bool {
            guard let scroll = scrollView(in: target ?? window) else { return false }
            let clip = scroll.contentView
            let old = clip.bounds.origin
            let delta = scroll.documentView?.isFlipped == true ? distance : -distance
            clip.scroll(to: clip.constrainBoundsRect(clip.bounds.offsetBy(dx: 0, dy: delta)).origin)
            scroll.reflectScrolledClipView(clip)
            print("Native plan offset:", old, "→", clip.bounds.origin)
            return abs(clip.bounds.origin.y - old.y) > 1
        }
        func endOffset(_ scroll: NSScrollView) -> NSPoint {
            let clip = scroll.contentView
            let document = scroll.documentView!
            let travel = document.frame.height + clip.bounds.height + scroll.contentInsets.top + scroll.contentInsets.bottom
            let proposed = clip.bounds.offsetBy(dx: 0, dy: document.isFlipped ? travel : -travel)
            return clip.constrainBoundsRect(proposed).origin
        }
        func checkPinned(_ task: Item) {
            let today = Date.now.day
            let sections = AgendaSections(store.plan, destination: .day, day: today, today: today)
            let rows = sections.visible(completedExpanded: true)
            precondition(ClockRenderProbe.page == .day && store.plan.session?.task == task.id)
            precondition(sections.current?.day == task.day && rows.first?.id == task.id)
            precondition(rows.filter { $0.task.id == task.id }.count == 1)
        }

        // Ask AppKit where it would route a click on a covered play control.
        // The scrolled button must never be the target, even in opaque mode.
        func protectedAt(_ x: CGFloat, _ y: CGFloat) -> Bool {
            guard let root = window.contentView else { return false }
            let point = NSPoint(x: x, y: window.frame.height - y)
            let local = root.superview?.convert(point, from: nil) ?? point
            guard let hit = root.hitTest(local) else { return false }
            print("Covered play at \(x),\(y):", type(of: hit))
            return hit.enclosingScrollView == nil && !(hit is NSScrollView)
        }

        // Click the word "Inbox" in the real 735 × 628 pt field. Queue the
        // release before dispatching mouseDown so AppKit can track the click.
        func checkInboxEntry() async {
            print("Inbox prompt: key window=\(window.isKeyWindow) focused=\(ClockRenderProbe.captureFocused)")
            precondition(window.isKeyWindow && !ClockRenderProbe.captureFocused && ClockRenderProbe.draft.isEmpty)
            let point = NSPoint(x: 280, y: window.frame.height - 596)
            func mouse(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                   timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                   context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
            }
            let down = mouse(.leftMouseDown)
            NSApp.postEvent(mouse(.leftMouseUp), atStart: true)
            NSApp.sendEvent(down)
            await waitFor { ClockRenderProbe.captureFocused }
            func typeKey(_ text: String, _ code: UInt16) {
                NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: point, modifierFlags: [],
                                                 timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                 context: nil, characters: text, charactersIgnoringModifiers: text,
                                                 isARepeat: false, keyCode: code)!)
            }
            typeKey("x", 7)
            await waitFor { ClockRenderProbe.draft == "x" }
            typeKey("\u{7f}", 51)
            await waitFor { ClockRenderProbe.draft.isEmpty }
            precondition(ClockRenderProbe.captureFocused && store.plan.session == nil)
            print("Inbox prompt: clicked, typed and cleared through AppKit")
        }

        // Exercise the real window and engine after the restart assertions.
        // Keep the extra captures in this shorter process, inside its existing
        // timeout. Use actual app content and composited layers throughout.
        func desktopCases() async {
            guard ProcessInfo.processInfo.environment["TEST_SCREENS"] != nil else { return }
            if let session = store.plan.session { store.stop(session) }
            await waitFor { store.plan.session == nil }
            let today = Date.now.day
            let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date.now)!.day
            let title = "DSA 1H Every Day"
            var only = store.plan.tasks.first { $0.title == "First task" }!
            only.title = title
            only.minutes = 60
            only.resumeNote = ""
            only.day = yesterday
            only.repeat = "daily"
            let other = store.plan.tasks.first { $0.title == "Reschedule" }!
            store.send("delete", ["target": other.id, "version": other.version])
            store.save(only) {}
            await waitFor { store.plan.tasks.contains { $0.title == title } }
            store.notice = nil
            window.setContentSize(NSSize(width: 735, height: 628))
            await capturePlan("capture-dark", .darkAqua)
            // The runner may request Reduce Transparency. Override only the
            // planner's decision, leaving AppKit and SwiftUI preferences intact.
            ClockRenderProbe.transparency.send(.transparent)
            await capturePlan("idle-clear-dark", .darkAqua)
            await capturePlan("idle-clear-light", .aqua)
            let task = store.plan.tasks.first { $0.title == title }!
            ClockRenderProbe.navigation.send(.editor(task))
            await capturePlan("editor-dark", .darkAqua, settle: 450, sheet: true)
            await capturePlan("editor-light", .aqua, sheet: true)
            if scrollBy(105, in: window.attachedSheet) {
                await capturePlan("editor-scroll-dark", .darkAqua, sheet: true)
                await capturePlan("editor-scroll-light", .aqua, sheet: true)
            }
            ClockRenderProbe.navigation.send(.editor(nil))
            await waitFor { window.attachedSheet == nil }
            store.choosingDuration = true
            await capturePlan("focus-controls", .aqua, settle: 460, sheet: true)
            await capturePlan("focus-controls-dark", .darkAqua, sheet: true)
            let standardPreview = ClockRenderProbe.durationPreview
            precondition(standardPreview.height > 0 && standardPreview.maxY < ClockRenderProbe.durationStart.minY)
            ClockRenderProbe.navigation.send(.enlargeDuration)
            await capturePlan("focus-controls-enlarged", .darkAqua, sheet: true)
            precondition(scrollBy(1000, in: window.attachedSheet), "Enlarged duration form must scroll")
            await capturePlan("focus-controls-enlarged-end", .aqua, sheet: true)
            let largePreview = ClockRenderProbe.durationPreview
            print("Duration preview:", standardPreview, "→", largePreview)
            precondition(largePreview.height > 2.5 * standardPreview.height && largePreview.minY > 0)
            precondition(largePreview.maxY < ClockRenderProbe.durationStart.minY)
            store.choosingDuration = false
            await waitFor { window.attachedSheet == nil }
            // Show the hours field in the compact clock while the saved
            // 1 hr estimate remains intact on the task row.
            store.startConfigured(task, minutes: 61, skipBreaks: true, success: {}, failure: { store.error = $0 })
            await waitFor { store.plan.session?.task == task.id }
            let session = store.plan.session!
            let current = AgendaSections(store.plan, destination: .day, day: today, today: today)
            precondition(current.current == task && current.visible(completedExpanded: true).count == 1)
            await capturePlan("preparing", .darkAqua)
            precondition(ClockRenderProbe.rowPhase == Session.startingSoon)
            let calendarButton = ClockRenderProbe.scheduleFrame
            store.hideTime = true
            await capturePlan("preparing-hidden", .darkAqua)
            precondition(ClockRenderProbe.rowPhase == Session.startingSoon)
            store.hideTime = false
            await waitFor { store.plan.session?.preparing == false }
            await capturePlan("active-sole-dark", .darkAqua)
            let strip = ClockRenderProbe.player
            let pause = ClockRenderProbe.pauseFrame
            func checkSchedule() {
                let frame = ClockRenderProbe.scheduleFrame
                print("Active calendar:", ClockRenderProbe.rowPhase, frame, "initial:", calendarButton)
                precondition(ClockRenderProbe.rowPhase == store.plan.session?.desktopRowPhase)
                precondition(frame.width >= Design.desktopTarget && frame.height >= Design.desktopTarget)
                precondition(frame.size == calendarButton.size && abs(frame.midX - calendarButton.midX) <= 1)
            }
            checkSchedule()
            print("Compact player:", strip, "at", window.frame.size, "Pause:", pause)
            precondition((60...72).contains(strip.height) && strip.width >= 520)
            func checkAnchor() {
                let button = ClockRenderProbe.pauseFrame
                print("Compact toggle:", button, "in", ClockRenderProbe.player)
                precondition(ClockRenderProbe.player == strip && !button.isEmpty)
                precondition(button.size == pause.size)
                precondition(abs(pause.midX - button.midX) <= 1 && abs(pause.midY - button.midY) <= 1)
            }
            await capturePlan("active-sole-light", .aqua)
            window.setContentSize(NSSize(width: 560, height: 480))
            await capturePlan("active-min", .darkAqua)
            precondition(ClockRenderProbe.player.width < 520 && ClockRenderProbe.player.height > strip.height)
            window.setContentSize(NSSize(width: 1120, height: 660))
            await capturePlan("active-wide", .aqua)
            window.setContentSize(NSSize(width: 735, height: 628))
            expanded.wrappedValue = true
            await capturePlan("expanded-hour", .darkAqua, settle: 440)
            ClockRenderProbe.slowPhase = true
            expanded.wrappedValue = false
            await capturePlan("collapse-hour", .darkAqua, settle: 120)
            try! await Task.sleep(for: .milliseconds(240))
            print("Pause/resume captures: phase animation speed 0.16×")
            store.togglePause(session)
            await waitFor {
                store.plan.session?.pause != nil && ClockRenderProbe.rowPhase == store.plan.session?.desktopRowPhase
            }
            await capturePlan("pause-transition", .darkAqua, settle: 440)
            checkAnchor()
            checkSchedule()
            await capturePlan("active-paused", .darkAqua, settle: 1350)
            checkAnchor()
            checkSchedule()
            store.togglePause(store.plan.session!)
            await waitFor {
                store.plan.session?.id == session.id && store.plan.session?.pause == nil &&
                    ClockRenderProbe.rowPhase == store.plan.session?.desktopRowPhase
            }
            await capturePlan("resume-transition", .darkAqua, settle: 440)
            checkAnchor()
            checkSchedule()
            await capturePlan("active-resumed", .darkAqua, settle: 1350)
            ClockRenderProbe.slowPhase = false
            checkAnchor()
            checkSchedule()
            let running = samplesByName["active-resumed"]!.playerRed
            let paused = samplesByName["active-paused"]!.playerRed
            var phasesVerified = samplesByName["active-sole-dark"]!.playerRed == 9 && running == 9 && paused == 30
            for name in ["pause-transition", "resume-transition"] {
                let red = samplesByName[name]!.playerRed
                let (from, to) = name == "pause-transition" ? (running, paused) : (paused, running)
                print("Player \(name) red: \(from) → \(red) → \(to)")
                if !(running < red && red < paused && 9 < red && red < 30) { phasesVerified = false }
            }
            for page in [Destination.inbox, .upcoming, .progress] {
                destination.wrappedValue = page
                await capturePlan("active-\(page.rawValue.lowercased())", .darkAqua)
                precondition(store.plan.session?.id == session.id)
                checkAnchor()
            }
            NotificationCenter.default.post(name: .settingsRequest, object: nil)
            await waitFor { settings.wrappedValue }
            await capturePlan("settings-light", .aqua)
            await capturePlan("settings-dark", .darkAqua)
            // Hold each offset through a complete reversal, including the
            // centered switch (223 pt) and stale document from the sweep (255 pt).
            for (delta, name) in [(245, "settings-scroll"), (-22, "settings-scroll-switch"),
                                  (32, "settings-scroll-switch-4")] {
                precondition(scrollBy(CGFloat(delta)), "Settings must scroll below its header")
                await capturePlan("\(name)-light", .aqua)
                let clip = scrollView(in: window)!.contentView
                let start = clip.bounds.origin
                await capturePlan("\(name)-dark", .darkAqua)
                if clip.bounds.origin != start { backdropsReady = false }
                await capturePlan("\(name)-return-light", .aqua)
                if clip.bounds.origin != start { backdropsReady = false }
            }
            settings.wrappedValue = false
            destination.wrappedValue = .day
            let names = ["Call the print shop", "Check the mail", "Go for a walk", "Organize photos",
                         "Pack for the trip", "Pick up groceries", "Plan the team workshop", "Plan tomorrow",
                         "Read a chapter", "Review design notes", "Return library books", "Write a short update",
                         "Share the draft", "Water the plants", "Write the project brief", "Wrap up the day"]
            for name in names { store.save(Item(title: name, day: today)) {} }
            for name in ["Finish planning", "Read a chapter about concurrency and take notes for the team", "Meditate"] {
                store.save(Item(title: name, day: yesterday, minutes: 20, repeat: "daily")) {}
            }
            await waitFor { store.plan.tasks.filter { $0.day == today }.count == names.count && store.plan.tasks.contains { $0.title == "Meditate" } }
            await capturePlan("active-mixed-light", .aqua)
            await capturePlan("active-mixed-dark", .darkAqua)
            checkAnchor()
            // Dispatch Down through AppKit, so the real focused plan controls
            // the choice. The running occurrence must be the first selection.
            let down = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: "\u{F701}", charactersIgnoringModifiers: "\u{F701}",
                isARepeat: false, keyCode: 125)!
            NSApp.sendEvent(down)
            await capturePlan("keyboard-first", .darkAqua)
            print("Keyboard selection after Down:", ClockRenderProbe.selectedRow as Any, "expected", task.id)
            if let selected = ClockRenderProbe.selectedRow { precondition(selected == task.id) }
            ClockRenderProbe.navigation.send(.suggestions(true, enlarged: false))
            await capturePlan("suggestions-dark", .darkAqua, settle: 450, sheet: true)
            await capturePlan("suggestions-light", .aqua, sheet: true)
            let normalLine = ClockRenderProbe.suggestionLine
            ClockRenderProbe.navigation.send(.suggestions(true, enlarged: true))
            await capturePlan("suggestions-enlarged", .aqua, sheet: true)
            print("Suggestion title line height:", normalLine, "→", ClockRenderProbe.suggestionLine)
            precondition(normalLine > 0 && ClockRenderProbe.suggestionLine > normalLine * 1.2)
            if scrollBy(260, in: window.attachedSheet) {
                await capturePlan("suggestions-enlarged-scroll", .darkAqua, sheet: true)
            }
            ClockRenderProbe.navigation.send(.suggestions(false, enlarged: false))
            await waitFor { window.attachedSheet == nil }
            let rows = store.plan.tasks.filter { $0.day == today }
            ClockRenderProbe.transparency.send(.system)
            ClockRenderProbe.scroll.send(rows[4].id)
            await capturePlan("scroll-system-dark", .darkAqua)
            ClockRenderProbe.transparency.send(.transparent)
            var edgesVerified = true
            for (index, name, appearance) in [(4, "scroll-dark", NSAppearance.Name.darkAqua),
                                              (7, "scroll-dark-next", .darkAqua), (8, "scroll-light", .aqua)] {
                ClockRenderProbe.scroll.send(rows[index].id)
                await capturePlan(name, appearance, settle: 260)
                if !protectedAt(681, 547) { edgesVerified = false }
                checkAnchor()
            }
            ClockRenderProbe.transparency.send(.opaque)
            await capturePlan("scroll-opaque", .aqua)
            await capturePlan("scroll-opaque-dark", .darkAqua)
            checkAnchor()
            ClockRenderProbe.transparency.send(.transparent)
            let late = store.plan.tasks.first { $0.title == "Meditate" }!
            store.act("moveToday", late)
            await waitFor { store.notice?.undo?.id == late.id }
            let move = store.notice!
            let sections = AgendaSections(store.plan, destination: .day, day: today, today: today)
            let last = sections.visible(completedExpanded: false).last!.task
            let scroll = scrollView(in: window)!
            // The notice changes the bottom margin while the lazy stack
            // resolves the heights of the final tasks. Settle both changes.
            for delay in [350, 180, 120] {
                try! await Task.sleep(for: .milliseconds(delay))
                window.contentView?.layoutSubtreeIfNeeded()
                let end = endOffset(scroll)
                scroll.contentView.scroll(to: end)
                scroll.reflectScrolledClipView(scroll.contentView)
                print("Scroll to end:", end, "last:", last.title)
            }
            await capturePlan("scroll-end-notice", .darkAqua)
            let atEnd = abs(scroll.contentView.bounds.minY - endOffset(scroll).y) <= 1
            let clear = ClockRenderProbe.lastRowClear(in: scroll, id: last.id)
            print("Maximum scroll reached:", atEnd, "last row clear:", clear)
            if !atEnd || !clear { edgesVerified = false }
            precondition(store.notice?.id == move.id && store.plan.session?.id == session.id)
            checkAnchor()
            store.undoNotice(move)
            await waitFor { store.plan.tasks.contains { $0.id == late.id && $0.day == yesterday } }
            precondition(store.plan.session?.id == session.id)
            let draft = "Review the launch plan"
            ClockRenderProbe.navigation.send(.draft(draft))
            await capturePlan("draft-live", .aqua)
            checkAnchor()
            window.setContentSize(NSSize(width: 560, height: 480))
            await capturePlan("draft-live-min", .aqua)
            precondition(ClockRenderProbe.draft == draft && store.plan.session?.id == session.id)
            ClockRenderProbe.navigation.send(.back)
            window.setContentSize(NSSize(width: 735, height: 628))
            store.stop(session)
            await waitFor { store.plan.session == nil }
            precondition(store.plan.tasks.contains { $0 == task })
            ClockRenderProbe.scroll.send("top")
            await capturePlan("ended", .darkAqua)
            store.notice = nil
            ClockRenderProbe.navigation.send(.draft(""))
            try! await Task.sleep(for: .milliseconds(250))
            ClockRenderProbe.scroll.send("top")
            await capturePlan("idle-long-dark", .darkAqua)
            await capturePlan("idle-long-light", .aqua)
            if !scrollBy(48) {
                print("Native offset unavailable; using row alignment")
                ClockRenderProbe.scroll.send(rows[0].id)
            }
            await capturePlan("idle-half-green-light", .aqua, settle: 220)
            // Keep the document still: a scroll would itself refresh stale tiles.
            let stationary = scrollView(in: window)!.contentView
            let offset = stationary.bounds.origin
            await capturePlan("idle-half-green-dark", .darkAqua)
            let darkOffset = stationary.bounds.origin
            if !protectedAt(678, 103) { edgesVerified = false }
            await capturePlan("idle-half-green-return-light", .aqua)
            print("Stationary appearance offsets:", offset, darkOffset, stationary.bounds.origin)
            if darkOffset != offset || stationary.bounds.origin != offset { edgesVerified = false }
            ClockRenderProbe.transparency.send(.opaque)
            await capturePlan("idle-opaque-dark", .darkAqua)
            await capturePlan("idle-opaque-light", .aqua)
            if !protectedAt(678, 103) { edgesVerified = false }
            ClockRenderProbe.transparency.send(.transparent)
            if !scrollBy(60) { ClockRenderProbe.scroll.send(rows[2].id) }
            await capturePlan("idle-under-header-dark", .darkAqua, settle: 220)
            let shiftedOffset = stationary.bounds.origin
            await capturePlan("idle-under-header-light", .aqua)
            let lightOffset = stationary.bounds.origin
            await capturePlan("idle-under-header-return-dark", .darkAqua, settle: 220)
            print("Shifted appearance offsets:", shiftedOffset, lightOffset, stationary.bounds.origin)
            if shiftedOffset == offset || lightOffset != shiftedOffset || stationary.bounds.origin != shiftedOffset {
                edgesVerified = false
            }
            for scheme in ["light", "dark"] {
                let empty = samplesByName["idle-clear-\(scheme)"]!
                let live = samplesByName["idle-half-green-\(scheme)"]!
                let shifted = samplesByName["idle-under-header-\(scheme)"]!
                let solid = samplesByName["idle-opaque-\(scheme)"]!
                let timer = samplesByName["scroll-\(scheme)"]!
                let settingsEdge = samplesByName["settings-scroll-\(scheme)"]!
                let clearCanvas = max(empty.header, empty.footer, solid.header, solid.footer, solid.greenPeak) <= 2
                let stationarySamples = scheme == "light" ? [live, samplesByName["idle-half-green-return-light"]!] : [live]
                let diffuse = stationarySamples.allSatisfy { sample in
                    sample.greenPeak > 5 && sample.sharpestStep < 20 && sample.greenPeak > shifted.greenPeak + 3
                }
                // Reject blank strips and opposite-theme rows at either edge.
                let matching = stationarySamples.allSatisfy { sample in
                    (3..<128).contains(sample.featuredField) && (3..<128).contains(sample.footer)
                }
                let underlap = min(timer.header, timer.footer, live.footer, settingsEdge.header) > 2
                let legible = live.headingStep > 70 && timer.footerStep < 20 && settingsEdge.settingsStep < 20
                print("Backdrop \(scheme): canvas/opaque=\(clearCanvas) moving diffuse play=\(diffuse) both edges=\(underlap) sharp foreground only=\(legible) matching appearance=\(matching)")
                if !(clearCanvas && diffuse && underlap && legible && matching) { edgesVerified = false }
                let dark = scheme == "dark"
                let reference = datesByName["idle-opaque-\(scheme)"]!
                let reversal = dark ? "idle-under-header-return-dark" : "idle-half-green-return-light"
                for name in ["idle-half-green-\(scheme)", "idle-under-header-\(scheme)", reversal] {
                    let sample = samplesByName[name]!
                    let moved = name.hasPrefix("idle-under-header-")
                    let peak = moved ? sample.shiftedPeak : sample.greenPeak
                    let other = moved ? sample.greenPeak : sample.shiftedPeak
                    let x = moved ? sample.shiftedX : sample.peakX
                    let step = moved ? sample.shiftedStep : sample.sharpestStep
                    let play = peak > 15 && (662...690).contains(x) && peak > other + 10 && step < 12
                    let fields = (3..<100).contains(sample.header) && (3..<100).contains(sample.footer)
                    let date = datesByName[name]!.contrast(reference: reference, dark: dark)
                    print("Live \(name): y=\(moved ? 50 : 103) peak=\(peak) x=\(x) step=\(step) other=\(other) fields=\(fields) date=\(date)")
                    if !play || !fields || sample.idleFooterStep >= 12 || sample.headingStep <= 70 { edgesVerified = false }
                    if date < 4.5 { contrastVerified = false }
                }
            }
            ClockRenderProbe.transparency.send(.opaque)
            let inboxTask = store.plan.tasks.first { $0.day.isEmpty }!
            destination.wrappedValue = .inbox
            await waitFor { ClockRenderProbe.page == .inbox }
            await capturePlan("inbox-opaque-light", .aqua)
            await capturePlan("inbox-opaque-dark", .darkAqua)
            ClockRenderProbe.transparency.send(.transparent)
            await capturePlan("inbox-live-dark", .darkAqua)
            await checkInboxEntry()
            await capturePlan("inbox-live-light", .aqua)
            ClockRenderProbe.transparency.send(.system)
            store.start(inboxTask, minutes: 0)
            await waitFor { store.plan.session?.task == inboxTask.id }
            await capturePlan("inbox-running-task", .aqua)
            destination.wrappedValue = .day
            await capturePlan("today-from-inbox", .darkAqua)
            checkPinned(inboxTask)
            destination.wrappedValue = .inbox
            await waitFor { ClockRenderProbe.page == .inbox }
            store.act("finish", inboxTask, session: store.plan.session!)
            await waitFor { store.plan.session == nil && store.notice?.undo?.id == inboxTask.id }
            precondition(store.plan.tasks.contains { $0.id == inboxTask.id && $0.done })
            await capturePlan("inbox-finished-task", .aqua)
            store.undoNotice(store.notice!)
            await waitFor { store.plan.tasks.contains { $0.id == inboxTask.id && !$0.done } }
            // The remaining frames use the real views and ticking window clock
            // with pre-aged sessions; no waiting for a 30-minute interval.
            print("Rendering seeded elapsed and interval-break sessions")
            destination.wrappedValue = .day
            store.notice = nil
            ClockRenderProbe.transparency.send(.transparent)
            let now = Int64(Date.now.timeIntervalSince1970 * 1000) + store.plan.offset
            // Freeze the exact hour boundary in the narrowest single-line
            // player. Keep the task title and the longer Resume verb visible.
            window.setContentSize(NSSize(width: 640, height: 628))
            let hour = Session(id: "fixture-hour", title: title, task: task.id, start: now - 60_000,
                               end: now + 3_600_000, pause: now, resting: false,
                               preparing: false, countdown: true, rest: 0)
            store.displayFixtureSession(hour)
            await capturePlan("hour-520", .darkAqua, settle: 480)
            precondition(store.menuClock.label == "1:00:00" && ClockRenderProbe.player == CGSize(width: 520, height: strip.height))
            window.setContentSize(NSSize(width: 735, height: 628))
            var elapsed = Session(id: "fixture", title: title, task: task.id, start: now - 720_000,
                                  end: now + 1_080_000, pause: nil, resting: false,
                                  preparing: false, countdown: true, rest: 5)
            elapsed.remainingFocus = 30
            store.displayFixtureSession(elapsed)
            await capturePlan("elapsed", .darkAqua, settle: 480)
            checkAnchor()
            for (distance, name) in [(440, "lift"), (555, "lift-higher"), (440, "lift-reversed")] {
                ClockRenderProbe.navigation.send(.lift(CGFloat(distance)))
                await capturePlan(name, .darkAqua, settle: 180)
            }
            ClockRenderProbe.navigation.send(.lift(0))
            expanded.wrappedValue = true
            await capturePlan("elapsed-expanded", .darkAqua, settle: 480)
            expanded.wrappedValue = false
            await capturePlan("elapsed-collapsed", .darkAqua, settle: 480)
            checkAnchor()
            for paused in [false, true] {
                let name = paused ? "break-paused" : "break"
                var rest = Session(id: "fixture-rest", title: title, task: task.id, start: now - 120_000,
                                   end: now + 180_000, pause: paused ? Int64(Date.now.timeIntervalSince1970 * 1000) + store.plan.offset : nil,
                                   resting: true, preparing: false, countdown: true, rest: 5)
                rest.remainingFocus = 30
                store.displayFixtureSession(rest)
                precondition(rest.finishLabel == Design.skipBreak && rest.toggleLabel == (paused ? Design.resumeTimer : Design.pauseTimer))
                // A running break automatically opens the expanded player.
                // A paused break stays where the user left it.
                if paused {
                    precondition(rest.desktopPhase(hideTime: true) == "Break paused" && rest.desktopPhase(hideTime: false) == "Break paused")
                    await capturePlan(name, .darkAqua, settle: 480)
                    checkAnchor()
                    checkSchedule()
                }
                expanded.wrappedValue = true
                await capturePlan(name + "-expanded", .aqua, settle: 480)
                expanded.wrappedValue = false
                if !paused {
                    await capturePlan(name, .darkAqua, settle: 480)
                    checkAnchor()
                    checkSchedule()
                }
            }
            let free = Session(id: "fixture-free", title: "Pomodoro", task: "", start: now - 60_000,
                               end: now + 1_440_000, pause: nil, resting: false,
                               preparing: false, countdown: true, rest: 5)
            store.displayFixtureSession(free)
            await capturePlan("free-focus", .darkAqua, settle: 480)
            checkAnchor()
            store.displayFixtureSession(nil)
            ClockRenderProbe.transparency.send(.system)
            restoreAppearance()
            // Keep all diagnostic captures if the host cannot render the strips.
            precondition(phasesVerified, "Expected player reds 9 → intermediate → 30 → intermediate → 9")
            precondition(contrastVerified, "Date, Back to plan or quick capture fell below 4.5:1")
            precondition(backdropsReady, "Live strips did not finish updating their appearance")
            precondition(edgesVerified, "Live blur, canvas, covered hits or final row clearance failed")
        }
        if !restarting {
            await capturePlan("empty", .aqua)
            store.save(Item(title: "First task", day: Date.now.day)) {}
            store.send("goal", ["minutes": 60])
            await waitFor { store.plan.tasks.count == 1 && store.plan.goal == 60 }
            precondition(store.plan.tasks[0].minutes == 0 && store.plan.tasks[0].details.isEmpty)
            let recommended = store.suggestFocus()
            precondition(recommended?.task == store.plan.tasks[0].id && recommended?.minutes == 25)
            precondition(recommended?.reason.isEmpty == false)
            precondition(destination.wrappedValue == .day && !calendar.expanded && ClockRenderProbe.calendarHeight == nil)
            await capturePlan("today", .aqua)
            if ProcessInfo.processInfo.environment["TEST_SCREENS"] != nil {
                let initial = window.frame
                window.setContentSize(NSSize(width: 560, height: 480))
                await capturePlan("sidebar-compact", .darkAqua)
                window.setContentSize(NSSize(width: 1120, height: 660))
                await capturePlan("sidebar-wide", .aqua)
                window.setFrame(initial, display: true)
            }
            destination.wrappedValue = .upcoming
            let weekHeight = Design.weekdayHeight + Design.controlTarget
            await waitFor { ClockRenderProbe.calendarHeight == weekHeight }
            precondition(upcoming.wrappedValue.selected == nil && !calendar.expanded && calendar.progress == 0)
            await capturePlan("week", .darkAqua)
            NotificationCenter.default.post(name: .monthRequest, object: nil)
            await waitFor { ClockRenderProbe.calendarHeight == weekHeight + 5 * Design.controlTarget }
            await capturePlan("month", .darkAqua)
            precondition(calendar.expanded && calendar.progress == 1)
            calendar.finish(-100, reduced: true)
            await waitFor { ClockRenderProbe.calendarHeight == weekHeight }
            calendar.finish(-100, reduced: true)
            precondition(!calendar.expanded && calendar.progress == 0 && ClockRenderProbe.calendarHeight == weekHeight)
            calendar.finish(100, reduced: true)
            await waitFor { ClockRenderProbe.calendarHeight == weekHeight + 5 * Design.controlTarget }
            ClockRenderProbe.navigation.send(.back)
            await waitFor { !calendar.expanded && ClockRenderProbe.calendarHeight == weekHeight }
            let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date.now)!
            ClockRenderProbe.navigation.send(.choose(yesterday))
            await waitFor { ClockRenderProbe.detailDay == yesterday.day }
            precondition(destination.wrappedValue == .upcoming && upcoming.wrappedValue.captureDay == yesterday.day)
            ClockRenderProbe.navigation.send(.back)
            await waitFor { ClockRenderProbe.detailDay == nil && ClockRenderProbe.calendarHeight == weekHeight }
            precondition(upcoming.wrappedValue.selected == nil)
            precondition(destination.wrappedValue == .upcoming)
            ClockRenderProbe.navigation.send(.back)
            await waitFor { ClockRenderProbe.page == .day && ClockRenderProbe.calendarHeight == nil }
            precondition(destination.wrappedValue == .day)
            destination.wrappedValue = .progress
            await waitFor { ClockRenderProbe.page == .progress }
            ClockRenderProbe.navigation.send(.reveal(yesterday))
            await waitFor { ClockRenderProbe.detailDay == yesterday.day }
            ClockRenderProbe.navigation.send(.back)
            await waitFor { ClockRenderProbe.page == .progress && ClockRenderProbe.detailDay == nil }
            precondition(upcoming.wrappedValue.selected == nil)
            destination.wrappedValue = .day
            await waitFor { ClockRenderProbe.page == .day }
            restoreAppearance()
            store.start(store.plan.tasks[0])
        }
        await waitFor { store.plan.session != nil }
        let id = store.plan.session!.id
        precondition(store.plan.tasks.count == 1 && store.plan.session?.pause == nil)
        precondition(store.menuClock.remaining > 0)
        if !restarting {
            precondition(store.plan.session!.preparing && store.menuClock.remaining <= 5)
            try! await Task.sleep(for: .seconds(1))
            await waitFor { store.plan.session?.preparing == false && store.menuClock.remaining > 1490 }
            for cycle in 1...2 {
                await checkCycle(window, switchPrompt: cycle == 1)
                print("Window timer exit \(cycle): menu and compact timer matched six resumed ticks")
            }
            await capturePlan("active", .darkAqua)
            let frame = window.frame
            NotificationCenter.default.post(name: .settingsRequest, object: nil)
            await waitFor { settings.wrappedValue }
            await capturePlan("settings", .darkAqua)
            settings.wrappedValue = false
            restoreAppearance()
            precondition(window.frame == frame && store.plan.session?.id == id && store.plan.session?.pause == nil)
            window.miniaturize(nil)
            await waitFor { window.isMiniaturized && !window.occlusionState.contains(.visible) }
            let frozenWindow = store.menuClock.window.remaining
            let before = store.menuClock.remaining
            await waitFor { before - store.menuClock.remaining >= 1.5 }
            precondition(store.menuClock.window.remaining == frozenWindow)
            window.deminiaturize(nil)
            await waitFor {
                window.occlusionState.contains(.visible) && store.menuClock.window.remaining == store.menuClock.remaining
                    && ClockRenderProbe.windowLabels[store.menuClock.label] != nil
            }
            print("Minimized plan stopped ticking; restored clock matched the running menu")
        } else {
            await checkCycle(nil)
        }

        func checkCycle(_ planWindow: NSWindow?, switchPrompt: Bool = false) async {
            let initial = store.menuClock.label
            let frame = planWindow?.frame
            if planWindow != nil {
                expanded.wrappedValue = true
                await waitFor { ClockRenderProbe.expanded }
                if switchPrompt { await capturePlan("focus", .aqua) }
            }
            try! await Task.sleep(for: .seconds(3))
            if let planWindow {
                precondition(planWindow.isKeyWindow && !planWindow.styleMask.contains(.fullScreen))
                precondition(planWindow.frame == frame && planWindow.isOnActiveSpace)
            }
            precondition(store.menuClock.label != initial)
            store.send("pause", ["target": id])
            await waitFor { store.plan.session?.pause != nil }
            let paused = store.menuClock.label
            let frozen = store.menuClock.remaining
            precondition(paused == TimerStyle.clockText(store.plan.session!.frozen!))
            try! await Task.sleep(for: .milliseconds(1300))
            precondition(store.menuClock.label == paused && store.menuClock.remaining == frozen)
            precondition(store.menuClock.window.remaining == frozen)
            if let planWindow {
                expanded.wrappedValue = false
                await waitFor { !ClockRenderProbe.expanded }
                await waitFor { planWindow.isKeyWindow && planWindow.occlusionState.contains(.visible) }
                precondition(planWindow.frame == frame && !planWindow.styleMask.contains(.fullScreen))
                precondition(store.plan.session?.pause != nil && store.menuClock.label == paused)
                await TimerAccessibility.checkMenu(store.menuClock, paused: true)
                if switchPrompt {
                    try! await Task.sleep(for: .milliseconds(1100))
                    precondition(store.menuClock.remaining == frozen)
                    await TimerAccessibility.checkMenu(store.menuClock, paused: true)
                }
            }
            store.send("resume", ["target": id])
            await waitFor { store.plan.session?.id == id && store.plan.session?.pause == nil }
            guard let planWindow else { return }
            var previous = paused
            for index in 1...6 {
                await waitFor { store.menuClock.label != previous }
                let tick = store.menuClock.label
                if switchPrompt && index == 3 {
                    prompt(Item(title: "Review notes"))
                    await waitFor { planWindow.attachedSheet != nil }
                }
                await waitFor { ClockRenderProbe.menuLabels.contains(tick) && ClockRenderProbe.windowLabels[tick] != nil }
                print("Resumed tick \(index): \(tick), current \(store.menuClock.label), compact renders \(ClockRenderProbe.windowLabels[tick]!)")
                precondition(store.menuClock.label == tick, "A display missed a countdown tick")
                if index <= 2 { await TimerAccessibility.checkMenu(store.menuClock, paused: false) }
                // Allow incidental layout passes, but catch the former 80–165 evaluations per tick.
                precondition(ClockRenderProbe.windowLabels[tick]! < 10, "Repeated layout of the compact timer")
                precondition(planWindow.occlusionState.contains(.visible), "Resumed timer is obscured")
                if switchPrompt && index == 5 {
                    await TimerAccessibility.pressSwitchButton(task: "Review notes", confirm: false)
                    await waitFor { planWindow.attachedSheet == nil && planWindow.isKeyWindow }
                    precondition(store.plan.session?.id == id)
                }
                previous = tick
            }
            if switchPrompt {
                // Dispatch Escape through AppKit, independently of AXPress.
                prompt(Item(title: "Review notes"))
                await waitFor { planWindow.attachedSheet?.isKeyWindow == true }
                let sheet = planWindow.attachedSheet!
                func hasEscape(_ view: NSView) -> Bool {
                    if let button = view as? NSButton, button.title == "Cancel" { return button.keyEquivalent == "\u{1b}" }
                    return view.subviews.contains(where: hasEscape)
                }
                precondition(hasEscape(sheet.contentView!), "Escape must cancel the switch confirmation")
                let escape = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber,
                    context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                    isARepeat: false, keyCode: 53
                )!
                NSApp.sendEvent(escape)
                await waitFor { planWindow.attachedSheet == nil && planWindow.isKeyWindow }
                precondition(store.plan.session?.id == id && store.plan.session?.pause == nil)
                print("Escape dismissed Switch focus, restored the plan window and kept the timer running")
            }
        }
        if restarting {
            store.act("finish", store.plan.tasks[0], session: store.plan.session!)
            await waitFor { store.plan.session == nil && store.notice?.undo != nil }
            store.undoNotice(store.notice!)
            await waitFor { !store.plan.tasks[0].done }
            store.act("done", store.plan.tasks[0])
            await waitFor { store.plan.tasks[0].done && store.notice?.undo != nil }
            let undo = store.notice!.undo!
            store.notice = nil
            await capturePlan("finished-light", .aqua)
            await capturePlan("finished-dark", .darkAqua)
            restoreAppearance()
            store.act("done", undo)
            await waitFor { !store.plan.tasks[0].done }
            let start = Calendar.current.date(byAdding: .day, value: 1, to: Date.now)!
            let nextDay = Calendar.current.date(byAdding: .day, value: 1, to: start)!.day
            var task = Item(title: "DSA", day: start.day, minutes: 60, repeat: "daily")
            task.notes = "  Review\ncomplexity  "
            task.subtasks = [Subtask(title: " Read ", done: true), Subtask(title: "Practice"), Subtask()]
            task.moveToInbox()
            precondition(task.repeat == "none" && task.day.isEmpty)
            task.setRepeat("daily", defaultDay: start.day)
            store.save(task) {}
            await waitFor { store.plan.tasks.count == 2 }
            let saved = store.plan.tasks.first { $0.title == "DSA" }!
            precondition(saved.day == start.day && saved.minutes == 60 && saved.repeat == "daily")
            precondition(saved.notes == "Review\ncomplexity" && saved.matches("COMPLEXITY"))
            precondition(saved.subtasks == task.cleaned.subtasks && saved.matches("practice"))
            store.act("done", saved)
            await waitFor { store.plan.tasks.contains { $0.id == saved.id && $0.day == nextDay && !$0.done } }
            let following = store.plan.tasks.first { $0.id == saved.id }!
            precondition(following.notes == saved.notes && following.subtasks.map(\.title) == ["Read", "Practice"])
            precondition(!following.subtasks.contains(where: \.done))
            await waitFor { store.notice?.undo?.id == saved.id && store.notice?.destination == nextDay }
            store.undoNotice(store.notice!)
            await waitFor { store.plan.tasks.contains { $0.id == saved.id && $0.day == start.day && !$0.done } }
            let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date.now)!.day
            store.save(Item(title: "Reschedule", notes: "Keep this", resumeNote: "Page 2",
                            subtasks: [Subtask(title: "Read", done: true), Subtask(title: "Write")],
                            day: yesterday, minute: 825, minutes: 35)) {}
            await waitFor { store.plan.tasks.contains { $0.title == "Reschedule" && $0.day == yesterday } }
            let late = store.plan.tasks.first { $0.title == "Reschedule" }!
            await capturePlan("earlier", .aqua)
            destination.wrappedValue = .upcoming
            await capturePlan("upcoming", .darkAqua)
            let upcoming = store.upcoming()
            precondition(upcoming.open.map(\.id) == [saved.id])
            let choices = upcoming.visible(completedExpanded: false)
            precondition(choices.count == 7 && Set(choices.map(\.id)).count == 7)
            precondition(choices[0].projectedDay == nil && choices[1].projectedDay == nextDay)
            precondition(choices.dropFirst().allSatisfy { $0.task.id == saved.id && $0.projectedDay != nil })
            destination.wrappedValue = .progress
            await capturePlan("progress", .aqua)
            destination.wrappedValue = .day
            restoreAppearance()
            store.save(Item(title: "Month end", day: "2025-02-28", repeat: "monthly", anchor: 31)) {}
            await waitFor { store.plan.tasks.contains { $0.title == "Month end" } }
            let monthly = store.plan.tasks.first { $0.title == "Month end" }!
            precondition(monthly.anchor == 31)
            store.act("moveToday", monthly)
            await waitFor { store.notice?.undo?.id == monthly.id }
            precondition(store.notice?.undo?.anchor == 31)
            store.undoNotice(store.notice!)
            await waitFor { store.plan.tasks.contains { $0.id == monthly.id && $0.day == monthly.day } }
            let restoredMonthly = store.plan.tasks.first { $0.id == monthly.id }!
            precondition(restoredMonthly.anchor == 31)
            store.send("delete", ["target": monthly.id, "version": restoredMonthly.version])
            store.act("moveToday", late)
            await waitFor { store.notice?.undo?.id == late.id }
            let move = store.notice!
            let moved = store.plan.tasks.first { $0.id == late.id }!
            precondition(moved.day == Date.now.day && moved.version != late.version)
            var expected = late
            expected.version = moved.version
            precondition(move.message == Design.movedToToday && !move.completed && move.undo == expected)
            store.undoNotice(move)
            await waitFor { store.plan.tasks.contains { $0.id == late.id && $0.day == yesterday } }
            let restored = store.plan.tasks.first { $0.id == late.id }!
            expected.version = restored.version
            precondition(restored == expected && store.notice == nil)
            store.act("moveToday", restored)
            await waitFor { store.notice?.undo?.id == late.id }
            let stale = store.notice!
            var changed = store.plan.tasks.first { $0.id == late.id }!
            changed.notes = "A later edit"
            store.save(changed) {}
            await waitFor { store.plan.tasks.contains { $0.id == late.id && $0.notes == changed.notes } }
            precondition(store.notice == nil)
            store.show(stale)
            precondition(store.notice == nil, "A delayed move must not offer undo over a newer edit")
            store.undoNotice(stale)
            store.send("goal", ["minutes": 60])
            store.send("keepOpen", ["value": true])
            store.send("intervals", ["value": true])
            await waitFor { store.plan.goal == 60 && store.plan.keepOpen && store.plan.intervals }
            precondition(store.plan.tasks.contains { $0.id == late.id && $0.day == Date.now.day && $0.notes == changed.notes })
            if !window.isKeyWindow { _ = await activatePlan() }
            let original = store.plan.tasks.first { $0.title == "First task" }!
            store.startConfigured(original, minutes: 45, skipBreaks: true, success: {}, failure: { store.error = $0 })
            await waitFor { store.plan.session?.task == original.id }
            let configured = store.plan.session!
            precondition(configured.end - configured.start == 45 * 60_000)
            precondition(configured.rest == 0 && configured.remainingFocus == 0 && store.plan.rest == 5)
            precondition(store.plan.tasks.contains { $0.id == original.id && $0.minutes == original.minutes })
            let next = store.plan.tasks.first { $0.id == saved.id }!
            precondition(next.subtasks == saved.subtasks)
            if ProcessInfo.processInfo.environment["TEST_SCREENS"] != nil {
                destination.wrappedValue = .upcoming
                await waitFor { ClockRenderProbe.page == .upcoming }
            }
            prompt(next)
            await TimerAccessibility.pressSwitchButton(task: next.title, confirm: true)
            await waitFor { store.plan.session?.task == next.id }
            precondition(store.plan.tasks.contains { $0.id == original.id && !$0.done })
            let focused = store.plan.session!
            precondition(focused.keepOpen && focused.remainingFocus == 30)
            if ProcessInfo.processInfo.environment["TEST_SCREENS"] != nil {
                await capturePlan("upcoming-running-task", .aqua)
                print("Upcoming preparation:", ClockRenderProbe.upcomingDetails)
                let details = ClockRenderProbe.upcomingDetails
                precondition(details.hasPrefix(Session.startingSoon + " · " + Design.durationText(next.minutes)))
                precondition(focused.desktopPhase(hideTime: false) == Design.focusIn)
                store.hideTime = true
                await capturePlan("upcoming-preparing-hidden", .darkAqua)
                print("Upcoming hidden preparation:", ClockRenderProbe.upcomingDetails)
                precondition(ClockRenderProbe.upcomingDetails == details)
                store.hideTime = false
                destination.wrappedValue = .day
                await capturePlan("today-from-upcoming", .aqua)
                checkPinned(next)
            }
            store.act("step", next, session: focused)
            await waitFor { store.plan.tasks.contains { $0.id == next.id && $0.subtasks.allSatisfy(\.done) && !$0.done } }
            precondition(store.plan.session?.id == focused.id)
            store.stop(focused)
            await waitFor { store.plan.session == nil }
            store.start(original, minutes: 5)
            await waitFor { store.plan.session?.task == original.id }
            let short = store.plan.session!
            precondition(short.end - short.start == 300_000 && short.keepOpen)
            store.stop(short)
            await waitFor { store.plan.session == nil }
            store.start(original, minutes: 0)
            await waitFor { store.plan.session?.countUp == true }
            let watch = store.plan.session!
            precondition(!watch.preparing && watch.end == 0 && AnytimeReminders.timerRequests(store.plan, now: .now).isEmpty)
            store.save(Item(title: "Follow up tomorrow")) {}
            await waitFor { store.plan.tasks.contains { $0.title == "Follow up tomorrow" && $0.day.isEmpty } }
            store.send("resumeNote", ["target": original.id, "version": original.version, "value": "  Draft the ending  "])
            await waitFor { store.plan.tasks.contains { $0.id == original.id && $0.resumeNote == "Draft the ending" } }
            precondition(store.plan.session?.id == watch.id)
            await waitFor { store.menuClock.remaining >= 1 }
            store.send("pause", ["target": watch.id])
            await waitFor { store.plan.session?.pause != nil }
            precondition(store.plan.session!.frozen == Int(store.menuClock.remaining))
            store.hideTime = true
            expanded.wrappedValue = true
            await capturePlan("quiet", .darkAqua)
            expanded.wrappedValue = false
            await capturePlan("paused-note", .darkAqua)
            store.hideTime = false
            store.send("resume", ["target": watch.id])
            await waitFor { store.plan.session?.pause == nil && store.menuClock.remaining > 1 }
            store.stop(watch)
            await waitFor { store.plan.session == nil }
            let report = WeekReport(days: [.init(date: .now, log: store.dayLog(.now))], tasks: store.plan.tasks)
            precondition(report.rows.contains { $0.id == original.id && $0.milliseconds > 0 })
            precondition(report.total == report.rows.reduce(Int64(0)) { $0 + $1.milliseconds })
            store.startConfigured(nil, minutes: 35, skipBreaks: false, success: {}, failure: { store.error = $0 })
            await waitFor { store.plan.session?.task == "" }
            precondition(store.plan.session?.remainingFocus == 5 && store.plan.session?.rest == 5)
            print("AX Switch focus started the selected task and kept the original open")
            await desktopCases()
        }
        print(restarting ? "Restored focus, paused, resumed, finished and reopened" : "Started first task")
        exit(0)
    }
#endif
