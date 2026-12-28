import Foundation
import UserNotifications

final class AnytimeReminders: NSObject, UNUserNotificationCenterDelegate {
    private static let prefix = "anytime."
    private var refresh: Task<Void, Never>?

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
            content.body = "Open your plan to choose what to work on."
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
            let requests = Self.requests(plan, now: now, excluding: defaults.string(forKey: "anytimeSent"))
            let ids = Set(requests.map(\.identifier))
            let stale = pending.map(\.identifier).filter { $0.hasPrefix(Self.prefix) && !ids.contains($0) }
            if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stale) }
            if plan.reminder < 0 || plan.anytime[today] == nil {
                center.removeDeliveredNotifications(withIdentifiers: [Self.prefix + today])
            }
            var times = [String: Int]()
            for request in requests {
                let day = String(request.identifier.dropFirst(Self.prefix.count))
                times[day] = plan.reminder
                if pending.contains(where: {
                    $0.identifier == request.identifier && $0.trigger == request.trigger &&
                    $0.content.title == request.content.title
                }) { continue }
                center.add(request, withCompletionHandler: nil)
            }
            defaults.set(times, forKey: "anytimeTimes")
        }
    }
}
