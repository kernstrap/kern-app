import SwiftUI
import StrandDesign
import StrandCore
import WhoopProtocol

// LOCAL PATCH 115 (not upstream): Strap experiments in Kern's look. Upstream SettingsView's Lab card,
// its WHOOP 5/MG card and its Oura all-day heart-rate card, with the same stored keys, the same gates and
// the same writes and confirmations copied call for call:
// - R22 enable (`enableWhoop5DeepData`, needs bond and wear), the undo (`disableWhoop5DeepData`, needs
//   the bond and not while a run is in flight), and the "Clear the R22 flags on your strap?" dialog when
//   the switch goes off; the disable report and its Dismiss (`clearR22DisableReport`);
// - the MG ECG raw-data gate (`setEcgRawDataGate(true/false)`, needs bond and an MG) with its read-back;
// - frame recording, the optical phase marker (sends nothing to the strap) and the three exports.
// The ECG capture switch is not repeated here: it is the "ECG readings" switch in Settings › Experiments
// (the same key), which also stops a running capture when turned off.

struct KernStrapExperimentsView: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.deepPacketsThisSession, String(describing: $0.ecgRawDataGate), $0.encryptedBond, $0.puffinCaptureCount, $0.puffinCaptureURL, $0.r22DisableReport, $0.r22FlagsAccepted, $0.whoop5Variant, $0.worn] }
    private var live: LiveState { liveWatch.object }

    @AppStorage("selectedWhoopModel") private var selectedWhoopModelRaw = WhoopModel.whoop4.rawValue
    @AppStorage(PuffinExperiment.stressPersonalBaselineKey) private var stressPersonalBaselineEnabled = true   // LOCAL PATCH 251
    @AppStorage(PuffinExperiment.exerciseVO2maxKey) private var exerciseVO2maxEnabled = false
    @AppStorage(PuffinExperiment.effortStrengthBonusKey) private var effortStrengthBonusEnabled = false
    @AppStorage(HealthspanFeature.defaultsKey) private var healthspanEnabled = false
    @AppStorage(RhythmAgeFeature.defaultsKey) private var rhythmAgeEnabled = false
    /// LOCAL PATCH 274/275: the same stored keys the shared SettingsView Lab card writes. This page is
    /// the iOS mirror of that card and must carry the same switches, or the iOS wearer never sees them.
    @AppStorage(HealthObserverPrefs.storageKey) private var quietObserversEnabled = false
    @AppStorage(LowPowerSyncPrefs.storageKey) private var lowPowerSyncEnabled = false
    @AppStorage(AppModel.ouraAllDayLiveHRKey) private var ouraAllDayLiveHREnabled = false
    @AppStorage(PuffinExperiment.defaultsKey) private var puffinExperiments = false
    @AppStorage(PuffinExperiment.deepDataKey) private var deepDataEnabled = false
    @AppStorage(PuffinExperiment.ecgRawDataKey) private var ecgRawDataEnabled = false
    @AppStorage(PuffinFrameRecorder.enabledKey) private var puffinCapture = false

    @State private var confirmingDeepDataDisable = false
    @State private var showOpticalPhasePicker = false
    @State private var opticalPhaseStatus = ""
    @State private var rawAndLogBusy = false
    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var showAlert = false

    private var showFiveMGControls: Bool { model.kernStrapIsFiveMG(stored: selectedWhoopModelRaw) }   // LOCAL PATCH 193
    private var r22FlagCount: Int { Whoop5Config.enableR22Sequence.count }
    private var ecgVariantIsMG: Bool { live.whoop5Variant == Whoop5Variant.mg.label }
    private var ecgGateReady: Bool { live.encryptedBond && ecgVariantIsMG }
    private var deepDataButtonDisabled: Bool { !live.encryptedBond || !live.worn }
    private var deepDataDisableButtonDisabled: Bool {
        !live.encryptedBond || live.r22DisableReport == BLEManager.deviceConfigProbeWaiting
    }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Strap experiments", subtitle: "Unfinished features. Off by default; turn one off again any time.")   // LOCAL PATCH 184
            labSection
            if model.repo.activeDeviceIsOura { ouraSection }
            if showFiveMGControls { fiveMGSection }
        }
        .kernPage("Strap experiments")   // LOCAL PATCH 184: one page title, in the page
        .alert("Clear the R22 flags on your strap?",
                            isPresented: $confirmingDeepDataDisable) {
            Button("Clear flags on strap") { model.ble.disableWhoop5DeepData() }
            Button("Just stop sending", role: .cancel) { }
        } message: {
            Text("Turning this switch off only stops Kern sending the unlock. The flags it already wrote stay on the strap until something clears them. Kern can write the off value to all 16 now and read each one back so you can see what the strap actually stores. Needs the strap connected and bonded.")
        }
        .alert("Mark optical experiment phase",
                            isPresented: $showOpticalPhasePicker) {
            ForEach(PuffinOpticalExperimentPhase.allCases, id: \.self) { phase in
                Button(phase.displayName) { markOpticalPhase(phase) }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("A marker starts the selected phase and ends the previous one. This only timestamps the local capture file; it sends nothing to the strap.")
        }
        .alert(alertTitle, isPresented: $showAlert) {
            Button("OK", role: .cancel) { }
        } message: { Text(alertMessage) }
    }

    // MARK: Lab (scores and estimates; nothing here talks to the strap)

    private var labSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            StatementSectionLabel(text: "Scores and estimates")
            StatementCard {
                toggle("Personal stress baseline", $stressPersonalBaselineEnabled)
                note("Compares your hourly stress with how your days usually run, instead of with the calm hours of the same day. Kern's Stress figure, the average of the day's hours, needs it to mean anything. Needs a few worn days. Tuned on one person so far. Never feeds recovery or illness scores.")   // LOCAL PATCH 251
                StatementRule()
                toggle("Training-based VO₂max", $exerciseVO2maxEnabled)
                note("Estimates VO₂max from runs and walks with distance and heart rate, including measured climbs. Shown on Training Load beside the weekly estimate, compared with Apple Watch. Not counted as evidence until that comparison passes.")
                StatementRule()
                toggle("Strength in Effort", $effortStrengthBonusEnabled)
                    .onChange(of: effortStrengthBonusEnabled) { _, _ in
                        // Only days with a rated strength session change; every other day is reused.
                        Task { await model.intelligence.reanalyzeHistoryReusingUnchangedDays(); await model.repo.refresh() }
                    }
                note("Strength sessions you rate after training add to Strain beyond your heart rate, more for a harder rating and a longer session. Unrated sessions add nothing. Calibrated against the strap maker's own scores on an assumed effort of 7 out of 10.")
                StatementRule()
                toggle("AgeLess", $healthspanEnabled)
                    .onChange(of: healthspanEnabled) { _, on in
                        if on { Task { await model.intelligence.analyzeRecent(); await model.repo.refresh() } }
                    }
                note("Beta. An age from nine measures of sleep, activity and fitness over six months, with the steps that would help most. Opens from Body. Needs 30 nights. A motivation tool, not a medical age.")
                StatementRule()
                toggle("Daily rhythm", $rhythmAgeEnabled)
                    .onChange(of: rhythmAgeEnabled) { _, on in
                        if on { Task { await model.intelligence.rescoreRhythmAgeNow(); await model.repo.refresh() } }
                    }
                note("Gen 5 only. How your day moves over a week, compared with a large study, as a rhythm age. Opens from Body. Needs three days worn day and night. Beta, not a medical age.")
                StatementRule()
                // MARK: LOCAL PATCH 275: all-day low-power sync — same key and same wording as the shared
                //       SettingsView Lab card, so the catalog entry and the stored value are shared too.
                toggle("Low-power sync", $lowPowerSyncEnabled)
                if lowPowerSyncEnabled { KernLowPowerIntervalPicker() }   // LOCAL PATCH (Kern 1.1.11)
                note("Runs the overnight trickle all day: syncs triggered by the strap wait for the chosen interval instead of syncing on every event, so the phone does less work between charges. Opening Kern or tapping Sync now still syncs at full speed right away. The trade is staleness: on-screen data can be as old as the interval, and live heart rate is not as immediate.")
                StatementRule()
                // MARK: LOCAL PATCH 274: quiet Health observers — this page is iOS-only, so no #if here.
                toggle("Quiet Apple Health observers", $quietObserversEnabled)
                note("Stops Kern waking itself up for the data it just wrote to Apple Health. With this on, Apple Health only wakes Kern for heart rate, sleep and other data written by other apps and devices. If Apple Health rejects the filter, Kern falls back to the old behaviour and the export log says which mode ran.")
            }
        }
    }

    // MARK: Oura

    private var ouraSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            StatementSectionLabel(text: "Oura ring")
            StatementCard {
                toggle("All-day heart rate and HRV", $ouraAllDayLiveHREnabled)
                note("Your Oura ring only measures daytime heart rate while Kern keeps it in that mode, and Kern stops asking whenever the screen has been off for five minutes. On, Kern keeps asking through the day and stops only for your usual night, learned from your sleep history, so the night is unchanged. Costs ring battery. Until enough nights are learned it behaves as if off. A Gen 4 or Gen 5 strap is not affected.")
            }
        }
    }

    // MARK: WHOOP 5 / MG

    private var fiveMGSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            StatementSectionLabel(text: "Gen 5 protocol")
            StatementCard {
                toggle("Protocol probes", $puffinExperiments)
                note("On a Gen 5 connection Kern sends a realtime-stream request after the handshake and logs what comes back. Sharing your strap log with this on helps map the protocol.")
                StatementRule()
                r22Block
                StatementRule()
                ecgGateBlock
                StatementRule()
                captureBlock
            }
            Text("Developer experiments for protocol features Kern has not mapped yet. Normal recording and sync do not need them.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var r22Block: some View {
        toggle("Unlock deep data (R22)", $deepDataEnabled)
            // Upstream #174: turning the switch off offers the real undo; turning it on writes nothing yet.
            .onChange(of: deepDataEnabled) { _, on in if !on { confirmingDeepDataDisable = true } }
        note("Legacy R22 feature-flag experiment. The strap accepts these writes, but Kern has not observed them enabling a separate live stream. It writes persistent strap settings and may do nothing on your firmware.")
        if deepDataEnabled {
            action("Send enable sequence to strap", "bolt.badge.automatic", disabled: deepDataButtonDisabled) {
                model.ble.enableWhoop5DeepData()
            }
            note(!live.encryptedBond
                 ? String(localized: "Needs the full encrypted bond: close the strap's own app and pair the strap to Kern first (a live-HR-only link can't carry the unlock).")
                 : live.worn ? String(localized: "Wear the strap, tap once, then let it sync and share your strap log.")
                             : String(localized: "Put the strap on first. The deep stream is on-wrist only."))
            action("Turn deep data back off", "bolt.slash", disabled: deepDataDisableButtonDisabled) {
                model.ble.disableWhoop5DeepData()
            }
            note(!live.encryptedBond
                 ? String(localized: "Needs the full encrypted bond: close the strap's own app and pair the strap to Kern first (a live-HR-only link can't carry the write).")
                 : String(localized: "Writes the off value to all 16 flags and reads each one back, so you see what the strap stores rather than just that it acked. Kern tries one flag first and stops if the strap refuses it. Clearing the flags is not the same as watching the deep records stop: check that by syncing afterwards."))
            if live.r22FlagsAccepted > 0 {
                note(live.r22FlagsAccepted >= r22FlagCount
                     ? String(localized: "Strap accepted all \(r22FlagCount) R22 flags")
                     : String(localized: "Strap accepted \(live.r22FlagsAccepted)/\(r22FlagCount) R22 flags…"),
                     tint: live.r22FlagsAccepted >= r22FlagCount ? Statement.good : Statement.dim)
            }
            if live.deepPacketsThisSession > 0 {
                note(live.deepPacketsThisSession == 1
                     ? String(localized: "1 type-0x2F historical-offload frame seen outside our sync. These are history, not a live R22 stream (#494).")
                     : String(localized: "\(live.deepPacketsThisSession) type-0x2F historical-offload frames seen outside our sync. These are history, not a live R22 stream (#494)."))
            } else if live.r22FlagsAccepted >= r22FlagCount {
                note("Flags accepted, but the enable sequence doesn't start a separate live stream. The deep records arrive as part of the normal history sync (#494).")
            }
        }
        // Outside the switch on purpose, as upstream: the report is about what is on the strap.
        if let report = live.r22DisableReport {
            if report == BLEManager.deviceConfigProbeWaiting {
                note("Clearing R22 flags and reading each one back…")
            } else {
                Text(report).font(.caption.monospaced()).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled).padding(.bottom, 6)
                action("Dismiss disable report", "xmark") { model.ble.clearR22DisableReport() }
            }
        }
    }

    @ViewBuilder private var ecgGateBlock: some View {
        toggle("ECG raw-data gate (MG only)", $ecgRawDataEnabled)
        note("Your strap lists a device-config key enable_raw_data_w_ecg. On a medical-grade Gen 5 strap with no ECG subscription it reads '0' while the ECG commands answer and send nothing (#891). Nobody knows whether flipping it produces ECG data.")
        if ecgRawDataEnabled {
            note("This writes a setting that STAYS ON YOUR STRAP until you change it back; closing Kern won't undo it. \"Turn gate off\" writes '0' again, in one tap. Only this one key is ever written.",
                 tint: Statement.energy)
            action("Turn gate on (write '1')", "waveform.path.ecg", disabled: !ecgGateReady) { model.ble.setEcgRawDataGate(true) }
            action("Turn gate off (write '0')", "arrow.uturn.backward", disabled: !ecgGateReady) { model.ble.setEcgRawDataGate(false) }
            note(!live.encryptedBond
                 ? String(localized: "Needs the full encrypted bond: close the strap's own app and pair the strap to Kern first (a live-HR-only link can't carry a config write).")
                 : !ecgVariantIsMG
                   ? String(localized: "Waiting for your strap to identify itself as the medical-grade model. Only the medical-grade Gen 5 strap has ECG electrodes, so Kern won't write this key to anything else.")
                   : String(localized: "One tap writes the key; Kern then reads it back off the strap and reports the value it actually stores. The write's own \"success\" is not treated as proof."))
            if let report = live.ecgRawDataGate {
                // Only a confirmed read-back is shown as positive, as upstream.
                note(report.summary, tint: report.verdict == .confirmed ? Statement.good
                                           : report.verdict == .unchanged ? Statement.energy : Statement.dim)
            }
        }
    }

    @ViewBuilder private var captureBlock: some View {
        toggle("Record frames to a file", $puffinCapture)
        note("Saves every raw Gen 5 frame (with a timestamp and the live heart rate) to a JSON file you can share. It only records frames the strap already sent and never writes to the strap.")
        if puffinCapture {
            action("Mark optical phase…", "flag.fill") { showOpticalPhasePicker = true }
            action("Export optical experiment…", "square.and.arrow.up") { exportOpticalExperiment() }
            if !opticalPhaseStatus.isEmpty { note(opticalPhaseStatus) }
        }
        if live.puffinCaptureCount > 0 {
            note(live.puffinCaptureCount == 1 ? String(localized: "1 frame captured this session.")
                                              : String(localized: "\(live.puffinCaptureCount) frames captured this session."))
            action("Export frames…", "square.and.arrow.up") { exportPuffinCaptures() }
            action(rawAndLogBusy ? "Exporting…" : "Export raw + log", "square.and.arrow.up.on.square",
                   disabled: rawAndLogBusy) { exportRawAndLog() }
        }
    }

    // MARK: Actions (upstream's)

    private func markOpticalPhase(_ phase: PuffinOpticalExperimentPhase) {
        if model.ble.markWhoop5OpticalPhase(phase) {
            opticalPhaseStatus = String(localized: "Marked: \(phase.displayName)")
        } else {
            opticalPhaseStatus = String(localized: "Marker wasn't saved. Keep frame recording on and try again.")
        }
    }

    private func exportPuffinCaptures() {
        Task { @MainActor in
            await model.ble.flushPuffinCaptures()
            guard let src = live.puffinCaptureURL else { return }
            FileExport.exportFile(at: src, suggestedName: FileExport.timestampedName("noop-raw-capture", ext: "json"))
        }
    }

    private func exportOpticalExperiment() {
        guard let src = model.ble.whoop5OpticalExperimentURL() else {
            alertTitle = String(localized: "Nothing to export")
            alertMessage = String(localized: "No Gen 5 deep buffers or phase markers have been recorded yet.")
            showAlert = true
            return
        }
        FileExport.exportFile(at: src,
                              suggestedName: FileExport.timestampedName("kern-gen5-optical-experiment", ext: "jsonl"))
    }

    private func exportRawAndLog() {
        rawAndLogBusy = true
        Task { @MainActor in
            defer { rawAndLogBusy = false }
            await model.ble.flushPuffinCaptures()
            guard let capture = live.puffinCaptureURL else {
                alertTitle = String(localized: "Nothing to export")
                alertMessage = String(localized: "No raw capture has been recorded yet this session.")
                showAlert = true
                return
            }
            let stamp = FileExport.timestamp()
            let extra = await DebugDataDiagnostics.dynamicLines(repo: model.repo)
            await FileExport.exportPair(
                file: capture, fileSuggestedName: "noop-raw-capture-\(stamp).json",
                text: live.exportableLogText(extraHeaderLines: extra),
                textSuggestedName: "noop-strap-log-\(stamp).txt")
        }
    }

    // MARK: Pieces

    private func note(_ text: String, tint: Color = Statement.dim) -> some View {
        Text(text).font(.kern(.footnote)).foregroundStyle(tint)
            .fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
    }

    private func toggle(_ title: LocalizedStringKey, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { Text(title).font(.kern(.body)).foregroundStyle(Statement.text) }
            .tint(Statement.good).frame(minHeight: 48)
    }

    private func action(_ title: LocalizedStringKey, _ symbol: String, disabled: Bool = false,
                        _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.kern(size: 15, .semibold)).foregroundStyle(Statement.accent).frame(width: 24)
                Text(title).font(.kern(.body)).foregroundStyle(Statement.text)
                Spacer()
            }
            .frame(minHeight: 46).contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
    }
}
