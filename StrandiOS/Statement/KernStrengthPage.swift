import SwiftUI
import Charts
import WhoopStore
import StrandAnalytics
import StrandDesign
import StrandTraining
import StrandCore

// LOCAL PATCH 212 (not upstream): the Strength analysis in Kern's own parts. The Workouts page's History tab
// opened the original `StrengthView`, a page of the old app's cards in the old look. This page reads the same
// `StrengthModel` and shows the same figures, section for section: the week and its range, the strength load
// against the usual, the week's figures with bodyweight and Charge, the muscle analytics and the working sets
// per muscle with the wearer's own band, the load over time, the training history, the balance of push and
// pull, the range's overview with records, an exercise's progress with its bests, the year's consistency, the
// recent sessions (with Apple Health strength sessions waiting for details), the coach's two ways on, and the
// explanations. The muscle body drawing (`MuscleAnalyticsSurface`) is the original's, inside a Kern card; no
// figure is computed here that `StrengthView` did not compute the same way.

struct KernStrengthPage: View {
    @EnvironmentObject private var repo: Repository
    @AppStorage(TrainingPreferences.weightUnitKey) private var weightUnitRaw = TrainingWeightUnit.kilograms.rawValue
    @StateObject private var model = StrengthModel()

    @State private var info: KernStrengthInfo?
    @State private var showingAllSessions = false
    @State private var showingMuscles = false
    @State private var openSession: KernStrengthSessionTarget?
    @State private var genericSession: StrengthModel.GenericStrengthSession?
    @State private var mappingExercise: KernStrengthSessionTarget?
    @State private var span: LoadHistorySpan = .fourWeeks

    private var unit: TrainingWeightUnit { TrainingWeightUnit(rawValue: weightUnitRaw) ?? .kilograms }
    private var week: StrengthSession.WeekSummary { model.week }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Strength",
                            subtitle: "See how much you lifted, which muscles did the work and whether your key exercises are improving.") {
                if let context = coachContext { KernStrengthCoachButton(context: context) }
            }
            syncStatus
            if !model.loaded {
                HealthSkeleton()
            } else if model.workouts.isEmpty && model.genericSessions.isEmpty {
                emptyState
            } else {
                weekControl
                loadHero
                weekFigures
                muscleAnalytics
                unmappedCard
                workingSets
                loadChart
                historyLink
                balanceCard
                rangeOverview
                exerciseProgress
                consistency
                recentSessions
                actionRow
                explainers
            }
        }
        .kernPage("Strength")
        .sheet(item: $info) { topic in KernStrengthInfoSheet(topic: topic) }
        .sheet(isPresented: $showingAllSessions) {
            KernStrengthAllSessions(model: model, unit: unit).environmentObject(repo)
        }
        .sheet(item: $mappingExercise) { target in
            KernStrengthMappingSheet(exercise: target.id) { await model.load(repo: repo) }.environmentObject(repo)
        }
        .sheet(item: $openSession) { target in
            if let breakdown = model.breakdown(for: target.id) {
                StrengthSessionDetailView(breakdown: breakdown,
                                          matchedRow: model.matchedRow(for: breakdown.summary),
                                          source: model.source(for: target.id))
                    .environmentObject(repo)
            }
        }
        .sheet(item: $genericSession) { entry in
            GenericStrengthDetailsSheet(session: entry.session, existing: entry.manual, templates: model.templates) {
                await model.refreshAfterManualDetails(repo: repo)
            }
            .environmentObject(repo)
        }
        .sheet(isPresented: $showingMuscles) {
            NavigationStack {
                MuscleAnalyticsView(history: model.resolvedHistory)
                    .background(KernGround(strength: 0.6).ignoresSafeArea())
            }
            .tint(Statement.accent)
            .environment(\.colorScheme, .dark)
            .environmentObject(repo)
        }
        .task(id: "\(repo.refreshSeq)|\(repo.workoutsRevision)") { await model.load(repo: repo) }
        .onChange(of: model.range) { _, _ in Task { await model.load(repo: repo) } }
    }

    // MARK: - Sync and empty

    @ViewBuilder private var syncStatus: some View {
        if HevyCredentials.isConnected {
            let failed = HevySyncState.load().lastError != nil
            KernPageLink("strength-sources") { KernDataSourcesView() } label: {
                HStack(spacing: 6) {
                    Circle().fill(failed ? KernSoft.amber : Statement.good).frame(width: 7, height: 7)
                    Text(failed ? String(localized: "Hevy sync needs attention") : String(localized: "Hevy sync active"))
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Statement.faint)
                }
                .padding(.horizontal, 4)
            }
            .buttonStyle(.kernPlain)
        }
    }

    private var emptyState: some View {
        StatementCard {
            if HevyCredentials.isConnected {
                Text("No strength sessions in the last \(model.range.days) days.").font(.kern(.body))
                Text("Hevy is connected. Sessions appear here after the next sync.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 2)
            } else {
                Text("Add a strength workout to see your training here.").font(.kern(.body))
                Text("Connect Hevy or import a supported file. Kern then shows sets, weights, effort and muscle load together.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - The week

    private var rangeIndex: Binding<Int> {
        Binding(get: { StrengthModel.HistoryRange.allCases.firstIndex(of: model.range) ?? 0 },
                set: { model.range = StrengthModel.HistoryRange.allCases[$0] })
    }

    private var weekControl: some View {
        VStack(spacing: 10) {
            KernSegment(labels: StrengthModel.HistoryRange.allCases.map(\.label), selection: rangeIndex, fill: true)
            HStack {
                stepButton("chevron.left", label: "Previous week", enabled: model.weekOffset > model.minWeekOffset) { step(-1) }
                Spacer()
                VStack(spacing: 1) {
                    Text("Training").font(.kern(.caption)).foregroundStyle(Statement.dim)
                    Text(weekRangeText).font(.kern(.subheadline, .semibold)).monospacedDigit()
                }
                Spacer()
                stepButton("chevron.right", label: "Next week", enabled: model.weekOffset < 0) { step(1) }
            }
            .padding(.horizontal, 4)
        }
    }

    private func stepButton(_ icon: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                .frame(width: 40, height: 34)
                .background(Statement.raised, in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
                .foregroundStyle(enabled ? Statement.text : Statement.faint)
        }
        .buttonStyle(.kernPlain)
        .disabled(!enabled)
        .accessibilityLabel(Text(LocalizedStringKey(label)))
    }

    private func step(_ delta: Int) { Task { await model.stepWeek(delta, repo: repo) } }

    private var loadHero: some View {
        let lane = model.lane
        let state = LoadPillState.of(lane)
        let trend = model.laneRatios.compactMap(\.strength)
        return StatementCard(lifted: true) {
            HStack(spacing: 8) {
                KernEyebrow(text: String(localized: "Strength load"), icon: "dumbbell.fill", tint: Statement.energy)
                    .fixedSize()
                Spacer(minLength: 6)
                Button { info = .strengthLoad } label: { KernStrengthPill(state: state) }
                    .buttonStyle(.kernPlain)
            }
            if let lane {
                let weighted = lane.sevenDayTotal.formatted(.number.precision(.fractionLength(1)))
                Text(String(localized: "\(lane.sevenDayWorkingSets) working sets"))
                    .font(.kern(size: 34, .semibold)).tracking(-0.5).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6).padding(.top, 10)
                Text(String(localized: "\(weighted) weighted sets"))
                    .font(.kern(.subheadline, .medium)).monospacedDigit().foregroundStyle(Statement.body)
            }
            HStack(alignment: .bottom, spacing: 14) {
                if let percent = lane?.trend?.percentChange {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: LoadFormat.signedPercent(percent))
                            .font(.kern(size: 22, .semibold)).monospacedDigit()
                        Text("vs. your usual").font(.kern(.caption)).foregroundStyle(Statement.dim)
                    }
                }
                if trend.count >= 2 {
                    KernSpark(values: trend, color: Statement.energy).frame(height: 44).frame(maxWidth: .infinity)
                }
            }
            .padding(.top, 10)
            if let lane, lane.possibleCount > 0 {
                Text(String(localized: "\(lane.measuredCount) of \(lane.possibleCount) working sets rated"))
                    .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 8)
                if Double(lane.measuredCount) / Double(lane.possibleCount) < TrainingLoad.trustedRatedShare {
                    Label {
                        Text(String(localized: "Only \(lane.measuredCount) of \(lane.possibleCount) sets carry an RPE, so most of this rests on the default weighting"))
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(KernSoft.amber)
                    }
                    .font(.kern(.caption)).foregroundStyle(Statement.body).padding(.top, 4)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var weekFigures: some View {
        VStack(alignment: .leading, spacing: 12) {
            StatementTileGrid {
                KernTile(label: String(localized: "Sessions"), icon: "dumbbell.fill", tint: Statement.energy,
                         value: "\(week.sessionCount)")
                KernTile(label: String(localized: "Working sets"), icon: "square.3.layers.3d", tint: Statement.energy,
                         value: "\(week.workingSetCount)")
                KernTile(label: String(localized: "Volume"), icon: "scalemass.fill", tint: Statement.energy,
                         value: weight(week.volumeLoadKg))
                KernTile(label: String(localized: "Strain"), icon: "heart.fill", tint: Statement.heart,
                         value: model.weekEffort.map { String(format: "%.0f", $0) } ?? "—",
                         note: String(localized: "this week"))
                if model.weekBodyweightKg > 0 || model.weekUnpricedBodyweightSets > 0 {
                    Button { info = .bodyweight } label: {
                        KernTile(label: String(localized: "Bodyweight"), icon: "figure.strengthtraining.functional",
                                 tint: Statement.energy,
                                 value: model.weekBodyweightKg > 0 ? weight(model.weekBodyweightKg) : "—",
                                 note: model.weekUnpricedBodyweightSets > 0
                                    ? String(localized: "\(model.weekUnpricedBodyweightSets) sets unpriced")
                                    : String(localized: "\(model.weekBodyweightSets) sets"), info: true)
                    }
                    .buttonStyle(.kernPlain)
                }
                Button { info = .charge } label: {
                    KernTile(label: String(localized: "Charge"), icon: "battery.100percent", tint: Statement.good,
                             value: model.weekCharge.map { "\(Int($0.rounded()))" } ?? "—",
                             note: String(localized: "average"), info: true)
                }
                .buttonStyle(.kernPlain)
            }
            if let progress = weekProgressText {
                Label(progress, systemImage: "hourglass").font(.kern(.caption)).foregroundStyle(Statement.dim)
                    .padding(.horizontal, 4).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Muscles

    private var muscleAnalytics: some View {
        VStack(alignment: .leading, spacing: 14) {
            StatementSectionLabel(text: String(localized: "Muscle analytics"))
            StatementCard {
                KernEyebrow(text: String(localized: "All strength sources"), icon: "figure.strengthtraining.traditional",
                            tint: Statement.energy)
                    .padding(.bottom, 10)
                MuscleAnalyticsSurface(history: model.resolvedHistory, compact: true)
                Button { showingMuscles = true } label: {
                    Label("Explore muscles", systemImage: "figure.strengthtraining.traditional")
                }
                .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.energy, compact: true))
                .padding(.top, 12)
            }
        }
    }

    @ViewBuilder private var unmappedCard: some View {
        if !model.unmappedExercises.isEmpty {
            StatementCard {
                KernEyebrow(text: String(localized: "Assign imported exercises"), icon: "questionmark.circle", tint: KernSoft.amber)
                Text("Choose muscles once for exercises the file could not match to the Hevy catalogue.")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 4).padding(.bottom, 4)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(Array(model.unmappedExercises.enumerated()), id: \.element) { index, exercise in
                    if index > 0 { StatementRule() }
                    Button { mappingExercise = KernStrengthSessionTarget(id: exercise) } label: {
                        KernRow(label: exercise) {
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Statement.faint)
                        }
                    }
                    .buttonStyle(.kernPlain)
                }
            }
        }
    }

    private var workingSets: some View {
        VStack(alignment: .leading, spacing: 14) {
            StatementSectionLabel(text: String(localized: "Working sets"))
            StatementCard {
                Button { info = .muscleBands } label: {
                    HStack(spacing: 6) {
                        KernEyebrow(text: weekRangeText, trailing: String(localized: "Counted / your usual"))
                        Image(systemName: "info.circle").font(.system(size: 10, weight: .semibold)).foregroundStyle(Statement.dim)
                    }
                }
                .buttonStyle(.kernPlain)
                .padding(.bottom, 6)
                let rows = muscleRows
                if rows.isEmpty {
                    Text("No sessions in this week.").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                } else {
                    ForEach(rows, id: \.group) { row in muscleRow(row) }
                    VStack(alignment: .leading, spacing: 6) {
                        if week.unattributedSetCount > 0 {
                            note("\(week.unattributedSetCount) sets couldn't be matched to a muscle group. Their exercise isn't in the synced catalogue yet.")
                        }
                        if weekProgressText != nil {
                            note("This week is still running, and the band beside each muscle is made of your COMPLETE weeks, so a bar sitting below it today is not yet a shortfall.")
                        }
                        volumeRangeLine
                        note("Counted sets: each one counts once, on its exercise's primary muscle. The map above is a different figure: an estimate that also weighs how heavy the set was for you and credits indirect work, so its totals are larger than the sets you did.")
                    }
                    .padding(.top, 8)
                }
            }
        }
    }

    private func muscleRow(_ row: KernStrengthMuscleRow) -> some View {
        HStack(spacing: 10) {
            Text(row.group.label).font(.kern(.subheadline)).lineLimit(1).minimumScaleFactor(0.8)
                .frame(width: 96, alignment: .leading)
            KernStrengthBandBar(fraction: row.fraction, band: row.band, color: Statement.energy)
            Text("\(row.sets)").font(.kern(.subheadline, .semibold)).monospacedDigit()
                .frame(width: 26, alignment: .trailing)
            Text(row.usualText ?? "").font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1)
                .frame(width: 62, alignment: .leading)
            Image(systemName: row.loadBand?.symbol ?? "minus").font(.system(size: 11, weight: .bold))
                .foregroundStyle(row.loadBand.map(KernStrengthPill.color) ?? Statement.faint)
                .frame(width: 16)
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityText)
    }

    @ViewBuilder private var volumeRangeLine: some View {
        let summary = StrengthVolume.summary(setsByMuscle: week.setsByMuscle)
        if summary.trained > 0 {
            StatementRule().padding(.vertical, 2)
            if weekProgressText != nil {
                note("Weekly sets are judged against the researched range once the week is complete.")
            } else {
                Text(volumeRangeText(summary)).font(.kern(.caption)).foregroundStyle(Statement.body)
                    .fixedSize(horizontal: false, vertical: true)
                note("The 10–20 set range comes from hypertrophy research on challenging sets. Kern counts logged working sets and cannot confirm proximity to failure when RPE is missing, so this is rough context, not a target, safety limit, or range for strength or power work.")
            }
        }
    }

    private func volumeRangeText(_ summary: (below: Int, inside: Int, above: Int, trained: Int)) -> String {
        if summary.inside == summary.trained {
            return String(localized: "All \(summary.trained) muscles you trained this week sit inside 10–20 sets.")
        }
        var parts: [String] = []
        if summary.inside > 0 { parts.append(String(localized: "\(summary.inside) inside 10–20")) }
        if summary.below > 0 { parts.append(String(localized: "\(summary.below) below")) }
        if summary.above > 0 { parts.append(String(localized: "\(summary.above) above")) }
        let list = parts.joined(separator: ", ")
        return String(localized: "Of the \(summary.trained) muscles you trained this week: \(list).")
    }

    private var muscleRows: [KernStrengthMuscleRow] {
        let current = week.setsByMuscle
        let bands = model.typicalBands
        let groups = Set(current.keys).union(bands.keys)
        guard !groups.isEmpty else { return [] }
        let scale = max(Double(current.values.max() ?? 0), bands.values.map(\.upperBound).max() ?? 0, 1)
        return groups
            .map { group -> KernStrengthMuscleRow in
                let sets = current[group] ?? 0
                let band = bands[group]
                return KernStrengthMuscleRow(group: group, sets: sets,
                                             band: band.map { ($0.lowerBound / scale)...($0.upperBound / scale) },
                                             fraction: Double(sets) / scale,
                                             usualText: band.map(KernStrengthMuscleRow.usualText),
                                             loadBand: model.groupBands[group])
            }
            .sorted { $0.sets == $1.sets ? $0.group.rawValue < $1.group.rawValue : $0.sets > $1.sets }
    }

    // MARK: - Load over time

    private var loadChart: some View {
        let bars = LoadHistoryBuckets.bars(byDay: model.laneByDay, unknownDays: [], span: span,
                                           readingDay: model.laneReadingDay)
        let usual = span == .week ? nil
            : model.lane?.relative.personalRange.map { $0.usualLowerBound...$0.usualUpperBound }
        let spans = LoadHistorySpan.allCases
        return StatementCard {
            HStack {
                KernEyebrow(text: String(localized: "Strength load"), icon: "chart.bar.fill", tint: Statement.energy).fixedSize()
                Spacer(minLength: 8)
                KernSegment(labels: spans.map(\.label),
                            selection: Binding(get: { spans.firstIndex(of: span) ?? 1 }, set: { span = spans[$0] }))
            }
            .padding(.bottom, 10)
            Chart {
                if let usual {
                    RectangleMark(yStart: .value("Usual low", usual.lowerBound), yEnd: .value("Usual high", usual.upperBound))
                        .foregroundStyle(Statement.energy.opacity(0.14))
                }
                ForEach(bars) { bar in
                    if let value = bar.value {
                        BarMark(x: .value("Period", bar.start), y: .value("weighted sets", value), width: .ratio(0.62))
                            .foregroundStyle(bar.isSelected
                                             ? AnyShapeStyle(LinearGradient(colors: KernSoft.effort, startPoint: .bottom, endPoint: .top))
                                             : AnyShapeStyle(Statement.energy.opacity(0.45)))
                            .cornerRadius(4)
                    }
                }
            }
            .chartXScale(domain: bars.map(\.start))
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisGridLine().foregroundStyle(Statement.rule)
                    AxisValueLabel().font(.kern(.caption2)).foregroundStyle(Statement.dim)
                }
            }
            .chartXAxis {
                AxisMarks { value in
                    AxisValueLabel {
                        if let start = value.as(String.self) {
                            Text(verbatim: axisLabel(start)).font(.kern(.caption2)).foregroundStyle(Statement.dim)
                        }
                    }
                }
            }
            .frame(height: 160)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: bars.compactMap { bar in
                bar.value.map { "\(axisLabel(bar.start)): \(Int($0.rounded())) weighted sets" }
            }.joined(separator: ", ")))
            HStack(spacing: 14) {
                legend(Statement.energy, String(localized: "Strength load"))
                if usual != nil { legend(Statement.energy.opacity(0.3), String(localized: "Your usual week")) }
            }
            .padding(.top, 10)
            if span != .week, model.lane?.relative.personalRange == nil {
                note("Your usual range appears after eight complete weeks.").padding(.top, 6)
            }
        }
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1)
        }
    }

    private func axisLabel(_ start: String) -> String {
        guard let date = WeightSeries.date(forDay: start) else { return start }
        if span == .week { return date.formatted(.dateTime.weekday(.abbreviated)) }
        return date.formatted(.dateTime.day().month(.defaultDigits))
    }

    private var historyLink: some View {
        KernMoreList {
            TrainingHistoryLink(focus: .strength) {
                KernMoreRow(icon: "calendar.badge.clock", color: Statement.energy, title: String(localized: "Training history"),
                            detail: String(localized: "See how your lifting load and key exercises changed over time"))
            }
        }
    }

    // MARK: - Balance

    @ViewBuilder private var balanceCard: some View {
        let readings = model.balance.filter { $0.total > 0 }
        if !readings.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                StatementSectionLabel(text: String(localized: "Balance"))
                StatementCard {
                    Button { info = .balance } label: {
                        HStack(spacing: 6) {
                            KernEyebrow(text: String(localized: "Counted sets"), icon: "scale.3d", tint: Statement.energy)
                            Image(systemName: "info.circle").font(.system(size: 10, weight: .semibold)).foregroundStyle(Statement.dim)
                        }
                    }
                    .buttonStyle(.kernPlain)
                    .padding(.bottom, 8)
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(readings, id: \.axis) { reading in balanceRow(reading) }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        if let offAxis = offAxisText {
                            Text(offAxis).font(.kern(.caption)).foregroundStyle(Statement.body)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        note("Sides are added up from each set's primary muscle. There is no list of \"push exercises\": a set lands where its exercise's primary muscle sits. The hatched part is YOUR usual ratio over the last eight weeks; Kern ships no target ratio, because there is no measured one to ship.")
                    }
                    .padding(.top, 12)
                }
            }
        }
    }

    private var offAxisText: String? {
        let off = StrengthBalance.setsOffAxis(setsByMuscle: model.week.setsByMuscle)
        guard off.sets > 0 else { return nil }
        let names = off.groups.map { StrengthView.groupLabel($0) }.joined(separator: ", ")
        return String(localized: "\(off.sets) sets are on none of these axes (\(names)): a deadlift filed under lower back sits outside push and pull, and is not counted as either.")
    }

    private func balanceRow(_ reading: StrengthBalance.Reading) -> some View {
        let labels = reading.axis.sideLabels
        let band = model.typicalRatios[reading.axis]
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: StrengthView.sideLabel(labels.a)).font(.kern(.subheadline))
                Text("\(reading.setsA)").font(.kern(.subheadline, .semibold)).monospacedDigit().foregroundStyle(Statement.energy)
                Spacer(minLength: 8)
                Text("\(reading.setsB)").font(.kern(.subheadline, .semibold)).monospacedDigit().foregroundStyle(Statement.vitals)
                Text(verbatim: StrengthView.sideLabel(labels.b)).font(.kern(.subheadline))
            }
            KernStrengthBalanceBar(shareA: reading.shareA ?? 0.5, typicalShareA: band.flatMap(Self.typicalShare))
            HStack(spacing: 6) {
                Text(ratioText(reading)).font(.kern(.caption)).monospacedDigit().foregroundStyle(Statement.body)
                if let band {
                    Text(abs(band.upperBound - band.lowerBound) < 0.005
                         ? String(format: String(localized: "· your usual %.2f"), band.lowerBound)
                         : String(format: String(localized: "· your usual %.2f–%.2f"), band.lowerBound, band.upperBound))
                        .font(.kern(.caption)).monospacedDigit().foregroundStyle(Statement.dim)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// The usual ratio as the share of the axis side A holds, as `StrengthView` draws it.
    private static func typicalShare(_ band: ClosedRange<Double>) -> ClosedRange<Double>? {
        let lo = band.lowerBound / (1 + band.lowerBound)
        let hi = band.upperBound / (1 + band.upperBound)
        guard hi > lo else { return (max(0, lo - 0.01))...(min(1, hi + 0.01)) }
        return lo...hi
    }

    private func ratioText(_ reading: StrengthBalance.Reading) -> String {
        let labels = reading.axis.sideLabels
        guard let ratio = reading.ratio else {
            let missing = reading.setsA == 0 ? StrengthView.sideLabel(labels.a) : StrengthView.sideLabel(labels.b)
            return String(localized: "no \(missing.lowercased()) sets this week")
        }
        return String(format: "%.2f : 1", ratio)
    }

    // MARK: - The range

    private var rangeOverview: some View {
        let value = model.overview
        return VStack(alignment: .leading, spacing: 14) {
            StatementSectionLabel(text: String(localized: "Your strength history"))
            StatementCard {
                KernEyebrow(text: model.range.label, icon: "clock.arrow.circlepath", tint: Statement.energy).padding(.bottom, 10)
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 14) {
                    GridRow {
                        fact(String(localized: "Sessions"), value.sessionCount.formatted())
                        fact(String(localized: "Per week"), value.sessionsPerWeek.formatted(.number.precision(.fractionLength(1))))
                        fact(String(localized: "Working sets"), value.workingSetCount.formatted())
                    }
                    GridRow {
                        fact(String(localized: "Duration"), durationText(value.durationSeconds))
                        fact(String(localized: "Volume"), weight(value.volumeLoadKg))
                        fact(String(localized: "RPE coverage"), value.workingSetCount == 0 ? "—"
                             : value.rpeCoverage.formatted(.percent.precision(.fractionLength(0))))
                    }
                    GridRow {
                        fact(String(localized: "Average RPE"),
                             value.averageRPE.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "—")
                        fact(String(localized: "Active weeks"), value.observedWeekCount == 0 ? "—"
                             : "\(value.activeWeekCount.formatted()) / \(value.observedWeekCount.formatted())")
                        fact(String(localized: "Longest streak"), value.longestActiveWeekStreak == 0 ? "—"
                             : Duration.seconds(value.longestActiveWeekStreak * 604_800)
                                .formatted(.units(allowed: [.weeks], width: .abbreviated)))
                    }
                }
                StatementRule().padding(.vertical, 12)
                if !value.personalRecords.isEmpty {
                    KernEyebrow(text: String(localized: "Recent personal records"), icon: "trophy.fill", tint: KernSoft.amber)
                    ForEach(Array(value.personalRecords.prefix(4).enumerated()), id: \.element.id) { index, record in
                        if index > 0 { StatementRule() }
                        KernRow(label: record.exerciseTitle,
                                detail: Date(timeIntervalSince1970: TimeInterval(record.timestamp)).formatted(date: .abbreviated, time: .omitted),
                                stacked: true,
                                value: "\(TrainingPreferences.formattedWeight(record.estimatedOneRepMaxKg, unit: unit)) e1RM")
                    }
                } else {
                    note("Personal records appear after comparable weight-and-repetition sets are logged.")
                }
                if value.durationCoverage < 1, value.sessionCount > 0 {
                    note("Duration is available for \(value.durationSessionCount) of \(value.sessionCount) sessions.").padding(.top, 6)
                }
                if value.averageRPE != nil, value.rpeCoverage < 1 {
                    note("Average RPE uses only the \(value.ratedSetCount) of \(value.workingSetCount) working sets that carry a rating.").padding(.top, 6)
                }
            }
        }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.kern(size: 19, .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: - An exercise

    private var exerciseProgress: some View {
        let points = chartPoints
        return VStack(alignment: .leading, spacing: 14) {
            StatementSectionLabel(text: String(localized: "Exercise progress"))
            StatementCard {
                exercisePicker.padding(.bottom, 10)
                if points.count < 2 {
                    Text(model.trend.isEmpty
                         ? String(localized: "Not enough sessions of this exercise yet to show a trend.")
                         : String(localized: "This movement carries no number to plot: it has no one-rep-max estimate, and no weight to compute a volume load from. Sets and reps for it are in the sessions below."))
                        .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    trendChart(points)
                    VStack(spacing: 0) {
                        if let line = model.trendLine {
                            KernRow(label: model.trendIsVolume ? String(localized: "Volume trend") : String(localized: "Strength trend")) {
                                Text(trendChipText(line)).font(.kern(.subheadline, .semibold)).monospacedDigit()
                                    .foregroundStyle(line.directionIsUnclear ? Statement.dim
                                                     : line.slopePerWeek >= 0 ? Statement.good : Statement.energy)
                            }
                            StatementRule()
                        }
                        if let best = model.trend.compactMap(\.heaviestSetKg).max() {
                            KernRow(label: String(localized: "Best set"), value: bestSetText(best))
                            StatementRule()
                        }
                        KernRow(label: String(localized: "RPE"), value: rpeTrendText)
                    }
                    .padding(.top, 8)
                    note(chartCaption).padding(.top, 4)
                    recordsStrip
                }
            }
        }
    }

    private var exercisePicker: some View {
        Menu {
            ForEach(model.exerciseChoices.prefix(30)) { entry in
                let label = exerciseTitle(entry.templateId) + "  ·  \(entry.sessions)×"
                Button { Task { await model.select(entry.templateId) } } label: { Text(verbatim: label) }
            }
        } label: {
            HStack(spacing: 6) {
                Text(model.selectedTemplateId.map(exerciseTitle) ?? String(localized: "Pick an exercise"))
                    .font(.kern(.headline, .semibold)).foregroundStyle(Statement.text).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Statement.dim)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
    }

    private func trendChart(_ points: [(date: Date, value: Double)]) -> some View {
        let values = points.map(\.value)
        let lo = values.min() ?? 0, hi = values.max() ?? 100
        let pad = max(2.0, (hi - lo) * 0.25)
        let domain = hi > lo ? (lo - pad)...(hi + pad) : 0...100
        return Chart {
            ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                AreaMark(x: .value("Date", point.date), yStart: .value("Low", domain.lowerBound), yEnd: .value("Value", point.value))
                    .foregroundStyle(LinearGradient(colors: [Statement.energy.opacity(0.28), Statement.energy.opacity(0)],
                                                    startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Date", point.date), y: .value("Value", point.value))
                    .foregroundStyle(LinearGradient(colors: KernSoft.effort, startPoint: .leading, endPoint: .trailing))
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .interpolationMethod(.monotone)
                PointMark(x: .value("Date", point.date), y: .value("Value", point.value))
                    .foregroundStyle(Statement.energy).symbolSize(18)
            }
        }
        .chartYScale(domain: domain)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine().foregroundStyle(Statement.rule)
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(verbatim: "\(number.formatted(.number.precision(.fractionLength(0)))) \(unit.symbol)")
                            .font(.kern(.caption2)).foregroundStyle(Statement.dim)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisValueLabel(format: .dateTime.day().month(.abbreviated)).font(.kern(.caption2)).foregroundStyle(Statement.dim)
            }
        }
        .frame(height: 160)
        .accessibilityLabel(model.trendIsVolume ? String(localized: "Volume per session trend")
                                                : String(localized: "Estimated one-rep max trend"))
    }

    private var chartPoints: [(date: Date, value: Double)] {
        model.trend.compactMap { point in
            let value = model.trendIsVolume ? (point.volumeLoadKg > 0 ? point.volumeLoadKg : nil) : point.bestE1RMKg
            return value.map { (Date(timeIntervalSince1970: TimeInterval(point.startTs)),
                                TrainingPreferences.displayWeight($0, unit: unit)) }
        }
    }

    private var chartCaption: String {
        if model.trendIsVolume {
            return String(localized: "Volume load per session (weight × reps). This movement has no one-rep-max estimate (the estimate is only defined for weight-and-reps exercises) so the honest progression question is whether you are doing more of it.")
        }
        return String(localized: "Estimated 1RM (Epley) from each session's best working set: a projection, not a lift you performed. When you logged RPE or RIR, remaining reps are included; without a rating, completed reps are used. Sets whose completed plus remaining reps exceed 12 are left out. The trend beside it is the median of every pairwise slope, so one bad session cannot flip it.")
    }

    private func trendChipText(_ line: StrengthTrendLine) -> String {
        guard !line.directionIsUnclear else { return String(localized: "no clear direction") }
        let slope = TrainingPreferences.displayWeight(line.slopePerWeek, unit: unit)
        return model.trendIsVolume ? String(format: "%+.0f %@/wk", slope, unit.symbol)
                                   : String(format: "%+.1f %@/wk", slope, unit.symbol)
    }

    private func bestSetText(_ kg: Double) -> String {
        let text = TrainingPreferences.formattedWeight(kg, unit: unit)
        guard let point = model.trend.first(where: { $0.heaviestSetKg == kg }), point.workingSetCount > 0 else { return text }
        return "\(text) × \(point.totalReps / point.workingSetCount)"
    }

    private var rpeTrendText: String {
        let rated = model.trend.filter { $0.meanRpe != nil }
        guard rated.count >= 3 else { return String(localized: "rarely rated") }
        let third = max(1, rated.count / 3)
        let early = rated.prefix(third).compactMap(\.meanRpe)
        let late = rated.suffix(third).compactMap(\.meanRpe)
        guard !early.isEmpty, !late.isEmpty else { return String(localized: "rarely rated") }
        let delta = (late.reduce(0, +) / Double(late.count)) - (early.reduce(0, +) / Double(early.count))
        if abs(delta) < 0.5 { return String(localized: "steady") }
        return delta > 0 ? String(localized: "rising") : String(localized: "easing")
    }

    @ViewBuilder private var recordsStrip: some View {
        if let records = model.records, !records.isEmpty {
            StatementRule().padding(.vertical, 10)
            HStack(spacing: 6) {
                KernEyebrow(text: String(localized: "Your bests"), trailing: recordAge(records), icon: "trophy.fill", tint: KernSoft.amber)
            }
            .padding(.bottom, 8)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    if let heaviest = records.heaviestSet {
                        recordChip(String(localized: "Heaviest set"),
                                   value: heaviest.reps.map { "\(TrainingPreferences.formattedWeight(heaviest.value, unit: unit)) × \($0)" }
                                    ?? TrainingPreferences.formattedWeight(heaviest.value, unit: unit),
                                   day: heaviest.day, tint: Statement.energy)
                    }
                    ForEach(StrengthRepBand.allCases, id: \.self) { band in
                        if let record = records.bestByRepBand[band] {
                            recordChip(String(localized: "Best \(band.label) reps"),
                                       value: TrainingPreferences.formattedWeight(record.value, unit: unit),
                                       day: record.day, tint: Statement.accent)
                        }
                    }
                    if let volume = records.bestSessionVolume {
                        recordChip(String(localized: "Best session"), value: weight(volume.value), day: volume.day, tint: Statement.vitals)
                    }
                    if let estimate = records.bestE1RM {
                        recordChip(String(localized: "Best 1RM · est."),
                                   value: TrainingPreferences.formattedWeight(estimate.value, unit: unit),
                                   day: estimate.day, tint: Statement.dim)
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private func recordChip(_ label: String, value: String, day: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1)
            Text(value).font(.kern(.subheadline, .semibold)).monospacedDigit().lineLimit(1)
            Text(StrengthView.shortDay(day)).font(.kern(.caption)).foregroundStyle(tint).lineLimit(1)
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .frame(minWidth: 104, alignment: .leading)
        .background(Statement.raised, in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func recordAge(_ records: ExerciseRecords) -> String? {
        let today = AnalyticsEngine.dayString(Int(Date().timeIntervalSince1970), offsetSec: 0)
        guard let days = StrengthProgress.daysSinceHeaviestSet(records, today: today), days >= 28 else { return nil }
        return days >= 56 ? String(localized: "top set unbeaten for \(days / 7) weeks")
                          : String(localized: "top set unbeaten for \(days) days")
    }

    // MARK: - Consistency

    private var consistency: some View {
        let values = model.activityDays
        let activeDays = values.filter { $0.minutes > 0 }.count
        let total = values.reduce(0) { $0 + $1.minutes }
        let columns = max(1, Int((Double(values.count) / 7).rounded(.up)))
        return VStack(alignment: .leading, spacing: 14) {
            StatementSectionLabel(text: String(localized: "Consistency"))
            StatementCard {
                KernEyebrow(text: String(localized: "Past year"), trailing: "\(activeDays)", icon: "calendar", tint: Statement.energy)
                    .padding(.bottom, 10)
                Canvas { context, size in
                    let pitch = size.width / CGFloat(columns)
                    let gap = max(1, pitch * 0.22)
                    let cell = pitch - gap
                    for (index, value) in values.enumerated() {
                        let rect = CGRect(x: CGFloat(index / 7) * pitch, y: CGFloat(index % 7) * pitch, width: cell, height: cell)
                        let color: Color = value.minutes > 0
                            ? Statement.energy.opacity(0.25 + min(1, max(0.18, value.minutes / 90)) * 0.75)
                            : Statement.raised
                        context.fill(Path(roundedRect: rect, cornerRadius: min(2, cell * 0.25)), with: .color(color))
                    }
                }
                .aspectRatio(CGFloat(columns) / 7, contentMode: .fit)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Training days in the past year: \(activeDays). Time logged: \(Duration.seconds(Int((total * 60).rounded())).formatted(.units(allowed: [.hours, .minutes], width: .wide)))."))
                note("Darker squares mean more time logged. Empty days are rest or no workout.").padding(.top, 8)
            }
        }
    }

    // MARK: - Sessions

    private enum Entry: Identifiable {
        case logged(StrengthSessionSummary)
        case needsDetails(StrengthModel.GenericStrengthSession)
        var id: String {
            switch self {
            case .logged(let s): return "logged|\(s.workoutId)"
            case .needsDetails(let e): return "generic|\(e.id)"
            }
        }
        var startTs: Int {
            switch self {
            case .logged(let s): return s.startTs
            case .needsDetails(let e): return e.session.row.startTs
            }
        }
    }

    private var entries: [Entry] {
        (model.summaries.prefix(4).map(Entry.logged) + model.genericSessions.prefix(6).map(Entry.needsDetails))
            .sorted { $0.startTs > $1.startTs }
    }

    private var recentSessions: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                StatementSectionLabel(text: String(localized: "Recent sessions"))
                Spacer()
                Button(String(localized: "Show all")) { showingAllSessions = true }
                    .font(.kern(.footnote, .semibold)).foregroundStyle(Statement.accent)
                    .buttonStyle(.kernPlain).padding(.top, 8).padding(.trailing, 4)
            }
            StatementCard {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 { StatementRule() }
                    switch entry {
                    case .logged(let summary):
                        Button { openSession = KernStrengthSessionTarget(id: summary.workoutId) } label: {
                            KernStrengthSessionRow(summary: summary, model: model, unit: unit)
                        }
                        .buttonStyle(.kernPlain)
                        .accessibilityHint(Text("Opens the session, exercise by exercise"))
                    case .needsDetails(let generic):
                        genericRow(generic)
                    }
                }
            }
        }
    }

    private func genericRow(_ entry: StrengthModel.GenericStrengthSession) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(WorkoutSource.localizedDisplaySport(entry.session.row.sport)).font(.kern(.subheadline, .semibold))
                Text(entry.manual == nil ? "Exercise and set details are unavailable from Apple Health."
                                         : "Your exercises and work sets are saved with this session.")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                Text(Date(timeIntervalSince1970: TimeInterval(entry.session.row.startTs)).formatted(date: .abbreviated, time: .omitted))
                    .font(.kern(.caption)).foregroundStyle(Statement.faint)
            }
            Spacer(minLength: 8)
            Button(entry.manual == nil ? "Add details" : "Edit details") { genericSession = entry }
                .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.energy, compact: true))
                .fixedSize()
        }
        .padding(.vertical, 10)
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            actionButton(icon: "chart.bar.fill", title: String(localized: "Analyse training"),
                         subtitle: String(localized: "your data in full")) { showingAllSessions = true }
            CoachHandOffReader { handOff in
                actionButton(icon: "list.bullet", title: String(localized: "Adjust routine"),
                             subtitle: String(localized: "coach suggests, you send")) {
                    guard let context = coachContext else { return }
                    handOff(CoachCardContext(title: String(localized: "Strength"), summary: context.summary,
                                             suggestions: [String(localized: "Draft me a routine that fixes my weak spots")],
                                             requiredPurposes: context.requiredPurposes))
                }
            }
        }
    }

    private func actionButton(icon: String, title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(Statement.accent)
                Text(title).font(.kern(.subheadline, .semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text(subtitle).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .kernPane()
        }
        .buttonStyle(.kernPlain)
    }

    private var explainers: some View {
        VStack(alignment: .leading, spacing: 14) {
            StatementSectionLabel(text: String(localized: "How it works"))
            KernMoreList {
                ForEach([KernStrengthInfo.strengthLoad, .bodyweight, .cardioLoad, .charge, .weeks], id: \.self) { topic in
                    Button { info = topic } label: {
                        KernMoreRow(icon: topic.symbol, color: Statement.energy, title: topic.title, detail: topic.subtitle)
                    }
                }
            }
            .buttonStyle(.kernPlain)
        }
    }

    // MARK: - Wording

    private func note(_ text: String) -> some View {
        Text(text).font(.kern(.caption)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
    }

    private func weight(_ kg: Double) -> String { TrainingPreferences.formattedWeight(kg, unit: unit) }

    private func durationText(_ seconds: Int) -> String {
        guard seconds > 0 else { return "—" }
        return Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }

    private func exerciseTitle(_ id: String) -> String {
        model.templates[id]?.title ?? model.workouts.lazy.flatMap(\.exercises).first { $0.templateId == id }?.title ?? id
    }

    private var weekRangeText: String {
        let anchor = model.weekAnchorDay
        guard let monday = WeeklyDigestEngine.mondayOfWeek(containing: anchor),
              let start = WeightSeries.date(forDay: monday),
              let end = WeightSeries.date(forDay: WeeklyDigestEngine.addDays(monday, 6)) else { return anchor }
        let format = Date.FormatStyle().day().month(.abbreviated)
        return "\(start.formatted(format)) – \(end.formatted(format))"
    }

    private var weekProgressText: String? {
        guard model.weekOffset == 0,
              let monday = WeeklyDigestEngine.mondayOfWeek(containing: model.weekAnchorDay) else { return nil }
        let elapsed = StrengthSession.daysBetween(monday, and: Repository.localDayKey(Date())) + 1
        guard (1...6).contains(elapsed) else { return nil }
        return String(localized: "day \(elapsed) of 7: the week is still running")
    }

    /// The same summary `StrengthView` hands the coach.
    private var coachContext: CoachCardContext? {
        guard model.loaded, let latest = model.summaries.first else { return nil }
        var parts: [String] = []
        parts.append("This week: \(week.sessionCount) sessions, \(week.workingSetCount) working sets")
        if week.volumeLoadKg > 0 { parts.append("volume \(weight(week.volumeLoadKg))") }
        let muscles = muscleRows.prefix(4)
            .map { row in row.usualText.map { "\(row.group.label) \(row.sets) (\($0))" } ?? "\(row.group.label) \(row.sets)" }
            .joined(separator: ", ")
        if !muscles.isEmpty { parts.append("working sets, " + muscles) }
        if let load = model.lane?.trend {
            parts.append(String(format: "strength load %+.0f%% vs own 28-day level (effort-weighted working sets)", load.percentChange))
        }
        if let line = model.trendLine, let id = model.selectedTemplateId {
            let slope = TrainingPreferences.displayWeight(line.slopePerWeek, unit: unit)
            parts.append(String(format: "%@ trend %+.1f %@/week%@", exerciseTitle(id), slope, unit.symbol,
                                line.directionIsUnclear ? " (direction unclear)" : ""))
        }
        if model.weekBodyweightKg > 0 { parts.append("bodyweight volume \(weight(model.weekBodyweightKg))") }
        if let rpe = latest.meanRpe { parts.append(String(format: "last session mean RPE %.1f", rpe)) }
        return CoachCardContext(title: String(localized: "Strength"), summary: parts.joined(separator: " · "),
                                suggestions: [String(localized: "Is my volume where it should be?"),
                                              String(localized: "Which muscle group am I neglecting?"),
                                              String(localized: "How is my strength progressing?")],
                                requiredPurposes: [.workouts])
    }
}

// MARK: - Parts

private struct KernStrengthSessionTarget: Identifiable, Equatable { let id: String }

private struct KernStrengthMuscleRow {
    let group: HevyMuscleGroup
    let sets: Int
    let band: ClosedRange<Double>?
    let fraction: Double
    let usualText: String?
    var loadBand: RelativeLoadBand?

    var accessibilityText: String {
        var parts = ["\(group.label): \(sets) working sets"]
        if let usualText { parts.append(usualText) }
        if let loadBand { parts.append(loadBand.label) }
        return parts.joined(separator: ", ")
    }

    static func usualText(_ band: ClosedRange<Double>) -> String {
        let lo = Int(band.lowerBound.rounded()), hi = Int(band.upperBound.rounded())
        return lo == hi ? String(localized: "usual \(lo)") : String(localized: "usual \(lo)–\(hi)")
    }
}

/// A lane's state against the usual, as a small pill in the state's colour.
private struct KernStrengthPill: View {
    let state: LoadPillState

    static func color(_ band: RelativeLoadBand) -> Color {
        switch band {
        case .below: return Statement.sleep
        case .usual: return Statement.good
        case .higher: return KernSoft.amber
        case .muchHigher: return Statement.energy
        }
    }

    private var tint: Color {
        switch state {
        case .below: return Self.color(.below)
        case .usual: return Self.color(.usual)
        case .higher: return Self.color(.higher)
        case .muchHigher: return Self.color(.muchHigher)
        default: return Statement.dim
        }
    }

    var body: some View {
        Label(state.label, systemImage: state.symbol)
            .font(.kern(.caption, .semibold)).lineLimit(1).minimumScaleFactor(0.75)
            .foregroundStyle(tint)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(tint.opacity(0.16), in: Capsule())
    }
}

/// A muscle's sets as a bar, with the wearer's own usual band drawn behind it.
private struct KernStrengthBandBar: View {
    let fraction: Double
    let band: ClosedRange<Double>?
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Statement.raised)
                if let band {
                    let lo = min(max(band.lowerBound, 0), 1), hi = min(max(band.upperBound, 0), 1)
                    RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.16))
                        .frame(width: max(width * (hi - lo), 3)).offset(x: width * lo)
                }
                if fraction > 0 {
                    Capsule().fill(LinearGradient(colors: KernSoft.effort, startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(8, width * min(1, fraction)))
                        .opacity(0.9)
                }
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

/// One axis filled from both ends, the usual share hatched behind.
private struct KernStrengthBalanceBar: View {
    let shareA: Double
    let typicalShareA: ClosedRange<Double>?

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Statement.vitals.opacity(0.55))
                Capsule().fill(Statement.energy).frame(width: width * min(max(shareA, 0), 1))
                if let typicalShareA {
                    let lo = min(max(typicalShareA.lowerBound, 0), 1), hi = min(max(typicalShareA.upperBound, 0), 1)
                    DiagonalHatch(spacing: 4).stroke(Color.white.opacity(0.55), lineWidth: 1)
                        .frame(width: max(width * (hi - lo), 2)).offset(x: width * lo)
                }
                Rectangle().fill(Statement.ground).frame(width: 2).offset(x: width / 2 - 1)
            }
            .clipShape(Capsule())
        }
        .frame(height: 12)
        .accessibilityHidden(true)
    }
}

/// One logged session: its name and day, what it held, where it came from.
private struct KernStrengthSessionRow: View {
    let summary: StrengthSessionSummary
    @ObservedObject var model: StrengthModel
    let unit: TrainingWeightUnit

    var body: some View {
        let matched = model.matchedRow(for: summary)
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: "dumbbell.fill").font(.system(size: 11)).foregroundStyle(Statement.energy)
                    .accessibilityHidden(true)
                Text(summary.title.isEmpty ? String(localized: "Strength session") : summary.title)
                    .font(.kern(.subheadline, .semibold)).lineLimit(1)
                Spacer(minLength: 8)
                Text(Date(timeIntervalSince1970: TimeInterval(summary.startTs)).formatted(date: .abbreviated, time: .omitted))
                    .font(.kern(.caption)).foregroundStyle(Statement.dim)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Statement.faint)
            }
            Text(detail(matched)).font(.kern(.caption)).foregroundStyle(Statement.body).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                chip(TrainingDisplayNames.strengthSource(model.source(for: summary.workoutId)), Statement.vitals)
                if matched?.avgHr != nil { chip(String(localized: "Matched with the strap's own app"), Statement.good) }
            }
            .padding(.top, 2)
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func chip(_ text: String, _ tint: Color) -> some View {
        Text(verbatim: text).font(.kern(.caption2, .semibold)).foregroundStyle(tint)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(tint.opacity(0.14), in: Capsule())
    }

    private func detail(_ matched: WorkoutRow?) -> String {
        let s = summary
        var parts: [String] = []
        parts.append(s.workingSetCount == 1 ? String(localized: "1 working set") : String(localized: "\(s.workingSetCount) working sets"))
        if s.exerciseCount > 0 {
            parts.append(s.exerciseCount == 1 ? String(localized: "1 exercise") : String(localized: "\(s.exerciseCount) exercises"))
        }
        if s.volumeLoadKg > 0 {
            var volume = TrainingPreferences.formattedWeight(s.volumeLoadKg, unit: unit)
            if s.volumeSetCount < s.workingSetCount { volume += " (\(s.volumeSetCount)/\(s.workingSetCount))" }
            parts.append(volume)
        }
        if let rpe = s.meanRpe { parts.append(String(localized: "RPE \(String(format: "%.1f", rpe))")) }
        if let hr = matched?.avgHr { parts.append(String(localized: "\(hr) bpm avg")) }
        return parts.joined(separator: " · ")
    }
}

/// Every session, pushed one by one (a sheet cannot present another sheet from inside itself).
private struct KernStrengthAllSessions: View {
    @ObservedObject var model: StrengthModel
    let unit: TrainingWeightUnit
    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: "All sessions", subtitle: "\(model.summaries.count)")
                StatementCard {
                    ForEach(Array(model.summaries.enumerated()), id: \.element.workoutId) { index, summary in
                        if index > 0 { StatementRule() }
                        NavigationLink {
                            if let breakdown = model.breakdown(for: summary.workoutId) {
                                StrengthSessionDetailView(breakdown: breakdown,
                                                          matchedRow: model.matchedRow(for: summary),
                                                          source: model.source(for: summary.workoutId))
                            }
                        } label: {
                            KernStrengthSessionRow(summary: summary, model: model, unit: unit)
                        }
                        .buttonStyle(.kernPlain)
                    }
                }
            }
            .kernPage("All sessions")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(Statement.accent)
        .environment(\.colorScheme, .dark)
    }
}

/// The muscles for an exercise the import could not match: one primary, any secondary.
private struct KernStrengthMappingSheet: View {
    let exercise: String
    let onSaved: () async -> Void
    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss
    @State private var primary: HevyMuscleGroup = .other
    @State private var secondary: Set<HevyMuscleGroup> = []

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: exercise, subtitle: "")
                StatementSectionLabel(text: String(localized: "Primary muscle"))
                StatementCard {
                    HStack {
                        Text("Primary muscle").font(.kern(.body))
                        Spacer(minLength: 8)
                        Picker("Primary muscle", selection: $primary) {
                            ForEach(HevyMuscleGroup.allCases, id: \.self) { group in Text(group.label).tag(group) }
                        }
                        .labelsHidden().pickerStyle(.menu).tint(Statement.dim)
                    }
                    .frame(minHeight: 48)
                }
                StatementSectionLabel(text: String(localized: "Secondary muscles"))
                StatementCard {
                    let groups = HevyMuscleGroup.allCases.filter { $0 != primary && $0 != .other }
                    ForEach(Array(groups.enumerated()), id: \.element) { index, group in
                        if index > 0 { StatementRule() }
                        Button {
                            if secondary.contains(group) { secondary.remove(group) } else { secondary.insert(group) }
                        } label: {
                            KernRow(label: group.label) {
                                Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Statement.accent).opacity(secondary.contains(group) ? 1 : 0)
                            }
                        }
                        .buttonStyle(.kernPlain)
                    }
                }
            }
            .kernPage(exercise)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }.disabled(primary == .other)
                }
            }
        }
        .tint(Statement.accent)
        .environment(\.colorScheme, .dark)
    }

    private func save() async {
        guard let store = await repo.storeHandle(), primary != .other else { return }
        try? await StrengthDetails.saveMapping(store: store, title: exercise, primary: primary, secondary: Array(secondary))
        dismiss()
        await onSaved()
    }
}

/// What every derived figure on the page means, in `StrengthView`'s words.
enum KernStrengthInfo: String, Identifiable, Hashable {
    case strengthLoad, cardioLoad, charge, muscleBands, balance, bodyweight, weeks
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .strengthLoad: return "function"
        case .bodyweight: return "figure.strengthtraining.functional"
        case .cardioLoad: return "heart.fill"
        case .charge: return "battery.100percent"
        case .weeks: return "calendar"
        case .muscleBands: return "chart.bar.fill"
        case .balance: return "scale.3d"
        }
    }

    var title: String {
        switch self {
        case .strengthLoad: return String(localized: "Strength load")
        case .cardioLoad: return String(localized: "Strain")
        case .charge: return String(localized: "Charge")
        case .muscleBands: return String(localized: "Working sets / your usual")
        case .balance: return String(localized: "Balance")
        case .bodyweight: return String(localized: "Bodyweight volume")
        case .weeks: return String(localized: "Active weeks")
        }
    }

    var subtitle: String? {
        switch self {
        case .strengthLoad: return String(localized: "Why hard sets count more than easy sets")
        case .bodyweight: return String(localized: "How pull-ups and push-ups are counted")
        case .cardioLoad: return String(localized: "Why heart-rate load stays separate")
        case .charge: return String(localized: "How recovery connects strength and cardio")
        case .weeks: return String(localized: "Which weeks are included")
        default: return nil
        }
    }

    var body: String {
        switch self {
        case .strengthLoad:
            return String(localized: "Strength load compares the last seven days with your own recent lifting. +18% means the current week was about one fifth higher than usual; it is a comparison, not a score.\n\nThe total uses working sets and gives more weight to sets performed closer to failure. This avoids treating ten easy sets as equal to ten hard sets.\n\nVolume in kilograms remains visible as a separate statistic. It is not used as load because high-repetition training can produce more tonnage without being the harder session.\n\nHigher or lower is not automatically good or bad. Read the load beside your progress and Charge.")
        case .cardioLoad:
            return String(localized: "Strain is the cardiovascular load measured from heart rate and time. A hard strength session can contribute through its heart-rate response, but sets and kilograms are not added again.\n\nStrength and cardio stay separate because they have no reliable shared unit. Charge provides the recovery context both loads share.")
        case .charge:
            return String(localized: "This is your average Charge for the selected week—the same value used elsewhere in Kern.\n\nRead it beside strength and cardio load. High training load with steady Charge tells a different story from high load with falling Charge.")
        case .muscleBands:
            return String(localized: "The bar shows this week's working sets for one muscle group. The shaded band shows the middle half of your last eight active training weeks.\n\nThe band is your personal reference, not a target. Weeks without strength training are left out, so a holiday does not make your return look unusually high.\n\nThe symbol at the end says whether this muscle group is below, near, above or well above its usual range.")
        case .balance:
            return String(localized: "Each bar divides this week's working sets into two groups: push and pull, upper and lower body, or quads and posterior chain. A set counts once, under its exercise's primary muscle.\n\nThe hatched area is your usual split over the last eight active training weeks. It is a personal reference, not a required ratio.")
        case .bodyweight:
            return String(localized: "Bodyweight exercises often have no weight in the workout log. Kern estimates their volume from your nearest recorded weigh-in.\n\nIt is shown separately from barbell volume and is never added to it. If no suitable weigh-in exists, the affected sets are shown as unpriced instead of being guessed.")
        case .weeks:
            return String(localized: "An active week is a calendar week with at least one strength session. Your chosen first day of the week comes from Settings › Training.")
        }
    }
}

private struct KernStrengthInfoSheet: View {
    let topic: KernStrengthInfo
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: topic.title, subtitle: "")
                switch topic {
                case .strengthLoad: StatementCard { ExplainerWeightedSets() }
                case .muscleBands: StatementCard { ExplainerLoadBand(tint: Statement.energy) }
                default: EmptyView()
                }
                StatementCard {
                    Text(topic.body).font(.kern(.body)).foregroundStyle(Statement.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .kernPage(topic.title)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(Statement.accent)
        .environment(\.colorScheme, .dark)
        .presentationDetents([.medium, .large])
    }
}

/// "Ask coach" in Kern's look, shown only where `CoachCardButton` would be.
private struct KernStrengthCoachButton: View {
    let context: CoachCardContext
    @EnvironmentObject private var coach: AICoachEngine
    @AppStorage(CoachFeaturePrefs.enabledKey) private var coachEnabled = false

    var body: some View {
        if coachEnabled, coach.isConfigured, context.isAllowed(by: coach.toolConsent) {
            Button {
                coach.openedFromCard(context)
                NotificationCenter.default.post(name: .noopOpenCoachCard, object: nil)
            } label: {
                Label("Ask coach", systemImage: "sparkles")
                    .font(.kern(.footnote, .semibold)).padding(.horizontal, 14).frame(height: 34)
                    .background(Color.white.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.kernPlain)
            .accessibilityLabel("Ask coach about \(context.title)")
        }
    }
}
