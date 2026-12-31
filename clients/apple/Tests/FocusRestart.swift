#if FOCUS_SMOKE_TEST
    import AppKit
    import Combine
    import SwiftUI
    import UserNotifications

    // Resolve the whole sidebar in one layout pass. A disappearing inline
    // label can still report a frame after its stacked replacement appeared.
    struct SidebarAnchors: PreferenceKey {
        enum Part { case row(String), icon(String), label(String), badge(String) }
        let presentation: SidebarPresentation
        let part: Part
        let bounds: Anchor<CGRect>

        static var defaultValue: [Self] { [] }
        static func reduce(value: inout [Self], nextValue: () -> [Self]) {
            value.append(contentsOf: nextValue())
        }
    }

    struct SidebarMeasurement: Equatable {
        let presentation: SidebarPresentation
        let typeSize: DynamicTypeSize
        let width: CGFloat
        let bottom: CGFloat
        var rows = [String: CGRect]()
        var icons = [String: CGRect]()
        var labels = [String: CGRect]()
        var badge = CGRect.zero
        var count: String?

        init(_ anchors: [SidebarAnchors], in proxy: GeometryProxy,
             presentation: SidebarPresentation, typeSize: DynamicTypeSize) {
            self.presentation = presentation
            self.typeSize = typeSize
            width = proxy.size.width
            let frame = proxy.frame(in: .global)
            bottom = frame.maxY
            let origin = frame.origin
            for anchor in anchors where anchor.presentation == presentation {
                let frame = proxy[anchor.bounds].offsetBy(dx: origin.x, dy: origin.y)
                switch anchor.part {
                case .row(let title): rows[title] = frame
                case .icon(let title): icons[title] = frame
                case .label(let title): labels[title] = frame
                case .badge(let value): count = value; badge = frame
                }
            }
        }
    }

    // Observe both SwiftUI render paths. Reading the shared model twice would
    // miss repeated layout of the compact clock delaying the status label.
    @MainActor
    enum ClockRenderProbe {
        // Deliver actions to the rendered Agenda, not the copy retained by
        // the startup task before SwiftUI installed the new page's focus.
        enum Navigation {
            case choose(Date), reveal(Date), back
            case suggestions(Bool, enlarged: Bool), draft(String), lift(CGFloat)
            case editor(Item?, enlarged: Bool = false), enlargeDuration
            case sidebar(count: Int?, size: DynamicTypeSize)
        }
        static let navigation = PassthroughSubject<Navigation, Never>()
        static let immersiveStep = PassthroughSubject<Int, Never>()
        static let scroll = PassthroughSubject<String, Never>()
        static let transparency = CurrentValueSubject<PlanTransparency, Never>(.system)
        static var slowPhase = false
        static var slowTravel = false
        static var travel: CGFloat = 0
        static var moving = false
        static var flight = [CGRect]()
        static var verbs = [PlayerPart: VerbReveal]()
        static var playerFooter = CGRect.zero
        static var playerFooterHeight: CGFloat { playerFooter.height }
        static var dateFrame = CGRect.zero
        static var titleFrame = CGRect.zero
        static var commandFrame = CGRect.zero
        static var settingsForm = CGRect.zero
        static var headerHeight: CGFloat = 0
        static var addButton = CGRect.zero
        static var dateButton = CGRect.zero
        static var addLabel = CGRect.zero
        static var selectedTab = ""
        static var suggestionTitle = CGRect.zero
        static var suggestionMove = CGRect.zero
        static var longSuggestionTitle = CGRect.zero
        static var longSuggestionMove = CGRect.zero
        static var composerFrames = [String: CGRect]()
        static var sheetFrames = [String: CGRect]()
        static var editorTask: Item?
        static var editorDuration = ""
        static var editorCanSave = false
        static var editorTypingMinutes = false
        static var capturePrompt: CGRect { composerFrames["prompt"] ?? .zero }
        static var captureField: CGRect { composerFrames["name"] ?? .zero }
        static var composerPanel: MacComposer.Panel?
        static var composerChoice: MacComposer.Panel?
        static var composerField: MacComposer.Field?
        static var composerTask: Item?
        static var composerDateLabel = ""
        static var composerEstimate: String?
        static var rejectedEstimates = 0
        static var addFocused = false
        static var captureLabel = ""
        static var featuredCaption = CGRect.zero
        static var featuredTitle = CGRect.zero
        static var featuredPlay = CGRect.zero
        static var fullTitle = CGRect.zero
        static var fullNote = CGRect.zero
        static var fullStep = CGRect.zero
        static var fullDetail = CGRect.zero
        static var fullDigits = CGRect.zero
        static var fullBreakHint = CGRect.zero
        static var fullPhase = ""
        static var fullActions = CGRect.zero
        static var secondaryLabels = [String: CGRect]()
        static var secondaryTargets = [String: CGRect]()
        static let requestSidebarFocus = PassthroughSubject<String?, Never>()
        static let previewSidebarHover = PassthroughSubject<String?, Never>()
        static var sidebarFocus: String?
        static var focusedPage: Destination?
        static var dateActionFocused = false
        static var groupFocus: String?
        static var groupFrames = [String: CGRect]()
        static var pickerFrame = CGRect.zero
        static var playerFrame = CGRect.zero
        static var player: CGSize { playerFrame.size }
        static var stripTime = CGRect.zero
        static var stripDigits = CGRect.zero
        static var stripReading = CGRect.zero
        static var stripPhase = ""
        static var pauseFrame = CGRect.zero
        static var finishFrame = CGRect.zero
        static var moreFrame = CGRect.zero
        static var sidebar: SidebarMeasurement?
        static var scheduleFrame = CGRect.zero
        static var durationPreview = CGRect.zero
        static var durationStart = CGRect.zero
        static var upcomingDetails = ""
        static var rowPhase = ""
        static var rowPhaseFrame = CGRect.zero
        static var draft = ""
        static var captureFocused = false
        static var composerOpen = false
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
        let columns: Int
        let rows: Int

        init(_ pixels: UnsafePointer<UInt8>, width: Int, height: Int, frame: CGRect, headerHeight: CGFloat) {
            var samples = [Double]()
            let columns = Int(frame.width), rows = Int(frame.height)
            precondition(columns > 0 && rows > 0 && frame.minX >= 0 && frame.minY >= 0 &&
                         frame.maxX <= 735 && frame.maxY <= headerHeight && headerHeight < 628)
            self.columns = columns
            self.rows = rows
            for y in Int(frame.minY)..<(Int(frame.minY) + rows) {
                for x in Int(frame.minX)..<(Int(frame.minX) + columns) {
                    let i = 4 * ((y * height / 628) * width + x * width / 735)
                    samples.append(luminance(pixels, i) + 0.05)
                }
            }
            values = samples
        }

        func contrast(reference: DatePatch, dark: Bool) -> Double {
            precondition(reference.columns == columns && reference.rows == rows)
            let cutoff = dark ? reference.values.max()! * 0.94 : reference.values.min()! * 1.06
            var worst = 21.0
            for (i, ref) in reference.values.enumerated() {
                guard (dark ? ref >= cutoff : ref <= cutoff) else { continue }
                let x = i % columns, y = i / columns
                var field = values[i]
                for row in max(0, y - 4)...min(rows - 1, y + 4) {
                    for col in max(0, x - 4)...min(columns - 1, x + 4) {
                        let v = values[row * columns + col]
                        field = dark ? min(field, v) : max(field, v)
                    }
                }
                worst = min(worst, dark ? values[i] / field : field / values[i])
            }
            return worst
        }
    }

    // Use the actual heading and composer prompt bounds in the window.
    private func textContrast(_ pixels: UnsafePointer<UInt8>, width: Int, height: Int,
                              window: CGSize, frame: CGRect, dark: Bool) -> Double {
        let scale = CGFloat(width) / window.width
        let x0 = max(0, Int(frame.minX * scale)), x1 = min(width, Int(frame.maxX * scale))
        let y0 = max(0, Int(frame.minY * scale)), y1 = min(height, Int(frame.maxY * scale))
        precondition(x1 > x0 && y1 > y0)
        var samples = [Double]()
        for y in y0..<y1 {
            for x in x0..<x1 {
                let i = 4 * (y * width + x)
                samples.append(luminance(pixels, i))
            }
        }
        samples.sort()
        let rank = 10
        precondition(samples.count >= rank)
        let field = samples[samples.count / 2]
        let ink = samples[dark ? samples.count - rank : rank - 1]
        return dark ? (ink + 0.05) / (field + 0.05) : (field + 0.05) / (ink + 0.05)
    }

    // macOS animates the recording disk's radius and opacity. On the 1×
    // runner its center stays eight pixels from the top and right edges.
    // Measure complete concentric rings, including the antialiased rim.
    private struct RecordingIndicator {
        // Squared distances from pixel centers in half-pixel units.
        private static let rings = [(2, 4), (10, 8), (18, 4), (26, 8), (34, 8)]
        private var samples = [Int: [Int]]()

        mutating func record(x: Int, y: Int, width: Int, red: Int, green: Int, blue: Int) -> Bool {
            let dx = 2 * (width - 8 - x) - 1
            let dy = 2 * (8 - y) - 1
            let radius = dx * dx + dy * dy
            // The observed purple (84,82,204) blended over black.
            guard Self.rings.contains(where: { $0.0 == radius }), (3...209).contains(blue),
                  abs(204 * red - 84 * blue) <= 3 * 204,
                  abs(204 * green - 82 * blue) <= 3 * 204 else { return false }
            samples[radius, default: []].append(blue)
            return true
        }

        var count: Int { samples.values.reduce(0) { $0 + $1.count } }
        var complete: Bool {
            guard !samples.isEmpty else { return true }
            var previous = 209
            for (radius, pixels) in Self.rings.prefix(samples.count) {
                guard let ring = samples[radius], ring.count == pixels,
                      let low = ring.min(), let high = ring.max(),
                      high - low <= 5, high <= previous + 3 else { return false }
                previous = low
            }
            return samples.count == 1 || previous < samples[2]!.min()!
        }
    }

    // Measure the window-server composite separately inside the player
    // and in the clear ten-point gap over it.
    private struct EdgeSample {
        let header, shiftedHeader, greenPeak, sharpestStep, playerRed: Int
        let sidebarError, canvasError: Int
        let gapSignal, playerSignal: Double
        let peakX, shiftedPeak, shiftedX, shiftedStep: Int
        let gapStep, playerStep, settingsStep, headingStep: Int
        let lowerY: Int

        init(_ pixels: UnsafePointer<UInt8>, width: Int, height: Int, window: CGSize, dark: Bool,
             heading: CGRect, headerHeight: CGFloat, playerFooter: CGFloat) {
            // Settings and all four destinations share the command row.
            let layout = DesktopLayout(width: window.width)
            let left = Int(layout.contentLeading), right = Int(layout.contentTrailing)
            let bottom = Int(window.height)
            func channel(_ x: Int, _ y: Int, _ c: Int) -> Int {
                Int(pixels[4 * ((y * height / bottom) * width + x * width / Int(window.width)) + c])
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
            // Stay in the padding below the command targets and date.
            let lowerY = Int(headerHeight.rounded()) - 6
            precondition(lowerY >= 10 && lowerY + 3 < bottom)
            self.lowerY = lowerY
            header = distance(right - 215, lowerY)
            shiftedHeader = distance(right - 215, 9)
            // Sample the quiet sidebar and the padding above the toolbar controls.
            let dock = dark ? [17, 17, 18] : [250, 250, 250]
            sidebarError = (0...2).map { abs(channel(12, bottom / 2, $0) - dock[$0]) }.max()!
            canvasError = (0...2).map { abs(channel(right - 215, 9, $0) - (dark ? 0 : 255)) }.max()!
            let gap = max(2, bottom - max(20, Int(playerFooter.rounded())) + 5)
            let gapRows = (gap - 2)...(gap + 2)
            // Stay below the top outline but above the player's own text.
            let playerRows = (gap + 8)...(gap + 10)
            let columns = (left + 32)...(right - 32)
            func mean(_ rows: ClosedRange<Int>) -> Double {
                var total = 0
                for y in rows {
                    for x in columns { total += distance(x, y) }
                }
                return Double(total) / Double(columns.count * rows.count)
            }
            gapSignal = mean(gapRows)
            playerSignal = mean(playerRows)
            playerRed = channel(left + 25, min(bottom - 1, gap + 18), 0)
            // The featured play circle moves from below Search to above it.
            // A sharp circle has a steep edge; a solid bar has no peak.
            func signal(_ y: Int) -> (peak: Int, x: Int, step: Int) {
                let base = distance(right - 79, y)
                var previous = base, peak = base, position = right - 79, step = 0
                for x in (right - 78)...(right - 9) {
                    let value = distance(x, y)
                    if value > peak { peak = value; position = x }
                    step = max(step, abs(value - previous))
                    previous = value
                }
                return (peak - base, position, step)
            }
            let lower = signal(lowerY), upper = signal(9)
            greenPeak = lower.peak
            peakX = lower.x
            sharpestStep = lower.step
            shiftedPeak = upper.peak
            shiftedX = upper.x
            shiftedStep = upper.step
            gapStep = contrast((left + 16)...(right - 16), gapRows)
            playerStep = contrast(columns, playerRows)
            settingsStep = contrast((left + 150)...(right - 75), (lowerY - 3)...(lowerY + 3))
            headingStep = contrast(Int(heading.minX)...Int(heading.maxX), Int(heading.minY)...Int(heading.maxY))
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
        precondition(calendar.selected == nil && !calendar.choosingDate && calendar.captureDay == calendar.anchor.day)
        calendar.chooseDate()
        calendar.browse(1, expanded: true)
        precondition(calendar.choosingDate && calendar.selected == nil && calendar.anchor.day != calendar.captureDay)
        calendar.browse(-1, expanded: true)
        precondition(calendar.anchor.day == calendar.captureDay)
        calendar.browse(1, expanded: false)
        precondition(calendar.choosingDate && calendar.selected == nil && calendar.anchor.day != calendar.captureDay)
        calendar.select(nil)
        precondition(!calendar.choosingDate && calendar.anchor.day == calendar.captureDay)
        calendar.chooseDate()
        calendar.select(tomorrowDate)
        calendar.browse(1, expanded: true)
        precondition(!calendar.choosingDate && calendar.anchor.day == "2027-02-01" && calendar.captureDay == tomorrow)
        calendar.browse(-1, expanded: true)
        precondition(calendar.anchor.day == tomorrow && calendar.selected == tomorrow)
        let monthEnd = Date.localDay.date(from: "2027-01-31")!
        calendar.select(monthEnd)
        calendar.browse(1, expanded: true)
        calendar.browse(-1, expanded: true)
        precondition(calendar.anchor.day == monthEnd.day)
        calendar.select(nil)
        precondition(calendar.selected == nil && !calendar.choosingDate && calendar.anchor.day == calendar.captureDay)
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

    private func checkImmersiveAccessibility() {
        func timer(resting: Bool = false, preparing: Bool = false, paused: Bool = false, free: Bool = false) -> Session {
            Session(id: "fixture", title: free ? "Pomodoro" : "Break", task: free ? "" : "task",
                    start: 5_000, end: 105_000, pause: paused ? 10_000 : nil, resting: resting,
                    preparing: preparing, countdown: true, rest: 5)
        }

        let focus = timer(), rest = timer(resting: true)
        precondition(focus.immersiveTopic == rest.immersiveTopic)
        precondition(focus.immersiveAccessibilityValue(seconds: nil) == "Focusing, Task: Break")
        precondition(rest.immersiveAccessibilityValue(seconds: nil) == "Break")
        precondition(timer(paused: true).immersiveAccessibilityValue(seconds: nil) == "Focus, Paused, Task: Break")
        precondition(timer(resting: true, paused: true).immersiveAccessibilityValue(seconds: nil) == "Break, Paused")
        let lead = timer(preparing: true)
        precondition(lead.immersiveAccessibilityValue(seconds: nil) == "Preparing to focus, Task: Break")
        precondition(timer(resting: true, preparing: true).immersiveAccessibilityValue(seconds: nil) == "Preparing for a break")
        precondition(lead.immersiveAccessibilityValue(seconds: 4) == "Preparing to focus, Task: Break, \(TimerStyle.remainingDescription(4))")
        for tick in [95, 94] {
            precondition(focus.immersiveAccessibilityValue(seconds: tick) == "Focusing, Task: Break, \(TimerStyle.remainingDescription(tick))")
            precondition(rest.immersiveAccessibilityValue(seconds: tick) == "Break, \(TimerStyle.remainingDescription(tick))")
        }
        var free = timer(free: true)
        free.countUp = true
        precondition(free.immersiveAccessibilityValue(seconds: 8) == "Focusing, \(TimerStyle.elapsedDescription(8))")
        precondition(free.immersiveAccessibilityValue(seconds: nil) == "Focusing")
    }

    @MainActor private func checkFocusOptions() {
        checkImmersiveAccessibility()
        checkWeekReport()
        // With real endpoints installed, Reduce Motion must still skip the
        // display link, including when finishing an interactive gesture.
        let motion = PlayerMotion()
        motion.canvas = CGRect(x: 0, y: 0, width: 560, height: 512)
        motion.compact = CGRect(x: 96, y: 400, width: 448, height: 96)
        for open in [true, false] {
            motion.begin("reduced", reduced: true)
            precondition(!motion.moving && motion.showingExpanded != open)
            let landed = motion.finish(up: open ? 180 : -180, velocity: 0, open: !open, reduced: true)
            precondition(landed == open && motion.showingExpanded == open && motion.fraction == (open ? 1 : 0))
            precondition(!motion.moving && motion.tracking == nil && motion.acceptsControls)
        }
        precondition(Design.timerPhaseMotion(reduced: true) == nil)
        // Check all intermediate positions, including a verb that requires
        // the entire width and the separate-line layout at enlarged type.
        for (required, expanded, stacked) in [(105, 195, false), (162, 231, false), (209, 209, false), (209, 400, true)] {
            var last = CGFloat.zero
            for frame in 0...200 {
                let p = CGFloat(frame) / 200
                let width = Design.desktopTarget + (CGFloat(expanded) - Design.desktopTarget) * VerbReveal.widening(p, stacked: stacked)
                let verb = VerbReveal(p, width: width, required: CGFloat(required), expanded: CGFloat(expanded), stacked: stacked)
                if width < CGFloat(required) { precondition(verb.iconTravel == 0 && verb.opacity == 0) }
                if verb.opacity > 0 { precondition(verb.iconTravel == 1 && verb.fits) }
                precondition(verb.opacity >= last)
                last = verb.opacity
            }
            precondition(last == 1)
        }
        precondition(Design.immersiveShiftSeconds == 60 && Design.immersivePositions.count == 9)
        for safe in [CGSize(width: 320, height: 568), CGSize(width: 660, height: 294),
                     CGSize(width: 1440, height: 880)] {
            let bounds = CGRect(origin: .zero, size: safe)
                .insetBy(dx: Design.immersiveInset, dy: Design.immersiveInset)
            let size = CGSize(width: bounds.width * 0.84, height: bounds.height * 0.8)
            var centers = [CGPoint]()
            for index in 0..<9 {
                let center = ImmersivePlacement(step: index).center(in: bounds, size: size)
                precondition(!centers.contains(center))
                precondition(abs(center.x - bounds.midX) <= (bounds.width - size.width) / 2 + 0.01)
                precondition(abs(center.y - bounds.midY) <= (bounds.height - size.height) / 2 + 0.01)
                centers.append(center)
            }
            precondition(centers.first == CGPoint(x: bounds.midX, y: bounds.midY))
            precondition(ImmersivePlacement(step: 9).center(in: bounds, size: size) == centers.first)
        }
        for (width, sidebar, content) in [(560, 80, 448), (583, 80, 471), (584, 80, 472),
                                          (631, 80, 519), (632, 80, 520), (691, 80, 579), (692, 80, 580),
                                          (699, 80, 587), (700, 187, 473), (735, 187, 508), (740, 187, 513),
                                          (746, 187, 519), (747, 187, 520), (899, 187, 672), (900, 221, 623),
                                          (1099, 221, 822), (1100, 240, 796), (1440, 240, 840)] {
            let layout = DesktopLayout(width: CGFloat(width))
            precondition(layout.sidebar == CGFloat(sidebar) && layout.content == CGFloat(content))
            precondition(layout.contentLeading - layout.sidebar == CGFloat(width) - layout.contentTrailing)
            let size = PlayerSize(width: layout.content)
            precondition(size == (content < 520 ? .compact : .standard))
        }
        let inbox = Destination.inbox.navigationItem(inboxCount: 123)
        precondition(inbox.name == "Inbox, 123 open" && inbox.badge == "123")
        let capped = Destination.inbox.navigationItem(inboxCount: 1200)
        precondition(capped.badge == "999+" && capped.name == "Inbox, 1200 open")
        precondition(Destination.inbox.navigationItem(inboxCount: 0).badge == nil)
        precondition(Design.presets == [15, 25, 45, 60] && Design.focusPresets == [5, 15, 25, 45])
        precondition(Design.breakPresets == [0, 5, 10])
        precondition(Design.headerCanvasPercent == 50 && Design.barCanvasPercent == 25)
        precondition(Design.desktopHeadingSize == 24 && Design.metadata == 14)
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
        let draft = MacCaptureDraft(source: "")
        draft.title = "Write 45m"
        precondition(draft.task.minutes == 45 && draft.task.title == "Write")
        draft.estimate = "1441"
        precondition(draft.minutes == nil)
        draft.estimate = "37"
        draft.setTime(550)
        draft.setRepeat("weekly")
        draft.notes = "  Bring the launch notes.  "
        draft.steps = "First step\n\n Second step "
        let scheduled = draft.task
        precondition(scheduled.day == Date.now.day && scheduled.minute == 550 && scheduled.repeat == "weekly")
        precondition(scheduled.minutes == 37 && scheduled.notes == "Bring the launch notes.")
        precondition(scheduled.subtasks.map(\.title) == ["First step", "Second step"])
        draft.schedule(pastDay)
        precondition(draft.task.needsDateReview)
        draft.schedule("")
        precondition(draft.task.minute == nil && draft.task.repeat == "none" && draft.task.day.isEmpty)
        draft.reset()
        precondition(draft.task == Item())
        plan.continueTask = "open"
        precondition(plan.nextChoices(today: today).map(\.id) == ["open", "timed", "late"])
        plan.continueTask = "inbox"
        precondition(plan.nextChoices(today: today).first?.id == "inbox")
        plan.intervals = true
        precondition(plan.breakPreview(25) == "5 min break" && plan.breakPreview(60) == "2 × 5 min breaks")
        precondition(plan.focusPreview(60) == "60 min focus + 2 × 5 min breaks")
        precondition(plan.focusPreview(1440) == "1440 min focus + 48 × 5 min breaks")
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
        precondition(plan.session?.immersiveTopic == "Writing")
        precondition(plan.session?.desktopPhase(hideTime: true) == "Starting focus")
        precondition(plan.session?.desktopPhase(hideTime: false) == Design.focusIn)
        precondition(plan.session?.desktopRowPhase == "Starting focus")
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
        precondition(plan.session?.immersiveTopic == "Break" && plan.session?.rootID == "first")
        precondition(plan.session?.desktopPhase(hideTime: false) == Design.breakIn)
        precondition(plan.session?.desktopPhase(hideTime: true) == "Starting break")
        precondition(plan.session?.desktopRowPhase == "Starting break")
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
        for rest in [false, true] {
            let waiting = session("waiting", start: 5, end: 305, resting: rest, paused: true)
            let expected = rest ? "Paused before break" : "Paused before focus"
            precondition(waiting.frozen == 4 && waiting.desktopRowPhase == expected)
            precondition(waiting.desktopPhase(hideTime: false) == expected && waiting.desktopPhase(hideTime: true) == expected)
        }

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
                print("Sidebar at timeout:", ClockRenderProbe.sidebar as Any)
                print("Page:", ClockRenderProbe.page as Any, "day:", ClockRenderProbe.detailDay as Any,
                      "calendar:", ClockRenderProbe.calendarHeight as Any, "progress:", calendar.progress)
                print("Focus: sidebar", ClockRenderProbe.sidebarFocus as Any, "page", ClockRenderProbe.focusedPage as Any,
                      "date", ClockRenderProbe.dateActionFocused, "group", ClockRenderProbe.groupFocus as Any,
                      "responder", NSApp.keyWindow?.firstResponder as Any)
                print("Composer:", ClockRenderProbe.composerOpen, "focused", ClockRenderProbe.captureFocused,
                      "last prompt:", ClockRenderProbe.captureLabel, "field:", ClockRenderProbe.captureField,
                      "header height:", ClockRenderProbe.headerHeight, "draft empty:", ClockRenderProbe.draft.isEmpty)
                print("Composer options: panel", ClockRenderProbe.composerPanel as Any, "choice", ClockRenderProbe.composerChoice as Any,
                      "input", ClockRenderProbe.composerField as Any, "date label", ClockRenderProbe.composerDateLabel,
                      "estimate", ClockRenderProbe.composerEstimate as Any, "task", ClockRenderProbe.composerTask as Any,
                      "frames", ClockRenderProbe.composerFrames)
                if let sheet = NSApp.mainWindow?.attachedSheet {
                    print("Sheet:", sheet.frame, "responder:", sheet.firstResponder as Any,
                          "fields:", ClockRenderProbe.sheetFrames, "estimate:", ClockRenderProbe.editorDuration,
                          "typing:", ClockRenderProbe.editorTypingMinutes, "can save:", ClockRenderProbe.editorCanSave)
                }
                for window in NSApp.windows {
                    print(type(of: window), window.title, window.isVisible, window.isMiniaturized, window.isKeyWindow)
                }
                preconditionFailure("Focus operation failed")
            }
        }
        await waitFor { store.plan.serial > 0 }
        precondition(store.plan.keepOpen, "New plans should leave a task open after focus")
        checkTaskSeparators()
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
        @discardableResult
        func checkSidebar(size: DynamicTypeSize = .large, badge: String? = nil, stacked: Bool = false) -> SidebarMeasurement {
            let layout = DesktopLayout(width: window.frame.width)
            guard let sidebar = ClockRenderProbe.sidebar else { preconditionFailure("Sidebar not measured") }
            let titles = Destination.allCases.map(\.rawValue) + ["Suggestions", "Settings"]
            let rows = titles.compactMap { sidebar.rows[$0] }
            let expected: SidebarPresentation = layout.sidebar == Design.railWidth ? .rail : stacked ? .stacked : .inline
            print("Sidebar:", layout.sidebar, rows, "measured:", sidebar.width, sidebar.presentation, sidebar.typeSize)
            print("Sidebar labels:", sidebar.labels, "badge:", sidebar.count ?? "none", sidebar.badge)
            precondition(sidebar.width == layout.sidebar && sidebar.presentation == expected && sidebar.typeSize == size)
            precondition(rows.count == 6)
            for row in rows {
                precondition(row.width >= Design.desktopTarget && row.height >= Design.desktopTarget)
                precondition(abs(row.midX - rows[0].midX) <= 1 && abs(row.width - rows[0].width) <= 1)
            }
            for (previous, next) in zip(rows, rows.dropFirst()) {
                precondition(next.minY >= previous.maxY + Design.sidebarItemGap - 1)
            }
            if expected == .rail {
                precondition(sidebar.width == 80 && sidebar.labels.isEmpty && sidebar.badge.isEmpty)
                precondition(sidebar.icons.count == titles.count)
                for (title, row) in zip(titles, rows) {
                    guard let icon = sidebar.icons[title] else { preconditionFailure("Missing rail icon: \(title)") }
                    precondition(abs(row.midX - sidebar.width / 2) <= 1 && row.width == 48)
                    precondition(row.minX == Design.railInset && row.maxX == sidebar.width - Design.railInset)
                    precondition(row.contains(icon))
                    precondition(abs(icon.midX - row.midX) <= 1 && abs(icon.midY - row.midY) <= 1)
                }
                // Both frames are in window points, measured up from the bottom.
                let topOfFirstButton = sidebar.bottom - rows[0].minY
                for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                    guard let button = window.standardWindowButton(kind) else { preconditionFailure("Missing window control") }
                    let rect = button.convert(button.bounds, to: nil)
                    precondition(!rect.isEmpty && rect.minX >= 0 && rect.maxX <= sidebar.width - 1)
                    precondition(rect.minY > topOfFirstButton)
                }
            }
            if let badge {
                let labels = sidebar.labels
                let count = sidebar.badge
                precondition(sidebar.count == badge && !count.isEmpty && labels.count == titles.count)
                let inbox = labels["Inbox"]!
                let suggestions = labels["Suggestions"]!
                let row = sidebar.rows["Inbox"]!
                precondition(row.insetBy(dx: -1, dy: -1).contains(count))
                precondition(count.minX >= inbox.maxX + Design.controlGap - 1)
                precondition(abs(count.midY - inbox.midY) <= 3)
                if !stacked { precondition(abs(count.maxX - (row.maxX - Design.sidebarInset)) <= 1) }
                for title in titles {
                    let label = labels[title]!
                    let button = sidebar.rows[title]!
                    precondition(!label.isEmpty)
                    precondition(button.insetBy(dx: -1, dy: -1).contains(label))
                    precondition(abs(label.height - labels["Today"]!.height) <= 1, "Wrapped sidebar label: \(title)")
                    if stacked {
                        let line = title == "Inbox" ? label.union(count) : label
                        precondition(abs(line.midX - button.midX) <= 1 && label.minY >= button.minY + 16)
                    } else {
                        precondition(abs(label.minX - suggestions.minX) <= 1)
                    }
                }
            }
            return sidebar
        }
        let captureDisplay = ProcessInfo.processInfo.environment["TEST_IMMERSIVE_DISPLAY"] == "1"
        var offsetsStable = true
        let workspace = NSWorkspace.shared
        let liveMaterials = !workspace.accessibilityDisplayShouldReduceTransparency &&
            !workspace.accessibilityDisplayShouldIncreaseContrast
        if !liveMaterials {
            print("macOS restricts native effects; live diffusion checks require standard transparency and contrast.")
        }
        func checkSidebarMaterial(opaque: Bool) {
            func sidebar(_ view: NSView) -> NSVisualEffectView? {
                if let effect = view as? NSVisualEffectView, effect.material == .sidebar,
                   !effect.isHiddenOrHasHiddenAncestor { return effect }
                for child in view.subviews {
                    if let effect = sidebar(child) { return effect }
                }
                return nil
            }
            let effect = sidebar(window.contentView!)
            if opaque { precondition(effect == nil); return }
            guard let effect else { preconditionFailure("Missing native sidebar") }
            let frame = effect.convert(effect.bounds, to: nil)
            let width = DesktopLayout(width: window.frame.width).sidebar
            precondition(!window.isOpaque && window.backgroundColor.alphaComponent == 0)
            precondition(effect.blendingMode == .behindWindow && abs(frame.minX) <= 1 &&
                         abs(frame.maxX - width) <= 1 && abs(frame.height - window.frame.height) <= 1)
        }
        let originalAppAppearance = NSApp.appearance
        let originalWindowAppearance = window.appearance
        func restoreAppearance() {
            window.appearance = originalWindowAppearance
            NSApp.appearance = originalAppAppearance
        }

        func headerFrame(_ frame: CGRect) -> CGRect {
            frame.offsetBy(dx: DesktopLayout(width: window.frame.width).contentLeading, dy: 0)
        }

        func checkComposer(_ extras: [String] = []) {
            let layout = DesktopLayout(width: window.frame.width)
            let frames = ClockRenderProbe.composerFrames
            let card = frames["card"] ?? .zero
            print("Composer:", card, "controls:", frames)
            precondition(ClockRenderProbe.composerOpen && window.attachedSheet == nil)
            precondition(abs(card.width - min(504, layout.content)) <= 1)
            precondition(abs(card.midX - (layout.contentLeading + layout.content / 2)) <= 1)
            precondition(abs(card.minY - (window.frame.height * 0.36 - 57)) <= 1)
            precondition(card.maxY <= window.frame.height - 11)
            if ClockRenderProbe.composerPanel == nil && ClockRenderProbe.sidebar?.typeSize == .large {
                precondition(abs(card.height - 114) <= 1)
            }
            let keys = ["name", "submit", "date", "estimate", "details"] + extras
            for (index, key) in keys.enumerated() {
                guard let rect = frames[key] else { preconditionFailure("Missing composer control: \(key)") }
                precondition(rect.width >= 44 && rect.height >= 44 && card.contains(rect))
                for other in keys.dropFirst(index + 1) {
                    precondition(rect.intersection(frames[other] ?? .zero).isEmpty, "\(key) overlaps \(other)")
                }
            }
            precondition(abs(ClockRenderProbe.captureField.minX - card.minX - 20) <= 1)
            precondition(abs(frames["submit"]!.midY - ClockRenderProbe.captureField.midY) <= 1)
            if extras.contains("Subtasks") {
                let notes = frames["Notes"]!, steps = frames["Subtasks"]!, prompt = frames["stepsPrompt"]!
                print("Composer details alignment: notes", notes, "steps", steps, "placeholder", prompt)
                precondition(notes.minX == steps.minX && notes.width == steps.width && steps.contains(prompt))
                precondition(abs(prompt.minX - steps.minX - 10) <= 1 && abs(prompt.minY - steps.minY - 10) <= 1)
            }
        }

        func clickComposer(_ key: String) {
            guard let frame = ClockRenderProbe.composerFrames[key] else { preconditionFailure("Missing \(key)") }
            let point = NSPoint(x: frame.midX, y: window.frame.height - frame.midY)
            print("Composer click:", key, point, "frame:", frame)
            click(point)
        }

        func composerEditor(_ input: MacComposer.Field, line: Int = #line) async -> NSTextView {
            let key = input == .notes ? "Notes" : "Subtasks"
            await waitFor({
                guard ClockRenderProbe.composerField == input, !ClockRenderProbe.captureFocused,
                      let box = ClockRenderProbe.composerFrames[key],
                      let editor = window.firstResponder as? NSTextView, editor.window === window,
                      !editor.isFieldEditor, !editor.visibleRect.isEmpty else { return false }
                let rect = editor.convert(editor.visibleRect, to: nil)
                return box.contains(CGPoint(x: rect.midX, y: window.frame.height - rect.midY))
            }, line: line)
            let editor = window.firstResponder as! NSTextView
            print("Composer editor:", input, "selection:", editor.selectedRange(), "visible:", editor.visibleRect)
            return editor
        }

        func checkEnlargedDetails() async {
            let frames = ClockRenderProbe.composerFrames
            let submit = frames["submit"]!
            sendKey("p", 35)
            await waitFor { ClockRenderProbe.draft == "p" }
            clickComposer("details")
            await waitFor { ClockRenderProbe.composerPanel == .details }
            let notes = await composerEditor(.notes)
            await capturePlan("composer-details-enlarged", .aqua)
            checkComposer(["Notes"])
            let viewport = ClockRenderProbe.composerFrames["options"]!
            let steps = ClockRenderProbe.composerFrames["Subtasks"]!
            precondition(steps.maxY > viewport.maxY && viewport.contains(ClockRenderProbe.composerFrames["Notes"]!))
            // Follow the focused editor to its form, avoiding both the native
            // text scroller inside Notes and the plan beneath the composer.
            let ancestors = sequence(first: notes as NSView, next: { $0.superview })
            guard let form = ancestors.compactMap({ $0 as? NSScrollView }).first(where: {
                abs($0.bounds.height - viewport.height) <= 1 && $0.documentView != nil
            }) else { preconditionFailure("No scrolling Details form") }
            let clip = form.contentView
            let end = edgeOffset(form, top: false)
            print("Composer scroll:", clip.bounds.origin, "→", end, "viewport:", viewport, "Subtasks:", steps)
            clip.scroll(to: end)
            form.reflectScrolledClipView(clip)
            await waitFor { viewport.contains(ClockRenderProbe.composerFrames["Subtasks"]!) }
            checkComposer(["Subtasks"])
            clickComposer("Subtasks")
            let editor = await composerEditor(.steps)
            let titles = ["Read draft", "Check dates", "Send feedback"]
            editor.insertText(titles.joined(separator: "\n"), replacementRange: editor.selectedRange())
            await waitFor { ClockRenderProbe.composerTask?.subtasks.map(\.title) == titles }
            await capturePlan("composer-details-enlarged-bottom", .aqua, settle: 260)
            let box = ClockRenderProbe.composerFrames["Subtasks"]!
            print("Composer scrolled: Subtasks", box, "editor:", editor.visibleRect, "submit", submit)
            precondition(viewport.contains(box) && editor.string == titles.joined(separator: "\n"))
            precondition(ClockRenderProbe.composerFrames["submit"] == submit && submit.maxY < viewport.minY)
            sendEscape()
            await waitFor { ClockRenderProbe.composerPanel == nil && ClockRenderProbe.composerChoice == .details }
            precondition(ClockRenderProbe.composerOpen)
            await capturePlan("composer-details-chip-focus", .aqua, settle: 240)
        }

        // Use the actual hit view at the height of the native window buttons.
        // A keyboard responder elsewhere in the window cannot authorize a drag.
        func checkToolbarDrag() {
            guard let chrome = window.contentView?.superview,
                  let zoom = window.standardWindowButton(.zoomButton) else {
                preconditionFailure("Missing window frame or zoom button")
            }
            precondition(window.isMovable && !window.ignoresMouseEvents && window.attachedSheet == nil)
            let responder = window.firstResponder
            let lights = zoom.convert(zoom.bounds, to: nil)
            let title = headerFrame(ClockRenderProbe.titleFrame)
            let commands = headerFrame(ClockRenderProbe.commandFrame)
            let gap = commands.minX - title.maxX
            precondition(gap >= Design.desktopTarget && title.minX > lights.maxX)
            let point = NSPoint(x: title.maxX + gap / 2, y: lights.midY)
            let top = NSPoint(x: point.x, y: window.frame.height - point.y)
            precondition(top.y > 0 && top.y < ClockRenderProbe.headerHeight &&
                         !headerFrame(ClockRenderProbe.dateFrame).contains(top))
            // hitTest takes superview coordinates. Start above SwiftUI so
            // native title bar overlays participate just as they do on click.
            let local = chrome.superview?.convert(point, from: nil) ?? point
            guard let hit = chrome.hitTest(local) else { preconditionFailure("No title bar hit at \(point)") }
            var view: NSView? = hit
            var path = [String]()
            var movable = false
            while let current = view {
                path.append("\(type(of: current)):\(current.mouseDownCanMoveWindow)")
                if current is NSControl || current is NSTextView || current is NSScrollView {
                    movable = false
                    break
                }
                if current.mouseDownCanMoveWindow { movable = true }
                if current === chrome { break }
                view = current.superview
                // Don't grant every descendant a pass via the outer window frame.
                if view === chrome { break }
            }
            print("Toolbar drag:", window.frame.width, top, "gap:", gap, "hit path:", path,
                  "first responder:", responder.map { String(describing: type(of: $0)) } ?? "none")
            precondition(hit.window === window && !hit.isHiddenOrHasHiddenAncestor && movable)
            precondition(window.firstResponder === responder)
        }

        func capturePlan(_ name: String, _ appearance: NSAppearance.Name, settle: Int = 330, sheet: Bool = false) async {
            guard let folder = ProcessInfo.processInfo.environment["TEST_SCREENS"] else { return }
            // Keep both overrides through the action between captures. Restoring
            // just the app here can animate Resume from the light paused field.
            if sheet { await waitFor { window.attachedSheet != nil } }
            let immersive = name.hasPrefix("immersive-")
            let target = immersive ? NSApp.keyWindow! : sheet ? window.attachedSheet! : window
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
            if ["active-min", "active-wide", "idle-clear-light", "idle-clear-dark"].contains(name) {
                checkSidebarMaterial(opaque: false)
            } else if name.hasPrefix("idle-opaque-") {
                checkSidebarMaterial(opaque: true)
            }
            // NSView.cacheDisplay leaves the layer-backed scroll area transparent.
            let url = URL(fileURLWithPath: folder).appendingPathComponent(name + ".png")
            func capture(_ arguments: [String], to file: URL) {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                process.arguments = ["-x"] + arguments + [file.path]
                try! process.run()
                process.waitUntilExit()
                precondition(process.terminationStatus == 0)
            }
            if immersive {
                precondition(target !== window && target.screen === window.screen && target.frame == window.screen!.frame)
            }
            // Preserve both unmodified PNGs before checking either of them.
            let display = immersive && captureDisplay
            let windowURL = display ? url.deletingLastPathComponent().appendingPathComponent(name + "-window.png") : url
            let running = display && !store.hideTime && store.plan.session?.pause == nil
            let deadline = running ? store.plan.session.map { store.plan.clockEnd($0) } : nil
            for attempt in 1...3 {
                // Start on the settled side of a tick. Also bracket both reads
                // with wall time: screencapture can delay the menu's own timer.
                if let deadline {
                    let remaining = deadline.timeIntervalSinceNow
                    let untilTick = remaining - floor(remaining)
                    if untilTick < 0.5 {
                        try! await Task.sleep(for: .seconds(untilTick + 0.16))
                    } else if untilTick > 0.84 {
                        try! await Task.sleep(for: .seconds(untilTick - 0.84))
                    }
                }
                let before = deadline.map { floor($0.timeIntervalSinceNow) }
                let label = store.menuClock.label
                capture(["-o", "-l\(target.windowNumber)"], to: windowURL)
                guard display else { break }
                let index = NSScreen.screens.firstIndex(where: { $0 === target.screen })!
                capture(["-D\(index + 1)"], to: url)
                guard let deadline, attempt < 3,
                      before != floor(deadline.timeIntervalSinceNow) || label != store.menuClock.label else { break }
                // Keep crossed pairs as evidence. Never retry for a pixel
                // mismatch, or exempt the clock from the final comparison.
                print("Fullscreen \(name) crossed a tick; keeping pair \(attempt) and recapturing")
                for file in [windowURL, url] {
                    let crossed = file.deletingPathExtension().appendingPathExtension("tick-\(attempt).png")
                    try! FileManager.default.moveItem(at: file, to: crossed)
                }
            }
            if name == "settings" {
                precondition(window.isKeyWindow && window.attachedSheet == nil)
                return
            }
            if name == "month" {
                // The date picker has no task rows.
                precondition(ClockRenderProbe.calendarHeight == Design.weekdayHeight + 6 * Design.controlTarget)
                return
            }
            // Verify the first task and compact timer have a tinted surface,
            // and that Pip appears on empty and finished days.
            func readPixels(_ file: URL) -> CGContext {
                guard let image = NSBitmapImageRep(data: try! Data(contentsOf: file))?.cgImage else {
                    preconditionFailure("Missing plan screenshot")
                }
                // Normalize the capture to top-down RGBA bytes.
                let width = image.width, height = image.height
                let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                        bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return context
            }
            let context = readPixels(windowURL)
            let width = context.width, height = context.height
            let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
            if immersive {
                let inset = Int(Design.immersiveInset * CGFloat(width) / target.frame.width) - 2
                var left = width, right = 0, top = height, bottom = 0, peak = 0
                let composite = display ? readPixels(url) : nil
                if let composite { precondition(composite.width == width && composite.height == height) }
                let screen = composite?.data?.assumingMemoryBound(to: UInt8.self)
                var indicator = RecordingIndicator()
                withExtendedLifetime((context, composite)) {
                    for y in 0..<height {
                        for x in 0..<width {
                            let index = 4 * (y * width + x)
                            let r = Int(pixels[index]), g = Int(pixels[index + 1]), b = Int(pixels[index + 2])
                            let value = max(r, g, b)
                            precondition(pixels[index + 3] == 255 && value - min(r, g, b) <= 10)
                            if let screen {
                                let sr = Int(screen[index]), sg = Int(screen[index + 1]), sb = Int(screen[index + 2])
                                if max(abs(sr - r), abs(sg - g), abs(sb - b)) > 2 {
                                    guard value <= 2, indicator.record(x: x, y: y, width: width, red: sr, green: sg, blue: sb) else {
                                        print("Unexpected screen difference at", x, y, "window:", r, g, b, "display:", sr, sg, sb)
                                        preconditionFailure("Unexpected fullscreen overlay")
                                    }
                                }
                            }
                            guard value > 2 else { continue }
                            left = min(left, x); right = max(right, x)
                            top = min(top, y); bottom = max(bottom, y)
                            peak = max(peak, value)
                        }
                    }
                }
                print("Fullscreen \(name) \(width)×\(height):", left, top, right, bottom, "peak:", peak, "recording indicator pixels:", indicator.count)
                precondition(indicator.complete, "Unexpected shape or shading of the macOS recording indicator")
                precondition(left >= inset && top >= inset && right < width - inset && bottom < height - inset)
                precondition(store.hideTime ? (145...185).contains(peak) : peak > 200)
                if ["immersive-center", "immersive-before-minute", "immersive-recentered", "immersive-paused"].contains(name) {
                    precondition(abs(left + right - width) < width / 10 && abs(top + bottom - height) < height / 8)
                } else if name == "immersive-moved" || name == "immersive-minute" {
                    precondition(left + right < width && top + bottom < height)
                } else if name == "immersive-paused-moved" {
                    precondition(left + right > width && top + bottom > height)
                }
                return
            }
            if shifted || name.hasPrefix("idle-half-green-") || name.hasPrefix("idle-opaque-") {
                let frame = headerFrame(ClockRenderProbe.dateFrame)
                datesByName[name] = withExtendedLifetime(context) {
                    DatePatch(pixels, width: width, height: height, frame: frame, headerHeight: ClockRenderProbe.headerHeight)
                }
            }
            let inbox = name.hasPrefix("inbox-opaque-") || name.hasPrefix("inbox-live-")
            if ClockRenderProbe.composerOpen {
                // A laid-out control can still be underneath the veil or clipped.
                let frames = ClockRenderProbe.composerFrames
                withExtendedLifetime(context) {
                    for control in ["date", "estimate", "details"] {
                        let ratio = textContrast(pixels, width: width, height: height, window: target.frame.size,
                                                 frame: frames[control]!, dark: dark)
                        precondition(ratio > 2, "Missing \(control) label in \(name)")
                    }
                    let submit = frames["submit"]!
                    let scale = CGFloat(width) / target.frame.width
                    if name == "composer-details" || name == "composer-details-enlarged" {
                        // Empty native scrollers used to draw a gray thumb
                        // inside the field even when there was no overflow.
                        for key in name == "composer-details" ? ["Notes", "Subtasks"] : ["Notes"] {
                            let box = frames[key]!
                            let y = Int(box.midY * scale)
                            let strip = (6...30).map { dx in
                                let x = Int((box.maxX - CGFloat(dx)) * scale)
                                return Int(pixels[4 * (y * width + x)])
                            }
                            print("Composer empty \(key) trailing edge:", strip.min()!, strip.max()!)
                            precondition(strip.max()! - strip.min()! <= 4)
                        }
                    }
                    if name == "composer-details-enlarged-bottom" {
                        // The fixture has exactly three short lines. Sample
                        // each inside the box, clear of its focus ring and caret.
                        let content = frames["Subtasks"]!.insetBy(dx: 10, dy: 10)
                        let line = content.height / 3
                        for index in 0..<3 {
                            let region = CGRect(x: content.minX, y: content.minY + CGFloat(index) * line + 4,
                                                width: 110, height: line - 8)
                            let contrast = textContrast(pixels, width: width, height: height, window: target.frame.size,
                                                        frame: region, dark: dark)
                            print("Composer enlarged subtask line", index + 1, "contrast:", contrast)
                            precondition(contrast >= 4.5)
                        }
                    }
                    var green = 0
                    for y in max(0, Int(submit.minY * scale))..<min(height, Int(submit.maxY * scale)) {
                        for x in max(0, Int(submit.minX * scale))..<min(width, Int(submit.maxX * scale)) {
                            let i = 4 * (y * width + x)
                            if Int(pixels[i + 1]) - Int(pixels[i]) > 12 { green += 1 }
                        }
                    }
                    let area = CGFloat(green) / (scale * scale)
                    precondition((700...1150).contains(area), "Unexpected submit circle in \(name): \(area)")
                }
            }
            if back || inbox || name == "capture-dark" || name == "composer-light" {
                if inbox { precondition(ClockRenderProbe.captureLabel == Design.addToInbox) }
                let reference = back ? headerFrame(ClockRenderProbe.titleFrame) : ClockRenderProbe.capturePrompt
                let ratio = withExtendedLifetime(context) {
                    textContrast(pixels, width: width, height: height, window: target.frame.size,
                                 frame: reference, dark: dark)
                }
                print("Text contrast \(name):", ratio, back ? "Settings" : ClockRenderProbe.captureLabel)
                if ratio < 4.5 { contrastVerified = false }
            }
            if !sheet && (name.hasPrefix("scroll-") || name.hasPrefix("idle-") || inbox || name == "capture-dark" || name.hasPrefix("settings-scroll-")
                || name == "settings-light" || name == "settings-dark"
                || name.hasSuffix("-transition") || name == "active-sole-dark" || name == "active-paused" || name == "active-resumed") {
                let sample = withExtendedLifetime(context) {
                    EdgeSample(pixels, width: width, height: height, window: target.frame.size, dark: dark,
                               heading: headerFrame(ClockRenderProbe.titleFrame), headerHeight: ClockRenderProbe.headerHeight,
                               playerFooter: ClockRenderProbe.playerFooterHeight)
                }
                print("Composite \(name):", sample)
                samplesByName[name] = sample
            }
            if name == "today" || name.hasPrefix("sidebar-") || name.hasPrefix("prompt-enlarged-") ||
                name.hasPrefix("draft-enlarged-") ||
                ["active-inbox", "active-upcoming", "active-progress", "settings-rail", "settings-enlarged"].contains(name) {
                let pane = DesktopLayout(width: window.frame.width).content
                let title = ClockRenderProbe.titleFrame
                let commands = ClockRenderProbe.commandFrame
                var parts = [title, commands]
                if ClockRenderProbe.selectedTab == Destination.day.rawValue {
                    let date = ClockRenderProbe.dateFrame
                    precondition(abs(title.minX - date.minX) <= 1 && abs(date.minY - title.maxY - 2) <= 1)
                    precondition(date.height < title.height && date.maxY <= ClockRenderProbe.headerHeight - 7)
                    parts.append(date)
                }
                print("Header \(name):", parts, "available:", pane)
                for (index, frame) in parts.enumerated() {
                    precondition(!frame.isEmpty && frame.minX >= -1 && frame.maxX <= pane + 1 &&
                                 frame.minY >= 0 && frame.maxY <= ClockRenderProbe.headerHeight)
                    precondition(!parts.dropFirst(index + 1).contains { $0.intersects(frame) })
                }
                if let size = ClockRenderProbe.sidebar?.typeSize, size.isAccessibilitySize {
                    // Check the rendered type and layout, independently of the
                    // injected environment value. The parent used to stay at 24 pt.
                    let today = ClockRenderProbe.selectedTab == Destination.day.rawValue
                    let lastLine = today ? ClockRenderProbe.dateFrame : title
                    precondition(title.height >= size.desktopPointSize(Design.desktopHeadingSize))
                    if today { precondition(lastLine.height >= size.desktopPointSize(Design.metadata)) }
                    precondition(commands.minY >= lastLine.maxY + 3 && abs(commands.maxX - pane) <= 1)
                    precondition(commands.height >= Design.desktopTarget)
                    if !settings.wrappedValue && destination.wrappedValue != .progress {
                        let button = ClockRenderProbe.addButton
                        let label = ClockRenderProbe.addLabel
                        print("Enlarged toolbar:", size, "Add:", button, "text:", label)
                        precondition(commands.insetBy(dx: -1, dy: -1).contains(button))
                        precondition(button.height >= Design.desktopTarget && button.width > Design.desktopTarget)
                        precondition(button.insetBy(dx: 4, dy: 4).contains(label))
                        precondition(label.height >= size.desktopPointSize(Design.actionLabelSize))
                    }
                }
                if name == "sidebar-compact" || name == "sidebar-narrow" {
                    precondition(ClockRenderProbe.addButton.width > Design.desktopTarget)
                    precondition(title.width >= 58 && title.width < 70)
                }
            }
            if name == "today" || name == "sidebar-compact" || name == "sidebar-narrow" || name == "sidebar-wide" {
                let layout = DesktopLayout(width: window.frame.width)
                let x = Int((layout.contentLeading + 24) * CGFloat(width) / window.frame.width)
                let heading = headerFrame(ClockRenderProbe.titleFrame)
                let block = ClockRenderProbe.titleFrame.union(ClockRenderProbe.dateFrame)
                precondition(abs(block.midY - ClockRenderProbe.commandFrame.midY) <= 1)
                let firstInk = withExtendedLifetime(context) {
                    (Int(heading.minY)..<Int(heading.maxY)).first { y in
                        let start = y * height / Int(window.frame.height) * width
                        let scale = CGFloat(width) / window.frame.width
                        return (Int(heading.minX * scale)..<Int(heading.maxX * scale)).contains { column in
                            let red = Int(pixels[4 * (start + column)])
                            return dark ? red > 100 : red < 145
                        }
                    }
                }
                let firstRow = withExtendedLifetime(context) {
                    (0..<Int(window.frame.height)).first { y in
                        let i = 4 * (y * height / Int(window.frame.height) * width + x)
                        return abs(Int(pixels[i]) - (dark ? 3 : 241)) <= 2 &&
                            abs(Int(pixels[i + 1]) - (dark ? 24 : 248)) <= 2
                    }
                }
                print("First row in \(name):", firstRow as Any, "heading ink:", firstInk as Any, "toolbar:", heading)
                precondition((18...24).contains(firstInk ?? 0) && (68...80).contains(firstRow ?? 0))
                precondition(ClockRenderProbe.titleFrame.maxX < ClockRenderProbe.addButton.minX)
                precondition(ClockRenderProbe.addButton.height >= Design.desktopTarget)
                precondition(!ClockRenderProbe.composerOpen)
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
        func sidebarInteractions() async {
            // Establish focus in the real window independently of the host's
            // Tab preference. Send Return through AppKit to the focused button.
            window.makeKeyAndOrderFront(nil)
            await waitFor { window.isKeyWindow && window.attachedSheet == nil }
            ClockRenderProbe.requestSidebarFocus.send(Destination.day.rawValue)
            ClockRenderProbe.previewSidebarHover.send(Destination.inbox.rawValue)
            await waitFor { ClockRenderProbe.sidebarFocus == Destination.day.rawValue }
            await capturePlan("sidebar-selected-focus-hover", .aqua, settle: 240)
            precondition(ClockRenderProbe.sidebarFocus == Destination.day.rawValue && destination.wrappedValue == .day)
            ClockRenderProbe.previewSidebarHover.send(nil)
            let draft = "Review the launch plan"
            ClockRenderProbe.navigation.send(.draft(draft))
            await waitFor { ClockRenderProbe.draft == draft && ClockRenderProbe.captureFocused }
            sendEscape()
            await waitFor { !ClockRenderProbe.composerOpen && ClockRenderProbe.addFocused }
            for utility in ["Suggestions", "Settings"] {
                ClockRenderProbe.requestSidebarFocus.send(utility)
                await waitFor { window.isKeyWindow && ClockRenderProbe.sidebarFocus == utility }
                print("Sending Return to sidebar:", utility, "responder:", window.firstResponder as Any)
                for kind in [NSEvent.EventType.keyDown, .keyUp] {
                    let event = NSEvent.keyEvent(
                        with: kind, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                        isARepeat: false, keyCode: 36)!
                    NSApp.sendEvent(event)
                }
                if utility == "Suggestions" {
                    await waitFor { window.attachedSheet?.isKeyWindow == true && ClockRenderProbe.sidebarFocus == nil }
                    ClockRenderProbe.navigation.send(.suggestions(false, enlarged: false))
                    await waitFor { window.attachedSheet == nil && window.isKeyWindow }
                } else {
                    await waitFor { settings.wrappedValue && ClockRenderProbe.selectedTab == "Settings" }
                    await capturePlan("settings-enlarged", .darkAqua, settle: 220)
                    precondition(window.attachedSheet == nil && ClockRenderProbe.sidebarFocus == utility)
                    sendEscape()
                    await waitFor { !settings.wrappedValue && ClockRenderProbe.selectedTab == Destination.day.rawValue }
                }
                await waitFor { window.isKeyWindow && (ClockRenderProbe.sidebarFocus == utility || ClockRenderProbe.captureFocused) }
                await capturePlan("sidebar-return-\(utility.lowercased())", utility == "Settings" ? .darkAqua : .aqua)
                print("Sidebar return:", utility, "focus:", ClockRenderProbe.sidebarFocus as Any)
                precondition(destination.wrappedValue == .day && ClockRenderProbe.selectedTab == Destination.day.rawValue)
                precondition(ClockRenderProbe.draft == draft)
            }
            ClockRenderProbe.requestSidebarFocus.send(nil)
            ClockRenderProbe.navigation.send(.draft(""))
        }
        func enlargedCapturePrompts() async {
            window.setContentSize(NSSize(width: 560, height: 480))
            await capturePlan("sidebar-reflow-560", .aqua)
            checkSidebar(size: .accessibility5)
            precondition(window.frame.width == 560 && ClockRenderProbe.selectedTab == Destination.day.rawValue)
            func check(_ name: String, label: String, dark: Bool) async {
                await waitFor {
                    ClockRenderProbe.page == destination.wrappedValue &&
                    !ClockRenderProbe.captureFocused && !ClockRenderProbe.composerOpen
                }
                let closedHeight = ClockRenderProbe.headerHeight
                print("Requesting enlarged capture:", label, "closed header height:", closedHeight)
                NotificationCenter.default.post(name: .newTaskRequest, object: nil)
                await waitFor {
                    ClockRenderProbe.composerOpen && ClockRenderProbe.captureFocused && ClockRenderProbe.captureLabel == label
                }
                await capturePlan("prompt-enlarged-\(name)", dark ? .darkAqua : .aqua, settle: 280)
                checkSidebar(size: .accessibility5)
                let field = ClockRenderProbe.captureField
                let text = ClockRenderProbe.capturePrompt
                print("Enlarged capture:", label, text, "field:", field)
                checkComposer()
                precondition(ClockRenderProbe.composerOpen && ClockRenderProbe.captureFocused)
                precondition(ClockRenderProbe.captureLabel == label && ClockRenderProbe.draft.isEmpty)
                precondition(field.insetBy(dx: -1, dy: -1).contains(text) && text.height > 25)
                precondition(abs(ClockRenderProbe.headerHeight - closedHeight) <= 1)
                if name == "inbox" {
                    await checkEnlargedDetails()
                }
                sendEscape()
                await waitFor {
                    !ClockRenderProbe.captureFocused && !ClockRenderProbe.composerOpen && ClockRenderProbe.addFocused &&
                    abs(ClockRenderProbe.headerHeight - closedHeight) <= 1
                }
                if name == "inbox" {
                    ClockRenderProbe.navigation.send(.draft(""))
                    await waitFor { ClockRenderProbe.draft.isEmpty }
                }
            }
            destination.wrappedValue = .inbox
            await check("inbox", label: Design.addToInbox, dark: false)
            destination.wrappedValue = .upcoming
            await check("upcoming", label: Design.addToTomorrow, dark: true)
            // Include a long month and year, then restore the original calendar.
            let year = Calendar.current.component(.year, from: .now) + 1
            for (month, day, name) in [(9, 30, "date"), (1, 9, "jan-9")] {
                let date = Calendar.current.date(from: DateComponents(year: year, month: month, day: day))!
                ClockRenderProbe.navigation.send(.reveal(date))
                // The overview and the selected agenda share the same destination.
                await waitForUpcomingFocus(day: date.day)
                await check(name, label: Design.captureLabel(day: date.day, selected: true), dark: month == 1)
                ClockRenderProbe.navigation.send(.back)
                await waitFor { ClockRenderProbe.detailDay == nil && upcoming.wrappedValue.selected == nil }
            }
            destination.wrappedValue = .day
            await waitFor { ClockRenderProbe.page == .day }
        }
        func scrollView(in target: NSWindow) -> NSScrollView? {
            guard let root = target.contentView else { return nil }
            // SwiftUI can fade the mounted plan without changing its native view alpha.
            // Only the expanded timer's viewport extends over the sidebar rail.
            let focus = target === window && expanded.wrappedValue
            let rail = NSPoint(x: root.bounds.minX + Design.railWidth / 2, y: root.bounds.midY)
            func find(_ view: NSView) -> NSScrollView? {
                guard !view.isHiddenOrHasHiddenAncestor, view.alphaValue > 0,
                      (view.layer?.opacity ?? 1) > 0 else { return nil }
                if let scroll = view as? NSScrollView, scroll.bounds.width > 350,
                   !focus || scroll.visibleRect.contains(scroll.convert(rail, from: root)),
                   let document = scroll.documentView,
                   document.bounds.height + scroll.contentInsets.top + scroll.contentInsets.bottom > scroll.contentView.bounds.height {
                    return scroll
                }
                for child in view.subviews.reversed() {
                    if let result = find(child) { return result }
                }
                return nil
            }
            return find(root)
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
        func edgeOffset(_ scroll: NSScrollView, top: Bool) -> NSPoint {
            let clip = scroll.contentView
            let document = scroll.documentView!
            let travel = document.frame.height + clip.bounds.height + scroll.contentInsets.top + scroll.contentInsets.bottom
            let proposed = clip.bounds.offsetBy(dx: 0, dy: document.isFlipped != top ? travel : -travel)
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
        func protectedAtPlay(footer: Bool) -> Bool {
            guard let root = window.contentView else { return false }
            let layout = DesktopLayout(width: window.frame.width)
            let x = layout.contentTrailing - (footer ? 34 : 43)
            let y: CGFloat = footer ? window.frame.height - ClockRenderProbe.playerFooterHeight + 18 : ClockRenderProbe.headerHeight - 6
            let point = NSPoint(x: x, y: window.frame.height - y)
            let local = root.superview?.convert(point, from: nil) ?? point
            guard let hit = root.hitTest(local) else { return false }
            print("Covered play at \(x),\(y):", type(of: hit))
            return hit.enclosingScrollView == nil && !(hit is NSScrollView)
        }

        func sendKey(_ text: String, _ code: UInt16, flags: NSEvent.ModifierFlags = [], in target: NSWindow? = nil) {
            NSApp.sendEvent(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: (target ?? window).windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
                isARepeat: false, keyCode: code)!)
        }
        func sendEscape() { sendKey("\u{1b}", 53) }
        // Queue release before mouseDown so AppKit can track the actual button.
        func click(_ point: NSPoint, in target: NSWindow? = nil) {
            func mouse(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                   timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: (target ?? window).windowNumber,
                                   context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
            }
            let down = mouse(.leftMouseDown)
            NSApp.postEvent(mouse(.leftMouseUp), atStart: true)
            NSApp.sendEvent(down)
        }
        func waitForUpcomingFocus(day: String? = nil, group: String? = nil, line: Int = #line) async {
            await waitFor({
                guard window.isKeyWindow, ClockRenderProbe.selectedTab == Destination.upcoming.rawValue,
                      upcoming.wrappedValue.selected == day,
                      ClockRenderProbe.sidebarFocus == nil, ClockRenderProbe.detailDay == day,
                      ClockRenderProbe.groupFocus == group, !upcoming.wrappedValue.choosingDate,
                      ClockRenderProbe.calendarHeight == nil else { return false }
                if day != nil { return ClockRenderProbe.focusedPage == .upcoming && !ClockRenderProbe.dateActionFocused }
                return ClockRenderProbe.dateActionFocused == (group == nil)
            }, line: line)
            print("Upcoming focus:", day ?? group ?? Design.chooseDate, "responder:", window.firstResponder as Any)
        }
        func checkGroupReturn(_ day: String, task: String) async {
            window.makeKeyAndOrderFront(nil)
            await waitFor {
                window.isKeyWindow && ClockRenderProbe.sidebar != nil && ClockRenderProbe.groupFrames[day]?.isEmpty == false
            }
            guard let scroll = scrollView(in: window) else {
                preconditionFailure("Expected a scrollable Upcoming list in \(window.frame)")
            }
            let clip = scroll.contentView
            let origin = clip.bounds.origin
            let heading = ClockRenderProbe.groupFrames[day]!
            print("Upcoming before scroll:", day, "window:", window.frame, "clip:", clip.bounds,
                  "document:", scroll.documentView?.bounds as Any, "heading:", heading)
            // AppKit can scroll the clip without a new SwiftUI global frame.
            // Save the heading in clip coordinates while its position is known.
            let center = NSPoint(x: heading.midX, y: ClockRenderProbe.sidebar!.bottom - heading.midY)
            let target = clip.convert(center, from: nil)
            let distance: CGFloat = 40
            precondition(scrollBy(distance))
            try! await Task.sleep(for: .milliseconds(100))
            window.contentView?.layoutSubtreeIfNeeded()
            let offset = clip.bounds.origin
            let point = clip.convert(target, to: nil)
            print("Upcoming click:", day, "clip:", origin, "→", offset, "window:", center, "→", point,
                  "heading probe:", ClockRenderProbe.groupFrames[day] as Any)
            precondition(abs(abs(offset.y - origin.y) - distance) <= 1 && clip.bounds.contains(target))
            precondition(abs(point.y - center.y - distance) <= 1)
            click(point)
            await waitForUpcomingFocus(day: day)
            sendKey("\u{F701}", 125, flags: [.function, .numericPad])
            await waitFor { ClockRenderProbe.selectedRow == task }
            func checkEscape() async {
                sendEscape()
                await waitForUpcomingFocus(group: day)
                try! await Task.sleep(for: .milliseconds(Design.arrivalMs))
                window.contentView?.layoutSubtreeIfNeeded()
                let returned = clip.convert(target, to: nil)
                print("Upcoming return:", day, "focus:", ClockRenderProbe.groupFocus as Any,
                      "clip:", clip.bounds.origin, "window:", returned, "heading probe:", ClockRenderProbe.groupFrames[day] as Any)
                precondition(ClockRenderProbe.groupFocus == day && ClockRenderProbe.sidebarFocus == nil)
                precondition(scrollView(in: window) === scroll && abs(clip.bounds.origin.y - offset.y) <= 1)
                precondition(abs(returned.y - point.y) <= 1 && abs(returned.x - point.x) <= 1)
            }
            await checkEscape()
            sendKey("\r", 36)
            await waitForUpcomingFocus(day: day)
            await checkEscape()
        }
        func playerClickPoint() -> NSPoint {
            let time = ClockRenderProbe.stripTime
            let footer = ClockRenderProbe.playerFooter
            precondition(!time.isEmpty && footer.contains(time))
            // SwiftUI's global origin can exclude the title bar. Use the
            // physical bottom edge shared by the footer and AppKit instead.
            return NSPoint(x: time.midX, y: footer.maxY - time.midY)
        }
        func checkInboxEntry() async {
            let frame = ClockRenderProbe.capturePrompt
            let point = NSPoint(x: frame.midX, y: window.frame.height - frame.midY)
            click(point)
            await waitFor { ClockRenderProbe.captureFocused && ClockRenderProbe.draft.isEmpty }
            func typeKey(_ text: String, _ code: UInt16) {
                NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: point, modifierFlags: [],
                                                 timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                 context: nil, characters: text, charactersIgnoringModifiers: text,
                                                 isARepeat: false, keyCode: code)!)
            }
            typeKey("x", 7)
            await waitFor { ClockRenderProbe.draft == "x" }
            sendEscape()
            await waitFor { !ClockRenderProbe.captureFocused && !ClockRenderProbe.composerOpen }
            sendKey("n", 45, flags: .command)
            await waitFor { ClockRenderProbe.captureFocused && ClockRenderProbe.draft == "x" }
            typeKey("\u{7f}", 51)
            await waitFor { ClockRenderProbe.draft.isEmpty }
            for (text, key) in [("x", UInt16(7)), ("y", UInt16(16))] {
                typeKey(text, key)
                await waitFor { ClockRenderProbe.draft == text }
                typeKey("\r", 36)
                await waitFor {
                    ClockRenderProbe.captureFocused && ClockRenderProbe.draft.isEmpty &&
                    store.plan.tasks.contains { $0.title == text && $0.day.isEmpty }
                }
                let added = store.plan.tasks.first { $0.title == text && $0.day.isEmpty }!
                store.send("delete", ["target": added.id, "version": added.version])
                await waitFor { !store.plan.tasks.contains { $0.id == added.id } }
            }
            precondition(ClockRenderProbe.captureFocused && store.plan.session == nil)
            print("Quick entry: click, Escape, draft restoration and consecutive Return submissions")
        }

        func checkComposerOptions() async {
            checkComposer()
            let name = ClockRenderProbe.captureField
            let header = ClockRenderProbe.headerHeight
            let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date.now)!.day
            func checkTomorrow(_ stage: String, line: Int = #line) {
                let item = ClockRenderProbe.composerTask
                print("Composer \(stage): expected", tomorrow, "chip", ClockRenderProbe.composerDateLabel, "draft", item as Any)
                precondition(item?.day == tomorrow && ClockRenderProbe.composerDateLabel == "Tomorrow",
                             "Composer changed destination at \(stage)", line: UInt(line))
            }
            sendKey("z", 6)
            await waitFor { ClockRenderProbe.draft == "z" }
            clickComposer("date")
            await waitFor { ClockRenderProbe.composerPanel == .date }
            await capturePlan("composer-date", .darkAqua)
            checkComposer(["tomorrow", "inbox", "Date", "Time", "Repeat"])
            precondition(ClockRenderProbe.composerDateLabel == Design.inbox)
            clickComposer("tomorrow")
            // The synthetic release is queued. Wait for the real button action
            // and the resulting chip update before Escape removes its panel.
            await waitFor { ClockRenderProbe.composerTask?.day == tomorrow && ClockRenderProbe.composerDateLabel == "Tomorrow" }
            checkTomorrow("after date click")
            await capturePlan("composer-tomorrow", .darkAqua, settle: 210)
            sendEscape()
            await waitFor { ClockRenderProbe.composerPanel == nil && ClockRenderProbe.composerChoice == .date }
            precondition(ClockRenderProbe.composerOpen && ClockRenderProbe.captureField == name)
            checkTomorrow("after date Escape")
            clickComposer("estimate")
            await waitFor { ClockRenderProbe.composerPanel == .estimate }
            await capturePlan("composer-estimate", .aqua)
            checkComposer(["preset-0", "preset-15", "preset-25", "preset-45", "preset-60", "Custom minutes"])
            clickComposer("Custom minutes")
            await waitFor { ClockRenderProbe.composerField == .minutes }
            sendKey("0", 29)
            await waitFor {
                ClockRenderProbe.composerEstimate == "0" && ClockRenderProbe.composerFrames["estimateError"] != nil
            }
            let rejected = ClockRenderProbe.rejectedEstimates
            clickComposer("submit")
            await waitFor { ClockRenderProbe.rejectedEstimates > rejected && ClockRenderProbe.composerField == .minutes }
            await capturePlan("composer-estimate-invalid", .aqua, settle: 250)
            let validation = ClockRenderProbe.composerFrames["estimateError"]!
            print("Composer inline estimate error:", validation)
            precondition(ClockRenderProbe.composerFrames["options"]!.contains(validation) && !validation.isEmpty)
            precondition(ClockRenderProbe.composerPanel == .estimate && !store.plan.tasks.contains { $0.title == "z" })
            checkTomorrow("after invalid estimate")
            clickComposer("preset-25")
            await waitFor {
                ClockRenderProbe.composerPanel == nil && ClockRenderProbe.captureFocused &&
                ClockRenderProbe.composerEstimate == "25" && ClockRenderProbe.composerTask?.minutes == 25
            }
            checkTomorrow("after estimate")
            clickComposer("details")
            await waitFor { ClockRenderProbe.composerPanel == .details }
            let notes = await composerEditor(.notes)
            await capturePlan("composer-details", .aqua)
            checkComposer(["Notes", "Subtasks"])
            precondition(ClockRenderProbe.captureField == name && ClockRenderProbe.headerHeight == header)
            precondition(window.firstResponder === notes && notes.selectedRange() == NSRange(location: 0, length: 0))
            let note = "Share the draft with the team."
            let steps = ["Check dates", "Send feedback"]
            notes.insertText(note, replacementRange: notes.selectedRange())
            await waitFor { ClockRenderProbe.composerTask?.notes == note }
            clickComposer("Subtasks")
            let subtasks = await composerEditor(.steps)
            subtasks.insertText(steps.joined(separator: "\n"), replacementRange: subtasks.selectedRange())
            await waitFor { ClockRenderProbe.composerTask?.subtasks.map(\.title) == steps }
            checkTomorrow("after details")
            await capturePlan("composer-details-typed", .aqua, settle: 160)
            click(NSPoint(x: window.frame.width - 20, y: 45))
            await waitFor { !ClockRenderProbe.composerOpen && ClockRenderProbe.addFocused }
            destination.wrappedValue = .day
            await waitFor { ClockRenderProbe.page == .day && ClockRenderProbe.draft.isEmpty }
            destination.wrappedValue = .inbox
            await waitFor { ClockRenderProbe.page == .inbox && ClockRenderProbe.draft == "z" }
            NotificationCenter.default.post(name: .newTaskRequest, object: nil)
            await waitFor {
                ClockRenderProbe.captureFocused && ClockRenderProbe.composerOpen && ClockRenderProbe.composerTask?.title == "z" &&
                ClockRenderProbe.composerDateLabel == "Tomorrow"
            }
            checkTomorrow("restored before submit")
            precondition(ClockRenderProbe.composerTask?.notes == note && ClockRenderProbe.composerTask?.subtasks.map(\.title) == steps)
            precondition(ClockRenderProbe.composerTask?.minutes == 25)
            clickComposer("submit")
            await waitFor {
                !ClockRenderProbe.composerOpen && ClockRenderProbe.addFocused && ClockRenderProbe.draft.isEmpty &&
                store.plan.tasks.contains { $0.title == "z" }
            }
            print("Composer saved: expected", tomorrow, "matches", store.plan.tasks.filter { $0.title == "z" })
            guard let saved = store.plan.tasks.first(where: { $0.title == "z" && $0.day == tomorrow }) else {
                preconditionFailure("Composer lost the chosen date")
            }
            precondition(saved.minutes == 25 && saved.notes == note && saved.subtasks.map(\.title) == steps)
            await capturePlan("composer-arrow-saved", .aqua, settle: 260)
            store.send("delete", ["target": saved.id, "version": saved.version])
            await waitFor { !store.plan.tasks.contains { $0.id == saved.id } }
            store.notice = nil
        }

        func sheetFrame(_ name: String) -> CGRect {
            guard let frame = ClockRenderProbe.sheetFrames[name], !frame.isEmpty else {
                preconditionFailure("Missing sheet control: \(name)")
            }
            return frame
        }
        func clickSheet(_ name: String) {
            let frame = sheetFrame(name)
            let point = NSPoint(x: frame.midX, y: sheetFrame("footer").maxY - frame.midY)
            print("Sheet click:", name, point)
            click(point, in: window.attachedSheet!)
        }
        // A content margin alone still passes an end-of-list clearance test.
        // Check the viewport itself, including at intermediate scroll offsets.
        func checkSheet(_ controls: [String] = [], pinned: CGRect? = nil) {
            let header = sheetFrame("header"), footer = sheetFrame("footer"), viewport = sheetFrame("viewport")
            print("Sheet geometry:", header, viewport, footer, "visible controls:", controls)
            precondition(header.maxY < viewport.maxY && abs(viewport.maxY - footer.minY) <= 1)
            precondition(footer.height >= Design.desktopTarget && (pinned == nil || pinned == footer))
            for (index, key) in controls.enumerated() {
                let frame = sheetFrame(key)
                print("Sheet field:", key, frame)
                precondition(frame.minY >= header.maxY - 1 && viewport.insetBy(dx: -1, dy: -1).contains(frame))
                precondition(frame.width >= Design.desktopTarget && frame.height >= Design.desktopTarget)
                for other in controls.dropFirst(index + 1) {
                    precondition(frame.intersection(sheetFrame(other)).isEmpty, "\(key) overlaps \(other)")
                }
            }
        }
        func checkEditor(_ task: Item) async -> Item {
            let fields = ["name", "details", "Date", "Time", "Repeat", "estimate-0", "estimate-15",
                          "estimate-25", "estimate-45", "estimate-60", "estimate-custom"]
            let startedOnAdd = ClockRenderProbe.addFocused
            ClockRenderProbe.sheetFrames.removeAll()
            ClockRenderProbe.navigation.send(.editor(task))
            await capturePlan("editor-dark", .darkAqua, settle: 450, sheet: true)
            let sheet = window.attachedSheet!
            let footer = sheetFrame("footer")
            checkSheet(fields)
            precondition(ClockRenderProbe.sheetFrames["minutes"] == nil)
            for key in ["delete", "cancel", "save"] {
                let frame = sheetFrame(key)
                precondition(frame.height >= Design.desktopTarget && footer.contains(frame))
            }
            precondition(sheetFrame("delete").maxX < sheetFrame("cancel").minX &&
                         sheetFrame("cancel").maxX < sheetFrame("save").minX)
            if let editor = sheet.firstResponder as? NSTextView, editor.string == task.title {
                precondition(editor.selectedRange().length == 0, "Opening an existing task selected its name")
            }
            await capturePlan("editor-light", .aqua, settle: 220, sheet: true)
            checkSheet(fields, pinned: footer)
            clickSheet("Time")
            await waitFor { ClockRenderProbe.editorTask?.minute == 540 && ClockRenderProbe.sheetFrames["clearTime"] != nil }
            await capturePlan("editor-timed", .darkAqua, settle: 280, sheet: true)
            checkSheet(fields, pinned: footer)
            precondition(sheetFrame("Time").contains(sheetFrame("clearTime")))
            clickSheet("clearTime")
            await waitFor { ClockRenderProbe.editorTask?.minute == nil }
            precondition(ClockRenderProbe.editorTask?.repeat == "daily" && ClockRenderProbe.editorTask?.day == task.day)
            clickSheet("estimate-0")
            await waitFor { ClockRenderProbe.editorDuration.isEmpty && ClockRenderProbe.editorCanSave }
            clickSheet("estimate-custom")
            await waitFor { ClockRenderProbe.editorTypingMinutes && sheet.firstResponder is NSTextView }
            sendKey("\u{19}", 48, flags: .shift, in: sheet)
            await waitFor { !ClockRenderProbe.editorTypingMinutes && sheet.isKeyWindow }
            sendKey("\t", 48, in: sheet)
            await waitFor { ClockRenderProbe.editorTypingMinutes && sheet.firstResponder is NSTextView }
            let input = sheet.firstResponder as! NSTextView
            for value in ["0", "1.5", "abc", "1441", "1440", "1", "37"] {
                input.insertText(value, replacementRange: NSRange(location: 0, length: input.string.utf16.count))
                await waitFor { ClockRenderProbe.editorDuration == value }
                let valid = ["1440", "1", "37"].contains(value)
                print("Editor validation:", value, ClockRenderProbe.editorCanSave)
                precondition(ClockRenderProbe.editorCanSave == valid)
                if value == "1441" {
                    await capturePlan("editor-estimate-invalid", .aqua, settle: 180, sheet: true)
                    checkSheet(fields + ["minutes"], pinned: footer)
                    precondition(sheetFrame("estimateError").maxY < footer.minY)
                }
            }
            sendKey("\u{1b}", 53, in: sheet)
            await waitFor { sheet.attachedSheet?.isKeyWindow == true }
            let prompt = sheet.attachedSheet!
            func findKeepEditing(_ root: NSView) -> NSButton? {
                if let button = root as? NSButton, button.title == Design.keepEditing { return button }
                return root.subviews.lazy.compactMap(findKeepEditing).first
            }
            guard let keep = findKeepEditing(prompt.contentView!) else { preconditionFailure("No Keep editing action") }
            keep.performClick(nil)
            await waitFor { sheet.attachedSheet == nil && sheet.isKeyWindow }
            precondition(ClockRenderProbe.editorDuration == "37" && ClockRenderProbe.editorCanSave)
            clickSheet("save")
            await waitFor { window.attachedSheet == nil && window.isKeyWindow }
            let saved = store.plan.tasks.first { $0.id == task.id }!
            precondition(saved.minutes == 37 && saved.minute == nil && saved.repeat == "daily")

            ClockRenderProbe.sheetFrames.removeAll()
            ClockRenderProbe.navigation.send(.editor(saved))
            await capturePlan("editor-custom", .darkAqua, settle: 400, sheet: true)
            checkSheet(fields + ["minutes"])
            precondition(ClockRenderProbe.editorDuration == "37")
            clickSheet("minutes")
            await waitFor { ClockRenderProbe.editorTypingMinutes && window.attachedSheet?.firstResponder is NSTextView }
            let reopened = window.attachedSheet!.firstResponder as! NSTextView
            reopened.selectAll(nil)
            reopened.deleteBackward(nil)
            await waitFor { ClockRenderProbe.editorDuration.isEmpty && ClockRenderProbe.editorCanSave }
            clickSheet("estimate-60")
            await waitFor { ClockRenderProbe.editorDuration == "60" }
            clickSheet("save")
            await waitFor { window.attachedSheet == nil && window.isKeyWindow }
            let restored = store.plan.tasks.first { $0.id == task.id }!
            precondition(restored.minutes == task.minutes && restored.title == task.title && restored.day == task.day)
            if startedOnAdd { await waitFor { ClockRenderProbe.addFocused } }
            return restored
        }
        func checkEditorOverflow(_ task: Item, enlarged: Bool) async {
            var detailed = task
            detailed.notes = "Review the induction step.\nCheck the boundary conditions."
            detailed.resumeNote = "Start with the second example"
            detailed.subtasks = [Subtask(title: "Read the proof", done: true), Subtask(title: "Work through the examples")]
            detailed.minute = 575
            ClockRenderProbe.sheetFrames.removeAll()
            ClockRenderProbe.navigation.send(.editor(detailed, enlarged: enlarged))
            let prefix = enlarged ? "editor-enlarged" : "editor-min"
            await capturePlan(prefix, .darkAqua, settle: 400, sheet: true)
            let sheet = window.attachedSheet!
            let footer = sheetFrame("footer")
            print("Editor parent and sheet:", window.frame, sheet.frame)
            precondition(sheet.screen!.visibleFrame.contains(sheet.frame))
            checkSheet(["name", "details", "notes"])
            precondition(scrollBy(enlarged ? 295 : 110, in: sheet))
            await capturePlan(prefix + "-middle", .darkAqua, settle: 150, sheet: true)
            checkSheet(pinned: footer)
            precondition(scrollBy(2000, in: sheet))
            await capturePlan(prefix + "-end", .aqua, settle: 200, sheet: true)
            checkSheet(["Repeat", "estimate-0", "estimate-custom"], pinned: footer)
            if !enlarged {
                precondition(scrollBy(-2000, in: sheet))
                await waitFor { sheetFrame("name").minY >= sheetFrame("header").maxY - 1 }
                clickSheet("notes")
                await waitFor { (sheet.firstResponder as? NSTextView)?.isFieldEditor == false }
                let editor = sheet.firstResponder as! NSTextView
                editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
                sendKey("\r", 36, in: sheet)
                await waitFor { ClockRenderProbe.editorTask?.notes == detailed.notes + "\n" }
                precondition(sheet.isKeyWindow && store.plan.tasks.contains(task))
            }
            ClockRenderProbe.navigation.send(.editor(nil))
            await waitFor { window.attachedSheet == nil && window.isKeyWindow }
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
            NotificationCenter.default.post(name: .newTaskRequest, object: nil)
            await waitFor { ClockRenderProbe.captureFocused && ClockRenderProbe.captureLabel == Design.addTask }
            NotificationCenter.default.post(name: .monthRequest, object: nil)
            NotificationCenter.default.post(name: .settingsRequest, object: nil)
            await capturePlan("composer-light", .aqua)
            precondition(!settings.wrappedValue && destination.wrappedValue == .day && ClockRenderProbe.captureFocused)
            checkComposer()
            await capturePlan("capture-dark", .darkAqua)
            checkComposer()
            sendEscape()
            await waitFor { !ClockRenderProbe.captureFocused }
            // The runner may request Reduce Transparency. Override only the
            // planner's decision, leaving AppKit and SwiftUI preferences intact.
            ClockRenderProbe.transparency.send(.transparent)
            await capturePlan("idle-clear-dark", .darkAqua)
            await capturePlan("idle-clear-light", .aqua)
            let task = await checkEditor(store.plan.tasks.first { $0.title == title }!)
            window.setContentSize(NSSize(width: 560, height: 480))
            await checkEditorOverflow(task, enlarged: false)
            await checkEditorOverflow(task, enlarged: true)
            window.setContentSize(NSSize(width: 735, height: 628))
            ClockRenderProbe.sheetFrames.removeAll()
            store.choosingDuration = true
            await capturePlan("focus-controls", .aqua, settle: 460, sheet: true)
            await capturePlan("focus-controls-dark", .darkAqua, sheet: true)
            let standardPreview = ClockRenderProbe.durationPreview
            precondition(standardPreview.height > 0 && standardPreview.maxY < ClockRenderProbe.durationStart.minY)
            checkSheet()
            ClockRenderProbe.navigation.send(.enlargeDuration)
            await capturePlan("focus-controls-enlarged", .darkAqua, sheet: true)
            let fixed = sheetFrame("footer")
            checkSheet()
            precondition(scrollBy(100, in: window.attachedSheet))
            await capturePlan("focus-controls-enlarged-middle", .darkAqua, settle: 150, sheet: true)
            checkSheet(pinned: fixed)
            precondition(scrollBy(1000, in: window.attachedSheet), "Enlarged duration form must scroll")
            await capturePlan("focus-controls-enlarged-end", .aqua, sheet: true)
            checkSheet(pinned: fixed)
            let largePreview = ClockRenderProbe.durationPreview
            print("Duration preview:", standardPreview, "→", largePreview)
            precondition(largePreview.height > 2.5 * standardPreview.height && largePreview.minY > 0)
            precondition(largePreview.height <= 4.25 * standardPreview.height && largePreview.width < 320,
                         "Expected one centered line for focus and one for all 48 breaks")
            precondition(largePreview.maxY < ClockRenderProbe.durationStart.minY)
            let durationSheet = window.attachedSheet!
            precondition(scrollBy(-1000, in: durationSheet))
            await waitFor { sheetFrame("focusMinutes").minY > sheetFrame("header").maxY }
            clickSheet("focusMinutes")
            await waitFor { durationSheet.firstResponder is NSTextView }
            let dial = durationSheet.firstResponder as! NSTextView
            precondition(dial.string == "1440")
            dial.insertText("1441", replacementRange: NSRange(location: 0, length: 4))
            await waitFor { ClockRenderProbe.sheetFrames["focusError"] != nil }
            precondition(scrollBy(1000, in: durationSheet))
            await capturePlan("focus-controls-enlarged-invalid", .darkAqua, settle: 210, sheet: true)
            checkSheet(pinned: fixed)
            precondition(sheetFrame("focusError").maxY < fixed.minY && store.plan.session == nil)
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
            precondition(ClockRenderProbe.rowPhase == Session.startingFocus)
            let calendarButton = ClockRenderProbe.scheduleFrame
            let standardPhase = ClockRenderProbe.rowPhaseFrame
            store.hideTime = true
            await capturePlan("preparing-hidden", .darkAqua)
            precondition(ClockRenderProbe.rowPhase == Session.startingFocus)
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
                precondition(ClockRenderProbe.rowPhaseFrame.minX >= frame.maxX + Design.groupActionGap - 1)
            }
            checkSchedule()
            print("Compact player:", strip, "at", window.frame.size, "Pause:", pause)
            precondition((60...72).contains(strip.height) && strip.width == DesktopLayout(width: window.frame.width).content)
            precondition(PlayerSize(width: strip.width) == .compact)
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
            let narrowPlayer = ClockRenderProbe.player
            precondition(narrowPlayer == CGSize(width: 448, height: strip.height))
            precondition(ClockRenderProbe.stripTime.maxX <= ClockRenderProbe.pauseFrame.minX)
            click(playerClickPoint())
            await waitFor { expanded.wrappedValue && !ClockRenderProbe.moving && ClockRenderProbe.travel == 1 }
            await capturePlan("active-min-expanded", .darkAqua)
            sendEscape()
            await waitFor { !expanded.wrappedValue && !ClockRenderProbe.moving && ClockRenderProbe.travel == 0 }
            precondition(ClockRenderProbe.player == narrowPlayer && store.plan.session?.id == session.id)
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
            // Native material varies by macOS version. Compare the measured
            // endpoints and require a visible change and both intermediate frames.
            var phasesVerified = abs(samplesByName["active-sole-dark"]!.playerRed - running) <= 3 && paused - running >= 12
            for name in ["pause-transition", "resume-transition"] {
                let red = samplesByName[name]!.playerRed
                let (from, to) = name == "pause-transition" ? (running, paused) : (paused, running)
                print("Player \(name) red: \(from) → \(red) → \(to)")
                if !(running < red && red < paused) { phasesVerified = false }
            }
            let todayCommands = ClockRenderProbe.commandFrame
            func checkCommandPosition() {
                let frame = ClockRenderProbe.commandFrame
                precondition(abs(frame.maxX - todayCommands.maxX) <= 1 && abs(frame.midY - todayCommands.midY) <= 1)
                precondition(frame.height >= Design.desktopTarget)
            }
            for page in [Destination.inbox, .upcoming, .progress] {
                destination.wrappedValue = page
                await capturePlan("active-\(page.rawValue.lowercased())", .darkAqua)
                precondition(store.plan.session?.id == session.id)
                precondition(!ClockRenderProbe.composerOpen)
                checkCommandPosition()
                checkAnchor()
            }
            NotificationCenter.default.post(name: .settingsRequest, object: nil)
            await waitFor { settings.wrappedValue }
            await capturePlan("settings-light", .aqua)
            await capturePlan("settings-dark", .darkAqua)
            precondition(ClockRenderProbe.selectedTab == "Settings" && window.attachedSheet == nil)
            precondition(!ClockRenderProbe.composerOpen)
            checkCommandPosition()
            precondition(store.plan.session?.id == session.id)
            checkAnchor()
            // Compare the document and the native clip while the plan is
            // disabled. A legacy scroller used to shift Settings by 8 pt.
            func checkSettingsLift() async {
                let scroll = scrollView(in: window)!
                let clip = scroll.contentView.bounds
                let form = ClockRenderProbe.settingsForm
                let layout = DesktopLayout(width: window.frame.width)
                let legacy = scroll.scrollerStyle == .legacy && scroll.hasVerticalScroller
                precondition(abs(form.minX - layout.contentLeading) <= 1 && form.width == layout.content)
                func checkStationary() {
                    precondition(ClockRenderProbe.settingsForm == form && scroll.contentView.bounds == clip)
                    if legacy {
                        precondition(scroll.hasVerticalScroller && scroll.verticalScroller?.isHidden == false)
                    }
                }
                ClockRenderProbe.navigation.send(.lift(0.05))
                await capturePlan("settings-lift-5-\(Int(window.frame.width))", .darkAqua, settle: 180)
                precondition(abs(ClockRenderProbe.travel - 0.05) < 0.001)
                checkStationary()
                ClockRenderProbe.navigation.send(.lift(0))
                await waitFor { !ClockRenderProbe.moving && ClockRenderProbe.travel == 0 }
                checkStationary()
            }
            await checkSettingsLift()
            // Hold each offset through a complete reversal, including the
            // centered switch (223 pt) and stale document from the sweep (255 pt).
            for (delta, name) in [(245, "settings-scroll"), (-22, "settings-scroll-switch"),
                                  (32, "settings-scroll-switch-4")] {
                precondition(scrollBy(CGFloat(delta)), "Settings must scroll below its header")
                await capturePlan("\(name)-light", .aqua)
                let clip = scrollView(in: window)!.contentView
                let start = clip.bounds.origin
                await capturePlan("\(name)-dark", .darkAqua)
                if clip.bounds.origin != start { offsetsStable = false }
                await capturePlan("\(name)-return-light", .aqua)
                if clip.bounds.origin != start { offsetsStable = false }
            }
            let settingsClip = scrollView(in: window)!.contentView
            let settingsOffset = settingsClip.bounds.origin
            click(playerClickPoint())
            await waitFor { expanded.wrappedValue && !ClockRenderProbe.moving && ClockRenderProbe.travel == 1 }
            await capturePlan("settings-timer-expanded", .aqua)
            sendEscape()
            await waitFor { !expanded.wrappedValue && !ClockRenderProbe.moving && ClockRenderProbe.travel == 0 }
            await capturePlan("settings-timer-return", .aqua)
            precondition(settings.wrappedValue && ClockRenderProbe.selectedTab == "Settings")
            precondition(store.plan.session?.id == session.id && settingsClip.bounds.origin == settingsOffset)
            checkAnchor()
            window.setContentSize(NSSize(width: 960, height: 677))
            await capturePlan("settings-wide", .darkAqua)
            await checkSettingsLift()
            window.setContentSize(NSSize(width: 560, height: 480))
            await capturePlan("settings-rail", .darkAqua)
            precondition(ClockRenderProbe.selectedTab == "Settings" && ClockRenderProbe.sidebar?.presentation == .rail)
            checkSidebar()
            await checkSettingsLift()
            window.setContentSize(NSSize(width: 735, height: 628))
            await waitFor { ClockRenderProbe.sidebar?.width == Design.sidebarWidth }
            click(NSPoint(x: Design.sidebarWidth / 2, y: window.frame.height - 66))
            await waitFor { !settings.wrappedValue && ClockRenderProbe.page == .day }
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
            let normalLine = ClockRenderProbe.suggestionTitle.height
            ClockRenderProbe.navigation.send(.suggestions(true, enlarged: true))
            await capturePlan("suggestions-enlarged", .aqua, sheet: true)
            let enlarged = ClockRenderProbe.suggestionTitle
            let moveButton = ClockRenderProbe.suggestionMove
            print("Suggestion title:", normalLine, "→", enlarged, "action:", moveButton)
            precondition(normalLine > 0 && enlarged.height > normalLine * 1.2)
            precondition(moveButton.minX > enlarged.maxX && moveButton.minY < enlarged.maxY)
            precondition(scrollBy(260, in: window.attachedSheet))
            await capturePlan("suggestions-enlarged-scroll", .darkAqua, sheet: true)
            let wrapped = ClockRenderProbe.longSuggestionTitle
            let trailing = ClockRenderProbe.longSuggestionMove
            print("Wrapped suggestion:", wrapped, "calendar:", trailing, "column:", ClockRenderProbe.suggestionMove)
            precondition(wrapped.height > enlarged.height * 1.8 && trailing.minX >= wrapped.maxX)
            precondition(trailing.width >= Design.desktopTarget && trailing.height >= Design.desktopTarget)
            precondition(abs(trailing.midX - ClockRenderProbe.suggestionMove.midX) <= 1)
            precondition(trailing.midY > wrapped.minY && trailing.midY < wrapped.maxY)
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
                if !protectedAtPlay(footer: true) { edgesVerified = false }
                checkAnchor()
            }
            // Center an ordinary play glyph in the clear gap so a blur across
            // the entire footer cannot pass just by displaying a flat row fill.
            let timerScroll = scrollView(in: window)!
            let timerClip = timerScroll.contentView
            let gapY = ClockRenderProbe.playerFooterHeight - 5
            let visibleRows = rows.compactMap { ClockRenderProbe.rowBounds(in: timerScroll, id: $0.id)?.row }
            guard let row = visibleRows.min(by: { abs($0.midY - gapY) < abs($1.midY - gapY) }) else {
                preconditionFailure("No ordinary row to align with the player")
            }
            _ = scrollBy(gapY - row.midY)
            let timerOffset = timerClip.bounds.origin
            precondition(abs(ClockRenderProbe.playerFrame.minY - ClockRenderProbe.playerFooter.minY - 10) <= 1)
            precondition(ClockRenderProbe.playerFooterHeight >= strip.height + 20)
            ClockRenderProbe.transparency.send(.unshaded)
            await capturePlan("scroll-unshaded-light", .aqua)
            await capturePlan("scroll-unshaded-dark", .darkAqua)
            ClockRenderProbe.transparency.send(.transparent)
            await capturePlan("scroll-tinted-light", .aqua)
            await capturePlan("scroll-tinted-dark", .darkAqua)
            if timerClip.bounds.origin != timerOffset { edgesVerified = false }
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
                let end = edgeOffset(scroll, top: false)
                scroll.contentView.scroll(to: end)
                scroll.reflectScrolledClipView(scroll.contentView)
                print("Scroll to end:", end, "last:", last.title)
            }
            await capturePlan("scroll-end-notice", .darkAqua)
            let atEnd = abs(scroll.contentView.bounds.minY - edgeOffset(scroll, top: false).y) <= 1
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
            checkComposer()
            checkAnchor()
            window.setContentSize(NSSize(width: 560, height: 480))
            await capturePlan("draft-live-min", .aqua)
            checkComposer()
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
            if !scrollBy(50) {
                print("Native offset unavailable; using row alignment")
                ClockRenderProbe.scroll.send(rows[0].id)
            }
            await capturePlan("idle-half-green-light", .aqua, settle: 220)
            // Hold the document still while the native material changes appearance.
            let stationary = scrollView(in: window)!.contentView
            let offset = stationary.bounds.origin
            await capturePlan("idle-half-green-dark", .darkAqua)
            let darkOffset = stationary.bounds.origin
            if !protectedAtPlay(footer: false) { edgesVerified = false }
            await capturePlan("idle-half-green-return-light", .aqua)
            print("Stationary appearance offsets:", offset, darkOffset, stationary.bounds.origin)
            if darkOffset != offset || stationary.bounds.origin != offset { edgesVerified = false }
            // Compare the same offset without the canvas overlay.
            ClockRenderProbe.transparency.send(.unshaded)
            await capturePlan("idle-unshaded-dark", .darkAqua)
            await capturePlan("idle-unshaded-light", .aqua)
            ClockRenderProbe.transparency.send(.opaque)
            await capturePlan("idle-opaque-dark", .darkAqua)
            await capturePlan("idle-opaque-light", .aqua)
            if !protectedAtPlay(footer: false) { edgesVerified = false }
            ClockRenderProbe.transparency.send(.transparent)
            if !scrollBy(ClockRenderProbe.headerHeight - 6 - 9) { ClockRenderProbe.scroll.send(rows[2].id) }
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
                let unshaded = samplesByName["idle-unshaded-\(scheme)"]!
                let solid = samplesByName["idle-opaque-\(scheme)"]!
                let settingsEdge = samplesByName["settings-scroll-\(scheme)"]!
                let dark = scheme == "dark"
                let idle = [empty, samplesByName["idle-long-\(scheme)"]!, samplesByName["settings-\(scheme)"]!]
                let clearCanvas = max(solid.header, solid.greenPeak) <= 2 && empty.header <= 2 &&
                    (idle + [solid]).allSatisfy { $0.canvasError <= 1 && $0.sidebarError <= 2 }
                let ratio = Double(live.greenPeak) / Double(max(1, unshaded.greenPeak))
                let timerPlain = samplesByName["scroll-unshaded-\(scheme)"]!
                let timerTint = samplesByName["scroll-tinted-\(scheme)"]!
                let timerSolid = samplesByName[dark ? "scroll-opaque-dark" : "scroll-opaque"]!
                let gapClear = timerTint.gapStep > 40 &&
                    abs(timerTint.gapSignal - timerPlain.gapSignal) < 0.5 &&
                    abs(timerTint.gapSignal - timerSolid.gapSignal) < 0.5
                // Subtract the player's 62% phase fill before checking the
                // 25% canvas layer underneath. Allow for 8-bit rounding.
                let phase = 0.62 * timerSolid.playerSignal
                let expected = phase + 0.75 * (timerPlain.playerSignal - phase)
                let tinted = unshaded.greenPeak > 8 && abs(ratio - 0.50) < 0.12 &&
                    timerPlain.playerSignal > phase + 1 &&
                    abs(timerTint.playerSignal - expected) < 1.25
                let legible = live.headingStep > 70 && timerTint.playerStep < 20 && settingsEdge.settingsStep < 20
                print("Backdrop \(scheme): canvas/opaque=\(clearCanvas) gap sharp=\(gapClear) header=\(ratio) player=\(timerTint.playerSignal) expected=\(expected) legible=\(legible)")
                if !(clearCanvas && gapClear && legible) || (liveMaterials && !tinted) { edgesVerified = false }
                let reference = datesByName["idle-opaque-\(scheme)"]!
                let reversal = dark ? "idle-under-header-return-dark" : "idle-half-green-return-light"
                for name in ["idle-half-green-\(scheme)", "idle-under-header-\(scheme)", reversal] {
                    let sample = samplesByName[name]!
                    let moved = name.hasPrefix("idle-under-header-")
                    let peak = moved ? sample.shiftedPeak : sample.greenPeak
                    let other = moved ? sample.greenPeak : sample.shiftedPeak
                    let x = moved ? sample.shiftedX : sample.peakX
                    let step = moved ? sample.shiftedStep : sample.sharpestStep
                    let play = peak > 4 && (662...690).contains(x) && peak > other + 3 && step < 12
                    let field = moved ? sample.shiftedHeader : sample.header
                    let fields = field < 100 && settingsEdge.header < 100
                    let date = datesByName[name]!.contrast(reference: reference, dark: dark)
                    print("Live \(name): y=\(moved ? 9 : sample.lowerY) peak=\(peak) x=\(x) step=\(step) other=\(other) fields=\(fields) date=\(date)")
                    if (liveMaterials && !play) || !fields || sample.headingStep <= 70 { edgesVerified = false }
                    if date < 4.5 { contrastVerified = false }
                }
            }
            ClockRenderProbe.transparency.send(.opaque)
            let inboxTask = store.plan.tasks.first { $0.day.isEmpty }!
            destination.wrappedValue = .inbox
            await waitFor { ClockRenderProbe.page == .inbox && !ClockRenderProbe.captureFocused }
            let add = headerFrame(ClockRenderProbe.addButton)
            click(NSPoint(x: add.midX, y: window.frame.height - add.midY))
            await waitFor { ClockRenderProbe.captureFocused && ClockRenderProbe.captureLabel == Design.addToInbox }
            await capturePlan("inbox-opaque-light", .aqua)
            await capturePlan("inbox-opaque-dark", .darkAqua)
            ClockRenderProbe.transparency.send(.transparent)
            await capturePlan("inbox-live-dark", .darkAqua)
            await checkInboxEntry()
            await capturePlan("inbox-live-light", .aqua)
            await checkComposerOptions()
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
            var brief = store.plan.tasks.first { $0.title == "Write the project brief" }!
            brief.resumeNote = """
                The draft is in the shared folder. The opening paragraph and the timeline are ready.
                Start with the interview notes from Monday. Pull out two examples of where the handoff went wrong, \
                then compare them with the support team's numbers for last month.

                Check the revised estimate with Maya before sending the brief. Leave the appendix for Friday.
                """
            brief.subtasks = [Subtask(title: "Add two interview quotes to the handoff section")]
            store.save(brief) {}
            await waitFor { store.plan.tasks.contains { $0.id == brief.id && $0.resumeNote == brief.resumeNote && $0.subtasks == brief.subtasks } }
            // The remaining frames use the real views and ticking window clock
            // with pre-aged sessions; no waiting for a 30-minute interval.
            print("Rendering seeded elapsed and interval-break sessions")
            destination.wrappedValue = .day
            store.notice = nil
            ClockRenderProbe.transparency.send(.transparent)
            let now = Int64(Date.now.timeIntervalSince1970 * 1000) + store.plan.offset
            // Freeze the exact hour boundary while resizing across every
            // sidebar and player breakpoint, with Resume in the same circle.
            let rail = DesktopLayout(width: Design.sidebarThreshold - 1)
            window.setContentSize(NSSize(width: rail.sidebar + 2 * rail.gutter + Design.playerWrapWidth, height: 628))
            let hour = Session(id: "fixture-hour", title: title, task: task.id, start: now - 60_000,
                               end: now + 3_600_000, pause: now, resting: false,
                               preparing: false, countdown: true, rest: 0)
            store.displayFixtureSession(hour)
            await capturePlan("hour-520", .darkAqua, settle: 480)
            precondition(store.menuClock.label == "1:00:00" && ClockRenderProbe.player == CGSize(width: Design.playerWrapWidth, height: strip.height))
            ClockRenderProbe.navigation.send(.draft(draft))
            await waitFor { ClockRenderProbe.captureFocused && ClockRenderProbe.draft == draft }
            sendEscape()
            await waitFor { !ClockRenderProbe.composerOpen }
            for width in [560, 583, 584, 631, 632, 699, 700, 735, 740, 746, 747, 899, 900, 1099, 1100, 1200] {
                window.setContentSize(NSSize(width: CGFloat(width), height: 628))
                await capturePlan("hour-window-\(width)", width.isMultiple(of: 2) ? .aqua : .darkAqua)
                let layout = DesktopLayout(width: window.frame.width)
                let buttons = [ClockRenderProbe.pauseFrame, ClockRenderProbe.finishFrame, ClockRenderProbe.moreFrame]
                print("Hour at", width, "player:", ClockRenderProbe.player, "actions:", buttons)
                precondition(ClockRenderProbe.draft == draft && store.menuClock.label == "1:00:00")
                let time = ClockRenderProbe.stripTime
                precondition(ClockRenderProbe.player.width == layout.content && !time.isEmpty)
                precondition(buttons.allSatisfy { !$0.intersects(time) && $0.minX >= layout.contentLeading &&
                    $0.maxX <= layout.contentTrailing })
                precondition(buttons.allSatisfy { $0.height == Design.desktopTarget && $0.width == Design.desktopTarget })
                precondition(buttons[0].maxX <= buttons[1].minX && buttons[1].maxX <= buttons[2].minX)
                precondition(ClockRenderProbe.player.height == strip.height && time.maxX <= buttons[0].minX)
                precondition(abs(time.minX - (layout.contentLeading + Design.groupInset)) <= 1)
                precondition(abs(buttons[2].maxX - (layout.contentTrailing - Design.controlGap)) <= 1)
                checkSidebar()
            }
            let longTask = store.plan.tasks.first { $0.title.hasPrefix("Read a chapter about") }!
            let longHour = Session(id: "fixture-long-hour", title: longTask.title, task: longTask.id,
                                   start: hour.start, end: hour.end, pause: now, resting: false,
                                   preparing: false, countdown: true, rest: 0)
            let resumedHour = Session(id: longHour.id, title: longHour.title, task: longHour.task,
                                      start: longHour.start, end: longHour.end, pause: nil, resting: false,
                                      preparing: false, countdown: true, rest: 0)
            func captureEnlarged(_ width: Int, running: Bool) async {
                let layout = DesktopLayout(width: CGFloat(width))
                let name = (running ? "draft-enlarged-running" : "draft-enlarged-hour") + (width == 700 ? "" : "-\(width)")
                // Resize and font changes can both shift the clip origin. Let
                // the current sidebar and player reflow before aligning the list.
                await waitFor {
                    guard let sidebar = ClockRenderProbe.sidebar else { return false }
                    return sidebar.width == layout.sidebar && sidebar.typeSize == .accessibility2 &&
                        sidebar.presentation == (width == 700 ? .stacked : .inline) &&
                        sidebar.rows.count == 6 && sidebar.labels.count == 6 && sidebar.count == "999+" &&
                        ClockRenderProbe.player.width == layout.content &&
                        ClockRenderProbe.rowPhase == (running ? resumedHour : longHour).desktopRowPhase
                }
                window.contentView?.layoutSubtreeIfNeeded()
                guard let list = scrollView(in: window) else { preconditionFailure("Missing enlarged plan list") }
                let clip = list.contentView
                print("Aligning", name, "from:", clip.bounds.origin, "top:", edgeOffset(list, top: true))
                ClockRenderProbe.scroll.send("top")
                func atTop() -> Bool {
                    abs(clip.bounds.minY - edgeOffset(list, top: true).y) <= 1
                }
                var previousFrames = [CGRect]()
                await waitFor {
                    window.contentView?.layoutSubtreeIfNeeded()
                    if !atTop() {
                        previousFrames.removeAll()
                        clip.scroll(to: edgeOffset(list, top: true))
                        list.reflectScrolledClipView(clip)
                        return false
                    }
                    guard let (row, header, footer) = ClockRenderProbe.rowBounds(in: list, id: longTask.id) else {
                        previousFrames.removeAll()
                        return false
                    }
                    let frames = [row, header, footer]
                    if frames != previousFrames {
                        print("Settling", name, "origin:", clip.bounds.origin, "row, header, footer:", frames)
                        previousFrames = frames
                        return false
                    }
                    return row.maxY <= header.minY && row.minY > footer.maxY
                }
                await capturePlan(name, running ? .darkAqua : .aqua)
                let bounds = ClockRenderProbe.rowBounds(in: list, id: longTask.id)
                print("Captured", name, "origin:", clip.bounds.origin, "top:", edgeOffset(list, top: true),
                      "active row and bars:", bounds as Any)
                guard let (row, header, footer) = bounds else { preconditionFailure("Missing active task or bars") }
                precondition(atTop() && row.height >= Design.desktopTarget)
                precondition(row.maxY <= header.minY && row.minY > footer.maxY, "Clipped active task")
                checkSidebar(size: .accessibility2, badge: "999+", stacked: width == 700)
            }
            for width in [700, 900, 1200] {
                window.setContentSize(NSSize(width: CGFloat(width), height: 660))
                if width == 700 { ClockRenderProbe.navigation.send(.sidebar(count: 1200, size: .accessibility2)) }
                store.displayFixtureSession(longHour)
                await captureEnlarged(width, running: false)
                let layout = DesktopLayout(width: window.frame.width)
                let actions = [ClockRenderProbe.pauseFrame, ClockRenderProbe.finishFrame, ClockRenderProbe.moreFrame]
                let time = ClockRenderProbe.stripTime
                let player = ClockRenderProbe.player
                let phase = ClockRenderProbe.rowPhaseFrame
                let schedule = ClockRenderProbe.scheduleFrame
                print("Enlarged hour:", width, time, player, actions)
                print("Enlarged row:", width, "phase:", standardPhase, "→", phase, "calendar:", schedule)
                precondition(phase.height > standardPhase.height * 1.2)
                precondition(schedule.width >= Design.desktopTarget && schedule.height >= Design.desktopTarget)
                precondition(phase.minX >= schedule.maxX + Design.groupActionGap - 1)
                precondition(ClockRenderProbe.draft == draft && store.menuClock.label == "1:00:00")
                precondition(player.width == layout.content && !time.isEmpty)
                precondition(actions.allSatisfy { $0.height >= Design.desktopTarget && $0.width >= Design.desktopTarget &&
                    $0.minX >= layout.contentLeading && $0.maxX <= layout.contentTrailing && !$0.intersects(time) })
                precondition(actions[0].maxX <= actions[1].minX && actions[1].maxX <= actions[2].minX)
                precondition(time.maxX <= actions[0].minX && actions[0].minY < time.maxY)
                store.displayFixtureSession(resumedHour)
                await captureEnlarged(width, running: true)
                print("Enlarged running:", width, ClockRenderProbe.rowPhaseFrame, ClockRenderProbe.scheduleFrame,
                      ClockRenderProbe.player, ClockRenderProbe.pauseFrame, ClockRenderProbe.finishFrame, ClockRenderProbe.moreFrame)
                precondition(ClockRenderProbe.rowPhase == resumedHour.desktopRowPhase)
                precondition(abs(ClockRenderProbe.scheduleFrame.midX - schedule.midX) <= 1)
                precondition(abs(ClockRenderProbe.rowPhaseFrame.midX - phase.midX) <= 1)
                precondition(ClockRenderProbe.rowPhaseFrame.size == phase.size)
                precondition(ClockRenderProbe.player == player)
                for (before, after) in zip(actions, [ClockRenderProbe.pauseFrame, ClockRenderProbe.finishFrame, ClockRenderProbe.moreFrame]) {
                    precondition(abs(before.midX - after.midX) <= 1 && abs(before.midY - after.midY) <= 1)
                }
            }
            window.setContentSize(NSSize(width: 700, height: 660))
            store.displayFixtureSession(longHour)
            expanded.wrappedValue = true
            await capturePlan("expanded-enlarged-hour", .darkAqua, settle: 460)
            func checkSecondaryActions(_ noteAction: String, stacked: Bool = false) {
                let targets = ClockRenderProbe.secondaryTargets
                let group = ClockRenderProbe.fullActions.insetBy(dx: -1, dy: -1)
                for name in [noteAction, Design.endSession] {
                    guard let target = targets[name], let label = ClockRenderProbe.secondaryLabels[name] else {
                        preconditionFailure("Missing secondary timer action: \(name)")
                    }
                    let left = label.minX - target.minX, right = target.maxX - label.maxX
                    print("Expanded action:", name, "target:", target, "label:", label, "insets:", left, right)
                    precondition(!label.isEmpty && left >= 12 && right >= 12)
                    precondition(target.height >= Design.desktopTarget && group.contains(target))
                    precondition(target.minX >= Design.mobileGutter && target.maxX <= window.frame.width - Design.mobileGutter)
                    precondition(target.insetBy(dx: 0, dy: -1).contains(label))
                }
                let note = targets[noteAction]!, end = targets[Design.endSession]!
                precondition(stacked ? note.maxY < end.minY : note.maxX < end.minX && abs(note.midY - end.midY) <= 1)
            }
            checkSecondaryActions(Design.addResumeNote)
            let full = ClockRenderProbe.fullActions
            print("Enlarged hour:", ClockRenderProbe.fullTitle, "controls:", full)
            precondition(ClockRenderProbe.fullTitle.height > 0 && ClockRenderProbe.fullTitle.maxY < full.minY)
            precondition(full.height >= 2 * Design.desktopTarget && ClockRenderProbe.draft == draft)
            if full.maxY > window.frame.height - 32, scrollBy(1000) {
                await capturePlan("expanded-enlarged-actions", .aqua, settle: 240)
            }
            let noted = Session(id: "fixture-note", title: brief.title, task: brief.id,
                                start: hour.start, end: hour.end, pause: now, resting: false,
                                preparing: false, countdown: true, rest: 0)
            store.displayFixtureSession(noted)
            window.setContentSize(NSSize(width: 560, height: 480))
            await waitFor { ClockRenderProbe.fullNote.height > 0 && !ClockRenderProbe.fullStep.isEmpty }
            _ = scrollBy(-1000)
            await capturePlan("expanded-enlarged-note", .aqua, settle: 420)
            let note = ClockRenderProbe.fullNote
            let pinned = ClockRenderProbe.fullActions
            func checkPinnedViewport(_ actions: CGRect) -> CGFloat {
                guard let scroll = scrollView(in: window) else { preconditionFailure("Missing expanded note scroll view") }
                let edge = window.frame.height - scroll.convert(scroll.bounds, to: nil).minY
                print("Expanded note viewport ends at", edge, "actions start at", actions.minY)
                precondition(edge <= actions.minY - 15 && edge > Design.desktopTarget * 3)
                precondition(actions.maxY <= window.frame.height - 15)
                return edge
            }
            checkSecondaryActions(Design.editResumeNote)
            let secondary = ClockRenderProbe.secondaryTargets
            let edge = checkPinnedViewport(pinned)
            print("Resume note:", note, "step:", ClockRenderProbe.fullStep, "controls:", pinned)
            precondition(note.height > 6 * standardPhase.height && note.minY >= ClockRenderProbe.fullTitle.maxY)
            precondition(pinned.height >= 2 * Design.desktopTarget && pinned.maxY <= window.frame.height)
            precondition(scrollBy(145))
            await capturePlan("expanded-enlarged-note-middle", .aqua, settle: 220)
            let middle = ClockRenderProbe.fullNote
            precondition(middle.minY < note.minY && middle.height == note.height)
            precondition(checkPinnedViewport(pinned) == edge && middle.maxY < edge && ClockRenderProbe.fullStep.maxY < edge)
            precondition(ClockRenderProbe.fullActions == pinned && ClockRenderProbe.secondaryTargets == secondary)
            precondition(scrollBy(1000))
            await capturePlan("expanded-enlarged-note-end", .darkAqua, settle: 280)
            let step = ClockRenderProbe.fullStep
            print("Resume note end:", ClockRenderProbe.fullNote, "step:", step, "controls:", ClockRenderProbe.fullActions)
            precondition(ClockRenderProbe.fullNote.minY < note.minY && ClockRenderProbe.fullNote.maxY <= step.minY)
            precondition(step.height >= Design.desktopTarget && step.minY >= Design.desktopTarget && step.maxY < pinned.minY)
            let detail = ClockRenderProbe.fullDetail
            precondition(checkPinnedViewport(pinned) == edge && detail.minY > step.maxY && detail.maxY <= edge - 12)
            precondition(ClockRenderProbe.fullActions == pinned && ClockRenderProbe.draft == draft)
            precondition(ClockRenderProbe.secondaryTargets == secondary)
            checkSecondaryActions(Design.editResumeNote)
            ClockRenderProbe.navigation.send(.sidebar(count: nil, size: .accessibility5))
            // The taller footer changes the native clip after the SwiftUI
            // controls reflow. Scroll to the new end only after both settle.
            await waitFor {
                let actions = ClockRenderProbe.fullActions
                guard actions.height > pinned.height + Design.desktopTarget,
                      let scroll = scrollView(in: window) else { return false }
                let bottom = window.frame.height - scroll.convert(scroll.bounds, to: nil).minY
                guard bottom <= actions.minY - 15 else { return false }
                let clip = scroll.contentView
                let end = edgeOffset(scroll, top: false)
                if abs(clip.bounds.minY - end.y) > 1 {
                    clip.scroll(to: end)
                    scroll.reflectScrolledClipView(clip)
                    return false
                }
                return ClockRenderProbe.fullDetail.maxY <= bottom - 12
            }
            await capturePlan("expanded-enlarged-note-stacked", .darkAqua, settle: 280)
            checkSecondaryActions(Design.editResumeNote, stacked: true)
            let stackedEdge = checkPinnedViewport(ClockRenderProbe.fullActions)
            precondition(ClockRenderProbe.fullDetail.maxY <= stackedEdge - 12)
            expanded.wrappedValue = false
            ClockRenderProbe.navigation.send(.sidebar(count: nil, size: .large))
            ClockRenderProbe.navigation.send(.draft(""))
            window.setContentSize(NSSize(width: 735, height: 628))
            var elapsed = Session(id: "fixture", title: title, task: task.id, start: now - 720_000,
                                  end: now + 1_080_000, pause: nil, resting: false,
                                  preparing: false, countdown: true, rest: 5)
            elapsed.remainingFocus = 30
            store.displayFixtureSession(elapsed)
            await capturePlan("elapsed", .darkAqua, settle: 480)
            checkAnchor()
            var midpoint = [CGRect]()
            for (fraction, name) in [(0.12, "lift-early"), (0.5, "lift"), (0.82, "lift-higher"), (0.5, "lift-reversed")] {
                ClockRenderProbe.navigation.send(.lift(CGFloat(fraction)))
                await capturePlan(name, .darkAqua, settle: 180)
                let flight = ClockRenderProbe.flight
                print("Player travel \(name):", ClockRenderProbe.travel, flight)
                precondition(flight.count == 6 && abs(ClockRenderProbe.travel - CGFloat(fraction)) < 0.001)
                precondition(flight.allSatisfy { !$0.isEmpty })
                for i in flight.indices {
                    precondition(!flight.dropFirst(i + 1).contains { $0.intersects(flight[i]) })
                }
                if name == "lift" { midpoint = flight }
                if name == "lift-reversed" { precondition(midpoint == flight) }
            }
            store.hideTime = true
            await capturePlan("lift-hidden", .darkAqua, settle: 180)
            precondition(ClockRenderProbe.flight.count == 4)
            ClockRenderProbe.navigation.send(.lift(0))
            store.hideTime = false
            await waitFor { !ClockRenderProbe.moving && ClockRenderProbe.travel == 0 }
            for enlarged in [false, true] {
                let size: DynamicTypeSize = enlarged ? .accessibility2 : .large
                ClockRenderProbe.navigation.send(.sidebar(count: nil, size: size))
                await waitFor { ClockRenderProbe.sidebar?.typeSize == size }
                let prefix = enlarged ? "lift-enlarged" : "lift-regular"
                // A wider destination reaches the complete-label threshold sooner.
                let fading: CGFloat = enlarged ? 0.82 : 0.76
                var forward = [PlayerPart: VerbReveal]()
                for (fraction, stage) in [(CGFloat(0.5), "icons"), (fading, "verbs"), (0.99, "complete"), (fading, "reverse")] {
                    ClockRenderProbe.navigation.send(.lift(fraction))
                    await capturePlan("\(prefix)-\(stage)", .darkAqua, settle: 130)
                    let verbs = ClockRenderProbe.verbs
                    let buttons = ClockRenderProbe.flight.suffix(2)
                    print("Revealing \(prefix) \(stage):", verbs, buttons)
                    precondition(abs(ClockRenderProbe.travel - fraction) < 0.001 && buttons.count == 2 && verbs.count == 2)
                    for (part, button) in zip([PlayerPart.pause, .finish], buttons) {
                        let verb = verbs[part]!
                        precondition(verb.required.isFinite && verb.required > Design.desktopTarget)
                        if verb.opacity > 0 { precondition(button.width >= verb.required && verb.iconTravel == 1) }
                        if stage == "icons" { precondition(verb.opacity == 0) }
                        if stage == "complete" { precondition(verb.opacity == 1) }
                    }
                    if stage == "verbs" {
                        precondition(verbs.values.contains { $0.opacity > 0 && $0.opacity < 1 })
                        forward = verbs
                    }
                    if stage == "reverse" { precondition(verbs == forward) }
                }
                ClockRenderProbe.navigation.send(.lift(0))
                await waitFor { !ClockRenderProbe.moving && ClockRenderProbe.travel == 0 }
            }
            ClockRenderProbe.navigation.send(.sidebar(count: nil, size: .large))
            await waitFor { ClockRenderProbe.sidebar?.typeSize == .large && ClockRenderProbe.player == strip }
            // Exercise the real click, reverse via Escape, then click to
            // resume before reaching the strip. Slow only this display link.
            ClockRenderProbe.slowTravel = true
            let point = playerClickPoint()
            click(point)
            await waitFor { expanded.wrappedValue && ClockRenderProbe.travel >= 0.4 }
            await capturePlan("click-opening", .darkAqua, settle: 20)
            let turn = ClockRenderProbe.travel
            precondition(turn < 1 && ClockRenderProbe.moving)
            sendEscape()
            await waitFor { !expanded.wrappedValue && ClockRenderProbe.travel < turn - 0.1 }
            await capturePlan("click-reversing", .darkAqua, settle: 20)
            precondition(ClockRenderProbe.moving && ClockRenderProbe.travel > 0)
            click(point)
            await waitFor { expanded.wrappedValue && !ClockRenderProbe.moving && ClockRenderProbe.travel == 1 }
            ClockRenderProbe.slowTravel = false
            precondition(store.plan.session?.id == elapsed.id)
            await capturePlan("elapsed-expanded", .darkAqua, settle: 480)
            sendEscape()
            await waitFor { !expanded.wrappedValue && !ClockRenderProbe.moving && ClockRenderProbe.travel == 0 }
            await capturePlan("elapsed-collapsed", .darkAqua, settle: 480)
            checkAnchor()
            let breakStart = Int64(Date.now.timeIntervalSince1970 * 1000) + store.plan.offset + 5_000
            var preparingRest = Session(id: "fixture-rest", title: title, task: task.id, start: breakStart,
                                        end: breakStart + 300_000, pause: nil, resting: true,
                                        preparing: true, countdown: true, rest: 5)
            preparingRest.remainingFocus = 30
            store.hideTime = true
            store.displayFixtureSession(preparingRest)
            await waitFor { expanded.wrappedValue }
            await capturePlan("break-preparing-hidden-expanded", .aqua, settle: 480)
            expanded.wrappedValue = false
            await capturePlan("break-preparing-hidden", .darkAqua, settle: 480)
            precondition(ClockRenderProbe.rowPhase == Session.startingBreak)
            checkSchedule()
            store.hideTime = false
            await capturePlan("break-preparing", .aqua)
            checkSchedule()
            checkAnchor()
            for isBreak in [false, true] {
                var waiting = Session(id: isBreak ? "fixture-rest" : "fixture", title: title, task: task.id,
                                      start: breakStart, end: breakStart + (isBreak ? 300_000 : 1_800_000),
                                      pause: breakStart - 4_000, resting: isBreak, preparing: true,
                                      countdown: true, rest: 5)
                waiting.remainingFocus = 30
                store.displayFixtureSession(waiting)
                let name = (isBreak ? "break" : "focus") + "-preparing-paused"
                let expected = isBreak ? "Paused before break" : "Paused before focus"
                for hidden in [false, true] {
                    store.hideTime = hidden
                    await capturePlan(name + (hidden ? "-hidden" : ""), hidden ? .darkAqua : .aqua, settle: 350)
                    print("Paused preparation:", name, hidden, ClockRenderProbe.stripPhase, ClockRenderProbe.rowPhase)
                    precondition(ClockRenderProbe.stripPhase == expected && ClockRenderProbe.rowPhase == expected)
                    if !hidden {
                        precondition(store.menuClock.label == "00:04")
                        checkAnchor()
                    }
                    checkSchedule()
                }
                expanded.wrappedValue = true
                await capturePlan(name + "-hidden-expanded", .aqua, settle: 460)
                precondition(ClockRenderProbe.fullPhase == expected)
                expanded.wrappedValue = false
                store.hideTime = false
            }
            var breakDigits = CGRect.zero
            var breakReading = CGRect.zero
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
                    let frozen = ClockRenderProbe.stripDigits
                    let reading = ClockRenderProbe.stripReading
                    print("Break clock:", breakDigits, "→", frozen, "live text:", breakReading, "→", reading)
                    precondition(!breakDigits.isEmpty && frozen.size == breakDigits.size)
                    precondition(abs(frozen.minX - breakDigits.minX) <= 1 && abs(frozen.minY - breakDigits.minY) <= 1)
                    precondition(!breakReading.isEmpty && reading.origin == breakReading.origin)
                    precondition(reading.maxX < ClockRenderProbe.pauseFrame.minX)
                    checkAnchor()
                    checkSchedule()
                }
                expanded.wrappedValue = true
                await capturePlan(name + "-expanded", .aqua, settle: 480)
                if paused {
                    let regularHint = ClockRenderProbe.fullBreakHint
                    window.setContentSize(NSSize(width: 560, height: 628))
                    ClockRenderProbe.navigation.send(.sidebar(count: nil, size: .accessibility2))
                    await waitFor { ClockRenderProbe.fullBreakHint.height > regularHint.height * 1.2 }
                    await capturePlan("break-paused-expanded-enlarged", .darkAqua, settle: 280)
                    let hint = ClockRenderProbe.fullBreakHint
                    let clock = ClockRenderProbe.fullDigits
                    let actions = ClockRenderProbe.fullActions
                    print("Enlarged break: hint", hint, "clock", clock, "actions", actions)
                    precondition(ClockRenderProbe.fullPhase == Session.breakPaused && !clock.isEmpty)
                    precondition(ClockRenderProbe.fullTitle.maxY < hint.minY && hint.maxY < clock.minY)
                    precondition(clock.maxY < actions.minY && actions.height >= Design.desktopTarget)
                    let bounds = CGRect(origin: .zero, size: window.frame.size).insetBy(dx: Design.mobileGutter, dy: 0)
                    precondition([hint, clock, actions].allSatisfy { bounds.contains($0) })
                    var running = Session(id: rest.id, title: rest.title, task: rest.task, start: rest.start,
                                          end: rest.end, pause: nil, resting: true, preparing: false, countdown: true, rest: 5)
                    running.remainingFocus = rest.remainingFocus
                    store.displayFixtureSession(running)
                    await waitFor { ClockRenderProbe.fullPhase == Design.onBreak }
                    await capturePlan("break-expanded-enlarged", .aqua, settle: 340)
                    precondition(ClockRenderProbe.fullActions == actions && ClockRenderProbe.fullBreakHint == hint)
                    precondition(abs(ClockRenderProbe.fullDigits.midX - clock.midX) <= 1 &&
                                 abs(ClockRenderProbe.fullDigits.midY - clock.midY) <= 1)
                    ClockRenderProbe.navigation.send(.sidebar(count: nil, size: .large))
                    window.setContentSize(NSSize(width: 735, height: 628))
                }
                expanded.wrappedValue = false
                if !paused {
                    await capturePlan(name, .darkAqua, settle: 480)
                    breakDigits = ClockRenderProbe.stripDigits
                    breakReading = ClockRenderProbe.stripReading
                    checkAnchor()
                    checkSchedule()
                }
            }
            let free = Session(id: "fixture-free", title: "Pomodoro", task: "", start: now - 60_000,
                               end: now + 1_440_000, pause: nil, resting: false,
                               preparing: false, countdown: true, rest: 5)
            store.displayFixtureSession(free)
            precondition(free.immersiveTopic == "Focus")
            await capturePlan("free-focus", .darkAqua, settle: 480)
            checkAnchor()
            store.immersive.present(store, session: free)
            await capturePlan("immersive-free", .darkAqua)
            store.hideTime = true
            await capturePlan("immersive-hidden", .aqua)
            store.displayFixtureSession(hour)
            precondition(!store.immersive.isPresented && store.hideTime)
            store.hideTime = false
            store.immersive.present(store, session: hour)
            await capturePlan("immersive-paused", .darkAqua)
            ClockRenderProbe.immersiveStep.send(2)
            await capturePlan("immersive-paused-moved", .darkAqua, settle: 440)
            precondition(store.menuClock.label == "1:00:00")
            store.displayFixtureSession(nil)
            precondition(!store.immersive.isPresented)
            ClockRenderProbe.transparency.send(.system)
            restoreAppearance()
            // Keep all diagnostic captures if the host cannot render the strips.
            precondition(phasesVerified, "Expected intermediate player colors between the running and paused surfaces")
            precondition(contrastVerified, "Date, Settings or quick capture fell below 4.5:1")
            precondition(offsetsStable, "Settings scroll position changed during appearance switch")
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
                checkSidebar()
                checkToolbarDrag()
                ClockRenderProbe.navigation.send(.sidebar(count: 123, size: .large))
                window.setContentSize(NSSize(width: 700, height: 628))
                await capturePlan("sidebar-narrow", .aqua)
                let regularSidebar = checkSidebar(badge: "123")
                let regular = regularSidebar.labels["Inbox"]!
                NotificationCenter.default.post(name: .newTaskRequest, object: nil)
                await waitFor { ClockRenderProbe.captureFocused && !ClockRenderProbe.capturePrompt.isEmpty }
                func textHeights(_ sidebar: SidebarMeasurement) -> [CGFloat] {
                    [ClockRenderProbe.titleFrame, ClockRenderProbe.dateFrame, ClockRenderProbe.addLabel,
                     ClockRenderProbe.featuredTitle, ClockRenderProbe.featuredCaption,
                     ClockRenderProbe.capturePrompt, sidebar.badge].map(\.height)
                }
                let baseHeights = textHeights(regularSidebar)
                ClockRenderProbe.navigation.send(.sidebar(count: 1200, size: .accessibility1))
                await capturePlan("prompt-enlarged-sidebar", .darkAqua)
                checkComposer()
                let enlargedSidebar = checkSidebar(size: .accessibility1, badge: "999+")
                precondition(enlargedSidebar.labels["Inbox"]!.width > regular.width * 1.15)
                let largeHeights = textHeights(enlargedSidebar)
                print("Heading, date, Add, title, caption, prompt, badge heights:", baseHeights, "→", largeHeights)
                for (base, large) in zip(baseHeights, largeHeights) {
                    precondition(base > 0 && large > base * 1.15)
                }
                let play = ClockRenderProbe.featuredPlay
                precondition(play.minX > ClockRenderProbe.featuredCaption.maxX && play.minY < ClockRenderProbe.featuredTitle.maxY)
                sendEscape()
                await waitFor { !ClockRenderProbe.composerOpen && ClockRenderProbe.addFocused }
                await capturePlan("sidebar-enlarged", .darkAqua)
                await sidebarInteractions()
                ClockRenderProbe.navigation.send(.sidebar(count: 1200, size: .accessibility5))
                await capturePlan("sidebar-reflow", .aqua)
                let reflow = checkSidebar(size: .accessibility5, badge: "999+", stacked: true)
                precondition(reflow.labels["Suggestions"]!.height > regular.height * 1.6)
                window.setContentSize(NSSize(width: 700, height: 480))
                await capturePlan("sidebar-reflow-min", .darkAqua, settle: 220)
                checkSidebar(size: .accessibility5, badge: "999+", stacked: true)
                await enlargedCapturePrompts()
                ClockRenderProbe.navigation.send(.sidebar(count: 123, size: .large))
                // Exercise the longest default duration at the first pane
                // width that includes the split button's text.
                let previousMinutes = store.preferredMinutes
                store.preferredMinutes = 90
                for width in [691, 692] {
                    window.setContentSize(NSSize(width: CGFloat(width), height: 628))
                    await capturePlan("sidebar-duration-\(width)", width == 691 ? .darkAqua : .aqua)
                    checkSidebar()
                    precondition(ClockRenderProbe.addButton.width > Design.desktopTarget)
                }
                window.setContentSize(NSSize(width: Design.sidebarWidth + 40 + 580, height: 660))
                await capturePlan("sidebar-long-duration", .aqua)
                store.preferredMinutes = previousMinutes
                window.setContentSize(NSSize(width: 900, height: 660))
                await capturePlan("sidebar-medium", .darkAqua)
                checkSidebar(badge: "123")
                window.setContentSize(NSSize(width: 1120, height: 660))
                await capturePlan("sidebar-wide", .aqua)
                checkSidebar(badge: "123")
                checkToolbarDrag()
                ClockRenderProbe.navigation.send(.sidebar(count: nil, size: .large))
                window.setFrame(initial, display: true)
            }
            destination.wrappedValue = .upcoming
            let weekHeight = Design.weekdayHeight + Design.controlTarget
            let monthHeight = weekHeight + 5 * Design.controlTarget
            await waitFor { ClockRenderProbe.page == .upcoming && !ClockRenderProbe.dateButton.isEmpty }
            await capturePlan("upcoming-overview", .aqua)
            precondition(ClockRenderProbe.calendarHeight == nil && !upcoming.wrappedValue.choosingDate)
            let pickerButton = headerFrame(ClockRenderProbe.dateButton)
            precondition(min(pickerButton.width, pickerButton.height) >= Design.desktopTarget)
            click(NSPoint(x: pickerButton.midX, y: window.frame.height - pickerButton.midY))
            await waitFor { ClockRenderProbe.calendarHeight == monthHeight }
            precondition(calendar.expanded && calendar.progress == 1 && upcoming.wrappedValue.selected == nil)
            precondition(upcoming.wrappedValue.anchor.day == UpcomingCalendar.tomorrow().day)
            await capturePlan("month", .darkAqua)
            NotificationCenter.default.post(name: .monthRequest, object: nil)
            await waitFor { ClockRenderProbe.calendarHeight == weekHeight }
            precondition(upcoming.wrappedValue.selected == nil && !calendar.expanded && calendar.progress == 0)
            await capturePlan("week", .darkAqua)
            NotificationCenter.default.post(name: .monthRequest, object: nil)
            await waitFor { ClockRenderProbe.calendarHeight == monthHeight }
            precondition(calendar.expanded && calendar.progress == 1)
            calendar.finish(-100, reduced: true)
            await waitFor { ClockRenderProbe.calendarHeight == weekHeight }
            calendar.finish(-100, reduced: true)
            precondition(!calendar.expanded && calendar.progress == 0 && ClockRenderProbe.calendarHeight == weekHeight)
            calendar.finish(100, reduced: true)
            await waitFor { ClockRenderProbe.calendarHeight == monthHeight }
            // Reproduce the stale Today ring even with Keyboard Navigation off.
            ClockRenderProbe.requestSidebarFocus.send(Destination.day.rawValue)
            await waitFor { ClockRenderProbe.sidebarFocus == Destination.day.rawValue }
            click(NSPoint(x: pickerButton.midX, y: window.frame.height - pickerButton.midY))
            await waitForUpcomingFocus()
            sendKey("\r", 36)
            await waitFor { ClockRenderProbe.calendarHeight == monthHeight && ClockRenderProbe.focusedPage == .upcoming }
            sendEscape()
            await waitForUpcomingFocus()
            sendKey("\r", 36)
            await waitFor {
                ClockRenderProbe.calendarHeight == monthHeight && ClockRenderProbe.pickerFrame.height == monthHeight
                    && ClockRenderProbe.focusedPage == .upcoming && ClockRenderProbe.sidebar != nil
            }
            // Click the middle of the second week, independent of the locale's first weekday.
            let grid = ClockRenderProbe.pickerFrame
            let month = Calendar.current.dateInterval(of: .month, for: upcoming.wrappedValue.anchor)!.start
            let first = Calendar.current.dateInterval(of: .weekOfYear, for: month)!.start
            let chosen = Calendar.current.date(byAdding: .day, value: 10, to: first)!
            let cellY = grid.minY + Design.weekdayHeight + 1.5 * Design.controlTarget
            click(NSPoint(x: grid.midX, y: ClockRenderProbe.sidebar!.bottom - cellY))
            await waitForUpcomingFocus(day: chosen.day)
            sendKey("\u{F703}", 124, flags: [.function, .numericPad])
            let nextWeek = Calendar.current.date(byAdding: .weekOfYear, value: 1, to: chosen)!
            await waitFor { upcoming.wrappedValue.anchor.day == nextWeek.day && upcoming.wrappedValue.selected == chosen.day }
            sendEscape()
            await waitForUpcomingFocus()
            NotificationCenter.default.post(name: .monthRequest, object: nil)
            await waitFor { calendar.expanded && ClockRenderProbe.calendarHeight == monthHeight }
            precondition(upcoming.wrappedValue.choosingDate && upcoming.wrappedValue.selected == nil)
            let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date.now)!
            ClockRenderProbe.navigation.send(.choose(yesterday))
            await waitForUpcomingFocus(day: yesterday.day)
            precondition(destination.wrappedValue == .upcoming && upcoming.wrappedValue.captureDay == yesterday.day)
            await capturePlan("upcoming-selected", .aqua)
            ClockRenderProbe.navigation.send(.back)
            await waitForUpcomingFocus()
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
                if switchPrompt {
                    await capturePlan("focus", .aqua)
                    let before = NSApp.presentationOptions
                    let hidden = store.hideTime
                    store.immersive.present(store, session: store.plan.session!)
                    await waitFor { store.immersive.isPresented && NSApp.keyWindow != nil && NSApp.keyWindow !== window }
                    let presentation = NSApp.keyWindow!
                    let clock = ContinuousClock()
                    let entered = clock.now
                    await capturePlan("immersive-center", .aqua)
                    if captureDisplay {
                        let period = Design.immersiveShiftSeconds
                        precondition(store.menuClock.remaining > Double(period + 10))
                        let beforeShift = store.menuClock.remaining
                        let sampledAt = ProcessInfo.processInfo.systemUptime
                        // Leave room for a crossed-tick recapture before the move.
                        try! await clock.sleep(until: entered + .seconds(period - 4))
                        await capturePlan("immersive-before-minute", .aqua)
                        try! await clock.sleep(until: entered + .seconds(period))
                        await capturePlan("immersive-minute", .aqua, settle: 650)
                        precondition(store.plan.session?.id == id && store.immersive.isPresented)
                        let elapsed = ProcessInfo.processInfo.systemUptime - sampledAt
                        precondition(abs(beforeShift - store.menuClock.remaining - elapsed) < 2)
                        // Return to center before exercising the explicit step independently.
                        ClockRenderProbe.immersiveStep.send(0)
                        await capturePlan("immersive-recentered", .darkAqua, settle: 440)
                    }
                    ClockRenderProbe.immersiveStep.send(1)
                    await capturePlan("immersive-moved", .darkAqua, settle: 440)
                    let escape = NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: presentation.windowNumber,
                        context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                        isARepeat: false, keyCode: 53)!
                    NSApp.postEvent(escape, atStart: true)
                    await waitFor { !store.immersive.isPresented && window.isKeyWindow }
                    precondition(NSApp.presentationOptions == before && store.hideTime == hidden)
                    precondition(window.frame == frame && expanded.wrappedValue && store.plan.session?.id == id)
                }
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
            task.minute = 555
            task.moveToInbox()
            precondition(task.repeat == "none" && task.day.isEmpty && task.minute == nil)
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
            precondition(ClockRenderProbe.calendarHeight == nil)
            await capturePlan("upcoming-filled", .aqua)
            let upcoming = store.upcoming()
            precondition(upcoming.open.map(\.id) == [saved.id])
            let choices = upcoming.visible(completedExpanded: false)
            precondition(choices.count == 7 && Set(choices.map(\.id)).count == 7)
            precondition(choices[0].projectedDay == nil && choices[1].projectedDay == nextDay)
            precondition(choices.dropFirst().allSatisfy { $0.task.id == saved.id && $0.projectedDay != nil })
            await checkGroupReturn(choices[2].projectedDay!, task: saved.id)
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
                precondition(details.hasPrefix(Session.startingFocus + " · " + Design.durationText(next.minutes)))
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
