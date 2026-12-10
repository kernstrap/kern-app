import SwiftUI
import Charts
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

// LOCAL PATCH 219 (not upstream): the last original screens, as Kern's pages. Each takes its data from the models
// the original used and changes only what is drawn:
// - Momentum (was `MomentumScreen`): the ranked feed from `MomentumResolver`, worked out here because Kern's Home
//   does not (the original Today published it, and the original screen waited for that).
// - Compare (was `CompareView`): two to four metrics over one window, each on its own scale, and how each pair
//   moves together (`CorrelationEngine`), with the same remembered choice (`compare.selectedIds`, `compare.rangeRaw`).
// - Find a setting (was `SettingsView(searchSeed:)`): the search of Kern's Settings on a page of its own.
// The interval timer keeps its own view and gets Kern's face there (`IntervalTimerView.kernFace`).

// MARK: - Momentum

struct KernMomentumPage: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var store = MomentumStore.shared
    @AppStorage(DashboardMomentum.Keys.lastKind) private var lastKind = ""
    @AppStorage(DashboardMomentum.Keys.lastAt) private var lastAt: Double = 0
    @AppStorage(DashboardMomentum.Keys.snoozed) private var snoozedRaw = ""
    @AppStorage(DashboardMomentum.Keys.stepGoal) private var stepGoal = 0
    @State private var openRow: String?
    @State private var resolved = false

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Momentum", subtitle: "What matters most for you right now")
            if !resolved && store.updatedAt == nil {
                StatementCard {
                    Text("Working out what matters").font(.kern(.headline))
                    Text("Reading your days.").font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 2)
                }
            } else if store.messages.isEmpty {
                StatementCard {
                    Text("Nothing to flag right now").font(.kern(.headline))
                    Text("Momentum stays quiet when there's nothing worth acting on. Wear the strap and log your day, and it fills in.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                let needs = store.messages.filter { $0.tone != .positive }
                let going = store.messages.filter { $0.tone == .positive }
                if !needs.isEmpty {
                    StatementSectionLabel(text: "Worth acting on")
                    group(needs)
                }
                if !going.isEmpty {
                    StatementSectionLabel(text: "Going well")
                    group(going)
                }
                KernSettingsNote(text: String(localized: "Tap a line for what it rests on and what you can do about it."))
            }
        }
        .kernPage("Momentum")
        .task(id: repo.refreshSeq) { resolve() }
    }

    private func group(_ messages: [MomentumMessage]) -> some View {
        StatementCard {
            ForEach(Array(messages.enumerated()), id: \.offset) { index, message in
                if index > 0 { StatementRule() }
                row(message)
            }
        }
    }

    private func row(_ m: MomentumMessage) -> some View {
        let isOpen = openRow == m.headline
        let tint = color(m.tone)
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.snappy) { openRow = isOpen ? nil : m.headline }
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: MomentumSymbol.name(for: m.kind)).font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 28, height: 28)
                        .background(tint.opacity(0.18), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.headline).font(.kern(.body, .semibold)).foregroundStyle(Statement.text)
                            .multilineTextAlignment(.leading)
                        Text(m.detail).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                            .multilineTextAlignment(.leading).lineLimit(isOpen ? nil : 2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 6)
                    if let delta = m.deltaText {
                        Text(delta).font(.kern(.subheadline, .semibold)).monospacedDigit().foregroundStyle(Statement.text)
                    }
                }
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.kernPlain)
            .accessibilityAddTraits(isOpen ? .isSelected : [])
            if isOpen {
                VStack(alignment: .leading, spacing: 10) {
                    if let line = m.actionLine {
                        Text(line).font(.kern(.footnote)).foregroundStyle(Statement.body)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let p = m.progress {
                        HStack(spacing: 10) {
                            KernBar(fraction: p.fraction, color: tint, height: 6)
                            Text(p.chipText ?? p.label).font(.kern(.caption)).monospacedDigit().foregroundStyle(Statement.dim)
                                .lineLimit(1)
                        }
                    }
                    // The one action this page can serve; the others belong to Home's own sheets and are left out
                    // rather than drawn dead (as the original page did).
                    if let action = m.action, action.destination == .goalJourney {
                        NavigationLink(value: KernSettingsRoute.ringGoals) {
                            Text(action.title)
                        }
                        .buttonStyle(KernButtonStyle(kind: .secondary, tint: tint, compact: true))
                    }
                }
                .padding(.leading, 40)
                .padding(.bottom, 10)
                .transition(.opacity)
            }
        }
    }

    private func color(_ tone: MomentumTone) -> Color {
        switch tone {
        case .positive: return Statement.good
        case .neutral: return Statement.accent
        case .caution: return KernSoft.amber
        case .critical: return Statement.heart
        }
    }

    /// The feed for today, through the one builder and resolver every Today screen uses (`DashboardMomentum`).
    private func resolve() {
        let days = repo.days
        let dayKey = repo.today?.day ?? Repository.logicalDayKey(Date())
        let display = repo.today ?? days.last(where: { $0.day == dayKey })
        let steps = DailyStepsReading.resolve(strapSteps: display?.steps, appleSteps: nil, estimatedSteps: nil)
        DashboardMomentum.publish(
            context: DashboardMomentum.context(displayDay: display, allDays: days,
                                               hrvBaseline: repo.chargeBaselines(forDay: dayKey)?.hrv,
                                               restTraits: repo.restTraits, dayKey: dayKey, isToday: true,
                                               steps: steps, stepGoal: stepGoal,
                                               live: DashboardMomentum.LiveInput(model: model)),
            allDays: days, snoozedRaw: snoozedRaw, lastKind: lastKind, lastAt: lastAt, retrospective: false)
        resolved = true
    }
}

// MARK: - Compare

struct KernComparePage: View {
    @EnvironmentObject private var repo: Repository
    // The same remembered choice as the original page (#358), so either opens on what the other left.
    @AppStorage("compare.rangeRaw") private var rangeRaw = CompareRange.year.rawValue
    @AppStorage("compare.selectedIds") private var savedIds = ""
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    @State private var selected: [MetricDescriptor] = CompareView.initialSelection()
    @State private var full: [String: [(day: String, value: Double)]] = [:]
    @State private var loaded = false

    private static let colors: [Color] = [Statement.accent, Statement.vitals, Statement.sleep, Statement.energy]
    private static let ranges: [CompareRange] = [.month, .quarter, .half, .year, .all]
    private let maxSelection = 4

    private var range: CompareRange { CompareRange(rawValue: rangeRaw) ?? .year }
    private var effortScale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }

    private var rangeIndex: Binding<Int> {
        Binding(get: { Self.ranges.firstIndex(of: range) ?? 3 },
                set: { rangeRaw = Self.ranges[min(max($0, 0), Self.ranges.count - 1)].rawValue })
    }

    var body: some View {
        let series = activeSeries
        let shown = series.filter { !$0.rows.isEmpty }
        StatementScreen {
            StatementHeader(title: "Compare", subtitle: "Two to four measures side by side")
            KernSegment(labels: Self.ranges.map(\.label), selection: rangeIndex, fill: true)

            StatementSectionLabel(text: "Measures")
            StatementCard {
                ForEach(Array(series.enumerated()), id: \.element.id) { index, s in
                    if index > 0 { StatementRule() }
                    measureRow(s)
                }
                if !series.isEmpty { StatementRule() }
                addMenu.padding(.vertical, 10)
            }

            if selected.count < 2 {
                KernSettingsNote(text: String(localized: "Pick at least two measures to compare."))
            } else if shown.isEmpty {
                StatementCard {
                    Text(loaded ? "No data for these measures in \(range.phrase)." : "Reading your history…")
                        .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                }
            } else {
                StatementSectionLabel(text: "Over \(range.phrase)")
                StatementCard {
                    overlay(shown).frame(height: 200)
                    Text("Each line on its own scale, lowest to highest in the window.")
                        .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 8)
                }
                relationships(shown)
            }
        }
        .kernPage("Compare")
        .task(id: "\(selected.map(\.id).joined(separator: "|"))#\(repo.refreshSeq)") { await load() }
    }

    // MARK: Rows

    private func measureRow(_ s: KernCompareSeries) -> some View {
        HStack(spacing: 10) {
            Circle().fill(s.color).frame(width: 10, height: 10).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(s.metric.title).font(.kern(.body))
                Text(s.rows.isEmpty ? String(localized: "No readings in this window")
                     : "\(s.metric.format(s.low, effortScale: effortScale)) to \(s.metric.format(s.high, effortScale: effortScale)) · \(s.rows.count) days")
                    .font(.kern(.caption)).monospacedDigit().foregroundStyle(Statement.dim)
            }
            Spacer(minLength: 8)
            Button { remove(s.metric) } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Statement.dim)
                    .frame(width: 30, height: 30).background(Statement.raised, in: Circle())
            }
            .buttonStyle(.kernPlain)
            .accessibilityLabel("Remove \(s.metric.title)")
        }
        .padding(.vertical, 8)
    }

    private var addMenu: some View {
        Menu {
            ForEach(MetricCatalog.categories, id: \.self) { category in
                let metrics = MetricCatalog.inCategory(category)
                if !metrics.isEmpty {
                    Section(MetricCatalog.categoryDisplayName(category)) {
                        ForEach(metrics) { metric in
                            let isOn = selected.contains(metric)
                            Button { toggle(metric) } label: {
                                Label(metric.title, systemImage: isOn ? "checkmark" : metric.icon)
                            }
                            .disabled(!isOn && selected.count >= maxSelection)
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill")
                Text(selected.count >= maxSelection ? "Four at most" : "Add a measure")
                Spacer()
            }
            .font(.kern(.body, .semibold))
            .foregroundStyle(selected.count >= maxSelection ? Statement.dim : Statement.accent)
            .contentShape(Rectangle())
        }
        .disabled(selected.count >= maxSelection)
        .accessibilityLabel("Add a measure to compare")
    }

    // MARK: Chart

    private func overlay(_ series: [KernCompareSeries]) -> some View {
        Chart {
            ForEach(series) { s in
                ForEach(Array(s.rows.enumerated()), id: \.offset) { _, row in
                    if let date = KernCompareSeries.date(row.day) {
                        LineMark(x: .value("Day", date), y: .value("Share", s.share(row.value)),
                                 series: .value("Measure", s.id))
                            .foregroundStyle(s.color)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                            .interpolationMethod(.monotone)
                    }
                }
            }
        }
        .chartYScale(domain: 0...1)
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(Statement.rule)
                AxisValueLabel(format: .dateTime.month(.abbreviated).day()).foregroundStyle(Statement.dim)
                    .font(.kern(.caption2))
            }
        }
        .accessibilityLabel("The chosen measures over \(range.phrase), each on its own scale")
    }

    // MARK: Relationships

    private struct Pair: Identifiable {
        let a: KernCompareSeries
        let b: KernCompareSeries
        let points: [(Double, Double)]
        let r: Double
        let n: Int
        var id: String { a.id + "~" + b.id }
    }

    private func pairs(_ series: [KernCompareSeries]) -> [Pair] {
        var out: [Pair] = []
        guard series.count >= 2 else { return out }
        for i in 0..<(series.count - 1) {
            for j in (i + 1)..<series.count {
                let points = CorrelationEngine.alignByDay(series[i].rows, series[j].rows)
                guard points.count >= 3, let c = CorrelationEngine.pearson(points) else { continue }
                out.append(Pair(a: series[i], b: series[j], points: points, r: c.r, n: c.n))
            }
        }
        return out.sorted { abs($0.r) > abs($1.r) }
    }

    @ViewBuilder private func relationships(_ series: [KernCompareSeries]) -> some View {
        let found = pairs(series)
        StatementSectionLabel(text: "How they move together")
        if let first = found.first {
            StatementCard {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(first.a.metric.title) and \(first.b.metric.title)").font(.kern(.subheadline, .semibold))
                    Spacer(minLength: 8)
                    Text("one dot a day").font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
                KernCompareScatter(points: first.points, color: first.b.color)
                    .frame(height: 170).padding(.vertical, 10)
                    .accessibilityHidden(true)
                Text(sentence(first)).font(.kern(.subheadline)).fixedSize(horizontal: false, vertical: true)
                Text("\(first.n) shared days · r \(first.r.formatted(.number.precision(.fractionLength(2))))")
                    .font(.kern(.caption)).monospacedDigit().foregroundStyle(Statement.dim).padding(.top, 4)
            }
            if found.count > 1 {
                StatementCard {
                    ForEach(Array(found.dropFirst().enumerated()), id: \.element.id) { index, p in
                        if index > 0 { StatementRule() }
                        KernRow(label: "\(p.a.metric.title) and \(p.b.metric.title)", detail: strength(p.r), stacked: true) {
                            Text(p.r.formatted(.number.precision(.fractionLength(2))))
                                .font(.kern(.subheadline, .semibold)).monospacedDigit()
                        }
                    }
                }
            }
            KernSettingsNote(text: String(localized: "A link between two measures is not proof that one causes the other."))
        } else {
            StatementCard {
                Text("Not enough days with both measures in \(range.phrase). Widen the window.")
                    .font(.kern(.subheadline)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The original's words for a pair (`CompareView.forgeSentence`), by the same bands of r.
    private func sentence(_ p: Pair) -> String {
        let a = p.a.metric.title, b = p.b.metric.title
        switch (abs(p.r), p.r >= 0) {
        case (..<0.3, _): return String(localized: "\(a) and \(b) move largely on their own.")
        case (..<0.5, true): return String(localized: "When \(a) rises, \(b) tends to rise a little. A link, not proof of cause.")
        case (..<0.5, false): return String(localized: "When \(a) rises, \(b) tends to fall a little. A link, not proof of cause.")
        case (_, true): return String(localized: "When \(a) rises, \(b) tends to rise. A clear link, not proof of cause.")
        case (_, false): return String(localized: "When \(a) rises, \(b) tends to fall. A clear link, not proof of cause.")
        }
    }

    private func strength(_ r: Double) -> String {
        switch abs(r) {
        case ..<0.3: return String(localized: "Largely on their own")
        case ..<0.5: return r >= 0 ? String(localized: "Rise together a little") : String(localized: "One rises as the other falls, a little")
        default: return r >= 0 ? String(localized: "Rise together") : String(localized: "One rises as the other falls")
        }
    }

    // MARK: Data

    /// Each measure over the window, counted back from its own last reading; a measure with nothing in the window
    /// widens to the next one that has some, as on the original page.
    private var activeSeries: [KernCompareSeries] {
        selected.enumerated().map { index, metric in
            let rows = full[metric.id] ?? []
            var window = KernCompareSeries.slice(rows, range)
            if window.isEmpty, !rows.isEmpty {
                for wider in range.widening {
                    window = KernCompareSeries.slice(rows, wider)
                    if !window.isEmpty { break }
                }
            }
            return KernCompareSeries(metric: metric, color: Self.colors[index % Self.colors.count], rows: window)
        }
    }

    private func load() async {
        for metric in selected {
            full[metric.id] = await repo.resolvedSeries(key: metric.key, source: metric.source).values
        }
        loaded = true
    }

    private func toggle(_ metric: MetricDescriptor) {
        if selected.contains(metric) { remove(metric); return }
        guard selected.count < maxSelection else { return }
        withAnimation(.snappy) { selected.append(metric) }
        savedIds = selected.map(\.id).joined(separator: ",")
    }

    private func remove(_ metric: MetricDescriptor) {
        withAnimation(.snappy) { selected.removeAll { $0 == metric } }
        savedIds = selected.map(\.id).joined(separator: ",")
    }
}

/// One measure over the window: its rows, its colour, its lowest and highest.
private struct KernCompareSeries: Identifiable {
    let metric: MetricDescriptor
    let color: Color
    let rows: [(day: String, value: Double)]
    let low: Double
    let high: Double
    var id: String { metric.id }

    init(metric: MetricDescriptor, color: Color, rows: [(day: String, value: Double)]) {
        self.metric = metric; self.color = color; self.rows = rows
        low = rows.map(\.value).min() ?? 0
        high = rows.map(\.value).max() ?? 0
    }

    /// Where a value sits between the window's lowest and highest, 0 to 1; a flat line sits in the middle.
    func share(_ value: Double) -> Double {
        guard high > low else { return 0.5 }
        return min(max((value - low) / (high - low), 0), 1)
    }

    private static let parser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func date(_ day: String) -> Date? { parser.date(from: day) }

    static func slice(_ rows: [(day: String, value: Double)], _ range: CompareRange) -> [(day: String, value: Double)] {
        guard let n = range.days else { return rows }
        guard let lastDay = rows.last?.day, let last = date(lastDay) else { return [] }
        let cutoff = last.addingTimeInterval(-Double(n - 1) * 86_400)
        return rows.filter { row in date(row.day).map { $0 >= cutoff } ?? false }
    }
}

/// The days of a pair as dots, each measure on its own scale.
private struct KernCompareScatter: View {
    let points: [(Double, Double)]
    let color: Color

    var body: some View {
        Canvas { context, size in
            guard let x0 = points.map(\.0).min(), let x1 = points.map(\.0).max(),
                  let y0 = points.map(\.1).min(), let y1 = points.map(\.1).max() else { return }
            let pad: CGFloat = 6
            for (x, y) in points {
                let fx = x1 > x0 ? (x - x0) / (x1 - x0) : 0.5
                let fy = y1 > y0 ? (y - y0) / (y1 - y0) : 0.5
                let px = pad + CGFloat(fx) * (size.width - pad * 2)
                let py = size.height - pad - CGFloat(fy) * (size.height - pad * 2)
                context.fill(Path(ellipseIn: CGRect(x: px - 3, y: py - 3, width: 6, height: 6)), with: .color(color.opacity(0.75)))
            }
        }
        .background {
            RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous).fill(Statement.raised.opacity(0.5))
        }
    }
}

// MARK: - Find a setting

struct KernSettingsSearchPage: View {
    @State private var query: String
    @FocusState private var focused: Bool

    init(seed: String = "") {
        _query = State(initialValue: seed)
    }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Find a setting", subtitle: "Every page of Kern's settings")
            StatementCard {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Statement.dim).accessibilityHidden(true)
                    TextField("For example \"units\" or \"double tap\"", text: $query)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .submitLabel(.search)
                        .focused($focused)
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Statement.dim)
                        }
                        .buttonStyle(.kernPlain)
                        .accessibilityLabel("Clear")
                    }
                }
                .padding(.vertical, 8)
                KernSettingsSearchHits(query: query)
            }
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                KernSettingsNote(text: String(localized: "Type what the setting does or what it is called. Each hit opens the page that holds it."))
            }
        }
        .kernPage("Find a setting")
        .onAppear { if query.isEmpty { focused = true } }
    }
}
