import SwiftUI
import StrandAnalytics
import StrandCore
import StrandDesign
import WhoopStore
import WhoopProtocol

// LOCAL PATCH 101 (not upstream): the Devices page in Kern's look. A list of the paired devices and a page
// for each, over the same `DeviceRegistry` operations, confirmations and copy as upstream's `DevicesView`:
// the re-pair guide, choosing between straps that answered, merging WHOOP entries (typed word, backup
// first), the sync line, make active, rename, restart, stop sync, ECG reading, remove (and pick a new
// active), re-add, delete data, forget, and Add a device (upstream's wizard). Upstream's page stays one tap
// away for the read-only two-strap comparison and the Test Centre research probes.

@MainActor private func kernDeviceIcon(_ device: PairedDevice) -> String {
    if device.sourceKind == .ftms { return "figure.run.treadmill" }
    if device.sourceKind == .huami { return "waveform.path.ecg.rectangle" }
    if device.sourceKind == .liveAppleWatch { return "applewatch" }
    if device.sourceKind == .oura { return "circle.circle" }
    return SourceCoordinator.isWhoop(device) ? "applewatch.side.right" : "heart.circle"
}

@MainActor private func kernDeviceTint(_ device: PairedDevice) -> Color {
    switch device.sourceKind {
    case .oura: return Statement.sleep
    case .ftms: return Statement.energy
    case .huami: return Statement.vitals
    default: return SourceCoordinator.isWhoop(device) ? Statement.good : Statement.heart
    }
}

private func kernPillColor(_ tone: StrandTone) -> Color {
    switch tone {
    case .positive: return Statement.good
    case .warning: return Statement.energy
    case .critical: return Statement.heart
    default: return Statement.dim
    }
}

/// What the page knows about one device right now, resolved once per render the way upstream's card
/// arguments are: live readings belong only to the active, connected device.
private struct KernDeviceState {
    let device: PairedDevice
    let isActive: Bool
    let isLive: Bool
    let bondRefused: Bool
    let pairingHint: String?
    let reconnecting: Bool
    let batteryPct: Int?
    let batteryMv: Int?
    let packSocPct: Double?
    let firmware: String?
    let historyLayout: Int?

    @MainActor
    init(_ device: PairedDevice, live: LiveState, pairedCount: Int) {
        self.device = device
        let active = device.status == .active
        isActive = active
        isLive = active && live.connected
        bondRefused = active && live.connected && live.pairingHint != nil
        pairingHint = active ? live.pairingHint : nil
        reconnecting = active && live.rebootInProgress && !live.connected
        batteryPct = isLive
            ? LiveConsoleReadout.batteryPercent(activeIsWhoop: SourceCoordinator.isWhoop(device),
                                                whoopPct: live.batteryPct, ringPct: live.ouraBatteryPct)
            : nil
        batteryMv = isLive ? live.batteryMv : nil
        packSocPct = (isLive && DeviceFamily.isWhoop5Registry(model: device.model, brand: device.brand))
            ? live.packSocPct : nil
        firmware = FirmwareAttribution.resolve(
            live: active ? live.strapFirmware : nil,
            perDevice: SourceCoordinator.isWhoop(device)
                ? FirmwareAttribution.prefKey(peripheralId: device.peripheralId)
                    .flatMap { UserDefaults.standard.string(forKey: $0) } : nil,
            legacyGlobal: SourceCoordinator.isWhoop(device)
                ? UserDefaults.standard.string(forKey: "noop.lastFirmware") : nil,
            pairedCount: pairedCount)
        historyLayout = isLive ? live.strapRange?.firmwareLayout : nil
    }

    var pill: DevicePillState {
        DevicePillState.resolve(isArchived: device.status == .archived, isActive: isActive,
                                isReconnecting: reconnecting, bondRefused: bondRefused, isLiveConnected: isLive)
    }

    var seenLine: String {
        if device.status == .archived { return String(localized: "Removed · data kept") }
        if bondRefused { return String(localized: "Connected, but not paired") }
        if isLive { return String(localized: "Connected now") }
        return String(localized: "Last seen \(relativeAgo(TimeInterval(device.lastSeenAt)))")
    }
}

// MARK: - The list

/// LOCAL PATCH 209: the list is a section of Connection (`embedded`), the one home of the strap and every
/// device. Standing alone it is only the debug page's.
struct KernDevicesView: View {
    @EnvironmentObject private var model: AppModel
    var embedded = false

    var body: some View {
        if embedded {
            if let registry = model.deviceRegistry {
                KernDevicesContent(registry: registry, embedded: true)
            } else {
                StatementSectionLabel(text: "Devices")
                StatementCard {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Getting your devices ready").font(.kern(.body))
                    }
                    .padding(.vertical, 10)
                }
            }
        } else {
            page
        }
    }

    private var page: some View {
        Group {
            if let registry = model.deviceRegistry {
                KernDevicesContent(registry: registry)
            } else {
                StatementScreen {
                    StatementHeader(title: "Devices", subtitle: "")   // LOCAL PATCH 184
                    StatementCard {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Getting your devices ready").font(.kern(.body))
                        }
                        .padding(.vertical, 10)
                    }
                }
            }
        }
        .kernPage("Devices")   // LOCAL PATCH 184: one page title, in the page
    }
}

private struct KernDevicesContent: View {
    @ObservedObject var registry: DeviceRegistry
    var embedded = false   // LOCAL PATCH 209: inside Connection, without a page and title of its own
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var modelWatch = KernWatched.model { [$0.whoopFoldError, $0.whoopFoldMoved, $0.whoopFoldOffered] }
    private var model: AppModel { modelWatch.object }
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.reconnectGuide] }
    private var live: LiveState { liveWatch.object }

    @State private var showAdd = false
    @State private var showMerge = false
    @State private var mergeText = ""

    private var current: [PairedDevice] { registry.devices.filter { $0.status != .archived } }
    private var removed: [PairedDevice] { registry.devices.filter { $0.status == .archived } }

    var body: some View {
        Group {
            if embedded {
                VStack(alignment: .leading, spacing: 14) { sections }
            } else {
                StatementScreen {
                    StatementHeader(title: "Devices", subtitle: "")   // LOCAL PATCH 184
                    sections
                }
            }
        }
        .task(id: registry.devices.count) { await model.refreshWhoopFoldOffer() }
        .sheet(isPresented: $showAdd) {
            KernAddDeviceWizard(live: live) { showAdd = false }   // LOCAL PATCH 216
                .environmentObject(model)
                .environmentObject(live)
        }
        .sheet(isPresented: $showMerge) { mergeSheet }
    }

    @ViewBuilder private var sections: some View {
            if let guide = live.reconnectGuide {
                notice("Can't connect: your strap's pairing was reset", guide, Statement.energy)
            }
            KernStrapChoiceCard(ble: model.ble,   // LOCAL PATCH 218: Kern's card
                            onPick: { model.pickHeardStrap($0) },
                            onDismiss: { model.ble.clearStrapChoice() })
            if let moved = model.whoopFoldMoved {
                StatementCard {
                    HStack(alignment: .top, spacing: 10) {
                        ProgressView()
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Merging your strap entries").font(.kern(.body, .semibold))
                            Text("Your strap's history is moving into one strap entry. Nothing is deleted. \(moved) readings so far.")
                                .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 8)
                }
            } else if model.whoopFoldOffered {
                mergeOffer
            }
            if !embedded { syncLine }   // LOCAL PATCH 209: Connection's strap card says it already

            StatementSectionLabel(text: current.count == 1 ? String(localized: "1 device")
                                                           : String(localized: "\(current.count) devices"))
            StatementCard {
                ForEach(Array(current.enumerated()), id: \.element.id) { index, device in
                    if index > 0 { StatementRule() }
                    row(device)
                }
                if !current.isEmpty { StatementRule() }
                Button { showAdd = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "plus").font(.kern(size: 15, .bold)).foregroundStyle(Statement.accent)   // LOCAL PATCH 184: shared size
                            .frame(width: 36, height: 36).background(Statement.accent.opacity(0.18), in: Circle())
                        Text("Add a device").font(.kern(.body, .semibold)).foregroundStyle(Statement.accent)
                        Spacer()
                    }
                    .frame(minHeight: 52).contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
            }

            if !removed.isEmpty {
                StatementSectionLabel(text: "Removed, data kept")
                StatementCard {
                    ForEach(Array(removed.enumerated()), id: \.element.id) { index, device in
                        if index > 0 { StatementRule() }
                        row(device)
                    }
                }
            }

            Text("Gen 4 and Gen 5 straps are Kern's primary, fully supported straps. Other heart-rate straps are an early, in-development addition: they stream live heart rate and HRV, but not the deeper sleep and recovery data.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
                .fixedSize(horizontal: false, vertical: true)

            // LOCAL PATCH 209: the link to the original Devices page left; its research probes and two-strap
            // comparison are one row of the Test Centre now.
    }

    private func row(_ device: PairedDevice) -> some View {
        let state = KernDeviceState(device, live: live, pairedCount: registry.devices.count)
        let pill = state.pill
        let tint = kernDeviceTint(device)
        return NavigationLink(value: KernSettingsRoute.device(device.id)) {   // LOCAL PATCH 193: by value
            HStack(spacing: 12) {
                Image(systemName: kernDeviceIcon(device))
                    .font(.kern(size: 15, .semibold)).foregroundStyle(tint)
                    .frame(width: 36, height: 36).background(tint.opacity(0.18), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(StrapDisplayName.clean(device.displayName)).font(.kern(.body, .semibold)).foregroundStyle(Statement.text)
                    HStack(spacing: 5) {
                        if pill.showsDot { Circle().fill(kernPillColor(pill.tone)).frame(width: 7, height: 7) }
                        Text(LocalizedStringKey(pill.label)).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        if device.sourceKind == .oura { Text("· Beta").font(.kern(.footnote)).foregroundStyle(Statement.energy) }
                    }
                }
                Spacer(minLength: 8)
                if let pct = state.batteryPct {
                    Text("\(pct) %").font(.kern(.subheadline, .semibold)).monospacedDigit()
                        .foregroundStyle(pct < 15 ? Statement.heart : Statement.text)
                }
                Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
            }
            .frame(minHeight: 56)
            .contentShape(Rectangle())
            .opacity(device.status == .archived ? 0.6 : 1)
        }
        .buttonStyle(.kernPlain)
    }

    @ViewBuilder private var syncLine: some View {
        switch SyncChipState.resolve(live: live) {
        case .syncing(let chunks, _):
            line("arrow.triangle.2.circlepath", chunks > 0 ? String(localized: "Syncing… \(chunks) chunks")
                                                           : String(localized: "Syncing…"), Statement.accent)
        case .synced(let ago):
            line("checkmark.circle.fill", String(localized: "Strap history synced \(ago) ago"), Statement.good)
        case .experimentalLive:
            line("checkmark.circle.fill", String(localized: "Connected; strap history sync is experimental on this strap"), Statement.dim)
        case .hidden:
            EmptyView()
        }
    }

    private func line(_ symbol: String, _ text: String, _ tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).foregroundStyle(Statement.dim)
        }
        .font(.kern(.subheadline))
        .padding(.horizontal, 16)
    }

    private func notice(_ title: String, _ text: String, _ tint: Color) -> some View {
        StatementCard {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.kern(.body, .semibold))
                    Text(text).font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 8)
        }
    }

    // MARK: Merging WHOOP entries

    private var mergeOffer: some View {
        StatementCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("Several strap entries").font(.kern(.body, .semibold))
                Text("If these are straps you replaced over time, merge them into one strap entry. All readings are kept and your active strap stays connected. Keep them separate if they belong to different people.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                if let error = model.whoopFoldError {
                    Text(error).font(.kern(.footnote)).foregroundStyle(Statement.heart).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    Button("Merge") { mergeText = ""; showMerge = true }
                        .buttonStyle(.borderedProminent).tint(Statement.accent)
                    Button("Keep separate") { model.declineWhoopFold() }
                        .buttonStyle(.bordered).tint(Statement.dim)
                }
                .font(.kern(.subheadline, .semibold))
            }
            .padding(.vertical, 8)
        }
    }

    private var mergeWord: String { String(localized: "MERGE", comment: "Word typed to confirm merging WHOOP entries") }

    private var mergeMatches: Bool {
        mergeText.trimmingCharacters(in: .whitespacesAndNewlines)
            .compare(mergeWord, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    private var mergeSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Merge strap entries?").font(.kern(.title3, .semibold))
            if let keeper = model.whoopFoldKeeper {
                Text("\(StrapDisplayName.clean(keeper.displayName)) stays connected. The readings of every other strap entry move into it.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("This can't be undone in the app. Kern saves a full backup to Files › Kern › Backups first, and merges nothing if that fails.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
            Text("Type \(mergeWord) to confirm.").font(.kern(.footnote)).foregroundStyle(Statement.dim)
            TextField(mergeWord, text: $mergeText)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.characters)
                .padding(12)
                .background(Statement.raised, in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))   // LOCAL PATCH 184: shared size
            HStack {
                Button("Cancel", role: .cancel) { showMerge = false }.buttonStyle(.bordered).tint(Statement.dim)
                Spacer()
                Button("OK") {
                    showMerge = false
                    Task { await model.foldWhoopEntries() }
                }
                .buttonStyle(.borderedProminent).tint(Statement.accent)
                .disabled(!mergeMatches)
            }
        }
        .padding(20)
        .foregroundStyle(Statement.text)
        .presentationDetents([.medium])
        .presentationBackground(Statement.ground)
    }
}

// MARK: - One device

/// LOCAL PATCH 193: a device's page as `KernSettingsRoute.device` opens it, from the registry the app holds.
struct KernDevicePage: View {
    @EnvironmentObject private var model: AppModel
    let deviceId: PairedDevice.ID

    var body: some View {
        if let registry = model.deviceRegistry {
            KernDeviceDetailView(registry: registry, deviceId: deviceId)
        } else {
            StatementScreen { StatementHeader(title: "Device", subtitle: "Getting your devices ready") }
        }
    }
}

private struct KernDeviceDetailView: View {
    @ObservedObject var registry: DeviceRegistry
    let deviceId: PairedDevice.ID

    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.connected, $0.backfilling, $0.logRevision, $0.lastFrameAtUnix, $0.strapRange?.newestUnix, $0.batterySamples.last?.soc] }
    private var live: LiveState { liveWatch.object }
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PuffinExperiment.ecgKey) private var ecgEnabled = false

    @State private var confirmActive = false
    @State private var renaming = false
    @State private var nameDraft = ""
    @State private var confirmRemove = false
    @State private var confirmRestart = false
    @State private var confirmDeleteData = false
    @State private var confirmForget = false
    @State private var pickNewActive = false
    @State private var ecgOpen = false

    private var device: PairedDevice? { registry.devices.first { $0.id == deviceId } }
    private var activatable: [PairedDevice] {
        registry.devices.filter { $0.status != .archived && !$0.isImportSource }
    }
    private var currentActiveName: String {
        registry.devices.first { $0.status == .active }.map { StrapDisplayName.clean($0.displayName) } ?? String(localized: "Your current strap")
    }

    /// #987: the clock line and the 1970 warning, from the same parsers as upstream's card. Active only.
    private var clock: (line: String, warning: String?)? {
        guard live.connected else { return nil }
        let deviceClock = ConnectionReadout.clockCorrelatedDevice(logLines: live.log)
        guard deviceClock != nil || live.strapRange != nil || live.lastFrameAtUnix != nil else { return nil }
        let latched = ConnectionReadout.clockLatchedLabel(deviceClockUnix: deviceClock,
                                                          strapNewestUnix: live.strapRange?.newestUnix)
        let frame = ConnectionReadout.lastFrameLabel(lastFrameUnix: live.lastFrameAtUnix,
                                                     nowUnix: Int(Date().timeIntervalSince1970))
        let warning = ConnectionReadout.rtcWarning(deviceClockUnix: deviceClock,
                                                   strapNewestUnix: live.strapRange?.newestUnix,
                                                   batteryPct: live.batterySamples.last?.soc)
        return (String(localized: "Clock latched: \(latched) · last frame \(frame)"), warning)
    }

    var body: some View {
        Group {
            if let device {
                content(device)
            } else {
                // Forgotten: the entry is gone from the registry.
                StatementScreen {
                    StatementCard { Text("This device is no longer in your list.").padding(.vertical, 10) }
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func content(_ device: PairedDevice) -> some View {
        let state = KernDeviceState(device, live: live, pairedCount: registry.devices.count)
        let profile = DeviceCapabilityProfile.make(for: device)
        let tint = kernDeviceTint(device)
        let pill = state.pill
        let archived = device.status == .archived
        StatementScreen {
            VStack(spacing: 8) {
                Image(systemName: kernDeviceIcon(device))
                    .font(.kern(size: 30, .semibold)).foregroundStyle(tint)
                    .frame(width: 72, height: 72).background(tint.opacity(0.18), in: Circle())
                Text(StrapDisplayName.clean(device.displayName)).font(.kern(.title2, .bold)).multilineTextAlignment(.center)
                if StrapDisplayName.clean(profile.displayModel) != StrapDisplayName.clean(device.displayName) {
                    Text(StrapDisplayName.clean(profile.displayModel)).font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                }
                HStack(spacing: 6) {
                    if pill.showsDot { Circle().fill(kernPillColor(pill.tone)).frame(width: 8, height: 8) }
                    Text(LocalizedStringKey(pill.label)).font(.kern(.subheadline, .semibold))
                        .foregroundStyle(kernPillColor(pill.tone))
                    if device.sourceKind == .oura { Text("· Beta").font(.kern(.subheadline)).foregroundStyle(Statement.energy) }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)

            if state.bondRefused, let hint = state.pairingHint {
                StatementCard {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Pairing needs attention", systemImage: "exclamationmark.triangle.fill")
                            .font(.kern(.body, .semibold)).foregroundStyle(Statement.energy)
                        Text(hint).font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 8)
                }
            }

            StatementCard {
                if let pct = state.batteryPct {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Battery").font(.kern(.body))
                            Spacer()
                            Text("\(pct) %").font(.kern(.body, .semibold)).monospacedDigit()
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Statement.raised)
                                Capsule().fill(pct < 15 ? Statement.heart : pct < 35 ? Statement.energy : Statement.good)
                                    .frame(width: geo.size.width * CGFloat(pct) / 100)
                            }
                        }
                        .frame(height: 8)
                    }
                    .padding(.vertical, 8)
                    StatementRule()
                }
                fact("Status", state.seenLine)
                if let fw = state.firmware { StatementRule(); fact("Firmware", fw) }
                if let mv = state.batteryMv {
                    StatementRule(); fact("Battery voltage", String(format: "%.2f V", locale: .current, Double(mv) / 1000))
                }
                if let soc = state.packSocPct {
                    StatementRule(); fact("Battery pack", String(format: "%.1f %%", locale: .current, soc))
                }
                if let layout = state.historyLayout { StatementRule(); fact("History layout", "v\(layout)") }
                if state.isActive, let clock {
                    StatementRule()
                    VStack(alignment: .leading, spacing: 3) {
                        Text(clock.line).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        if let warning = clock.warning {
                            Text(warning).font(.kern(.footnote)).foregroundStyle(Statement.energy).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 8)
                }
            }

            StatementSectionLabel(text: "What it does")
            StatementCard {
                VStack(alignment: .leading, spacing: 8) {
                    if device.sourceKind == .oura && !state.isLive && device.status == .paired {
                        Text("Paired locally. Kern owns this ring while it holds the key. If you reset it again or set it up in the Oura app, Kern no longer owns it and you would re-add it to take it over.")
                            .font(.kern(.footnote)).foregroundStyle(Statement.energy).fixedSize(horizontal: false, vertical: true)
                    }
                    Label { Text(kernWords(profile.captures)) } icon: { Image(systemName: "waveform.path.ecg").foregroundStyle(tint) }
                    Label { Text(kernWords(profile.powers)) } icon: { Image(systemName: "bolt.fill").foregroundStyle(tint) }
                    if !profile.footnote.isEmpty {
                        Text(kernWords(profile.footnote)).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    }
                }
                .font(.kern(.subheadline))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 8)
            }

            StatementCard {
                if !state.isActive && !device.isImportSource {
                    action(archived ? "Make active again" : "Make active", "bolt.fill", Statement.accent) {
                        if archived { registry.setActive(device.id) } else { confirmActive = true }
                    }
                    StatementRule()
                }
                action("Rename", "pencil", Statement.text) {
                    nameDraft = device.nickname ?? StrapDisplayName.clean(device.displayName)
                    renaming = true
                }
                if state.isLive && SourceCoordinator.isWhoop(device) && !model.ble.isWhoop4 {
                    StatementRule()
                    action("Restart the strap", "arrow.clockwise", Statement.text) { confirmRestart = true }
                }
                if state.isLive && live.backfilling && SourceCoordinator.isWhoop(device) {
                    StatementRule()
                    action("Stop sync", "stop.circle", Statement.text) { model.ble.abortBackfill() }
                }
                if state.isActive && ecgEnabled && SourceCoordinator.isWhoop(device) {
                    StatementRule()
                    action("ECG reading", "waveform.path.ecg.rectangle", Statement.text) { ecgOpen = true }   // LOCAL PATCH 194: red is for Remove alone
                }
                StatementRule()
                if archived {
                    action("Delete this device's data", "trash", Statement.heart) { confirmDeleteData = true }
                    StatementRule()
                    action("Forget device", "trash.slash", Statement.heart) { confirmForget = true }
                } else {
                    action("Remove", "minus.circle", Statement.heart) { confirmRemove = true }
                }
            }
        }
        .alert("Make this your active strap?", isPresented: $confirmActive) {
            Button("Cancel", role: .cancel) {}
            Button("Make active") { registry.setActive(device.id) }
        } message: {
            Text("Make \(StrapDisplayName.clean(device.displayName)) your active strap? From now on it provides your live data. \(currentActiveName)'s history stays exactly as it is. Only new days come from \(StrapDisplayName.clean(device.displayName)).")
        }
        .alert("Rename device", isPresented: $renaming) {
            TextField("Name", text: $nameDraft)
            Button("Cancel", role: .cancel) {}
            Button("Save") { registry.rename(device.id, to: nameDraft) }
        } message: {
            // LOCAL PATCH 193: "Give Apple Apple Watch a name": the model of a watch already begins with its maker.
            Text("Give \(StrapDisplayName.clean(device.model.lowercased().hasPrefix(device.brand.lowercased()) ? device.model : "\(device.brand) \(device.model)")) a name you'll recognise.")
        }
        .alert("Remove this device?", isPresented: $confirmRemove) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { remove(device) }
        } message: {
            Text("Remove \(StrapDisplayName.clean(device.displayName))? Kern will stop connecting to it. Its recorded data is kept and you can re-add it any time.")
        }
        .alert("Restart this strap?", isPresented: $confirmRestart) {
            Button("Cancel", role: .cancel) {}
            Button("Restart") { model.rebootStrap() }
        } message: {
            Text("Restart \(StrapDisplayName.clean(device.displayName))? It disconnects for about 30 seconds while it reboots, then reconnects on its own. Your recorded data is kept.")
        }
        .alert("Delete all of this device's data?", isPresented: $confirmDeleteData) {
            Button("Cancel", role: .cancel) {}
            Button("Delete data", role: .destructive) {
                let id = device.id
                Task {
                    guard let store = await model.repo.storeHandle() else { return }
                    await model.intelligence.withScoringHeld { await registry.deleteDeviceData(id, store: store) }
                }
            }
        } message: {
            Text("This permanently deletes all data recorded from \(StrapDisplayName.clean(device.displayName)). This can't be undone.")
        }
        .alert("Forget this device?", isPresented: $confirmForget) {
            Button("Cancel", role: .cancel) {}
            Button("Forget device", role: .destructive) {
                let id = device.id
                Task {
                    guard let store = await model.repo.storeHandle() else { return }
                    await model.intelligence.withScoringHeld { await registry.forget(id, store: store) }
                }
                dismiss()
            }
        } message: {
            Text("Kern removes this device from your list and deletes its recorded data here. You can re-pair the strap to pull its recent history back.")
        }
        .alert("Pick a new active strap", isPresented: $pickNewActive) {
            ForEach(activatable) { other in
                Button(StrapDisplayName.clean(other.displayName)) { registry.setActive(other.id) }
            }
            Button("Leave none active", role: .cancel) {}
        } message: {
            Text("You removed your active strap. Choose which paired strap provides your live data, or leave none active and pair one later.")
        }
        .sheet(isPresented: $ecgOpen) {
            KernEcgReadingSheet(controller: model.ecgReading, onClose: { ecgOpen = false })   // LOCAL PATCH 216
                .environmentObject(model.repo)
        }
    }

    /// Upstream's `confirmRemove`: release the link (so the strap can be paired again), archive the entry,
    /// and when it was the active one with others left, ask which takes over.
    private func remove(_ device: PairedDevice) {
        let wasActive = device.status == .active
        model.ble.forgetDevice(device.peripheralId)
        registry.archive(device.id)
        if wasActive && !activatable.filter({ $0.id != device.id }).isEmpty {
            pickNewActive = true
        }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.kern(.body))
            Spacer(minLength: 8)
            Text(value).font(.kern(.subheadline)).foregroundStyle(Statement.dim).multilineTextAlignment(.trailing)
        }
        .frame(minHeight: 44)
    }

    private func action(_ title: String, _ symbol: String, _ tint: Color, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.kern(size: 15, .semibold)).foregroundStyle(tint).frame(width: 24)
                Text(title).font(.kern(.body)).foregroundStyle(tint == Statement.text ? Statement.text : tint)
                Spacer()
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
    }
}

extension AppModel {
    /// LOCAL PATCH 193: "is the strap a 5 or MG?", asked in one place. The active strap's own entry answers
    /// when it names its family; the family last chosen or seen on a link (`selectedWhoopModel`, which every
    /// page read by itself) only when the entry does not. With an MG paired and that setting never written,
    /// Steps and sharing called the strap a WHOOP 4.0 on the page after the one that called it an MG.
    @MainActor func kernStrapIsFiveMG(stored: String) -> Bool {
        if let active = deviceRegistry?.devices.first(where: { $0.status == .active && SourceCoordinator.isWhoop($0) }),
           !active.model.isEmpty, active.model.caseInsensitiveCompare("WHOOP") != .orderedSame {
            return DeviceFamily.isWhoop5Registry(model: active.model, brand: active.brand)
        }
        return stored == WhoopModel.whoop5mg.rawValue
    }
}

/// LOCAL PATCH 193: the original app's sentences about a device, in the names Kern's pages use (it said
/// "Strain" and "Health Monitor" on a page whose neighbours say Effort and Vitals, and cited an issue number).
private func kernWords(_ text: String) -> String {
    var out = text
    for (old, new) in [(" + Health Monitor", " and Vitals"), (" (#78)", ""),
                       ("the live console + Strain", "live heart rate and Strain"), ("NOOP", "Kern")] {
        out = out.replacingOccurrences(of: old, with: new)
    }
    return out
}
