import Foundation
import WhoopProtocol
import UserNotifications

// LOCAL PATCH: stop and snooze for the strap alarm from its notification, and the buzz length.

/// The strap alarm's notification actions and the two preferences they share with the arm command.
enum AlarmActions {
    static let category = "noop.alarm"
    static let stop = "noop.alarm.stop"
    static let snooze = "noop.alarm.snooze"
    static let snoozeMinutes = 9
    /// Unix seconds the snoozed alarm is armed for; in the past or absent means no snooze is pending.
    static let snoozeUntilKey = "local.alarm.snoozeUntil"
    static let buzzSecondsKey = "local.alarm.buzzSeconds"
    static let snoozeNotificationId = "smart-alarm-snooze"

    /// Wired by the app root, so a notification button can reach the strap.
    @MainActor static var onStop: (() -> Void)?
    @MainActor static var onSnooze: (() -> Void)?

    /// How long the strap buzzes. The firmware accepts 30 to 120 seconds for this pattern
    /// (docs/PROTOCOL_ALARMS.md); anything else is clamped, and unset means the original 30.
    static func buzzSeconds(defaults: UserDefaults = .standard) -> UInt8 {
        let stored = defaults.integer(forKey: buzzSecondsKey)
        return UInt8(min(120, max(30, stored == 0 ? 30 : stored)))
    }

    /// LOCAL PATCH: how the wake alarm feels (`WakeFeel`). Unset is the original strong buzz.
    static let wakeFeelKey = "local.alarm.wakeFeel"

    static func wakeFeel(defaults: UserDefaults = .standard) -> WakeFeel {
        WakeFeel(rawValue: defaults.string(forKey: wakeFeelKey) ?? "") ?? .strong
    }

    /// LOCAL PATCH: a time chosen for the next alarm only, as Unix seconds. Once it has passed, the usual
    /// schedule is back by itself, because a moment in the past reads as "none".
    static let onceAtKey = "local.alarm.onceAt"
    static let onceNotificationId = "smart-alarm-once"

    static func onceDate(now: Date, defaults: UserDefaults = .standard) -> Date? {
        let epoch = defaults.integer(forKey: onceAtKey)
        guard Double(epoch) > now.timeIntervalSince1970 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(epoch))
    }

    /// The next moment the clock reads `minutes` past midnight.
    static func nextOccurrence(ofMinutes minutes: Int, after now: Date, calendar: Calendar = .current) -> Date? {
        var parts = DateComponents()
        parts.hour = minutes / 60
        parts.minute = minutes % 60
        parts.second = 0
        return calendar.nextDate(after: now, matching: parts, matchingPolicy: .nextTime)
    }

    /// LOCAL PATCH: smart wake. On, the alarm may come up to half an hour early, at the first movement
    /// the strap reports in that time (`SmartWake`).
    static let smartWakeKey = "local.alarm.smartWake"
    /// Unix seconds of the alarm a smart wake came in place of. Until that moment has passed, the usual
    /// schedule skips it, so the wearer is not woken a second time at the original time.
    static let smartWokeForKey = "local.alarm.smartWokeFor"

    static func smartWakeEnabled(defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: smartWakeKey) }

    /// The moment the schedule resumes after a smart wake, while that moment is still ahead.
    static func smartWakeResume(now: Date, defaults: UserDefaults = .standard) -> Date? {
        let epoch = defaults.integer(forKey: smartWokeForKey)
        guard Double(epoch) > now.timeIntervalSince1970 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(epoch) + 1)
    }

    /// LOCAL PATCH 177: skip the alarm when the wearer is already up (`KernAlreadyUp`).
    static let skipWhenUpKey = "local.alarm.skipWhenUp"
    /// Unix seconds of a skipped alarm the wearer put back on; it is not skipped again.
    static let keptAlarmKey = "local.alarm.keptAlarm"
    static let skippedCategory = "noop.alarm.skipped"
    static let keep = "noop.alarm.keep"
    @MainActor static var onKeep: ((Int) -> Void)?

    static func skipWhenUpEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: skipWhenUpKey) as? Bool ?? false
    }

    /// Says the alarm was skipped, with a button to put it back.
    static func postSkipped(alarm: Date, upSince: String) {
        let clock = DateFormatter()
        clock.dateFormat = "HH:mm"
        let content = UNMutableNotificationContent()
        content.title = "You're up, so no \(clock.string(from: alarm)) alarm"
        content.body = "Kern has seen you up since \(upSince). Tap Put it back if you're going back to bed."
        content.categoryIdentifier = skippedCategory
        content.userInfo = ["alarm": Int(alarm.timeIntervalSince1970)]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "smart-alarm-skipped",
                                                                     content: content, trigger: nil))
    }

    static func snoozeDate(now: Date, defaults: UserDefaults = .standard) -> Date? {
        let epoch = defaults.integer(forKey: snoozeUntilKey)
        guard Double(epoch) > now.timeIntervalSince1970 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(epoch))
    }

    /// Adds the alarm's buttons to the registered categories without disturbing the others.
    static func registerCategory() {
        let stopAction = UNNotificationAction(identifier: stop, title: "Stop", options: [])
        let snoozeAction = UNNotificationAction(identifier: snooze, title: "Snooze \(snoozeMinutes) min", options: [])
        let alarm = UNNotificationCategory(identifier: category, actions: [stopAction, snoozeAction],
                                           intentIdentifiers: [], options: [])
        // LOCAL PATCH 177
        let skipped = UNNotificationCategory(identifier: skippedCategory,
                                             actions: [UNNotificationAction(identifier: keep, title: "Put it back", options: [])],
                                             intentIdentifiers: [], options: [])
        NotificationCategories.register([alarm, skipped])   // LOCAL PATCH 181
    }

    @MainActor static func handle(actionIdentifier: String) {
        switch actionIdentifier {
        case stop: onStop?()
        case snooze: onSnooze?()
        default: break   // a plain tap opens the app, which already tries to stop a ringing alarm
        }
    }
}
