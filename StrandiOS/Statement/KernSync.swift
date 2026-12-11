import SwiftUI
import UIKit
import Security   // LOCAL PATCH (Kern 1.1.12): KernSyncTokenStore
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

// LOCAL PATCH (not upstream): keep a copy of everything on the owner's own server.
//
// The server stores what the screens show: every metric's daily history, today's figures, each night
// with its stages, and once a day the whole database as a restorable `.noopbak`. Nothing here computes
// a health figure. Each value is read through the resolver the screen that shows it uses, so the
// dashboard and the phone agree.
//
// It runs after a data refresh, at most every fifteen minutes, sends the last three weeks each time and
// the full history once a day. Every write on the server is an upsert, so a repeated sync is harmless.
@MainActor
final class KernSync: ObservableObject {
    static let shared = KernSync()

    static let hostKey = "local.kern.host"
    static let tokenKey = "local.kern.token"
    static let enabledKey = "local.kern.enabled"
    static let backupKey = "local.kern.backup"
    private static let lastSyncKey = "local.kern.lastSync"
    private static let lastFullKey = "local.kern.lastFull"
    private static let lastBackupKey = "local.kern.lastBackup"
    /// LOCAL PATCH 181: when the last automatic attempt began, so a failing server is not retried at every
    /// refresh. A button press ignores it.
    private static let lastAttemptKey = "local.kern.lastAttempt"
    private static let retryEvery: TimeInterval = 10 * 60

    /// 2: a full sync carries the last two weeks of days in full. 3 (LOCAL PATCH 149): and every workout.
    /// 4 (LOCAL PATCH 157): every day up to 120 back, and Rest as the app's night score. 5: past the recent window.
    /// 6 (LOCAL PATCH 161): everything again, sealed, since the server dropped its plaintext copy.
    private static let fullGeneration = 6
    private static let syncEvery: TimeInterval = 15 * 60
    /// LOCAL PATCH 161: reads a day key ("2026-12-01") as its local midnight, for `nightsFrom`.
    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    private static let fullEvery: TimeInterval = 24 * 3600
    private static let fullDaysBack = 120   // LOCAL PATCH 157
    private static let backupEvery: TimeInterval = 20 * 3600

    /// The last Apple Health write-back report, set by `HealthKitBridge.writeBack`.
    static var healthReport: [[String: Any]] = []
    static var healthReportAt = 0

    @Published private(set) var running = false
    @Published private(set) var message = ""
    @Published private(set) var failed = false
    @Published private(set) var lastSync: Date?
    @Published private(set) var lastBackup: Date?

    private init() {
        lastSync = Self.date(Self.lastSyncKey)
        lastBackup = Self.date(Self.lastBackupKey)
    }

    // MARK: Configuration

    /// The build carries the owner's server and token (`KERN_HOST`, `KERN_TOKEN`); the page can replace them.
    private static func setting(_ key: String, plist: String) -> String {
        let stored = (UserDefaults.standard.string(forKey: key) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !stored.isEmpty { return stored }
        let built = (Bundle.main.infoDictionary?[plist] as? String) ?? ""
        return built.hasPrefix("$(") ? "" : built.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var host: String { setting(hostKey, plist: "KernServerHost") }
    /// LOCAL PATCH (Kern 1.1.12, security audit): a token typed on the page lives in the Keychain, on this device
    /// only, not in UserDefaults (which unencrypted Finder backups carry). The build's own token is unchanged.
    static var token: String {
        let typed = KernSyncTokenStore.current
        if !typed.isEmpty { return typed }
        let built = (Bundle.main.infoDictionary?["KernSyncToken"] as? String) ?? ""
        return built.hasPrefix("$(") ? "" : built.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var baseURL: URL? {
        var text = host
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        return URL(string: text)
    }

    static var configured: Bool { baseURL != nil && !token.isEmpty }
    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    static var backupEnabled: Bool { UserDefaults.standard.object(forKey: backupKey) as? Bool ?? true }

    private static func date(_ key: String) -> Date? {
        let stamp = UserDefaults.standard.double(forKey: key)
        return stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
    }

    private static func due(_ key: String, every: TimeInterval) -> Bool {
        guard let last = date(key) else { return true }
        return Date().timeIntervalSince(last) >= every
    }

    // MARK: Running

    /// Called after a screen has loaded fresh data. Returns at once; the work runs on its own.
    func syncIfDue(day: StatementDay, repo: Repository, profile: ProfileStore) {
        guard Self.enabled, Self.configured, !running, day.loaded, Self.autoDue else { return }
        Task { await run(day: day, repo: repo, profile: profile, everything: false) }
    }

    /// LOCAL PATCH 267: when the widgets' day was last read after a strap sync.
    private static var lastWidgetRead = Date.distantPast

    /// Called when a strap sync has landed, which also happens with the app in the background. So a day
    /// on which the app is never opened still reaches the server.
    func syncAfterStrapSync(repo: Repository, profile: ProfileStore) async {
        // The widgets get the new figures whether or not a server is set up.
        // LOCAL PATCH 267: with Kern in the background and no server sync due, the day is read for the widgets
        // at most every 15 minutes, not after every strap sync.
        let syncDue = Self.enabled && Self.configured && !running && Self.autoDue
        let background = UIApplication.shared.applicationState == .background
        if background, !syncDue, Date().timeIntervalSince(Self.lastWidgetRead) < 15 * 60 { return }
        Self.lastWidgetRead = Date()
        let day = await StatementDay.load(repo: repo, profile: profile, sleepStore: repo.sleepPresentation)
        KernWidgetPublish.publish(day)
        guard Self.enabled, Self.configured, !running, Self.autoDue else { return }
        await run(day: day, repo: repo, profile: profile, everything: false)
    }

    /// The page's button: the full history and a backup, whatever was sent last.
    func syncNow(repo: Repository, profile: ProfileStore) async {
        guard Self.configured, !running else { return }
        let day = await StatementDay.load(repo: repo, profile: profile, sleepStore: repo.sleepPresentation)
        await run(day: day, repo: repo, profile: profile, everything: true)
    }

    /// LOCAL PATCH 181: an automatic sync waits out the usual quarter hour, and after a failed one ten minutes.
    private static var autoDue: Bool {
        due(lastSyncKey, every: syncEvery) && due(lastAttemptKey, every: retryEvery)
    }

    private func run(day: StatementDay, repo: Repository, profile: ProfileStore, everything: Bool) async {
        guard !KernExample.active else { return }   // LOCAL PATCH (Kern 1.1.8): nothing in or out in the example
        // LOCAL PATCH 181: two callers can pass their checks before either starts; only one sync runs.
        guard !running else { return }
        running = true
        failed = false
        if !everything { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastAttemptKey) }
        // A sync that starts as the app is put away gets the half minute iOS allows to finish. LOCAL PATCH 181:
        // with an expiry handler, so iOS ends the task rather than the app when the time runs out.
        let background = KernBackgroundTask(name: "kern-sync")
        defer {
            running = false
            background.end()
        }
        do {
            // A build that changes what a full sync carries bumps `fullGeneration`, so it goes out once at
            // the next sync and not a day later.
            let generationKey = "local.kern.fullGeneration"
            let behind = UserDefaults.standard.integer(forKey: generationKey) < Self.fullGeneration
            // LOCAL PATCH 181: the full history (120 days) only with Kern on screen; in the background the
            // latest days go and the full one waits for the next open.
            let active = UIApplication.shared.applicationState == .active
            let full = everything || (active && (behind || Self.due(Self.lastFullKey, every: Self.fullEvery)))
            message = full ? "Sending the full history" : "Sending the latest days"
            // LOCAL PATCH 161: only sealed records leave the phone; a build without the key sends nothing.
            guard let key = KernSyncCrypt.key else { throw KernSyncError(text: "This build has no dashboard key") }
            // LOCAL PATCH 181: the JSON tree is handed to the sealing task and not touched here after.
            let plain = KernSendable(await payload(day: day, repo: repo, profile: profile, full: full))
            let body = try await Task.detached(priority: .utility) { KernSendable(try KernSyncCrypt.sealed(plain.value, key: key)) }.value.value
            try await post(body)
            let now = Date()
            UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Self.lastSyncKey)
            if full {
                UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Self.lastFullKey)
                UserDefaults.standard.set(Self.fullGeneration, forKey: generationKey)
            }
            lastSync = now

            // LOCAL PATCH 156: the backup (snapshot, compression, upload) only with Kern on screen; in the
            // background it can outlast the time iOS grants and get the app killed, which also stops the night
            // phone-use recording. A due backup goes up at the next sync with Kern open.
            if Self.backupEnabled, UIApplication.shared.applicationState == .active,
               everything || Self.due(Self.lastBackupKey, every: Self.backupEvery) {
                message = "Uploading the backup"
                try await uploadBackup(repo: repo)
                let done = Date()
                UserDefaults.standard.set(done.timeIntervalSince1970, forKey: Self.lastBackupKey)
                lastBackup = done
            }
            message = ""
        } catch {
            failed = true
            message = (error as? KernSyncError)?.text ?? error.localizedDescription
        }
    }

    // MARK: What is sent

    private func payload(day: StatementDay, repo: Repository, profile: ProfileStore, full: Bool) async -> [String: Any] {
        await KernSleepScore.shared.refresh()   // LOCAL PATCH 181
        let span = full ? 4000 : 21
        var series: [[String: Any]] = []

        func entry(id: String, key: String, source: String, title: String, category: String, unit: String,
                   decimals: Int, rows: [(day: String, value: Double)]) {
            let points: [[Any]] = rows.filter { $0.value.isFinite }.map { [$0.day, $0.value] }
            guard !points.isEmpty else { return }
            series.append(["id": id, "key": key, "source": source, "title": title, "category": category,
                           "unit": unit, "decimals": decimals, "full": full, "points": points])
        }

        // Every catalogued metric, read the way the All metrics page reads it.
        for metric in MetricCatalog.all {
            let rows = await repo.exploreSeries(key: metric.key, source: metric.source, days: span, fullHistory: full)
            entry(id: metric.id, key: metric.key, source: metric.source, title: metric.title,
                  category: metric.category, unit: metric.unit, decimals: metric.decimals, rows: rows)
        }

        // The seven Trends series, merged the way the Trends tab merges them: the strap's day wins,
        // Apple Health fills the days the strap did not measure.
        let apple = MetricResolver.appleHealthSource
        let whoop = Repository.whoopSource
        func merged(_ strap: [(day: String, value: Double)], _ other: [(day: String, value: Double)]) -> [(day: String, value: Double)] {
            let strapDays = Set(strap.map(\.day))
            return (strap + other.filter { !strapDays.contains($0.day) }).sorted { $0.day < $1.day }
        }
        func trend(_ key: String, _ title: String, _ category: String, _ unit: String,
                   _ rows: [(day: String, value: Double)], decimals: Int = 0) {
            entry(id: "trend:" + key, key: key, source: "trend", title: title, category: category, unit: unit,
                  decimals: decimals, rows: rows)
        }
        let summaries = await repo.energySummaries(days: span, profile: Repository.analyticsProfile(profile))
        let strapEnergy = summaries.compactMap { summary -> (day: String, value: Double)? in
            guard summary.rawWhoopTotalKcal != nil, let active = summary.activeBurnedSoFar else { return nil }
            return (summary.day, active)
        }
        trend("energy", "Active energy", "Energy", "kcal",
              merged(strapEnergy, await repo.series(key: "active_kcal", source: apple, days: span, fullHistory: full)))
        trend("energy_resting", "Resting energy", "Energy", "kcal", summaries.compactMap { summary in
            summary.basalBurnedSoFar.map { (day: summary.day, value: $0) }
        })
        trend("sleep", "Sleep", "Sleep", "min",
              merged(await repo.exploreSeries(key: "sleep_total_min", source: whoop, days: span, fullHistory: full),
                     await repo.series(key: "asleep_min", source: apple, days: span, fullHistory: full)))
        trend("rhr", "Resting heart rate", "Heart", "bpm",
              merged(await repo.exploreSeries(key: "rhr", source: whoop, days: span, fullHistory: full),
                     await repo.series(key: "resting_hr", source: apple, days: span, fullHistory: full)))
        trend("hrv", "Heart rate variability", "Heart", "ms",
              await repo.exploreSeries(key: "hrv", source: whoop, days: span, fullHistory: full))
        // LOCAL PATCH 157: the night score the app shows (`KernSleepScore`), as each night below already carries.
        let restRows = await KernSleepScore.shared.series(repo: repo, days: full ? 400 : span)
        trend("rest", "Rest", "Sleep", "", restRows)
        trend("charge", "Charge", "Charge", "",
              await repo.exploreSeries(key: "recovery", source: whoop, days: span, fullHistory: full))
        let now = Date()
        let from = full ? "0000-01-01" : Repository.localDayKey(now.addingTimeInterval(-Double(span) * 86_400))
        let counted = await repo.resolvedSteps(from: from, to: Repository.localDayKey(now))
        trend("steps", "Steps", "Activity", "", counted.points.map { (day: $0.day, value: $0.value) })

        // Nights, built the way the Sleep screen builds the one it shows.
        var nights: [[String: Any]] = []
        let restByDay = Dictionary(restRows.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last })
        var nightsFrom: String?
        let store = repo.sleepPresentation
        let revision = SleepPresentationRevision(repo: repo)
        if let presentation = try? await store.presentation(repo: repo, revision: revision) {
            let count = min(presentation.groups.count, full ? 400 : 3)
            for offset in 0..<count {
                guard let night = try? await store.night(offset: offset, presentation: presentation, repo: repo,
                                                         revision: revision) else { continue }
                var body = await nightBody(night, repo: repo, restByDay: restByDay, withHeartRate: offset < 14)
                // LOCAL PATCH: today's night as the phone judges it, so the dashboard cannot call an
                // unfinished night finished. Every push sends it again, so it clears with the next one.
                body["open"] = day.nightOpen && night.session.endTs == day.night?.session.endTs
                nights.append(body)
            }
            // LOCAL PATCH 161: the server replaces every night waking from here on (it can no longer see the
            // times to find overlaps). The oldest wake day sent may hold an unsent nap, so it is kept, unless a
            // full sync sent every night there is.
            if let oldest = nights.compactMap({ $0["wakeDay"] as? String }).min() {
                if full && presentation.groups.count <= count {
                    nightsFrom = "0000-01-01"
                } else if let date = Self.dayFormatter.date(from: oldest) {
                    nightsFrom = Repository.localDayKey(date.addingTimeInterval(36 * 3_600))
                }
            }
        }

        // With the full history go the last two weeks of days in full (hourly energy and steps, the heart
        // curve), read the way the date control reads an earlier day, so the dashboard can show them too.
        // LOCAL PATCH 157: every day the app has, up to `fullDaysBack`, not only the last 14. Days older
        // than that kept the figures of the day they were first sent (with digestion, before the step and
        // energy recalculations), since the server only replaces what arrives.
        var days = [dayBody(day)]
        // LOCAL PATCH 166: the Noticed record rides with today's day, so the dashboard can list it.
        days[0]["notices"] = await KernNoticed.recent().map { [$0.ts, $0.kind.rawValue, $0.title, $0.body] as [Any] }
        if full {
            // Stops after two weeks in a row with nothing (`repo.days` holds only the recent window, so it
            // cannot tell where the history begins: the first build stopped at 19 Nov, leaving 7-18 Nov).
            var empty = 0
            for back in 1...Self.fullDaysBack {
                if empty >= 14 { break }
                guard let date = Calendar.current.date(byAdding: .day, value: -back, to: day.dayStart) else { continue }
                let earlier = await StatementDay.load(repo: repo, profile: profile, sleepStore: store, date: date)
                if earlier.active != nil || !earlier.hr.isEmpty || earlier.night != nil {
                    days.append(dayBody(earlier)); empty = 0
                } else { empty += 1 }
            }
        }

        // LOCAL PATCH 149: the workouts, read the way Summary and Energy list a day's workouts
        // (`KernDayWorkouts`). The server replaces every workout it holds from `workoutsFrom` on, so one
        // deleted on the phone goes from the dashboard too.
        // LOCAL PATCH 161: by day, since the server no longer sees the start times.
        let workoutsFrom = full ? "0000-01-01" : Repository.localDayKey(now.addingTimeInterval(-Double(span) * 86_400))
        var workouts: [[String: Any]] = []
        // LOCAL PATCH 202: one day more than `span`. The read starts at `now − span × 24 h`, the middle of the day
        // `workoutsFrom` names, and the server clears that whole day: its workouts from before this hour were
        // deleted from the dashboard on every sync until the next full one.
        for row in await repo.workoutRows(days: span + 1, reconcileHrCap: 0)
            where Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(row.startTs))) >= workoutsFrom {
            workouts.append(await workoutBody(row, repo: repo))
        }

        var body: [String: Any] = ["device": UIDevice.current.model, "sentAt": Int(now.timeIntervalSince1970),
                                   "series": series, "days": days, "nights": nights]
        // LOCAL PATCH 156: no workouts read at all (the store not open in the background) sends none, so the
        // server keeps what it has instead of clearing the window.
        if !workouts.isEmpty {
            body["workouts"] = workouts
            body["workoutsFromDay"] = workoutsFrom
        }
        if let nightsFrom { body["nightsFrom"] = nightsFrom }
        // LOCAL PATCH 69 sent the nights another device left in Apple Health, once a day, for the nightly fit.
        // LOCAL PATCH 162: the fit no longer learns from them, so they are not sent.
        return body
    }

    private func nightBody(_ night: Night, repo: Repository, restByDay: [String: Double],
                           withHeartRate: Bool) async -> [String: Any] {
        let start = night.session.effectiveStartTs
        let end = night.session.endTs
        let wakeDay = Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(end)))
        var body: [String: Any] = [
            "startTs": start, "endTs": end, "wakeDay": wakeDay,
            "asleepMin": night.stages.asleep, "inBedMin": night.stages.total,
            "awakeMin": night.stages.awake, "lightMin": night.stages.light,
            "deepMin": night.stages.deep, "remMin": night.stages.rem,
            "edited": night.session.userEdited,
            "tz": TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(end))),
            "intervals": night.intervals.map { [$0.stage.rawValue, Int($0.start.rounded()), Int($0.end.rounded())] as [Any] },
        ]
        // The Apple-style score (`KernSleepScore`), the figure the app shows for the night. LOCAL PATCH 181:
        // its bedtimes are refreshed once per sync in `payload`, not once per night.
        let score = KernSleepScore.shared.result(for: night)
        body["rest"] = score.total
        body["score"] = ["duration": score.duration, "bedtime": score.bedtime as Any? ?? NSNull(),
                         "interruptions": score.interruptions, "band": score.band,
                         "averageBedtimeMin": score.averageBedtimeMinutes as Any? ?? NSNull()] as [String: Any]
        if let value = night.session.efficiency, value.isFinite { body["efficiency"] = value }
        if let row = repo.days.last(where: { $0.day == wakeDay }) {
            if let value = row.restingHr { body["restingHr"] = value }
            if let value = row.avgHrv, value.isFinite { body["hrv"] = value }
            if let value = row.respRateBpm, value.isFinite { body["resp"] = value }
            if let value = row.spo2Pct, value.isFinite { body["spo2"] = value }
            if let value = row.skinTempC, value.isFinite { body["skinTempC"] = value }
        }
        if withHeartRate, end > start {
            let buckets = await repo.hrBuckets(from: start, to: end, bucketSeconds: 300)
            body["hr"] = buckets.map { [$0.ts, Int($0.bpm.rounded())] }
        }
        return body
    }

    /// LOCAL PATCH 149: one workout with the name the phone gives it (`KernWorkoutTitle`).
    private func workoutBody(_ row: WorkoutRow, repo: Repository) async -> [String: Any] {
        // Only a walk, run or ride is named by where it was, so only those need their recording read.
        var gps = false
        if KernWorkoutPlace.hasPlace(row.sport), let recording = (try? await repo.workoutRecordings(for: row))?.first {
            gps = recording.route != nil
        }
        let start = Date(timeIntervalSince1970: TimeInterval(row.startTs))
        var body: [String: Any] = [
            "startTs": row.startTs, "endTs": row.endTs, "day": Repository.localDayKey(start),
            "sport": row.sport, "source": row.source, "title": KernWorkoutTitle.title(row: row, gps: gps),
            "tz": TimeZone.current.secondsFromGMT(for: start),
        ]
        func put(_ key: String, _ value: Double?) { if let value, value.isFinite { body[key] = value } }
        put("durationS", row.durationS)
        put("energyKcal", row.energyKcal)
        put("distanceM", row.distanceM)
        if let value = row.avgHr { body["avgHr"] = value }
        if let value = row.maxHr { body["maxHr"] = value }
        if let value = row.steps { body["steps"] = value }
        return body
    }

    private func dayBody(_ day: StatementDay) -> [String: Any] {
        var body: [String: Any] = [
            "day": Repository.localDayKey(day.now),
            "updated": Int(day.now.timeIntervalSince1970),
            "dayStartTs": Int(day.dayStart.timeIntervalSince1970),
            "tz": TimeZone.current.secondsFromGMT(for: day.now),
            "hourly": day.hourly.map { $0.isFinite ? ($0 * 10).rounded() / 10 : 0 },
            "hr": day.hr.map { [$0.ts, Int($0.bpm.rounded()), Int($0.minBpm.rounded()), Int($0.maxBpm.rounded())] },
        ]
        func put(_ key: String, _ value: Double?) { if let value, value.isFinite { body[key] = value } }
        put("charge", day.charge)
        put("rest", day.rest)
        put("active", day.active)
        put("resting", day.resting)
        put("total", day.total)
        put("hrv", day.hrv)
        put("spo2", day.spo2)
        put("resp", day.resp)
        put("skinTempC", day.skinTempC)
        if let effort = day.effort, effort.isFinite {
            let scale = UnitPrefs.resolveEffortScale(UserDefaults.standard.string(forKey: UnitPrefs.effortScaleKey)
                                                     ?? EffortScale.hundred.rawValue)
            body["effort"] = effort
            body["effortText"] = String(format: scale == .whoop ? "%.1f" : "%.0f",
                                        UnitFormatter.effortValue(effort, scale: scale))
        }
        if let value = day.chargeCaption { body["chargeCaption"] = value }
        if let value = day.energySource { body["energySource"] = value }
        if let value = day.restingHr { body["restingHr"] = value }
        if let value = day.vitalsDay { body["vitalsDay"] = value }
        if let value = day.steps { body["steps"] = value }
        if let value = day.stepsSource { body["stepsSource"] = value }
        if let night = day.night { body["nightStartTs"] = night.session.effectiveStartTs }
        if Self.healthReportAt > 0 { body["healthWrite"] = ["at": Self.healthReportAt, "entries": Self.healthReport] }
        body["stepsHourly"] = day.stepsHourly
        body["restingFormula"] = EnergyPlanStore.formulaLog.current.rawValue
        body["vitals"] = day.vitals.map { reading -> [String: Any] in
            var item: [String: Any] = ["key": reading.key, "label": reading.label, "unit": reading.unit]
            if let value = reading.value, value.isFinite {
                item["value"] = value
                item["text"] = reading.format(value)
            }
            if let value = reading.day { item["day"] = value }
            return item
        }
        return body
    }

    // MARK: Sending

    private func request(_ path: String, method: String) throws -> URLRequest {
        guard let base = Self.baseURL, let url = URL(string: base.absoluteString + path) else {
            throw KernSyncError(text: "No server address")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer " + Self.token, forHTTPHeaderField: "Authorization")
        return request
    }

    nonisolated private static func check(_ response: URLResponse, _ data: Data) throws {
        guard let http = response as? HTTPURLResponse else { throw KernSyncError(text: "No answer from the server") }
        guard http.statusCode == 200 else {
            switch http.statusCode {
            case 401, 403: throw KernSyncError(text: "The server refused the sync token")
            case 302, 303, 307: throw KernSyncError(text: "The server asked for a sign in. Check the address.")
            default: throw KernSyncError(text: "The server answered \(http.statusCode)")
            }
        }
        // A sign-in page answers 200 too. Only the server's own reply counts.
        guard let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any], reply["ok"] as? Bool == true else {
            throw KernSyncError(text: "The address did not answer as a Kern server")
        }
    }

    private func post(_ body: [String: Any]) async throws {
        // Writing and packing a megabyte of JSON is kept off the main thread.
        let tree = KernSendable(body)
        let packing = Task.detached(priority: .utility) { () throws -> (data: Data, packed: Bool) in
            let json = try JSONSerialization.data(withJSONObject: tree.value)
            if let packed = try? (json as NSData).compressed(using: .zlib) as Data { return (packed, true) }
            return (json, false)
        }
        let result = try await packing.value
        var request = try request("/api/ingest", method: "POST")
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let sent = result.data
        if result.packed { request.setValue("deflate", forHTTPHeaderField: "Content-Encoding") }
        let (data, response) = try await URLSession.shared.upload(for: request, from: sent)
        try Self.check(response, data)
        // LOCAL PATCH 69: the reply carries what the nightly fit last learned.
        if let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let learned = reply["learned"] as? [String: Any] {
            KernLearnedStore.take(learned.compactMapValues { ($0 as? NSNumber)?.doubleValue })
        }
        // LOCAL PATCH (Kern 1.1.5): the server says which report is newest; a new one becomes a notification.
        if let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let reports = reply["reports"] as? [String: Any] {
            KernReportAlerts.take(reports)
        }
    }

    private func uploadBackup(repo: Repository) async throws {
        // LOCAL PATCH 157: encrypted on the phone (`KernBackupCrypt`); a build without the key sends nothing.
        guard let key = KernBackupCrypt.key else { throw KernSyncError(text: "This build has no backup key") }
        let plainName = "kern-" + Repository.localDayKey(Date()) + ".noopbak"
        let name = plainName + ".enc"
        let plainFile = FileManager.default.temporaryDirectory.appendingPathComponent(plainName)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        defer {
            try? FileManager.default.removeItem(at: plainFile)
            try? FileManager.default.removeItem(at: file)
        }
        switch await DataBackup.writeBackup(checkpoint: { @Sendable in await repo.checkpointForBackup() }, to: plainFile) {
        case .exported, .exportedOversize: break
        case .failure(let reason): throw KernSyncError(text: reason)
        default: throw KernSyncError(text: "The backup could not be written")
        }
        message = "Encrypting the backup"
        try await Task.detached(priority: .utility) {
            try KernBackupCrypt.encrypt(plainFile, to: file, key: key)
        }.value
        try? FileManager.default.removeItem(at: plainFile)
        // LOCAL PATCH 150/151: in pieces, several at a time. The proxy in front of the server ends any
        // request after 60 seconds and lets each connection go at about half a megabyte a second, so a
        // whole backup never arrives, while pieces sent side by side each keep that speed (100 MB: 230 s
        // one at a time, 17 s all at once). 4 MB takes some 9 seconds there. A failed piece is tried twice more; the server joins them in any order.
        let total = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue ?? 0
        guard total > 0 else { throw KernSyncError(text: "The backup could not be written") }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let piece = 4 << 20
        let together = 16
        // LOCAL PATCH 152: one session per lane. Sessions share nothing, so each lane has its own
        // connection; one session would carry every piece over a single HTTP/2 connection, which the proxy
        // holds to one connection's speed (48 MB that way: every piece cut off at 60 s).
        let lanes = (0..<together).map { _ -> URLSession in
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpMaximumConnectionsPerHost = 1
            return URLSession(configuration: configuration)
        }
        defer { lanes.forEach { $0.finishTasksAndInvalidate() } }
        var free = Array(lanes.indices)
        var offset = 0
        var sent = 0
        message = "Uploading the backup, 0 %"
        try await withThrowingTaskGroup(of: (count: Int, lane: Int).self) { group in
            var running = 0
            while offset < total || running > 0 {
                if offset < total, let lane = free.popLast() {
                    try handle.seek(toOffset: UInt64(offset))
                    guard let chunk = try handle.read(upToCount: piece), !chunk.isEmpty else {
                        throw KernSyncError(text: "The backup could not be read")
                    }
                    var request = try request("/api/backup?name=\(name)&offset=\(offset)&total=\(total)", method: "PUT")
                    request.timeoutInterval = 55
                    request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                    let session = lanes[lane]
                    group.addTask { [request] in
                        var tries = 0
                        while true {
                            do {
                                let (data, response) = try await session.upload(for: request, from: chunk)
                                try KernSync.check(response, data)
                                return (chunk.count, lane)
                            } catch {
                                tries += 1
                                if tries >= 3 { throw error }
                            }
                        }
                    }
                    offset += chunk.count
                    running += 1
                } else if let done = try await group.next() {
                    running -= 1
                    free.append(done.lane)
                    sent += done.count
                    message = "Uploading the backup, \(sent * 100 / total) %"
                }
            }
        }
    }
}

struct KernSyncError: Error {
    let text: String
}

/// LOCAL PATCH 209: the debug page's name for the one Backup and dashboard page.
struct KernSyncView: View {
    var body: some View { KernBackupSettingsView() }
}

/// Browse, Dashboard: what was sent and when, and the two switches.
/// LOCAL PATCH 209: a section of the one Backup and dashboard page (`KernBackupSettingsView`), which Browse and
/// Settings both open; it was a page of its own that only Browse opened directly.
struct KernServerBackupSection: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @ObservedObject private var sync = KernSync.shared
    @AppStorage(KernSync.enabledKey) private var enabled = true
    @AppStorage(KernSync.backupKey) private var backup = true
    @AppStorage(KernSync.hostKey) private var host = ""
    @State private var token = KernSyncTokenStore.current   // LOCAL PATCH (Kern 1.1.12): Keychain, not AppStorage

    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.doesRelativeDateFormatting = true
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    private func when(_ date: Date?) -> String { date.map(Self.stamp.string(from:)) ?? "Not yet" }

    var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                StatementSectionLabel(text: "Your server")   // LOCAL PATCH 209
                StatementCard {
                    StatementCardTitle(title: "Dashboard and server backup")
                    line("Last sync", when(sync.lastSync))
                    StatementRule()
                    line("Last backup", when(sync.lastBackup))
                    if !sync.message.isEmpty {
                        StatementRule()
                        HStack(spacing: 8) {
                            if sync.running { ProgressView() }
                            Text(sync.message).font(.kern(.footnote))
                                .foregroundStyle(sync.failed ? Color.red : Statement.dim)
                        }
                        .padding(.vertical, 10)
                    }
                }
                StatementCard {
                    Toggle("Sync to the dashboard", isOn: $enabled).padding(.vertical, 4)
                    StatementRule()
                    Toggle("Daily backup", isOn: $backup).padding(.vertical, 4)
                    Text("The whole database, once a day. The server keeps the newest ten, and any of them restores from Settings.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 6)
                }
                Button {
                    Task { await sync.syncNow(repo: repo, profile: profile) }
                } label: {
                    Text(sync.running ? "Syncing" : "Sync and back up now")
                }
                .buttonStyle(KernButtonStyle())   // LOCAL PATCH 184
                .disabled(sync.running || !KernSync.configured)
                StatementCard {
                    StatementCardTitle(title: "Server", note: KernSync.configured ? nil : "Not set")
                    TextField(KernSync.host.isEmpty ? "kern.example.com" : KernSync.host, text: $host)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        .padding(.vertical, 8)
                    StatementRule()
                    SecureField(KernSync.token.isEmpty ? "Sync token" : "Sync token (set)", text: $token)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onChange(of: token) { _, typed in KernSyncTokenStore.save(typed) }
                        .padding(.vertical, 8)
                    Text("Leave both empty to use the address and token this build was made with.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 6)
                }
            }
    }

    private func line(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 8)
            Text(value).foregroundStyle(Statement.dim).monospacedDigit()
        }
        .padding(.vertical, 10)
    }
}

/// LOCAL PATCH 69: the values the nightly fit learned (`KernLearned`), kept between launches.
enum KernLearnedStore {
    private static let key = "local.kern.learned"

    /// At launch, before any night is staged: the stored values, or the defaults.
    static func applyStored() {
        KernLearned.apply(UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:])
    }

    /// From a sync reply. An empty reply (no fit has run) leaves what is stored alone.
    static func take(_ values: [String: Double]) {
        guard !values.isEmpty, values != (UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]) else { return }
        UserDefaults.standard.set(values, forKey: key)
        KernLearned.apply(values)
    }
}

/// LOCAL PATCH 181: a background task that ends itself when iOS calls time, and once only.
@MainActor
final class KernBackgroundTask {
    private var id: UIBackgroundTaskIdentifier = .invalid

    init(name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

/// LOCAL PATCH 181: a value handed whole to another task and not used by the sender after, such as the sync's
/// JSON tree (`[String: Any]` cannot say it is Sendable by itself).
struct KernSendable<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

/// LOCAL PATCH (Kern 1.1.12, security audit): the sync token typed on the server page, kept in the Keychain on this
/// device only. A token an older build left in UserDefaults moves here the first time it is read.
enum KernSyncTokenStore {
    private static let service = "kern.sync"
    private static let account = "token"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static var current: String {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data {
            return String(decoding: data, as: UTF8.self)
        }
        // An older build kept it in UserDefaults: move it, and drop the old copy only once the Keychain has it.
        let old = (UserDefaults.standard.string(forKey: KernSync.tokenKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !old.isEmpty else { return "" }
        if save(old) { UserDefaults.standard.removeObject(forKey: KernSync.tokenKey) }
        return old
    }

    /// Keeps `text` (trimmed); an empty one removes the stored token, so the build's own is used again.
    @discardableResult
    static func save(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        SecItemDelete(query as CFDictionary)
        guard !trimmed.isEmpty else {
            UserDefaults.standard.removeObject(forKey: KernSync.tokenKey)
            return true
        }
        var item = query
        item[kSecValueData as String] = Data(trimmed.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
