import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

// LOCAL PATCH: the Statement screen layer.

/// Everything the Statement screens show about today, read once from the existing data layer.
/// Nothing here computes a health figure; each value comes from the resolver the old screens use.
struct StatementDay {
    var loaded = false
    /// False when this is an earlier day chosen with the date control. `now` is then that day's last second.
    var isToday = true
    var now = Date()
    var dayStart = Calendar.current.startOfDay(for: Date())

    var charge: Double?
    /// Set when the Charge shown belongs to an earlier night; must be shown beside it.
    var chargeCaption: String?
    /// Stored 0 to 100; format with the wearer's effort scale.
    var effort: Double?
    var rest: Double?

    var active: Double?
    var resting: Double?
    var total: Double?
    var energySource: String?
    var energySummary: DailyEnergySummary?
    /// Active kcal per local hour, 24 slots, with the Apple Watch calibration factor applied.
    var hourly = [Double](repeating: 0, count: 24)

    var hr: [HRBucket] = []
    var restingHr: Int?
    var hrv: Double?
    var spo2: Double?
    var resp: Double?
    var skinTempC: Double?
    /// The day the vitals above were measured on ("yyyy-MM-dd").
    var vitalsDay: String?

    var night: Night?
    var nightCount = 0
    /// LOCAL PATCH: today's night may still be going on, so its figures are not final
    /// (`SleepWindowSettledness.nightStillOpen`, or the data stopping at its end).
    var nightOpen = false

    /// Last night's vitals from the resolver the Health screen uses, with their history and baseline state.
    var vitals: [BodyVitalReading] = []
    var steps: Int?
    var stepsSource: String?
    /// LOCAL PATCH 196: Live Steps may be added to `steps` on the live display: the day is today and its count is
    /// the strap's (or there is none yet). A count from the phone is shown as it is.
    var stepsLiveEligible = false
    /// LOCAL PATCH 196: time of the newest stored history step sample; live steps count only after it.
    var stepsStoredThroughTs: Int?
    /// The strap's own steps per local hour, 24 slots.
    var stepsHourly = [Int](repeating: 0, count: 24)

    /// LOCAL PATCH: the day's Move, Exercise and Stand (`ActivityRings`).
    var rings: ActivityRings.Result?

    /// How many days before today this day is.
    var daysBack: Int {
        let calendar = Calendar.current
        return max(0, calendar.dateComponents([.day], from: dayStart, to: calendar.startOfDay(for: Date())).day ?? 0)
    }

    /// The part of a daily series that lies in the `days` days ending on this day, so a chart under an
    /// earlier day ends on that day and not on today.
    func ending(_ rows: [(day: String, value: Double)], days: Int) -> [(day: String, value: Double)] {
        let to = Repository.localDayKey(now)
        // LOCAL PATCH 202: `days` days with the shown one among them ("30 days" drew 31, 32 across a clock change).
        let from = KernDayWindow.firstKey(endingOn: to, count: days)
        return rows.filter { $0.day >= from && $0.day <= to }
    }

    var nowHour: Double { hour(of: now) }

    func hour(of date: Date) -> Double { date.timeIntervalSince(dayStart) / 3600 }

    var hrLow: Int? { hr.map(\.minBpm).min().map { Int($0.rounded()) } }
    var hrHigh: Int? { hr.map(\.maxBpm).max().map { Int($0.rounded()) } }
    /// LOCAL PATCH: the newest minute of heart rate the strap has synced, and when that minute ended.
    /// The day's curve is drawn in five-minute averages stamped with their start, so its last point
    /// reads as up to ten minutes old the moment it arrives.
    var newestBpm: Int?
    var newestAt: Date?
    var latestHr: Int? { newestBpm ?? hr.last.map { Int($0.bpm.rounded()) } }

    static func sourceName(_ source: EnergySource) -> String {
        switch source {
        case .appleSplit: return "Apple Health"
        case .strapWornTime: return "Strap"
        case .mixed: return "Strap and model"
        case .stepsEstimate: return "Estimated from steps"
        default: return "Modelled"
        }
    }

    /// Where in the Sleep screen's list of nights (newest first) the night that ended on `wakeDay` is.
    static func nightOffset(wakeDay: String, groups: [[CachedSleepSession]]) -> Int? {
        groups.firstIndex { group in
            guard let end = group.map(\.endTs).max() else { return false }
            return Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(end))) == wakeDay
        }
    }

    /// LOCAL PATCH 242: when a page's load last rebuilt today's energy model, so loads in quick succession (Home,
    /// a tab, the day before read ahead, a refresh) rebuild it once.
    @MainActor private static var lastEnergyRefresh = Date.distantPast

    @MainActor
    static func energyRefreshDue(now: Date) -> Bool {
        guard now.timeIntervalSince(lastEnergyRefresh) >= 300 || now < lastEnergyRefresh else { return false }
        lastEnergyRefresh = now
        return true
    }

    /// LOCAL PATCH: today's Effort as Today shows it (live, else today's stored row). One reader, so the
    /// sleep need's effort part (`KernNeed.tonight`) reads the same figure as the Effort ring.
    @MainActor
    static func liveEffort(repo: Repository, profile: ProfileStore, now: Date = Date()) async -> Double? {
        let todayKey = Repository.logicalDayKey(now)
        let display = repo.today ?? repo.days.last(where: { $0.day == todayKey })
        let live = await LiveEffort.today(repo: repo, profile: profile, restingHr: display?.restingHr)
        return StrainScorer.effectiveEffort(live: live, stored: display?.day == todayKey ? display?.strain : nil)
    }

    /// LOCAL PATCH 127: the one vitals resolver for Summary, Vitals and Sleep. `now` picks the logical day.
    @MainActor
    static func vitals(repo: Repository, now: Date) async -> [BodyVitalReading] {
        let candidates = await repo.exploreSeries(key: "spo2_candidate", source: Repository.whoopSource, days: 30)
        let overCount = await repo.exploreSeries(key: "hrv_rr_overcount", source: Repository.whoopSource, days: 14)
        return vitals(rows: repo.vitalMetricRows, now: now,
                      spo2CandidateByDay: Dictionary(candidates.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last }),
                      hrvOverCountByDay: Dictionary(overCount.map { ($0.day, $0.value) }, uniquingKeysWith: { first, _ in first }))
    }

    /// LOCAL PATCH 129: the same resolver over rows already in hand, so the Vitals history (one pass per
    /// night) reads every night exactly the way the D view and the Sleep tab read one.
    static func vitals(rows: [SourcedDailyMetric], now: Date,
                       spo2CandidateByDay: [String: Double] = [:],
                       hrvOverCountByDay: [String: Double] = [:]) -> [BodyVitalReading] {
        let defaults = UserDefaults.standard
        let unitSystem = UnitSystem(rawValue: defaults.string(forKey: UnitPrefs.systemKey) ?? "") ?? .metric
        return BodyVitalSigns.readings(
            sourceRows: rows,
            temperatureUnit: UnitPrefs.resolveTemperature(system: unitSystem,
                                                          override: defaults.string(forKey: UnitPrefs.temperatureKey) ?? ""),
            now: now,
            spo2CandidateByDay: spo2CandidateByDay,
            hrvOverCountByDay: hrvOverCountByDay,
            skinTempPreferred: SkinTempDisplay.Kind(rawValue: defaults.string(forKey: UnitPrefs.skinTempDisplayKey) ?? "") ?? .absolute)
            // LOCAL PATCH: "Raw SpO2" is the WHOOP 4.0's red and infrared sensor counts. A 5.0/MG does not
            // send them, so on this strap the row could only ever say that nothing was decoded.
            .filter { !($0.key == "spo2raw" && $0.value == nil) }
    }

    @MainActor
    static func load(repo: Repository, profile: ProfileStore, sleepStore: SleepPresentationStore,
                     hrBucketSeconds: Int = 300, previous: StatementDay? = nil,
                     date: Date? = nil) async -> StatementDay {
        var day = StatementDay()
        // LOCAL PATCH: `date` asks for an earlier day. Every figure below is then read for that day from
        // what is stored, with nothing carried over from another day and nothing live.
        let calendar = Calendar.current
        let realNow = Date()
        let realStart = calendar.startOfDay(for: realNow)
        let chosenStart = date.map { calendar.startOfDay(for: $0) }
        let past = chosenStart.map { $0 < realStart } ?? false
        let now: Date
        if past, let chosenStart, let next = calendar.date(byAdding: .day, value: 1, to: chosenStart) {
            now = next.addingTimeInterval(-1)
        } else {
            now = realNow
        }
        day.isToday = !past
        day.now = now
        day.dayStart = calendar.startOfDay(for: now)
        let back = max(0, calendar.dateComponents([.day], from: day.dayStart, to: realStart).day ?? 0)

        // Scores: the same resolvers the old Today uses, so a carried or calibrating score reads the same.
        let days = repo.days
        let todayKey = past ? Repository.localDayKey(now) : Repository.logicalDayKey(now)
        let display = past ? days.last(where: { $0.day == todayKey })
            : (repo.today ?? days.last(where: { $0.day == todayKey }))
        let charge = ChargeDisplay.resolve(days: days, displayDay: display, selectedDayKey: todayKey, isToday: !past)
        day.charge = charge.pct
        // A carried score names its night; a calibrating one says how far along it is ("1 of 4 nights").
        day.chargeCaption = charge.carriedCaption ?? charge.emptyRingLines.map { "\($0.title) · \($0.subtitle) nights" }
        // LOCAL PATCH 194: a carried Charge names its night as the heart figures beside it do ("Night into
        // 4 Dec"). The original caption says "Last night · 4 Dec" for any night up to two days back, which on
        // 6 Dec is not last night, and stood next to "Night into 4 Dec" on the same sheet.
        if case .carried = charge, let prior = days.last(where: { $0.recovery != nil && $0.day < todayKey })?.day {
            day.chargeCaption = "Night into \(SleepModel.shortDayLabel(prior))"
        }
        // LOCAL PATCH 249: between midnight and 04:00 the logical day is still yesterday, so its scored Charge
        // came up under the new date as if it were today's. It is yesterday's night, and says so, the same way a
        // carried one does; the caption also keeps the Strain target from being set off it.
        if !past, case .scored = charge, todayKey != Repository.localDayKey(now) {
            day.chargeCaption = "Night into \(SleepModel.shortDayLabel(todayKey))"
        }
        let restSeries = await repo.exploreSeries(key: "sleep_performance", source: Repository.whoopSource, days: 30 + back)
        let restByDay = Dictionary(restSeries.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last })
        day.rest = DashboardRestScore.value(day: todayKey, days: days, importedSleep: repo.importedSleep,
                                            restTraits: repo.restTraits)
            ?? (past ? restByDay[todayKey]
                : TodayView.freshRestScore(todayValue: display.flatMap { restByDay[$0.day] },
                                           lastDay: restSeries.last?.day, lastValue: restSeries.last?.value,
                                           isTodaySelected: true, todayKey: todayKey))
        if past {
            day.effort = display?.strain
        } else {
            day.effort = await liveEffort(repo: repo, profile: profile, now: realNow)   // LOCAL PATCH: shared reader
        }

        // Vitals: the latest night that has them.
        // Today's own row first; the carried earlier night only fills what today lacks.
        let carried = past ? nil : Repository.lastVitalsDay(days: days, now: now)
        let ownVitals = display.flatMap { $0.restingHr != nil || $0.avgHrv != nil || $0.respRateBpm != nil ? $0 : nil }
        let vitals = ownVitals ?? carried
        day.restingHr = vitals?.restingHr
        day.hrv = vitals?.avgHrv
        day.resp = vitals?.respRateBpm
        day.skinTempC = vitals?.skinTempC
        day.vitalsDay = vitals?.day
        day.spo2 = vitals?.spo2Pct
            ?? (past ? nil : Repository.lastSpo2Day(days: days, todayKey: max(todayKey, Repository.localDayKey(now)))?.spo2Pct)

        // Energy: the summary the Energy screen has always shown, plus the stored hourly rows.
        let analyticsProfile = Repository.analyticsProfile(profile)
        let localKey = Repository.localDayKey(now)
        let daySummary: DailyEnergySummary?
        if past {
            daySummary = await repo.energySummaries(days: back + 2, profile: analyticsProfile).last(where: { $0.day == localKey })
        } else {
            // LOCAL PATCH 242: at most every five minutes. Each refresh re-prices and saves the day, and the save
            // redraws every page that watches the repository. The refresh after each strap offload and the daily
            // repair in `energySummaries` keep it current in between.
            if Self.energyRefreshDue(now: realNow) {
                await repo.refreshWhoopEnergyModel(days: 1, profile: analyticsProfile)
            }
            daySummary = await repo.todayEnergy(profile: analyticsProfile)
        }
        if let summary = daySummary {
            day.active = summary.activeBurnedSoFar
            day.resting = summary.basalBurnedSoFar
            // The total is the sum of the two rounded parts shown beside it, so the statement always adds up.
            // LOCAL PATCH 147: resting + active only, as Apple counts it. The modelled digestion line
            // (a ninth of the two) is gone: nothing measures it, and it made the total read high.
            if let active = summary.activeBurnedSoFar, let resting = summary.basalBurnedSoFar {
                day.total = active.rounded() + resting.rounded()
            } else {
                day.total = summary.totalBurnedSoFar
            }
            day.energySource = sourceName(summary.source)
            day.energySummary = summary
        }
        let calibration = await repo.energyCalibrationState()
        let factor = calibration.status == .active ? (calibration.factor ?? 1) : 1
        if let store = await repo.storeHandle(),
           let rows = try? await store.whoopEnergyHours(deviceId: repo.deviceId, from: localKey, to: localKey) {
            for row in rows where day.hourly.indices.contains(row.hour) {
                day.hourly[row.hour] = row.activeKcal * factor
            }
        }

        // Heart rate since local midnight.
        day.hr = await repo.hrBuckets(from: Int(day.dayStart.timeIntervalSince1970),
                                      to: Int(now.timeIntervalSince1970), bucketSeconds: hrBucketSeconds)

        if !past {
            let from = Int(now.timeIntervalSince1970) - 1_800
            if let minute = await repo.hrBuckets(from: max(from, Int(day.dayStart.timeIntervalSince1970)),
                                                 to: Int(now.timeIntervalSince1970), bucketSeconds: 60).last {
                day.newestBpm = Int(minute.bpm.rounded())
                day.newestAt = min(now, Date(timeIntervalSince1970: TimeInterval(minute.ts + 60)))
            }
        }

        // Last night.
        let revision = SleepPresentationRevision(repo: repo)
        if let presentation = try? await sleepStore.presentation(repo: repo, revision: revision) {
            day.nightCount = presentation.groups.count
            if past {
                if let offset = nightOffset(wakeDay: localKey, groups: presentation.groups) {
                    day.night = try? await sleepStore.night(offset: offset, presentation: presentation, repo: repo,
                                                            revision: revision)
                }
            } else {
                day.night = presentation.model?.night
                // LOCAL PATCH: today's night is the one that ended today. After midnight and before the
                // next sleep there is none yet, and the last one belongs to yesterday, where the date
                // control shows it. Without this, Today went on showing yesterday's night and its score
                // beside energy and heart rate that had already started the new day.
                if let night = day.night,
                   Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(night.session.endTs))) != localKey {
                    day.night = nil
                    day.rest = nil
                }
            }
        }
        // LOCAL PATCH: a night read while the wearer is still asleep must not pass for a finished one.
        // LOCAL PATCH 181: a night the wearer corrected or confirmed is final whatever the data says, and a
        // strap silent since the wake leaves the night open for `openLimitSeconds` at most, not all day.
        if !past, let night = day.night, !night.session.userEdited,
           !SettledNight.confirmedStarts.contains(where: {
               abs($0 - night.session.effectiveStartTs) <= SettledNight.boundTolerance
           }) {
            let lastHr = await repo.latestHRSampleTs()
            let nowTs = Int(realNow.timeIntervalSince1970)
            let recent = nowTs - night.session.endTs < SleepWindowSettledness.openLimitSeconds
            day.nightOpen = SleepWindowSettledness.nightStillOpen(sessionEndTs: night.session.endTs,
                                                                  lastHrSampleTs: lastHr, nowTs: nowTs)
                || (recent && SleepWindowSettledness.verdict(sessionEndTs: night.session.endTs, lastHrSampleTs: lastHr,
                                                             nowTs: nowTs, habitualWakeSec: nil,
                                                             offsetSec: TimeZone.current.secondsFromGMT()) == .awaitingSync)
        }
        // LOCAL PATCH 119: the same answer for the screens that have no StatementDay (KernNightOpen).
        if !past {
            let openEnd = day.nightOpen ? day.night?.session.endTs : nil
            await MainActor.run { KernNightOpen.shared.update(openEndTs: openEnd) }
        }
        // LOCAL PATCH: when the day's own Rest resolver has nothing (a night just corrected by hand, for
        // one), fall back to the score stored for the night's wake day, the figure the Sleep tile prints.
        if day.rest == nil, let night = day.night {
            day.rest = restByDay[Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(night.session.endTs)))]
        }

        // LOCAL PATCH: a Rest score belongs to a night. With no night that ended on this day there is
        // none, whatever the app's own "day runs until you sleep" resolver carried over.
        if day.night == nil { day.rest = nil }

        // LOCAL PATCH: the night's score is the Apple-style one (`KernSleepScore`), here as on the Sleep
        // page, so the ring, the chip, the widgets and the dashboard all carry the same figure.
        if let night = day.night {
            await KernSleepScore.shared.refresh()
            day.rest = Double(KernSleepScore.shared.result(for: night).total)
        }

        // Vitals with history and baseline state, resolved exactly as the Health screen resolves them.
        // LOCAL PATCH 127: moved into `vitals(repo:now:)` so the Sleep page reads them through the same funnel.
        day.vitals = await StatementDay.vitals(repo: repo, now: now)

        let steps = await repo.resolvedSteps(from: localKey, to: localKey)
        if let point = steps.points.last(where: { $0.day == localKey }) {
            day.steps = Int(point.value.rounded())
            day.stepsSource = TodayView.provenanceDisplayLabel(rawSource: point.source, deviceId: repo.deviceId)
        }
        // LOCAL PATCH 196: what the live display needs to add Live Steps without counting anything twice.
        if !past {
            let phone: Set<String> = [MetricResolver.appleHealthSource, MetricResolver.healthConnectSource]
            day.stepsLiveEligible = steps.points.last(where: { $0.day == localKey }).map { !phone.contains($0.source) } ?? true
            if let raw = await repo.storeHandle() {
                day.stepsStoredThroughTs = (try? await raw.stepSampleBefore(deviceId: repo.deviceId,
                                                                           before: Int(now.timeIntervalSince1970) + 1))?.ts
            }
        }

        let startTs = Int(day.dayStart.timeIntervalSince1970)
        let byHour = await repo.strapStepsByHour(from: startTs, to: past ? startTs + 86_400 : Int(now.timeIntervalSince1970))
        for (hourStart, count) in byHour {
            let slot = (hourStart - startTs) / 3_600
            if day.stepsHourly.indices.contains(slot) { day.stepsHourly[slot] = count }
        }

        // LOCAL PATCH: the three rings, from the day's active energy, each minute's pulse and the hourly steps.
        let minutes = await repo.hrBuckets(from: startTs, to: past ? startTs + 86_400 : Int(now.timeIntervalSince1970),
                                           bucketSeconds: 60)
        day.rings = ActivityRings.compute(activeKcal: day.active, minuteBpm: minutes.map(\.bpm), maxHr: profile.hrMax,
                                          restingHr: day.restingHr, stepsByHour: day.stepsHourly, goals: KernRingGoals.current)

        // A reload that runs while the store is mid-refresh can come back with gaps. On the same day,
        // a figure the screen was already showing stays until a new one replaces it, so a pull to
        // refresh never empties the rings on its way to the fresh values.
        if let previous, previous.loaded, previous.dayStart == day.dayStart {
            // LOCAL PATCH 249: Charge and its caption travel together. Taken one by one, a caption from before
            // the night was scored ("Night into …") outlived the score that replaced it.
            if day.charge == nil, day.chargeCaption == nil {
                day.charge = previous.charge
                day.chargeCaption = previous.chargeCaption
            }
            day.effort = day.effort ?? previous.effort
            day.rest = day.rest ?? previous.rest
            day.active = day.active ?? previous.active
            day.resting = day.resting ?? previous.resting
            day.total = day.total ?? previous.total
            day.energySource = day.energySource ?? previous.energySource
            day.energySummary = day.energySummary ?? previous.energySummary
            if day.hourly.allSatisfy({ $0 == 0 }) { day.hourly = previous.hourly }
            if day.hr.isEmpty { day.hr = previous.hr }
            if day.newestBpm == nil { day.newestBpm = previous.newestBpm; day.newestAt = previous.newestAt }
            day.restingHr = day.restingHr ?? previous.restingHr
            day.hrv = day.hrv ?? previous.hrv
            day.spo2 = day.spo2 ?? previous.spo2
            day.resp = day.resp ?? previous.resp
            day.skinTempC = day.skinTempC ?? previous.skinTempC
            day.vitalsDay = day.vitalsDay ?? previous.vitalsDay
            if day.night == nil {
                day.night = previous.night; day.nightCount = max(day.nightCount, previous.nightCount)
                day.nightOpen = previous.nightOpen
            }
            if day.vitals.isEmpty { day.vitals = previous.vitals }
            if day.stepsHourly.allSatisfy({ $0 == 0 }) { day.stepsHourly = previous.stepsHourly }
            if minutes.isEmpty, day.active == nil { day.rings = previous.rings }
            day.steps = day.steps ?? previous.steps
            day.stepsSource = day.stepsSource ?? previous.stepsSource
            day.stepsStoredThroughTs = day.stepsStoredThroughTs ?? previous.stepsStoredThroughTs   // LOCAL PATCH 196
        }
        day.loaded = true
        return day
    }
}

// MARK: - LOCAL PATCH 196: Live Steps on the live display

/// The day's step figure for the screen: the stored count (history, through `MetricResolver.resolvedSteps`), plus,
/// only while a workout runs, the Live Steps counted since the newest stored history sample when the day is today
/// and its count is the strap's (`LiveState.displayedSteps`). Outside a workout it is the stored count as it is.
/// Nothing here is stored or synced: `StatementDay.steps` itself is untouched, so the dashboard sync, widgets and
/// every stored figure keep history's count.
enum KernLiveSteps {
    @MainActor static func figure(_ day: StatementDay, live: LiveState, ticksPerStep: Double) -> Int? {
        live.displayedSteps(stored: day.steps, storedThroughTs: day.stepsStoredThroughTs,
                            dayStart: Int(day.dayStart.timeIntervalSince1970), ticksPerStep: ticksPerStep,
                            eligible: day.stepsLiveEligible)
    }
}

/// Hands `content` the figure above and redraws when Live Steps moves. Only this small view observes `LiveState`,
/// so the page around it does not redraw with every heartbeat.
struct KernStepsFigure<Content: View>: View {
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.liveStepsInWorkout, $0.liveStepsRevision] }
    private var live: LiveState { liveWatch.object }
    @EnvironmentObject private var profile: ProfileStore
    let day: StatementDay
    @ViewBuilder let content: (Int?) -> Content

    var body: some View {
        content(KernLiveSteps.figure(day, live: live, ticksPerStep: profile.stepTicksPerStep))
    }
}
