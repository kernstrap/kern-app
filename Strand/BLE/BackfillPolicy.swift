import Foundation

/// What prompted a sync attempt. Mirrors WHOOP (15-min periodic floor + event-triggered "process now"
/// syncs + the strap's own prompt events + manual), adapted to iOS.
enum BackfillTrigger {
    case periodic      // the repeating timer while connected+bonded
    case connect       // a (re)connect / bond confirmation
    case foreground    // the app became active (scenePhase .active)
    case manual        // the user tapped "Sync now"
    case strap         // an incoming strap EVENT packet (WHOOP's HighFreqSyncPrompt analog)
    case autoContinue  // #364: an immediate back-to-back continuation of a deep oldest-first backlog,
                       // fired right after a 60s idle-cap exit while still connected. Like .manual it
                       // bypasses the floor (the whole point is to NOT wait the 15-min periodic floor) but
                       // it's separately bounded by BLEManager's consecutive-cap + trim spin-detector, so
                       // it can't loop forever the way an un-floored periodic could.
}

/// Pure rate-limiter for historical-offload kicks. No BLE/store deps. Floors match WHOOP
/// (observed: ~15-min periodic + expedited event syncs).
enum BackfillPolicy {
    static let periodicFloorSeconds: TimeInterval = 900   // 15 min
    static let eventFloorSeconds: TimeInterval = 90       // absorbs reconnect-flaps / event bursts
    static let emptyBackoffThreshold = 3                  // empties before the floor starts stretching
    static let maxEmptyBackoff: Double = 4                // cap → ~6-min event / 1-hr periodic floor

    /// `emptyStreak` = consecutive COMPLETED offloads that banked no sensor records (EmptySyncTracker).
    /// Past the threshold the AUTOMATIC triggers (.periodic/.strap) stretch their floor (each further
    /// empty doubles it, capped) so an off-wrist / not-banking strap that still emits EVENT packets every
    /// 90s isn't re-offloaded console-only every 90s, draining its battery and ours (#77/#120/#216).
    /// `.manual`/`.connect`/`.foreground` never back off, and the first real record resets the streak, so
    /// baseline cadence resumes instantly: a user- or connection-driven sync is never delayed.
    ///
    /// `clockUntrusted` = the strap's own RTC currently reads future-dated (#928: `BackfillContinuation
    /// .isFutureDatedNewest`). Such a strap still BANKS real rows every pass, so it never trips the
    /// `emptyStreak` backoff above, yet #1012 already refuses to chase that range past one pass per
    /// connection, so the recurring AUTOMATIC triggers get near-zero value from retrying it, at a real cost:
    /// each ~60s offload holds the link and blocks the WHOOP4 realtime-HR keep-alive re-arm (BLEManager
    /// `guard !backfilling`), so live HR lapses (#160: "HR not displaying while band is active" on a strap
    /// whose logs showed exactly this future-dated clock). So `.strap`/`.periodic` are SKIPPED ENTIRELY
    /// while the clock is untrusted: the per-connection `.connect` pass still runs, so a clock that later
    /// self-corrects is picked up on the next connection (or a manual sync). As with `emptyStreak`,
    /// `.connect`/`.foreground`/`.manual`/`.autoContinue` are never affected. `automaticFloorSeconds`
    /// carries the active Power saving cadence into BOTH automatic triggers. Stretching only the periodic
    /// timer lets pushed strap events bypass Low refresh / low-battery throttling through the 90 s event
    /// floor. Zero preserves normal event-driven syncing. Compose with the empty backoff using max, not
    /// multiplication; user and connection triggers keep their floors.
    static func shouldRun(trigger: BackfillTrigger, now: TimeInterval,
                          lastBackfillAt: TimeInterval?, emptyStreak: Int = 0,
                          clockUntrusted: Bool = false,
                          automaticFloorSeconds: TimeInterval = 0) -> Bool {
        guard let last = lastBackfillAt else { return true }
        let elapsed = now - last
        let backoff: Double = emptyStreak >= emptyBackoffThreshold
            ? min(pow(2.0, Double(emptyStreak - emptyBackoffThreshold + 1)), maxEmptyBackoff)
            : 1.0
        switch trigger {
        // .manual (user-tapped) and .autoContinue (#364 expedited backlog drain) always run. Both are
        // deliberately un-floored; .autoContinue's runaway protection lives in BLEManager's cap, not here.
        case .manual, .autoContinue: return true
        case .connect, .foreground:  return elapsed >= eventFloorSeconds
        // #160: a future-dated-clock strap's recurring automatic offloads are near-useless (#1012 won't
        // trust the range) but each holds the link ~60s and starves the WHOOP4 realtime-HR re-arm, so skip
        // them entirely, not just stretch the floor. The .connect pass above still re-checks the clock.
        case .strap:
            return !clockUntrusted && elapsed >= max(eventFloorSeconds * backoff, automaticFloorSeconds)
        case .periodic:
            return !clockUntrusted && elapsed >= max(periodicFloorSeconds * backoff, automaticFloorSeconds)
        }
    }

    /// Overnight trickle (quiet hours). LOCAL PATCH 270: while the local wall clock sits inside the app's
    /// quiet-hours window, DEFER the strap-driven automatic kicks, `.strap` (the strap's EVENT packets,
    /// which arrive roughly every 30 s and otherwise bank the live tail every ~2 min all night),
    /// `.connect` (a night reconnect), and (LOCAL PATCH 272) `.autoContinue` (the #364 back-to-back
    /// backlog re-kicks). Overnight nobody is waiting on a fast drain: the log-exporting phone ran 301
    /// auto-continues between 22:00 and 07:00, each a ~60 s offload plus its re-score, while the 15-min
    /// `.periodic` floor was ALREADY draining the same backlog. Deferring the re-kicks leaves that floor
    /// as the single overnight trickle; the first session ending past the window re-fires the chain at
    /// full speed. `.foreground` (the app was opened) and `.manual` (the user tapped Sync) are NEVER
    /// deferred: the moment the user wakes up and opens the app the full sync runs immediately.
    /// `powerSavingActive` exempts the deferral: the explicit Power saving levers already stretch the
    /// cadence, and on low battery banking data outranks saving radio. Window membership is the #927
    /// quiet-hours convention (ContinuousHrvSchedule.windowContains: minutes since LOCAL midnight,
    /// inclusive start, exclusive end, may wrap midnight). Swift-only: Kern builds no Android app, and
    /// patch 280 removed the unbuilt Kotlin mirror patch 270 had added.
    ///
    /// PATCH 272 CAVEAT: the CALLER must consult this BEFORE consuming the auto-continue budget.
    /// `BLEManager.maybeAutoContinueBackfill` increments `consecutiveAutoContinues` and logs
    /// "re-kicking" before calling `requestSync(.autoContinue)`; deferring inside `requestSync`
    /// instead would burn the per-connection cap of 24 on phantom re-kicks, and a cap-hit streak
    /// stays ENGAGED for the rest of the connection: latching auto-continue off past the window on
    /// a strap that stays linked all night. Hence the kick-site check.
    /// LOCAL PATCH 275: WHY a trigger is being deferred, so the log line can name the cause instead of
    /// blaming the clock for a deferral the user elected. `quietHours` = the wall clock is inside the
    /// quiet-hours window; `lowPowerSync` = the window is NOT active but the user's all-day Lab switch
    /// is on. When both apply, the window wins the name. It is the pre-existing, more specific cause
    /// and the line readers already know.
    enum QuietDeferReason: Equatable {
        case quietHours
        case lowPowerSync
    }

    /// The deferral decision WITH its cause. `deferForQuietHours` below is this minus the reason; the
    /// resolver in `BLEManager` uses the reason so the strap-log line attributes correctly.
    ///
    /// LOCAL PATCH 275: `allDayTrickle` is the user-elected "Low-power sync" Lab switch. It defers the
    /// same three strap-driven triggers at ANY hour and is deliberately NOT exempted by
    /// `powerSavingActive`: the quiet-hours window is automatic (nobody chose it this morning), so a
    /// power lever may override it to bank data on low battery, but the all-day switch IS the power
    /// choice, and letting an automatic threshold silently undo an explicit user election is the
    /// two-readouts-disagree shape. `.foreground` and `.manual` are never deferred by it either.
    static func quietDeferReason(trigger: BackfillTrigger, minuteOfDay: Int,
                                 startMin: Int, endMin: Int, powerSavingActive: Bool,
                                 allDayTrickle: Bool = false,
                                 sinceLastOffload: TimeInterval? = nil,
                                 trickleTickSeconds: TimeInterval = periodicFloorSeconds) -> QuietDeferReason? {
        guard trigger == .strap || trigger == .connect || trigger == .autoContinue else { return nil }
        // LOCAL PATCH (Kern 1.1.9): the trickle's 15-minute tick rides whichever wake arrives. The `.periodic`
        // timer only fires while the app is awake, and iOS suspends it between strap reconnects, so a whole
        // night could pass without a sync although the strap reconnected every 20 minutes. A
        // strap event or reconnect that comes 15 minutes or more after the last offload is that tick and
        // runs; `.autoContinue` keeps deferring, so the backlog still drains one pass per tick.
        // `sinceLastOffload == nil` (the caller did not say) keeps the old behaviour.
        // LOCAL PATCH (Kern 1.1.11): with the all-day switch on, the tick is the user's chosen interval
        // (`trickleTickSeconds`); the overnight window alone keeps the 15-minute floor.
        let tick = allDayTrickle ? trickleTickSeconds : periodicFloorSeconds
        if trigger != .autoContinue, let since = sinceLastOffload, since >= tick { return nil }
        if allDayTrickle {
            return ContinuousHrvSchedule.windowContains(minuteOfDay, startMin: startMin, endMin: endMin)
                ? .quietHours : .lowPowerSync
        }
        guard !powerSavingActive else { return nil }
        return ContinuousHrvSchedule.windowContains(minuteOfDay, startMin: startMin, endMin: endMin)
            ? .quietHours : nil
    }

    static func deferForQuietHours(trigger: BackfillTrigger, minuteOfDay: Int,
                                   startMin: Int, endMin: Int, powerSavingActive: Bool,
                                   allDayTrickle: Bool = false,
                                   sinceLastOffload: TimeInterval? = nil,
                                   trickleTickSeconds: TimeInterval = periodicFloorSeconds) -> Bool {
        quietDeferReason(trigger: trigger, minuteOfDay: minuteOfDay, startMin: startMin,
                         endMin: endMin, powerSavingActive: powerSavingActive,
                         allDayTrickle: allDayTrickle, sinceLastOffload: sinceLastOffload,
                         trickleTickSeconds: trickleTickSeconds) != nil
    }
}
