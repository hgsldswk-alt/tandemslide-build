import Foundation
import UserNotifications

enum ReweighReminders {
    private static func identifier(_ id: UUID, minutes: Int) -> String {
        "reweigh-\(id.uuidString)-\(minutes)"
    }

    static func cancel(_ id: UUID) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(
            withIdentifiers: [identifier(id, minutes: 5), identifier(id, minutes: 15)]
        )
    }

    static func schedule(_ id: UUID, multiple: Bool) async -> Bool {
        let center = UNUserNotificationCenter.current()
        do {
            guard try await center.requestAuthorization(options: [.alert, .sound]) else { return false }
            let content = UNMutableNotificationContent()
            content.title = String(localized: "Re-weigh reminder")
            content.body = String(localized: "When parked safely, record your second scale ticket.")
            content.sound = .default
            if multiple {
                let early = UNTimeIntervalNotificationTrigger(timeInterval: 5 * 60, repeats: false)
                try await center.add(UNNotificationRequest(identifier: identifier(id, minutes: 5), content: content, trigger: early))
            }
            let standard = UNTimeIntervalNotificationTrigger(timeInterval: 15 * 60, repeats: false)
            try await center.add(UNNotificationRequest(identifier: identifier(id, minutes: 15), content: content, trigger: standard))
            if !multiple {
                center.removePendingNotificationRequests(withIdentifiers: [identifier(id, minutes: 5)])
            }
            return true
        } catch {
            cancel(id)
            return false
        }
    }
}
