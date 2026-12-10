import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore
import OuraProtocol
import PolarProtocol
import WhoopStore
import WhoopProtocol

// LOCAL PATCH 113 (not upstream): the Test Centre in Kern's look. Every control of upstream's
// TestCentreView with the same calls, the same gates and the same confirmations: the strap log, the bug
// report with its review-before-share sheet, the daily auto-export, the test modes with their live
// readouts (upstream's panels), the Charge recalibration, the skin-temperature backfill, the environment
// dump, Polar debug logging, the raw-data collector (upstream's page), the WHOOP 5/MG protocol
// diagnostics, the Oura ring experiments and the experimental algorithms. The writes to a strap or ring
// are copied call for call; nothing here sends anything that upstream's page did not.

struct KernTestCentreView: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.connected, $0.encryptedBond, $0.puffinCaptureURL, $0.r22DisableReport, $0.whoop5Variant, $0.worn, String(describing: $0.ecgRawDataGate)] }
    private var live: LiveState { liveWatch.object }
    @EnvironmentObject private var profile: ProfileStore

    @StateObject private var report = TestCentreReport()
    @State private var refreshToken = 0

    @State private var showRecalibrateConfirm = false
    @State private var copied: String?   // LOCAL PATCH 193
    @State private var infoTitle = ""
    @State private var infoMessage = ""
    @State private var showInfo = false
    @State private var skinTempBackfillRunning = false
    @State private var skinTempBackfillStatus: String?

    @State private var debugExportOn = ScheduledDebugExport.isEnabled
    @State private var debugExportMinutes = ScheduledDebugExport.timeMinutes
    @State private var debugExportKeep = ScheduledDebugExport.keepCount
    @State private var showClearExportsConfirm = false

    @AppStorage(PuffinExperiment.defaultsKey) private var puffinExperiments = false
    @AppStorage(PuffinFrameRecorder.enabledKey) private var puffinCapture = false
    @AppStorage(PuffinExperiment.deepDataKey) private var deepDataEnabled = false
    @AppStorage(PuffinExperiment.broadcastHrKey) private var broadcastHrEnabled = false
    @AppStorage(PuffinExperiment.standardHrServiceKey) private var standardHrServiceEnabled = false
    @AppStorage(PuffinExperiment.ecgRawDataKey) private var ecgRawDataEnabled = false
    @AppStorage("selectedWhoopModel") private var selectedWhoopModelRaw = WhoopModel.whoop4.rawValue
    @AppStorage(AppModel.polarDebugLoggingKey) private var polarDebugLogging = false
    @AppStorage(AppModel.ouraOnsetKeyingKey) private var ouraOnsetKeying = false
    @AppStorage(AppModel.ouraNotifyMaskFullKey) private var ouraNotifyMaskFull = false
    @AppStorage(PuffinExperiment.ppgHrSubLagInterpKey) private var ppgHrSubLagInterpEnabled = false
    @AppStorage(PuffinExperiment.hrvReadinessKey) private var hrvReadinessEnabled = false
    @AppStorage(KernOnsetReview.forceKey) private var onsetReviewForce = false   // LOCAL PATCH (Kern 1.1.3)

    @State private var userInfoField: OuraUserInfoField = .height
    @State private var userInfoValueText = ""
    @State private var userInfoRawHex = ""
    @State private var showUserInfoConfirm = false

    private struct PendingFeatureWrite: Identifiable {
        let feature: UInt8
        let mode: UInt8
        var id: String { "\(feature)-\(mode)" }
        var framePreview: String {
            OuraCommands.setFeatureMode(feature, mode: mode).bytes.map { String(format: "%02x", $0) }.joined()
        }
    }
    @State private var pendingFeatureWrite: PendingFeatureWrite?

    private var is5MG: Bool { model.kernStrapIsFiveMG(stored: selectedWhoopModelRaw) }   // LOCAL PATCH 193
    private var ouraPaired: Bool { model.deviceRegistry?.devices.contains { $0.brand == "Oura" } ?? false }
    private var polarIdentity: String? {
        let name = model.deviceRegistry?.devices.first { PolarModel.isPolar(advertisedName: $0.model) }?.model
        return PolarModel.debugIdentification(advertisedName: name)
    }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Test Centre", subtitle: "Turn on a test for the thing that is wrong, wear the strap, then share the report. Everything stays on this phone until you share it.")   // LOCAL PATCH 184
            consoleSection   // LOCAL PATCH 178
            reportSection
            testModesSection
            maintenanceSection
            collectorSection
            if is5MG { protocolSection }
            if ouraPaired { ouraSection }
            algorithmsSection
        }
        .kernPage("Test Centre")   // LOCAL PATCH 184: one page title, in the page
        // LOCAL PATCH 194: no `.id(refreshToken)` here. It rebuilt the whole page on every appear, so coming
        // back from the raw-data collector (a row far down) put the list at its top again. The rows that
        // read a test's state take the token and read again when it moves.
        .onAppear {
            refreshToken &+= 1
            ScheduledDebugExport.activateIfEnabled()
        }
        .sheet(item: $report.pending) { _ in KernReportReviewSheet(report: report) }
        .alert("Recalibrate your Charge baseline?", isPresented: $showRecalibrateConfirm) {
            Button("Recalibrate") { recalibrateCharge() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This restarts the roughly 4-night build-up for Charge and your HRV baseline. Your history stays.")
        }
        .alert("Clear scheduled exports?", isPresented: $showClearExportsConfirm) {
            Button("Clear", role: .destructive) { clearScheduledExports() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This deletes every scheduled strap-log and raw-capture file Kern has saved. This can't be undone.")
        }
        .alert(infoTitle, isPresented: $showInfo) {
            Button("OK", role: .cancel) { }
        } message: { Text(infoMessage) }
    }

    // MARK: Console (LOCAL PATCH 178)

    private var consoleSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            StatementSectionLabel(text: "Live")
            StatementCard {
                NavigationLink(value: KernSettingsRoute.console) {   // LOCAL PATCH 178; 193: by value
                    HStack(spacing: 12) {
                        Image(systemName: "terminal").font(.kern(size: 15, .semibold))
                            .foregroundStyle(Statement.text).frame(width: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Console").font(.kern(.body)).foregroundStyle(Statement.text)
                            Text("What the strap says, live, as it says it").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                    }
                    .frame(minHeight: 52).contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
            }
        }
    }

    // MARK: Report a problem

    private var reportSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            StatementSectionLabel(text: "Report a problem")
            StatementCard {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Strap log").font(.kern(.body)).foregroundStyle(Statement.text)
                        Text("What the app saw; attach it to a bug report").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    }
                    Spacer()
                    // LOCAL PATCH 193: the button says it copied; it gave no sign at all.
                    pill(copied == "log" ? "Copied" : "Copy") { copy("log", live.exportableLogText()) }
                    pill("Save…") {
                        Task {
                            let extra = await DebugDataDiagnostics.dynamicLines(repo: model.repo)
                            FileExport.exportText(live.exportableLogText(extraHeaderLines: extra),
                                                  suggestedName: FileExport.timestampedName("noop-strap-log", ext: "txt"))
                        }
                    }
                }
                .frame(minHeight: 52)
                StatementRule()
                action("Report a bug with my log", "Builds a redacted .zip and shows you what it contains", "paperplane") {
                    report.start(mode: TestCentreView.masterReportMode, live: live, repo: model.repo)
                }
                if let status = report.lastStatus {
                    Text(status).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
                }
                if let reportText = report.copyableReport {
                    StatementRule()
                    action("Copy report.txt", copied == "report" ? "Copied" : "Paste it into the issue if the file will not attach",
                           "doc.on.clipboard") {
                        copy("report", reportText)
                    }
                }
                StatementRule()
                toggle("Daily auto-export of the strap log", $debugExportOn)
                    .onChange(of: debugExportOn) { _, on in ScheduledDebugExport.setEnabled(on) }
                if debugExportOn {
                    StatementRule()
                    DatePicker("Time of day", selection: debugExportTimeBinding, displayedComponents: .hourAndMinute)
                        .frame(minHeight: 48)
                    StatementRule()
                    HStack {
                        Text("Keep").font(.kern(.body)).foregroundStyle(Statement.text)
                        Spacer()
                        Picker("Keep last exports", selection: $debugExportKeep) {
                            ForEach(ScheduledDebugExport.keepOptions, id: \.self) { n in Text("\(n)").tag(n) }
                        }
                        .labelsHidden().pickerStyle(.menu).tint(Statement.dim)
                        .onChange(of: debugExportKeep) { _, n in ScheduledDebugExport.keepCount = n }
                    }
                    .frame(minHeight: 48)
                    StatementRule()
                    action("Run now", "Older exports beyond the number kept are removed", "square.and.arrow.down.on.square") {
                        runScheduledExportNow()
                    }
                    note("On iPhone this is best effort: iOS decides when background tasks run. The files stay on this phone.")
                }
                StatementRule()
                action("Clear scheduled exports", "Deletes every file the daily export saved", "trash", tint: Statement.heart) {
                    showClearExportsConfirm = true
                }
            }
        }
    }

    // MARK: Test modes

    private var testModesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            StatementSectionLabel(text: "Test modes")
            StatementCard {
                let modes = TestCentreLayout.visibleModes(is5MG: is5MG)
                ForEach(Array(modes.enumerated()), id: \.element.id) { index, mode in
                    if index > 0 { StatementRule() }
                    KernTestModeRow(mode: mode, report: report, refresh: refreshToken)
                }
            }
            Text("Each test logs extra detail for one part of the app while you wear the strap, then bundles it for a bug report.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Maintenance

    private var maintenanceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            StatementSectionLabel(text: "Maintenance")
            StatementCard {
                action("Recalibrate Charge baseline", "Asks first; no stored day is deleted", "arrow.triangle.2.circlepath") {
                    showRecalibrateConfirm = true
                }
                StatementRule()
                action(skinTempBackfillRunning ? "Backfilling…" : "Backfill skin-temperature values",
                       "Fills the °C of nights the 21-night rescore never reaches; never overwrites a reading",
                       "thermometer.medium", disabled: skinTempBackfillRunning) {
                    runSkinTempBackfill()
                }
                if let status = skinTempBackfillStatus {
                    note(status)
                }
                // LOCAL PATCH (Kern 1.1.3): to see the falling-asleep check before ten nights are in.
                StatementRule()
                KernSettingsToggle(title: "Show the falling-asleep check",
                                   detail: "The Sleep tab's \"Check when you fall asleep\" card, now, whatever the nights",
                                   isOn: $onsetReviewForce)
                // LOCAL PATCH 193: "Copy environment dump" stood here and copied the very text Strap log's Copy does.
                if let identity = polarIdentity {
                    StatementRule()
                    Toggle(isOn: $polarDebugLogging) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Polar debug logging").font(.kern(.body)).foregroundStyle(Statement.text)
                            Text("\(identity). Logs this to the strap log on each connect, so a Polar bug report shows the model Kern resolved your strap to.")
                                .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .tint(Statement.good).padding(.vertical, 6)
                }
            }
        }
    }

    // MARK: Raw data

    private var collectorSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            StatementSectionLabel(text: "Raw data")
            StatementCard {
                NavigationLink(value: KernSettingsRoute.original(.rawCollector)) {   // LOCAL PATCH 193: by value
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Raw-data collector").font(.kern(.body)).foregroundStyle(Statement.text)
                            Text(live.connected ? String(localized: "Record, review, export and delete 100 Hz motion sessions")
                                                : String(localized: "Connect your strap to start a session"))
                                .font(.kern(.footnote)).foregroundStyle(live.connected ? Statement.dim : Statement.heart)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                    }
                    .frame(minHeight: 52).contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                // LOCAL PATCH 209: the one way left to an original page from Kern's settings. Connection holds
                // every device now; the research probes (read-only strap questions, offered with the Connection
                // test domain on) and the two-strap comparison have not been rebuilt and stay on that page.
                StatementRule()
                NavigationLink(value: KernSettingsRoute.original(.devices)) {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Device probes (original page)").font(.kern(.body)).foregroundStyle(Statement.text)
                            Text("Research probes per device and the two-strap comparison, not yet rebuilt in Kern")
                                .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                    }
                    .frame(minHeight: 52).contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
            }
            Text(is5MG
                 ? String(localized: "Normal sync is unchanged while a session records.")
                 : String(localized: "On a Gen 4 strap this has never been confirmed on real hardware. If nothing records, that result is worth a bug report with your strap log."))
                .font(.kern(.footnote)).foregroundStyle(is5MG ? Statement.dim : Statement.heart).padding(.horizontal, 16)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: 5/MG protocol diagnostics (upstream's calls, unchanged)

    private var protocolSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            StatementSectionLabel(text: "5.0 and MG protocol diagnostics")
            StatementCard {
                toggle("Protocol probes", $puffinExperiments)
                note("Sends experimental protocol queries and records replies in the strap log. Also enables the experimental Gen 5 strap alarm.")
                StatementRule()
                toggle("Broadcast heart rate from the strap", $broadcastHrEnabled)
                    .onChange(of: broadcastHrEnabled) { _, on in model.ble.setBroadcastHr(on) }
                note("Writes the reversible Gen 5 advertising flag for Garmin, Zwift, and compatible gym equipment.")
                StatementRule()
                toggle("Standard heart-rate service on the strap", $standardHrServiceEnabled)
                    .onChange(of: standardHrServiceEnabled) { _, on in model.ble.setStandardHrService(on) }
                note("The strap's own switch for the channel a connected device reads (0x180D). Kern's live heart rate, its R-R intervals and its link watchdog all ride it, so switching it off takes those away.")
                StatementRule()
                toggle("Legacy R22 feature-flag experiment", $deepDataEnabled)
                note("The strap accepts these writes, but Kern has not observed them enabling a separate live stream. This is not the Raw Data Collector.")
                if deepDataEnabled {
                    action("Send legacy R22 enable sequence", "Needs the strap paired and worn", "bolt.badge.automatic",
                           disabled: !live.encryptedBond || !live.worn) {
                        model.ble.enableWhoop5DeepData()
                    }
                }
                action("Clear legacy R22 flags on strap", "Writes the off value and reads each one back", "bolt.slash",
                       disabled: !live.encryptedBond || live.r22DisableReport == BLEManager.deviceConfigProbeWaiting) {
                    model.ble.disableWhoop5DeepData()
                }
                if let result = live.r22DisableReport { note(result) }
                StatementRule()
                toggle("Gen 5 ECG raw-data gate", $ecgRawDataEnabled)
                note("MG-only protocol instrumentation, not a medical ECG feature.")
                if ecgRawDataEnabled {
                    let gateDisabled = !live.encryptedBond || live.whoop5Variant != Whoop5Variant.mg.label
                    HStack(spacing: 8) {
                        pill("Gate on") { model.ble.setEcgRawDataGate(true) }
                        pill("Gate off") { model.ble.setEcgRawDataGate(false) }
                    }
                    .disabled(gateDisabled).opacity(gateDisabled ? 0.5 : 1)
                    .padding(.bottom, 8)
                    if let result = live.ecgRawDataGate { note(result.summary) }
                }
                StatementRule()
                toggle("Passive history and protocol trace", $puffinCapture)
                note("Records frames that already arrive. It does not start sensors and can create large files. Save the trace with its strap log from Report a problem.")
            }
        }
    }

    // MARK: Oura (upstream's calls, unchanged)

    private var userInfoValueBytes: [UInt8]? {
        if userInfoField == .dateOfBirth {
            let cleaned = userInfoRawHex.filter { !$0.isWhitespace }
            guard cleaned.count == userInfoField.valueByteCount * 2 else { return nil }
            var out: [UInt8] = []
            var idx = cleaned.startIndex
            while idx < cleaned.endIndex {
                let next = cleaned.index(idx, offsetBy: 2)
                guard let b = UInt8(cleaned[idx..<next], radix: 16) else { return nil }
                out.append(b); idx = next
            }
            return out
        }
        guard let n = UInt32(userInfoValueText.trimmingCharacters(in: .whitespaces)) else { return nil }
        return try? OuraUserInfoWrite.encodeLE(n, width: userInfoField.valueByteCount)
    }

    private var userInfoFramePreview: String {
        guard let v = userInfoValueBytes, let cmd = try? OuraUserInfoWrite.command(userInfoField, value: v) else {
            return "enter a value"
        }
        return cmd.bytes.map { String(format: "%02x", $0) }.joined()
    }

    private func prefillUserInfoValue() {
        switch userInfoField {
        case .height: userInfoValueText = String(Int(profile.heightCm.rounded()))
        case .weight: userInfoValueText = String(Int(profile.weightKg.rounded()))
        case .gender: userInfoValueText = String(OuraUserInfoWrite.genderCode(forSex: profile.sex))
        case .unit: userInfoValueText = "0"
        case .dateOfBirth: userInfoValueText = ""
        }
    }

    private var ouraSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            StatementSectionLabel(text: "Oura ring")
            StatementCard {
                toggle("Oura onset keying (experimental)", $ouraOnsetKeying)
                note("Keys each Oura sleep night on its stable 0x49 onset and suppresses duplicate re-serves at the source, instead of the shipped end-anchored persist (#1284). Off by default. Watch the strap log for \u{201C}onset-key(#1284)\u{201D} lines.")
                StatementRule()
                toggle("Oura notification mask ff (experimental)", $ouraNotifyMaskFull)
                note("Sends the official app\u{2019}s SetNotification mask (1c 01 ff) instead of Kern\u{2019}s 3f at the next connect. Off by default; the next connect after turning it off is back on 3f.")
                StatementRule()
                userInfoBlock.padding(.vertical, 10)
                StatementRule()
                featureBlock.padding(.vertical, 10)
            }
        }
    }

    private var userInfoBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Oura user-info write (experimental)").font(.kern(.body)).foregroundStyle(Statement.text)
            Text("Writes one 0x20 user-info field to the ring and logs what comes back. Whether 0x20 lands in 0x5c is unknown, and so is the value encoding: try 175 for cm, then 1750 for mm. Date of birth is raw hex only. Tested only on Gen 3 so far.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
            Picker("Field", selection: $userInfoField) {
                Text("Height").tag(OuraUserInfoField.height)
                Text("Sex").tag(OuraUserInfoField.gender)
                Text("Weight").tag(OuraUserInfoField.weight)
                Text("DOB (raw)").tag(OuraUserInfoField.dateOfBirth)
            }
            .pickerStyle(.segmented)
            .onChange(of: userInfoField) { _, _ in prefillUserInfoValue() }
            Group {
                if userInfoField == .dateOfBirth {
                    TextField("18 hex chars (9 bytes)", text: $userInfoRawHex)
                } else {
                    TextField("value", text: $userInfoValueText)
                }
            }
            .padding(.horizontal, 12).frame(minHeight: 36)
            .background(Statement.raised, in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))   // LOCAL PATCH 184: shared size
            Text("Frame: \(userInfoFramePreview)").font(.footnote.monospaced()).foregroundStyle(Statement.dim)
            HStack(spacing: 8) {
                pill("Write to ring") { showUserInfoConfirm = true }
                    .disabled(userInfoValueBytes == nil).opacity(userInfoValueBytes == nil ? 0.5 : 1)
                pill("Write zeros") {
                    _ = model.sourceCoordinator?.ouraSource?.writeUserInfo(
                        field: userInfoField, value: [UInt8](repeating: 0, count: userInfoField.valueByteCount))
                }
            }
        }
        .onAppear { if userInfoValueText.isEmpty { prefillUserInfoValue() } }
        .alert("Write to the ring?", isPresented: $showUserInfoConfirm) {
            Button("Cancel", role: .cancel) { }
            Button("Write", role: .destructive) {
                guard let v = userInfoValueBytes else { return }
                if model.sourceCoordinator?.ouraSource?.writeUserInfo(field: userInfoField, value: v) != true {
                    infoTitle = "Not written"
                    infoMessage = "No connected Oura ring. Connect the ring, then try again."
                    showInfo = true
                }
            }
        } message: {
            Text("Sends \(userInfoFramePreview) to the ring. This changes ring-side config. Restore with the firmware default (height 176, weight 75, sex 2) or write zeros.")
        }
    }

    private var featureBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Oura feature enable (experimental)").font(.kern(.body)).foregroundStyle(Statement.text)
            Text("Enables or disables SpO2, real steps, exercise HR or the CVA PPG sampler through SetFeatureMode, then reads the feature's status again. Unvalidated on Kern's own hardware.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
            featureRow(String(localized: "SpO2"), OuraCommands.featureSpO2)
            featureRow(String(localized: "Real steps"), OuraCommands.featureRealSteps)
            featureRow(String(localized: "Exercise HR"), OuraCommands.featureExerciseHR)
            featureRow(String(localized: "CVA PPG sampler"), OuraCommands.featureCvaPpg)
        }
        .alert("Write to the ring?", isPresented: Binding(
            get: { pendingFeatureWrite != nil },
            set: { if !$0 { pendingFeatureWrite = nil } }
        ), presenting: pendingFeatureWrite) { pending in
            Button("Cancel", role: .cancel) { }
            Button("Write", role: .destructive) {
                if model.sourceCoordinator?.ouraSource?.writeFeatureMode(feature: pending.feature, mode: pending.mode) != true {
                    infoTitle = "Not written"
                    infoMessage = "No connected Oura ring. Connect the ring, then try again."
                    showInfo = true
                }
            }
        } message: { pending in
            Text("Sends \(pending.framePreview) to the ring. Unvalidated on Kern's own hardware (OURA_PROTOCOL.md \u{00A7}7.5). Watch the strap log for the follow-up feature-status read.")
        }
    }

    private func featureRow(_ label: String, _ feature: UInt8) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.kern(.body)).foregroundStyle(Statement.text)
                Text(featureStatusLabel(feature)).font(.kern(.footnote))
                    .foregroundStyle(model.ouraFeatureStatuses[Int(feature)]?.mode == 1 ? Statement.good : Statement.dim)
            }
            Spacer()
            pill("Enable") { pendingFeatureWrite = PendingFeatureWrite(feature: feature, mode: 0x01) }
            pill("Disable") { pendingFeatureWrite = PendingFeatureWrite(feature: feature, mode: 0x00) }
        }
    }

    /// Upstream's reading: `mode` (what the buttons control) first, `status` only as a qualifier.
    private func featureStatusLabel(_ feature: UInt8) -> String {
        guard let st = model.ouraFeatureStatuses[Int(feature)] else { return String(localized: "Unknown") }
        let mode: String
        switch st.mode {
        case 0: mode = String(localized: "Off")
        case 1: mode = String(localized: "Automatic")
        case 2: mode = String(localized: "Requested")
        case 3: mode = String(localized: "Connected live")
        default: mode = String(localized: "Unknown")
        }
        let qualifier: String?
        switch st.status {
        case 0: qualifier = nil
        case 1: qualifier = String(localized: "active")
        case 2: qualifier = String(localized: "searching")
        case 3: qualifier = String(localized: "no PPG")
        case 4: qualifier = String(localized: "cold")
        case 5: qualifier = String(localized: "movement")
        case 6: qualifier = String(localized: "identifying")
        default: qualifier = String(localized: "unknown")
        }
        return qualifier.map { "\(mode) \u{00B7} \($0)" } ?? mode
    }

    // MARK: Experimental algorithms

    private var algorithmsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            StatementSectionLabel(text: "Experimental algorithms")
            StatementCard {
                toggle("HR-from-PPG sub-lag interpolation", $ppgHrSubLagInterpEnabled)
                note("When Kern reconstructs heart rate from the Gen 5 optical waveform for seconds the strap stored no HR, it refines the estimate so it is not stuck in steps of about 16 bpm near a high heart rate. It never overrides a stored HR. Gen 5 only, off by default.")
                StatementRule()
                toggle("HRV readiness (Plews/Altini)", $hrvReadinessEnabled)
                note("A read-only reading of whether your 7-night HRV sits above, inside or below your normal band. Charge is the same whether this is on or off. Early testing, not validated.")
                if hrvReadinessEnabled { hrvReadiness.padding(.bottom, 10) }
            }
            Text("Research alternatives. Opt-in, off by default, not clinical.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
        }
    }

    @ViewBuilder private var hrvReadiness: some View {
        if let r = HRVReadiness.evaluate(avgHrv: model.repo.days.map { $0.avgHrv }) {
            let (word, color): (String, Color) = {
                switch r.tier {
                case .primed: return ("primed", Statement.good)
                case .normal: return ("normal", Statement.text)
                case .suppressed: return ("suppressed", Statement.heart)
                }
            }()
            VStack(alignment: .leading, spacing: 2) {
                Text("HRV readiness: \(word)").font(.kern(.subheadline, .semibold)).foregroundStyle(color)
                Text("7-night baseline \(Int(r.baseline7Ms.rounded())) ms, normal \(Int(r.normalLowMs.rounded())) to \(Int(r.normalHighMs.rounded())) ms\(r.overreachingWatch ? ", overreaching watch" : "")")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            let cfg = Baselines.hrvCfg
            let valid = model.repo.days.reduce(0) { acc, d in
                if let v = d.avgHrv, cfg.minVal <= v && v <= cfg.maxVal { return acc + 1 }
                return acc
            }
            Text("Calibrating (\(valid)/\(HRVReadiness.minNights) nights)").font(.kern(.footnote)).foregroundStyle(Statement.dim)
        }
    }

    // MARK: Actions (upstream's)

    private func recalibrateCharge() {
        Baselines.recalibrateRecoveryBaselines()
        Task {
            await model.intelligence.analyzeRecent()
            await model.repo.refresh()
        }
        infoTitle = String(localized: "Charge baseline recalibrating")
        infoMessage = String(localized: "Kern will re-learn your baseline from tonight's data onward. Your history is kept, and it takes a few nights to settle.")
        showInfo = true
    }

    private func clearScheduledExports() {
        let removed = ScheduledDebugExport.clearScheduledExports()
        infoTitle = String(localized: "Scheduled exports cleared")
        infoMessage = removed > 0 ? String(localized: "Removed \(removed) file(s).") : String(localized: "No scheduled exports to clear.")
        showInfo = true
    }

    private func runSkinTempBackfill() {
        guard !skinTempBackfillRunning else { return }
        skinTempBackfillRunning = true
        skinTempBackfillStatus = String(localized: "Backfilling…")
        Task { @MainActor in
            guard let store = await model.repo.storeHandle() else {
                skinTempBackfillStatus = String(localized: "No on-device store yet.")
                skinTempBackfillRunning = false
                return
            }
            let result = await SkinTempBackfillWalker(store: store).runBackfill()
            live.append(log: result.summary)
            skinTempBackfillStatus = result.summary
            skinTempBackfillRunning = false
            await model.repo.refresh()
        }
    }

    private var debugExportTimeBinding: Binding<Date> {
        Binding(get: {
            var c = DateComponents()
            c.hour = debugExportMinutes / 60
            c.minute = debugExportMinutes % 60
            return Calendar.current.date(from: c) ?? Date()
        }, set: { date in
            let c = Calendar.current.dateComponents([.hour, .minute], from: date)
            let m = (c.hour ?? 7) * 60 + (c.minute ?? 0)
            debugExportMinutes = m
            ScheduledDebugExport.setTimeMinutes(m)
        })
    }

    private func runScheduledExportNow() {
        Task { @MainActor in
            await model.ble.flushPuffinCaptures()
            if let url = ScheduledDebugExport.runNow(captureURL: live.puffinCaptureURL) {
                infoTitle = String(localized: "Strap log exported")
                infoMessage = String(localized: "Saved \(url.lastPathComponent) to Kern's folder in the Files app.")
            } else {
                infoTitle = String(localized: "Export failed")
                infoMessage = String(localized: "Couldn't write the strap log right now.")
            }
            showInfo = true
        }
    }

    // MARK: Pieces

    private func note(_ text: String) -> some View {
        Text(text).font(.kern(.footnote)).foregroundStyle(Statement.dim)
            .fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
    }

    private func toggle(_ title: LocalizedStringKey, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { Text(title).font(.kern(.body)).foregroundStyle(Statement.text) }
            .tint(Statement.good).frame(minHeight: 48)
    }

    /// LOCAL PATCH 193: copies, and names what was copied for a moment so its button can say "Copied".
    private func copy(_ key: String, _ text: String) {
        PlatformPasteboard.copy(text)
        copied = key
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if copied == key { copied = nil }
        }
    }

    private func pill(_ title: LocalizedStringKey, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title).font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.text)
                .padding(.horizontal, 12).frame(minHeight: 32)
                .background(Statement.raised, in: Capsule())
        }
        .buttonStyle(.kernPlain)
    }

    private func action(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, _ symbol: String,
                        tint: Color = Statement.text, disabled: Bool = false,
                        _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.kern(size: 15, .semibold)).foregroundStyle(tint).frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.kern(.body)).foregroundStyle(tint)
                    Text(detail).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
            .frame(minHeight: 52).contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
    }
}

/// One test mode: its toggle (TestCentre.activate/deactivate, the Display monitor started and stopped
/// with it as upstream does), status, blurb, the live readout while it is on, and Share.
private struct KernTestModeRow: View {
    let mode: TestMode
    @ObservedObject var report: TestCentreReport
    var refresh = 0   // LOCAL PATCH 194: moves each time the page shows again
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.logRevision] }
    private var live: LiveState { liveWatch.object }
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    @State private var on = false

    private var elapsed: Double? { TestCentre.startedAt(mode.domain).map { Date().timeIntervalSince($0) } }

    private var capturedUnits: Int? {
        guard on, case .guided = mode.capture else { return nil }
        return CaptureAccumulator.capturedDays(domain: mode.domain, reportText: live.exportableLogText(),
                                               tzOffsetSeconds: TimeZone.current.secondsFromGMT())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $on) {
                HStack(spacing: 12) {
                    Image(systemName: mode.icon).font(.kern(size: 15, .semibold)).foregroundStyle(Statement.accent)   // LOCAL PATCH 184: shared size
                        .frame(width: 32, height: 32).background(Statement.accent.opacity(0.18), in: Circle())
                    VStack(alignment: .leading, spacing: 1) {
                        Text(mode.title).font(.kern(.body)).foregroundStyle(Statement.text)
                        Text(TestCentreLayout.statusText(for: mode, active: on, elapsedSeconds: elapsed, capturedUnits: capturedUnits))
                            .font(.kern(.footnote)).foregroundStyle(on ? Statement.good : Statement.dim)
                    }
                }
            }
            .tint(Statement.good)
            .accessibilityLabel("\(mode.title) test mode")
            .onChange(of: on) { _, isOn in
                if isOn { TestCentre.activate(mode.domain) } else { TestCentre.deactivate(mode.domain) }
                if mode.domain == .display {
                    if isOn { startDisplayMonitor() } else { DisplayPerformanceMonitor.shared.stop() }
                }
            }
            Text(mode.blurb).font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
            if on, hasPanel {
                // LOCAL PATCH 219: the original readout panels as they are, on an inset Kern pane.
                Group {
                    switch mode.domain {
                    case .sleep: SleepReadoutPanel(live: live)
                    case .battery: BatteryReadoutPanel(live: live)
                    case .connection: ConnectionReadoutPanel(live: live)
                    case .recovery: RecoveryReadoutPanel(live: live)
                    case .hrv: HrvReadoutPanel(live: live)
                    case .steps: StepsReadoutPanel(live: live)
                    case .workouts: WorkoutsReadoutPanel(live: live)
                    case .dataImport: ImportReadoutPanel(live: live)
                    case .display: DisplayReadoutPanel(live: live)
                    default: EmptyView()
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Statement.raised.opacity(0.55), in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
                .padding(.top, 4)
            }
            HStack {
                Spacer()
                // Builds a redacted bundle and opens the review sheet; nothing is sent until Share there.
                Button { report.start(mode: mode, live: live, repo: model.repo) } label: {
                    Text("Share").kernReach()   // LOCAL PATCH 194: the word alone was 42 by 19 pt to hit
                }
                .font(.kern(.subheadline, .semibold)).tint(Statement.accent)
            }
        }
        .padding(.vertical, 10)
        .onAppear {
            on = TestCentre.active(mode.domain)
            if mode.domain == .display, on { startDisplayMonitor() }
        }
        .onChange(of: refresh) { _, _ in on = TestCentre.active(mode.domain) }   // LOCAL PATCH 194
    }

    /// LOCAL PATCH 219: the domains with a readout panel (the switch above), so the others get no empty pane.
    private var hasPanel: Bool {
        switch mode.domain {
        case .sleep, .battery, .connection, .recovery, .hrv, .steps, .workouts, .dataImport, .display: return true
        default: return false
        }
    }

    private func startDisplayMonitor() {
        DisplayPerformanceMonitor.shared.emit = { [weak live] line in live?.append(log: line, domain: .display) }
        DisplayPerformanceMonitor.shared.dataVolumeProvider = { [weak model] in await model?.repo.dataVolumeSnapshot() }
        DisplayPerformanceMonitor.shared.start()
    }
}

/// The review-before-share sheet: the exact redacted report.txt, Share and Cancel. Nothing leaves the
/// phone until Share, as in upstream's ReportReviewSheet.
private struct KernReportReviewSheet: View {
    @ObservedObject var report: TestCentreReport
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let preview = report.pending?.gate.previewText ?? ""
        NavigationStack {
            StatementScreen {
                Text("This is exactly what your report will contain. Nothing leaves this phone until you tap Share.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
                    .fixedSize(horizontal: false, vertical: true)
                if report.pending?.modeInactive == true {
                    Text("This test mode is off, so the report has no capture for it. Turn the mode on, reproduce the problem while wearing the strap, then report again.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.heart).padding(.horizontal, 16)
                        .fixedSize(horizontal: false, vertical: true)
                }
                StatementCard {
                    ScrollView {
                        Text(preview.isEmpty ? String(localized: "(nothing to share yet)") : preview)
                            .font(.caption.monospaced()).foregroundStyle(Statement.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(.vertical, 10)
                    }
                    .frame(maxHeight: 360)
                }
                Button {
                    report.confirm(); dismiss()
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(KernButtonStyle()).padding(.horizontal, 16)   // LOCAL PATCH 184
            }
            .navigationTitle("Review before sharing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { report.cancel(); dismiss() } }
            }
        }
    }
}
