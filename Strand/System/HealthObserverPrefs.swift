import Foundation

/// LOCAL PATCH 274: the "Quiet Health observers" Lab switch. What the HealthKit observers watch FOR.
///
/// The strap log named the remaining overnight drain: the app's own write-back waking the observers it
/// registered with `predicate: nil`. One exported session counted 47 observer wakes in 24 minutes, 44 of
/// them empty and 38 of those within five minutes of one of the app's own 56 Health writes
/// (`postWriteEmpty`, patch 271). With this switch ON, `HealthKitBridge.enableLiveDelivery()` registers
/// the observers with the existing `notNoopAuthored` predicate instead, so HealthKit only wakes the app
/// for data written by OTHER apps and devices.
///
/// Default OFF, like every Lab feature. The failure modes are bounded and visible: if HealthKit rejects
/// the predicate, the bridge falls back once per process to the historical nil-predicate observers
/// (`fallsBackToUnpredicatedObservers` below), and the export header records which mode actually ran
/// (`HealthSyncStats.quietObserversArmed`), so a log can never claim a mode it did not use.
///
/// In `Strand/` rather than `StrandiOS/` on purpose: same reason as `HealthSyncStats`: shared-target,
/// so `StrandTests` can reach it. The bridge itself is `#if os(iOS)` and cannot be tested off-device.
enum HealthObserverPrefs {
    /// The UserDefaults key. Versioned like the bridge's other keys so a future semantics change gets a
    /// new key instead of silently reinterpreting this one.
    static let storageKey = "noop.health.quietObservers.v1"

    /// Whether the Lab switch is on. Read live by the bridge at arm time and by the export header.
    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: storageKey) }
        set { UserDefaults.standard.set(newValue, forKey: storageKey) }
    }

    /// The once-per-process fallback decision, pure so the edge cases are pinned without HealthKit.
    ///
    /// HealthKit has no simulator support and the predicate-on-observer behavior cannot be verified
    /// off-device, so the bridge arms a safety net: if an observer delivery arrives WITH an error while
    /// the predicate was armed, the query was likely rejected: disarm for the rest of this process and
    /// re-arm with the historical nil predicate rather than silently losing background ingestion. The
    /// fallback fires at most once; a genuine transient error on an unpredicated observer must NOT tear
    /// anything down (that is the behavior every build has always had).
    ///
    /// LOCAL PATCH 280: a locked phone is NOT a rejection. Overnight, HealthKit answers with
    /// `HKError.errorDatabaseInaccessible` (protected data unavailable while the device is locked): an
    /// error that says nothing about the predicate and that the unpredicated observers get too. Falling
    /// back on it would switch quiet mode off for the rest of the process, unasked, on the first locked
    /// wake: exactly the night the switch exists for. So that one transient code never counts.
    static func fallsBackToUnpredicatedObservers(error: Error?, armedWithPredicate: Bool,
                                                 fallbackAlreadyUsed: Bool) -> Bool {
        guard let error, armedWithPredicate, !fallbackAlreadyUsed else { return false }
        return !isLockedDatabase(error)
    }

    /// `HKErrorDomain` / `HKError.Code.errorDatabaseInaccessible` (raw value 6), matched by value so
    /// this shared file needs no HealthKit import (StrandTests' macOS run does not link it).
    static let healthKitErrorDomain = "com.apple.healthkit"
    static let databaseInaccessibleCode = 6

    static func isLockedDatabase(_ error: Error) -> Bool {
        let ns = error as NSError
        return ns.domain == healthKitErrorDomain && ns.code == databaseInaccessibleCode
    }

    /// Short tag for the export header naming the error that triggered a fallback, e.g. "HK3".
    static func fallbackTag(_ error: Error) -> String {
        let ns = error as NSError
        return ns.domain == healthKitErrorDomain ? "HK\(ns.code)" : "\(ns.domain)#\(ns.code)"
    }
}