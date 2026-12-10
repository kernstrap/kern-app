import SwiftUI
import Charts
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

// LOCAL PATCH: the Statement screen layer.

/// LOCAL PATCH 190: the Heart page's head in the Soft look. A ring like Sleep's, Charge's and Energy's: the rate
/// inside it, the ring filled to where that rate sits between resting and maximum. Today it is the strap's live
/// rate or its newest reading, and a tap on the ring starts or stops live heart rate (`LiveHeartMode`,
/// unchanged); an earlier day shows that day's average.
///
/// The only view on the page that observes `LiveState`: the strap publishes about once a second, and a page
/// that observed it itself was laid out again, charts included, on every reading.
struct KernHeartHead: View {
    let day: StatementDay
    let average: Int?
    let zones: HRZoneSet

    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.connected, $0.heartRate] }
    private var live: LiveState { liveWatch.object }
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    @ObservedObject private var mode = LiveHeartMode.shared

    private var liveHr: Int? {
        guard live.connected, let hr = live.heartRate, hr > 0 else { return nil }
        return hr
    }

    private var reading: (label: String, bpm: Int?) {
        guard day.isToday else { return ("Average", average) }
        if mode.on { return ("Live", liveHr) }
        if let liveHr { return ("Now", liveHr) }
        // The newest reading the strap has synced, so the ring agrees with the end of the day's curve below.
        if let latest = day.latestHr { return (day.newestAt.map { "At \(Statement.clock($0))" } ?? "Latest", latest) }
        return ("Today", nil)
    }

    /// Where the rate sits: its zone, or how far over the night's resting rate it is.
    private var place: String {
        guard let bpm = reading.bpm else { return day.isToday ? "no readings today" : "no readings that day" }
        guard day.isToday else { return "bpm that day" }
        let zone = zones.zoneNumber(forBPM: Double(bpm))
        if zone > 0 { return "bpm · Zone \(zone)" }
        guard let resting = day.restingHr else { return "bpm" }
        return bpm > resting ? "bpm · \(bpm - resting) over resting" : "bpm · resting"
    }

    private var fraction: Double? {
        guard let bpm = reading.bpm else { return nil }
        let base = Double(day.restingHr ?? 40)
        let top = max(zones.maxHR, base + 40)
        return max(0.02, min(1, (Double(bpm) - base) / (top - base)))
    }

    private var hint: String {
        if !mode.on { return "Tap the ring for live heart rate" }
        if !live.connected { return "Waiting for the strap to connect" }
        return liveHr == nil ? "Waiting for the first reading" : "Live, on the Lock Screen too. Tap the ring to stop."
    }

    var body: some View {
        let reading = self.reading
        StatementCard {
            VStack(spacing: 14) {
                Button { mode.toggle(model: model) } label: {
                    KernDraw { drawn in
                        KernRing(fraction: fraction.map { $0 * Double(drawn) }, colors: KernSoft.heart, glow: true) {
                            VStack(spacing: 0) {
                                HStack(spacing: 4) {
                                    Image(systemName: "heart.fill").font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(Statement.heart)
                                        .modifier(KernBeat(bpm: day.isToday && mode.on ? liveHr : nil, swell: 1.3))
                                    Text(reading.label)
                                }
                                .font(.kern(.footnote, .medium)).foregroundStyle(Statement.body)
                                Text(reading.bpm.map(String.init) ?? "–")
                                    .font(.kern(size: 46, .semibold)).tracking(-1).monospacedDigit()
                                    .contentTransition(.numericText())
                                    .lineLimit(1).minimumScaleFactor(0.6)
                                Text(place).font(.kern(.footnote)).foregroundStyle(Statement.body)
                                    .lineLimit(1).minimumScaleFactor(0.7)
                            }
                        }
                    }
                    .animation(.easeOut(duration: 0.6), value: reading.bpm)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                .allowsHitTesting(day.isToday)   // not `disabled`, which would dim the ring on an earlier day
                .accessibilityElement(children: .combine)
                .accessibilityRemoveTraits(day.isToday ? [] : .isButton)   // LOCAL PATCH 193: an earlier day's ring opens nothing
                .accessibilityHint(!day.isToday ? "" : mode.on ? "Stops live heart rate" : "Starts live heart rate")
                HStack(alignment: .top, spacing: 0) {
                    KernStat(label: "Lowest", value: day.hrLow.map(String.init) ?? "–")
                    // On an earlier day the average is the ring's own figure.
                    if day.isToday { KernStat(label: "Average", value: average.map(String.init) ?? "–") }
                    KernStat(label: "Highest", value: day.hrHigh.map(String.init) ?? "–")
                }
                if day.isToday {
                    Text(hint).font(.kern(.footnote)).foregroundStyle(Statement.dim).frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 4)
        }
    }
}

/// Heart: the live rate, today's trace, resting and HRV with their source, and time in each zone.
struct StatementHeartView: View {
    @Environment(\.kernInHealth) var inHealth   // LOCAL PATCH 254
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @Environment(\.sleepPresentationStore) private var sceneSleepStore

    @State private var day = StatementDay()
    @Environment(\.statementSeedDay) private var seedDay
    @ObservedObject private var selection = HealthDate.shared
    @State private var how: StatementHow?
    @State private var strapRhr: [StatementDayPoint] = []
    @State private var appleRhr: [StatementDayPoint] = []
    @State private var strapHrv: [StatementDayPoint] = []
    @State private var nightHr: [HRBucket] = []
    /// LOCAL PATCH 190: the shown night's "Heart settled" (`KernHeartSettle`, as on the Sleep page).
    @State private var settle: KernHeartSettle.Night?

    var body: some View {
        StatementScreen {
          softLayout   // LOCAL PATCH 190
        }
        .onAppear { if !day.loaded, let seedDay { day = seedDay } }
        .refreshable { await repo.refresh(); await load() }
        .task(id: "\(repo.refreshSeq)|\(selection.key)") {   // LOCAL PATCH 236: timed, for the lag hunt
            KernHangWatch.page = "Heart \(selection.key)"
            await KernHangWatch.timed("Heart load \(selection.key)") { await load() }
        }
        .sheet(item: $how) { StatementHowSheet(how: $0) }
    }

    private func load() async {
        // LOCAL PATCH 181: a load overtaken by a newer one (another day picked meanwhile) is dropped.
        let loadedDay = await StatementDay.load(repo: repo, profile: profile,
                                                sleepStore: sceneSleepStore ?? repo.sleepPresentation, hrBucketSeconds: 60,
                                                previous: day, date: selection.day)
        guard !Task.isCancelled else { return }
        day = loadedDay
        // Thirty days ending on the day shown.
        let span = 30 + day.daysBack
        strapRhr = StatementDayPoint.points(day.ending(await repo.exploreSeries(key: "rhr", source: Repository.whoopSource, days: span), days: 30), strap: true)
        strapHrv = StatementDayPoint.points(day.ending(await repo.exploreSeries(key: "hrv", source: Repository.whoopSource, days: span), days: 30), strap: true)
        // Another device's resting heart rate is drawn beside the strap's, never joined to it.
        let strapDays = Set(strapRhr.map(\.id).map { String($0.dropFirst()) })
        appleRhr = StatementDayPoint.points(
            day.ending(await repo.series(key: "resting_hr", source: MetricResolver.appleHealthSource, days: span), days: 30)
                .filter { !strapDays.contains($0.day) }, strap: false)
        if let night = day.night {
            let start = night.session.effectiveStartTs, end = night.session.endTs
            let fresh = await KernHeartSettleLoad.night(start: start, end: end, repo: repo)
            guard !Task.isCancelled else { return }
            settle = fresh
            // The plain night curve only stands in when the night could not be worked out.
            if fresh == nil {
                let store = sceneSleepStore ?? repo.sleepPresentation
                nightHr = (try? await store.hr(for: night, repo: repo, revision: SleepPresentationRevision(repo: repo))) ?? []
            } else {
                nightHr = []
            }
        } else {
            settle = nil
            nightHr = []
        }
    }

    private var average: Int? {
        let seconds = day.hr.reduce(0) { $0 + Double($1.sampleSeconds) }
        guard seconds > 0 else { return nil }
        let weighted = day.hr.reduce(0) { $0 + $1.bpm * Double($1.sampleSeconds) }
        return Int((weighted / seconds).rounded())
    }

    private var nightHrNote: String {
        guard let low = nightHr.map(\.minBpm).min() else { return "bpm" }
        return "lowest \(Int(low.rounded())) bpm"
    }

    private var nightChart: some View {
        let low = (nightHr.map(\.bpm).min() ?? 45) - 4
        let high = (nightHr.map(\.bpm).max() ?? 80) + 4
        return Chart {
            ForEach(nightHr, id: \.ts) { bucket in
                LineMark(x: .value("Time", Date(timeIntervalSince1970: TimeInterval(bucket.ts))),
                         y: .value("bpm", bucket.bpm))
                    .foregroundStyle(Statement.sleep)
                    .lineStyle(StrokeStyle(lineWidth: 1.3, lineJoin: .round))
            }
        }
        .chartYScale(domain: low...max(high, low + 10))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisValueLabel(format: .dateTime.hour().minute()).foregroundStyle(Statement.dim)
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine().foregroundStyle(Statement.rule)
                AxisValueLabel().foregroundStyle(Statement.dim)
            }
        }
        .frame(height: 110)
        .accessibilityLabel("Heart rate through last night")
    }

    /// A daily history: the strap's days joined by a line, another device's days as hollow points only.
    private func trendChart(strap: [StatementDayPoint], other: [StatementDayPoint]) -> some View {
        let all = (strap + other).map(\.value)
        let low = (all.min() ?? 40) - 3
        let high = (all.max() ?? 80) + 3
        return Chart {
            ForEach(other) { point in
                PointMark(x: .value("Day", point.date), y: .value("Value", point.value))
                    .symbol(.circle.strokeBorder(lineWidth: 1.4))
                    .symbolSize(36)
                    .foregroundStyle(Statement.dim)
            }
            if strap.count > 1 {
                ForEach(strap) { point in
                    LineMark(x: .value("Day", point.date), y: .value("Value", point.value))
                        .foregroundStyle(Statement.heart.opacity(0.6))
                        .lineStyle(StrokeStyle(lineWidth: 1.4))
                }
            }
            ForEach(strap) { point in
                PointMark(x: .value("Day", point.date), y: .value("Value", point.value))
                    .symbolSize(42)
                    .foregroundStyle(Statement.heart)
            }
        }
        .chartYScale(domain: low...max(high, low + 6))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisValueLabel(format: .dateTime.day().month(.abbreviated)).foregroundStyle(Statement.dim)
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine().foregroundStyle(Statement.rule)
                AxisValueLabel().foregroundStyle(Statement.dim)
            }
        }
        .frame(height: 120)
    }

    private func vitalInfo(_ key: String) -> (() -> Void)? {
        guard let reading = day.vitals.first(where: { $0.key == key && $0.value != nil }) else { return nil }
        return { how = StatementHowBuilder.vital(reading) }
    }

    private var nightDetail: String? {
        day.vitalsDay.map { "Night into \(SleepModel.shortDayLabel($0))" }
    }

    private var rangeText: String? {
        guard let low = day.hrLow, let high = day.hrHigh else { return nil }
        return "\(low) – \(high) bpm"
    }

    /// Seconds below zone 1 at index 0, then zones 1 to 5.
    private var zoneSeconds: [Double] {
        let set = profile.hrZoneSet
        var seconds = [Double](repeating: 0, count: 6)
        for bucket in day.hr {
            let zone = min(5, max(0, set.zoneNumber(forBPM: bucket.bpm)))
            seconds[zone] += Double(bucket.sampleSeconds)
        }
        return seconds
    }

    private var zoneTotal: Double { zoneSeconds.reduce(0, +) }

    private func seconds(inZone number: Int) -> Double {
        zoneSeconds.indices.contains(number) ? zoneSeconds[number] : 0
    }

    private var zoneBar: some View {
        let seconds = zoneSeconds
        let total = max(zoneTotal, 1)
        let shown = seconds.indices.filter { seconds[$0] > 0 }
        return GeometryReader { geo in
            let free = geo.size.width - CGFloat(max(shown.count - 1, 0)) * 2
            HStack(spacing: 2) {
                ForEach(shown, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Statement.zoneColors[index])
                        .frame(width: max(2, free * seconds[index] / total))
                }
            }
        }
        .frame(height: 10)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }

    /// LOCAL PATCH 242: one point of the day's chart.
    struct Point { let ts: Int; let bpm: Double }

    /// LOCAL PATCH 242: minute buckets averaged into five-minute points, weighted by the seconds each holds.
    static func fiveMinute(_ buckets: [HRBucket]) -> [Point] {
        var out: [Point] = []
        var slot = Int.min, sum = 0.0, weight = 0.0
        for b in buckets {
            let s = b.ts - ((b.ts % 300) + 300) % 300
            if s != slot, weight > 0 { out.append(Point(ts: slot, bpm: sum / weight)); sum = 0; weight = 0 }
            slot = s
            let w = Double(max(1, b.sampleSeconds))
            sum += b.bpm * w; weight += w
        }
        if weight > 0 { out.append(Point(ts: slot, bpm: sum / weight)) }
        return out
    }

    /// The day's rate over a fading fill, the night's resting rate as a dashed line, and today a dot on the
    /// newest reading. The range is in the card's heading, so the chart carries no scale of its own.
    private var trace: some View {
        let low = (day.hr.map(\.bpm).min() ?? 50) - 5
        let high = max((day.hr.map(\.bpm).max() ?? 100) + 5, low + 10)
        let resting = day.restingHr.map(Double.init).flatMap { $0 >= low && $0 <= high ? $0 : nil }
        // LOCAL PATCH 242: drawn from five-minute points (288 a day, not 1,440): the chart is 130 pt tall and every
        // redraw rebuilt each mark. Zones and the average still read the minute buckets.
        let points = Self.fiveMinute(day.hr)
        return Chart {
            ForEach(points, id: \.ts) { bucket in
                let hour = day.hour(of: Date(timeIntervalSince1970: TimeInterval(bucket.ts)))
                AreaMark(x: .value("Time", hour), yStart: .value("Floor", low), yEnd: .value("bpm", bucket.bpm))
                    .foregroundStyle(LinearGradient(colors: [Statement.heart.opacity(0.26), Statement.heart.opacity(0)],
                                                    startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Time", hour), y: .value("bpm", bucket.bpm))
                    .foregroundStyle(Statement.heart)
                    .lineStyle(StrokeStyle(lineWidth: 1.3, lineJoin: .round))
            }
            if let resting {
                RuleMark(y: .value("Resting", resting))
                    .foregroundStyle(Statement.dim.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .top, alignment: .trailing, spacing: 2) {
                        Text("resting \(Int(resting))").font(.kern(.caption2)).foregroundStyle(Statement.dim)
                    }
            }
            if day.isToday, let last = day.hr.last {
                PointMark(x: .value("Time", day.hour(of: Date(timeIntervalSince1970: TimeInterval(last.ts)))),
                          y: .value("bpm", last.bpm))
                    .foregroundStyle(KernSoft.heart[1]).symbolSize(46)
            }
        }
        .chartXScale(domain: 0...24)
        .chartYScale(domain: low...high)
        .chartXAxis(.hidden)   // `KernHourAxis` under it, which has room for the 24
        .chartYAxis(.hidden)
        .frame(height: 130)
        .accessibilityLabel(day.isToday ? "Heart rate today" : "Heart rate that day")
    }
}

// MARK: - LOCAL PATCH 190: the Heart page in the Soft look
//
// The same page on the Heart tab and opened from Browse: the head with its ring, the day's curve, resting and
// HRV as two tiles with their week, then stress, the zones and the night as cards on the page, and a short
// list for what is left. (Until patch 189 a heart shape stood over the page, and stress took a screen.)

extension StatementHeartView {
    @ViewBuilder var softLayout: some View {
        StatementHeader(title: "Heart", subtitle: Statement.longDay(day.now))
        KernHeartHead(day: day, average: average, zones: profile.hrZoneSet)
        if !day.hr.isEmpty {
            StatementCard {
                KernEyebrow(text: "Through the day", trailing: rangeText, icon: "waveform.path.ecg", tint: Statement.heart)
                trace.padding(.top, 10)
                KernHourAxis().padding(.top, 4)
            }
        }
        KernTileRow {
            tile("Resting HR", icon: "heart", shown: day.restingHr, unit: "bpm", color: Statement.heart, key: "rhr",
                 // LOCAL PATCH 202: a night carried into today counts once, on its own day.
                 series: KernSoft.week(repo.days, endingOn: day.dayStart, shown: day.restingHr.map(Double.init),
                                       shownDay: day.vitalsDay) {
                     $0.restingHr.map(Double.init)
                 })
            tile("HRV", icon: "waveform.path.ecg", shown: day.hrv.map { Int($0.rounded()) }, unit: "ms", color: Statement.good,
                 key: "hrv", series: KernSoft.week(repo.days, endingOn: day.dayStart, shown: day.hrv,
                                                   shownDay: day.vitalsDay) { $0.avgHrv })
        }
        // LOCAL PATCH 254: on the Health page, Stress, ECG and Vitals are parts of their own further down, and
        // the 30 days are drawn here rather than behind a row.
        if day.loaded, !inHealth { KernStressStrip(now: day.now, isToday: day.isToday) }
        if zoneTotal > 0 { zonesCard }
        overnightCard
        if inHealth {
            nightTrends
        } else {
        KernMoreList {
            if strapRhr.count + appleRhr.count > 1 || !strapHrv.isEmpty {
                NavigationLink {
                    KernSubPage(title: "30 days") { nightTrends }
                } label: {
                    KernMoreRow(icon: "chart.xyaxis.line", color: Statement.heart, title: "Resting and HRV, 30 days")
                }
            }
            // LOCAL PATCH 209: the one ECG page, as Browse opens it (was a page holding the ECG card).
            KernPageLink("ecg") { KernEcgPage() } label: {
                KernMoreRow(icon: "waveform.path.ecg.rectangle.fill", color: Statement.heart, title: "ECG")
            }
            KernPageLink("vitals") { StatementVitalsView().environment(\.statementEmbedded, false) } label: {
                KernMoreRow(icon: "lungs.fill", color: Statement.vitals, title: "Vitals")
            }
        }
        .buttonStyle(.kernPlain)
        }
    }

    /// The night's figure against the week Today's tile averages: "2 under your 7-day average 52".
    static func weekNote(shown: Int?, series: [Double]) -> String? {
        guard let shown, let average = KernSoft.weekAverage(series) else { return nil }
        let against = "your \(series.count)-day average \(average)"
        let gap = shown - average
        return gap == 0 ? "At \(against)" : "\(abs(gap)) \(gap < 0 ? "under" : "over") \(against)"
    }

    /// Resting or HRV: the night's figure, its week as a small line, and where it sits against that week.
    /// A tap opens how it is worked out.
    private func tile(_ label: String, icon: String, shown: Int?, unit: String, color: Color, key: String,
                      series: [Double]) -> some View {
        let value = shown.map(String.init) ?? "–"
        let note = Self.weekNote(shown: shown, series: series) ?? nightDetail ?? "No night yet"
        let info = vitalInfo(key)
        // LOCAL PATCH 191: the tile every topic page uses.
        return Button { info?() } label: {
            KernTile(label: label, icon: icon, tint: color, value: value, unit: unit, note: note) {
                KernSpark(values: series, color: color).frame(height: 34)
            }
        }
        .buttonStyle(.kernPlain)
        .allowsHitTesting(info != nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(value) \(unit), \(note)")
        .accessibilityHint(info == nil ? "" : "How this is calculated")
    }

    private var zonesCard: some View {
        let set = profile.hrZoneSet
        let upper = zoneSeconds.dropFirst(2).reduce(0, +)
        return StatementCard {
            KernEyebrow(text: "Time in zones", trailing: "\(Statement.duration(minutes: upper / 60)) in zone 2 and up",
                        icon: "flame", tint: Statement.energy)
            zoneBar.padding(.top, 12).padding(.bottom, 4)
            // LOCAL PATCH 194: the limits in whole beats as Profile prints them (`KernZoneBands`).
            let bands = KernZoneBands.bands(set)
            zoneRow("Below zones", bands.first.map { "under \($0.first) bpm" }, seconds: zoneSeconds[0],
                    color: Statement.zoneColors[0])
            ForEach(bands, id: \.number) { zone in
                StatementRule()
                zoneRow("Zone \(zone.number)", KernZoneBands.text(zone),
                        seconds: seconds(inZone: zone.number),
                        color: Statement.zoneColors[min(zone.number, Statement.zoneColors.count - 1)])
            }
        }
    }

    /// One zone on a single line: its dot and name, its band in grey, the time in it.
    private func zoneRow(_ label: String, _ detail: String?, seconds: Double, color: Color) -> some View {
        // LOCAL PATCH 191: the row every card uses.
        KernRow(label: label, detail: detail, dot: color, value: Statement.duration(minutes: seconds / 60))
            .accessibilityElement(children: .combine)
    }

    /// The night: when the heart was at its lowest, how long it took to settle, and its curve. The lowest
    /// rate itself is Resting's figure above, so only its time is here.
    @ViewBuilder private var overnightCard: some View {
        if let night = day.night, let settle, settle.start == night.session.effectiveStartTs, settle.end == night.session.endTs {
            KernPageLink("heart-settle") { KernHeartSettleView() } label: {
                StatementCard {
                    KernEyebrow(text: "Overnight", trailing: "Recent nights ›", icon: "moon", tint: Statement.sleep)
                    HStack(alignment: .top, spacing: 12) {
                        pair(Statement.clock(Date(timeIntervalSince1970: TimeInterval(settle.lowAt))), "at its lowest")
                        pair(KernHeartSettleLoad.within(settle.settledAfterMinutes), "until your heart settled",
                             color: settle.settledLate ? Statement.energy : Statement.text)
                    }
                    .padding(.top, 10)
                    KernHeartSettleChart(night: settle).padding(.top, 10)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.kernPlain)
            .accessibilityHint("Opens the recent nights")
        } else if nightHr.count > 1 {
            StatementCard {
                KernEyebrow(text: "Overnight", trailing: nightHrNote, icon: "moon", tint: Statement.sleep)
                nightChart.padding(.top, 10)
            }
        }
    }

    private func pair(_ value: String, _ caption: String, color: Color = Statement.text) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.kern(size: 22, .medium)).monospacedDigit().foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(caption).font(.kern(.caption)).foregroundStyle(Statement.dim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var nightTrends: some View {
        if strapRhr.count + appleRhr.count > 1 {
            StatementCard {
                StatementCardTitle(title: "Resting heart rate", note: "filled: strap · hollow: another device")
                trendChart(strap: strapRhr, other: appleRhr)
            }
        }
        if !strapHrv.isEmpty {
            StatementCard {
                StatementCardTitle(title: "HRV, strap nights", note: "\(strapHrv.count) \(strapHrv.count == 1 ? "night" : "nights")")
                trendChart(strap: strapHrv, other: [])
                Text("Apple Watch nights are left out: it measured HRV another way (SDNN).")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 6)
            }
        }
    }
}
