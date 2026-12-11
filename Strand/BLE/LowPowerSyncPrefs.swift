import Foundation

/// LOCAL PATCH 275: the "Low-power sync" Lab switch: the quiet-hours trickle, elected for the whole
/// day instead of only the overnight window.
///
/// Quiet hours (patch 270/272) defer the strap-driven automatic kicks (`.strap`, `.connect`,
/// `.autoContinue`) so the 15-minute `.periodic` floor is the only overnight traffic, and opening the
/// app or tapping Sync always runs a full sync. This switch widens that same trickle to every hour:
/// while it is on, those automatic kicks defer all day and the floor keeps draining the backlog at its
/// existing cadence. `.foreground` and `.manual` are NEVER deferred by it: the moment the user opens
/// Kern or taps Sync, the full-speed chain runs, exactly as it does inside the quiet window today.
///
/// The trade is staleness, and the Lab caption states it: data on screen can be up to ~15 minutes old
/// between floor ticks. What it does NOT do is make background sync more reliable: the trickle rides
/// the same wakes it always has (strap events, the periodic floor, Health observers); it reduces the
/// work per wake, not the number of wakes.
///
/// In `Strand/` (shared, next to `BackfillPolicy`) so `StrandTests` can reach it and so the macOS app
/// gets the same switch: the resolver that reads it (`BLEManager.quietHours`) is shared code.
enum LowPowerSyncPrefs {
    /// The UserDefaults key. Versioned like the bridge's other keys so a future semantics change gets
    /// a new key instead of silently reinterpreting this one.
    static let storageKey = "noop.backfill.lowPowerSync.v1"

    /// Whether the Lab switch is on. Read live by the quiet-hours resolver at every kick decision, so
    /// flipping it takes effect on the next kick without a re-arm or a relaunch.
    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: storageKey) }
        set { UserDefaults.standard.set(newValue, forKey: storageKey) }
    }

    /// LOCAL PATCH (Kern 1.1.11): how often the trickle syncs, in minutes: 15, 30 or 60, default 30. It is also how often today's scores are worked out in the
    /// background, since a re-score follows each sync. Opening Kern or Sync now always syncs at once.
    static let intervalKey = "noop.backfill.lowPowerSync.intervalMinutes.v1"
    static let intervalChoices = [15, 30, 60]
    static let defaultIntervalMinutes = 30

    /// The stored choice, or the default when nothing (or something unknown) is stored.
    static func intervalMinutes(stored: Int?) -> Int {
        guard let stored, intervalChoices.contains(stored) else { return defaultIntervalMinutes }
        return stored
    }

    static var intervalMinutes: Int {
        intervalMinutes(stored: UserDefaults.standard.object(forKey: intervalKey) as? Int)
    }

    static var intervalSeconds: TimeInterval { TimeInterval(intervalMinutes * 60) }

    /// LOCAL PATCH 280: the export-header line. The switch's state at export time travels with the
    /// log, so an export is never read without knowing which sync mode it was made under. It is the
    /// state NOW: a log that spans a flip still needs the per-streak deferral lines in its body
    /// ("low-power sync is on") to say when each era ran.
    static func summaryLine(enabled: Bool = isEnabled, minutes: Int = intervalMinutes) -> String {
        // LOCAL PATCH (Kern 1.1.11): with the chosen interval.
        "Low-power sync: \(enabled ? "on, every \(minutes) min" : "off") (at export)"
    }
}
