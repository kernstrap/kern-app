import Foundation

/// #1578: what the HealthKit observer path actually cost this session.
///
/// The battery question that prompted this ("is Apple Health sync draining the phone?") could not be
/// answered from an exported log, because nothing on that path measured anything. The optimisation that
/// came with it (coalescing observer wakes) is itself unmeasured for the same reason, so it cannot be
/// evaluated after the fact either. This is the missing half: counts and a duration, in the header the
/// reporter already sends.
///
/// Deliberately counts WAKES separately from SYNCS. Coalescing reduces the work per wake, not the number
/// of wakes: iOS still resumes the process for every observer notification, and if that resume is the
/// dominant cost then this ratio is what says so. A log showing many wakes and few syncs means the
/// coalescing is working AND that the remaining cost is the wake itself, which would call for a different
/// fix (fewer observers, or dropping background delivery for the chatty types) rather than more of this
/// one.
///
/// In `Strand/` rather than `StrandiOS/` on purpose: this is shared-target, so `StrandTests` can reach it.
/// A type placed beside `HealthKitBridge` would be testable by nothing.
///
/// Counts and milliseconds only: no sample values, no timestamps, same privacy class as the rest of the
/// header. Process-lifetime, never persisted. (The one timestamp it keeps (`lastOwnWriteAt`, LOCAL PATCH
/// 271) is an in-memory attribution window, never exported and never persisted.)
@MainActor
enum HealthSyncStats {

    /// Observer notifications handled, whether or not they led to a sync.
    private(set) static var wakes = 0
    /// Wakes that ran a full sync.
    private(set) static var syncs = 0
    /// Wakes that stood down because a recent sync already covered their window.
    private(set) static var coalesced = 0
    /// Wakes that found no new samples at all (a spurious notification).
    private(set) static var emptyWakes = 0
    /// Empty wakes attributable to NOOP's OWN writes: ones that found no foreign samples within
    /// `postWriteWakeWindowSeconds` of a sample NOOP itself saved into Health.
    ///
    /// LOCAL PATCH 271. The overnight storm this was added to count (one exported session: 166 wakes,
    /// 160 of them empty, one wake every ~2 min all night) strongly suggested the app's own heart-rate
    /// write-back waking the observers registered with `predicate: nil`, but an empty count alone
    /// cannot prove that, because a genuinely spurious wake looks identical. This splits the empty
    /// count by proximity to our own writes. It is CORRELATION, not proof (hence the name says
    /// "postWrite") and it is the evidence a future observer-predicate change (default-off
    /// experimental, not shipped yet) gets validated against: if the predicate works, this counter
    /// drops together with `wakes`, while foreign wakes keep syncing.
    private(set) static var postWriteEmptyWakes = 0
    /// LOCAL PATCH 274: which observer mode the iOS bridge LAST armed this process, `true` = the
    /// `notNoopAuthored` predicate was in effect, `false` = the historical nil predicate, `nil` = the
    /// bridge never armed (Health off/unauthorized, or a platform without the bridge). Set by
    /// `enableLiveDelivery()` with the EFFECTIVE mode, so a fallback that disarmed the predicate is
    /// recorded as what actually ran. The export header prints it beside the counters: a log must never
    /// be able to claim a mode its own numbers were not produced under.
    private(set) static var quietObserversArmed: Bool?
    /// LOCAL PATCH 280: the error tag ("HK3") that made the bridge fall back from the predicate this
    /// process, nil when it never did. Printed beside `quietObservers=off` so a fallback cannot pass
    /// for a switch that was simply off.
    private(set) static var quietFallbackTag: String?
    /// When NOOP last saved a sample into Apple Health (write-back, migration or cleanup alike).
    private(set) static var lastOwnWriteAt: Date?
    /// Cumulative wall time inside `sync()`, milliseconds.
    private(set) static var syncMillis = 0

    /// How close an empty wake must be to our own write to count as post-write. Observer delivery is
    /// sub-second in the common case, but HealthKit may batch, and a write-back burst can itself run
    /// for minutes, 5 minutes covers the burst without swallowing unrelated wakes an hour later.
    static let postWriteWakeWindowSeconds: Double = 300

    /// Health objects NOOP saved and deleted this session: write-back, migrations and cleanup together.
    ///
    /// 11.8.5 deleted and rewrote up to 48 hours of per-minute heart rate on every sync, and the wake counts
    /// above could not show it: a sync that rewrote 2,900 samples looked exactly like one that wrote none.
    /// These are the counts that tell the two apart.
    private(set) static var saved = 0
    private(set) static var deleted = 0
    /// Syncs that saved and deleted nothing. With unchanged data this should be nearly every sync.
    private(set) static var quietSyncs = 0
    /// What the most recent sync saved and deleted.
    private(set) static var lastSaved = 0
    private(set) static var lastDeleted = 0
    private static var savedAtSyncStart = 0
    private static var deletedAtSyncStart = 0

    static func recordWake() { wakes += 1 }
    static func recordEmptyWake() { emptyWakes += 1 }
    /// Splits an already-counted empty wake by proximity to our own writes (LOCAL PATCH 271). A
    /// no-op when NOOP has not written anything recently, so the empty count stays the total and
    /// `postWriteEmptyWakes` is a subset of it.
    static func recordPostWriteEmptyWake(now: Date = Date()) {
        if isRecentOwnWrite(now: now, lastWrite: lastOwnWriteAt, windowSeconds: postWriteWakeWindowSeconds) {
            postWriteEmptyWakes += 1
        }
    }
    /// The attribution decision alone, pure so the window edge cases are pinned without a clock. A
    /// write in the FUTURE (the wall clock moved back after it) is not recent: the same exclusion
    /// the observer coalescer uses, for the same reason.
    static func isRecentOwnWrite(now: Date, lastWrite: Date?, windowSeconds: Double) -> Bool {
        guard let lastWrite else { return false }
        let age = now.timeIntervalSince(lastWrite)
        return age >= 0 && age <= windowSeconds
    }
    static func recordCoalesced() { coalesced += 1 }
    /// LOCAL PATCH 274: the bridge reports the observer mode it actually armed (see the field doc).
    static func setQuietObserversArmed(_ armed: Bool?) { quietObserversArmed = armed }
    static func recordQuietFallback(_ tag: String) { quietFallbackTag = tag }
    static func recordSaved(_ count: Int) {
        saved += max(0, count)
        // LOCAL PATCH 271: stamp the attribution window. Every SAMPLE-write site calls this (the
        // bridge and HealthSampleWriter), so the stamp follows the writes without a second
        // bookkeeping path that could disagree. The one write site that does NOT (FoodHealthSync's
        // food correlations) cannot cause an attributed wake anyway: the bridge's observers watch
        // quantity, sleep and workout types, and a .food correlation is none of those.
        if count > 0 { lastOwnWriteAt = Date() }
    }
    static func recordDeleted(_ count: Int) { deleted += max(0, count) }
    /// Marks where a sync's own writes begin, so `recordSync` can attribute the difference to it.
    static func beginSync() { savedAtSyncStart = saved; deletedAtSyncStart = deleted }
    static func recordSync(millis: Int) {
        syncs += 1; syncMillis += max(0, millis)
        lastSaved = saved - savedAtSyncStart
        lastDeleted = deleted - deletedAtSyncStart
        if lastSaved == 0, lastDeleted == 0 { quietSyncs += 1 }
        savedAtSyncStart = saved; deletedAtSyncStart = deleted
    }

    /// Test seam: the counters are process-lifetime, so a suite needs a way back to zero.
    static func reset() {
        wakes = 0; syncs = 0; coalesced = 0; emptyWakes = 0; syncMillis = 0
        saved = 0; deleted = 0; quietSyncs = 0; lastSaved = 0; lastDeleted = 0
        savedAtSyncStart = 0; deletedAtSyncStart = 0
        postWriteEmptyWakes = 0; lastOwnWriteAt = nil
        quietObserversArmed = nil; quietFallbackTag = nil
    }

    /// The header lines, or nothing at all when Health sync never ran this session.
    ///
    /// Silent-when-unused matters: most logs come from people whose Health sync is off or unauthorized,
    /// and a line of zeros in every one of those would be noise that trains readers to skip the block.
    /// A foreground sync counts as running even without an observer wake, since it writes back too.
    static func summaryLines() -> [String] {
        guard wakes > 0 || syncs > 0 || saved > 0 || deleted > 0 else { return [] }
        let avg = syncs > 0 ? syncMillis / syncs : 0
        var lines = ["Health sync: wakes=\(wakes) synced=\(syncs) coalesced=\(coalesced) "
                + "empty=\(emptyWakes) postWriteEmpty=\(postWriteEmptyWakes) avgSyncMs=\(avg)",
                "Health writes: saved=\(saved) deleted=\(deleted) quietSyncs=\(quietSyncs) "
                + "lastSync=\(lastSaved)/\(lastDeleted)"]
        // LOCAL PATCH 274: the armed observer mode travels with the counters it explains. Silent when
        // the bridge never armed, so logs from Health-off installs are unchanged.
        //
        // LOCAL PATCH 280: `wakes` counts calls into our observer HANDLERS, not times iOS woke the app.
        // Background delivery is enabled per data TYPE, so with the predicate on, iOS may still wake
        // Kern for its own write and then filter the handler call out. The counters would fall while
        // the battery cost stayed. The line says so, so a falling `wakes` is never read as proof on its
        // own: the verdict for quiet observers is battery and MetricKit background time.
        if let armed = quietObserversArmed {
            var line = "Health observers: quietObservers=\(armed ? "on" : "off")"
            if let tag = quietFallbackTag { line += " fallback=\(tag)" }
            if armed { line += " (wakes = handler calls only; filtered wakes are not counted, judge by battery)" }
            lines.append(line)
        }
        return lines
    }
}
