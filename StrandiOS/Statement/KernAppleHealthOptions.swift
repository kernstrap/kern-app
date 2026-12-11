import SwiftUI
import StrandDesign
import StrandImport
import WhoopStore

// LOCAL PATCH 103 (not upstream): "All Apple Health options" in Kern's look. The actions of upstream's
// `AppleHealthView` live-sync card, with the same calls: enable, sync now, import history at a chosen
// depth (with progress and stop), refresh permissions, the HRV history rebuild (kept, but behind Kern's
// own warning, see StatementHealthStatusView), and the heart-rate graph experiment. The Apple Health
// readings are on Kern's All metrics page; upstream's page with its charts is one tap away.
// LOCAL PATCH 209: the one Apple Health page, under Sources. The link to the original page is gone: its charts
// by topic are the readings of All metrics, its diagnostics are "What Kern reads and writes", and its pointer
// to Shortcuts Export is the switch of that export, here at the foot.

struct KernAppleHealthOptionsView: View {
    @EnvironmentObject private var health: HealthKitBridge
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore   // LOCAL PATCH (Kern 1.1.12): the calorie calibration's profile
    // LOCAL PATCH (Kern 1.1.12): "Calibrate calories against Apple Watch", which only the old NOOP Forge energy page
    // reached, so no Kern screen could turn it on. Turning it on asks first.
    @State private var calibration: EnergyCalibrationViewState = .off
    @State private var calibrationBusy = false
    @State private var confirmCalibration = false
    @State private var confirmCalibrationReset = false

    @AppStorage("noop.importMonths") private var importMonths = ImportDepth.default.months
    @State private var confirmHrvRebuild = false
    // LOCAL PATCH 193: the two write switches, which sat on a page of their own before this one.
    @AppStorage(HealthKitBridge.energyWriteEnabledKey) private var writeEnergy = true
    @AppStorage(HealthKitBridge.stepsWriteEnabledKey) private var writeSteps = true
    @AppStorage(ShortcutHealthExport.enabledKey) private var shortcutsExport = false   // LOCAL PATCH 209

    private static func depthLabel(_ depth: ImportDepth) -> String {
        switch depth {
        case .oneMonth: return String(localized: "1 month")
        case .oneYear: return String(localized: "1 year")
        case .threeYears: return String(localized: "3 years")
        case .tenYears: return String(localized: "10 years")
        }
    }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Apple Health", subtitle: "")   // LOCAL PATCH 184, 193
            StatementCard { status.padding(.vertical, 8) }
            if let error = health.lastError {
                Text(error).font(.kern(.footnote)).foregroundStyle(Statement.heart).padding(.horizontal, 16)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if health.auth == .authorized {
                StatementSectionLabel(text: "History")
                StatementCard {
                    if health.fullHistoryImporting {
                        progress(String(localized: "Importing Apple Health history"), health.fullHistoryProgress) {
                            health.cancelFullHistoryImport()
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("How far back to read").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                            Picker(String(localized: "How much history to import"), selection: $importMonths) {
                                ForEach(ImportDepth.allCases, id: \.self) { Text(Self.depthLabel($0)).tag($0.months) }
                            }
                            .pickerStyle(.segmented)
                            actionButton("Import Apple Health history", "clock.arrow.trianglehead.counterclockwise.rotate.90",
                                         disabled: health.syncing) {
                                health.startFullHistoryImport(days: ImportDepth.ofMonths(importMonths).days)
                                Task {
                                    while health.fullHistoryImporting { try? await Task.sleep(for: .milliseconds(250)) }
                                    await repo.refresh()
                                }
                            }
                        }
                        .padding(.vertical, 8)
                    }
                }
                Text("Import once to make older values available. Later syncs only refresh recent changes.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)

                StatementSectionLabel(text: "Kern writes")
                StatementCard {
                    KernSettingsToggle(title: "Write energy", detail: "Active and resting energy, hour by hour", isOn: $writeEnergy)
                    StatementRule()
                    KernSettingsToggle(title: "Write steps", detail: "The strap's count, beside the phone's own", isOn: $writeSteps)
                }

                // LOCAL PATCH (Kern 1.1.12)
                StatementSectionLabel(text: "Calories")
                StatementCard {
                    KernSettingsToggle(title: "Calibrate calories against Apple Watch",
                                       detail: calibrationDetail,
                                       isOn: Binding(get: { calibration.status == .active || calibration.status == .learning },
                                                     set: { on in
                                                         if on { confirmCalibration = true }
                                                         else { Task { await setCalibration(false) } }
                                                     }))
                        .disabled(calibrationBusy)
                    if calibration.status == .active || calibration.status == .paused {
                        StatementRule()
                        row("Forget what it learned", "Back to the strap's own estimate", "arrow.counterclockwise",
                            tint: Statement.heart, disabled: calibrationBusy) {
                            confirmCalibrationReset = true
                        }
                    }
                }
                Text("Needs Apple Watch data in Apple Health from times you also wore the strap. Only active calories change; steps, heart rate and resting calories stay the strap's own.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
                    .fixedSize(horizontal: false, vertical: true)

                StatementSectionLabel(text: "Permissions")
                StatementCard {
                    row("Refresh permissions", "Asks for data types added in a later update, such as weight", "checkmark.shield",
                        disabled: health.syncing) {
                        Task {
                            await health.requestAuthorization()
                            await health.sync()
                        }
                    }
                    StatementRule()
                    link("What Kern reads and writes", "The last run, and each kind of data", .healthStatus)
                }
                Text("To disconnect completely: iPhone Settings › Health › Data Access & Devices › Kern.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)

                StatementSectionLabel(text: "Repairs")
                StatementCard {
                    if health.hrvRepairRunning {
                        progress(String(localized: "Rebuilding HRV history"), health.hrvRepairProgress) {
                            health.cancelHrvSdnnRepair()
                        }
                    } else {
                        row("Rebuild HRV history in Apple Health", "Not recommended in this build", "waveform.path.ecg",
                            tint: Statement.heart, disabled: health.syncing || health.fullHistoryImporting) {
                            confirmHrvRebuild = true
                        }
                    }
                    StatementRule()
                    heartRateExperiment.padding(.vertical, 8)
                }
            }

            StatementSectionLabel(text: "Readings")
            StatementCard {
                link("Everything Apple Health gives Kern", "On All metrics, each with its history and chart", .metrics)
            }

            // LOCAL PATCH 209: what was the Shortcuts Export page, for an install without Health access.
            StatementSectionLabel(text: "Without Health access")
            StatementCard {
                KernSettingsToggle(title: "Export for Shortcuts",
                                   detail: "Each time you leave Kern it rewrites On My iPhone › Kern › noop_sync.txt: heart rate, HRV and steps per 15 minutes. A Siri Shortcut reads the file and logs it into Apple Health",
                                   isOn: $shortcutsExport)
            }
            KernSettingsNote(text: "Only needed when this install cannot reach Apple Health itself. The setup guide and the ready-made Shortcut are in the project wiki.")
        }
        .kernPage("Apple Health")   // LOCAL PATCH 184: one page title, in the page
        // LOCAL PATCH (Kern 1.1.12): the calorie calibration asks before it reads anything.
        .task { calibration = await repo.energyCalibrationState() }
        .alert("Let Kern learn from your Apple Watch data?", isPresented: $confirmCalibration) {
            Button("Use my data") { Task { await setCalibration(true) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Kern compares the active calories your Apple Watch saved in Apple Health with its own estimate for the same hours, and learns one correction for your active calories. It is all worked out on this iPhone. Nothing is sent anywhere, and you can turn it off or make Kern forget it at any time.")
        }
        .alert("Forget what Kern learned?", isPresented: $confirmCalibrationReset) {
            Button("Forget", role: .destructive) {
                Task {
                    calibrationBusy = true
                    calibration = await repo.resetEnergyCalibration()
                    calibrationBusy = false
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Active calories go back to the strap's own estimate. Your Apple Health data is not touched.")
        }
        .alert("Rebuild HRV history?", isPresented: $confirmHrvRebuild) {
            Button("Rebuild anyway", role: .destructive) { health.startHrvSdnnRepair() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("In this build the rebuild and the nightly write use different labels for the same night, so the rebuild leaves two HRV samples per night in Apple Health. The fix is upstream pull request 55 and is not in this build yet.")
        }
    }

    /// LOCAL PATCH (Kern 1.1.12): what the calorie calibration is doing, in one line.
    private var calibrationDetail: String {
        switch calibration.status {
        case .off:
            return String(localized: "Off. Active calories are the strap's own estimate")
        case .learning:
            return calibration.sampleDays > 0
                ? String(localized: "Learning, \(calibration.sampleDays) days so far")
                : String(localized: "Learning. Waiting for hours with both the strap and an Apple Watch")
        case .active:
            let factor = calibration.factor.map { "×" + $0.formatted(.number.precision(.fractionLength(2))) } ?? ""
            return String(localized: "On, learned from \(calibration.sampleDays) days: active calories \(factor)")
        case .paused:
            return String(localized: "Paused. What it learned is kept")
        }
    }

    /// LOCAL PATCH (Kern 1.1.12)
    private func setCalibration(_ enabled: Bool) async {
        guard !calibrationBusy else { return }
        calibrationBusy = true
        calibration = await repo.setEnergyCalibrationEnabled(enabled, profile: Repository.analyticsProfile(profile))
        calibrationBusy = false
    }

    @ViewBuilder private var status: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "heart.text.square.fill").font(.kern(size: 18, .semibold))
                    .foregroundStyle(Statement.heart)
                    .frame(width: 40, height: 40).background(Statement.heart.opacity(0.18), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text("Apple Health").font(.kern(.title3, .semibold))
                    Text(stateLine).font(.kern(.footnote)).foregroundStyle(health.auth == .authorized ? Statement.good : Statement.dim)
                }
                Spacer()
            }
            switch health.auth {
            case .unavailable:
                Text("Apple Health isn't available on \(Platform.deviceNounPhrase).")
                    .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
            case .entitlementMissing:
                Text("This install can't connect to Apple Health directly. It was signed with a profile that doesn't include Apple's Health permission, so there's nothing to enable, and Kern won't appear under Settings › Health.")
                    .font(.kern(.subheadline)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
            case .unknown, .denied:
                Text("Read heart rate, HRV, blood oxygen, breathing rate, sleep, steps and energy from Apple Health, and write Kern's strap data back. Everything stays on \(Platform.deviceNounPhrase).")
                    .font(.kern(.subheadline)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                actionButton("Enable Apple Health", "heart.fill", prominent: true, disabled: false) {
                    Task {
                        await health.requestAuthorization()
                        await syncAndRefresh()
                    }
                }
                if health.auth == .denied {
                    Text("If you don't see the prompt, enable Kern under Settings › Health › Data Access & Devices.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                }
            case .authorized:
                actionButton(health.syncing ? "Syncing…" : "Sync now", "arrow.triangle.2.circlepath",
                             disabled: health.syncing) {
                    Task { await syncAndRefresh() }
                }
            }
        }
    }

    private var stateLine: String {
        switch health.auth {
        case .authorized:
            if health.syncing { return String(localized: "Syncing") }
            if let last = health.lastSync { return String(localized: "Connected · synced \(relativeAgo(last.timeIntervalSince1970))") }
            return String(localized: "Connected")
        case .denied: return String(localized: "Not allowed")
        case .entitlementMissing: return String(localized: "Not possible in this install")
        case .unavailable: return String(localized: "Not available")
        case .unknown: return String(localized: "Not connected")
        }
    }

    private func syncAndRefresh() async {
        await HealthSyncRefreshCoordinator.run(
            sync: { await health.sync() },
            refresh: { await model.refreshAfterAppleHealthSync(authorized: health.auth == .authorized) })
    }

    /// Upstream's heart-rate graph experiment: write the same minutes both ways, then say which Apple's
    /// Health app draws.
    @ViewBuilder private var heartRateExperiment: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Heart rate in Apple Health").font(.kern(.body))
                Spacer()
                if health.heartRateExperiment == nil {
                    Text(health.heartRateEncoding == .pointAtBucketMidpoint ? "Points" : "Intervals")
                        .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                }
            }
            if let experiment = health.heartRateExperiment {
                windowLine("Intervals", experiment.intervalWindow, overlap: experiment.intervalExternalOverlap)
                windowLine("Points", experiment.pointWindow, overlap: experiment.pointExternalOverlap)
                Text("Which did the Health app's heart-rate chart draw?").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    Button("Intervals") { Task { await health.finishHeartRateGraphExperiment(result: .intervalVisible) } }
                    Button("Points") { Task { await health.finishHeartRateGraphExperiment(result: .pointVisible) } }
                    Button("Both") { Task { await health.finishHeartRateGraphExperiment(result: .bothVisible) } }
                    Button("Nothing") { Task { await health.finishHeartRateGraphExperiment(result: .neitherVisible) } }
                }
                .buttonStyle(.bordered).tint(Statement.accent)
                .disabled(health.syncing)
            } else {
                Button { Task { await health.startHeartRateGraphExperiment() } } label: {
                    Label("Start the experiment", systemImage: "abacus").font(.kern(.subheadline, .semibold))
                }
                .buttonStyle(.bordered).tint(Statement.accent)
                .disabled(health.syncing)
                Text("Writes two two-hour stretches from three to seven days ago, one as intervals and one as points, so you can look in the Health app and say which its chart draws.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func windowLine(_ label: String, _ window: HealthWriteback.HeartRateExperimentWindow, overlap: Int) -> some View {
        let from = Date(timeIntervalSince1970: TimeInterval(window.startTs))
        let to = Date(timeIntervalSince1970: TimeInterval(window.endTs))
        return HStack {
            Text(label)
            Spacer()
            Text(verbatim: from.formatted(date: .abbreviated, time: .shortened) + "–"
                 + to.formatted(date: .omitted, time: .shortened) + " · ↔︎ \(overlap)")
                .foregroundStyle(Statement.dim)
        }
        .font(.kern(.footnote))
    }

    private func progress(_ title: String, _ value: Double?, stop: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ProgressView(value: value ?? 0).tint(Statement.accent)
            HStack {
                Text("\(title) \(Int(((value ?? 0) * 100).rounded())) %").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                Spacer()
                Button("Stop", action: stop).font(.kern(.subheadline, .semibold)).tint(Statement.heart)
            }
        }
        .padding(.vertical, 8)
    }

    private func actionButton(_ title: String, _ symbol: String, prominent: Bool = false, disabled: Bool,
                              _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Label(title, systemImage: symbol) }
            .buttonStyle(KernButtonStyle(kind: prominent ? .primary : .secondary))   // LOCAL PATCH 184
            .disabled(disabled)
    }

    private func row(_ title: String, _ detail: String, _ symbol: String, tint: Color = Statement.text,
                     disabled: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.kern(size: 15, .semibold)).foregroundStyle(tint).frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.kern(.body)).foregroundStyle(tint)
                    Text(detail).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                }
                Spacer()
            }
            .frame(minHeight: 50).contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
    }

    /// LOCAL PATCH 193: by value, as every settings page.
    private func link(_ title: String, _ detail: String, _ route: KernSettingsRoute) -> some View {
        KernSettingsLink(route, title, detail: detail)
    }
}
