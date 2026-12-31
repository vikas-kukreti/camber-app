import AVFoundation
import Foundation
import Network
import SwiftUI
import UserNotifications

#if os(iOS)
    import ActivityKit
#elseif os(macOS)
    import AppKit
    import Combine
#endif

@_silgen_name("day_call") private func dayCall(_ json: UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>
@_silgen_name("day_free") private func dayFree(_ ptr: UnsafeMutablePointer<CChar>)

struct Subtask: Codable, Identifiable, Equatable {
    // Keep focus on the same draft row when another row is removed. Only the
    // ordered title/check pairs belong to the saved task.
    let id = UUID()
    var title = ""
    var done = false
    private enum CodingKeys: String, CodingKey { case title, done }
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.title == rhs.title && lhs.done == rhs.done
    }
    var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    var nameTooLong: Bool { trimmedTitle.utf8.count > Item.titleLimit }
}

struct Item: Codable, Identifiable, Equatable {
    static let titleLimit = 1024
    static let notesLimit = 16_384
    static let subtaskLimit = 64
    static let shortenNotes = "Shorten the notes to 16 KB or less."
    static let shortenSubtask = "Shorten the subtask name to 1 KB or less."
    static let subtaskCountHint = "Use up to \(subtaskLimit) subtasks."
    var id = ""
    var title = ""
    var notes = ""
    var resumeNote = ""
    var subtasks = [Subtask]()
    var day = ""
    var minute: Int?
    var minutes = 0
    var `repeat` = "none"
    var done = false
    var version = ""
    var anchor: Int?
    var series: String?
    var archived: Bool { id.hasPrefix("history:") }
    var nameTooLong: Bool { title.trimmingCharacters(in: .whitespacesAndNewlines).utf8.count > Self.titleLimit }
    var notesTooLong: Bool { notes.trimmingCharacters(in: .whitespacesAndNewlines).utf8.count > Self.notesLimit }
    var contentError: String? {
        if notesTooLong { return Self.shortenNotes }
        if resumeNote.trimmingCharacters(in: .whitespacesAndNewlines).utf8.count > Self.notesLimit {
            return "Shorten the resume note to 16 KB or less."
        }
        if subtasks.count > Self.subtaskLimit { return Self.subtaskCountHint }
        if subtasks.contains(where: \.nameTooLong) { return Self.shortenSubtask }
        return nil
    }
    var cleaned: Item {
        var result = self
        result.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        result.resumeNote = resumeNote.trimmingCharacters(in: .whitespacesAndNewlines)
        result.subtasks = subtasks.compactMap { row in
            var subtask = row
            subtask.title = row.trimmedTitle
            return subtask.title.isEmpty ? nil : subtask
        }
        return result
    }

    func matches(_ term: String) -> Bool {
        title.localizedCaseInsensitiveContains(term) || notes.localizedCaseInsensitiveContains(term)
            || resumeNote.localizedCaseInsensitiveContains(term)
            || subtasks.contains { $0.title.localizedCaseInsensitiveContains(term) }
    }

    var contentSummary: String {
        var parts = [String]()
        if !subtasks.isEmpty {
            let done = subtasks.filter(\.done).count
            parts.append("\(done)/\(subtasks.count) " + (subtasks.count == 1 ? "subtask" : "subtasks"))
        }
        if !notes.isEmpty || !resumeNote.isEmpty { parts.append("Notes") }
        return parts.joined(separator: "  ·  ")
    }
    var dateLabel: String {
        guard let date = Date.localDay.date(from: day) else { return Design.inbox }
        return Calendar.current.isDateInToday(date) ? "Today" : date.formatted(date: .abbreviated, time: .omitted)
    }

    var timeRange: String? {
        guard let minute else { return nil }
        func clock(_ m: Int) -> String { String(format: "%02d:%02d", m / 60 % 24, m % 60) }
        guard minutes > 0 else { return clock(minute) }
        let end = minute + minutes
        return "\(clock(minute))–\(clock(end))" + (end >= 1440 ? " " + Design.nextDay : "")
    }

    var details: String { details(duration: nil) }
    func details(duration: String?) -> String {
        var parts = [String]()
        if let timeRange { parts.append(timeRange) }
        if let duration { parts.append(duration) }
        else if minutes > 0 { parts.append("\(minutes) min") }
        if self.repeat != "none" { parts.append(self.repeat.capitalized) }
        let summary = contentSummary
        if !summary.isEmpty { parts.append(summary) }
        return parts.joined(separator: "  ·  ")
    }
}

extension Item {
    // Older plans may omit content. Keep both properties nonoptional so
    // synthesized encoding also sends explicit clears for edits and copies.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        title = try values.decode(String.self, forKey: .title)
        notes = try values.decodeIfPresent(String.self, forKey: .notes) ?? ""
        resumeNote = try values.decodeIfPresent(String.self, forKey: .resumeNote) ?? ""
        subtasks = try values.decodeIfPresent([Subtask].self, forKey: .subtasks) ?? []
        day = try values.decode(String.self, forKey: .day)
        minute = try values.decodeIfPresent(Int.self, forKey: .minute)
        minutes = try values.decode(Int.self, forKey: .minutes)
        self.repeat = try values.decode(String.self, forKey: .repeat)
        done = try values.decode(Bool.self, forKey: .done)
        version = try values.decode(String.self, forKey: .version)
        anchor = try values.decodeIfPresent(Int.self, forKey: .anchor)
        series = try values.decodeIfPresent(String.self, forKey: .series)
    }
}

// Older snapshots predate the opt-in focus settings.
protocol FocusDefault: Decodable { init() }
extension Bool: FocusDefault {}
extension Int: FocusDefault {}

@propertyWrapper
struct FocusValue<Value: FocusDefault>: Decodable {
    var wrappedValue = Value()
    init() {}
    init(from decoder: Decoder) throws { wrappedValue = try Value(from: decoder) }
}

extension KeyedDecodingContainer {
    func decode<T: FocusDefault>(_ type: FocusValue<T>.Type, forKey key: Key) throws -> FocusValue<T> {
        try decodeIfPresent(type, forKey: key) ?? FocusValue()
    }
}

struct Session: Decodable, Identifiable {
    let id, title, task: String
    let start, end: Int64
    let pause: Int64?
    let resting, preparing, countdown: Bool
    let rest: Int
    @FocusValue var remainingFocus: Int
    @FocusValue var keepOpen: Bool
    @FocusValue var countUp: Bool
    // The engine uses <root>:<minutes> for continuations and appends
    // "-rest" to each break. Keep one Live Activity across those phases.
    var rootID: String {
        let root = id.prefix { $0 != ":" }
        return String(root.hasSuffix("-rest") ? root.dropLast(5) : root)
    }
    var intermediateBreak: Bool { resting && remainingFocus > 0 }
    func isActive(_ item: Item) -> Bool {
        !item.done && item.id == task && (!resting || intermediateBreak)
    }
    var leadIn: TimeInterval { countdown ? 5 : 0 }
    var style: TimerStyle { TimerStyle(paused: pause != nil, resting: resting) }
    var phase: String {
        if preparing && pause == nil { return resting ? Design.breakIn : Design.focusIn }
        return style.phase
    }
    // Count-up has no end. Its origin is shifted by the engine on resume.
    var clockEnd: Int64 { preparing || countUp ? start : end }
    var displayTitle: String { resting ? Design.breakTitle : title }
    var stopLabel: String {
        resting ? Design.skipBreak : task.isEmpty ? Design.endSession : "End session, keep task open"
    }
    func breakCaption(hideTime: Bool, next: String?) -> String? {
        // Hidden time has a separate phase label. Keep the caption safe
        // for both the visible strip and its VoiceOver description.
        if hideTime { return next.map { "\(Design.nextUp) · \($0)" } }
        return intermediateBreak ? "\(Design.onBreak) · Next: \(min(30, remainingFocus)) min focus" : Design.onBreak
    }
    var frozen: Int? { pause.map { seconds(clockValue(Double(clockEnd - $0) / 1000)) } }
    func clockValue(_ interval: TimeInterval) -> TimeInterval { max(0, countUp ? -interval : interval) }
    func seconds(_ value: TimeInterval) -> Int { Int(countUp ? floor(value) : ceil(value)) }
    func timeDescription(_ seconds: Int) -> String {
        countUp ? TimerStyle.elapsedDescription(seconds) : TimerStyle.remainingDescription(seconds)
    }
}

#if os(macOS)
    final class MenuClock: ObservableObject {
        final class WindowFace: ObservableObject {
            private(set) var date = Date.now
            @Published fileprivate(set) var remaining: TimeInterval = 0 {
                willSet { date = .now }
            }
        }

        // One tick drives the status item, window digits and dial. Independent
        // timelines can disagree for most of a second after a window transition.
        let window = WindowFace()
        @Published private(set) var remaining: TimeInterval = 0
        private var countUp = false
        var label: String { TimerStyle.clockText(Int(countUp ? floor(remaining) : ceil(remaining))) }
        private var timer: Timer?
        private var windowVisible = true

        func setWindowVisible(_ visible: Bool) {
            guard windowVisible != visible else { return }
            windowVisible = visible
            if visible { window.remaining = remaining }
        }

        func update(_ plan: Plan) {
            timer?.invalidate()
            timer = nil
            guard let session = plan.session else { return }
            countUp = session.countUp
            // Session changes (including pause and resume) update both immediately.
            defer { window.remaining = remaining }
            if let pause = session.pause {
                remaining = session.clockValue(Double(session.clockEnd - pause) / 1000)
                return
            }
            let end = plan.clockEnd(session)
            remaining = session.clockValue(end.timeIntervalSinceNow)
            guard countUp || remaining > 0 else { return }
            let next = end.addingTimeInterval(countUp ? floor(remaining) + 1 : 1 - ceil(remaining))
            let timer = Timer(fire: next, interval: 1, repeats: true) { [weak self] timer in
                let left = session.clockValue(end.timeIntervalSinceNow)
                guard let self else { timer.invalidate(); return }
                self.remaining = left
                if left == 0 && !session.countUp { timer.invalidate() }
                guard self.windowVisible else { return }
                // Let MenuBarExtra process the tick before SwiftUI lays out the window.
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.windowVisible, self.timer === timer else { return }
                    self.window.remaining = self.remaining
                }
            }
            timer.tolerance = 0.1
            self.timer = timer
            RunLoop.main.add(timer, forMode: .common)
        }

        deinit { timer?.invalidate() }
    }
#endif

struct Plan: Decodable {
    var tasks = [Item]()
    var repeatUndo: [String: String]?
    var session: Session?
    var serial: Int64 = 0
    var offset: Int64 = 0
    var url = ""
    var status = "On device"
    var syncDetail = ""
    @FocusValue var syncVerified: Bool
    var issue = ""
    var syncNeedsAttention: Bool { status == "Offline" || status == "Check token" || !issue.isEmpty }
    var syncLabel: String { status == "Live" && !issue.isEmpty ? "Review changes" : status }
    var rest = 5
    @FocusValue var keepOpen: Bool
    @FocusValue var intervals: Bool
    @FocusValue var goal: Int
    var continueTask: String?
    var sounds = true
    var reminder = 540
    var anytime = [String: Int]()
    var breakPrompt: String?
    func end(_ session: Session) -> Date { Date(timeIntervalSince1970: Double(session.end - offset) / 1000) }
    func clockEnd(_ session: Session) -> Date { Date(timeIntervalSince1970: Double(session.clockEnd - offset) / 1000) }
}

extension Plan {
    // Keep Today ahead of earlier dates. Within a day, the engine puts
    // timed commitments first and sorts them by start time.
    func upcomingOpenTasks(today: String = Date.now.day) -> [Item] {
        tasks.filter { !$0.done && $0.day == today }
            + tasks.filter { !$0.done && !$0.day.isEmpty && $0.day < today }
    }

    func nextChoices(today: String, suggested: String? = nil) -> [Item] {
        var upcoming = upcomingOpenTasks(today: today)
        if let suggested, let index = upcoming.firstIndex(where: { $0.day == today && $0.id == suggested }) {
            let task = upcoming.remove(at: index)
            upcoming.insert(task, at: 0)
        }
        guard let continueTask, let task = tasks.first(where: { $0.id == continueTask && !$0.done })
        else { return upcoming }
        return [task] + upcoming.filter { $0.id != continueTask }
    }

    func afterBreak(_ session: Session, today: String = Date.now.day,
                    suggested: @autoclosure () -> String? = nil) -> String? {
        guard session.resting else { return nil }
        if session.intermediateBreak { return session.title }
        if session.keepOpen, let task = tasks.first(where: { $0.id == session.task && !$0.done }) {
            return task.title
        }
        return nextChoices(today: today, suggested: suggested()).first?.title
    }

    func anytimeSuggestion(today: String) -> Item? {
        func partiallyChecked(_ task: Item) -> Bool {
            task.subtasks.contains(where: \.done) && task.subtasks.contains { !$0.done }
        }
        return tasks.lazy.filter {
            $0.day == today && $0.minute == nil && !$0.done && $0.id != session?.task
        }.min { lhs, rhs in
            let left = partiallyChecked(lhs), right = partiallyChecked(rhs)
            return left != right ? left : lhs.minutes < rhs.minutes
        }
    }

    func focusPreview(_ minutes: Int, skipBreaks: Bool = false) -> String {
        let focus = "\(minutes) min focus"
        guard rest > 0 && !skipBreaks else { return focus + " · No break" }
        let breaks = intervals ? (minutes + 29) / 30 : 1
        return focus + (breaks > 1 ? " + \(breaks) × \(rest) min breaks" : " + \(rest) min break")
    }
}

struct DayLog: Decodable {
    struct Entry: Decodable {
        let task: String
        let title: String
        let ms: Int64
        let displayMs: Int64
        let running: Bool
    }
    var completed = [Item]()
    var entries = [Entry]()
    var total: Int64 = 0
    var asOf: Int64 = 0
    var until: Int64 = 0
}

extension Date {
    static let localDay: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    var day: String { Date.localDay.string(from: self) }
}

final class Store: ObservableObject {
    @MainActor lazy var immersive = ImmersiveMode()
    private let reminders = AnytimeReminders()
    private var cue: AVAudioPlayer?
    private var cuePlayers: [String: AVAudioPlayer] = [:]
    #if os(macOS)
        let menuClock = MenuClock()
        private var wakeObserver: AnyCancellable?
        private var lastRecheck: Date?
        @MainActor private lazy var timerPopup = TimerPopup()
        @MainActor lazy var quickPanel = QuickPanel()
    #endif
    @Published private(set) var plan = Plan()
    #if FOCUS_SMOKE_TEST || (os(iOS) && IMMERSIVE_FIXTURE)
    // Render pre-aged snapshots after all engine interactions. Never send the
    // synthetic session to the engine, notifications, or persistent storage.
    @MainActor func displayFixtureSession(_ session: Session?) {
        immersive.reconcile(session)
        plan.session = session
        breakPreview = session?.resting == true ? session?.title : nil
        #if os(macOS)
        menuClock.update(plan)
        #endif
    }
    #endif
    @Published private(set) var openError = ""
    @Published var error = ""
    @Published var anytimeOpened: UUID?
    @Published var choosingDuration = false
    @Published var timerSheet: TimerSheet?
    @Published var hideTime = UserDefaults.standard.bool(forKey: "hideTime") {
        didSet {
            #if !IMMERSIVE_FIXTURE
            UserDefaults.standard.set(hideTime, forKey: "hideTime")
            #if os(iOS)
                updateActivity()
            #endif
            #endif
        }
    }
    @Published var preferredMinutes = (UserDefaults.standard.object(forKey: "preferredMinutes") as? Int) ?? Design.defaultMinutes {
        didSet { UserDefaults.standard.set(preferredMinutes, forKey: "preferredMinutes") }
    }
    var timerLabel: String { preferredMinutes == 0 ? "Count up" : Design.durationText(preferredMinutes) }
    func startLength(_ task: Item?) -> Int {
        guard preferredMinutes != 0, let task, task.minutes > 0 else { return preferredMinutes }
        return task.minutes
    }
    private(set) var promptAfterFocus = false
    private(set) var breakPreview: String?
    struct Notice: Identifiable {
        let id = UUID()
        let message: String
        var undo: Item?
        var destination: String?
        var completed = false
    }
    @Published var notice: Notice?
    var fixtureUndoDelay = false
    var fixtureUndoReject = false
    #if os(iOS)
    // Presentation only. The engine still owns completion and task versions.
    @Published private(set) var undoingCompletion: [String: String] = [:]
    #endif
    private let commands = DispatchQueue(label: "plan.actions", qos: .userInitiated)
    private var wasBackgrounded = false
    private var pathMonitor: NWPathMonitor?
    private var hasInitialPath = false

    init() {
        openPlan()
        #if os(macOS)
            // The menu bar can outlive the window, including through sleep.
            wakeObserver = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.recheckSync() }
        #endif
        #if FOCUS_SHORTCUT_TEST
            preferredMinutes = ProcessInfo.processInfo.arguments.contains("-countUp") ? 0 : 45
        #elseif !FOCUS_SMOKE_TEST && !IMMERSIVE_FIXTURE
            let center = UNUserNotificationCenter.current()
            reminders.openToday = { [weak self] in self?.anytimeOpened = UUID() }
            center.delegate = reminders
            center.requestAuthorization(options: [.alert, .sound]) { [weak self] granted, _ in
                if granted { DispatchQueue.main.async { self?.refreshReminders() } }
            }
        #endif
    }

    func syncPhaseChanged(_ phase: ScenePhase) {
        if phase == .background { wasBackgrounded = true }
        // Returning via .inactive is normal. Ignore ordinary focus changes.
        guard phase == .active, wasBackgrounded else { return }
        wasBackgrounded = false
        recheckSync()
    }

    private func watchConnection(_ paired: Bool) {
        pathMonitor?.cancel()
        pathMonitor = nil
        hasInitialPath = false
        guard paired else { return }
        let monitor = NWPathMonitor()
        pathMonitor = monitor
        monitor.pathUpdateHandler = { [weak self, weak monitor] _ in
            guard let self, let monitor, self.pathMonitor === monitor else { return }
            // Opening the plan already verifies the first path. A subsequent
            // Wi-Fi or cellular change can leave a held relay request stale.
            if self.hasInitialPath { self.send("recheckSync") }
            self.hasInitialPath = true
        }
        monitor.start(queue: .main)
    }

    private func recheckSync() {
        guard !plan.url.isEmpty else { return }
        #if os(macOS)
            // Wake and activation can arrive together, in either order.
            if let lastRecheck, abs(lastRecheck.timeIntervalSinceNow) < 2 { return }
            lastRecheck = .now
        #endif
        send("recheckSync")
    }

    func retryOpen() {
        guard !openError.isEmpty else { return }
        openError = ""
        openPlan()
    }

    private func openPlan() {
        let fm = FileManager.default
        do {
            #if FOCUS_SMOKE_TEST
                let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TEST_PLAN"]!)
            #elseif FOCUS_SHORTCUT_TEST
                let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            #else
                let directory = try fm.url(
                    for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
                )
                .appendingPathComponent("app.focuscore.planner")
            #endif
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            Thread.detachNewThread { [weak self] in
                var next: [String: Any] = [
                    "op": "open", "path": directory.appendingPathComponent("plan.json").path,
                ]
                while self != nil {
                    let result = autoreleasepool { Store.call(next) }
                    DispatchQueue.main.async { [weak self] in self?.accept(result) }
                    guard case .success(let view) = result else { break }
                    next = ["op": "wait", "serial": view.serial]
                }
            }
        } catch { openError = error.localizedDescription }
    }

    private static func decode<T: Decodable>(_ bytes: Data) throws -> T {
        let ptr = String(decoding: bytes, as: UTF8.self).withCString { dayCall($0) }
        defer { dayFree(ptr) }
        let data = Data(String(cString: ptr).utf8)
        if let message = (try? JSONSerialization.jsonObject(with: data) as? [String: String])?["error"] {
            throw NSError(domain: "Plan", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private static func call(_ input: [String: Any]) -> Result<Plan, Error> {
        Result { try decode(JSONSerialization.data(withJSONObject: input)) }
    }

    static func parseCapture(_ title: String, day: String, today: String = Date.now.day) -> Item {
        struct Capture: Decodable {
            let title, day: String
            let minute: Int?
            let minutes: Int
            let `repeat`: String
        }
        let fields = ["op": "parseCapture", "title": title, "day": day, "today": today]
        guard !title.isEmpty, let result: Capture = try? decode(JSONEncoder().encode(fields))
        else { return Item(title: title, day: day) }
        return Item(title: result.title, day: result.day, minute: result.minute,
                    minutes: result.minutes, repeat: result.repeat)
    }

    struct Suggestion: Decodable, Equatable {
        let task: String
        let minutes: Int
        let reason: String
    }
    // The recommendation uses the local minute and the last two weeks of
    // focus history. Share one lookup across Today, Suggestions and the menu.
    private var lastSuggestion: (serial: Int64, from: Date, minute: Int, result: Suggestion?)?
    func suggestFocus(now: Date = .now) -> Suggestion? {
        guard plan.serial > 0, plan.session == nil || plan.session?.resting == true else { return nil }
        let calendar = Calendar.current
        let from = calendar.startOfDay(for: now)
        let minute = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        if let cached = lastSuggestion, cached.serial == plan.serial, cached.from == from, cached.minute == minute {
            return cached.result
        }
        let fields: [String: Any] = ["op": "suggestFocus", "today": now.day, "minute": minute,
                                     "from": Int64(from.timeIntervalSince1970 * 1000)]
        let result: Suggestion? = try? Store.decode(JSONSerialization.data(withJSONObject: fields))
        let valid = result.flatMap { !$0.task.isEmpty && (5...60).contains($0.minutes) ? $0 : nil }
        lastSuggestion = (plan.serial, from, minute, valid)
        return valid
    }

    func refreshSuggestion() {
        guard plan.session == nil else { return }
        let previous = lastSuggestion?.result
        if suggestFocus() != previous { objectWillChange.send() }
    }

    struct Occurrences: Decodable {
        var ids = Set<String>()
        var busy = Set<String>()
    }

    // A SwiftUI render can run for every keystroke. Only query the ledger when
    // the plan or the local day changes; WorkedTime advances its own live row.
    private var logs = [DateInterval: DayLog]()
    func dayLog(_ date: Date) -> DayLog {
        guard plan.serial > 0, let interval = Calendar.current.dateInterval(of: .day, for: date)
        else { return DayLog() }
        if let cached = logs[interval] { return cached }
        let request: [String: Any] = [
            "op": "dayLog", "day": date.day,
            "from": Int64(interval.start.timeIntervalSince1970 * 1000),
            "to": Int64(interval.end.timeIntervalSince1970 * 1000)
        ]
        guard let log: DayLog = try? Store.decode(JSONSerialization.data(withJSONObject: request)) else {
            return DayLog()
        }
        if logs.count >= 14 { logs.removeAll(keepingCapacity: true) }
        logs[interval] = log
        return log
    }

    // The calendar and Upcoming share the same pure engine query. Only send
    // recurrence fields; timer, title and note updates don't change its answer.
    private struct Rule: Encodable, Equatable {
        let id, day, `repeat`: String
        let anchor: Int?
    }
    private var ruleSerial: Int64?
    private var rules = [Rule]()
    private var calendarDays = [String: Occurrences]()
    func occurrences(on day: String) -> Occurrences {
        struct Query: Encodable {
            let op = "occurrences"
            let day: String
            let tasks: [Rule]
        }
        if ruleSerial != plan.serial {
            let next = plan.tasks.compactMap { item -> Rule? in
                guard !item.done, item.repeat != "none" else { return nil }
                return Rule(id: item.id, day: item.day, repeat: item.repeat, anchor: item.anchor)
            }
            if next != rules {
                rules = next
                calendarDays.removeAll(keepingCapacity: true)
            }
            ruleSerial = plan.serial
        }
        guard !rules.isEmpty else { return Occurrences() }
        if let cached = calendarDays[day] { return cached }
        let query = Query(day: day, tasks: rules)
        let result: Occurrences = (try? Store.decode(JSONEncoder().encode(query))) ?? Occurrences()
        if calendarDays.count >= 21 { calendarDays.removeAll(keepingCapacity: true) }
        calendarDays[day] = result
        return result
    }

    // All phone tabs stay mounted during a swipe. Group once per plan change,
    // including when a task enters or leaves the pinned timer.
    private var lastUpcoming: (serial: Int64, day: String, sections: AgendaSections)?
    func upcoming(now: Date = .now) -> AgendaSections {
        let today = now.day
        if let cached = lastUpcoming, cached.serial == plan.serial, cached.day == today {
            return cached.sections
        }
        var repeats = [String: Set<String>]()
        if plan.tasks.contains(where: { !$0.done && $0.repeat != "none" }) {
            let calendar = Calendar.current
            for offset in 1...7 {
                guard let day = calendar.date(byAdding: .day, value: offset, to: now)?.day else { continue }
                let ids = occurrences(on: day).ids
                if !ids.isEmpty { repeats[day] = ids }
            }
        }
        let sections = AgendaSections(plan, destination: .upcoming, day: today, today: today, futureRepeats: repeats)
        lastUpcoming = (plan.serial, today, sections)
        return sections
    }

    // The keyboard, More menu and both player layouts share one command
    // gate. A replacement session gets its own slot immediately.
    private var pendingControls = Set<String>()
    private var starting = false

    func current(_ session: Session, task: Item? = nil) -> Bool {
        guard let live = plan.session, live.id == session.id, live.task == session.task,
              live.resting == session.resting else { return false }
        guard let task else { return true }
        return live.isActive(task) && plan.tasks.contains { $0.id == task.id && $0.version == task.version && !$0.done }
    }

    func togglePause(_ session: Session) {
        guard current(session), plan.session?.pause == session.pause else { return }
        send(session.pause == nil ? "pause" : "resume", ["target": session.id])
    }

    func send(_ op: String, _ fields: [String: Any] = [:], success: (() -> Void)? = nil) {
        send(op, fields, success: success, failure: { self.error = $0 })
    }

    func send(_ op: String, _ fields: [String: Any], success: (() -> Void)?,
              failure: @escaping (String) -> Void) {
        command(op, fields, failure: failure) { _ in success?() }
    }

    // The wait thread can publish a newer edit before this command's callback.
    // Undo must use the command's own result, never that later task version.
    private func command(_ op: String, _ fields: [String: Any], failure: @escaping (String) -> Void,
                         success: @escaping (Plan) -> Void) {
        var pending: String?
        if let target = fields["target"] as? String,
           ["pause", "resume", "stop", "step", "finish", "done", "moveToday", "undoRepeat"].contains(op) {
            let row = op == "done" || op == "moveToday" || op == "undoRepeat"
            let key = (row ? "row:" : "timer:") + target
            guard row || plan.session?.id == target else { return }
            guard pendingControls.insert(key).inserted else { return }
            pending = key
        }
        let pendingKey = pending
        let payload = fields.merging(["op": op, "today": Date.now.day]) { _, new in new }
        let delayed = fixtureUndoDelay && op == "done"
        let rejected = fixtureUndoReject && delayed
        if delayed { fixtureUndoDelay = false; fixtureUndoReject = false }
        commands.async {
            if delayed { Thread.sleep(forTimeInterval: 0.45) }
            let result: Result<Plan, Error> = rejected
                ? .failure(NSError(domain: "Plan", code: 1, userInfo: [NSLocalizedDescriptionKey: "Test: Undo failed"]))
                : Store.call(payload)
            DispatchQueue.main.async {
                if let pendingKey { self.pendingControls.remove(pendingKey) }
                switch result {
                case .failure(let error): failure(error.localizedDescription)
                case .success(let response):
                    self.accept(result)
                    success(response)
                }
            }
        }
    }
    func show(_ value: Notice) {
        if let task = value.undo, !plan.tasks.contains(where: { $0.id == task.id && $0.version == task.version }) {
            return
        }
        notice = value
        #if os(iOS) && targetEnvironment(simulator) && FOCUS_SHORTCUT_TEST
        // Keep the real banner in place across the clearance test's two
        // accessibility snapshots, even on a slow simulator.
        if value.message == "Time saved", ProcessInfo.processInfo.arguments.contains("-holdTimeSaved") { return }
        if value.completed, ProcessInfo.processInfo.arguments.contains("-holdCompletion") { return }
        #endif
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            if self?.notice?.id == value.id { self?.notice = nil }
        }
    }

    func undoNotice(_ value: Notice, returnedToInbox: @escaping () -> Void = {}) {
        guard notice?.id == value.id, let task = value.undo else { return }
        #if os(iOS)
        if value.completed, task.done, task.repeat == "none", task.day == Date.now.day {
            // Reverse Today on the tap, before the command queue or the plan
            // observer responds. A rejected command must retire the preview too.
            guard !pendingControls.contains("row:" + task.id) else { return }
            undoingCompletion[task.id] = task.version
            notice = nil
            send("done", ["target": task.id, "version": task.version], success: {
                self.undoingCompletion[task.id] = nil
            }, failure: { message in
                self.undoingCompletion[task.id] = nil
                self.error = message
            })
            return
        }
        #endif
        notice = nil
        if value.completed {
            act(task.repeat == "none" ? "done" : "undoRepeat", task)
        } else if task.day.isEmpty {
            save(task, done: returnedToInbox)
        } else {
            // Restoring a February occurrence must retain its original
            // month-end anchor. Ordinary date edits start a new schedule.
            saveWithResponse(task, restoreAnchor: true, failure: nil) { _ in }
        }
    }

    func destination(_ day: String, recurring: Bool = false, undo: Item? = nil) {
        let date = Date.localDay.date(from: day)
        let label = date?.formatted(.dateTime.weekday().month().day()) ?? "Inbox"
        show(Notice(message: (recurring ? "Next: " : "Saved to ") + label, undo: undo, destination: day, completed: recurring))
    }

    func startConfigured(_ task: Item?, minutes: Int, skipBreaks: Bool, replacing previous: String? = nil,
                         success: @escaping () -> Void, failure: @escaping (String) -> Void) {
        var fields: [String: Any] = minutes == 0 ? ["countUp": true] : ["minutes": minutes, "skipBreaks": skipBreaks]
        if let task {
            fields["target"] = task.id
            fields["version"] = task.version
            // An ordinary start can rely on the engine's fallback and stays
            // compatible with relays that predate custom durations.
            if minutes == (task.minutes > 0 ? task.minutes : Design.defaultMinutes) {
                fields.removeValue(forKey: "minutes")
            }
        }
        if let previous { fields["previous"] = previous }
        let op = previous != nil ? "switch" : task == nil ? "free" : "start"
        guard !starting, previous == plan.session?.id else {
            failure("The active timer changed. Check the current session and try again.")
            return
        }
        starting = true
        send(op, fields, success: {
            self.starting = false
            success()
        }, failure: { message in
            self.starting = false
            failure(message)
        })
    }

    func start(_ task: Item?, minutes: Int? = nil, replacing previous: String? = nil, success: @escaping () -> Void = {}) {
        guard !starting, previous == plan.session?.id else { return }
        startConfigured(task, minutes: minutes ?? startLength(task), skipBreaks: false, replacing: previous,
                        success: success, failure: { self.error = $0 })
    }

    func stop(_ session: Session) {
        send("stop", ["target": session.id]) {
            guard !session.resting, self.plan.session == nil else { return }
            self.show(Notice(message: session.task.isEmpty ? "Time saved" : Design.sessionEnded))
        }
    }

    func act(_ op: String, _ t: Item, session: Session? = nil,
             failure: ((String) -> Void)? = nil, success: (() -> Void)? = nil) {
        if let session, !current(session, task: t) { return }
        if op == "moveToday", pendingControls.contains("row:" + t.id) {
            failure?("This task is already being updated.")
            return
        }
        command(op, ["target": session?.id ?? t.id, "version": t.version],
                failure: failure ?? { self.error = $0 }) { response in
            defer { success?() }
            guard op == "done" || op == "finish" || op == "moveToday" else { return }
            self.notice = nil
            guard !t.done, let updated = response.tasks.first(where: { $0.id == t.id }) else { return }
            if op == "moveToday" {
                guard !updated.done, !updated.version.isEmpty, updated.version != t.version, updated.day > t.day else { return }
                var original = t
                original.version = updated.version
                self.show(Notice(message: Design.movedToToday, undo: original))
            } else if t.repeat != "none" {
                let reversible = response.repeatUndo?[t.id] == t.version
                self.destination(updated.day, recurring: true, undo: reversible ? updated : nil)
            } else if updated.done {
                self.show(Notice(message: "Task completed", undo: updated, completed: true))
            }
        }
    }

    func scheduleFromInbox(_ item: Item, on day: String, failure: ((String) -> Void)? = nil,
                           done: @escaping () -> Void) {
        var scheduled = item
        scheduled.day = day
        saveWithResponse(scheduled, failure: failure) { response in
            defer { done() }
            guard var task = response.tasks.first(where: { $0.id == item.id }),
                  task.day == day, !task.done, task.minute == nil, task.repeat == "none" else { return }
            task.day = ""
            let target = day == Date.now.day ? "Today" :
                Date.localDay.date(from: day)?.formatted(.dateTime.month().day()) ?? day
            self.show(Notice(message: "Added to \(target)", undo: task))
        }
    }

    func save(_ task: Item, failure: ((String) -> Void)? = nil, done: @escaping () -> Void) {
        saveWithResponse(task, failure: failure) { _ in done() }
    }

    private func saveWithResponse(_ task: Item, restoreAnchor: Bool = false, failure: ((String) -> Void)?,
                                  done: @escaping (Plan) -> Void) {
        func failed(_ message: String) {
            if let failure { failure(message) } else { self.error = message }
        }
        let task = restoreAnchor ? task : task.cleaned
        guard !task.nameTooLong else { return failed(Design.shortenTitle) }
        if let message = task.contentError { return failed(message) }
        do {
            let item = try JSONSerialization.jsonObject(with: JSONEncoder().encode(task))
            var fields: [String: Any] = ["task": item]
            if restoreAnchor { fields["restoreAnchor"] = true }
            command("save", fields, failure: failed, success: done)
        } catch { failed(error.localizedDescription) }
    }

    @MainActor private func playCue(from old: Plan, expired: Session?) {
        let sound: String
        if let s = plan.session, let previous = old.session, s.id == previous.id, previous.preparing,
            !s.preparing, s.pause == nil, old.clockEnd(previous).timeIntervalSinceNow > -3 {
            sound = s.resting ? "cue_break" : "cue_focus"
        } else if let expired, plan.session == nil, expired.remainingFocus == 0,
                  expired.resting || expired.rest == 0, old.end(expired).timeIntervalSinceNow > -3 {
            sound = "cue_complete"
        } else { return }
        #if os(iOS)
            // Background phase alerts use the same files through Notification Center.
            guard UIApplication.shared.applicationState == .active else { return }
        #endif
        switch sound {
        case "cue_complete": Feedback.success()
        case "cue_break": Feedback.phase()
        default: Feedback.focusStarted()
        }
        guard plan.sounds else { cue?.stop(); return }
        #if os(iOS)
            try? AVAudioSession.sharedInstance().setCategory(.ambient)
        #endif
        let player: AVAudioPlayer
        if let cached = cuePlayers[sound] {
            player = cached
            player.currentTime = 0
        } else {
            guard let url = Bundle.main.url(forResource: sound, withExtension: "wav"),
                let created = try? AVAudioPlayer(contentsOf: url) else { return }
            cuePlayers[sound] = created
            player = created
        }
        cue = player
        player.play()
    }

    @MainActor private func accept(_ result: Result<Plan, Error>) {
        switch result {
        case .failure(let failure):
            if plan.serial == 0 { openError = failure.localizedDescription }
            else { error = failure.localizedDescription }
        case .success(let update):
            guard update.serial > plan.serial else { return }
            let old = plan
            if old.breakPrompt != update.breakPrompt {
                promptAfterFocus = update.breakPrompt != nil && (old.session?.rest ?? update.rest) == 0
            }
            logs.removeAll(keepingCapacity: true)
            immersive.reconcile(update.session)
            plan = update
            if let task = notice?.undo, !update.tasks.contains(where: { $0.id == task.id && $0.version == task.version }) {
                notice = nil
            }
            if old.url.isEmpty != update.url.isEmpty { watchConnection(!update.url.isEmpty) }
            #if os(iOS) && !FOCUS_SHORTCUT_TEST
                let oldPreview = breakPreview
            #endif
            // Rank for the minute focus can resume, even if a scheduled
            // task starts during the break. Share the snapshot with ActivityKit.
            breakPreview = update.session.flatMap { session in
                guard session.resting else { return nil }
                let end = session.pause.map { Date.now.addingTimeInterval(Double(session.end - $0) / 1000) }
                    ?? update.end(session)
                return update.afterBreak(session, today: end.day, suggested: suggestFocus(now: end)?.task)
            }
            if update.session != nil && old.session?.id != update.session?.id {
                notice = nil
                choosingDuration = false
            }
            #if os(macOS)
                #if !FOCUS_SMOKE_TEST
                    if old.serial == 0 { quickPanel.attach(self) }
                #endif
                if old.session?.id != update.session?.id || old.session?.pause != update.session?.pause
                    || old.session?.clockEnd != update.session?.clockEnd || old.offset != update.offset
                {
                    menuClock.update(update)
                }
            #endif
            let expired = old.session.flatMap { previous -> Session? in
                guard !previous.countUp, previous.pause == nil, previous.id != update.session?.id,
                    old.end(previous) <= Date.now else { return nil }
                return previous
            }
            playCue(from: old, expired: expired)
            #if os(macOS)
                if !immersive.isPresented { timerPopup.update(from: old, store: self, expired: expired) }
            #else
                if let expired, !expired.resting, expired.rest == 0, update.session == nil, update.breakPrompt == nil {
                    show(Notice(message: "Focus complete"))
                }
            #endif
            // Renaming an active task or correcting its deadline doesn't change
            // the session ID. Keep pending alerts and Live Activity in sync too.
            let timerChanged = update.session?.id != old.session?.id || update.session?.pause != old.session?.pause
                || update.session?.title != old.session?.title || update.session?.end != old.session?.end
                || update.session?.start != old.session?.start || update.session?.countUp != old.session?.countUp
                || update.session?.preparing != old.session?.preparing
                || update.session?.remainingFocus != old.session?.remainingFocus
                || update.session?.keepOpen != old.session?.keepOpen || update.session?.rest != old.session?.rest
                || (update.session != nil && update.session?.pause == nil && update.offset != old.offset)
                || old.serial == 0
            if timerChanged || update.sounds != old.sounds || update.anytime != old.anytime || update.reminder != old.reminder {
                refreshReminders()
            }
            #if os(iOS) && !FOCUS_SHORTCUT_TEST
                if timerChanged || breakPreview != oldPreview {
                    updateActivity()
                }
            #endif
        }
    }
    @MainActor func refreshReminders() {
        #if !FOCUS_SMOKE_TEST && !FOCUS_SHORTCUT_TEST && !IMMERSIVE_FIXTURE
            if plan.serial > 0 { reminders.update(plan) }
        #endif
    }

    #if os(iOS)
        private func updateActivity() {
            #if IMMERSIVE_FIXTURE
            return
            #else
            let current = plan
            let next = breakPreview
            Task { @MainActor in
                for activity in Activity<Countdown>.activities
                where activity.attributes.session != current.session?.rootID {
                    await activity.end(nil, dismissalPolicy: .immediate)
                }
                guard let s = current.session, ActivityAuthorizationInfo().areActivitiesEnabled else {
                    return
                }
                let content = ActivityContent(
                    state: Countdown.ContentState(
                        title: s.title, end: s.countUp ? current.clockEnd(s) : current.end(s),
                        paused: s.frozen, resting: s.resting, start: s.preparing ? current.clockEnd(s) : nil,
                        duration: s.countUp ? nil : Double(s.end - s.start) / 1000, breakMinutes: s.rest,
                        nextTask: next, remainingFocus: s.remainingFocus, leadIn: s.leadIn,
                        countUp: s.countUp, hideTime: self.hideTime),
                    staleDate: s.pause == nil && !s.countUp ? current.clockEnd(s) : nil)
                if let active = Activity<Countdown>.activities.first(where: { $0.attributes.session == s.rootID })
                {
                    await active.update(content)
                } else {
                    _ = try? Activity.request(attributes: Countdown(session: s.rootID), content: content)
                }
            }
            #endif
        }
    #endif
}
