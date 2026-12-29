import Foundation
import UserNotifications

final class AnytimeReminders: NSObject, UNUserNotificationCenterDelegate {
    private static let prefix = "anytime."
    private var refresh: Task<Void, Never>?
    var openToday: (@MainActor () -> Void)?

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completion: @escaping () -> Void) {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              response.notification.request.identifier.hasPrefix(Self.prefix) else { completion(); return }
        DispatchQueue.main.async {
            self.openToday?()
            completion()
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void) {
        completion(notification.request.identifier.hasPrefix(Self.prefix) ? [.banner, .list, .sound] : [])
    }

    // Calendar components without a fixed time zone follow the user's local clock.
    static func requests(_ plan: Plan, now: Date, excluding: String?) -> [UNNotificationRequest] {
        guard plan.reminder >= 0 else { return [] }
        let calendar = Calendar(identifier: .gregorian)
        var requests = [UNNotificationRequest]()
        for day in plan.anytime.keys.sorted() where day >= now.day && day != excluding {
            guard let date = Date.localDay.date(from: day),
                  let target = calendar.date(bySettingHour: plan.reminder / 60, minute: plan.reminder % 60,
                                             second: 0, of: date),
                  target > now, target.day == day, let count = plan.anytime[day] else { continue }
            let content = UNMutableNotificationContent()
            content.title = count == 1 ? "1 Anytime task today" : "\(count) Anytime tasks today"
            content.body = "Open Today for a suggestion."
            content.sound = .default
            var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: target)
            parts.calendar = calendar
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            requests.append(UNNotificationRequest(identifier: prefix + day, content: content, trigger: trigger))
            // Keep two of the system's 64 slots available for work and break alerts.
            if requests.count == 62 { break }
        }
        return requests
    }

    // Precompute the whole chain: iOS can suspend the process before the
    // first lead-in finishes. A phase keeps its ID as the engine advances.
    static func timerRequests(_ plan: Plan, now: Date) -> [UNNotificationRequest] {
        guard let session = plan.session, !session.countUp, session.pause == nil else { return [] }
        var alerts = [UNNotificationRequest]()
        func schedule(_ kind: String, _ title: String, _ body: String, _ sound: String, at date: Date) {
            guard date > now else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.userInfo = ["deadline": date.timeIntervalSince1970]
            #if os(iOS)
                if plan.sounds {
                    content.sound = UNNotificationSound(named: UNNotificationSoundName(rawValue: sound + ".wav"))
                }
            #else
                // The Mac already shows a nonactivating banner.
                content.interruptionLevel = .passive
            #endif
            let id = "\(kind).\(Int64((date.timeIntervalSince1970 * 1000).rounded()))"
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(0.1, date.timeIntervalSince(now)), repeats: false)
            alerts.append(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
        func startBreak(_ date: Date) {
            schedule("work", Design.breakTitle, session.title, "cue_break", at: date)
        }
        func resumeFocus(_ date: Date, minutes: Int) {
            schedule("rest", "Focus resumes", "\(minutes) min focus", "cue_focus", at: date)
        }

        var end = plan.end(session)
        guard session.rest > 0 else {
            schedule("work", "Focus complete", session.title, "cue_complete", at: end)
            return alerts
        }
        if session.resting {
            if session.preparing { startBreak(plan.clockEnd(session)) }
        } else {
            if session.preparing && session.id != session.rootID {
                resumeFocus(plan.clockEnd(session), minutes: Int((session.end - session.start) / 60_000))
            }
            end.addTimeInterval(session.leadIn)
            startBreak(end)
            end.addTimeInterval(Double(session.rest * 60))
        }
        var remaining = session.remainingFocus
        while remaining > 0 {
            let chunk = min(30, remaining)
            end.addTimeInterval(session.leadIn)
            resumeFocus(end, minutes: chunk)
            end.addTimeInterval(Double(chunk * 60) + session.leadIn)
            startBreak(end)
            end.addTimeInterval(Double(session.rest * 60))
            remaining -= chunk
        }
        schedule("rest", Design.breakComplete, Design.whatsNext, "cue_complete", at: end)
        return alerts
    }

    // Reserve the next few mornings even for a 24-hour interval timer. Keep
    // its nearest transitions and final pair; refill when the app runs again.
    static func budget(_ timer: [UNNotificationRequest], anytime: [UNNotificationRequest],
                       slots: Int) -> [UNNotificationRequest] {
        let limit = max(0, slots - min(4, anytime.count))
        var phases = timer
        if phases.count > limit {
            phases = Array(timer.prefix(max(0, limit - 2)))
            phases.append(contentsOf: timer.suffix(min(limit, 2)))
        }
        return phases + Array(anytime.prefix(max(0, slots - phases.count)))
    }

    @MainActor func update(_ plan: Plan) {
        refresh?.cancel()
        refresh = Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            let pending = await center.pendingNotificationRequests()
            guard !Task.isCancelled else { return }
            let defaults = UserDefaults.standard
            let now = Date()
            let today = now.day
            let previous = defaults.dictionary(forKey: "anytimeTimes") as? [String: Int] ?? [:]
            // Remember today's cutoff even if the user dismissed the banner and
            // subsequently moved the preference later in the same day.
            if let minute = previous[today],
               let due = Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: now),
               due <= now {
                defaults.set(today, forKey: "anytimeSent")
            }
            // The engine may advance just before Notification Center delivers
            // the alert. Never cancel or re-add an alert already coming due.
            let due = pending.filter {
                guard let time = $0.content.userInfo["deadline"] as? Double else { return false }
                return time <= now.timeIntervalSince1970
            }
            let requests = Self.budget(Self.timerRequests(plan, now: now),
                anytime: Self.requests(plan, now: now, excluding: defaults.string(forKey: "anytimeSent")),
                slots: 64 - due.count)
            let ids = Set((requests + due).map(\.identifier))
            let stale = pending.map(\.identifier).filter {
                ($0.hasPrefix(Self.prefix) || $0 == "work" || $0 == "rest" ||
                    $0.hasPrefix("work.") || $0.hasPrefix("rest.")) && !ids.contains($0)
            }
            if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stale) }
            if plan.reminder < 0 || plan.anytime[today] == nil {
                center.removeDeliveredNotifications(withIdentifiers: [Self.prefix + today])
            }
            var times = [String: Int]()
            for request in requests {
                let anytime = request.identifier.hasPrefix(Self.prefix)
                if anytime {
                    let day = String(request.identifier.dropFirst(Self.prefix.count))
                    times[day] = plan.reminder
                }
                if pending.contains(where: {
                    $0.identifier == request.identifier && (!anytime || $0.trigger == request.trigger) &&
                    $0.content.title == request.content.title && $0.content.body == request.content.body &&
                    ($0.content.sound == nil) == (request.content.sound == nil)
                }) { continue }
                center.add(request, withCompletionHandler: nil)
            }
            defaults.set(times, forKey: "anytimeTimes")
        }
    }
}
