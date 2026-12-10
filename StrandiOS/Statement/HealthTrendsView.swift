import SwiftUI
import Charts
import StrandDesign
import StrandAnalytics
import StrandCore

// LOCAL PATCH: Trends in the Health look.

/// Trends: one card per measure over a chosen range. Days the strap measured are drawn in full colour,
/// days that only Apple Health holds are drawn lighter, and the two are never joined into one line.
struct HealthTrendsView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    /// LOCAL PATCH 181: the night look keeps its own range (it has no one-day view), so it no longer overwrites
    /// the old look's choice of one day with 7.
    @AppStorage("local.health.trendDaysNight") private var nightDays = 30
    private var days: Int { nightDays }

    @State private var energy: [StatementDayPoint] = []
    @State private var sleep: [StatementDayPoint] = []
    @State private var resting: [StatementDayPoint] = []
    @State private var hrv: [StatementDayPoint] = []
    /// LOCAL PATCH: Apple Watch HRV (SDNN), its own card, never joined to the strap's.
    @State private var appleHrv: [StatementDayPoint] = []
    @State private var steps: [StatementDayPoint] = []
    @State private var rest: [StatementDayPoint] = []
    @State private var charge: [StatementDayPoint] = []
    @State private var loaded = false
    @State private var detail = StatementDay()
    @ObservedObject private var selection = HealthDate.shared

    /// LOCAL PATCH 267: the part shown, one at a time.
    @State private var shownPart: String?
    @State private var partForward = true

    private var partBinding: Binding<String?> {
        Binding(get: { shownPart }, set: { new in
            guard new != shownPart else { return }
            let ids = KernParts.progress.map(\.id)
            partForward = (new.flatMap { ids.firstIndex(of: $0) } ?? 0) >= (shownPart.flatMap { ids.firstIndex(of: $0) } ?? 0)
            withAnimation(.smooth(duration: 0.3)) { shownPart = new }
        })
    }

    private func stepPart(_ step: Int) {
        let ids = KernParts.progress.map(\.id)
        guard let at = ids.firstIndex(of: shownPart ?? ids.first ?? ""), ids.indices.contains(at + step) else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        partBinding.wrappedValue = ids[at + step]
    }

    var body: some View {
        // LOCAL PATCH 267: the head every main page has (top bar, title, section bar), the range on the title's line.
        ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16, pinnedViews: [.sectionHeaders]) {
                KernNightTopBar(title: "Progress", accessory: AnyView(rangeMenu)).id("top")
                Section {
                    VStack(alignment: .leading, spacing: 14) { partView(shownPart ?? KernParts.progress[0].id) }
                        .id(shownPart)
                        .transition(.asymmetric(insertion: .move(edge: partForward ? .trailing : .leading),
                                                removal: .move(edge: partForward ? .leading : .trailing))
                            .combined(with: .opacity))
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .kernPartContent()
                } header: {
                    KernSectionBar(page: .progress, shown: partBinding)
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 96)
        }
        .modifier(KernPartPager(page: .progress, proxy: proxy, shown: partBinding))
        .kernPageSwipe { step in stepPart(step) }
        }
        .kernScrollsToTop()   // LOCAL PATCH 195: a second tap on the open tab, with Kern's own bar
        .forgeDemoScrollAnchor()
        .background(KernGround(strength: 0.7).ignoresSafeArea())
        .foregroundStyle(Statement.text)
        .refreshable { await repo.refresh(); await load() }
        .task(id: "\(days)|\(repo.refreshSeq)|\(selection.key)") { await load() }
    }

    /// Ten years: every reading on record.
    static let allDays = 3_650
    /// Longer ranges are drawn a month to a point.
    private var monthly: Bool { days > 180 }

    /// Strap days win their day; Apple Health fills the days the strap did not measure.
    private func merged(strap: [(day: String, value: Double)], apple: [(day: String, value: Double)],
                        from: String) -> [StatementDayPoint] {
        let to = Repository.localDayKey(selection.shown)
        let strapDays = Set(strap.map(\.day))
        let strapIn = strap.filter { $0.day >= from && $0.day <= to }
        let appleIn = apple.filter { $0.day >= from && $0.day <= to && !strapDays.contains($0.day) }
        if monthly {
            return (Self.byMonth(strapIn, strap: true) + Self.byMonth(appleIn, strap: false)).sorted { $0.date < $1.date }
        }
        let points = StatementDayPoint.points(strapIn, strap: true) + StatementDayPoint.points(appleIn, strap: false)
        return points.sorted { $0.date < $1.date }
    }

    /// LOCAL PATCH: the mean of each calendar month, dated the 1st. A month the strap and Apple Health
    /// share gives two points, one of each, never one mixed figure.
    static func byMonth(_ series: [(day: String, value: Double)], strap: Bool) -> [StatementDayPoint] {
        var sums: [String: (total: Double, count: Int)] = [:]
        for item in series where item.value.isFinite {
            let month = String(item.day.prefix(7))
            let old = sums[month] ?? (0, 0)
            sums[month] = (old.total + item.value, old.count + 1)
        }
        return sums.keys.sorted().compactMap { month in
            guard let sum = sums[month] else { return nil }
            return StatementDayPoint.points([(day: month + "-01", value: sum.total / Double(sum.count))], strap: strap).first
                .map { StatementDayPoint(id: "m\(strap ? "s" : "a")\(month)", date: $0.date, value: $0.value, strap: strap) }
        }
    }

    private func load() async {
        if days == 1 {
            // One day, hour by hour: the same day the other tabs show.
            let wanted = Calendar.current.startOfDay(for: selection.shown)
            if detail.loaded, detail.dayStart != wanted { detail = StatementDay() }
            let loadedDay = await StatementDay.load(repo: repo, profile: profile, sleepStore: repo.sleepPresentation,
                                                    previous: detail, date: selection.day)
            if !Task.isCancelled { detail = loadedDay }
            return
        }
        // The window ends on the chosen day; reads reach back far enough to cover it from today.
        let calendar = Calendar.current
        let now = selection.shown
        let daysBack = max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                                      to: calendar.startOfDay(for: Date())).day ?? 0)
        // LOCAL PATCH 193: the chosen day counts as one of them ("30 days" drew and averaged 31).
        let from = Repository.localDayKey(calendar.date(byAdding: .day, value: -(days - 1), to: calendar.startOfDay(for: now)) ?? now)
        let to = Repository.localDayKey(now)
        let span = days + daysBack
        let apple = MetricResolver.appleHealthSource

        // The strap's own energy days are recent; the long ranges read Apple Health for the rest.
        // LOCAL PATCH 181: everything is read first and shown together, and only if the range or day did not
        // change meanwhile, so a slow read for 365 days cannot land on top of the 7 days chosen after it.
        let summaries = await repo.energySummaries(days: min(span, 200), profile: Repository.analyticsProfile(profile))
        let strapEnergy = summaries.compactMap { summary -> (day: String, value: Double)? in
            guard summary.rawWhoopTotalKcal != nil, let active = summary.activeBurnedSoFar else { return nil }
            return (summary.day, active)
        }
        let newEnergy = merged(strap: strapEnergy,
                               apple: await repo.series(key: "active_kcal", source: apple, days: span), from: from)
        let newSleep = merged(strap: await repo.exploreSeries(key: "sleep_total_min", source: Repository.whoopSource, days: span),
                              apple: await repo.series(key: "asleep_min", source: apple, days: span), from: from)
        let newResting = merged(strap: await repo.exploreSeries(key: "rhr", source: Repository.whoopSource, days: span),
                                apple: await repo.series(key: "resting_hr", source: apple, days: span), from: from)
        let newHrv = merged(strap: await repo.exploreSeries(key: "hrv", source: Repository.whoopSource, days: span),
                            apple: [], from: from)
        let newAppleHrv = merged(strap: [], apple: await repo.series(key: "hrv", source: apple, days: span), from: from)
        // LOCAL PATCH 157: the night score Today shows (`KernSleepScore`), not the stored sleep_performance.
        let newRest = merged(strap: await KernSleepScore.shared.series(repo: repo, days: span), apple: [], from: from)
        let newCharge = merged(strap: await repo.exploreSeries(key: "recovery", source: Repository.whoopSource, days: span),
                               apple: [], from: from)
        let counted = await repo.resolvedSteps(from: from, to: to)
        let newSteps = merged(strap: counted.points.filter { $0.source != apple }.map { (day: $0.day, value: $0.value) },
                              apple: counted.points.filter { $0.source == apple }.map { (day: $0.day, value: $0.value) },
                              from: from)
        guard !Task.isCancelled else { return }
        energy = newEnergy; sleep = newSleep; resting = newResting; hrv = newHrv; appleHrv = newAppleHrv
        rest = newRest; charge = newCharge; steps = newSteps
        loaded = true
    }
}

/// One measure's history: its latest figure, the chart, and the average over what is drawn.
struct HealthTrendCard: View {
    /// LOCAL PATCH: one point a month (Year and All).
    var monthly = false
    let title: String
    let unit: String
    let topic: HealthTopic
    let points: [StatementDayPoint]
    let bars: Bool
    let loaded: Bool
    var note: String? = nil
    /// LOCAL PATCH 193: the values are minutes, so the scale is marked in whole hours (it read "500", "1.000").
    var hours = false
    /// LOCAL PATCH 193: off where the page already gives the average as its figure, right above the card.
    var showsAverage = true
    /// The catalogue metric this card opens when tapped, if it has one.
    var metricKey: String? = nil
    var metricSource: String = Repository.whoopSource
    let format: (Double) -> String

    private var metric: MetricDescriptor? {
        guard let metricKey else { return nil }
        return MetricCatalog.all.first { $0.key == metricKey && $0.source == metricSource }
    }

    private var average: Double? {
        points.isEmpty ? nil : points.map(\.value).reduce(0, +) / Double(points.count)
    }

    private var strapCount: Int { points.filter(\.strap).count }

    var body: some View {
        if let metric {
            KernPageLink("metric-" + metric.id) {
                HealthMetricDetailView(metric: metric)
            } label: {
                card
            }
            .buttonStyle(.kernPlain)
        } else {
            card
        }
    }

    private var card: some View {
        StatementCard {
            // LOCAL PATCH 192: the heading of every other card (it was a filled disc, a 17 pt title and a 20 pt figure).
            KernEyebrow(text: title,
                        trailing: points.last.map { "latest " + format($0.value) + (unit.isEmpty ? "" : " \(unit)") },
                        icon: topic.symbol, tint: topic.color)
                .padding(.bottom, 10)
            if !loaded {
                RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous).fill(Statement.raised)   // LOCAL PATCH 184: shared size
                    .frame(height: 130).accessibilityLabel("Loading")
            } else if points.isEmpty {
                Text("Nothing measured in this range yet.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.vertical, 18)
            } else {
                chart.frame(height: 130)
                footer.padding(.top, 8)
            }
            if let note {
                Text(note).font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var chart: some View {
        Chart(points) { point in
            if bars {
                BarMark(x: .value("Day", point.date, unit: monthly ? .month : .day), y: .value(title, point.value))
                    .foregroundStyle(topic.color.opacity(point.strap ? 1 : 0.38))
                    .cornerRadius(2)
            } else {
                LineMark(x: .value("Day", point.date, unit: monthly ? .month : .day), y: .value(title, point.value),
                         series: .value("Device", point.strap ? "Strap" : "Apple Health"))
                    .foregroundStyle(topic.color.opacity(point.strap ? 1 : 0.38))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                if points.count <= 31 {
                    PointMark(x: .value("Day", point.date, unit: monthly ? .month : .day), y: .value(title, point.value))
                        .foregroundStyle(topic.color.opacity(point.strap ? 1 : 0.38))
                        .symbolSize(22)
                }
            }
        }
        .chartYScale(domain: .automatic(includesZero: bars))
        .kernDayAxis(points.map(\.date), format: monthly ? .dateTime.month(.abbreviated).year(.twoDigits) : .dateTime.day().month(.abbreviated),
                     monthly: monthly)   // LOCAL PATCH 193
        .chartYAxis {
            if hours {
                AxisMarks(position: .trailing, values: hourMarks) { value in
                    AxisGridLine().foregroundStyle(Statement.rule)
                    AxisValueLabel {
                        if let minutes = value.as(Double.self) { Text("\(Int((minutes / 60).rounded())) h") }
                    }
                    .foregroundStyle(Statement.dim)
                }
            } else {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(Statement.rule)
                    AxisValueLabel().foregroundStyle(Statement.dim)
                }
            }
        }
        .accessibilityLabel("\(title) by \(monthly ? "month" : "day")")
    }

    /// LOCAL PATCH 193: whole hours up to the longest value drawn: every 2 h, every 4 h past twelve.
    private var hourMarks: [Double] {
        let top = max(60, points.map(\.value).max() ?? 60)
        let step: Double = top > 12 * 60 ? 240 : top > 5 * 60 ? 120 : 60
        return Array(stride(from: 0, through: (top / step).rounded(.up) * step, by: step))
    }

    @ViewBuilder private var footer: some View {
        VStack(alignment: .leading, spacing: 3) {
            if showsAverage, let average {
                Text("Average \(format(average))\(unit.isEmpty ? "" : " \(unit)") over \(points.count) \(monthly ? (points.count == 1 ? "month" : "months") : (points.count == 1 ? "day" : "days"))")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim)
            }
            if strapCount > 0 && strapCount < points.count {
                HStack(spacing: 12) {
                    legend("Strap", opacity: 1)
                    legend("Apple Health", opacity: 0.38)
                }
            } else if strapCount == 0 {
                legend("Apple Health", opacity: 0.38)
            }
        }
    }

    private func legend(_ name: String, opacity: Double) -> some View {
        HStack(spacing: 5) {
            Circle().fill(topic.color.opacity(opacity)).frame(width: 8, height: 8)
            Text(name).font(.kern(.caption)).foregroundStyle(Statement.dim)
        }
    }
}

// MARK: - LOCAL PATCH 180: the night look's Trends page
//
// One chart for the chosen measure, its average as the figure, then every measure as a row with its average and
// its latest value; a row or a chip picks the chart.

extension HealthTrendsView {
    struct NightMetric: Identifiable {
        let id: String
        let title: String
        let unit: String
        let topic: HealthTopic
        let points: [StatementDayPoint]
        let bars: Bool
        var note: String? = nil
        var metricKey: String? = nil
        var source: String = Repository.whoopSource
        let format: (Double) -> String

        var average: Double? { points.isEmpty ? nil : points.map(\.value).reduce(0, +) / Double(points.count) }
    }

    private var nightMetrics: [NightMetric] {
        var all = [
            NightMetric(id: "sleep", title: "Sleep", unit: "", topic: .sleep, points: sleep, bars: true,
                        metricKey: "sleep_total_min") { Statement.duration(minutes: $0) },
            NightMetric(id: "rest", title: "Rest", unit: "", topic: .sleep, points: rest, bars: false) { Statement.whole($0) },
            NightMetric(id: "charge", title: "Charge", unit: "", topic: .charge, points: charge, bars: false,
                        metricKey: "recovery") { Statement.whole($0) },
            NightMetric(id: "energy", title: "Active energy", unit: "kcal", topic: .energy, points: energy, bars: true,
                        metricKey: "active_kcal", source: MetricResolver.appleHealthSource) { Statement.whole($0) },
            NightMetric(id: "steps", title: "Steps", unit: "", topic: .vitals, points: steps, bars: true,
                        metricKey: "steps") { Statement.whole($0) },
            NightMetric(id: "rhr", title: "Resting heart rate", unit: "bpm", topic: .heart, points: resting, bars: false,
                        metricKey: "rhr") { Statement.whole($0) },
            NightMetric(id: "hrv", title: "HRV", unit: "ms", topic: .heart, points: hrv, bars: false,
                        note: "Strap nights only. Apple Watch HRV is a different measure (SDNN) and is not drawn with it.",
                        metricKey: "hrv") { Statement.whole($0) },
        ]
        if !appleHrv.isEmpty {
            all.append(NightMetric(id: "hrvApple", title: "HRV, Apple Watch", unit: "ms", topic: .heart, points: appleHrv, bars: false,
                                   note: "Measured another way (SDNN) than the strap's.", metricKey: "hrv",
                                   source: MetricResolver.appleHealthSource) { Statement.whole($0) })
        }
        return all
    }

    private static let nightRanges: [(Int, String)] = [(7, "7 days"), (30, "30 days"), (90, "3 months"), (180, "6 months"),
                                                        (365, "A year"), (allDays, "Everything")]

    private var rangeName: String { Self.nightRanges.first { $0.0 == days }?.1 ?? "\(days) days" }

    /// LOCAL PATCH 267: the range, on the title's line.
    private var rangeMenu: some View {
        Menu {
            Picker("Range", selection: $nightDays) {
                ForEach(Self.nightRanges, id: \.0) { Text($0.1).tag($0.0) }
            }
        } label: {
            HStack(spacing: 5) {
                Text(rangeName)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
            }
            .font(.kern(.footnote, .semibold)).padding(.horizontal, 14).frame(height: 34)
            .background(Color.white.opacity(0.08), in: Capsule())
            .foregroundStyle(Statement.text)
        }
        .accessibilityLabel("Range: \(rangeName)")
    }

    /// LOCAL PATCH 267: which measures each part draws.
    private static let partMetrics: [String: [String]] = [
        "sleep": ["sleep", "rest"], "charge": ["charge"], "heart": ["rhr", "hrv", "hrvApple"], "activity": ["energy", "steps"],
    ]

    @ViewBuilder private func partView(_ part: String) -> some View {
        let metrics = nightMetrics
        switch part {
        case "overview": overview(metrics)
        case "learned": learned
        default:
            let ids = Self.partMetrics[part] ?? []
            let shown = metrics.filter { ids.contains($0.id) }
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, metric in
                metricBlock(metric, lead: index == 0)
            }
        }
    }

    /// One measure: its average as the figure (the part's first one larger), how far it ranged, and its chart.
    private func metricBlock(_ metric: NightMetric, lead: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(metric.title), \(monthly ? "monthly average" : "average")")
                    .font(.kern(.footnote, .semibold)).foregroundStyle(metric.topic.color)
                KernFigure(parts: figureParts(metric), size: lead ? 40 : 30)
                Text(figureLine(metric)).font(.kern(.footnote)).foregroundStyle(Statement.dim)
            }
            .padding(.horizontal, 4)
            HealthTrendCard(monthly: monthly, title: metric.title, unit: metric.unit, topic: metric.topic, points: metric.points,
                            bars: metric.bars, loaded: loaded, note: metric.note, hours: metric.id == "sleep",
                            showsAverage: false, metricKey: metric.metricKey, metricSource: metric.source, format: metric.format)
        }
        .padding(.top, lead ? 0 : 8)
    }

    /// Every measure with its average and latest value; a row opens its part.
    private func overview(_ metrics: [NightMetric]) -> some View {
        KernMoreList {
            ForEach(metrics) { metric in
                Button {
                    let part = Self.partMetrics.first { $0.value.contains(metric.id) }?.key
                    partBinding.wrappedValue = part
                } label: {
                    HStack(spacing: 12) {
                        Circle().fill(metric.topic.color).frame(width: 8, height: 8)
                        Text(metric.title).font(.kern(.subheadline)).foregroundStyle(Statement.text)
                        Spacer(minLength: 8)
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(metric.average.map { metric.format($0) + (metric.unit.isEmpty ? "" : " \(metric.unit)") } ?? "–")
                                .font(.kern(.subheadline, .semibold)).monospacedDigit().foregroundStyle(Statement.text)
                            if let last = metric.points.last {
                                Text("latest \(metric.format(last.value))").font(.kern(.caption)).monospacedDigit()
                                    .foregroundStyle(Statement.dim)
                            }
                        }
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Statement.faint)
                    }
                    .padding(.vertical, 9)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
            }
        }
    }

    // LOCAL PATCH 257: what Kern learned lives with the history it learned it from. Noticed and What works were
    // rows under the Journal (and What moves you under What works); every reading's own history (All metrics) was
    // under More and Vitals.
    private var learned: some View {
        KernMoreList {
            KernPageLink("noticed") { KernNoticedView() } label: {
                KernMoreRow(icon: "exclamationmark.bubble.fill", color: Statement.energy, title: "Noticed",
                            detail: "Everything Kern found in your nights and days")
            }
            KernPageLink("journal-analysis") { KernInsightsView() } label: {
                KernMoreRow(icon: "chart.bar.xaxis", color: Statement.accent, title: "What works",
                            detail: "Your habits against Charge, HRV, Rest and resting HR")
            }
            NavigationLink(value: KernSettingsRoute.metrics) {
                KernMoreRow(icon: "square.grid.2x2.fill", color: Statement.vitals, title: "All metrics",
                            detail: "Every reading and its history")
            }
        }
        .buttonStyle(.kernPlain)
    }

    private func figureParts(_ metric: NightMetric) -> [String] {
        guard let average = metric.average else { return ["–"] }
        if metric.id == "sleep" { return KernFigure.duration(minutes: average) }
        return metric.unit.isEmpty ? [metric.format(average)] : [metric.format(average), metric.unit]
    }

    private func figureLine(_ metric: NightMetric) -> String {
        guard !metric.points.isEmpty else { return loaded ? "Nothing measured in this range yet" : "Loading" }
        let count = metric.points.count
        let span = monthly ? "\(count) \(count == 1 ? "month" : "months")" : "\(count) \(count == 1 ? "day" : "days")"
        guard let low = metric.points.map(\.value).min(), let high = metric.points.map(\.value).max() else { return span }
        return "Over \(span), from \(metric.format(low)) to \(metric.format(high))"
    }
}
