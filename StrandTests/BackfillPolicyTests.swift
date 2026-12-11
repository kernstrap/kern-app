import XCTest
import CryptoKit
@testable import Strand

/// `BackfillPolicy` rate-limiter, incl. the empty-streak backoff that stops an off-wrist / not-banking
/// strap from being re-offloaded every event floor (#77/#120/#216). Pure value logic, no CoreBluetooth seam.
final class BackfillPolicyTests: XCTestCase {
    private let fe = BackfillPolicy.eventFloorSeconds      // 90
    private let fp = BackfillPolicy.periodicFloorSeconds   // 900

    // Compiled from the production Swift helper with swiftc; Kotlin pins the same 5,760 outcomes.
    func testPowerSavingDecisionOracle() {
        let triggers: [BackfillTrigger] = [.periodic, .connect, .foreground, .manual, .strap, .autoContinue]
        let times: [Double] = [-1, 0, 89, 90, 479, 480, 899, 900, 1799, 1800, 2699, 2700, 3599, 3600, 7199, 7200]
        var bits = Data()
        for trigger in triggers {
            for last: Double? in [nil, 0] {
                for now in times {
                    for streak in [0, 2, 3, 4, 99] {
                        for untrusted in [false, true] {
                            for floor in [0.0, 2700.0, 3600.0] {
                                let run = BackfillPolicy.shouldRun(trigger: trigger, now: now,
                                    lastBackfillAt: last, emptyStreak: streak, clockUntrusted: untrusted,
                                    automaticFloorSeconds: floor)
                                bits.append(run ? 49 : 48)
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(bits.count, 5760)
        XCTAssertEqual(SHA256.hash(data: bits).map { String(format: "%02x", $0) }.joined(),
            "66d75a86f19bc42e51993cc47554f4cc514267e071953b79670a3b771c3766f9")
    }

    func testLowRefreshCannotBeBypassedByStrapEvents() {
        var last = 0.0
        var starts: [Int] = []
        for now in stride(from: 90, through: 7200, by: 90) {
            if BackfillPolicy.shouldRun(trigger: .strap, now: Double(now), lastBackfillAt: last,
                                        automaticFloorSeconds: 3600) {
                starts.append(now)
                last = Double(now)
            }
        }
        XCTAssertEqual(starts, [3600, 7200])
    }

    func testPowerSavingFloorsBothAutomaticTriggersAtTheBoundary() {
        for trigger in [BackfillTrigger.strap, .periodic] {
            for floor in [2700.0, 3600.0] {
                XCTAssertFalse(BackfillPolicy.shouldRun(trigger: trigger, now: floor - 1,
                    lastBackfillAt: 0, automaticFloorSeconds: floor))
                XCTAssertTrue(BackfillPolicy.shouldRun(trigger: trigger, now: floor,
                    lastBackfillAt: 0, automaticFloorSeconds: floor))
            }
        }
        // A manual sync becomes the new reference for subsequent automatic attempts too.
        XCTAssertTrue(BackfillPolicy.shouldRun(trigger: .manual, now: 600,
            lastBackfillAt: 0, automaticFloorSeconds: 3600))
        XCTAssertFalse(BackfillPolicy.shouldRun(trigger: .strap, now: 3600,
            lastBackfillAt: 600, automaticFloorSeconds: 3600))
        XCTAssertTrue(BackfillPolicy.shouldRun(trigger: .strap, now: 4200,
            lastBackfillAt: 600, automaticFloorSeconds: 3600))
    }

    func testPowerSavingNeverDelaysRecoveryOrAnActiveDrain() {
        for trigger in [BackfillTrigger.connect, .foreground, .manual, .autoContinue] {
            XCTAssertTrue(BackfillPolicy.shouldRun(trigger: trigger, now: 90,
                lastBackfillAt: 0, emptyStreak: 99, clockUntrusted: true, automaticFloorSeconds: 3600))
        }
        XCTAssertTrue(BackfillPolicy.shouldRun(trigger: .strap, now: 1,
            lastBackfillAt: nil, automaticFloorSeconds: 3600))
    }

    func testPowerSavingComposesWithEmptyBackoffAndUntrustedClock() {
        // Existing periodic backoff (3600 s) wins over low-battery saving (2700 s).
        XCTAssertFalse(BackfillPolicy.shouldRun(trigger: .periodic, now: 2700,
            lastBackfillAt: 0, emptyStreak: 5, automaticFloorSeconds: 2700))
        XCTAssertTrue(BackfillPolicy.shouldRun(trigger: .periodic, now: 3600,
            lastBackfillAt: 0, emptyStreak: 5, automaticFloorSeconds: 2700))
        // Hourly saving wins over the event backoff, without multiplying it to four hours.
        XCTAssertTrue(BackfillPolicy.shouldRun(trigger: .strap, now: 3600,
            lastBackfillAt: 0, emptyStreak: 99, automaticFloorSeconds: 3600))
        XCTAssertFalse(BackfillPolicy.shouldRun(trigger: .strap, now: 7200,
            lastBackfillAt: 0, clockUntrusted: true, automaticFloorSeconds: 3600))
    }

    func testFirstSyncAlwaysRuns() {
        XCTAssertTrue(BackfillPolicy.shouldRun(trigger: .periodic, now: 1000, lastBackfillAt: nil))
        XCTAssertTrue(BackfillPolicy.shouldRun(trigger: .strap, now: 1000, lastBackfillAt: nil))
    }

    func testManualAlwaysRunsRegardlessOfFloorOrStreak() {
        XCTAssertTrue(BackfillPolicy.shouldRun(trigger: .manual, now: 1000, lastBackfillAt: 999, emptyStreak: 99))
    }

    // #364: the expedited auto-continue is deliberately un-floored like .manual. It must run even
    // immediately after the previous backfill (a 60s session just ended). Its runaway protection lives in
    // BLEManager's consecutive-cap + trim spin-detector, NOT in this policy, so the floor must NOT block it.
    func testAutoContinueAlwaysRunsRegardlessOfFloorOrStreak() {
        XCTAssertTrue(BackfillPolicy.shouldRun(trigger: .autoContinue, now: 1000, lastBackfillAt: 999, emptyStreak: 99))
        XCTAssertTrue(BackfillPolicy.shouldRun(trigger: .autoContinue, now: 1000, lastBackfillAt: 1000))
    }

    func testBaselineFloors() {
        XCTAssertFalse(BackfillPolicy.shouldRun(trigger: .strap, now: 1000, lastBackfillAt: 1000 - fe + 1))
        XCTAssertTrue (BackfillPolicy.shouldRun(trigger: .strap, now: 1000, lastBackfillAt: 1000 - fe))
        XCTAssertFalse(BackfillPolicy.shouldRun(trigger: .periodic, now: 10000, lastBackfillAt: 10000 - fp + 1))
        XCTAssertTrue (BackfillPolicy.shouldRun(trigger: .periodic, now: 10000, lastBackfillAt: 10000 - fp))
    }

    func testEmptyStreakBacksOffStrap() {
        // 200s elapsed: passes at baseline (floor 90), blocked once the 4x cap applies (floor 360).
        let last = 1000.0 - 200
        XCTAssertTrue (BackfillPolicy.shouldRun(trigger: .strap, now: 1000, lastBackfillAt: last, emptyStreak: 0))
        XCTAssertFalse(BackfillPolicy.shouldRun(trigger: .strap, now: 1000, lastBackfillAt: last, emptyStreak: 5))
    }

    func testBackoffIsGraduatedThenCapped() {
        // streak 3 → 2x floor (180s): 100s elapsed passes at baseline, blocked at 2x.
        let last = 1000.0 - 100
        XCTAssertTrue (BackfillPolicy.shouldRun(trigger: .strap, now: 1000, lastBackfillAt: last, emptyStreak: 0))
        XCTAssertFalse(BackfillPolicy.shouldRun(trigger: .strap, now: 1000, lastBackfillAt: last, emptyStreak: 3))
        // cap holds: a huge streak never stretches beyond 4x (floor 360); 360s elapsed still passes.
        XCTAssertTrue (BackfillPolicy.shouldRun(trigger: .strap, now: 1000, lastBackfillAt: 1000 - fe * 4, emptyStreak: 99))
    }

    func testBackoffNeverDelaysConnectOrForeground() {
        let last = 1000 - fe   // exactly at the baseline event floor
        XCTAssertTrue(BackfillPolicy.shouldRun(trigger: .connect, now: 1000, lastBackfillAt: last, emptyStreak: 99))
        XCTAssertTrue(BackfillPolicy.shouldRun(trigger: .foreground, now: 1000, lastBackfillAt: last, emptyStreak: 99))
    }

    // MARK: - #160: future-dated clock backoff

    /// #160: a future-dated-clock strap's recurring automatic offloads are SKIPPED ENTIRELY (not just
    /// throttled): each ~60s offload starves the WHOOP4 realtime-HR re-arm, and #1012 won't trust the
    /// range anyway. `.strap` never runs while `clockUntrusted`, no matter how long since the last pass.
    func testClockUntrustedSkipsStrapEntirely() {
        // A huge elapsed that would trivially pass every floor: still skipped when the clock is untrusted.
        XCTAssertTrue (BackfillPolicy.shouldRun(trigger: .strap, now: 1_000_000, lastBackfillAt: 0,
                                                emptyStreak: 0, clockUntrusted: false))
        XCTAssertFalse(BackfillPolicy.shouldRun(trigger: .strap, now: 1_000_000, lastBackfillAt: 0,
                                                emptyStreak: 0, clockUntrusted: true))
    }

    func testClockUntrustedSkipsPeriodicEntirely() {
        XCTAssertTrue (BackfillPolicy.shouldRun(trigger: .periodic, now: 1_000_000, lastBackfillAt: 0,
                                                clockUntrusted: false))
        XCTAssertFalse(BackfillPolicy.shouldRun(trigger: .periodic, now: 1_000_000, lastBackfillAt: 0,
                                                clockUntrusted: true))
    }

    /// The skip is independent of `emptyStreak`: a clock-untrusted strap that is ALSO banking real rows
    /// (emptyStreak 0) is skipped just the same as one with a long empty streak.
    func testClockUntrustedSkipRegardlessOfEmptyStreak() {
        XCTAssertFalse(BackfillPolicy.shouldRun(trigger: .strap, now: 1_000_000, lastBackfillAt: 0,
                                                emptyStreak: 0, clockUntrusted: true))
        XCTAssertFalse(BackfillPolicy.shouldRun(trigger: .periodic, now: 1_000_000, lastBackfillAt: 0,
                                                emptyStreak: 99, clockUntrusted: true))
    }

    /// clockUntrusted must never delay a user- or connection-driven sync. The .connect pass is exactly
    /// how a self-corrected clock gets picked up again after the automatic triggers were skipped.
    func testClockUntrustedNeverDelaysConnectForegroundManualOrAutoContinue() {
        let last = 1000 - fe
        XCTAssertTrue(BackfillPolicy.shouldRun(trigger: .connect, now: 1000, lastBackfillAt: last, clockUntrusted: true))
        XCTAssertTrue(BackfillPolicy.shouldRun(trigger: .foreground, now: 1000, lastBackfillAt: last, clockUntrusted: true))
        XCTAssertTrue(BackfillPolicy.shouldRun(trigger: .manual, now: 1000, lastBackfillAt: 999, clockUntrusted: true))
        XCTAssertTrue(BackfillPolicy.shouldRun(trigger: .autoContinue, now: 1000, lastBackfillAt: 999, clockUntrusted: true))
    }

    // MARK: - LOCAL PATCH 270: quiet-hours overnight trickle (extended by LOCAL PATCH 272)

    /// In-window: the strap-driven automatic kicks defer, `.strap`, `.connect`, and (LOCAL PATCH 272)
    /// the #364 `.autoContinue` backlog re-kicks. The 15-min periodic floor keeps the overnight
    /// trickle, and .foreground (app opened) / .manual run immediately: waking up and opening the app
    /// syncs at once. Patch 270 deferred strap/connect ONLY; the log-exporting phone then ran 301
    /// auto-continues between 22:00 and 07:00 while the periodic floor was already draining the same
    /// backlog, so the re-kicks joined the trickle. (This fork does not mirror the Kotlin twin: parity
    /// retired, see docs/fork/AGENT_RULES.md.)
    func testQuietHoursDefersStrapConnectAndAutoContinue() {
        // Default window 22:00 → 07:00 (wraps midnight).
        let (s, e) = (22 * 60, 7 * 60)
        XCTAssertTrue (BackfillPolicy.deferForQuietHours(trigger: .strap, minuteOfDay: 23 * 60, startMin: s, endMin: e, powerSavingActive: false))
        XCTAssertTrue (BackfillPolicy.deferForQuietHours(trigger: .strap, minuteOfDay: 2 * 60, startMin: s, endMin: e, powerSavingActive: false))
        XCTAssertTrue (BackfillPolicy.deferForQuietHours(trigger: .connect, minuteOfDay: 23 * 60, startMin: s, endMin: e, powerSavingActive: false))
        XCTAssertTrue (BackfillPolicy.deferForQuietHours(trigger: .autoContinue, minuteOfDay: 23 * 60, startMin: s, endMin: e, powerSavingActive: false))
        XCTAssertTrue (BackfillPolicy.deferForQuietHours(trigger: .autoContinue, minuteOfDay: 2 * 60, startMin: s, endMin: e, powerSavingActive: false))
        // The other three triggers never defer, in-window or out.
        for trigger in [BackfillTrigger.periodic, .foreground, .manual] {
            XCTAssertFalse(BackfillPolicy.deferForQuietHours(trigger: trigger, minuteOfDay: 23 * 60, startMin: s, endMin: e, powerSavingActive: false))
            XCTAssertFalse(BackfillPolicy.deferForQuietHours(trigger: trigger, minuteOfDay: 12 * 60, startMin: s, endMin: e, powerSavingActive: false))
        }
        // Out of window: nothing defers (inclusive start / exclusive end, byte-identical to windowContains).
        XCTAssertFalse(BackfillPolicy.deferForQuietHours(trigger: .strap, minuteOfDay: 21 * 60 + 59, startMin: s, endMin: e, powerSavingActive: false))
        XCTAssertFalse(BackfillPolicy.deferForQuietHours(trigger: .strap, minuteOfDay: 12 * 60, startMin: s, endMin: e, powerSavingActive: false))
        XCTAssertFalse(BackfillPolicy.deferForQuietHours(trigger: .autoContinue, minuteOfDay: 12 * 60, startMin: s, endMin: e, powerSavingActive: false))
        XCTAssertFalse(BackfillPolicy.deferForQuietHours(trigger: .autoContinue, minuteOfDay: 7 * 60, startMin: s, endMin: e, powerSavingActive: false))       // end exclusive
        XCTAssertTrue (BackfillPolicy.deferForQuietHours(trigger: .strap, minuteOfDay: 22 * 60, startMin: s, endMin: e, powerSavingActive: false))     // start inclusive
        XCTAssertFalse(BackfillPolicy.deferForQuietHours(trigger: .strap, minuteOfDay: 7 * 60, startMin: s, endMin: e, powerSavingActive: false))      // end exclusive
        XCTAssertTrue (BackfillPolicy.deferForQuietHours(trigger: .strap, minuteOfDay: 7 * 60 - 1, startMin: s, endMin: e, powerSavingActive: false))
        // A plain (non-wrapping) daytime window uses the same membership.
        XCTAssertTrue (BackfillPolicy.deferForQuietHours(trigger: .strap, minuteOfDay: 12 * 60, startMin: 9 * 60, endMin: 17 * 60, powerSavingActive: false))
        XCTAssertFalse(BackfillPolicy.deferForQuietHours(trigger: .strap, minuteOfDay: 18 * 60, startMin: 9 * 60, endMin: 17 * 60, powerSavingActive: false))
        XCTAssertTrue (BackfillPolicy.deferForQuietHours(trigger: .autoContinue, minuteOfDay: 12 * 60, startMin: 9 * 60, endMin: 17 * 60, powerSavingActive: false))
    }

    /// Power saving exempts the deferral: the explicit levers already stretch the cadence, and on low
    /// battery banking data outranks saving radio.
    func testQuietHoursDeferralExemptUnderPowerSaving() {
        XCTAssertFalse(BackfillPolicy.deferForQuietHours(trigger: .strap, minuteOfDay: 23 * 60,
            startMin: 22 * 60, endMin: 7 * 60, powerSavingActive: true))
        XCTAssertFalse(BackfillPolicy.deferForQuietHours(trigger: .connect, minuteOfDay: 2 * 60,
            startMin: 22 * 60, endMin: 7 * 60, powerSavingActive: true))
        XCTAssertFalse(BackfillPolicy.deferForQuietHours(trigger: .autoContinue, minuteOfDay: 2 * 60,
            startMin: 22 * 60, endMin: 7 * 60, powerSavingActive: true))
    }

    // MARK: - LOCAL PATCH 275: all-day low-power sync trickle

    /// The user-elected all-day switch defers the SAME three strap-driven triggers at ANY hour, and
    /// `deferForQuietHours` with `allDayTrickle: true` stays in lockstep with the reason resolver
    /// (one decision, two faces: the resolver names the cause for the log, the Bool gates the kick).
    func testLowPowerSyncDefersStrapConnectAndAutoContinueAllDay() {
        let (s, e) = (22 * 60, 7 * 60)
        for trigger in [BackfillTrigger.strap, .connect, .autoContinue] {
            XCTAssertTrue (BackfillPolicy.deferForQuietHours(trigger: trigger, minuteOfDay: 12 * 60,
                startMin: s, endMin: e, powerSavingActive: false, allDayTrickle: true))
            XCTAssertEqual(BackfillPolicy.quietDeferReason(trigger: trigger, minuteOfDay: 12 * 60,
                startMin: s, endMin: e, powerSavingActive: false, allDayTrickle: true),
                .lowPowerSync)
        }
        // .foreground and .manual never defer, whatever the switch says: opening the app or tapping
        // Sync now is the user asking for data NOW, inside the trickle or not.
        for trigger in [BackfillTrigger.periodic, .foreground, .manual] {
            XCTAssertFalse(BackfillPolicy.deferForQuietHours(trigger: trigger, minuteOfDay: 12 * 60,
                startMin: s, endMin: e, powerSavingActive: false, allDayTrickle: true))
            XCTAssertNil(BackfillPolicy.quietDeferReason(trigger: trigger, minuteOfDay: 12 * 60,
                startMin: s, endMin: e, powerSavingActive: false, allDayTrickle: true))
        }
        // Default off: daytime behaves exactly as before patch 275 (nothing defers out of window).
        XCTAssertFalse(BackfillPolicy.deferForQuietHours(trigger: .strap, minuteOfDay: 12 * 60,
            startMin: s, endMin: e, powerSavingActive: false))
        XCTAssertNil(BackfillPolicy.quietDeferReason(trigger: .strap, minuteOfDay: 12 * 60,
            startMin: s, endMin: e, powerSavingActive: false))
    }

    /// LOCAL PATCH (Kern 1.1.9): a strap event or reconnect 15 minutes or more after the last offload IS the
    /// trickle's tick and runs, in the window and all day; sooner ones and the auto-continue re-kicks defer.
    func testTrickleTickRidesALateEnoughWake() {
        let (s, e) = (22 * 60, 7 * 60)
        for trigger in [BackfillTrigger.strap, .connect] {
            XCTAssertNil(BackfillPolicy.quietDeferReason(trigger: trigger, minuteOfDay: 3 * 60,
                startMin: s, endMin: e, powerSavingActive: false, allDayTrickle: true, sinceLastOffload: 20 * 60))
            XCTAssertNil(BackfillPolicy.quietDeferReason(trigger: trigger, minuteOfDay: 12 * 60,
                startMin: s, endMin: e, powerSavingActive: false, allDayTrickle: true, sinceLastOffload: 15 * 60))
            XCTAssertEqual(BackfillPolicy.quietDeferReason(trigger: trigger, minuteOfDay: 3 * 60,
                startMin: s, endMin: e, powerSavingActive: false, allDayTrickle: true, sinceLastOffload: 5 * 60), .quietHours)
        }
        XCTAssertEqual(BackfillPolicy.quietDeferReason(trigger: .autoContinue, minuteOfDay: 12 * 60,
            startMin: s, endMin: e, powerSavingActive: false, allDayTrickle: true, sinceLastOffload: 60 * 60), .lowPowerSync)
    }

    /// Inside the window the CLOCK still wins the name (quiet hours is the pre-existing, more specific
    /// cause and the log line readers already know) while the deferral itself happens either way. With
    /// the switch off, in-window deferral keeps the `.quietHours` cause.
    func testLowPowerSyncReasonYieldsToQuietHoursInWindow() {
        let (s, e) = (22 * 60, 7 * 60)
        XCTAssertEqual(BackfillPolicy.quietDeferReason(trigger: .strap, minuteOfDay: 23 * 60,
            startMin: s, endMin: e, powerSavingActive: false, allDayTrickle: true), .quietHours)
        XCTAssertEqual(BackfillPolicy.quietDeferReason(trigger: .strap, minuteOfDay: 23 * 60,
            startMin: s, endMin: e, powerSavingActive: false, allDayTrickle: false), .quietHours)
    }

    /// Deliberate asymmetry, pinned: the all-day switch is NOT exempted by a power-saving lever. The
    /// quiet-hours WINDOW is automatic (nobody chose it this morning), so a lever may override it to
    /// bank data, but the switch IS the power choice, and an automatic threshold silently undoing an
    /// explicit user election is the two-readouts-disagree shape.
    func testLowPowerSyncNotExemptUnderPowerSaving() {
        XCTAssertTrue(BackfillPolicy.deferForQuietHours(trigger: .strap, minuteOfDay: 12 * 60,
            startMin: 22 * 60, endMin: 7 * 60, powerSavingActive: true, allDayTrickle: true))
        XCTAssertEqual(BackfillPolicy.quietDeferReason(trigger: .strap, minuteOfDay: 12 * 60,
            startMin: 22 * 60, endMin: 7 * 60, powerSavingActive: true, allDayTrickle: true),
            .lowPowerSync)
    }

    /// LOCAL PATCH 280: the export header names the low-power switch state.
    func testLowPowerSyncHeaderLine() {
        XCTAssertEqual(LowPowerSyncPrefs.summaryLine(enabled: true, minutes: 30), "Low-power sync: on, every 30 min (at export)")   // LOCAL PATCH (Kern 1.1.11)
        XCTAssertEqual(LowPowerSyncPrefs.summaryLine(enabled: false), "Low-power sync: off (at export)")
    }

    /// LOCAL PATCH (Kern 1.1.11): the Low-power sync interval is the user's choice (15, 30 or 60 min, default 30),
    /// and a strap wake only becomes the trickle's tick once that much time has passed.
    func testLowPowerIntervalChoiceSetsTheTick() {
        XCTAssertEqual(LowPowerSyncPrefs.intervalMinutes(stored: nil), 30)
        XCTAssertEqual(LowPowerSyncPrefs.intervalMinutes(stored: 15), 15)
        XCTAssertEqual(LowPowerSyncPrefs.intervalMinutes(stored: 60), 60)
        XCTAssertEqual(LowPowerSyncPrefs.intervalMinutes(stored: 7), 30)
        func reason(_ since: TimeInterval, tick: TimeInterval, allDay: Bool = true) -> BackfillPolicy.QuietDeferReason? {
            BackfillPolicy.quietDeferReason(trigger: .strap, minuteOfDay: 12 * 60, startMin: 22 * 60, endMin: 7 * 60,
                                            powerSavingActive: false, allDayTrickle: allDay,
                                            sinceLastOffload: since, trickleTickSeconds: tick)
        }
        XCTAssertEqual(reason(20 * 60, tick: 30 * 60), .lowPowerSync)   // 20 min in, 30-min choice: wait
        XCTAssertNil(reason(31 * 60, tick: 30 * 60))                    // past it: this wake is the tick
        XCTAssertNil(reason(16 * 60, tick: 15 * 60))
        XCTAssertEqual(reason(45 * 60, tick: 60 * 60), .lowPowerSync)
        // Overnight with the switch off, the quiet window keeps its 15-minute tick whatever is chosen.
        XCTAssertNil(BackfillPolicy.quietDeferReason(trigger: .strap, minuteOfDay: 2 * 60, startMin: 22 * 60, endMin: 7 * 60,
                                                     powerSavingActive: false, allDayTrickle: false,
                                                     sinceLastOffload: 16 * 60, trickleTickSeconds: 60 * 60))
        // The periodic floor follows the chosen interval when it is passed as the automatic floor.
        XCTAssertFalse(BackfillPolicy.shouldRun(trigger: .periodic, now: 1_000 + 20 * 60, lastBackfillAt: 1_000,
                                                automaticFloorSeconds: 30 * 60))
        XCTAssertTrue(BackfillPolicy.shouldRun(trigger: .periodic, now: 1_000 + 30 * 60, lastBackfillAt: 1_000,
                                               automaticFloorSeconds: 30 * 60))
    }
}
