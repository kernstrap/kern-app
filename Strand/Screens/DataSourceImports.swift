import SwiftUI
import UniformTypeIdentifiers
import StrandImport
import StrandAnalytics
import StrandCore
import WhoopStore
import WhoopProtocol   // #137: Streams / HRSample, to persist an imported activity's per-sample HR

// LOCAL PATCH 106 (not upstream): the file imports of DataSourcesView, moved out of the view unchanged so
// Kern's Data Sources page runs exactly the same code. DataSourcesView now calls these; each returns the
// summary line its card showed instead of writing the card's @State itself.

/// One finished import: the line the card shows, and whether it reads as a failure.
struct DataSourceImportOutcome {
    var summary: String
    var failed: Bool
}

/// The file types each import accepts (upstream's `DataSourcesView.ImportTarget`, unchanged).
enum DataSourceImportTarget {
    case whoop
    case appleHealth
    case xiaomi
    case nutrition
    case lifting
    case activityFile
    case wearable

    var allowedContentTypes: [UTType] {
        // `.folder` lets macOS users point at an *unzipped* export directory. On iOS the Files
        // picker can't meaningfully pick a folder here, and including `UTType.folder` in the type
        // list greys out the .zip itself, so the picker opens but nothing is selectable (issue
        // #179). iOS therefore offers only the concrete file types.
        switch self {
        case .whoop:
            #if os(macOS)
            return [.zip, .folder]
            #else
            return [.zip]
            #endif
        case .appleHealth:
            #if os(macOS)
            return [.zip, .xml, .folder]
            #else
            return [.zip, .xml]
            #endif
        case .xiaomi:
            // The Mi Fitness sandbox is shared as a .zip (or, on macOS, an unzipped
            // folder); the bare `<user_id>.db` is also accepted directly.
            let db = UTType(filenameExtension: "db") ?? .data
            #if os(macOS)
            return [.zip, .folder, db]
            #else
            return [.zip, db]
            #endif
        case .nutrition:
            return [.commaSeparatedText, .plainText]
        case .lifting:
            // Hevy exports .csv, Liftosaur exports .json: accept both (plus plain text, since some
            // share sheets type a .csv as text/plain). The importer sniffs the actual format.
            return [.commaSeparatedText, .json, .plainText]
        case .activityFile:
            // GPX/TCX are XML; FIT is binary. None have a system UTType, so build them by extension
            // (falling back to .xml/.data) and add .data so an untyped share-sheet file is selectable.
            // The importer routes by extension/magic-bytes regardless.
            let gpx = UTType(filenameExtension: "gpx") ?? .xml
            let tcx = UTType(filenameExtension: "tcx") ?? .xml
            let fit = UTType(filenameExtension: "fit") ?? .data
            return [gpx, tcx, fit, .xml, .data]
        case .wearable:
            // Oura is a single .json; Fitbit (Google Takeout) and Garmin (GDPR) are .zip bundles.
            // On macOS an unzipped folder is also accepted. The importer sniffs the brand by content.
            #if os(macOS)
            return [.json, .zip, .folder, .data]
            #else
            return [.json, .zip, .data]
            #endif
        }
    }
}

@MainActor
struct DataSourceImports {
    let model: AppModel
    let repo: Repository
    let live: LiveState

    /// Write one privacy-safe line into the SAME exported strap log the WHOOP path uses, so a tester's
    /// file import is no longer invisible in a shared debug bundle (issue #421 parity). Brand label +
    /// COUNTS only, never a file name, a path, or any health value. Prefixed "Import " so it's
    /// distinguishable from the WHOOP / HR-strap / HR-out lines. Timestamp matches the rest of the log.
    func logImport(_ line: String) {
        live.append(log: "[\(AppModel.logTimeFormatter.string(from: Date()))] Import \(line)")
    }

    /// Parse a daily-nutrition CSV and upsert it into the metric-series store under the
    /// dedicated "nutrition-csv" source, then refresh so Explore/Insights see the new keys.
    func nutrition(url: URL) async -> DataSourceImportOutcome {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let result = NutritionCsvImporter.parse(data: data)
            guard result.importedDays > 0 else {
                logImport("Nutrition CSV: no usable rows (\(result.skippedRows) skipped)")
                return .init(summary: String(localized: "No usable rows found. Check the file has a date column (yyyy-MM-dd) and daily totals."),
                             failed: true)
            }
            guard let store = await repo.storeHandle() else {
                return .init(summary: String(localized: "Couldn't open the local store."), failed: true)
            }
            let points = result.metricPoints.map { MetricPoint(day: $0.day, key: $0.key, value: $0.value) }
            try await store.upsertMetricSeries(points, deviceId: NutritionCsvImporter.sourceId)
            await repo.refresh()
            var msg = String(localized: "Imported \(result.importedDays) days (\(points.count) values)")
            if let a = result.earliestDay, let b = result.latestDay, a != b { msg += " · \(a)-\(b)" }
            if result.skippedRows > 0 {
                // Whole-phrase variants per count; the separator stays outside the localized key.
                msg += " · " + (result.skippedRows == 1
                                ? String(localized: "1 row skipped")
                                : String(localized: "\(result.skippedRows) rows skipped"))
            }
            logImport("Nutrition CSV: \(result.importedDays) days, \(points.count) values, \(result.skippedRows) rejected")
            return .init(summary: msg, failed: false)
        } catch {
            logImport("Nutrition CSV failed: \(error.localizedDescription)")
            return .init(summary: String(localized: "Import failed: \(error.localizedDescription)"), failed: true)
        }
    }

    /// Parse a Hevy CSV / Liftosaur JSON lifting export and upsert each workout as a Strength session
    /// (source "lifting") with a transparent volume-load note. No `strain` is stored, so these never
    /// feed the HR-based Effort. Lifting volume is reported alongside it, never folded into it.
    func lifting(url: URL) async -> DataSourceImportOutcome {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            guard data.count <= LiftingHistoryImport.maximumBytes else { throw LiftingHistoryImport.ImportError.tooLarge }
            let result = LiftingImporter.parse(data: data)
            guard result.sessionCount > 0 else {
                logImport("Lifting log: no workouts found (\(result.skipped) skipped)")
                return .init(summary: String(localized: "No workouts found. Point at a Hevy CSV export or a Liftosaur JSON export."),
                             failed: true)
            }
            guard let store = await repo.storeHandle() else {
                return .init(summary: String(localized: "Couldn't open the local store."), failed: true)
            }
            try await LiftingHistoryImport.save(result, store: store)
            await repo.refresh()
            let totalVolume = result.sessions.reduce(0.0) { $0 + $1.volumeLoadKg }
            // Whole-phrase variants per count so translators never see a stitched plural.
            var msg = result.sessionCount == 1
                ? String(localized: "Imported 1 workout")
                : String(localized: "Imported \(result.sessionCount) workouts")
            if totalVolume > 0 {
                msg += " · \(TrainingPreferences.formattedWeight(totalVolume)) " + String(localized: "total volume")
            }
            if let a = result.earliest, let b = result.latest {
                let span = Self.liftingDayFormatter
                let lo = span.string(from: a), hi = span.string(from: b)
                if lo != hi { msg += " · \(lo)-\(hi)" }
            }
            if result.skipped > 0 { msg += " · " + String(localized: "\(result.skipped) skipped") }
            logImport("Lifting log: \(result.sessionCount) workouts, \(result.skipped) rejected")
            return .init(summary: msg, failed: false)
        } catch {
            logImport("Lifting log failed: \(error.localizedDescription)")
            return .init(summary: String(localized: "Import failed: \(error.localizedDescription)"), failed: true)
        }
    }

    /// Parse a single GPX / TCX / FIT activity file and upsert it as one workout (source
    /// "activity-file"). The route polyline isn't persisted on macOS (the shared WorkoutRow has no route
    /// column), but distance / HR / energy and an honest "N GPS points · M HR samples" note are, and the
    /// file's ascent is kept beside the row (v78).
    ///
    /// #137: the imported ride's REAL per-sample HR is ALSO persisted as an HR stream under the
    /// `activity-file` deviceId, and `activity-file` is registered as an `.activityFile` device, so a
    /// strap-less day's ride can light the day Effort ring (lowest-ranked day owner; a worn strap or a
    /// whole-day import wins). The workout row itself still stores `strain = nil`.
    func activityFile(url: URL) async -> DataSourceImportOutcome {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            // Cap the read so a hostile huge file can't OOM us before the parser's own guards.
            let data = try Data(contentsOf: url, options: [.mappedIfSafe])
            if data.count > ActivityFileImporter.maxBytes {
                logImport("Workout file failed: file too large")
                return .init(summary: String(localized: "That file is too large to import."), failed: true)
            }
            let result = ActivityFileImporter.parse(data: data, filename: url.lastPathComponent)
            guard let activity = result.activity, let s = activity.durationS, s > 0 else {
                logImport("Workout file: no usable activity found")
                return .init(summary: String(localized: "No usable activity found. Point at a .gpx, .tcx or .fit workout file."),
                             failed: true)
            }
            guard let store = await repo.storeHandle() else {
                return .init(summary: String(localized: "Couldn't open the local store."), failed: true)
            }
            let sport = ActivityFileImporter.workoutSport(from: activity.sport)
            let row = WorkoutRow(
                startTs: Int(activity.start.timeIntervalSince1970),
                endTs: Int(activity.end.timeIntervalSince1970),
                sport: sport,
                source: ActivityFileImporter.sourceId,
                durationS: activity.durationS,
                energyKcal: activity.energyKcal,
                avgHr: activity.avgHr,
                maxHr: activity.maxHr,
                strain: nil,                         // never a fabricated cardiovascular strain
                distanceM: activity.distanceM,
                zonesJSON: nil,
                notes: activity.importNote(),
                steps: activity.steps                 // #1058: per-session steps, summed into the day below
            )
            try await store.upsertWorkouts([row], deviceId: ActivityFileImporter.sourceId)
            // v78: the file's climb sits beside the row, where every reader of elevation looks for it.
            if let ascent = activity.ascentM {
                try await store.upsertWorkoutElevations([WorkoutElevationRow(
                    key: WorkoutKey(deviceId: ActivityFileImporter.sourceId, startTs: row.startTs, sport: row.sport),
                    ascentM: ascent, descentM: nil, source: WorkoutElevationSource.file,
                    updatedAtTs: Int(Date().timeIntervalSince1970))])
            }

            // #137 (A): persist the ride's real per-sample HR under the activity-file source. Keyed on
            // (deviceId, ts), so re-importing the same file is idempotent. Skipped for a pure GPS track.
            if !activity.hrSamples.isEmpty {
                let hr = activity.hrSamples.map { HRSample(ts: $0.ts, bpm: $0.bpm) }
                _ = try? await store.insert(Streams(hr: hr), deviceId: ActivityFileImporter.sourceId)
            }
            // #1058: recompute the day's activity-file step total as the SUM over ALL that day's
            // sessions, so a second file for the same day ADDS to the first instead of clobbering it.
            // Only when THIS file contributed steps (a foot sport).
            if (activity.steps ?? 0) > 0 {
                let dayStart = Calendar.current.startOfDay(for: activity.start)
                let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart)
                    ?? dayStart.addingTimeInterval(86_400)
                let daySteps = (try? await store.sumWorkoutSteps(
                    deviceId: ActivityFileImporter.sourceId,
                    from: Int(dayStart.timeIntervalSince1970),
                    to: Int(dayEnd.timeIntervalSince1970))) ?? 0
                if daySteps > 0 {
                    let metric = DailyMetric(
                        day: Repository.localDayKey(activity.start),
                        totalSleepMin: nil,
                        efficiency: nil,
                        deepMin: nil,
                        remMin: nil,
                        lightMin: nil,
                        disturbances: nil,
                        restingHr: nil,
                        avgHrv: nil,
                        recovery: nil,
                        strain: nil,
                        exerciseCount: nil,
                        steps: daySteps
                    )
                    _ = try? await store.upsertDailyMetrics([metric], deviceId: ActivityFileImporter.sourceId)
                }
            }

            // #137 (B1): register `activity-file` as an `.activityFile` device so the per-day owner
            // resolver can pick it on a strap-less day. status `.paired`, NEVER `.active`, so it can
            // never displace the live strap. Idempotent, makeActive: false.
            model.registerDevice(
                PairedDevice(
                    id: ActivityFileImporter.sourceId,
                    brand: "Workout files",
                    model: "",
                    sourceKind: .activityFile,
                    capabilities: [.hr],
                    status: .paired,
                    addedAt: Int(Date().timeIntervalSince1970),
                    lastSeenAt: Int(Date().timeIntervalSince1970)
                ),
                makeActive: false
            )

            await repo.refresh()
            logImport("Workout file (\(sport)): 1 workout imported")
            return .init(summary: ActivityFileImporter.summaryText(activity), failed: false)
        } catch {
            logImport("Workout file failed: \(error.localizedDescription)")
            return .init(summary: String(localized: "Import failed: \(error.localizedDescription)"), failed: true)
        }
    }

    /// Parse a user's own Oura / Fitbit / Garmin data export and upsert it under the brand's own source
    /// (daily metrics + sleep sessions + reference-only metric series). The brand's own readiness/sleep
    /// score is NEVER mapped to a NOOP Charge/Effort/Rest. NOOP recomputes its own from the raw inputs.
    func wearable(url: URL) async -> DataSourceImportOutcome {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            guard let store = await repo.storeHandle() else {
                return .init(summary: String(localized: "Couldn't open the local store."), failed: true)
            }
            // Import & Data Ingest test mode: read the gate ONCE for this completion (the trace sink AND
            // the post-result file-meta line below share it). The sink hops each batch to the main actor.
            let importTracing = TestCentre.active(.dataImport)
            let result = try await WearableImporter.importExport(
                url: url, into: store,
                trace: importTracing
                    ? { @Sendable [weak live] lines in
                        Task { @MainActor [weak live] in
                            lines.forEach { live?.append(log: $0, domain: .dataImport) }
                        }
                      }
                    : nil)
            if importTracing {
                let ext = url.pathExtension
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
                live.append(log: ImportTrace.fileMetaLine(sourceKind: result.brand.dataSourceKind,
                                                          ext: ext, sizeBytes: size),
                            domain: .dataImport)
            }
            await repo.refresh()
            logImport("\(result.brand.displayName) export: \(result.days.count) days, \(result.sleeps.count) sleeps, \(result.summary.skippedSpans) rejected")
            return .init(summary: WearableExportImporter.summaryText(result), failed: false)
        } catch {
            logImport("Wearable export failed: \(error.localizedDescription)")
            return .init(summary: String(localized: "Import failed: \(error.localizedDescription)"), failed: true)
        }
    }

    /// ah-delete (#616): purge every row stored under the "apple-health" source. The heavy delete runs on
    /// the store actor's own executor with scoring held, then the Apple Health cache and import summary
    /// are dropped so every page re-reads the emptied source. Returns the line to show, or nil when the
    /// store could not be opened (upstream showed nothing then either).
    func deleteAppleHealthData() async -> String? {
        guard let store = await repo.storeHandle() else { return nil }
        do {
            try await model.intelligence.withScoringHeld { try await store.deleteAllData(deviceId: model.appleDeviceId) }
            await repo.refresh()
            // #833/v7.7.2: the body-composition series live outside refresh()'s diff, so drop the cache.
            repo.appleHealthCache = nil
            repo.appleHealthLoadedSeq = -1
            model.appleHealthImportSummary = nil
            model.appleHealthImportFailed = false
            logImport("Apple Health: imported data removed")
            return String(localized: "Removed all Apple Health imported data.")
        } catch {
            logImport("Apple Health delete failed: \(error.localizedDescription)")
            return String(localized: "Couldn't remove the data: \(error.localizedDescription)")
        }
    }

    static var liftingDayFormatter: DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")   // sessions are stored at UTC; label the same span
        f.dateFormat = "yyyy-MM-dd"
        return f
    }
}
