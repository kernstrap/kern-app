import SwiftUI
import Charts
import StrandAnalytics
import WhoopStore

/// LOCAL PATCH 75: the strap's battery on one page. Every figure is one the strap reports and the
/// store already keeps: level, voltage and the charging flag in the `battery` table, the time left
/// from upstream's `BatteryEstimator`. The rate, the last charge and the night's cost are
/// `KernBattery`'s.
struct KernBatteryView: View {
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.batteryMv, $0.batteryPct, $0.charging, $0.connected, $0.packSocPct, $0.kernBatteryLevel, $0.batterySamples.count, $0.batteryRatedHours] }
    private var live: LiveState { liveWatch.object }
    @EnvironmentObject private var repo: Repository
    @AppStorage(LowPowerSyncPrefs.storageKey) private var lowPowerSync = false   // LOCAL PATCH (Kern 1.1.3)
    @AppStorage(HealthObserverPrefs.storageKey) private var quietObservers = false   // LOCAL PATCH (Kern 1.1.3)
    @EnvironmentObject private var profile: ProfileStore
    @Environment(\.sleepPresentationStore) private var sceneSleepStore

    private enum Span: String, CaseIterable { case charge = "This charge", month = "30 days", charges = "Charges" }

    @State private var readings: [(ts: Int, soc: Double)] = []
    @State private var lastMv: Int?
    @State private var summary: KernBattery.Summary?
    @State private var night: (start: Int, end: Int)?
    @State private var span: Span = .charge
    @State private var loaded = false

    private var level: Double? { live.kernBatteryLevel ?? readings.last?.soc }   // LOCAL PATCH 193: the one funnel
    private var estimate: BatteryEstimator.Estimate? { live.batteryEstimate }
    private var hoursLeft: Double? {
        if let estimate { return KernBattery.hoursLeft(estimate) }   // LOCAL PATCH 169: faster below 20 %
        guard let level, let perDay = summary?.perDay, perDay > 0 else { return nil }
        // LOCAL PATCH 193: the same end as the line above (10 %, faster below 20 %); this one ran to 0 %,
        // so the page gave a later day with the strap out of reach than with it connected.
        // And counted from the reading it rests on: a level two days old has two days less ahead of it.
        let stale = live.connected ? 0 : readings.last.map { max(0, Date().timeIntervalSince1970 - Double($0.ts)) / 3600 } ?? 0
        return max(0, KernBattery.hoursLeft(remainingHours: level / perDay * 24, currentSoc: level) - stale)
    }
    private var tint: Color {
        guard let level else { return Statement.dim }
        return level < 15 ? Statement.heart : level < 35 ? Statement.energy : Statement.good
    }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Battery", subtitle: "")   // LOCAL PATCH 184
            hero
            StatementTileGrid {
                // LOCAL PATCH 192: each tile carries its line icon, as the tiles of the other pages do.
                StatementTile(label: "Use per day", value: summary?.perDay.map { String(format: "%.1f", locale: .current, $0) } ?? "–", unit: "%",
                              color: Statement.good, icon: "chart.line.downtrend.xyaxis",
                              note: summary?.perDay == nil ? "Needs six hours off the charger"
                                  : summary?.lastCharge == nil ? "Average over the readings Kern has" : "Average since the last charge")
                StatementTile(label: "Last charged", value: lastChargedText, color: Statement.good, icon: "bolt", note: lastChargedNote)
                StatementTile(label: "Overnight", value: nightUse.map { String(format: "%.1f", locale: .current, $0) } ?? "–", unit: "%",
                              color: Statement.good, icon: "moon", note: nightNote)
                StatementTile(label: "Voltage", value: voltageText, unit: "V", color: Statement.good, icon: "minus.plus.batteryblock",
                              note: "Falls as the battery empties")
            }
            StatementCard {
                KernEyebrow(text: span == .charges ? "Charges" : span == .month ? "Last 30 days"
                                : summary?.lastCharge == nil ? "Since the first reading" : "Since the last charge",
                            trailing: span == .charge && hoursLeft != nil ? "dashed: forecast" : nil,
                            icon: "battery.75percent", tint: Statement.good)
                    .padding(.bottom, 8)
                if span == .charges { chargeList } else { chart }
                // LOCAL PATCH 192: the range switch of the other charts.
                KernSegment(labels: Span.allCases.map(\.rawValue),
                            selection: Binding(get: { Span.allCases.firstIndex(of: span) ?? 0 }, set: { span = Span.allCases[$0] }),
                            fill: true)
                    .padding(.top, 12)
            }
            StatementCard {
                StatementRow(label: "Charging", value: live.connected ? (live.charging == true ? "Yes" : "No") : "Strap not connected")
                StatementRule()
                StatementRow(label: "Battery pack",
                             value: live.packSocPct.map { String(format: "Attached, %.0f %%", $0) } ?? "Not attached")
                StatementRule()
                StatementRow(label: "Last reading", value: readings.last.map { stamp($0.ts) } ?? "None yet")
            }
            StatementCard {
                NavigationLink(value: KernSettingsRoute.notifications) {   // LOCAL PATCH 97
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Battery alerts").font(.kern(.body))
                            Text("Low battery, and a warning when it would not last the night")
                                .font(.kern(.footnote)).foregroundStyle(Statement.dim).multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                    }
                    .padding(.vertical, 8).contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
            }
            // LOCAL PATCH (Kern 1.1.3): the phone's battery switches, here as well as under Strap experiments, so
            // they can be found from Battery. Same stored keys, so the two places cannot disagree.
            StatementCard {
                KernEyebrow(text: "Phone battery saving", icon: "leaf.fill", tint: Statement.good).padding(.bottom, 4)
                saver("Low-power sync", $lowPowerSync,
                      "In the background Kern syncs on a fixed interval instead of at every strap event, and works out "
                      + "today's scores after each sync. Opening Kern or tapping Sync now syncs at once.")
                if lowPowerSync { KernLowPowerIntervalPicker().padding(.bottom, 6) }   // LOCAL PATCH (Kern 1.1.11)
                StatementRule()
                saver("Quiet Apple Health observers", $quietObservers,
                      "Apple Health no longer wakes Kern for the data Kern itself just wrote there.")
                StatementRule()
                NavigationLink(value: KernSettingsRoute.strapExperiments) {
                    HStack {
                        Text("Both also live under Strap experiments").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                    }
                    .padding(.vertical, 8).contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
            }
            Text("The strap reports its level every few minutes while connected. It does not report battery health or a count of charges.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
        }
        .kernPage("Battery")   // LOCAL PATCH 184: one page title, in the page
        .task(id: "\(repo.refreshSeq)|\(Int(live.batteryPct ?? -1))") { await load() }
    }

    // MARK: Parts

    /// LOCAL PATCH (Kern 1.1.3): one battery-saving switch with what it does.
    private func saver(_ title: String, _ isOn: Binding<Bool>, _ detail: String) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.kern(.body))
                Text(detail).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(Statement.good)
        .padding(.vertical, 6)
    }

    private var hero: some View {
        StatementCard {
            HStack(alignment: .center, spacing: 14) {
                batteryGlyph
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(level.map { String(Int($0.rounded())) } ?? "–")
                        .font(.kern(size: 46, .semibold)).tracking(-1).monospacedDigit()   // LOCAL PATCH 192: Geist, as every head figure
                    Text("%").font(.kern(.title3, .semibold)).foregroundStyle(Statement.dim)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(leftText).font(.kern(.subheadline, .semibold)).multilineTextAlignment(.trailing)
                    if let note = leftNote {
                        Text(note).font(.kern(.footnote)).foregroundStyle(Statement.dim).multilineTextAlignment(.trailing)
                    }
                }
            }
            .padding(.vertical, 6)
            .accessibilityElement(children: .combine)
        }
    }

    private var batteryGlyph: some View {
        HStack(spacing: 2) {
            RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous)   // LOCAL PATCH 184: shared size
                .stroke(Statement.dim, lineWidth: 2)
                .frame(width: 58, height: 28)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous).fill(tint)
                        .frame(width: max(4, 50 * (level ?? 0) / 100), height: 20).padding(.leading, 4)
                }
            Capsule().fill(Statement.dim).frame(width: 3, height: 10)
        }
        .accessibilityHidden(true)
    }

    private var chart: some View {
        let now = Int(Date().timeIntervalSince1970)
        let from = span == .month ? now - 30 * 86_400 : (summary?.runStartTs ?? readings.first?.ts ?? now)
        let shown = readings.filter { $0.ts >= from }
        let forecastEnd: Int? = span == .charge ? hoursLeft.map { now + Int($0 * 3600) } : nil
        return Group {
            if shown.count < 2 {
                Text(loaded ? "Not enough readings yet." : "Loading")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).frame(maxWidth: .infinity, minHeight: 150)
            } else {
                Chart {
                    ForEach(shown, id: \.ts) { reading in
                        AreaMark(x: .value("Time", date(reading.ts)), y: .value("Level", reading.soc))
                            .foregroundStyle(tint.opacity(0.14))
                        LineMark(x: .value("Time", date(reading.ts)), y: .value("Level", reading.soc),
                                 series: .value("Kind", "Level"))
                            .foregroundStyle(tint).lineStyle(StrokeStyle(lineWidth: 2.2, lineJoin: .round))
                    }
                    if let forecastEnd, let last = shown.last {
                        LineMark(x: .value("Time", date(last.ts)), y: .value("Level", last.soc), series: .value("Kind", "Forecast"))
                            .foregroundStyle(Statement.dim).lineStyle(StrokeStyle(lineWidth: 1.6, dash: [3, 4]))
                        // LOCAL PATCH 193: the line ends where the strap stops recording (10 %), the day the head names; it ran to 0.
                        LineMark(x: .value("Time", date(forecastEnd)), y: .value("Level", BatteryEstimator.cutoffSocPct), series: .value("Kind", "Forecast"))
                            .foregroundStyle(Statement.dim).lineStyle(StrokeStyle(lineWidth: 1.6, dash: [3, 4]))
                    }
                }
                .chartYScale(domain: 0...100)
                .chartYAxis { AxisMarks(position: .trailing, values: [0, 50, 100]) { AxisGridLine(); AxisValueLabel() } }
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
                .frame(height: 160)
                .accessibilityLabel("Battery level over time")
            }
        }
    }

    @ViewBuilder private var chargeList: some View {
        let charges = (summary?.charges ?? []).reversed()
        if charges.isEmpty {
            Text("No charge recorded yet. Kern has readings since \(readings.first.map { stamp($0.ts) } ?? "today").")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).frame(maxWidth: .infinity, minHeight: 90, alignment: .leading)
        } else {
            ForEach(Array(charges.enumerated()), id: \.offset) { index, charge in
                if index > 0 { StatementRule() }
                StatementRow(label: stamp(charge.endTs),
                             detail: Statement.duration(minutes: Double(charge.endTs - charge.startTs) / 60),
                             value: "\(Int(charge.fromPct.rounded())) to \(Int(charge.toPct.rounded()))", unit: "%")
            }
        }
    }

    // MARK: Words

    private var leftText: String {
        if live.connected, live.charging == true { return "Charging" }
        guard let hours = hoursLeft else { return level == nil ? "No reading yet" : "Working out the time left" }
        if hours < 48 { return "About \(Int(hours.rounded())) hours left" }
        // LOCAL PATCH 194: halves under ten days and no ",0" ("About 6,0 days left"); "About" does not carry a tenth.
        let days = hours / 24
        let halves = (days * 2).rounded() / 2
        let text = days >= 10 || halves == halves.rounded() ? String(Int((days >= 10 ? days : halves).rounded()))
            : String(format: "%.1f", locale: .current, halves)
        return "About \(text) days left"
    }

    private var leftNote: String? {
        if live.connected, live.charging == true { return nil }
        guard let hours = hoursLeft else { return live.connected ? nil : "Strap not connected" }
        let end = Date().addingTimeInterval(hours * 3600)
        let day = { (d: Date) in d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
        if let estimate, estimate.currentSoc > KernBattery.tailFrom {
            let charge = Date().addingTimeInterval(KernBattery.hoursToCharge(estimate) * 3600)
            return "20 % around \(day(charge)), stops recording around \(day(end))"
        }
        return "Stops recording around \(day(end))"
    }

    private var lastChargedText: String {
        guard let charge = summary?.lastCharge else { return "–" }
        return date(charge.endTs).formatted(.dateTime.day().month(.abbreviated))
    }

    private var lastChargedNote: String {
        guard let charge = summary?.lastCharge else {
            return readings.first.map { "Before \(date($0.ts).formatted(.dateTime.day().month(.abbreviated))), when Kern's readings begin" } ?? "No readings yet"
        }
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: date(charge.endTs)),
                                                   to: Calendar.current.startOfDay(for: Date())).day ?? 0
        let ago = days == 0 ? "Today" : days == 1 ? "Yesterday" : "\(days) days ago"
        return "\(ago), to \(Int(charge.toPct.rounded())) %"
    }

    private var nightUse: Double? {
        guard let night else { return nil }
        return KernBattery.used(from: night.start, to: night.end, samples: readings)
    }

    private var nightNote: String {
        guard let night else { return "No night yet" }
        guard nightUse != nil else { return "No readings across last night" }
        return "Last night, \(Statement.clock(date(night.start))) to \(Statement.clock(date(night.end)))"
    }

    private var voltageText: String {
        guard let mv = (live.connected ? live.batteryMv : nil) ?? lastMv else { return "–" }
        return String(format: "%.2f", locale: .current, Double(mv) / 1000)
    }

    private func date(_ ts: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(ts)) }

    private func stamp(_ ts: Int) -> String {
        let d = date(ts)
        return Calendar.current.isDateInToday(d) ? "\(Statement.clock(d)) today"
            : d.formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }

    private func load() async {
        guard let store = await repo.storeHandle() else { loaded = true; return }
        let now = Int(Date().timeIntervalSince1970)
        let rows = (try? await store.batterySamples(deviceId: repo.deviceId, from: now - 60 * 86_400, to: now + 3600, limit: 20_000)) ?? []
        readings = rows.compactMap { row in row.soc.map { (ts: row.ts, soc: $0) } }
        lastMv = rows.last(where: { $0.mv != nil })?.mv
        summary = KernBattery.summary(samples: readings)
        let day = await StatementDay.load(repo: repo, profile: profile, sleepStore: sceneSleepStore ?? repo.sleepPresentation)
        night = day.night.map { (start: $0.session.startTs, end: $0.session.endTs) }
        loaded = true
    }
}

extension LiveState {
    /// LOCAL PATCH 193: the strap's level, resolved in one place for every page: the live figure, else the
    /// last one this link banked, else the last one in the store. Today's pill, Browse, Settings, Recording,
    /// Connection and the Battery page each read it another way, so with the strap out of reach one said 61
    /// and the next said "–".
    var kernBatteryLevel: Double? {
        var level = batteryPct ?? batterySamples.last?.soc ?? kernStoredBattery
        #if DEBUG
        // Simulator shots of a copy with no battery readings show a level (`-kernDebugBattery 64`).
        if level == nil, UserDefaults.standard.object(forKey: "kernDebugBattery") != nil {
            level = UserDefaults.standard.double(forKey: "kernDebugBattery")
        }
        #endif
        guard let level, level.isFinite else { return nil }
        return min(100, max(0, level))
    }
}

/// LOCAL PATCH 193: reads the last stored level once the store is up and after every refresh, for
/// `LiveState.kernBatteryLevel`. No size, no look: it sits behind the root.
struct KernStoredBatteryLoader: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var live: LiveState { KernWatched.live }
    @EnvironmentObject private var repo: Repository

    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .task(id: repo.refreshSeq) {
                guard let soc = await repo.latestBattery()?.soc else { return }
                if live.kernStoredBattery != soc { live.kernStoredBattery = soc }
            }
            #if DEBUG
            // LOCAL PATCH 194: the simulator has no strap, so every page was only ever seen saying "Not connected".
            // `-kernDebugConnected YES` (Debug builds) holds the state the pages read at "connected, fully paired,
            // 64 %, 58 bpm" with no link behind it: a button that needs the strap is live and sends into nothing.
            .task {
                guard UserDefaults.standard.bool(forKey: "kernDebugConnected") else { return }
                while !Task.isCancelled {
                    if !live.connected { live.connected = true }
                    if !live.bonded { live.bonded = true }
                    if !live.encryptedBond { live.encryptedBond = true }   // the fully paired state, as on the phone
                    if live.batteryPct == nil {
                        live.batteryPct = UserDefaults.standard.object(forKey: "kernDebugBattery") != nil
                            ? UserDefaults.standard.double(forKey: "kernDebugBattery") : 64
                    }
                    if live.heartRate == nil { live.heartRate = 58 }
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }
            #endif
    }
}

/// LOCAL PATCH (Kern 1.1.11): how often Low-power sync syncs, 15, 30 or 60 minutes (`LowPowerSyncPrefs`). Shown
/// under the switch on Battery and in Strap experiments; one stored key, so the two cannot disagree.
struct KernLowPowerIntervalPicker: View {
    @AppStorage(LowPowerSyncPrefs.intervalKey) private var minutes = LowPowerSyncPrefs.defaultIntervalMinutes

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Sync every", selection: $minutes) {
                ForEach(LowPowerSyncPrefs.intervalChoices, id: \.self) { choice in
                    Text(choice == 60 ? String(localized: "1 hour") : String(format: String(localized: "%lld min"), choice))
                        .tag(choice)
                }
            }
            .pickerStyle(.segmented)
            Text(String(format: String(localized: "Home can be up to %@ behind until you open Kern."),
                        minutes == 60 ? String(localized: "an hour") : String(format: String(localized: "%lld minutes"), minutes)))
                .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
