import Foundation
import UserNotifications

// LOCAL PATCH 89 (not upstream): a reminder that fires only when Kern has stopped.
//
// While Kern runs it keeps one local notification booked ahead and moves it on whenever strap data
// arrives (`KernAlive`, at most every five minutes) or the app starts or comes to the front. Swiped away,
// it moves nothing, so iOS delivers the notification by itself: "Kern isn't running". A booked
// notification survives the app being closed and updated, so this also catches an install.
//
// Only in the night hours of Settings › Alarm › Sleep tracking (`KernPhoneUse`'s window): inside them the
// reminder is booked 30 minutes ahead; otherwise for 30 minutes after the window next opens, so a Kern
// closed in the daytime is caught at the start of the evening. Silent, so it never wakes a sleeper. No
// timers and nothing polled: one notification request at most every five minutes.
@MainActor
enum KernAliveReminder {
    static let enabledKey = "local.aliveReminder.enabled"
    private static let id = "kern-alive"
    static let leadSeconds: TimeInterval = 30 * 60

    static func start() {
        UserDefaults.standard.register(defaults: [enabledKey: true])
        KernAlive.onAlive = { DispatchQueue.main.async { bump(); KernPhoneUse.sample() } }
        bump()
    }

    /// The moment the reminder should fire if nothing moves it again.
    static func fireDate(now: Date = Date()) -> Date? {
        let soon = now.addingTimeInterval(leadSeconds)
        if KernPhoneUse.inWindow(now, ignoringSwitch: true), KernPhoneUse.inWindow(soon, ignoringSwitch: true) {
            return soon
        }
        return KernPhoneUse.nextWindowStart(after: now)?.addingTimeInterval(leadSeconds)
    }

    static func bump(now: Date = Date()) {
        let center = UNUserNotificationCenter.current()
        guard UserDefaults.standard.bool(forKey: enabledKey), let fire = fireDate(now: now) else {
            center.removePendingNotificationRequests(withIdentifiers: [id])
            return
        }
        let content = UNMutableNotificationContent()
        content.title = "Kern isn't running"
        content.body = "Tap to open it, so it keeps tracking your sleep and can wake you."
        content.sound = nil
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(60, fire.timeIntervalSince(now)), repeats: false)
        // Same identifier: this replaces the booked one.
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}
