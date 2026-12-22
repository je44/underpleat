import Foundation
import OSLog
import UserNotifications

@MainActor
final class ExpiryNotifications {
    private struct Reminder {
        let id: String
        let kind: PhoneExpiry.Kind
        let expiry: PhoneExpiry
    }

    private static let historyKey = "scheduledPhoneExpiryIDs"
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Underpleat", category: "Reminders")
    private var task: Task<Void, Never>?

    func sync(_ cards: [Card]) {
        let reminders = cards.compactMap { card -> Reminder? in
            guard let kind = card.expiryKind, let expiry = card.renewalExpiry else { return nil }
            return Reminder(
                id: "\(kind.notificationPrefix)\(card.id.uuidString).\(expiry.identifier)",
                kind: kind,
                expiry: expiry
            )
        }
        let previous = task
        task = Task {
            await previous?.value
            await Self.reconcile(reminders)
        }
    }

    private static func isManagedNotificationID(_ id: String) -> Bool {
        PhoneExpiry.Kind.allCases.contains { id.hasPrefix($0.notificationPrefix) }
    }

    private static func reconcile(_ reminders: [Reminder]) async {
        let center = UNUserNotificationCenter.current()
        let defaults = UserDefaults.standard
        var history = Set(defaults.stringArray(forKey: historyKey) ?? [])
        let pending = Set(await center.pendingNotificationRequests().map(\.identifier).filter { isManagedNotificationID($0) })
        let saved = Set(reminders.map(\.id))
        let active = reminders.filter { $0.expiry.status(at: .now, kind: $0.kind) != .expired }
        center.removePendingNotificationRequests(withIdentifiers: Array(pending.subtracting(active.map(\.id))))
        center.removeDeliveredNotifications(withIdentifiers: Array(history.subtracting(saved)))
        history.formIntersection(saved)

        let waiting = active.filter {
            !pending.contains($0.id) && (!history.contains($0.id) || $0.expiry.reminderDate(leadDays: $0.kind.leadDays) > .now)
        }
        if !waiting.isEmpty, await authorize(center) {
            for reminder in waiting {
                do {
                    try await center.add(request(for: reminder))
                    history.insert(reminder.id)
                } catch {
                    logger.error("Could not schedule an expiry reminder")
                }
            }
        }
        defaults.set(Array(history), forKey: historyKey)
    }

    private static func authorize(_ center: UNUserNotificationCenter) async -> Bool {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound])) == true
        case .authorized, .provisional, .ephemeral:
            return true
        default:
            return false
        }
    }

    private static func request(for reminder: Reminder) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        switch reminder.kind {
        case .phoneKeepAlive:
            content.title = L10n.text("expiry.notification.title")
            content.body = L10n.text("expiry.notification.body")
        case .subscription:
            content.title = L10n.text("ai_expiry.notification.title")
            content.body = L10n.text("ai_expiry.notification.body")
        }
        content.sound = .default

        let date = reminder.expiry.reminderDate(leadDays: reminder.kind.leadDays)
        let trigger: UNNotificationTrigger
        if date > .now {
            let components = PhoneExpiry.calendar.dateComponents([.calendar, .year, .month, .day, .hour, .minute],
                                                                  from: date)
            trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        } else {
            trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        }
        return UNNotificationRequest(identifier: reminder.id, content: content, trigger: trigger)
    }
}
