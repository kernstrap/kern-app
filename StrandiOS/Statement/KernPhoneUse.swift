import UIKit
import StrandAnalytics
import UserNotifications

// LOCAL PATCH 88 (not upstream): record when the phone unlocks and locks during the night window, so the
// sleep rules can count time on the phone as awake (`PhoneUse` in the core).
//
// Battery: nothing runs on a timer. The app listens for the system's own lock and unlock notifications
// (`protectedData…`, posted when the phone with a passcode locks and unlocks) and writes one row per
// change, and only inside the window set in Settings (default 22:00 to 13:00). Outside it, events are
// ignored. iOS delivers them only while Kern is running, which it does at night to talk to the strap;
// a lock that arrives with no unlock seen in the window counts from the window's start (or Kern's own
// start, if later), since the phone was already in use then.
@MainActor
enum KernPhoneUse {
    static let enabledKey = "local.phoneUse.enabled"
    static let fromKey = "local.phoneUse.fromMinutes"
    static let toKey = "local.phoneUse.toMinutes"
    static let defaultFrom = 22 * 60
    static let defaultTo = 13 * 60

    private static var observers: [NSObjectProtocol] = []
    private static var unlockedSeen = false
    private static weak var model: AppModel?
    private static var startedAt = Date()
    /// LOCAL PATCH 154: whether this run has written a row yet (see `record`).
    private static var wroteThisRun = false

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [enabledKey: true, fromKey: defaultFrom, toKey: defaultTo])
    }

    static func start(model: AppModel) {
        registerDefaults()
        self.model = model
        guard observers.isEmpty else { return }
        startedAt = Date()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification,
                                            object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { record(unlocked: true); KernMorningQuestion.check() }   // LOCAL PATCH 160
        })
        observers.append(center.addObserver(forName: UIApplication.protectedDataWillBecomeUnavailableNotification,
                                            object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { record(unlocked: false) }
        })
        // Launched or brought back while the phone is unlocked: it is in use now.
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                            object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                // Coming to the front is not an unlock by itself: the lock screen and system sheets
                // bring the app back while the phone is locked.
                if UIApplication.shared.isProtectedDataAvailable { record(unlocked: true) }
                KernAliveReminder.bump()
                // LOCAL PATCH 181: one left in the list from while Kern was closed is answered by opening it.
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["kern-alive"])
                KernMorningQuestion.check()   // LOCAL PATCH 160
            }
        })
        if UIApplication.shared.isProtectedDataAvailable, UIApplication.shared.applicationState != .background {
            record(unlocked: true)
        }
    }

    /// Reads the lock state when strap data wakes the app (at most every five minutes, on a wake that
    /// happens anyway), so a lock or unlock whose notification came while Kern was suspended still ends
    /// up recorded. Costs one property read.
    static func sample() {
        guard !observers.isEmpty else { return }
        let available = UIApplication.shared.isProtectedDataAvailable
        if available { KernMorningQuestion.check() }   // LOCAL PATCH 160: asked at a strap wake while unlocked too
        if available != unlockedSeen { record(unlocked: available); return }
        // LOCAL PATCH 155: still unlocked, seen again (at most every four minutes, inside the window), so the
        // sleep rules know the phone was in use throughout and not just at the unlock (`PhoneUse`).
        let now = Date()
        guard available, inWindow(now), now.timeIntervalSince(lastSighting) >= 240, let model else { return }
        lastSighting = now
        Task {
            guard let store = await model.repo.storeHandle() else { return }
            try? await store.recordEvent(deviceId: PhoneUse.deviceId, ts: Int(now.timeIntervalSince1970),
                                         kind: PhoneUse.stillUnlockedKind, payloadJSON: "{}")
        }
    }
    private static var lastSighting = Date.distantPast

    /// Whether `now` falls in the night window (which may cross midnight).
    static func inWindow(_ now: Date = Date(), ignoringSwitch: Bool = false) -> Bool {
        let d = UserDefaults.standard
        guard ignoringSwitch || d.bool(forKey: enabledKey) else { return false }
        let from = d.integer(forKey: fromKey), to = d.integer(forKey: toKey)
        let parts = Calendar.current.dateComponents([.hour, .minute], from: now)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        return from <= to ? (minute >= from && minute < to) : (minute >= from || minute < to)
    }

    /// The window's next start after `now`.
    static func nextWindowStart(after now: Date = Date()) -> Date? {
        let from = UserDefaults.standard.integer(forKey: fromKey)
        let cal = Calendar.current
        guard let today = cal.date(bySettingHour: from / 60, minute: from % 60, second: 0, of: now) else { return nil }
        return today > now ? today : cal.date(byAdding: .day, value: 1, to: today)
    }

    /// The window's most recent start before `now`.
    static func windowStart(before now: Date = Date()) -> Date? {
        let from = UserDefaults.standard.integer(forKey: fromKey)
        let cal = Calendar.current
        guard let today = cal.date(bySettingHour: from / 60, minute: from % 60, second: 0, of: now) else { return nil }
        return today <= now ? today : cal.date(byAdding: .day, value: -1, to: today)
    }

    private static func record(unlocked: Bool) {
        let now = Date()
        guard inWindow(now) else { unlockedSeen = false; return }
        var rows: [(ts: Int, kind: String)] = []
        if unlocked {
            guard !unlockedSeen else { return }
            unlockedSeen = true
            rows.append((Int(now.timeIntervalSince1970), PhoneUse.unlockedKind))
        } else {
            // Not later than the app's own start: before that, nothing is known.
            if !unlockedSeen, let windowStart = windowStart(before: now) {
                let start = max(windowStart, startedAt)
                if now.timeIntervalSince(start) < 3 * 3_600 {
                    rows.append((Int(start.timeIntervalSince1970), PhoneUse.unlockedKind))
                }
            }
            unlockedSeen = false
            rows.append((Int(now.timeIntervalSince1970), PhoneUse.lockedKind))
        }
        guard let model else { return }
        // LOCAL PATCH 154: the first unlock of a run (Kern relaunched, after an update or a swipe-away) is not
        // written when the stored events already end on an unlock from the last three hours: the phone was
        // in use then and is now, and a second unlock would make the first one's lock look missed, which the
        // sleep rules then discount (`PhoneUse.witnessedIntervals`).
        let firstUnlockOfRun = unlocked && !wroteThisRun
        wroteThisRun = true
        Task {
            guard let store = await model.repo.storeHandle() else { return }
            // LOCAL PATCH 155: only when that unlock or a sighting is under 15 minutes old; after a longer
            // silence the app did not see the phone, and this is a stretch of its own.
            if firstUnlockOfRun, let nowTs = rows.last?.ts,
               let last = ((try? await store.events(deviceId: PhoneUse.deviceId, from: nowTs - 15 * 60, to: nowTs,
                                                    limit: 5_000)) ?? []).max(by: { $0.ts < $1.ts }),
               last.kind == PhoneUse.unlockedKind || last.kind == PhoneUse.stillUnlockedKind {
                return
            }
            for row in rows {
                try? await store.recordEvent(deviceId: PhoneUse.deviceId, ts: row.ts, kind: row.kind, payloadJSON: "{}")
            }
        }
    }
}
