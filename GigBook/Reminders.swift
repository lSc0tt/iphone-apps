import Foundation
import UserNotifications

/// Local notifications (nothing leaves the phone): two hours before load-in, and noon the day after
/// a gig that's still marked owed. Times come from `GigPlan.reminders`.
enum Reminders {
    static let enabledKey = "reminders"
    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    /// Replaces this gig's pending reminders with ones that match it now.
    @MainActor
    static func update(_ gig: Gig) {
        let id = gig.uid.uuidString
        let plan = enabled
            ? GigPlan.reminders(start: gig.date, loadIn: gig.loadIn, status: gig.status, pay: gig.pay, paid: gig.paid, now: Date())
            : ReminderPlan()
        let venue = gig.title, start = gig.date, loadIn = gig.loadIn, pay = gig.pay
        Task { await schedule(id: id, plan: plan, venue: venue, start: start, loadIn: loadIn, pay: pay) }
    }

    @MainActor
    static func cancel(_ gig: Gig) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids(gig.uid.uuidString))
    }

    static func cancelAll() {
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
    }

    private static func ids(_ id: String) -> [String] { [id + ".dayof", id + ".pay"] }

    private static func schedule(id: String, plan: ReminderPlan, venue: String, start: Date, loadIn: Date?, pay: Double) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids(id))
        var requests: [UNNotificationRequest] = []
        if let at = plan.dayOf {
            let c = UNMutableNotificationContent()
            c.title = "\(venue) today"
            let set = start.formatted(date: .omitted, time: .shortened)
            if let loadIn {
                c.body = "Load-in at \(loadIn.formatted(date: .omitted, time: .shortened)), on at \(set)."
            } else {
                c.body = "You're on at \(set)."
            }
            c.sound = .default
            requests.append(request(id + ".dayof", c, at))
        }
        if let at = plan.payChase {
            let c = UNMutableNotificationContent()
            c.title = "Did \(venue) pay you?"
            c.body = "\(money(pay)) is still marked owed. Swipe the gig to mark it paid."
            requests.append(request(id + ".pay", c, at))
        }
        guard !requests.isEmpty else { return }
        // Asks the first time only; after that this returns the user's answer straight away.
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        for r in requests { try? await center.add(r) }
    }

    private static func request(_ id: String, _ content: UNNotificationContent, _ date: Date) -> UNNotificationRequest {
        let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return UNNotificationRequest(identifier: id, content: content,
                                     trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false))
    }
}
