import SwiftUI
import Charts
import WhoopStore
import StrandDesign
import StrandAnalytics
import StrandCore

// LOCAL PATCH 212 (not upstream): the Cardio analysis in Kern's own parts. The Workouts page's History tab
// opened the original `CardioView`, a page of the old look inside Kern. This page reads the same
// `CardioModel` and shows the same figures, card for card: the week and its history window, the load against
// the wearer's usual (worded through `CardioLoadReadout`, as the original), the week's figures and its usual
// moving time, the load history, the most used activity and the average heart rate, time in zone, how the
// week was spent, a sport's pace or speed over time with its trends, the bests, the sessions, the training
// history, the explainers and the Coach button. Nothing is worked out here that the model does not already
// give. A session opens Kern's own workout page rather than the original detail screen.

struct KernCardioPage: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore

    @StateObject private var model = CardioModel()

    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceSystemRaw = ""
    private var units: UnitSystem {
        UnitPrefs.resolveDistance(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric,
                                  override: distanceSystemRaw)
    }

    @State private var openSession: KernHistoryItem?
    @State private var explainer: KernCardioExplainer?
    @State private var span = 1   // 7D · 4W · 12W, as the original chart opened on four weeks

    private let tint = Statement.heart

    var body: some View {
        ScrollViewReader { proxy in
            StatementScreen {
                StatementHeader(title: "Cardio",
                                subtitle: "See how hard your heart worked, where the time went and whether your pace or fitness is improving.")
                if !model.loaded {
                    HealthSkeleton()
                } else if model.sessions.isEmpty {
                    emptyState
                } else {
                    weekControl
                    loadHero
                    loadChart
                    weekFigures
                    intensityCard.id("intensity")
                    sportMix
                    activityTiles(proxy)
                    sportProgress.id("progress")
                    bests
                    sessions
                    historyLink
                    explainers
                }
            }
        }
        .kernPage("Cardio")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if let context = coachContext { CoachCardButton(context: context) }
            }
        }
        .sheet(item: $openSession) { item in
            KernWorkoutDetailSheet(item: item) { openSession = nil }
        }
        .sheet(item: $explainer) { item in KernCardioExplainerSheet(item: item) }
        .task(id: repo.refreshSeq) {
            model.zoneSet = profile.hrZoneSet
            await model.load(repo: repo)
        }
        .onChange(of: model.range) { _, _ in
            Task { await model.load(repo: repo) }
        }
    }

    // MARK: Empty

    private var emptyState: some View {
        StatementCard {
            Text("No cardio sessions in the last \(model.range.days) days.").font(.kern(.body, .semibold))
            Text("Record or import a run, ride, swim or row. Kern then shows its pace, distance, heart-rate intensity and load.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 4)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: The week

    private var weekControl: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Endurance").font(.kern(.caption)).foregroundStyle(Statement.dim)
                Text(weekRangeText).font(.kern(.title3, .semibold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            Spacer(minLength: 8)
            Menu {
                ForEach(CardioModel.HistoryRange.allCases) { range in
                    Button {
                        model.range = range
                    } label: {
                        if range == model.range { Label(range.label, systemImage: "checkmark") } else { Text(range.label) }
                    }
                }
            } label: {
                Label(model.range.label, systemImage: "calendar")
                    .font(.kern(.caption, .semibold)).foregroundStyle(Statement.body)
                    .padding(.horizontal, 10).frame(height: 30)
                    .background(Statement.raised, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("History window"))
            stepButton("chevron.left", enabled: model.weekOffset > model.minWeekOffset, delta: -1,
                       label: String(localized: "Previous week"))
            stepButton("chevron.right", enabled: model.weekOffset < 0, delta: 1, label: String(localized: "Next week"))
        }
        .padding(.horizontal, 4)
    }

    private func stepButton(_ symbol: String, enabled: Bool, delta: Int, label: String) -> some View {
        Button { Task { await model.stepWeek(delta, repo: repo) } } label: {
            Image(systemName: symbol).font(.system(size: 12, weight: .bold))
                .frame(width: 30, height: 30)
                .background(Statement.raised, in: Circle())
                .kernReach(6)
        }
        .buttonStyle(.kernPlain)
        .foregroundStyle(enabled ? Statement.text : Statement.faint)
        .disabled(!enabled)
        .accessibilityLabel(Text(label))
    }

    private var weekRangeText: String {
        guard let monday = WeeklyDigestEngine.mondayOfWeek(containing: model.weekAnchorDay),
              let start = WeightSeries.date(forDay: monday),
              let end = WeightSeries.date(forDay: WeeklyDigestEngine.addDays(monday, 6)) else {
            return model.weekAnchorDay
        }
        let format = Date.FormatStyle().day().month(.abbreviated)
        return "\(start.formatted(format)) – \(end.formatted(format))"
    }

    // MARK: Load against the usual

    private var loadHero: some View {
        let text = heroText
        let state = LoadPillState.of(model.lane)
        let ratios = model.laneRatios.compactMap(\.cardio)
        return StatementCard(lifted: true) {
            HStack(spacing: 8) {
                KernEyebrow(text: String(localized: "Cardio load"), icon: "heart.fill", tint: tint)
                if text.statement == nil {
                    Label(state.label, systemImage: state.symbol)
                        .font(.kern(.caption, .semibold)).foregroundStyle(pillColor(state))
                        .padding(.horizontal, 9).frame(height: 24)
                        .background(pillColor(state).opacity(0.16), in: Capsule())
                        .fixedSize()
                }
            }
            if let statement = text.statement {
                Text(statement.value)
                    .font(statement.isFigure ? .kern(size: 40, .semibold) : .kern(.title3, .semibold))
                    .tracking(statement.isFigure ? -0.6 : 0).monospacedDigit()
                    .lineLimit(statement.isFigure ? 1 : 2).minimumScaleFactor(0.6)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
                Text(statement.caption).font(.kern(.subheadline)).foregroundStyle(Statement.body)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let percent = model.lane?.trend?.percentChange {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(LoadFormat.signedPercent(percent)).font(.kern(size: 40, .semibold)).tracking(-0.6).monospacedDigit()
                    Text("vs. your usual").font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
                .padding(.top, 10)
            }
            if ratios.count >= 2 {
                KernCardioRatioTrend(ratios: ratios, color: tint).padding(.top, 12)
            }
            if let coverage = text.coverage {
                Text(coverage).font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 10)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let caveat = text.caveat {
                Label {
                    Text(caveat).foregroundStyle(Statement.text)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(KernSoft.amber)
                }
                .font(.kern(.caption)).padding(.top, 6)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func pillColor(_ state: LoadPillState) -> Color {
        switch state {
        case .below: return Statement.vitals
        case .usual: return Statement.good
        case .higher: return KernSoft.amber
        case .muchHigher: return Statement.energy
        default: return Statement.dim
        }
    }

    /// The headline, worded through `CardioLoadReadout` exactly as the original page words it.
    private var heroText: (statement: LoadHeroStatement?, coverage: String?, caveat: String?) {
        guard let lane = model.lane,
              let readout = CardioLoadReadout.resolve(
                possibleCount: lane.possibleCount, measuredCount: lane.measuredCount,
                seriesMeasured: model.laneSeries?.measured ?? true,
                percentChange: lane.trend?.percentChange, band: lane.reading?.band,
                completeWeeks: lane.relative.completeWeeks)
        else { return (nil, nil, nil) }
        let measured = String(localized: "Heart rate recorded in \(lane.measuredCount) of \(lane.possibleCount) sessions")
        switch readout {
        case .noHeartRate:
            return (LoadHeroStatement(value: String(localized: "Nothing to compare"),
                                      caption: String(localized: "None of these sessions was recorded with heart rate, so how hard they were cannot be read."),
                                      isFigure: false), nil, nil)
        case let .comparison(percent, band, readsLow):
            return (LoadHeroStatement(value: LoadFormat.signedPercent(percent),
                                      caption: comparisonCaption(band, percent: percent)),
                    measured,
                    readsLow ? String(localized: "A session without heart rate counts as nothing here, so this reads low.") : nil)
        case .notEnoughWeeks:
            return (LoadHeroStatement(value: String(localized: "Not enough weeks yet"),
                                      caption: String(localized: "A week is only ever compared with your own earlier weeks. There are not yet enough of them."),
                                      isFigure: false), measured, nil)
        case .tooFewMeasured:
            return (LoadHeroStatement(value: String(localized: "Too few sessions measured"),
                                      caption: String(localized: "Heart rate is missing from most of these sessions, so a comparison would read low."),
                                      isFigure: false), nil, nil)
        }
    }

    private func comparisonCaption(_ band: RelativeLoadBand?, percent: Double) -> String {
        switch band {
        case .below: return String(localized: "easier than your usual week")
        case .usual: return String(localized: "about as hard as your usual week")
        case .higher: return String(localized: "harder than your usual week")
        case .muchHigher: return String(localized: "much harder than your usual week")
        case nil:
            if percent >= 1 { return String(localized: "harder than your usual week") }
            if percent <= -1 { return String(localized: "easier than your usual week") }
            return String(localized: "about as hard as your usual week")
        }
    }

    // MARK: Load history

    private var loadChart: some View {
        let spanValue: LoadHistorySpan = [.week, .fourWeeks, .twelveWeeks][span]
        let bars = LoadHistoryBuckets.bars(byDay: model.laneSeries?.byDay ?? [:],
                                           unknownDays: model.laneSeries?.unknownDays ?? [],
                                           span: spanValue, readingDay: model.laneReadingDay)
        let usual = spanValue == .week ? nil
            : model.lane?.relative.personalRange.map { $0.usualLowerBound...$0.usualUpperBound }
        return StatementCard {
            HStack {
                KernEyebrow(text: String(localized: "Cardio load"))
                KernSegment(labels: LoadHistorySpan.allCases.map(\.label), selection: $span).fixedSize()
            }
            .padding(.bottom, 10)
            Chart {
                if let usual {
                    RectangleMark(yStart: .value("Usual low", usual.lowerBound), yEnd: .value("Usual high", usual.upperBound))
                        .foregroundStyle(tint.opacity(0.13))
                }
                ForEach(bars) { bar in
                    if let value = bar.value {
                        BarMark(x: .value("Period", bar.start), y: .value("Load", value), width: .ratio(0.62))
                            .foregroundStyle(bar.isSelected
                                             ? AnyShapeStyle(LinearGradient(colors: KernSoft.heart, startPoint: .top, endPoint: .bottom))
                                             : AnyShapeStyle(tint.opacity(bar.containsUnknown ? 0.3 : 0.6)))
                            .cornerRadius(5)
                    }
                }
            }
            .chartXScale(domain: bars.map(\.start))
            .chartYAxis(.hidden)
            .chartXAxis {
                AxisMarks { value in
                    AxisValueLabel {
                        if let start = value.as(String.self) {
                            Text(verbatim: axisLabel(start, week: spanValue == .week))
                                .font(.kern(.caption2)).foregroundStyle(Statement.dim)
                        }
                    }
                }
            }
            .frame(height: 150)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: bars.compactMap { bar in
                bar.value.map { "\(axisLabel(bar.start, week: spanValue == .week)): \(Int($0.rounded()))" }
            }.joined(separator: ", ")))
            HStack(spacing: 14) {
                legendDot(tint.opacity(0.6), String(localized: "Cardio load"))
                if usual != nil { legendDot(tint.opacity(0.3), String(localized: "Your usual week")) }
                if bars.contains(where: \.containsUnknown) {
                    legendDot(tint.opacity(0.3), String(localized: "Partly unmeasured"))
                }
            }
            .padding(.top, 10)
            if spanValue != .week, model.lane?.relative.personalRange == nil {
                Text("Your usual range appears after eight complete weeks.")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func axisLabel(_ start: String, week: Bool) -> String {
        guard let date = WeightSeries.date(forDay: start) else { return start }
        return week ? date.formatted(.dateTime.weekday(.abbreviated)) : date.formatted(.dateTime.day().month(.defaultDigits))
    }

    private func legendDot(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1)
        }
    }

    // MARK: The week's figures

    private var weekFigures: some View {
        let week = model.week
        return VStack(spacing: 12) {
            StatementTileGrid {
                KernTile(label: String(localized: "Sessions"), icon: "figure.run", tint: tint, value: "\(week.sessionCount)")
                KernTile(label: String(localized: "Moving time"), icon: "clock.fill", tint: tint,
                         value: durationText(week.minutes * 60), note: usualMinutesText)
                KernTile(label: String(localized: "Distance"), icon: "point.topleft.down.to.point.bottomright.curvepath", tint: tint,
                         value: week.distanceM > 0 ? UnitFormatter.distanceFromMeters(week.distanceM, system: units) : "—",
                         note: distanceCoverageText)
                KernTile(label: String(localized: "Calories"), icon: "flame.fill", tint: tint,
                         value: week.energyKcal > 0 ? HevySource.groupedKg(week.energyKcal) : "—",
                         unit: week.energyKcal > 0 ? "kcal" : "")
            }
            if let typical = model.typicalMinutes, week.minutes > 0 {
                StatementCard { weekAgainstUsual(typical) }
            }
        }
    }

    /// This week's minutes on a bar, the wearer's usual week shaded behind it.
    private func weekAgainstUsual(_ typical: ClosedRange<Double>) -> some View {
        let scale = max(model.week.minutes, typical.upperBound, 1)
        return HStack(spacing: 10) {
            Text("vs your usual").font(.kern(.caption)).foregroundStyle(Statement.dim)
                .frame(width: 92, alignment: .leading)
            KernCardioRangeBar(value: model.week.minutes / scale,
                               typical: (typical.lowerBound / scale)...(typical.upperBound / scale), color: tint)
            Text(String(localized: "\(Int(typical.lowerBound.rounded()))–\(Int(typical.upperBound.rounded())) min"))
                .font(.kern(.caption)).monospacedDigit().foregroundStyle(Statement.dim).lineLimit(1)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var usualMinutesText: String? {
        guard let typical = model.typicalMinutes else { return nil }
        return String(localized: "usual \(Int(typical.lowerBound.rounded()))–\(Int(typical.upperBound.rounded()))")
    }

    private var distanceCoverageText: String? {
        guard model.week.sessionCount > 0, model.week.sessionsWithDistance < model.week.sessionCount else { return nil }
        return String(localized: "\(model.week.sessionsWithDistance) of \(model.week.sessionCount) sessions")
    }

    // MARK: Activity and heart rate

    @ViewBuilder private func activityTiles(_ proxy: ScrollViewProxy) -> some View {
        let top = model.loadShares.first
        if top != nil || model.weekAverageHr != nil {
            KernTileRow {
                if let top {
                    Button {
                        Task { await model.select(top.sport) }
                        withAnimation { proxy.scrollTo("progress", anchor: .top) }
                    } label: {
                        KernTile(label: String(localized: "Most used activity"), icon: KernCardioPage.symbol(for: top.modality),
                                 tint: sportColor(top.modality), opens: true, value: sportName(top.sport),
                                 note: activityDetail(top), size: 20, noteLines: 2)
                    }
                    .buttonStyle(.kernPlain)
                }
                if let hr = model.weekAverageHr {
                    Button {
                        withAnimation { proxy.scrollTo("intensity", anchor: .top) }
                    } label: {
                        KernTile(label: String(localized: "Average heart rate"), icon: "heart.fill", tint: tint, opens: true,
                                 value: "\(Int(hr.rounded()))", unit: String(localized: "bpm"),
                                 note: model.typicalAverageHr.map { String(localized: "usual \(Int($0.rounded())) bpm") })
                    }
                    .buttonStyle(.kernPlain)
                }
                if top == nil || model.weekAverageHr == nil { Color.clear.frame(maxWidth: .infinity) }
            }
        }
    }

    private func activityDetail(_ share: CardioSportLoadShare) -> String {
        var parts = [String(localized: "\(Int((share.share * 100).rounded())) % of this week's cardio")]
        if let pace = model.topSportPace {
            switch share.modality.readout {
            case .pace: parts.append(paceText(secPerKm: pace, modality: share.modality))
            case .speed:
                if let speed = UnitFormatter.speedFromKilometersPerHour(3600 / pace, system: units) { parts.append(speed) }
            case .none: break
            }
        }
        return parts.joined(separator: " · ")
    }

    static func symbol(for modality: CardioModality) -> String {
        switch modality {
        case .foot: return "figure.run"
        case .cycling: return "bicycle"
        case .swimming: return "figure.pool.swim"
        case .rowing: return "figure.rower"
        default: return "figure.mixed.cardio"
        }
    }

    /// One colour a kind of sport, from Kern's own: on foot green, cycling amber, water blue, the rest the
    /// page's heart colour.
    private func sportColor(_ modality: CardioModality) -> Color {
        switch modality {
        case .foot: return Statement.good
        case .cycling: return KernSoft.amber
        case .swimming, .rowing: return Statement.vitals
        default: return Statement.heart
        }
    }

    // MARK: Time in zone

    @ViewBuilder private var intensityCard: some View {
        if let split = model.zoneSplit, split.total > 0 {
            let minutes = split.minutes
            let total = split.total
            StatementCard {
                KernEyebrow(text: String(localized: "Intensity"), trailing: durationText(total * 60),
                            icon: "waveform.path.ecg", tint: tint)
                Text("Time in zone").font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 2)
                GeometryReader { geo in
                    let width = max(0, geo.size.width - 8)
                    HStack(spacing: 2) {
                        ForEach(0..<5, id: \.self) { index in
                            Rectangle().fill(zoneColor(index + 1))
                                .frame(width: max(0, CGFloat(minutes[index] / total) * width))
                        }
                    }
                }
                .frame(height: 26)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .padding(.top, 10)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(zoneSplitAccessibilityLabel(minutes, total: total))
                HStack(spacing: 0) {
                    ForEach(0..<5, id: \.self) { index in zoneStat(index + 1, minutes: minutes[index], total: total) }
                }
                .padding(.top, 12)
            }
        }
    }

    private func zoneColor(_ zone: Int) -> Color {
        Statement.zoneColors[min(max(zone, 0), Statement.zoneColors.count - 1)]
    }

    private func zoneStat(_ zone: Int, minutes: Double, total: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2, style: .continuous).fill(zoneColor(zone)).frame(width: 8, height: 8)
                Text(verbatim: "Z\(zone)").font(.kern(.caption2, .semibold)).foregroundStyle(Statement.dim)
            }
            Text("\(Int((minutes / max(total, 0.001) * 100).rounded()))%").font(.kern(.subheadline, .semibold)).monospacedDigit()
            Text(durationText(minutes * 60)).font(.kern(.caption)).monospacedDigit().foregroundStyle(Statement.dim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func zoneSplitAccessibilityLabel(_ minutes: [Double], total: Double) -> String {
        let parts = (1...5).map { zone in
            String(localized: "zone \(zone) \(Int((minutes[zone - 1] / total * 100).rounded())) percent")
        }
        return String(localized: "Heart-rate zone split: \(parts.joined(separator: ", "))")
    }

    private func zoneProvenanceText(_ split: CardioZoneSplit) -> String {
        let base = split.sessionsRead == split.sessionsPossible
            ? String(localized: "Measured across all \(split.sessionsRead) sessions this week.")
            : String(localized: "Measured across \(split.sessionsRead) of \(split.sessionsPossible) sessions this week; the rest had no heart-rate trace complete enough to bin.")
        guard split.usedMinuteBuckets else { return base }
        return base + " " + String(localized: "Part of it comes from Apple Health, which stores one averaged heart rate per minute: enough for time in zone, not enough to resolve intervals shorter than a minute.")
    }

    // MARK: How the week was spent

    @ViewBuilder private var sportMix: some View {
        if model.week.bySport.count > 1, model.week.minutes > 0 {
            let colors = sportMixColors
            StatementCard {
                KernEyebrow(text: String(localized: "How the week was spent"), trailing: String(localized: "Moving time"))
                GeometryReader { geo in
                    let gaps = 3 * CGFloat(max(0, model.week.bySport.count - 1))
                    let usable = max(1, geo.size.width - gaps)
                    HStack(spacing: 3) {
                        ForEach(Array(model.week.bySport.enumerated()), id: \.offset) { index, total in
                            Rectangle().fill(colors[index])
                                .frame(width: max(2, usable * total.minutes / model.week.minutes))
                        }
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 12)
                .padding(.vertical, 10)
                .accessibilityHidden(true)
                ForEach(Array(model.week.bySport.enumerated()), id: \.offset) { index, total in
                    if index > 0 { StatementRule() }
                    KernRow(label: sportName(total.sport), dot: colors[index]) {
                        Text(sportMixDetail(total)).font(.kern(.caption)).monospacedDigit()
                            .foregroundStyle(Statement.body).lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func sportMixDetail(_ total: CardioSportTotal) -> String {
        var parts = [durationText(total.minutes * 60)]
        if total.distanceM > 0 { parts.append(UnitFormatter.distanceFromMeters(total.distanceM, system: units)) }
        parts.append(total.sessionCount == 1 ? String(localized: "1 session") : String(localized: "\(total.sessionCount) sessions"))
        return parts.joined(separator: " · ")
    }

    /// Two sports of one colour: the repeat is stepped down so the bar shows two blocks.
    private var sportMixColors: [Color] {
        var seen: [String: Int] = [:]
        return model.week.bySport.map { total in
            let key = "\(KernCardioPage.symbol(for: total.modality))"
            let repeats = seen[key, default: 0]
            seen[key] = repeats + 1
            let color = sportColor(total.modality)
            return repeats == 0 ? color : color.opacity(max(0.4, 1 - Double(repeats) * 0.3))
        }
    }

    // MARK: One sport over time

    private var sportProgress: some View {
        let points = paceChartPoints
        return StatementCard {
            HStack {
                KernEyebrow(text: String(localized: "Progress"), trailing: String(localized: "Per sport"))
            }
            sportPicker.padding(.top, 4)
            if points.count < 2 {
                Text("Not enough sessions of this sport with a distance to draw a trend. Pace needs both a distance and a duration.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 8)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                paceChart(points).padding(.top, 10)
                HStack(alignment: .top, spacing: 14) {
                    if let line = model.paceTrend { paceTrendFact(line) }
                    if let line = model.efficiencyTrend { efficiencyFact(line) }
                }
                .padding(.top, 12)
                Text(paceCaption).font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 10)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var sportPicker: some View {
        Menu {
            ForEach(model.sportChoices.prefix(30)) { choice in
                Button {
                    Task { await model.select(choice.sport) }
                } label: {
                    Text(String(localized: "\(sportName(choice.sport))  ·  \(choice.sessions)×"))
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(model.selectedSport.map { sportName($0) } ?? String(localized: "Pick a sport"))
                    .font(.kern(.title3, .semibold)).foregroundStyle(Statement.text)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Statement.dim)
            }
        }
        .buttonStyle(.plain)
    }

    private struct PacePoint: Identifiable {
        let date: Date
        let value: Double
        var id: Date { date }
    }

    private var paceChartPoints: [PacePoint] {
        model.sportHistory.compactMap { session in
            let value: Double? = model.selectedModality.readout == .speed ? session.speedKmh : session.paceSecPerKm
            return value.map { PacePoint(date: Date(timeIntervalSince1970: TimeInterval(session.startTs)), value: $0) }
        }
    }

    private func paceChart(_ points: [PacePoint]) -> some View {
        let values = points.map(\.value)
        let lo = values.min() ?? 0, hi = values.max() ?? 1
        let pad = max(1.0, (hi - lo) * 0.2)
        let domain = hi > lo ? (lo - pad)...(hi + pad) : (lo - 1)...(hi + 1)
        return Chart {
            ForEach(points) { point in
                AreaMark(x: .value("Date", point.date), yStart: .value("Floor", domain.lowerBound),
                         yEnd: .value("Value", point.value))
                    .foregroundStyle(LinearGradient(colors: [Statement.energy.opacity(0.28), Statement.energy.opacity(0)],
                                                    startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Date", point.date), y: .value("Value", point.value))
                    .foregroundStyle(LinearGradient(colors: KernSoft.effort, startPoint: .leading, endPoint: .trailing))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
                PointMark(x: .value("Date", point.date), y: .value("Value", point.value))
                    .foregroundStyle(Statement.energy).symbolSize(18)
            }
        }
        .chartYScale(domain: domain)
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine().foregroundStyle(Statement.rule)
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text(verbatim: paceAxisLabel(v)).font(.kern(.caption2)).foregroundStyle(Statement.dim)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisValueLabel(format: .dateTime.day().month(.abbreviated)).foregroundStyle(Statement.dim)
            }
        }
        .frame(height: 150)
        .accessibilityLabel(model.selectedModality.readout == .speed
                            ? String(localized: "Average speed per session") : String(localized: "Average pace per session"))
    }

    private func paceAxisLabel(_ value: Double) -> String {
        if model.selectedModality.readout == .speed {
            return UnitFormatter.speedFromKilometersPerHour(value, system: units) ?? "—"
        }
        return paceText(secPerKm: value, modality: model.selectedModality)
    }

    /// Swimming is read per hundred metres, as every pool clock reads it.
    private func paceText(secPerKm: Double, modality: CardioModality) -> String {
        guard modality.usesPerHundredMetres else { return UnitFormatter.paceFromSecPerKm(secPerKm, system: units) }
        let secPer100 = secPerKm / 10
        return String(format: "%d:%02d /100 m", Int(secPer100) / 60, Int(secPer100.rounded()) % 60)
    }

    private func paceTrendFact(_ line: StrengthTrendLine) -> some View {
        let speedReadout = model.selectedModality.readout == .speed
        let improving = speedReadout ? line.slopePerWeek > 0 : line.slopePerWeek < 0
        let text: String
        if line.directionIsUnclear {
            text = String(localized: "no clear direction")
        } else if speedReadout {
            text = String(format: "%@ %.2f km/h per week",
                          improving ? String(localized: "faster") : String(localized: "slower"), abs(line.slopePerWeek))
        } else {
            text = String(format: "%@ %.0f s/km per week",
                          improving ? String(localized: "faster") : String(localized: "slower"), abs(line.slopePerWeek))
        }
        return factColumn(speedReadout ? String(localized: "Speed trend") : String(localized: "Pace trend"), value: text,
                          tint: line.directionIsUnclear ? Statement.dim : (improving ? Statement.good : KernSoft.amber))
    }

    private func efficiencyFact(_ line: StrengthTrendLine) -> some View {
        let improving = line.slopePerWeek < 0
        let text = line.directionIsUnclear
            ? String(localized: "no clear direction")
            : String(format: "%@ %.0f beats/km per week",
                     improving ? String(localized: "down") : String(localized: "up"), abs(line.slopePerWeek))
        return factColumn(String(localized: "Heart cost"), value: text,
                          tint: line.directionIsUnclear ? Statement.dim : (improving ? Statement.good : Statement.body))
    }

    private func factColumn(_ label: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.kern(.caption)).foregroundStyle(Statement.dim)
            Text(value).font(.kern(.subheadline, .medium)).foregroundStyle(tint)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var paceCaption: String {
        var text = model.selectedModality.readout == .speed
            ? String(localized: "Each point is one session's average speed.")
            : String(localized: "Each point is one session's average pace.")
        text += " "
        text += String(localized: "Heart cost is the beats a kilometre costs you. It moves with heat, hills and sleep too, so read the direction over weeks rather than two sessions against each other.")
        return text
    }

    // MARK: Bests

    @ViewBuilder private var bests: some View {
        if !model.bests.isEmpty, let sport = model.selectedSport {
            StatementSectionLabel(text: String(localized: "Your bests"))
            StatementCard {
                KernEyebrow(text: sportName(sport), icon: "trophy.fill", tint: KernSoft.amber).padding(.bottom, 4)
                if let farthest = model.bests.farthest {
                    bestRow(String(localized: "Farthest"), UnitFormatter.distanceFromMeters(farthest.value, system: units), farthest.day)
                }
                if let longest = model.bests.longest {
                    StatementRule()
                    bestRow(String(localized: "Longest"), durationText(longest.value), longest.day)
                }
                ForEach(CardioDistanceBand.allCases, id: \.self) { band in
                    if let best = model.bests.fastestPaceByBand[band] {
                        StatementRule()
                        bestRow(bandTitle(band), UnitFormatter.paceFromSecPerKm(best.value, system: units), best.day)
                    }
                }
            }
        }
    }

    private func bestRow(_ title: String, _ value: String, _ day: String) -> some View {
        KernRow(label: title, detail: shortDay(day), value: value).accessibilityElement(children: .combine)
    }

    private func bandTitle(_ band: CardioDistanceBand) -> String {
        switch band {
        case .short: return String(localized: "Fastest short")
        case .medium: return String(localized: "Fastest medium")
        case .long: return String(localized: "Fastest long")
        case .veryLong: return String(localized: "Fastest very long")
        }
    }

    private func shortDay(_ day: String) -> String {
        guard let date = WeightSeries.date(forDay: day) else { return day }
        return date.formatted(Date.FormatStyle().day().month(.abbreviated).year(.twoDigits))
    }

    // MARK: Sessions

    @ViewBuilder private var sessions: some View {
        if !model.enduranceSessions.isEmpty {
            StatementSectionLabel(text: String(localized: "Endurance"))
            sessionCard(Array(model.enduranceSessions.prefix(8)))
        }
        if !model.conditioningSessions.isEmpty {
            StatementSectionLabel(text: String(localized: "Conditioning"))
            sessionCard(Array(model.conditioningSessions.prefix(8)))
        }
        if !model.otherSessions.isEmpty {
            StatementSectionLabel(text: String(localized: "Other"))
            sessionCard(Array(model.otherSessions.prefix(8)))
        }
    }

    private func sessionCard(_ list: [CardioSessionMetrics]) -> some View {
        StatementCard {
            ForEach(Array(list.enumerated()), id: \.element.startTs) { index, session in
                if index > 0 { StatementRule() }
                Button { openSession = historyItem(for: session) } label: { sessionRow(session) }
                    .buttonStyle(.kernPlain)
                    .accessibilityHint(Text("Opens the session"))
            }
        }
    }

    private func sessionRow(_ session: CardioSessionMetrics) -> some View {
        HStack(spacing: 12) {
            Image(systemName: KernCardioPage.symbol(for: session.modality))
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(sportColor(session.modality))
                .frame(width: 28, height: 28)
                .background(sportColor(session.modality).opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(sportName(session.sport)).font(.kern(.subheadline)).lineLimit(1)
                Text(sessionRowLine(session)).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            Spacer(minLength: 8)
            if let hr = session.avgHr {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("\(hr)").font(.kern(.subheadline, .semibold)).monospacedDigit()
                    Text("bpm").font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
            }
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Statement.faint)
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func sessionRowLine(_ session: CardioSessionMetrics) -> String {
        let day = Date(timeIntervalSince1970: TimeInterval(session.startTs))
            .formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        var parts: [String] = [durationText(session.durationS ?? 0)]
        if let distance = session.distanceM, distance > 0 {
            parts.append(UnitFormatter.distanceFromMeters(distance, system: units))
        }
        switch session.modality.readout {
        case .pace:
            if let pace = session.paceSecPerKm { parts.append(paceText(secPerKm: pace, modality: session.modality)) }
        case .speed:
            if let speed = session.speedKmh, let text = UnitFormatter.speedFromKilometersPerHour(speed, system: units) {
                parts.append(text)
            }
        case .none: break
        }
        return day + " · " + parts.filter { $0 != "–" }.joined(separator: " · ")
    }

    /// The stored row behind a session, opened on Kern's own workout page.
    private func historyItem(for session: CardioSessionMetrics) -> KernHistoryItem {
        let row = WorkoutRow(startTs: session.startTs, endTs: session.endTs, sport: session.sport,
                             source: session.source, durationS: session.durationS,
                             energyKcal: session.energyKcal, avgHr: session.avgHr, maxHr: session.maxHr,
                             strain: session.strain, distanceM: session.distanceM, zonesJSON: nil,
                             notes: nil, steps: session.steps)
        return KernHistoryItem(row: row, recording: nil, session: nil, templates: [:], rowless: false)
    }

    // MARK: History and explainers

    private var historyLink: some View {
        KernMoreList {
            KernPageLink("cardio-training-history") { TrainingHistoryView(focus: .cardio) } label: {
                KernMoreRow(icon: "calendar.badge.clock", color: tint, title: String(localized: "Training history"),
                            detail: String(localized: "See how heart-rate load and estimated fitness changed over time"))
            }
        }
        .buttonStyle(.kernPlain)
    }

    private var explainers: some View {
        var items: [KernCardioExplainer] = [
            KernCardioExplainer(id: "load", icon: "function", title: String(localized: "Cardio load"),
                                subtitle: String(localized: "How time and heart-rate intensity become one total"),
                                text: String(localized: "Cardio load compares the last seven days with your own recent cardio. +18% means the current week was about one fifth higher than usual; it is a comparison, not a score.\n\nBehind the comparison each session counts for how long it lasted and how hard your heart worked in it, so an easy hour counts for less than an hour near your limit.\n\nRest days count as zero. Higher or lower is not automatically good or bad, so read load beside Charge and your own session ratings. A comparison appears once enough history is available."),
                                drawsBand: true),
            KernCardioExplainer(id: "pace", icon: "speedometer", title: String(localized: "Pace and heart cost"),
                                subtitle: String(localized: "What the two lines can and cannot say"),
                                text: String(localized: "A point is one session's average: its moving time over its distance. Only sessions that recorded both appear, and an average says nothing about how the session was paced inside, since Kern stores one distance and one duration rather than splits.\n\nHeart cost is the beats a kilometre costs you: average heart rate times minutes, divided by kilometres. It falls when the same distance costs your heart less. Heat, hills, wind and sleep move it too, so it is read over weeks.")),
            KernCardioExplainer(id: "bests", icon: "trophy", title: String(localized: "Your bests"),
                                subtitle: String(localized: "How sessions are compared fairly"),
                                text: String(localized: "Bests include your farthest session, longest session and fastest average pace for similar session lengths.\n\nA short run and a half marathon are kept in separate distance groups because their paces are not directly comparable. These are whole-session averages, not kilometre splits.")),
        ]
        if let split = model.zoneSplit, split.total > 0 {
            items.append(KernCardioExplainer(id: "zones", icon: "waveform.path.ecg", title: String(localized: "Intensity"),
                                             subtitle: String(localized: "Where the zone split comes from"),
                                             text: zoneProvenanceText(split)))
        }
        return Group {
            StatementSectionLabel(text: String(localized: "How it works"))
            KernMoreList {
                ForEach(items) { item in
                    Button { explainer = item } label: {
                        KernMoreRow(icon: item.icon, color: Statement.dim, title: item.title, detail: item.subtitle)
                    }
                }
            }
            .buttonStyle(.kernPlain)
        }
    }

    // MARK: Coach

    private var coachContext: CoachCardContext? {
        guard model.loaded, !model.sessions.isEmpty else { return nil }
        var parts: [String] = []
        parts.append("This week: \(model.week.sessionCount) cardio sessions, \(Int(model.week.minutes.rounded())) minutes")
        if model.week.distanceM > 0 { parts.append(String(format: "%.1f km", model.week.distanceM / 1000)) }
        if let load = model.lane?.trend {
            parts.append(String(format: "cardio load %+.0f%% vs own 28-day level", load.percentChange))
        }
        if let sport = model.selectedSport, let line = model.paceTrend {
            parts.append(String(format: "%@ pace trend %+.0f s/km per week%@", sport, line.slopePerWeek,
                                line.directionIsUnclear ? " (direction unclear)" : ""))
        }
        return CoachCardContext(
            title: String(localized: "Cardio"),
            summary: parts.joined(separator: " · "),
            suggestions: [
                String(localized: "Is my endurance volume sensible right now?"),
                String(localized: "Am I getting faster, or just training more?"),
                String(localized: "How should I split easy and hard sessions?"),
            ],
            requiredPurposes: [.workouts])
    }

    // MARK: Wording

    private func durationText(_ seconds: Double) -> String {
        guard seconds > 0 else { return "–" }
        let total = Int(seconds.rounded())
        let hours = total / 3600, minutes = (total % 3600) / 60
        if hours > 0 { return String(localized: "\(hours)h \(minutes)m") }
        return String(localized: "\(minutes)m")
    }

    private func sportName(_ sport: String) -> String {
        WorkoutSource.localizedDisplaySport(sport)
    }
}

// MARK: - Parts

/// The eight-week load against the wearer's own usual (the dashed line at 1).
private struct KernCardioRatioTrend: View {
    let ratios: [Double]
    let color: Color

    private var domain: ClosedRange<Double> {
        let low = min(ratios.min() ?? 1, 1), high = max(ratios.max() ?? 1, 1)
        let padding = max((high - low) * 0.2, 0.08)
        return max(0, low - padding)...(high + padding)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Last 8 weeks").font(.kern(.caption)).foregroundStyle(Statement.dim)
                Spacer(minLength: 8)
                Label("Your usual", systemImage: "line.diagonal").font(.kern(.caption)).foregroundStyle(Statement.dim)
            }
            Chart {
                RuleMark(y: .value("Your usual", 1))
                    .foregroundStyle(Statement.dim.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                ForEach(Array(ratios.enumerated()), id: \.offset) { index, ratio in
                    AreaMark(x: .value("Reading", index), yStart: .value("Floor", domain.lowerBound), yEnd: .value("Load", ratio))
                        .foregroundStyle(LinearGradient(colors: [color.opacity(0.26), .clear], startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Reading", index), y: .value("Load", ratio))
                        .foregroundStyle(color)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.monotone)
                }
                if let latest = ratios.last {
                    PointMark(x: .value("Reading", ratios.count - 1), y: .value("Load", latest))
                        .foregroundStyle(color).symbolSize(42)
                }
            }
            .chartXScale(domain: 0...max(ratios.count - 1, 1))
            .chartYScale(domain: domain)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartLegend(.hidden)
            .frame(height: 56)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Load over the last eight weeks"))
    }
}

/// A value on a bar with the usual range shaded behind it.
private struct KernCardioRangeBar: View {
    let value: Double
    let typical: ClosedRange<Double>
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Statement.raised)
                Rectangle().fill(color.opacity(0.22))
                    .frame(width: max(2, width * CGFloat(typical.upperBound - typical.lowerBound)))
                    .offset(x: width * CGFloat(typical.lowerBound))
                Capsule().fill(color).frame(width: max(8, width * CGFloat(min(1, value))))
            }
            .clipShape(Capsule())
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

/// One "How it works" entry.
struct KernCardioExplainer: Identifiable {
    let id: String
    let icon: String
    let title: String
    let subtitle: String
    let text: String
    var drawsBand = false
}

private struct KernCardioExplainerSheet: View {
    let item: KernCardioExplainer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(item.title).font(.kern(size: 24, .medium)).tracking(-0.4).accessibilityAddTraits(.isHeader)
                    Text(item.subtitle).font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    if item.drawsBand { band }
                    Text(item.text).font(.kern(.body)).foregroundStyle(Statement.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(KernGround(strength: 0.6).ignoresSafeArea())
            .foregroundStyle(Statement.text)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.font(.kern(.body, .semibold)).tint(Statement.accent)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Statement.ground)
        .environment(\.colorScheme, .dark)
    }

    /// Eight weeks of bars, the last one this week's, against the shaded usual.
    private var band: some View {
        let weeks: [CGFloat] = [0.44, 0.52, 0.48, 0.6, 0.5, 0.56, 0.54, 0.74]
        let usual: ClosedRange<CGFloat> = 0.42...0.64
        return GeometryReader { geo in
            let h = geo.size.height
            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    Color.clear.frame(height: h * (1 - usual.upperBound))
                    Rectangle().fill(Statement.heart.opacity(0.16))
                        .overlay(alignment: .topLeading) {
                            Text("Your usual").font(.kern(.caption, .semibold)).padding(.horizontal, 6).padding(.top, 2)
                        }
                        .frame(height: h * (usual.upperBound - usual.lowerBound))
                    Color.clear.frame(height: h * usual.lowerBound)
                }
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(weeks.indices, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(i == weeks.count - 1 ? Statement.heart : Statement.heart.opacity(0.42))
                            .frame(height: h * weeks[i])
                    }
                }
            }
        }
        .frame(height: 120)
        .padding(14)
        .kernPane(cornerRadius: KernRadius.medium)
        .accessibilityHidden(true)
    }
}
