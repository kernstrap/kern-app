import SwiftUI
import StrandDesign
import StrandCore   // LOCAL PATCH 209: the steps source and its rebuild
import WhoopStore

// LOCAL PATCH 106 (not upstream): Data Sources and Storage in Kern's look. The same imports as upstream's
// DataSourcesView (WHOOP, Apple Health and Mi Band through AppModel; nutrition, lifting log, workout file
// and Oura/Fitbit/Garmin through the shared `DataSourceImports`), the Hevy API connection through
// upstream's `HevyConnectModel`, and the Apple Health removal behind the same warning. Left out: the
// Oura API import (only compiled with OURA_CLOUD_IMPORT, not in this build) and the live strap card
// (Connection covers it). Storage shows upstream's StorageView figures with the same clean-up call.
//
// LOCAL PATCH 209: the one Sources page. "Devices and sources" (its Apple Health row, the steps source and
// its rebuild, Values by source and Mi Band) and "Imports and storage" are one page under Settings › Your
// data, which Connection links to. Hevy has one entry (the sync; its CSV is the lifting log file). The link
// to the original Data Sources page is gone: every import it offers is here.

private struct KernSourceIcon: View {
    let symbol: String
    let tint: Color
    var body: some View {
        Image(systemName: symbol).font(.kern(size: 15, .semibold)).foregroundStyle(tint)   // LOCAL PATCH 184: shared size
            .frame(width: 32, height: 32).background(tint.opacity(0.18), in: Circle())
            .accessibilityHidden(true)
    }
}

/// LOCAL PATCH 193: by value, as every settings page.
@MainActor private func kernDataLink(_ title: String, _ detail: String, _ route: KernSettingsRoute) -> some View {
    KernSettingsLink(route, title, detail: detail)
}

// MARK: - Data Sources

struct KernDataSourcesView: View {
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var modelWatch = KernWatched.model { [$0.appleHealthImportFailed, $0.appleHealthImportSummary, $0.whoopImportFailed, $0.whoopImportSummary, $0.xiaomiImportFailed, $0.xiaomiImportSummary, $0.hasActiveImport, $0.isImporting(.whoop), $0.isImporting(.appleHealth), $0.isImporting(.xiaomi)] }
    private var model: AppModel { modelWatch.object }
    @EnvironmentObject private var repo: Repository
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.backfilling] }
    private var live: LiveState { liveWatch.object }
    @EnvironmentObject private var health: HealthKitBridge   // LOCAL PATCH 209
    @EnvironmentObject private var intelligence: IntelligenceEngine   // LOCAL PATCH 209: the steps-source rebuild
    @AppStorage(StepsSource.defaultsKey) private var stepsSourceRaw = StepsSource.automatic.rawValue

    @StateObject private var hevy = HevyConnectModel()
    @State private var hevyKeyDraft = ""
    @State private var confirmHevyForget = false

    /// The import this page started and is waiting for (the three AppModel imports report their own).
    @State private var running: DataSourceImportTarget?
    @State private var outcomes: [DataSourceImportTarget: DataSourceImportOutcome] = [:]
    @State private var confirmDeleteAppleHealth = false
    @State private var appleHealthDeleting = false
    @State private var appleHealthDeleted: String?
    // LOCAL PATCH: "Reset strap data" (a second-hand strap brought its previous owner's history along).
    @State private var confirmStrapReset = false
    @State private var strapResetting = false
    @State private var strapResetDone: String?
    @State private var periodDeleteOpen = false   // LOCAL PATCH: delete a period

    private var imports: DataSourceImports { DataSourceImports(model: model, repo: repo, live: live) }
    private var anyBusy: Bool { model.hasActiveImport || running != nil || appleHealthDeleting || strapResetting }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Sources", subtitle: "Where Kern's data comes from. Files are read on this phone and stored with the rest of your data.")   // LOCAL PATCH 184, 209

            // LOCAL PATCH 209: what was "Devices and sources".
            StatementSectionLabel(text: "Live")
            StatementCard {
                KernSettingsLink(KernSettingsRoute.appleHealth, "Apple Health", detail: "Reading, writing, history and permissions",
                                 value: healthShort, warn: health.lastError != nil)
                StatementRule()
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Steps from").font(.kern(.body))
                        Text("Automatic takes the strap's count first, then the phone's").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Picker("Steps from", selection: $stepsSourceRaw) {
                        Text("Automatic").tag(StepsSource.automatic.rawValue)
                        Text("Strap").tag(StepsSource.strap.rawValue)
                        Text(verbatim: "Apple Health").tag(StepsSource.phone.rawValue)
                    }
                    .labelsHidden().pickerStyle(.menu).tint(Statement.accent)
                }
                .frame(minHeight: 44).padding(.vertical, 2)
                StatementRule()
                kernDataLink("Values by source", "Which device each of today's values comes from", .original(.valuesBySource))
            }
            KernSettingsNote(text: "The strap and your other devices are on Connection.")

            KernStepCorrectionSection()   // LOCAL PATCH (Kern 1.1.12): moved here from Connection › Steps and heart-rate sharing

            StatementSectionLabel(text: "History from other apps")
            StatementCard {
                source(.whoop, "Strap app export", "square.and.arrow.down.fill", Statement.accent,
                       detail: whoopDetail,
                       how: "A .zip from the strap's own app (its data export). Recovery, strain, sleep and workouts; Gen 4 and Gen 5.")
                StatementRule()
                source(.appleHealth, "Apple Health export", "heart.fill", Statement.heart,
                       how: "Health app › your picture › Export All Health Data, then choose export.zip. A large export takes a minute or two.")
                StatementRule()
                source(.xiaomi, "Mi Band", "figure.walk.motion", Statement.energy,
                       how: "Files › On My iPhone › Mi Fitness: long-press the folder, Compress, then choose the .zip. Smart Band 8, 9 and 10.")
                StatementRule()
                source(.wearable, "Oura, Fitbit or Garmin export", "figure.mind.and.body", Statement.sleep,
                       how: "Oura: Account › Export Data. Fitbit: Google Takeout. Garmin: Export Your Data. Their own scores are kept for reference only.")
            }

            StatementSectionLabel(text: "Workouts")
            StatementCard {
                source(.activityFile, "Workout file", "point.topleft.down.curvedto.point.bottomright.up", Statement.energy,
                       how: "One .gpx, .tcx or .fit file from any watch or app: route, distance, heart rate and calories where the file has them.")
                StatementRule()
                // LOCAL PATCH 209: one Hevy entry (the sync below); its CSV is named there.
                source(.lifting, "Lifting log file", "dumbbell.fill", Statement.good,
                       how: "A Liftosaur JSON or a lifting CSV export. Each workout becomes a strength session with its volume; it never changes Strain.")
                StatementRule()
                hevySection.padding(.vertical, 10)
            }

            StatementSectionLabel(text: "Food")
            StatementCard {
                source(.nutrition, "Nutrition totals", "fork.knife", Statement.energy,
                       how: "A Cronometer or MacroFactor CSV, or any file with a date column and daily totals: calories, protein, carbs, fat, weight.")
            }

            StatementSectionLabel(text: "Remove")
            StatementCard {
                Button(role: .destructive) { confirmDeleteAppleHealth = true } label: {
                    HStack(spacing: 12) {
                        KernSourceIcon(symbol: "trash", tint: Statement.heart)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(appleHealthDeleting ? "Removing…" : "Remove Apple Health data")
                                .font(.kern(.body)).foregroundStyle(Statement.heart)
                            Text("Everything stored from Apple Health, imported or synced. If sync is on, it reads data in again.").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        if appleHealthDeleting { ProgressView() }
                    }
                    .frame(minHeight: 50).contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                .disabled(model.hasActiveImport || appleHealthDeleting)
                .opacity(model.hasActiveImport ? 0.5 : 1)
                if let appleHealthDeleted {
                    Text(appleHealthDeleted).font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.bottom, 8)
                }
                // LOCAL PATCH: start the strap's data over, and keep older strap history out from now on.
                StatementRule()
                Button(role: .destructive) { confirmStrapReset = true } label: {
                    HStack(spacing: 12) {
                        KernSourceIcon(symbol: "arrow.counterclockwise", tint: Statement.heart)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(strapResetting ? "Resetting…" : "Reset strap data")
                                .font(.kern(.body)).foregroundStyle(Statement.heart)
                            Text("Deletes everything recorded from the strap and starts again from now. History the strap still holds from before is skipped, for example a previous owner's.").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        if strapResetting { ProgressView() }
                    }
                    .frame(minHeight: 50).contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                .disabled(anyBusy)
                .opacity(anyBusy && !strapResetting ? 0.5 : 1)
                if let strapResetDone {
                    Text(strapResetDone).font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.bottom, 8)
                }
                // LOCAL PATCH: delete one stretch of time (a strap left lying around made nights that never happened).
                StatementRule()
                Button { periodDeleteOpen = true } label: {
                    HStack(spacing: 12) {
                        KernSourceIcon(symbol: "calendar.badge.minus", tint: Statement.heart)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Delete a period").font(.kern(.body)).foregroundStyle(Statement.heart)
                            Text("Choose what and from when to when, for example the days the strap lay unworn. Everything outside it stays.").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                    }
                    .frame(minHeight: 50).contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                .disabled(anyBusy)
                .opacity(anyBusy ? 0.5 : 1)
            }

            // LOCAL PATCH 209: the Original Data Sources page link left; Mi Band's imported history moved here
            // from "Devices and sources".
            StatementSectionLabel(text: "Stored")
            StatementCard {
                kernDataLink("Mi Band history", "What the Mi Band import brought in", .original(.miBand))
                StatementRule()
                kernDataLink("Storage", "Where Kern's space on this phone goes", .storage)
            }
        }
        .kernPage("Sources")   // LOCAL PATCH 209 (was "Imports and storage")   // LOCAL PATCH 184: one page title, in the page
        .onChange(of: stepsSourceRaw) { _, _ in
            // LOCAL PATCH 209, from "Devices and sources": the same rebuild as upstream's picker. AgeLess weeks are
            // the only stored values that read steps.
            Task {
                if let store = await repo.storeHandle() {
                    try? await DailyAnalysis.deleteHealthspanWeeks(store: store, deviceId: repo.deviceId)
                }
                await intelligence.analyzeRecent(allowDayReuse: false)
                await repo.refresh()
            }
        }
        .alert("Remove Apple Health data?", isPresented: $confirmDeleteAppleHealth) {
            Button("Cancel", role: .cancel) { }
            Button("Remove", role: .destructive) { deleteAppleHealth() }
        } message: {
            Text("This permanently deletes everything stored from Apple Health: heart rate, HRV, sleep, steps, workouts and more. Your strap's data is untouched. This can't be undone.")
        }
        .sheet(isPresented: $periodDeleteOpen) {   // LOCAL PATCH
            KernPeriodDeleteSheet(onClose: { periodDeleteOpen = false })
                .environmentObject(model).environmentObject(repo).environmentObject(live).environmentObject(intelligence)
        }
        .alert("Reset strap data?", isPresented: $confirmStrapReset) {
            Button("Cancel", role: .cancel) { }
            Button("Reset", role: .destructive) { resetStrapData() }
        } message: {
            Text("This permanently deletes everything recorded from your strap here: heart rate, sleep, strain, recovery and workouts from the strap. From now on Kern only keeps strap data recorded after this moment. Apple Health, imports and settings are untouched, and the strap stays paired. This can't be undone.")
        }
        .alert("Remove every synced Hevy session?", isPresented: $confirmHevyForget) {
            Button("Remove everything", role: .destructive) { hevy.disconnectAndForget(repo: repo) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes the sessions, sets and exercises Kern synced from Hevy. Your Hevy account is untouched.")
        }
    }

    /// LOCAL PATCH: stop a running sync, set the history floor to now (so the offload skips what the strap
    /// still holds from before), then delete the data of every strap Kern knows and rescore.
    private func resetStrapData() {
        strapResetting = true
        strapResetDone = nil
        if live.backfilling { model.ble.abortBackfill() }
        UserDefaults.standard.set(Int(Date().timeIntervalSince1970), forKey: Backfiller.historyFloorDefaultsKey)
        let ids = Set((model.deviceRegistry?.devices ?? []).filter { SourceCoordinator.isWhoop($0) }.map(\.id))
            .union([repo.deviceId])
        Task {
            if let store = await repo.storeHandle(), let registry = model.deviceRegistry {
                await model.intelligence.withScoringHeld {
                    for id in ids {
                        await registry.deleteDeviceData(id, store: store)
                        // LOCAL PATCH: and what Kern computed from it (days, nights, scores), kept under the
                        // "-noop" sibling id. Without this the nights stayed after a reset (9 Dec 2026).
                        try? await store.deleteAllData(deviceId: id + "-noop")
                    }
                }
            }
            await repo.refresh()
            live.append(log: AppModel.stamped("Data: strap data reset from Settings › Sources; strap history before now is skipped from here on"))
            strapResetting = false
            strapResetDone = String(localized: "Strap data deleted. New data arrives with the next sync.")
        }
    }

    /// LOCAL PATCH 209: Apple Health's state in a word, as Settings' row said it.
    private var healthShort: String {
        if health.lastError != nil { return "Failed" }
        switch health.auth {
        case .authorized: return "On"
        case .denied: return "Denied"
        default: return "Off"
        }
    }

    private var whoopDetail: String? {
        repo.days.isEmpty ? nil : String(localized: "\(repo.days.count) days · \(repo.sleeps.count) sleeps stored")
    }

    // MARK: Source rows

    private func isRunning(_ target: DataSourceImportTarget) -> Bool {
        switch target {
        case .whoop: return model.isImporting(.whoop)
        case .appleHealth: return model.isImporting(.appleHealth)
        case .xiaomi: return model.isImporting(.xiaomi)
        default: return running == target
        }
    }

    private func outcome(_ target: DataSourceImportTarget) -> DataSourceImportOutcome? {
        switch target {
        case .whoop: return model.whoopImportSummary.map { .init(summary: $0, failed: model.whoopImportFailed) }
        case .appleHealth: return model.appleHealthImportSummary.map { .init(summary: $0, failed: model.appleHealthImportFailed) }
        case .xiaomi: return model.xiaomiImportSummary.map { .init(summary: $0, failed: model.xiaomiImportFailed) }
        default: return outcomes[target]
        }
    }

    private func source(_ target: DataSourceImportTarget, _ title: String, _ symbol: String, _ tint: Color,
                        detail: String? = nil, how: String) -> some View {
        let busy = isRunning(target)
        let result = outcome(target)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                KernSourceIcon(symbol: symbol, tint: tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.kern(.body)).foregroundStyle(Statement.text)
                    if let detail { Text(detail).font(.kern(.footnote)).foregroundStyle(Statement.dim) }
                }
                Spacer(minLength: 8)
                if busy {
                    ProgressView()
                } else {
                    Button { pick(target) } label: {
                        Text("Choose file").font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.text)
                            .padding(.horizontal, 12).frame(minHeight: 32)
                            .background(Statement.raised, in: Capsule())
                    }
                    .buttonStyle(.kernPlain)
                    .disabled(anyBusy)
                    .opacity(anyBusy ? 0.5 : 1)
                }
            }
            Text(how).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                .fixedSize(horizontal: false, vertical: true)
            if let result {
                Text(result.summary).font(.kern(.footnote, .semibold))
                    .foregroundStyle(result.failed ? Statement.heart : Statement.good)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 10)
    }

    // MARK: Hevy

    @ViewBuilder
    private var hevySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                KernSourceIcon(symbol: "arrow.triangle.2.circlepath", tint: Statement.good)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Hevy sync").font(.kern(.body)).foregroundStyle(Statement.text)
                    Text(hevyState).font(.kern(.footnote)).foregroundStyle(hevy.status.lastError != nil ? Statement.heart : Statement.dim)
                }
                Spacer(minLength: 8)
                if hevy.isBusy { ProgressView() }
            }
            Text("Every set, rep, weight and RPE from Hevy, read only; Kern never writes to your Hevy log. Needs Hevy Pro; the key is at hevy.com/settings?developer. Without Pro, export a CSV in Hevy and choose it as the lifting log file above.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
            if hevy.isConnected {
                if let key = hevy.redactedKey {
                    Text("Key \(key)").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                }
                if case .syncing(let step) = hevy.phase {
                    Text(step).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                } else {
                    if let last = hevy.status.lastSuccess {
                        Text("Last synced \(last.formatted(date: .abbreviated, time: .shortened)) · \(hevy.status.storedWorkouts) sessions")
                            .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    }
                    if let error = hevy.status.lastError {
                        Text(error).font(.kern(.footnote)).foregroundStyle(Statement.heart).fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack(spacing: 8) {
                    pill("Sync now") { Task { await hevy.sync(repo: repo) } }
                    pill("Disconnect") { hevy.disconnect() }
                    pill("Remove data…", tint: Statement.heart) { confirmHevyForget = true }
                }
                .disabled(hevy.isBusy)
                .opacity(hevy.isBusy ? 0.5 : 1)
            } else {
                HStack(spacing: 8) {
                    // A secure field: the key is a live credential and has no business on screen.
                    SecureField(String(localized: "Hevy API key"), text: $hevyKeyDraft)
                        .padding(.horizontal, 12).frame(minHeight: 36)
                        .background(Statement.raised, in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))   // LOCAL PATCH 184: shared size
                        .disabled(hevy.isBusy)
                    let empty = hevyKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    pill(hevy.isBusy ? "Connecting…" : "Connect") {
                        hevy.connect(key: hevyKeyDraft, repo: repo)
                        hevyKeyDraft = ""
                    }
                    .disabled(hevy.isBusy || empty)
                    .opacity(hevy.isBusy || empty ? 0.5 : 1)
                }
            }
            if let message = hevy.message {
                Text(message).font(.kern(.footnote, .semibold))
                    .foregroundStyle(hevy.failed ? Statement.heart : Statement.good)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var hevyState: String {
        if hevy.isBusy { return String(localized: "Syncing") }
        if hevy.status.lastError != nil { return String(localized: "Needs attention") }
        return hevy.isConnected ? String(localized: "Connected") : String(localized: "Not connected")
    }

    private func pill(_ title: String, tint: Color = Statement.text, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title).font(.kern(.subheadline, .semibold)).foregroundStyle(tint)
                .padding(.horizontal, 12).frame(minHeight: 32)
                .background(Statement.raised, in: Capsule())
        }
        .buttonStyle(.kernPlain)
    }

    // MARK: Actions

    private func pick(_ target: DataSourceImportTarget) {
        Task {
            // Upstream's iOS path (#179): the document picker with asCopy, so an iCloud file is downloaded.
            guard let url = await DocumentPicker.importFile(target.allowedContentTypes) else { return }
            run(target, url)
        }
    }

    private func run(_ target: DataSourceImportTarget, _ url: URL) {
        switch target {
        case .whoop: model.importWhoop(url: url)
        case .appleHealth: model.importAppleHealth(url: url)
        case .xiaomi: model.importXiaomi(url: url)
        case .nutrition, .lifting, .activityFile, .wearable:
            running = target
            outcomes[target] = nil
            Task {
                let o: DataSourceImportOutcome
                switch target {
                case .nutrition: o = await imports.nutrition(url: url)
                case .lifting: o = await imports.lifting(url: url)
                case .activityFile: o = await imports.activityFile(url: url)
                default: o = await imports.wearable(url: url)
                }
                outcomes[target] = o
                running = nil
            }
        }
    }

    private func deleteAppleHealth() {
        guard !appleHealthDeleting else { return }
        appleHealthDeleting = true
        appleHealthDeleted = nil
        Task {
            appleHealthDeleted = await imports.deleteAppleHealthData()
            appleHealthDeleting = false
        }
    }
}

// MARK: - Storage

struct KernStorageView: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }

    @State private var report: AppModel.StorageReport?
    @State private var loading = true
    @State private var cleaning = false
    @State private var cleaned: String?

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Storage", subtitle: "")   // LOCAL PATCH 184
            if loading && report == nil {
                StatementCard {
                    HStack { ProgressView(); Text("Measuring…").font(.kern(.subheadline)).foregroundStyle(Statement.dim) }
                        .padding(.vertical, 12)
                }
            } else if let report {
                let reclaimable = report.inbox + report.importTemp
                StatementSectionLabel(text: "On this phone")
                StatementCard {
                    StatementRow(label: "Health database", value: report.db.map(StorageView.format) ?? "—")
                    StatementRule()
                    StatementRow(label: "Leftover import copies", detail: report.inbox > 0 ? String(localized: "Can be cleaned up") : nil,
                                 value: StorageView.format(report.inbox))
                    StatementRule()
                    StatementRow(label: "Import scratch files", detail: report.importTemp > 0 ? String(localized: "Can be cleaned up") : nil,
                                 value: StorageView.format(report.importTemp))
                }

                StatementCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(reclaimable > 0
                             ? String(localized: "About \(StorageView.format(reclaimable)) of leftover import files can go. This never removes your imported data.")
                             : String(localized: "Nothing to clean up. Kern already removes import files after each import."))
                            .font(.kern(.subheadline)).foregroundStyle(Statement.text)
                            .fixedSize(horizontal: false, vertical: true)
                        if let cleaned {
                            Text(cleaned).font(.kern(.footnote, .semibold)).foregroundStyle(Statement.good)
                        }
                        Button { Task { await cleanUp() } } label: {
                            HStack(spacing: 8) {
                                if cleaning { ProgressView() }
                                Text(cleaning ? "Cleaning up…" : "Clean up now")
                            }
                        }
                        .buttonStyle(KernButtonStyle(kind: .secondary))   // LOCAL PATCH 184
                        .disabled(cleaning || reclaimable == 0)
                    }
                    .padding(.vertical, 8)
                }
            } else {
                StatementCard {
                    Text("Couldn't read the local store right now. Try again in a moment.")
                        .font(.kern(.subheadline)).foregroundStyle(Statement.dim).padding(.vertical, 12)
                }
            }
            Text("When you import an Apple Health or strap app export, iOS hands Kern a private copy of the file. Kern reads it into the health database and then deletes the copy. Older builds left some copies behind; this removes them.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
                .fixedSize(horizontal: false, vertical: true)
        }
        .kernPage("Storage")   // LOCAL PATCH 184: one page title, in the page
        .task {
            loading = true
            report = await model.storageReport()
            loading = false
        }
    }

    private func cleanUp() async {
        guard !cleaning else { return }
        cleaning = true
        let before = (report?.inbox ?? 0) + (report?.importTemp ?? 0)
        let r = await model.cleanUpStorage()
        let freed = max(0, before - (r.inbox + r.importTemp))
        report = r
        cleaned = freed > 0 ? String(localized: "Freed \(StorageView.format(freed)).") : String(localized: "Already clean.")
        cleaning = false
    }
}

// MARK: - Delete a period

/// LOCAL PATCH: delete the strap's recordings and everything computed from them (and, if chosen, Apple
/// Health's) in one stretch of time, then score again. `DeviceRegistryStore.deletePeriod` says what goes.
private struct KernPeriodDeleteSheet: View {
    let onClose: () -> Void
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    @EnvironmentObject private var repo: Repository
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.backfilling] }
    private var live: LiveState { liveWatch.object }
    @EnvironmentObject private var intelligence: IntelligenceEngine

    @State private var strap = true
    @State private var appleHealth = false
    @State private var from = Calendar.current.date(byAdding: .day, value: -7, to: Calendar.current.startOfDay(for: Date())) ?? Date()
    @State private var to = Date()
    @State private var confirm = false
    @State private var working = false
    @State private var done: String?

    private var valid: Bool { from < to && (strap || appleHealth) }

    private func stamp(_ d: Date) -> String { d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()) }

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: String(localized: "Delete a period"),
                                subtitle: String(localized: "Everything recorded in this window goes, with the sleep, scores and workouts made from it. A night that started inside the window goes whole; one that started after it stays."))
                StatementSectionLabel(text: "What")
                StatementCard {
                    KernSettingsToggle(title: "Strap data", detail: "Heart rate, motion, sleep, scores and workouts from the strap", isOn: $strap)
                    StatementRule()
                    KernSettingsToggle(title: "Apple Health data", detail: "What Kern read from Apple Health in this window. If Health sync is on, it can read it in again.", isOn: $appleHealth)
                }
                StatementSectionLabel(text: "When")
                StatementCard {
                    DatePicker("From", selection: $from, in: ...to, displayedComponents: [.date, .hourAndMinute])
                        .font(.kern(.body)).tint(Statement.accent).frame(minHeight: 44)
                    StatementRule()
                    DatePicker("To", selection: $to, in: from...Date(), displayedComponents: [.date, .hourAndMinute])
                        .font(.kern(.body)).tint(Statement.accent).frame(minHeight: 44)
                }
                KernSettingsNote(text: String(localized: "To keep last night, set To before you went to bed."))
                Button(role: .destructive) { confirm = true } label: {
                    HStack { Spacer(); if working { ProgressView() } else { Text("Delete") }; Spacer() }
                }
                .buttonStyle(KernButtonStyle(tint: Statement.heart))
                .disabled(!valid || working)
                .opacity(valid ? 1 : 0.5)
                if let done {
                    Text(done).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .kernPage(String(localized: "Delete a period"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", action: onClose).foregroundStyle(Statement.accent).disabled(working)
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .environment(\.statementEmbedded, false)
        .interactiveDismissDisabled(working)
        .alert("Delete this period?", isPresented: $confirm) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { run() }
        } message: {
            Text("\(strap && appleHealth ? String(localized: "Strap and Apple Health data") : strap ? String(localized: "Strap data") : String(localized: "Apple Health data")) from \(stamp(from)) to \(stamp(to)) is deleted for good. This can't be undone.")
        }
    }

    private func run() {
        working = true
        done = nil
        if strap && live.backfilling { model.ble.abortBackfill() }
        var ids: [String] = []
        if strap {
            let straps = Set((model.deviceRegistry?.devices ?? []).filter { SourceCoordinator.isWhoop($0) }.map(\.id))
                .union([repo.deviceId])
            for id in straps { ids += [id, id + "-noop"] }
        }
        if appleHealth { ids.append(model.appleDeviceId) }
        let dayFormat = DateFormatter()
        dayFormat.locale = Locale(identifier: "en_US_POSIX")
        dayFormat.calendar = Calendar(identifier: .gregorian)
        dayFormat.timeZone = .current
        dayFormat.dateFormat = "yyyy-MM-dd"
        let fromTs = Int(from.timeIntervalSince1970), toTs = Int(to.timeIntervalSince1970)
        let fromDay = dayFormat.string(from: from), toDay = dayFormat.string(from: to)
        let line = "Data: deleted \(ids.joined(separator: ", ")) from \(fromDay) to \(toDay) (Settings › Sources › Delete a period)"
        Task {
            var removed = 0
            if let store = await repo.storeHandle() {
                removed = (try? await model.intelligence.withScoringHeld {
                    try await store.deletePeriod(deviceIds: ids, from: fromTs, to: toTs, fromDay: fromDay, toDay: toDay)
                }) ?? 0
            }
            live.append(log: AppModel.stamped(line + ": \(removed) rows"))
            await intelligence.analyzeRecent(allowDayReuse: false)
            await repo.refresh()
            working = false
            done = removed > 0 ? String(localized: "Deleted. The days around it were scored again.")
                               : String(localized: "Nothing was stored in that window.")
        }
    }
}
