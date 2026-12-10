import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

// LOCAL PATCH: the Statement screen layer.

/// Vitals: last night's readings, each with its trend, where it stands against your own baseline (or
/// how many nights that baseline still needs), and its source. A reading opens how it is calculated.
struct StatementVitalsView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @Environment(\.sleepPresentationStore) private var sceneSleepStore

    @State private var day = StatementDay()
    @Environment(\.statementSeedDay) private var seedDay
    @ObservedObject private var selection = HealthDate.shared
    // LOCAL PATCH 129: Apple Health's Vitals layout: D / W / M / 6M, the night as dots. LOCAL PATCH 131: the
    // per-vital cards are no longer here; All metrics has every reading.
    @Environment(\.dashboardAppModel) private var appModel
    @AppStorage("kern.vitals.range") private var range = 1
    @State private var nightSpO2: KernNightSpO2.Summary?
    @State private var spo2Key = ""
    @State private var history: [KernVitalsNight] = []
    @State private var historyKey = ""
    /// LOCAL PATCH 181: the night to show in D when opened from a night (the Sleep page's arrows can be on
    /// another night than the selected date's). Nil follows the date control.
    var nightKey: String? = nil

    /// The night shown in D: the selected day's, or on today the newest night the readings carry.
    private var shownKey: String {
        if let nightKey { return nightKey }
        let measured = day.vitals.filter { $0.value != nil && !$0.key.hasPrefix("spo2") }
        let selected = Repository.localDayKey(selection.shown)
        if !selection.isToday || measured.contains(where: { $0.day == selected }) { return selected }
        return measured.compactMap(\.day).max() ?? selected
    }

    private var shownNight: KernVitalsNight {
        KernVitalsChart.night(dayKey: shownKey, readings: day.vitals,
                              spo2Average: spo2Key == shownKey ? nightSpO2?.average : nil, days: repo.days)
    }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Vitals", subtitle: "Compared with your own range")
            // LOCAL PATCH 192: the range switch is the one the other pages' charts use, in the card's heading;
            // "All metrics" and "About Vitals" are a list at the end, as every page ends.
            if range == 1 { dayChart } else { historyChart }
            // LOCAL PATCH 131: no expanding "Show more vitals data"; every reading and its history is on the
            // existing All metrics page.
            KernMoreList {
                NavigationLink(value: KernSettingsRoute.metrics) {
                    KernMoreRow(icon: "square.grid.2x2.fill", color: Statement.vitals, title: "All metrics",
                                detail: "Every reading and its history")
                }
                NavigationLink {
                    KernSubPage(title: "About Vitals") { aboutCard }
                } label: {
                    KernMoreRow(icon: "info.circle", color: Statement.vitals, title: "About Vitals",
                                detail: "What is measured and what an outlier means")
                }
            }
            .buttonStyle(.kernPlain)
        }
        .onAppear { if !day.loaded, let seedDay { day = seedDay } }
        .refreshable { await repo.refresh(); await load() }
        .task(id: "\(repo.refreshSeq)|\(selection.key)") { await load() }
        .task(id: "\(shownKey)|\(repo.refreshSeq)") {
            let key = shownKey
            let summary = await KernVitalsChart.spo2(repo: repo, dayKey: key)
            nightSpO2 = summary; spo2Key = key
        }
        .task(id: "\(range)|\(selection.key)|\(repo.refreshSeq)") {
            guard range > 1 else { return }
            let key = "\(range)|\(selection.key)|\(repo.refreshSeq)"
            guard key != historyKey else { return }
            history = await KernVitalsChart.history(repo: repo, end: selection.shown, nights: range)
            historyKey = key
        }
    }

    private var dayChart: some View {
        let night = shownNight
        return StatementCard {
            heading
            Text(night.headline).font(.kern(size: 28, .semibold)).tracking(-0.5)
                .foregroundStyle(night.outliers > 0 ? Statement.heart : Statement.text)
                .padding(.top, 10)
            Text(KernVitalsChart.dateLine(night.dayKey)).font(.kern(.caption)).foregroundStyle(Statement.dim)
            if let note = KernVitalsChart.note(night, illness: illnessFor(night)) {
                Text(note).font(.kern(.footnote)).foregroundStyle(Statement.text).padding(.top, 6)
            }
            // LOCAL PATCH 131: a finger dragged across the chart reads each vital's number and typical range.
            KernVitalsChartView(night: night, scrubbable: true).padding(.top, 14)
            KernVitalsPill(night: night).padding(.top, 14)
        }
    }

    /// The illness watch judges only the newest night.
    private func illnessFor(_ night: KernVitalsNight) -> IllnessSignalEngine.Result? {
        guard night.dayKey == repo.today?.day else { return nil }
        return appModel?.illnessSignal
    }

    private var historyChart: some View {
        let measured = history.filter { $0.measured > 0 }
        let withOutliers = measured.filter { $0.outliers > 0 }
        let several = measured.filter(\.several)
        return StatementCard {
            heading
            Text(withOutliers.isEmpty ? (measured.isEmpty ? "No vitals" : "Typical")
                 : withOutliers.count == 1 ? "1 night with outliers" : "\(withOutliers.count) nights with outliers")
                .font(.kern(size: 28, .semibold)).tracking(-0.5)
                .padding(.top, 10)
            Text(historySpan).font(.kern(.caption)).foregroundStyle(Statement.dim)
            if !several.isEmpty {
                Text(several.count == 1 ? "On 1 night several vitals were outside your typical range at once."
                     : "On \(several.count) nights several vitals were outside your typical range at once.")
                    .font(.kern(.footnote)).padding(.top, 6)
            }
            KernVitalsHistoryView(nights: history) { picked in
                if let date = KernVitalsChart.dayStart(picked.dayKey) {
                    selection.set(date)
                    range = 1
                }
            }
            .padding(.top, 14)
            Text("A dot is a typical night, a bar a night with outliers, taller with more. Tap a night to see it.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 8)
        }
    }

    private var historySpan: String {
        guard let first = history.first.flatMap({ KernVitalsChart.dayStart($0.dayKey) }),
              let last = history.last.flatMap({ KernVitalsChart.dayStart($0.dayKey) }) else { return "" }
        return "\(first.formatted(.dateTime.day().month(.abbreviated))) to \(last.formatted(.dateTime.day().month(.abbreviated).year()))"
    }

    /// LOCAL PATCH 192: the chart card's heading, with the range switch at its trailing edge.
    private var heading: some View {
        let ranges = [1, 7, 30, 180]
        return HStack(spacing: 8) {
            KernEyebrow(text: range == 1 ? "The night" : "Nights", icon: "waveform.path.ecg", tint: Statement.vitals)
            KernSegment(labels: ["D", "W", "M", "6M"],
                        selection: Binding(get: { ranges.firstIndex(of: range) ?? 0 }, set: { range = ranges[$0] }))
        }
    }

    private var aboutCard: some View {
        StatementCard {
            Text("Each night the strap measures your resting heart rate, HRV, breathing, skin temperature, blood oxygen and how long you slept. Each is compared with your own typical range, not with other people's.")
                .font(.kern(.footnote))
            Text("The range comes from about two weeks of nights with the strap, and keeps adjusting as more come in. Apple Watch nights do not count: it is a different device.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 6)
            Text("One reading outside the range is common and usually means nothing. Several at once can go with an illness coming on, alcohol, a late meal or a hard day. It is not a diagnosis.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 6)
            Text("For the best readings, wear the strap snug and sleep in it.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 6)
        }
    }

    private func load() async {
        // LOCAL PATCH 181: a load overtaken by a newer one (another day picked meanwhile) is dropped.
        let loadedDay = await StatementDay.load(repo: repo, profile: profile,
                                                sleepStore: sceneSleepStore ?? repo.sleepPresentation, previous: day,
                                                date: selection.day)
        guard !Task.isCancelled else { return }
        day = loadedDay
    }
}
