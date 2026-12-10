import SwiftUI
import Charts
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

// LOCAL PATCH: every metric and one metric's history in the Health look (DESIGN.md). Stands in for
// the original Explore screens when they are opened from the new ones.

enum HealthMetric {
    /// The topic colour a catalogue category is drawn in.
    static func color(_ category: String) -> Color {
        switch category {
        case "Heart": return Statement.heart
        case "Rest": return Statement.sleep
        case "Strain", "Nutrition": return Statement.energy
        case "Charge": return Statement.good
        default: return Statement.vitals
        }
    }

    /// A reading in the metric's own terms: minutes as "6 h 53 m", everything else to its decimals.
    static func text(_ value: Double, _ metric: MetricDescriptor) -> String {
        if metric.key.hasSuffix("_min") { return Statement.duration(minutes: value) }
        // LOCAL PATCH 193: a figure that rounds to nothing is "0,0", not "-0,0" (skin temperature at -0.03).
        let scale = pow(10, Double(metric.decimals))
        let rounded = (value * scale).rounded() / scale
        let figure = (rounded == 0 ? 0 : value).formatted(.number.precision(.fractionLength(metric.decimals)))
        // LOCAL PATCH 194: a skin temperature that is a move from the usual carries its plus (see `unit`).
        return isDeviation(value, metric) && rounded > 0 ? "+" + figure : figure
    }

    /// LOCAL PATCH 194: the stored skin temperature is a wrist temperature from an import (30 to 35 °C) or the
    /// strap's move from the wearer's usual (-0,2). The row printed the second like the first, "0,0 °C", which
    /// reads as a broken thermometer. `SkinTempDisplay.kind` is the original's own test for which it is.
    static func isDeviation(_ value: Double, _ metric: MetricDescriptor) -> Bool {
        metric.key == "skin_temp" && SkinTempDisplay.kind(of: value) == .deviation
    }

    /// LOCAL PATCH 194: Charge and Rest are scores out of 100 and carry no "%" on any other page; Apple Health's
    /// steps are "steps" like the strap's in the row under them.
    /// A skin temperature that is a move from the usual says so, in the words of the Charge card
    /// ("0,0 °C vs usual"); the series holds one kind (`ExploreSeries.oneSkinTempScale`), so any of its values
    /// names the unit of its average, lowest and highest too.
    static func unit(_ metric: MetricDescriptor, _ value: Double? = nil) -> String {
        if let value, isDeviation(value, metric) { return "°C vs usual" }
        if metric.key.hasSuffix("_min") || metric.key == "recovery" || metric.key == "sleep_performance" { return "" }
        if metric.key == "steps" { return "steps" }
        return metric.unit
    }

    /// LOCAL PATCH 194: the two figures of this list that Kern works out by its own rule on every other page.
    /// The catalogue's "Rest" is the stored `sleep_performance`, another formula (67 here beside the 37 of the
    /// Sleep tab, Today and Trends for one night), and its "Sleep Need" the stored need without Kern's debt and
    /// naps (8 h beside "9 h 30 m need" on the Sleep tab). Both rows now read what those pages read: the night
    /// score from `KernSleepScore.series`, the need from `KernNeed.night`. A day neither can work out keeps
    /// its stored reading.
    @MainActor
    static func kernOwn(_ metric: MetricDescriptor, stored: [(day: String, value: Double)], repo: Repository,
                        days: Int) async -> [(day: String, value: Double)] {
        guard metric.source == Repository.whoopSource, !stored.isEmpty else { return stored }
        switch metric.key {
        case "sleep_performance":
            let own = Dictionary(await KernSleepScore.shared.series(repo: repo, days: days).map { ($0.day, $0.value) },
                                 uniquingKeysWith: { _, last in last })
            return stored.map { (day: $0.day, value: own[$0.day] ?? $0.value) }
        case "sleep_need_min":
            let known = Set(repo.days.map(\.day))
            let presentation = try? await repo.sleepPresentation.presentation(repo: repo, revision: SleepPresentationRevision(repo: repo))
            let naps = KernNeed.napsByDay(presentation)
            return stored.map { reading in
                guard known.contains(reading.day) else { return reading }
                return (day: reading.day, value: KernNeed.night(wakeDay: reading.day, days: repo.days, restTraits: repo.restTraits,
                                                                napsByDay: naps).totalMin)
            }
        default:
            return stored
        }
    }

    /// LOCAL PATCH 194: the group a metric is listed in. The catalogue's own, but for the day's calories, which
    /// it files under Heart: here they stand with Active Energy and Basal Energy, the two parts they add up from.
    static func group(_ metric: MetricDescriptor) -> String {
        metric.key == "energy_kcal" ? "Strain" : metric.category
    }

    /// LOCAL PATCH 193: where a metric's readings come from, by its own source. Every Apple Health metric said
    /// "with strap days where the strap measured it" (true of active energy alone, and Weight said it too), and
    /// a weigh-in typed into Kern, the food log and a Mi Band all read "From the strap."
    static func sourceNote(_ metric: MetricDescriptor) -> String {
        switch metric.source {
        case MetricResolver.appleHealthSource:
            return metric.key == "active_kcal" ? "From Apple Health, or the strap on a day it measured more." : "From Apple Health."
        case "noop-weight", "noop-mood": return "Logged in Kern."
        case "nutrition-csv": return "From the food log, Apple Health or an import."
        case "xiaomi-band": return "From the Mi Band."
        default: return "From the strap."
        }
    }

    /// LOCAL PATCH 193: a metric's readings in the unit its row names. The strap's own nights keep sleep
    /// efficiency as a share of one (0.93) where an import keeps it in percent, and the row read "1 %".
    static func inUnit(_ points: [(day: String, value: Double)], _ metric: MetricDescriptor) -> [(day: String, value: Double)] {
        guard metric.key == "sleep_efficiency" else { return points }
        return points.map { (day: $0.day, value: $0.value <= 1.5 ? $0.value * 100 : $0.value) }
    }

    private static let parser: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    /// "Fri 20 Nov" for a stored day key.
    static func dayText(_ day: String) -> String {
        guard let date = parser.date(from: day) else { return day }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}

/// All metrics that have at least one reading, grouped as the catalogue groups them.
struct HealthMetricsView: View {
    @EnvironmentObject private var repo: Repository
    @State private var series: [String: [(day: String, value: Double)]] = [:]
    @State private var loaded = false

    private var groups: [(category: String, metrics: [MetricDescriptor])] {
        var order: [String] = []
        var byCategory: [String: [MetricDescriptor]] = [:]
        let listed = MetricCatalog.all.filter { !(series[$0.id] ?? []).isEmpty }
        // The groups stand in the catalogue's order; a metric Kern files elsewhere does not move its new group up.
        for metric in listed where HealthMetric.group(metric) == metric.category && !order.contains(metric.category) {
            order.append(metric.category)
        }
        for metric in listed {
            let group = HealthMetric.group(metric)
            if !order.contains(group) { order.append(group) }
            byCategory[group, default: []].append(metric)
        }
        return order.map { (category: $0, metrics: byCategory[$0] ?? []) }
    }

    private var emptyCount: Int { MetricCatalog.all.filter { (series[$0.id] ?? []).isEmpty }.count }

    /// LOCAL PATCH 193: the names more than one listed metric has.
    private var twice: Set<String> {
        var seen = Set<String>(), again = Set<String>()
        for metric in MetricCatalog.all where !(series[metric.id] ?? []).isEmpty {
            if !seen.insert(metric.title).inserted { again.insert(metric.title) }
        }
        return again
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                StatementHeader(title: "All metrics", subtitle: "")   // LOCAL PATCH 184
                if !loaded {
                    ForEach(0..<4, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: KernRadius.card, style: .continuous).fill(Statement.surface).frame(height: 150)   // LOCAL PATCH 184: shared size
                    }
                    .accessibilityLabel("Loading")
                } else if groups.isEmpty {
                    StatementCard {
                        Text("No readings yet").font(.kern(.body))
                        Text("Metrics appear here once the strap has synced.")
                            .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 2)
                    }
                } else {
                    ForEach(groups, id: \.category) { group in
                        StatementSectionLabel(text: MetricCatalog.categoryDisplayName(group.category))
                        StatementCard {
                            ForEach(Array(group.metrics.enumerated()), id: \.element.id) { index, metric in
                                if index > 0 { StatementRule() }
                                row(metric)
                            }
                        }
                    }
                    if emptyCount > 0 {
                        Text("\(emptyCount) more \(emptyCount == 1 ? "metric has" : "metrics have") no readings yet.")
                            .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 4)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 96)
        }
        .background(KernGround(strength: 0.7).ignoresSafeArea())
        .foregroundStyle(Statement.text)
        .kernPage("All metrics")   // LOCAL PATCH 184: one page title, in the page
        .environment(\.statementEmbedded, false)   // LOCAL PATCH 192: a page of its own, whatever opened it
        .task(id: repo.refreshSeq) {
            if let all = await repo.exploreAllSeries() {
                var shown = all
                for metric in MetricCatalog.all where metric.key == "sleep_efficiency" {
                    shown[metric.id] = all[metric.id].map { HealthMetric.inUnit($0, metric) }
                }
                // LOCAL PATCH 194: Rest and Sleep Need as the other pages work them out (`kernOwn`).
                for metric in MetricCatalog.all where metric.key == "sleep_performance" || metric.key == "sleep_need_min" {
                    if let stored = all[metric.id] {
                        shown[metric.id] = await HealthMetric.kernOwn(metric, stored: stored, repo: repo, days: 30)
                    }
                }
                series = shown
            }
            loaded = true
        }
    }

    private func row(_ metric: MetricDescriptor) -> some View {
        let latest = series[metric.id]?.last
        return KernPageLink("metric-" + metric.id) {
            HealthMetricDetailView(metric: metric)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Circle().fill(HealthMetric.color(HealthMetric.group(metric))).frame(width: 8, height: 8)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
                // LOCAL PATCH 192: the one row size.
                VStack(alignment: .leading, spacing: 1) {
                    Text(metric.title).font(.kern(.subheadline))
                    if let latest {
                        // LOCAL PATCH 193: two rows of one name (Steps, Weight) say whose reading each is.
                        Text(HealthMetric.dayText(latest.day) + (twice.contains(metric.title) ? " · \(metric.sourceLabel == "Whoop" ? "Strap" : metric.sourceLabel)" : ""))
                            .font(.kern(.caption)).foregroundStyle(Statement.dim)
                    }
                }
                Spacer(minLength: 8)
                if let latest {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(HealthMetric.text(latest.value, metric)).font(.kern(.subheadline, .semibold)).monospacedDigit()
                        Text(HealthMetric.unit(metric, latest.value)).font(.kern(.caption)).foregroundStyle(Statement.dim)
                    }
                }
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Statement.faint)
            }
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
    }
}

/// One metric: its latest figure, its history over a chosen range, and the readings behind it.
struct HealthMetricDetailView: View {
    let metric: MetricDescriptor
    @EnvironmentObject private var repo: Repository
    @State private var days = 30
    @State private var all: [(day: String, value: Double)] = []
    @State private var loaded = false

    private var color: Color { HealthMetric.color(HealthMetric.group(metric)) }

    private var shown: [(day: String, value: Double)] {
        // LOCAL PATCH 202: today and the days before it, `days` in all. "Week" showed and averaged 8 days, as
        // Trends did before patch 193.
        let from = KernDayWindow.firstKey(endingOn: Repository.localDayKey(Date()), count: days)
        return all.filter { $0.day >= from }
    }

    private var points: [StatementDayPoint] { StatementDayPoint.points(shown, strap: true) }

    var body: some View {
        let shown = shown
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                StatementHeader(title: metric.title, subtitle: "")   // LOCAL PATCH 184
                if !loaded {
                    HealthSkeleton()
                } else if let latest = all.last {
                    // LOCAL PATCH 192: the head of a Body or Trends page (the figure was 64 pt, bold, in the
                    // category's colour over spaced capitals), and the range switch of the other charts.
                    StatementFigure(value: HealthMetric.text(latest.value, metric),
                                    caption: (HealthMetric.unit(metric, latest.value).isEmpty ? "" : "\(HealthMetric.unit(metric, latest.value)) · ")
                                        + HealthMetric.dayText(latest.day),
                                    color: color)
                    KernSegment(labels: ["Week", "Month", "3 months", "6 months"],
                                selection: Binding(get: { [7, 30, 90, 180].firstIndex(of: days) ?? 1 },
                                                   set: { days = [7, 30, 90, 180][$0] }),
                                fill: true)
                    if shown.isEmpty {
                        StatementCard {
                            Text("Nothing measured in this range.").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                                .padding(.vertical, 12)
                        }
                    } else {
                        StatementCard { chart.frame(height: 170) }
                        StatementCard {
                            let values = shown.map(\.value)
                            StatementRow(label: "Average", value: HealthMetric.text(values.reduce(0, +) / Double(values.count), metric),
                                         unit: HealthMetric.unit(metric, latest.value))
                            StatementRule()
                            StatementRow(label: "Lowest", value: HealthMetric.text(values.min() ?? 0, metric),
                                         unit: HealthMetric.unit(metric, latest.value))
                            StatementRule()
                            StatementRow(label: "Highest", value: HealthMetric.text(values.max() ?? 0, metric),
                                         unit: HealthMetric.unit(metric, latest.value))
                            StatementRule()
                            StatementRow(label: "Days with a reading", value: "\(values.count)")
                        }
                        StatementSectionLabel(text: "Readings")
                        StatementCard {
                            ForEach(Array(shown.reversed().enumerated()), id: \.offset) { index, reading in
                                if index > 0 { StatementRule() }
                                StatementRow(label: HealthMetric.dayText(reading.day),
                                             value: HealthMetric.text(reading.value, metric), unit: HealthMetric.unit(metric, latest.value))
                            }
                        }
                    }
                    Text(HealthMetric.sourceNote(metric))
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 4)
                } else {
                    StatementCard {
                        Text("No readings yet").font(.kern(.body))
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 96)
        }
        .background(HealthGround(color: color).ignoresSafeArea())
        .foregroundStyle(Statement.text)
        .kernPage(metric.title)   // LOCAL PATCH 184: one page title, in the page
        .environment(\.statementEmbedded, false)   // LOCAL PATCH 192: a page of its own, whatever opened it
        .task(id: repo.refreshSeq) {
            let stored = HealthMetric.inUnit(await repo.exploreSeries(key: metric.key, source: metric.source, days: 200), metric)
            all = await HealthMetric.kernOwn(metric, stored: stored, repo: repo, days: 200)   // LOCAL PATCH 194
            loaded = true
        }
    }

    private var chart: some View {
        Chart(points) { point in
            LineMark(x: .value("Day", point.date, unit: .day), y: .value(metric.title, point.value))
                .foregroundStyle(color)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            if points.count <= 31 {
                PointMark(x: .value("Day", point.date, unit: .day), y: .value(metric.title, point.value))
                    .foregroundStyle(color).symbolSize(24)
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .kernDayAxis(points.map(\.date), format: .dateTime.day().month(.abbreviated))
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine().foregroundStyle(Statement.rule)
                AxisValueLabel().foregroundStyle(Statement.dim)
            }
        }
        .accessibilityLabel("\(metric.title) by day")
    }
}

extension View {
    /// LOCAL PATCH 193: the day labels under a chart of readings. With one, two or three days the automatic
    /// marks named the same day four times ("5 Dec  5 Dec  5 Dec  5 Dec" under a single point, seen in the
    /// simulator run on a metric's Week): then each day that has a reading is named once.
    @ViewBuilder func kernDayAxis(_ dates: [Date], format: Date.FormatStyle, monthly: Bool = false) -> some View {
        let calendar = Calendar.current
        let days = Array(Set(dates.map { monthly ? (calendar.dateInterval(of: .month, for: $0)?.start ?? $0) : calendar.startOfDay(for: $0) })).sorted()
        if days.count < 4 {
            chartXAxis {
                AxisMarks(values: days) { _ in AxisValueLabel(format: format).foregroundStyle(Statement.dim) }
            }
        } else {
            chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel(format: format).foregroundStyle(Statement.dim) }
            }
        }
    }
}
