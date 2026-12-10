import SwiftUI
import UniformTypeIdentifiers
import StrandDesign
import StrandImport
import StrandAnalytics
import StrandCore
import WhoopStore
import WhoopProtocol   // #137: Streams / HRSample, to persist an imported activity's per-sample HR

/// A page of many imports has no single main action, so in the new design none of them shouts.
private var importButtonKind: NoopButtonKind { NoopVisualStyle.skin == .forge ? .secondary : .primary }

struct DataSourcesView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var repo: Repository
    @EnvironmentObject var live: LiveState
    @State private var showingImporter = false
    @State private var importTarget: ImportTarget = .whoop
    // Nutrition CSV import state: local to this screen (the import is a quick, self-contained
    // metric-series write; it doesn't need AppModel's heavyweight import pipeline).
    @State private var nutritionImporting = false
    @State private var nutritionSummary: String?
    @State private var nutritionFailed = false
    // Lifting (Hevy / Liftosaur) import state: same lightweight, self-contained pattern: parse the
    // file, upsert workout rows under the "lifting" source, refresh. No HR Effort is touched.
    @State private var liftingImporting = false
    @State private var liftingSummary: String?
    @State private var liftingFailed = false
    /// The Hevy API lane. A `@StateObject` because it owns an async sync whose progress the card
    /// renders; `Repository` is passed into each action rather than captured, since the environment
    /// is not resolved when this initialiser runs.
    @StateObject private var hevy = HevyConnectModel()
    @State private var hevyKeyDraft = ""
    @State private var confirmHevyForget = false
    // Activity-file (GPX / TCX / FIT) import state: same lightweight, self-contained pattern: parse the
    // file, upsert one workout row under the "activity-file" source, and persist optional measured
    // summaries like file steps under that source, refresh. No HR Effort is touched.
    @State private var activityFileImporting = false
    @State private var activityFileSummary: String?
    @State private var activityFileFailed = false
    // Wearable export (Oura / Fitbit / Garmin own-data export) import state: same lightweight,
    // self-contained pattern: parse the file, upsert daily metrics + sleep sessions under the brand's
    // own source, refresh. The brand's own scores are stored as reference only, never NOOP scores.
    @State private var wearableImporting = false
    @State private var wearableSummary: String?
    @State private var wearableFailed = false
    #if OURA_CLOUD_IMPORT
    // Oura history import (compiled in ONLY with OURA_CLOUD_IMPORT): a one-time, user-initiated,
    // foreground OAuth + backfill of the user's own history over the Oura API, as an alternative to
    // the manual "Oura / Fitbit / Garmin export" file above. `OuraConnectModel` takes `repo:
    // Repository` as a call-time parameter (not at construction), `repo` is an
    // `@EnvironmentObject`, unavailable until after this view's `init()` runs, so storing it at
    // `@StateObject` construction time would either fail to compile or crash at runtime.
    @StateObject private var oura = OuraConnectModel()
    #endif
    // "Remove Apple Health imported data" (ah-delete #616): a destructive escape hatch that purges every
    // row stored under the "apple-health" source via DeviceRegistryStore.deleteAllData. Two-step (a
    // confirmation alert) since it can't be undone. Local to this screen; no live strap data is touched.
    @State private var appleHealthDeleting = false
    @State private var confirmDeleteAppleHealth = false
    @State private var appleHealthDeletedSummary: String?

    // Heart rate sharing (phone broadcaster + strap broadcast) moved to Settings › Strap › Heart rate
    // sharing (`HeartRateSharingView`) in the 2026-10 Settings reorganisation.

    var body: some View {
        ScreenScaffold(title: "Data Sources",
                       subtitle: classicOnlySubtitle("Everything stays on \(Platform.deviceNounPhrase). Bring your history in once, then it's yours."),
                       onRefresh: { await repo.refresh() },
                       // PERF: a nine-card import/source column (WHOOP, Apple Health, Xiaomi, nutrition,
                       // lifting, activity files, wearables, Oura cloud, live strap). The LazyVStack
                       // path is byte-identical layout. The cards stay in their inner VStack(sectionSpacing)
                       // for pixel-identical spacing, so the lazy win is partial until they're promoted to
                       // direct children. NOTE: this screen still observes `LiveState` for the live strap
                       // card, so a ~1 Hz tick still re-evaluates the built cards (see the lane-B2 note).
                       lazy: true) {
            VStack(alignment: .leading, spacing: NoopVisualStyle.skin == .forge ? NoopMetrics.gap : NoopMetrics.sectionSpacing) {
                if NoopVisualStyle.skin == .forge { liveCard }
                whoopCard.staggeredAppear(index: 0)
                appleHealthCard.staggeredAppear(index: 1)
                xiaomiCard.staggeredAppear(index: 2)
                nutritionCard.staggeredAppear(index: 3)
                hevyCard.staggeredAppear(index: 4)
                liftingCard.staggeredAppear(index: 5)
                activityFileCard.staggeredAppear(index: 6)
                wearableCard.staggeredAppear(index: 7)
                #if OURA_CLOUD_IMPORT
                ouraCloudCard.staggeredAppear(index: 8)
                #endif
                if NoopVisualStyle.skin != .forge { liveCard.staggeredAppear(index: 10) }
            }
        }
        .pagePicture("tray.and.arrow.down.fill", accent: "doc.fill", tint: .blue)
        // A single target-aware importer avoids SwiftUI collapsing competing importers on the same screen.
        .fileImporter(isPresented: $showingImporter,
                      allowedContentTypes: importTarget.allowedContentTypes,
                      allowsMultipleSelection: false) { result in
            handleImportResult(result, for: importTarget)
        }
        // ah-delete (#616): strongly-worded confirm before purging the Apple Health source.
        .alert("Remove Apple Health imported data?", isPresented: $confirmDeleteAppleHealth) {
            Button("Cancel", role: .cancel) { }
            Button("Remove", role: .destructive) { deleteAppleHealthData() }
        } message: {
            Text("This permanently deletes everything imported from Apple Health: heart rate, HRV, sleep, steps, workouts and more. Your live strap data is untouched. This can't be undone.")
        }
    }

    private var whoopCard: some View {
        let hasWhoop = !repo.days.isEmpty
        return card(title: String(localized: "Strap App Export"), icon: "square.and.arrow.down.fill", // LOCAL PATCH 231: no brand name on screen
             tint: StrandPalette.accent,
             status: StatePill(hasWhoop ? "Imported" : "Nothing imported",
                               tone: hasWhoop ? .accent : .neutral),
             subtitle: String(localized: "Import your full history from the strap's own app (recovery, strain, sleep, workouts) from its data export (.zip). Works for Gen 4 and Gen 5 straps. Request the export in the strap maker's web app under Data Management.")) {
            let importingWhoop = model.isImporting(.whoop)
            HStack(spacing: NoopMetrics.space3) {
                Button {
                    presentImporter(.whoop)
                } label: {
                    Label(importingWhoop ? "Importing…" : "Choose export…",
                          systemImage: "tray.and.arrow.down")
                }
                .buttonStyle(NoopButtonStyle(importButtonKind))
                .disabled(model.hasActiveImport || nutritionImporting || liftingImporting || activityFileImporting)
                if importingWhoop { ProgressView().controlSize(.small) }
            }
            if let s = model.whoopImportSummary {
                Text(s).font(StrandFont.subhead)
                    .foregroundStyle(model.whoopImportFailed ? StrandPalette.statusWarningForeground : StrandPalette.statusPositive)
            }
            Text("\(repo.days.count) days · \(repo.sleeps.count) sleeps stored")
                .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
        }
    }

    private var appleHealthCard: some View {
        card(title: "Apple Health", icon: "heart.fill",
             tint: StrandPalette.metricCyan,
             subtitle: String(localized: "Import an Apple Health export (Health app → profile → Export All Health Data → export.zip). 7 years of HR, HRV, sleep, SpO₂, steps and more, streamed locally. Large exports take a minute or two.")) {
            let importingAppleHealth = model.isImporting(.appleHealth)
            HStack(spacing: NoopMetrics.space3) {
                Button { presentImporter(.appleHealth) } label: {
                    Label(importingAppleHealth ? "Working…" : "Choose export.zip…", systemImage: "tray.and.arrow.down")
                }
                .buttonStyle(NoopButtonStyle(importButtonKind))
                .disabled(model.hasActiveImport || nutritionImporting || liftingImporting || activityFileImporting || appleHealthDeleting)
                if importingAppleHealth { ProgressView().controlSize(.small) }
            }
            if let s = model.appleHealthImportSummary {
                Text(s).font(StrandFont.subhead)
                    .foregroundStyle(model.appleHealthImportFailed ? StrandPalette.statusWarningForeground : StrandPalette.statusPositive)
            }
            // ah-delete (#616): a destructive "Remove imported data" action wired to
            // DeviceRegistryStore.deleteAllData(deviceId: "apple-health"). Always offered (the user may
            // have imported in a prior session, so we don't gate on this run's summary), with a
            // confirmation step since it permanently clears every Apple-Health-sourced row.
            HStack(spacing: NoopMetrics.space3) {
                Button(role: .destructive) {
                    confirmDeleteAppleHealth = true
                } label: {
                    Label(appleHealthDeleting ? "Removing…" : "Remove imported data", systemImage: "trash")
                }
                .buttonStyle(NoopButtonStyle(.destructive))
                .disabled(model.hasActiveImport || appleHealthDeleting)
                .accessibilityLabel("Remove Apple Health imported data")
                if appleHealthDeleting { ProgressView().controlSize(.small) }
            }
            if let s = appleHealthDeletedSummary {
                Text(s).font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.statusPositive.legibleText)
            }
        }
    }

    private var xiaomiCard: some View {
        card(title: "Xiaomi Smart Band (Mi Band)", icon: "figure.walk.motion",
             tint: StrandPalette.metricAmber,
             subtitle: String(localized: "Import your Mi Band history (steps, heart rate, resting HR, sleep stages, SpO₂, stress and sleep score) straight from the Mi Fitness app. On your iPhone: Files → On My iPhone → Mi Fitness, long-press the folder → Compress, then choose the .zip here. Fully offline; no Xiaomi account or Bluetooth needed. Smart Band 8/9/10.")) {
            let importingXiaomi = model.isImporting(.xiaomi)
            HStack(spacing: NoopMetrics.space3) {
                Button { presentImporter(.xiaomi) } label: {
                    Label(importingXiaomi ? "Importing…" : "Choose Mi Fitness export…", systemImage: "tray.and.arrow.down")
                }
                .buttonStyle(NoopButtonStyle(importButtonKind))
                .disabled(model.hasActiveImport || nutritionImporting || liftingImporting || activityFileImporting)
                if importingXiaomi { ProgressView().controlSize(.small) }
            }
            if let s = model.xiaomiImportSummary {
                Text(s).font(StrandFont.subhead)
                    .foregroundStyle(model.xiaomiImportFailed ? StrandPalette.statusWarningForeground : StrandPalette.statusPositive)
            }
        }
    }

    private var nutritionCard: some View {
        card(title: String(localized: "Nutrition (.csv)"), icon: "fork.knife",
             tint: StrandPalette.metricAmber,
             subtitle: String(localized: "Import daily nutrition totals from a Cronometer or MacroFactor CSV export: calories in, protein, carbs, fat (and weight if present). Other trackers work too if the file has a date column and daily totals.")) {
            HStack(spacing: NoopMetrics.space3) {
                Button { presentImporter(.nutrition) } label: {
                    Label(nutritionImporting ? "Importing…" : "Choose .csv…", systemImage: "tray.and.arrow.down")
                }
                .buttonStyle(NoopButtonStyle(importButtonKind))
                .disabled(model.hasActiveImport || nutritionImporting || liftingImporting || activityFileImporting)
                if nutritionImporting { ProgressView().controlSize(.small) }
            }
            if let s = nutritionSummary {
                Text(s).font(StrandFont.subhead)
                    .foregroundStyle(nutritionFailed ? StrandPalette.statusWarningForeground : StrandPalette.statusPositive)
            }
        }
    }

    /// The Hevy API lane: a key, a sync, and an honest state.
    ///
    /// Deliberately separate from `liftingCard` (the CSV/JSON file import) rather than folded into it.
    /// They are different things (one is a live connection to an account, the other a file the user
    /// picks) and the file import stays the way in for anyone without Hevy Pro, which the API requires.
    private var hevyCard: some View {
        card(title: String(localized: "Hevy (API sync)"), icon: "dumbbell.fill",
             tint: DomainTheme.effort.color,
             status: hevyStatusPill,
             subtitle: String(localized: "Sync your strength training from Hevy: every set, rep, weight and RPE, plus the exercise list. Kern reads it and never writes to your Hevy log. Lifting volume is reported on its own and never becomes cardio Strain. Needs Hevy Pro: the key is at hevy.com/settings?developer.")) {   // LOCAL PATCH 243: Strain, not Effort
            if hevy.isConnected {
                connectedHevyControls
            } else {
                hevyKeyEntry
            }
            if let message = hevy.message {
                Text(message).font(StrandFont.subhead)
                    .foregroundStyle(hevy.failed ? StrandPalette.statusWarningForeground : StrandPalette.statusPositive)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .confirmationDialog(String(localized: "Remove every synced Hevy session?"),
                            isPresented: $confirmHevyForget, titleVisibility: .visible) {
            Button(String(localized: "Remove everything"), role: .destructive) {
                hevy.disconnectAndForget(repo: repo)
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            Text("This deletes the sessions, sets and exercises Kern synced from Hevy. Your Hevy account is untouched.")
        }
    }

    /// Connection state at a glance. `nil` while the card is idle and unconnected. An empty pill is
    /// noise on a source nobody has set up.
    @ViewBuilder
    private var hevyStatusPill: some View {
        if hevy.isBusy {
            StatePill("Syncing", tone: .accent, pulsing: true)
        } else if hevy.status.lastError != nil {
            StatePill("Needs attention", tone: .warning)
        } else if hevy.isConnected {
            StatePill("Connected", tone: .positive)
        } else {
            EmptyView()
        }
    }

    private var hevyKeyEntry: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            // A secure field, not a plain one: the key is a live credential and has no business
            // sitting legible on screen or in a screenshot.
            SecureField(String(localized: "Hevy API key"), text: $hevyKeyDraft)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 420)
                .disabled(hevy.isBusy)
            HStack(spacing: NoopMetrics.space3) {
                Button {
                    hevy.connect(key: hevyKeyDraft, repo: repo)
                    hevyKeyDraft = ""
                } label: {
                    Label(hevy.isBusy ? "Connecting…" : "Connect", systemImage: "link")
                }
                .buttonStyle(NoopButtonStyle(importButtonKind))
                .disabled(hevy.isBusy || hevyKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if hevy.isBusy { ProgressView().controlSize(.small) }
            }
        }
    }

    private var connectedHevyControls: some View {
        VStack(alignment: .leading, spacing: NoopMetrics.space2) {
            if let key = hevy.redactedKey {
                Text("Key \(key)").font(StrandFont.footnote)
                    .foregroundStyle(StrandPalette.textTertiary)
            }
            hevySyncDetail
            HStack(spacing: NoopMetrics.space3) {
                Button {
                    Task { await hevy.sync(repo: repo) }
                } label: {
                    Label(hevy.isBusy ? "Syncing…" : "Sync now", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(NoopButtonStyle(importButtonKind))
                .disabled(hevy.isBusy)
                Button(String(localized: "Disconnect")) { hevy.disconnect() }
                    .buttonStyle(NoopButtonStyle(.secondary))
                    .disabled(hevy.isBusy)
                Button(String(localized: "Remove data…"), role: .destructive) { confirmHevyForget = true }
                    .buttonStyle(NoopButtonStyle(.secondary))
                    .disabled(hevy.isBusy)
                if hevy.isBusy { ProgressView().controlSize(.small) }
            }
        }
    }

    /// What the last run did, in the card rather than in a log. A background sync that fails silently
    /// leaves someone looking at stale numbers with no way to find out why.
    @ViewBuilder
    private var hevySyncDetail: some View {
        if case .syncing(let step) = hevy.phase {
            Text(step).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                if let last = hevy.status.lastSuccess {
                    Text("Last synced \(last.formatted(date: .abbreviated, time: .shortened)) · \(hevy.status.storedWorkouts) sessions")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.textTertiary)
                }
                if let error = hevy.status.lastError {
                    Text(error).font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.statusWarningForeground)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var liftingCard: some View {
        card(title: String(localized: "Lifting log (Hevy / Liftosaur)"), icon: "dumbbell.fill",
             tint: DomainTheme.effort.color,
             subtitle: String(localized: "Import your strength-training history from a Hevy CSV export or a Liftosaur JSON export. Each workout becomes a Strength session with a training-volume estimate (weight × reps). It's a volume figure, not a measured strain. It never changes your Strain.")) {   // LOCAL PATCH 243: Strain, not Effort
            HStack(spacing: NoopMetrics.space3) {
                Button { presentImporter(.lifting) } label: {
                    Label(liftingImporting ? "Importing…" : "Choose export…", systemImage: "tray.and.arrow.down")
                }
                .buttonStyle(NoopButtonStyle(importButtonKind))
                .disabled(model.hasActiveImport || nutritionImporting || liftingImporting || activityFileImporting)
                if liftingImporting { ProgressView().controlSize(.small) }
            }
            if let s = liftingSummary {
                Text(s).font(StrandFont.subhead)
                    .foregroundStyle(liftingFailed ? StrandPalette.statusWarningForeground : StrandPalette.statusPositive)
            }
        }
    }

    private var activityFileCard: some View {
        card(title: String(localized: "Workout file (GPX / TCX / FIT)"), icon: "point.topleft.down.curvedto.point.bottomright.up",
             tint: StrandPalette.metricAmber,
             subtitle: String(localized: "Import a single exported workout file from any brand (Garmin, Coros, Suunto, Wahoo, Polar, Strava, Apple) straight off your device. GPS route, distance, heart rate and calories come in where the file has them. Fully offline; nothing leaves \(Platform.deviceNounPhrase).")) {
            HStack(spacing: NoopMetrics.space3) {
                Button { presentImporter(.activityFile) } label: {
                    Label(activityFileImporting ? "Importing…" : "Choose .gpx / .tcx / .fit…", systemImage: "tray.and.arrow.down")
                }
                .buttonStyle(NoopButtonStyle(importButtonKind))
                .disabled(model.hasActiveImport || nutritionImporting || liftingImporting || activityFileImporting)
                if activityFileImporting { ProgressView().controlSize(.small) }
            }
            if let s = activityFileSummary {
                Text(s).font(StrandFont.subhead)
                    .foregroundStyle(activityFileFailed ? StrandPalette.statusWarningForeground : StrandPalette.statusPositive)
            }
        }
    }

    private var wearableCard: some View {
        card(title: String(localized: "Oura / Fitbit / Garmin export"), icon: "figure.mind.and.body",
             tint: StrandPalette.metricPurple,
             subtitle: String(localized: "Import your own data export from Oura, Fitbit or Garmin: sleep, resting heart rate, HRV, steps and more, where the export has them. Download it from the brand's app (Oura: Account → Export Data; Fitbit: Google Takeout; Garmin: Export Your Data), then choose the file here. Fully offline; nothing leaves \(Platform.deviceNounPhrase). Each brand's own readiness or sleep score is kept for reference only. Your scores stay yours.")) {
            HStack(spacing: NoopMetrics.space3) {
                Button { presentImporter(.wearable) } label: {
                    Label(wearableImporting ? "Importing…" : "Choose export…", systemImage: "tray.and.arrow.down")
                }
                .buttonStyle(NoopButtonStyle(importButtonKind))
                .disabled(model.hasActiveImport || nutritionImporting || liftingImporting || activityFileImporting || wearableImporting)
                if wearableImporting { ProgressView().controlSize(.small) }
            }
            if let s = wearableSummary {
                Text(s).font(StrandFont.subhead)
                    .foregroundStyle(wearableFailed ? StrandPalette.statusWarningForeground : StrandPalette.statusPositive)
            }
        }
    }

    #if OURA_CLOUD_IMPORT
    /// Oura history import: a one-time, user-initiated, foreground OAuth + API backfill of the user's
    /// own history: an *import* in the same family as the export-file importers above, not a sync
    /// (nothing runs in the background, on a timer, or at launch). `oura.connectAndImport(repo:)`/
    /// `disconnect(repo:)` take `repo` at call time (see the `@StateObject` declaration's note)
    /// rather than storing it in `OuraConnectModel` at construction.
    private var ouraCloudCard: some View {
        card(title: String(localized: "Oura history import"), icon: "circle.circle", tint: StrandPalette.metricPurple,
             subtitle: String(localized: "A one-time import of your own Oura history over the Oura API. Runs only when you tap it.")) {
            VStack(alignment: .leading, spacing: 8) {
                if oura.isConnected {
                    HStack {
                        Button { oura.connectAndImport(repo: repo) } label: { Label("Import again", systemImage: "arrow.clockwise") }
                            .buttonStyle(NoopButtonStyle(importButtonKind))
                        Button(role: .destructive) { oura.disconnect(repo: repo) } label: { Label("Forget Oura access", systemImage: "xmark.circle") }
                            .buttonStyle(NoopButtonStyle(.destructive))
                    }.disabled(oura.busy)
                } else {
                    Button { oura.connectAndImport(repo: repo) } label: {
                        Label(oura.busy ? String(localized: "Working…") : String(localized: "Import your Oura history"),
                              systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(NoopButtonStyle(importButtonKind))
                    .disabled(oura.busy || !oura.isConfigured)
                    if !oura.isConfigured {
                        Text("Add your Oura app credentials to OuraSecrets.xcconfig to enable this.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let s = oura.statusText { Text(s).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
    #endif // OURA_CLOUD_IMPORT

    private func presentImporter(_ target: ImportTarget) {
        importTarget = target
        #if os(iOS)
        // iOS: go through UIDocumentPickerViewController with asCopy:true (DocumentPicker) rather than
        // SwiftUI's `.fileImporter` (#179). asCopy makes iOS DOWNLOAD an iCloud-Drive placeholder and
        // hand us a readable local copy, `.fileImporter` instead returns a security-scoped URL that,
        // for an undownloaded iCloud file, can't be read, and the whole import silently did nothing.
        Task {
            guard let url = await DocumentPicker.importFile(target.allowedContentTypes) else { return } // cancelled
            handlePickedURL(url, for: target)
        }
        #else
        showingImporter = true
        #endif
    }

    private func handleImportResult(_ result: Result<[URL], Error>, for target: ImportTarget) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            handlePickedURL(url, for: target)
        case .failure(let error):
            // Surface the failure instead of swallowing it (#179): a silent return read as "import
            // does nothing", with no clue why.
            NSLog("Import: file picker failed for \(target), \(error.localizedDescription)")
        }
    }

    private func handlePickedURL(_ url: URL, for target: ImportTarget) {
        switch target {
        case .whoop:
            model.importWhoop(url: url)
        case .appleHealth:
            model.importAppleHealth(url: url)
        case .xiaomi:
            model.importXiaomi(url: url)
        case .nutrition:
            importNutrition(url: url)
        case .lifting:
            importLifting(url: url)
        case .activityFile:
            importActivityFile(url: url)
        case .wearable:
            importWearable(url: url)
        }
    }

    // LOCAL PATCH 106: the import bodies moved, unchanged, to `DataSourceImports` (DataSourceImports.swift)
    // so Kern's Data Sources page runs the same code. These wrappers keep this card's state as before.
    private var imports: DataSourceImports { DataSourceImports(model: model, repo: repo, live: live) }

    private func importNutrition(url: URL) {
        nutritionImporting = true
        nutritionSummary = nil
        nutritionFailed = false
        Task {
            let o = await imports.nutrition(url: url)
            nutritionSummary = o.summary
            nutritionFailed = o.failed
            nutritionImporting = false
        }
    }

    private func importLifting(url: URL) {
        liftingImporting = true
        liftingSummary = nil
        liftingFailed = false
        Task {
            let o = await imports.lifting(url: url)
            liftingSummary = o.summary
            liftingFailed = o.failed
            liftingImporting = false
        }
    }

    private func importActivityFile(url: URL) {
        activityFileImporting = true
        activityFileSummary = nil
        activityFileFailed = false
        Task {
            let o = await imports.activityFile(url: url)
            activityFileSummary = o.summary
            activityFileFailed = o.failed
            activityFileImporting = false
        }
    }

    private func importWearable(url: URL) {
        wearableImporting = true
        wearableSummary = nil
        wearableFailed = false
        Task {
            let o = await imports.wearable(url: url)
            wearableSummary = o.summary
            wearableFailed = o.failed
            wearableImporting = false
        }
    }

    private func deleteAppleHealthData() {
        guard !appleHealthDeleting else { return }
        appleHealthDeleting = true
        appleHealthDeletedSummary = nil
        Task {
            appleHealthDeletedSummary = await imports.deleteAppleHealthData()
            appleHealthDeleting = false
        }
    }

    private typealias ImportTarget = DataSourceImportTarget
    private var liveCard: some View {
        // Three-state, consistent with the Live screen's connection pill: a connected-but-
        // not-yet-streaming strap (e.g. an experimental WHOOP 5/MG link) no longer reads as "Not
        // connected" on one screen and "Connected" on another (issue #8).
        // Written as statements rather than a ternary chain: five arms of (StrandTone,
        // LocalizedStringKey) tuples is the shape that pushes this expression past the iOS type-check
        // budget, and it fails in CI rather than here.
        let tone: StrandTone
        let label: LocalizedStringKey
        if live.encryptedBond {
            tone = .positive; label = "Bonded, streaming."
        } else if live.bonded {
            tone = .warning; label = "Live HR (not fully paired)"
        } else if live.connected {
            tone = .warning; label = "Connected."
        } else {
            tone = .critical; label = "Not connected. Open Live to pair."
        }
        return card(title: String(localized: "Strap (Live BLE)"), icon: "antenna.radiowaves.left.and.right", // LOCAL PATCH 231: no brand name on screen
             tint: StrandPalette.accent,
             status: StatePill(label, tone: tone, pulsing: live.connected && !live.bonded),
             subtitle: String(localized: "Pairs directly with your strap over Bluetooth: no strap app, no cloud.")) {
            Text("Heart rate sharing with other devices is in Settings, under Strap.")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// One source as a frosted, domain-tinted NoopCard: a tinted source glyph + title, an optional
    /// status pill on the trailing edge, the explainer line, then the connect/import action(s). The
    /// glyph + accents take the card's `tint` (its colour world); the status pill carries connection
    /// state. Replaces the old flat surfaceRaised rectangle with the shared Bevel card surface.
    @ViewBuilder
    private func card<C: View, S: View>(title: String, icon: String,
                              tint: Color = StrandPalette.accent,
                              status: S = EmptyView(),
                              subtitle: String,
                              @ViewBuilder content: @escaping () -> C) -> some View {
        let forge = NoopVisualStyle.skin == .forge
        return NoopCard(padding: 18, tint: forge ? nil : tint) {
            VStack(alignment: .leading, spacing: NoopMetrics.cardInnerSpacing) {
                HStack(spacing: NoopMetrics.space2 + 2) {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(forge ? StrandPalette.forgeOnAccent : tint)
                        .frame(width: forge ? 40 : 30, height: forge ? 40 : 30)
                        .background(forge ? tint : tint.opacity(0.14), in: RoundedRectangle(cornerRadius: forge ? 11 : 9, style: .continuous))
                        .accessibilityHidden(true)
                    Text(title).font(forge ? StrandFont.subhead.weight(.semibold) : StrandFont.headline).foregroundStyle(StrandPalette.textPrimary)
                    Spacer(minLength: 8)
                    status
                }
                if forge {
                    ForgeExpandableText(text: subtitle)
                } else {
                    Text(subtitle).font(StrandFont.subhead).foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                content()
            }
        }
    }
}
