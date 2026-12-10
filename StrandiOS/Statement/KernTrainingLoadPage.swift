import SwiftUI
import Charts
import StrandAnalytics
import StrandCore
import WhoopStore

// LOCAL PATCH 212 (not upstream): Training load as a Kern page. The Workouts page's History tab opened the
// original `TrainingLoadView`, a page of system cards in the original look. This page reads the same
// `TrainingLoadModel` (the one the Coach's `get_training_load` reads too) and shows every figure the
// original's current design showed, in Kern's parts: both lanes on their usual range with the verdict
// sentence, room today, how mature the comparison is, the "same session?" question, the lasting-overload
// warning, the eight weeks (ratio chart and the week strip), the shape of the week, adaptation, recovery
// and session load, strength and cardio development (lift directions, VO₂max, the experimental estimate,
// the cardio evidence), the long history, and what it rests on and how it works. No figure is computed
// here: the words, the order and the formulas are the original's.

struct KernTrainingLoadPage: View {
    @EnvironmentObject private var repo: Repository
    @StateObject private var model = TrainingLoadModel()
    @State private var openSheet: KernLoadSheet?
    @State private var confirmRecompute = false

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Training load",
                            subtitle: "Your last seven days, compared with your own training history.")
            if !model.loaded {
                HealthSkeleton()
            } else {
                standingCard
                roomCard
                maturityLine
                duplicateReviewCard
                sustainedCard
                StatementSectionLabel(text: "Last 8 weeks")
                historyCard
                shapeCard
                StatementSectionLabel(text: "Development")
                developmentCard
                strengthSummaryCard
                vo2maxCard
                moreCard
            }
        }
        .kernPage("Training load")
        .refreshable { await model.load(repo: repo) }
        .task(id: repo.refreshSeq) { await model.load(repo: repo) }
        .sheet(item: $openSheet) { sheet in sheetPage(sheet) }
    }

    // MARK: - Where the week stands

    /// Both lanes on their own usual range, with the verdict sentence under them.
    private var standingCard: some View {
        let advice = advice
        return StatementCard(lifted: true) {
            laneLink(.strength) {
                laneRow(.strength, lane: model.strength, verdict: model.strengthVerdict, figure: strengthFigure,
                        evidence: strengthEvidence, caveat: strengthCaveat,
                        note: provisionalNote ?? capNote(model.strength),
                        trend: model.ratios.compactMap(\.strength))
            }
            StatementRule().padding(.vertical, 6)
            laneLink(.cardio) {
                laneRow(.cardio, lane: model.cardio, verdict: model.cardioVerdict, figure: cardioFigure,
                        evidence: cardioEvidence, caveat: cardioCaveat, note: capNote(model.cardio),
                        trend: model.ratios.compactMap(\.cardio))
            }
            StatementRule().padding(.vertical, 6)
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: advice.symbol)
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(advice.color)
                    .frame(width: 30, height: 30)
                    .background(advice.color.opacity(0.18), in: Circle())
                    .accessibilityHidden(true)
                Text(advice.text).font(.kern(.subheadline)).foregroundStyle(Statement.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 4)
        }
    }

    /// A lane opens its own page, as in the original.
    private func laneLink<Label: View>(_ lane: TrainingLane, @ViewBuilder label: () -> Label) -> some View {
        KernPageLink(lane == .strength ? "load-strength" : "load-cardio") {
            if lane == .strength { KernStrengthPage() } else { KernCardioPage() }
        } label: {
            label()
        }
        .buttonStyle(.kernPlain)
    }

    private func laneRow(_ lane: TrainingLane, lane reading: TrainingLoadModel.Lane?, verdict: LaneVerdict?,
                         figure: String?, evidence: String?, caveat: String?, note: String?,
                         trend: [Double]) -> some View {
        let tint = KernLoadColor.lane(lane)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: lane.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(lane.title).font(.kern(.body, .semibold))
                Spacer(minLength: 8)
                Text(verdict?.label ?? "—").font(.kern(.subheadline, .semibold))
                    .foregroundStyle(verdict.map(KernLoadColor.verdict) ?? Statement.dim).lineLimit(1)
                if let change = reading?.trend {
                    Text(verbatim: LoadFormat.signedPercent(change.percentChange))
                        .font(.kern(.caption)).monospacedDigit().foregroundStyle(Statement.dim)
                }
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Statement.faint).accessibilityHidden(true)
            }
            if let range = reading?.relative.personalRange, let total = reading?.sevenDayTotal {
                let top = max(range.usualUpperBound * 1.35, total, 1)
                KernLoadRangeBar(value: total / top,
                                 usual: (range.usualLowerBound / top)...(range.usualUpperBound / top), color: tint)
            }
            if let figure {
                Text(figure).font(.kern(.subheadline, .medium)).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            if trend.count > 1 {
                KernSpark(values: trend, color: tint).frame(height: 34)
            }
            if let evidence {
                Text(evidence).font(.kern(.caption)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let caveat {
                Label { Text(caveat) } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(KernSoft.amber)
                }
                .font(.kern(.caption)).foregroundStyle(Statement.text)
                .fixedSize(horizontal: false, vertical: true)
            }
            if let note {
                Label(note, systemImage: "info.circle").font(.kern(.caption)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    // MARK: - Room today

    @ViewBuilder private var roomCard: some View {
        let outlook = model.outlook
        if !outlook.isEmpty {
            StatementCard {
                KernEyebrow(text: "Room today", trailing: "Personal range", icon: "ruler", tint: Statement.vitals)
                    .padding(.bottom, 6)
                roomRow(.strength, room: outlook.strengthRoom, settles: outlook.strengthSettles,
                        unit: String(localized: "weighted sets"))
                roomRow(.cardio, room: outlook.cardioRoom, settles: outlook.cardioSettles,
                        unit: String(localized: "cardio points"))
                Text("Where the edges of your usual week lie, in each lane's own unit. Not a target.")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private func roomRow(_ lane: TrainingLane, room: LaneHeadroom?, settles: String?,
                                      unit: String) -> some View {
        if room != nil || settles != nil {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: lane.symbol).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(KernLoadColor.lane(lane)).frame(width: 20).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    if let room {
                        Text(TrainingLoadView.roomText(room, unit: unit)).font(.kern(.subheadline))
                    }
                    if let settles {
                        Text(TrainingLoadView.settlesText(settles)).font(.kern(.caption)).foregroundStyle(Statement.dim)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 5)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(lane.title))
        }
    }

    // MARK: - How far the comparison has come

    @ViewBuilder private var maturityLine: some View {
        if currentMaturity != .personalBaseline {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: maturitySymbol).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Statement.vitals).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(maturityTitle).font(.kern(.caption, .semibold))
                    Text(maturityDetail).font(.kern(.caption)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 4)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: - Same session?

    @ViewBuilder private var duplicateReviewCard: some View {
        if let candidates = model.ambiguousSessions.first, candidates.count >= 2 {
            StatementCard {
                KernEyebrow(text: "Are these the same session?", icon: "rectangle.on.rectangle", tint: KernSoft.amber)
                    .padding(.bottom, 6)
                ForEach(candidates) { component in
                    KernRow(label: WorkoutSource.localizedDisplaySport(component.row.sport),
                            detail: Date(timeIntervalSince1970: TimeInterval(component.row.startTs))
                                .formatted(.dateTime.hour().minute()),
                            dot: KernSoft.amber) {
                        Text(sourceName(component.row.source)).font(.kern(.caption)).foregroundStyle(Statement.dim)
                    }
                }
                HStack(spacing: 10) {
                    Button("Keep separate") { Task { await model.resolve(candidates, merge: false, repo: repo) } }
                        .buttonStyle(KernButtonStyle(kind: .secondary, compact: true))
                    Button("Merge") { Task { await model.resolve(candidates, merge: true, repo: repo) } }
                        .buttonStyle(KernButtonStyle(kind: .primary, compact: true))
                }
                .padding(.top, 8)
            }
        }
    }

    private func sourceName(_ source: String) -> String {
        switch WorkoutSource.classify(source) {
        case .apple: return String(localized: "Apple Health")
        case .hevy: return "Hevy"
        case .lifting: return String(localized: "Imported file")
        case .activityFile: return String(localized: "Activity file")
        case .manual: return "Kern"
        case .detected, .confirmed, .whoop: return String(localized: "Kern band")
        case .oura: return String(localized: "Oura")
        }
    }

    // MARK: - Lasting overload

    @ViewBuilder private var sustainedCard: some View {
        if let warning = model.sustainedOverreaching {
            StatementCard(lifted: true) {
                KernEyebrow(text: "Persistent overload pattern", icon: "exclamationmark.octagon.fill",
                            tint: KernLoadColor.status(.overreaching))
                    .padding(.bottom, 6)
                Text(sustainedText(warning)).font(.kern(.subheadline)).fixedSize(horizontal: false, vertical: true)
                Text("This is not a diagnosis of overtraining. That can only be made by a doctor, over months and after ruling out other causes. If your performance and how you feel stay down for weeks, get checked.")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func sustainedText(_ warning: SustainedOverreaching) -> String {
        let lanes: String
        switch (warning.lanes.contains(.strength), warning.lanes.contains(.cardio)) {
        case (true, true): lanes = String(localized: "Strength and cardio")
        case (true, false): lanes = String(localized: "Strength")
        default: lanes = String(localized: "Cardio")
        }
        return String(localized: "Load was repeatedly well above usual for \(warning.weeks) weeks (\(lanes)), while performance fell and recovery signals were strained. Plan several easy or rest days now.")
    }

    // MARK: - Last 8 weeks

    private var historyCard: some View {
        StatementCard {
            KernLoadRatioChart(points: model.ratios)
            StatementRule().padding(.vertical, 12)
            KernLoadHistoryStrip(history: model.history)
            Text("Each week is judged with that week's own data, as the screen would have shown it then.")
                .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 8)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Shape of the week

    @ViewBuilder private var shapeCard: some View {
        if hasShapeData {
            StatementSectionLabel(text: "Shape of the week")
            StatementCard {
                KernEyebrow(text: "Spread and ramp").padding(.bottom, 4)
                shapeRow(.strength, title: String(localized: "Strength"), lane: model.strength)
                StatementRule()
                shapeRow(.cardio, title: String(localized: "Cardiovascular"), lane: model.cardio)
                Text("Monotony is how evenly the week was spread. Higher means flatter, much the same load every day. Strain is the week's total multiplied by it. Both describe the shape of a week; neither judges it.")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var hasShapeData: Bool {
        [model.strength, model.cardio].contains { $0?.distribution != nil || $0?.weekOverWeek != nil }
    }

    private func shapeRow(_ lane: TrainingLane, title: String, lane reading: TrainingLoadModel.Lane?) -> some View {
        KernRow(label: title, detail: shapeText(reading),
                dot: reading?.reading?.band.map(KernLoadColor.band) ?? Statement.dim, stacked: true) { EmptyView() }
    }

    private func shapeText(_ lane: TrainingLoadModel.Lane?) -> String {
        guard let lane else { return String(localized: "Nothing recorded yet") }
        var parts: [String] = []
        if let ramp = lane.weekOverWeek {
            parts.append(String(localized: "\(LoadFormat.signedPercent(ramp)) against last week"))
        }
        if let shape = lane.distribution {
            let monotony = String(format: "%.1f", shape.monotony)
            let strain = String(format: "%.0f", shape.strain)
            parts.append(String(localized: "Monotony \(monotony) · Strain \(strain)"))
        }
        return parts.isEmpty
            ? String(localized: "Not enough known days yet to describe this week's shape")
            : parts.joined(separator: " · ")
    }

    // MARK: - Development: adaptation, recovery, session load

    private var developmentCard: some View {
        StatementCard {
            Button { openSheet = .adaptation } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        KernEyebrow(text: "Adaptation", icon: "chart.line.uptrend.xyaxis", tint: Statement.good)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Statement.faint)
                    }
                    adaptationMini(.strength, model.strengthAdaptation)
                    adaptationMini(.cardio, model.cardiovascularAdaptation)
                }
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.kernPlain)
            .accessibilityLabel(Text("Adaptation"))
            StatementRule()
            Button { openSheet = .recovery } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        KernEyebrow(text: "Recovery", icon: "moon.zzz.fill", tint: recoveryTint)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Statement.faint)
                    }
                    Text(recoverySummary).font(.kern(.caption)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                    recoveryDots
                }
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.kernPlain)
            StatementRule()
            Button { openSheet = .session } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        KernEyebrow(text: "Session load", icon: "person.fill.checkmark", tint: Statement.vitals)
                        Text(sessionText(model.session)).font(.kern(.subheadline, .semibold)).monospacedDigit()
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Statement.faint)
                    }
                    Text([model.session?.trend.map {
                        "\(LoadFormat.signedPercent($0.percentChange)) · \(comparisonText($0.percentChange))"
                    } ?? String(localized: "Needs two weeks of measured history"), sessionQuota]
                        .compactMap { $0 }.joined(separator: "\n"))
                        .font(.kern(.caption)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.kernPlain)
        }
    }

    private func adaptationMini(_ lane: TrainingLane, _ reading: TrainingAdaptationReading?) -> some View {
        let presentation = adaptationPresentation(reading)
        return HStack(spacing: 8) {
            Image(systemName: lane.symbol).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(KernLoadColor.lane(lane)).frame(width: 16)
            Label(presentation.1, systemImage: presentation.0)
                .font(.kern(.caption)).foregroundStyle(presentation.2)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var recoveryTint: Color {
        switch model.recovery?.state {
        case .strained: return KernSoft.amber
        case .holding: return Statement.good
        default: return Statement.dim
        }
    }

    private var recoveryDots: some View {
        HStack(spacing: 12) {
            recoveryDot(String(localized: "HRV"), key: "hrv")
            recoveryDot(String(localized: "Resting HR"), key: "rhr")
            recoveryDot(String(localized: "Breathing"), key: "respRate")
        }
    }

    private func recoveryDot(_ title: String, key: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(recoveryColor(key)).frame(width: 7, height: 7)
            Text(title).font(.kern(.caption)).foregroundStyle(Statement.body).lineLimit(1)
        }
        .minimumScaleFactor(0.7)
    }

    private func recoveryColor(_ key: String) -> Color {
        let read = model.recovery?.readOnLatestNight.contains(key) ?? false
        let flagging = model.recovery?.flaggingOnLatestNight.contains(key) ?? false
        return !read ? Statement.faint : (flagging ? KernSoft.amber : Statement.good)
    }

    // MARK: - Strength development

    private var strengthSummaryCard: some View {
        let response = model.strengthResponse
        return StatementCard {
            KernEyebrow(text: "Strength development", trailing: "Last six weeks",
                        icon: TrainingLane.strength.symbol, tint: Statement.energy)
                .padding(.bottom, 8)
            if let response, response.evaluated > 0 {
                HStack(spacing: 18) {
                    KernLoadDirectionDonut(rising: response.rising, unclear: response.unclear, falling: response.falling)
                        .frame(width: 104, height: 104)
                    VStack(alignment: .leading, spacing: 10) {
                        countLabel(response.rising, symbol: "arrow.up.right", color: Statement.good, title: String(localized: "Rising"))
                        countLabel(response.unclear, symbol: "minus", color: Statement.dim, title: String(localized: "Unclear"))
                        countLabel(response.falling, symbol: "arrow.down.right", color: KernLoadColor.falling, title: String(localized: "Falling"))
                    }
                    Spacer(minLength: 0)
                }
                Text("Each lift's estimated one-rep max over the last six weeks. A direction counts only when the sessions agree on it; the line for every lift is on the Strength screen.")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 10)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Log a lift at least four times within six weeks to see which way it is moving.")
                    .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func countLabel(_ count: Int, symbol: String, color: Color, title: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(color)
                .frame(width: 22, height: 22).background(color.opacity(0.18), in: Circle())
            Text(verbatim: "\(count)").font(.kern(size: 20, .semibold)).monospacedDigit()
            Text(title).font(.kern(.caption)).foregroundStyle(Statement.dim)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Cardio development

    private var vo2maxCard: some View {
        StatementCard {
            KernEyebrow(text: "Cardio development", trailing: "VO₂max, last eight weeks",
                        icon: TrainingLane.cardio.symbol, tint: Statement.heart)
                .padding(.bottom, 8)
            if let display = model.vo2display, let latest = display.primary {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(latest.value, format: .number.precision(.fractionLength(1)))
                        .font(.kern(size: 40, .semibold)).tracking(-0.6).monospacedDigit()
                    Text(verbatim: "ml/kg/min").font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
                if display.line.readings.count >= 2 {
                    KernSpark(values: display.line.readings.map(\.value), color: Statement.heart)
                        .frame(height: 44).padding(.vertical, 4)
                }
                Text(vo2SourceText(latest)).font(.kern(.caption)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
                if let apple = display.appleLatest {
                    Label(appleLatestText(apple), systemImage: "applewatch")
                        .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 4)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("No VO₂max readings in the last eight weeks yet. They come from Apple Health, or from Kern's weekly estimate once your profile and resting heart rate allow it.")
                    .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let experimental = model.exerciseVO2max {
                StatementRule().padding(.vertical, 10)
                exerciseVO2maxRow(experimental)
            }
            StatementRule().padding(.vertical, 10)
            evidenceRow
        }
    }

    private func exerciseVO2maxRow(_ reading: TrainingLoadModel.ExerciseVO2maxReading) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Training-based VO₂max (experimental)", systemImage: "flask")
                .font(.kern(.subheadline, .semibold))
            if let latest = reading.weekly.last {
                let value = latest.value.formatted(.number.precision(.fractionLength(1)))
                Text("\(value) ml/kg/min in the week of \(StatusHistoryStrip.shortDate(latest.mondayKey)) · \(reading.sessionsUsed) of \(reading.sessionsOnFoot) sessions on foot usable")
                    .font(.kern(.caption)).monospacedDigit().foregroundStyle(Statement.body)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No usable session yet: a run above 8 km/h or a walk of 3–6 km/h, at least 20 minutes, with distance and a measured heart-rate trace.")
                    .font(.kern(.caption)).foregroundStyle(Statement.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Group {
                gradeLine(reading.weekly.last)
                Text("A rough estimate: at walking pace it barely followed measured VO₂max in a lab check, and a pulse raised by medication or a meal reads as effort. AgeLess and goals do not use it.")
                Text(validationText(reading.report))
            }
            .font(.kern(.caption)).foregroundStyle(Statement.dim)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func gradeLine(_ week: ExerciseVO2max.WeeklyEstimate?) -> Text {
        guard let week, week.sessionsWithGrade > 0 else {
            return Text("Grade assumed flat. Not used as performance evidence.")
        }
        if week.sessionsWithGrade == week.sessions {
            return Text("Measured climbs included. Not used as performance evidence.")
        }
        return Text("Measured climb in \(week.sessionsWithGrade) of \(week.sessions) sessions, the rest counted as flat. Not used as performance evidence.")
    }

    private func validationText(_ report: ExerciseVO2max.ValidationReport) -> String {
        let needed = ExerciseVO2max.validationMinimumPairs
        guard report.pairs >= needed, let mae = report.meanAbsoluteError else {
            return String(localized: "Compared with Apple Watch: \(report.pairs) of \(needed) week pairs needed.")
        }
        let error = mae.formatted(.number.precision(.fractionLength(1)))
        let agreement = Int(((report.directionAgreement ?? 0) * 100).rounded())
        return report.passes
            ? String(localized: "Compared with Apple Watch over \(report.pairs) weeks: \(error) ml/kg/min apart on average, direction agrees \(agreement) %. Meets the rule fixed in advance.")
            : String(localized: "Compared with Apple Watch over \(report.pairs) weeks: \(error) ml/kg/min apart on average, direction agrees \(agreement) %. Does not meet the rule fixed in advance.")
    }

    private var evidenceRow: some View {
        let evidence = model.cardioEvidence
        let color: Color
        let symbol: String
        switch evidence?.evidence ?? LaneEvidence.none {
        case .rising: color = Statement.good; symbol = "arrow.up.right"
        case .falling: color = KernLoadColor.falling; symbol = "arrow.down.right"
        case .unclear: color = Statement.body; symbol = "minus"
        case .none: color = Statement.dim; symbol = "hourglass"
        }
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(color)
                .frame(width: 24, height: 24).background(color.opacity(0.18), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text("Performance evidence").font(.kern(.subheadline, .semibold))
                Text(evidenceText(evidence)).font(.kern(.caption)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func evidenceText(_ evidence: CardioEvidenceReading?) -> String {
        let direction: String
        switch evidence?.evidence ?? LaneEvidence.none {
        case .rising: direction = String(localized: "improving")
        case .falling: direction = String(localized: "declining")
        case .unclear: direction = String(localized: "no clear direction")
        case .none: direction = ""
        }
        switch evidence?.source {
        case .appleVO2max:
            return String(localized: "Measured VO₂max from Apple Watch: \(direction).")
        case .heartRateEfficiency:
            let sport = evidence?.efficiency.map { WorkoutSource.localizedDisplaySport($0.sport) } ?? ""
            return String(localized: "Heart-rate efficiency in \(sport): beats per kilometre over \(evidence?.efficiency?.sessions ?? 0) sessions: \(direction).")
        case .some(.none), nil:
            return String(localized: "No performance evidence yet: a fresh Apple Watch VO₂max, or at least four endurance sessions with distance and heart rate. Until then the statement only describes the load.")
        }
    }

    private func appleLatestText(_ reading: VO2maxReading) -> String {
        let value = reading.value.formatted(.number.precision(.fractionLength(1)))
        return String(localized: "Apple Watch last measured \(value) on \(StatusHistoryStrip.shortDate(reading.day))")
    }

    private func vo2SourceText(_ latest: VO2maxReading) -> String {
        if latest.segment == Repository.appleHealthSource {
            return String(localized: "Measured by Apple Watch during outdoor walks and runs.")
        }
        guard let estimator = Vo2MaxEstimator(rawValue: latest.segment) else {
            return String(localized: "Estimated by Kern from your resting heart rate and activity. An estimate, not a lab test.")
        }
        let name = vo2MaxEstimatorDisplayName(estimator)
        return String(localized: "Estimated by Kern (\(name)) from your resting heart rate and activity. An estimate, not a lab test.")
    }

    // MARK: - The long history and how it works

    private var moreCard: some View {
        KernMoreList {
            KernPageLink("load-history") { TrainingHistoryView(focus: .all).kernForm() } label: {
                KernMoreRow(icon: "calendar", color: Statement.vitals, title: String(localized: "Training history"),
                            detail: String(localized: "Strength, cardio and session load over months and years"))
            }
            Button { openSheet = .maturity } label: {
                KernMoreRow(icon: maturitySymbol, color: Statement.vitals, title: maturityTitle,
                            detail: String(localized: "How far your comparison has come"))
            }
            Button { openSheet = .basis } label: {
                KernMoreRow(icon: "checkmark.seal", color: Statement.vitals, title: String(localized: "What it rests on"),
                            detail: String(localized: "Data coverage"))
            }
            Button { openSheet = .method } label: {
                KernMoreRow(icon: "function", color: Statement.vitals, title: String(localized: "What each number means"),
                            detail: String(localized: "Transparent by design"))
            }
        }
        .buttonStyle(.kernPlain)
    }

    // MARK: - Sheets

    private func sheetPage(_ sheet: KernLoadSheet) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(sheet.title).font(.kern(size: 24, .medium)).tracking(-0.4)
                        .padding(.horizontal, 4).padding(.top, 4)
                        .accessibilityAddTraits(.isHeader)
                    switch sheet {
                    case .adaptation: adaptationSheet
                    case .recovery: recoverySheet
                    case .session: sessionSheet
                    case .maturity:
                        StatementCard {
                            Text(maturityDetail).font(.kern(.subheadline)).fixedSize(horizontal: false, vertical: true)
                        }
                    case .basis: basisSheet
                    case .method: methodSheet
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 30)
                .foregroundStyle(Statement.text)
            }
            .background(Statement.ground.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { openSheet = nil }.tint(Statement.accent) }
            }
        }
        .environment(\.colorScheme, .dark)
        .presentationBackground(Statement.ground)
    }

    private var adaptationSheet: some View {
        StatementCard {
            KernEyebrow(text: "Performance evidence").padding(.bottom, 6)
            adaptationRow(TrainingLane.strength.symbol, String(localized: "Strength"), model.strengthAdaptation)
            StatementRule()
            adaptationRow("heart.fill", String(localized: "Cardiovascular"), model.cardiovascularAdaptation)
            Text("Load describes how much you trained. Adaptation is shown only when performance data supports a direction.")
                .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 8)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func adaptationRow(_ symbol: String, _ title: String, _ reading: TrainingAdaptationReading?) -> some View {
        let presentation = adaptationPresentation(reading)
        return HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(presentation.2)
                .frame(width: 30, height: 30).background(presentation.2.opacity(0.18), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.kern(.subheadline, .semibold))
                Label(presentation.1, systemImage: presentation.0).font(.kern(.caption)).foregroundStyle(presentation.2)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    private var recoverySheet: some View {
        StatementCard {
            KernEyebrow(text: "Last seven nights").padding(.bottom, 8)
            HStack(spacing: 8) {
                recoveryTile(String(localized: "HRV"), symbol: "waveform.path.ecg", key: "hrv")
                recoveryTile(String(localized: "Resting HR"), symbol: "heart.fill", key: "rhr")
                recoveryTile(String(localized: "Breathing"), symbol: "lungs.fill", key: "respRate")
            }
            if let reading = model.recovery, reading.nightsRead > 0 {
                KernLoadNightsMeter(strained: reading.strainedNights, read: reading.nightsRead,
                                    total: TrainingStatusModel.recoveryNights)
                    .padding(.top, 12)
            }
            Text(recoverySummary).font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 10)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func recoveryTile(_ title: String, symbol: String, key: String) -> some View {
        let read = model.recovery?.readOnLatestNight.contains(key) ?? false
        let flagging = model.recovery?.flaggingOnLatestNight.contains(key) ?? false
        let color = recoveryColor(key)
        let state = !read ? String(localized: "No data")
            : (flagging ? String(localized: "Flagging") : String(localized: "Normal"))
        return VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                .foregroundStyle(read ? color : Statement.dim)
                .frame(width: 40, height: 40)
                .background((read ? color : Statement.raised).opacity(read ? 0.2 : 1), in: Circle())
            Text(title).font(.kern(.caption, .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            Text(state).font(.kern(.caption)).foregroundStyle(Statement.dim)
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Statement.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var sessionSheet: some View {
        let lane = model.session
        return StatementCard {
            HStack {
                KernEyebrow(text: "Session load", trailing: "Your own rating", icon: "person.fill.checkmark",
                            tint: Statement.vitals)
            }
            HStack(alignment: .firstTextBaseline) {
                Text(sessionText(lane)).font(.kern(size: 34, .semibold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.65)
                Spacer()
                if let trend = lane?.trend {
                    Text(LoadFormat.signedPercent(trend.percentChange)).font(.kern(size: 18, .semibold)).monospacedDigit()
                        .foregroundStyle(abs(trend.percentChange) < 15 ? Statement.dim : Statement.vitals)
                }
            }
            .padding(.top, 6)
            Text(lane?.trend.map { comparisonText($0.percentChange) } ?? String(localized: "Needs two weeks of measured history"))
                .font(.kern(.subheadline)).foregroundStyle(Statement.body)
            Text(sessionCoverage(lane)).font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 4)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var basisSheet: some View {
        StatementCard {
            basisRow(TrainingLane.strength.symbol, share: coverageShare(model.strength), text: strengthCoverage(model.strength))
            StatementRule()
            basisRow("heart.fill", share: coverageShare(model.cardio), text: cardioCoverage(model.cardio))
        }
    }

    private func basisRow(_ symbol: String, share: Double?, text: String) -> some View {
        let color = share.map { $0 >= TrainingLoad.trustedRatedShare ? Statement.good : KernSoft.amber } ?? Statement.dim
        return HStack(spacing: 12) {
            KernRing(fraction: share ?? 0, colors: [color, color], diameter: 40, lineWidth: 4) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(color)
            }
            Text(text).font(.kern(.subheadline)).foregroundStyle(Statement.body)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 8)
    }

    private var methodSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            StatementCard { KernLoadBandDrawing(tint: Statement.energy) }
            StatementCard {
                methodRow(String(localized: "Strength load"), String(localized: "Working sets weighted by proximity to failure. Tonnage remains a training statistic, not the load."))
                StatementRule()
                methodRow(String(localized: "Cardiovascular load"), String(localized: "Every minute counts by how far into your heart-rate reserve it went, rising steeply towards the top, with the resting heart rate of that week and a coefficient for your profile. Kern band data wins; workout-associated Health data fills only when the band trace is incomplete."))
                StatementRule()
                methodRow(String(localized: "Session load"), String(localized: "Your whole-session RPE × duration. Add it from any workout detail; missing ratings are never guessed."))
                StatementRule()
                methodRow(String(localized: "How comparison works"), String(localized: "Kern compares the last 7 days with an earlier, non-overlapping baseline: through today once you have trained today, through yesterday before that. A day whose training could not be measured leaves both windows while at least 5 of the 7 days and three quarters of the baseline are known; otherwise there is no comparison. For the first eight weeks, below usual starts under −25 % and well above over +44 % (Polar's thresholds on these windows) with usual up to +15 %; after that your own robust weekly variation sets the range, with well above starting between +15 % and +44 % and below usual no earlier than −10 %. A band changes only once the change clears its edge by 5 points. With fewer than 3 sessions in the baseline there is no band, and a baseline under the WHO weekly minimum reads at most above usual."))
                StatementRule()
                methodRow(String(localized: "Load and adaptation"), String(localized: "Relative load is descriptive. A verdict such as productive, maintaining or unproductive needs a clear performance trend: estimated one-rep max for strength or VO₂max within one consistent measurement method for cardiovascular training. Without one, the statement only describes the load."))
                if model.hrmaxMismatchCount > 0 {
                    StatementRule()
                    recomputeHistoryRow
                }
                StatementRule()
                methodRow(String(localized: "Sources"), "Edwards 1993 · Banister 1991 · Foster 2001 · Mujika & Padilla 2000 · Bosquet et al. 2013 · Meeusen et al. 2013 · WHO 2020 · Polar Training Load Pro 2025 · Pelland et al. 2024 · Robinson et al. 2024")
            }
        }
    }

    private func methodRow(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.kern(.subheadline, .semibold))
            Text(detail).font(.kern(.caption)).foregroundStyle(Statement.body)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 10)
    }

    /// Offered only when stored loads were priced with another HR maximum.
    private var recomputeHistoryRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Recalculate cardio history").font(.kern(.subheadline, .semibold))
            Text("\(model.hrmaxMismatchCount) stored sessions were priced with a different maximum heart rate. Recalculating uses your current one wherever the heart rate is still stored; sessions whose heart rate is gone keep their load.")
                .font(.kern(.caption)).foregroundStyle(Statement.body)
                .fixedSize(horizontal: false, vertical: true)
            Button { confirmRecompute = true } label: {
                if model.recomputingHistory { ProgressView() } else { Text("Recalculate") }
            }
            .buttonStyle(KernButtonStyle(kind: .secondary, compact: true))
            .disabled(model.recomputingHistory)
            .confirmationDialog("Recalculate cardio history", isPresented: $confirmRecompute, titleVisibility: .visible) {
                Button("Recalculate") { Task { await model.recomputeHistory(repo: repo) } }
                Button("Cancel", role: .cancel) {}
            }
        }
        .padding(.vertical, 10)
    }

    // MARK: - Words (the original's)

    private var strengthCaveat: String? {
        guard let lane = model.strength, let share = coverageShare(lane),
              share < TrainingLoad.trustedRatedShare else { return nil }
        return String(localized: "Only \(lane.measuredCount) of \(lane.possibleCount) sets carry an RPE, so most of this rests on the default weighting")
    }

    private var cardioCaveat: String? {
        guard let lane = model.cardio, lane.possibleCount > 0 else { return nil }
        if !model.cardioMeasured {
            return String(localized: "No usable heart-rate trace in this window, so cardiovascular load is not estimated")
        }
        guard let share = coverageShare(lane), share < TrainingLoad.trustedRatedShare else { return nil }
        return String(localized: "Only \(lane.measuredCount) of \(lane.possibleCount) sessions are complete; the measured total is a lower bound")
    }

    private var strengthFigure: String? {
        guard let lane = model.strength else { return nil }
        let raw = String(localized: "\(lane.sevenDayWorkingSets) working sets")
        let number = lane.sevenDayTotal.formatted(.number.precision(.fractionLength(1)))
        return "\(raw) · \(String(localized: "\(number) weighted sets"))"
    }

    private var cardioFigure: String? {
        guard let lane = model.cardio else { return nil }
        let effort = String(localized: "\(Int(lane.sevenDayTotal.rounded())) TRIMP")
        return lane.isLowerBound ? String(localized: "at least \(effort)") : effort
    }

    private var strengthEvidence: String? {
        guard let lane = model.strength else { return nil }
        if lane.reading?.guardState == .tooFewSessions {
            return String(localized: "Fewer than 3 sessions in the comparison window yet")
        }
        guard let reading = lane.reading, reading.band != nil else {
            return String(localized: "\(lane.measuredCount) of \(lane.possibleCount) working sets rated · comparison available after 21 complete days")
        }
        if reading.band == .below, reading.daysBelowUsual > 0 { return belowSinceText(reading.daysBelowUsual, through: reading.day) }
        return String(localized: "\(lane.measuredCount) of \(lane.possibleCount) working sets rated · compared only with your strength history")
    }

    private var cardioEvidence: String? {
        guard let lane = model.cardio else { return nil }
        if lane.reading?.guardState == .tooFewSessions {
            return String(localized: "Fewer than 3 sessions in the comparison window yet")
        }
        guard let reading = lane.reading, reading.band != nil else {
            return String(localized: "\(lane.measuredCount) of \(lane.possibleCount) sessions complete · comparison available after 21 complete days")
        }
        if reading.band == .below, reading.daysBelowUsual > 0 { return belowSinceText(reading.daysBelowUsual, through: reading.day) }
        return String(localized: "\(lane.measuredCount) of \(lane.possibleCount) sessions complete · compared only with your cardiovascular history")
    }

    private func belowSinceText(_ days: Int, through day: String) -> String {
        let since = WeeklyDigestEngine.addDays(day, -(days - 1))
        return String(localized: "Below your usual since \(StatusHistoryStrip.shortDate(since))")
    }

    private var provisionalNote: String? {
        guard model.strength?.reading?.band == nil, let reading = model.provisionalStrengthRing else { return nil }
        let amount: String
        switch reading.band {
        case .low: amount = String(localized: "Low")
        case .moderate: amount = String(localized: "Moderate")
        case .high: amount = String(localized: "High")
        case .veryHigh: amount = String(localized: "Very high")
        }
        return "\(amount) · \(String(localized: "provisional seven-day amount"))"
    }

    private func capNote(_ lane: TrainingLoadModel.Lane?) -> String? {
        guard lane?.reading?.guardState == .lowVolumeCap else { return nil }
        return String(localized: "Your usual training is below the WHO weekly minimum, so this reads at most “above usual”.")
    }

    private var currentMaturity: TrainingLoadMaturity {
        let values = [model.strength?.relative.maturity, model.cardio?.relative.maturity].compactMap { $0 }
        if values.contains(.immediate) { return .immediate }
        if values.contains(.earlyEstimate) { return .earlyEstimate }
        if values.contains(.baselineGrowing) { return .baselineGrowing }
        return values.isEmpty ? .immediate : .personalBaseline
    }

    private var maturitySymbol: String {
        switch currentMaturity {
        case .immediate: return "chart.bar.fill"
        case .earlyEstimate: return "sparkles"
        case .baselineGrowing: return "chart.line.uptrend.xyaxis"
        case .personalBaseline: return "person.crop.circle.badge.checkmark"
        }
    }

    private var maturityTitle: String {
        switch currentMaturity {
        case .immediate: return String(localized: "Current load")
        case .earlyEstimate: return String(localized: "Early estimate")
        case .baselineGrowing: return String(localized: "Baseline growing")
        case .personalBaseline: return String(localized: "Personal baseline")
        }
    }

    private var maturityDetail: String {
        switch currentMaturity {
        case .immediate:
            return String(localized: "Your measured load is available now. A first personal comparison appears after 21 complete days.")
        case .earlyEstimate:
            return String(localized: "The last 7 days are compared with the preceding 14. Treat this as an early estimate while your baseline grows.")
        case .baselineGrowing:
            return String(localized: "The last 7 days are compared with the preceding 28. Personal variation bands need eight complete weeks.")
        case .personalBaseline:
            return String(localized: "Your usual range is based on the robust variation in your own complete training weeks.")
        }
    }

    private func adaptationPresentation(_ reading: TrainingAdaptationReading?) -> (String, String, Color) {
        switch reading?.state ?? .notEnoughData {
        case .improving: return ("arrow.up.right", String(localized: "Productive development"), Statement.good)
        case .declining: return ("arrow.down.right", String(localized: "Performance trending down"), KernSoft.amber)
        case .stable: return ("equal", String(localized: "Performance stable"), Statement.vitals)
        case .unclear: return ("minus", String(localized: "No clear direction"), Statement.body)
        case .notEnoughData: return ("hourglass", String(localized: "Adaptation not assessable yet"), Statement.dim)
        }
    }

    private var recoverySummary: String {
        guard let reading = model.recovery, reading.state != .unknown else {
            return String(localized: "Too few nights with recovery data to judge yet.")
        }
        return reading.state == .strained
            ? String(localized: "Recovery signals were strained on \(reading.strainedNights) of \(reading.nightsRead) measured nights.")
            : String(localized: "Holding: a signal flagged on \(reading.strainedNights) of \(reading.nightsRead) nights.")
    }

    private func coverageShare(_ lane: TrainingLoadModel.Lane?) -> Double? {
        guard let lane, lane.possibleCount > 0 else { return nil }
        return Double(lane.measuredCount) / Double(lane.possibleCount)
    }

    private func comparisonText(_ value: Double) -> String {
        if value >= 15 { return String(localized: "Above your usual") }
        if value <= -15 { return String(localized: "Below your usual") }
        return String(localized: "About your usual")
    }

    private func sessionText(_ lane: TrainingLoadModel.Lane?) -> String {
        guard let lane, lane.measuredCount > 0 else { return "—" }
        return String(localized: "\(Int(lane.sevenDayTotal.rounded())) AU")
    }

    private func strengthCoverage(_ lane: TrainingLoadModel.Lane?) -> String {
        guard let lane, lane.possibleCount > 0 else {
            return String(localized: "No working sets in the last 7 days")
        }
        let rated = lane.measuredCount
        let total = lane.possibleCount
        if rated == total {
            return String(localized: "All \(total) working sets in the last 7 days carry an RPE")
        }
        if Double(rated) / Double(total) < TrainingLoad.trustedRatedShare {
            return String(localized: "Only \(rated) of \(total) working sets in the last 7 days carry an RPE, so most of the weighting is estimated")
        }
        return String(localized: "\(rated) of \(total) working sets in the last 7 days carry an RPE; the rest use your recent median when available")
    }

    private func cardioCoverage(_ lane: TrainingLoadModel.Lane?) -> String {
        guard let lane, lane.possibleCount > 0 else { return String(localized: "No cardiovascular sessions yet") }
        if lane.measuredCount < lane.possibleCount {
            return String(localized: "\(lane.measuredCount) of \(lane.possibleCount) sessions fully measured; partial days do not enter your comparison")
        }
        return String(localized: "All \(lane.possibleCount) sessions have enough heart-rate data")
    }

    private var sessionQuota: String? {
        guard let lane = model.session, lane.possibleCount > 0 else { return nil }
        return String(localized: "\(lane.measuredCount) of \(lane.possibleCount) sessions rated")
    }

    private func sessionCoverage(_ lane: TrainingLoadModel.Lane?) -> String {
        guard let lane, lane.possibleCount > 0 else { return String(localized: "Open a workout to add your first session rating") }
        return String(localized: "\(lane.measuredCount) of \(lane.possibleCount) sessions rated in the last 7 days")
    }

    // MARK: - What the two lanes say together

    private struct Advice {
        let symbol: String
        let color: Color
        let text: String
    }

    /// The page's one statement; the decision is `TrainingStatusModel.statement`, the words the original's.
    private var advice: Advice {
        switch model.statement {
        case .noHistory:
            return Advice(symbol: "hourglass", color: Statement.dim,
                          text: String(localized: "After two weeks of training this shows whether it is building, holding or too much."))
        case let .laneOnly(lane, verdict):
            return Advice(symbol: verdict.symbol, color: KernLoadColor.verdict(verdict),
                          text: sentence(for: verdict, lane: lane) + " "
                              + String(localized: "The other lane needs two more weeks of measured history."))
        case let .aligned(verdict):
            return Advice(symbol: verdict.symbol, color: KernLoadColor.verdict(verdict), text: sentence(for: verdict, lane: nil))
        case let .oneBehind(lane):
            return Advice(symbol: TrainingStatus.detraining.symbol, color: laneColor(lane),
                          text: lane == .strength
                            ? String(localized: "Your strength work is below your usual while your cardio holds steady.")
                            : String(localized: "Your cardio is below your usual while your strength work holds steady."))
        case let .split(low, high, severity):
            let text: String
            switch (low, severity) {
            case (.strength, .mild):
                text = String(localized: "Plenty of cardio, little strength: your endurance is carrying this block while your lifting loses ground.")
            case (.strength, .sharp):
                text = String(localized: "Much more cardio than usual while your strength work has fallen away. Bring the lifting back before the cardio goes higher.")
            case (.cardio, .mild):
                text = String(localized: "Plenty of strength work, little cardio: your lifting is carrying this block while your endurance loses ground.")
            case (.cardio, .sharp):
                text = String(localized: "Much more strength work than usual while your cardio has fallen away. Bring the cardio back before the lifting goes higher.")
            }
            return Advice(symbol: "arrow.left.arrow.right", color: laneColor(high), text: text)
        case let .excessive(lane, strained):
            let text: String
            if lane == .strength {
                text = strained
                    ? String(localized: "Much more strength work than usual, and your recovery is dropping. Take a few easier days before adding more.")
                    : String(localized: "Much more strength work than usual. Hold here until your usual level catches up.")
            } else {
                text = String(localized: "Much more cardio than usual. Hold here until your usual level catches up.")
            }
            return Advice(symbol: TrainingStatus.overreaching.symbol, color: KernLoadColor.status(.overreaching), text: text)
        case .bothExcessive:
            return Advice(symbol: TrainingStatus.overreaching.symbol, color: KernLoadColor.status(.overreaching),
                          text: String(localized: "Both lanes are well above your usual. Fine for a short block, but not both at once for long."))
        case let .spinning(lane, otherAlsoHigh):
            let text: String
            switch (lane, otherAlsoHigh) {
            case (.strength, true):
                text = String(localized: "Plenty of strength work without the lifts improving, and your cardio is well above your usual too. Decide which of the two to ease first.")
            case (.strength, false):
                text = String(localized: "Plenty of strength work, but your lifts are not improving. More volume will not fix that: look at sleep, recovery or the programme.")
            case (.cardio, true):
                text = String(localized: "Plenty of cardio without your endurance improving, and your strength work is well above your usual too. Decide which of the two to ease first.")
            case (.cardio, false):
                text = String(localized: "Plenty of cardio, but your endurance is not improving. More volume will not fix that: look at sleep, recovery or how the sessions are built.")
            }
            return Advice(symbol: TrainingStatus.unproductive.symbol, color: KernLoadColor.status(.unproductive), text: text)
        case .bothSpinning:
            return Advice(symbol: TrainingStatus.unproductive.symbol, color: KernLoadColor.status(.unproductive),
                          text: String(localized: "Both lanes are trained at or above your usual while performance falls in each. Ease the load and look at sleep and recovery before adding more."))
        case .strainedRecovery:
            return Advice(symbol: "moon.zzz.fill", color: KernLoadColor.status(.unproductive),
                          text: String(localized: "Your recovery signals flagged on several recent nights. Hold your load rather than raising it."))
        }
    }

    private func laneColor(_ lane: TrainingStatusModel.TrainingStatementLane) -> Color {
        let verdict = lane == .strength ? model.strengthVerdict : model.cardioVerdict
        return verdict.map(KernLoadColor.verdict) ?? Statement.dim
    }

    private func sentence(for verdict: LaneVerdict, lane: TrainingStatusModel.TrainingStatementLane?) -> String {
        switch verdict {
        case .status(.detraining):
            return String(localized: "You have been training well below your usual level. If this is not a planned break, restart with a few easy sessions.")
        case .status(.recovering):
            return String(localized: "A lighter stretch after a hard phase. Good timing to let strength and fitness settle.")
        case .status(.maintaining):
            return String(localized: "You are holding your level. To build, raise the load in small steps.")
        case .status(.productive):
            return model.recovery?.state == .holding
                ? String(localized: "Your build is working: load at or above your usual, and your recovery is keeping up.")
                : String(localized: "Your build is working: load at or above your usual, and it is paying off.")
        case .status(.unproductive):
            return lane == .cardio
                ? String(localized: "Plenty of cardio, but your endurance is not improving. More volume will not fix that: look at sleep, recovery or how the sessions are built.")
                : String(localized: "Plenty of strength work, but your lifts are not improving. More volume will not fix that: look at sleep, recovery or the programme.")
        case .status(.overreaching):
            return lane == .cardio
                ? String(localized: "Much more cardio than usual. Hold here until your usual level catches up.")
                : String(localized: "Much more strength work than usual. Hold here until your usual level catches up.")
        case .loadOnly(.below):
            return String(localized: "Less training than usual. Whether it costs fitness shows once there is performance data.")
        case .loadOnly(.usual):
            return String(localized: "Training at your usual level. Performance data will show whether it is building or holding.")
        case .loadOnly(.higher):
            return String(localized: "More training than usual. Whether it pays off shows once there is performance data.")
        case .loadOnly(.muchHigher):
            return String(localized: "Much more training than usual. Watch your recovery; whether it pays off shows once there is performance data.")
        }
    }
}

// MARK: - Parts

private enum KernLoadSheet: String, Identifiable {
    case adaptation, recovery, session, maturity, basis, method
    var id: String { rawValue }
    var title: String {
        switch self {
        case .adaptation: return String(localized: "Adaptation")
        case .recovery: return String(localized: "Recovery")
        case .session: return String(localized: "Session load")
        case .maturity: return String(localized: "Comparison")
        case .basis: return String(localized: "What it rests on")
        case .method: return String(localized: "What each number means")
        }
    }
}

/// The original's band and verdict colours, in Kern's palette. LOCAL PATCH (Kern 1.1.2): shared with Home's card.
enum KernLoadColor {
    static let falling = KernSoft.effort[1]

    static func lane(_ lane: TrainingLane) -> Color { lane == .strength ? Statement.energy : Statement.heart }

    static func band(_ band: RelativeLoadBand) -> Color {
        switch band {
        case .below: return Statement.sleep
        case .usual: return Statement.good
        case .higher: return Statement.vitals
        case .muchHigher: return KernSoft.amber
        }
    }

    static func status(_ status: TrainingStatus) -> Color {
        switch status {
        case .detraining, .recovering: return band(.below)
        case .maintaining: return band(.usual)
        case .productive: return band(.higher)
        case .unproductive: return Statement.energy
        case .overreaching: return band(.muchHigher)
        }
    }

    static func verdict(_ verdict: LaneVerdict) -> Color {
        switch verdict {
        case let .status(status): return self.status(status)
        case let .loadOnly(value): return band(value)
        }
    }
}

/// The seven-day total on a track, the usual range as a lighter stretch of it.
struct KernLoadRangeBar: View {
    let value: Double
    let usual: ClosedRange<Double>
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Statement.raised)
                Capsule().fill(color.opacity(0.28))
                    .frame(width: max(4, width * CGFloat(usual.upperBound - usual.lowerBound)))
                    .offset(x: width * CGFloat(usual.lowerBound))
                Capsule().fill(color).frame(width: max(10, width * CGFloat(min(1, value))))
            }
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }
}

/// Eight weeks of one lane's ratio against its usual; a touch reads out any day.
private struct KernLoadRatioChart: View {
    let points: [TrainingLoadModel.RatioPoint]

    @State private var lane = 0
    @State private var selection: Date?

    private static let floor = 0.4
    private static let ceiling = 1.8

    private struct Sample { let date: Date; let value: Double }

    private var samples: [Sample] {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        return points.compactMap { point in
            guard let date = parser.date(from: point.day),
                  let value = lane == 0 ? point.strength : point.cardio else { return nil }
            return Sample(date: date, value: value)
        }
    }

    private var tint: Color { lane == 0 ? Statement.energy : Statement.heart }

    private func clamped(_ value: Double) -> Double { min(max(value, Self.floor), Self.ceiling) }

    var body: some View {
        let samples = samples
        let focus: Sample? = selection.flatMap { selected in
            samples.min { abs($0.date.timeIntervalSince(selected)) < abs($1.date.timeIntervalSince(selected)) }
        } ?? samples.last
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                KernEyebrow(text: "Load against your usual")
                if let focus {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(verbatim: LoadScale.ratioText(focus.value)).font(.kern(.subheadline, .semibold))
                            .monospacedDigit().foregroundStyle(tint)
                        Text(focus.date, format: .dateTime.day().month(.abbreviated))
                            .font(.kern(.caption2)).foregroundStyle(Statement.dim)
                    }
                }
            }
            KernSegment(labels: [String(localized: "Strength"), String(localized: "Cardiovascular")],
                        selection: $lane, fill: true)
            if samples.isEmpty {
                Text("No comparison yet").font(.kern(.caption)).foregroundStyle(Statement.dim)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                chart(samples, focus: focus)
            }
        }
    }

    private func chart(_ samples: [Sample], focus: Sample?) -> some View {
        Chart {
            RuleMark(y: .value("Usual", 1.0))
                .foregroundStyle(Statement.dim.opacity(0.7))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            ForEach(Array(samples.enumerated()), id: \.offset) { _, sample in
                AreaMark(x: .value("Day", sample.date), yStart: .value("Floor", Self.floor),
                         yEnd: .value("Ratio", clamped(sample.value)))
                    .foregroundStyle(LinearGradient(colors: [tint.opacity(0.28), tint.opacity(0)],
                                                    startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
            }
            ForEach(Array(samples.enumerated()), id: \.offset) { _, sample in
                LineMark(x: .value("Day", sample.date), y: .value("Ratio", clamped(sample.value)))
                    .foregroundStyle(tint)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
            }
            if let focus {
                if selection != nil {
                    RuleMark(x: .value("Day", focus.date)).foregroundStyle(Statement.faint)
                }
                PointMark(x: .value("Day", focus.date), y: .value("Ratio", clamped(focus.value)))
                    .foregroundStyle(tint).symbolSize(60)
            }
        }
        .chartYScale(domain: Self.floor...Self.ceiling)
        .chartXScale(range: .plotDimension(startPadding: 4, endPadding: 12))
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0.5, 1.0, 1.5]) { value in
                AxisValueLabel {
                    if let ratio = value.as(Double.self) {
                        Text(verbatim: "\(ratio.formatted(.number.precision(.fractionLength(1))))×")
                            .font(.kern(.caption2)).foregroundStyle(Statement.dim)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .weekOfYear, count: 2)) { _ in
                AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                    .font(.kern(.caption2)).foregroundStyle(Statement.dim)
            }
        }
        .chartXSelection(value: $selection)
        .frame(height: 150)
        .accessibilityLabel("Load against your usual, last eight weeks")
    }
}

/// Eight weeks, one cell per week and lane, each in the band it had at the time.
private struct KernLoadHistoryStrip: View {
    let history: [TrainingStatusModel.WeeklyLoadBands]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            row(symbol: TrainingLane.strength.symbol, tint: Statement.energy, title: String(localized: "Strength")) { $0.strength }
            row(symbol: "heart.fill", tint: Statement.heart, title: String(localized: "Cardio")) { $0.cardio }
            HStack {
                if let first = history.first { Text(StatusHistoryStrip.shortDate(first.day)) }
                Spacer()
                Text("This week")
            }
            .font(.kern(.caption2)).foregroundStyle(Statement.dim)
            .padding(.leading, 26)
            HStack(spacing: 12) {
                ForEach([RelativeLoadBand.below, .usual, .higher, .muchHigher], id: \.self) { band in
                    HStack(spacing: 4) {
                        Circle().fill(KernLoadColor.band(band)).frame(width: 7, height: 7)
                        Text(band.label).font(.kern(.caption2)).foregroundStyle(Statement.dim).lineLimit(1)
                    }
                }
            }
            .minimumScaleFactor(0.7)
            .padding(.top, 4)
        }
    }

    private func row(symbol: String, tint: Color, title: String,
                     band: @escaping (TrainingStatusModel.WeeklyLoadBands) -> RelativeLoadBand?) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(tint)
                .frame(width: 22)
            ForEach(Array(history.enumerated()), id: \.offset) { index, week in
                cell(band(week), isCurrent: index == history.count - 1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(history.map { band($0)?.label ?? "—" }.joined(separator: ", ")))
    }

    private func cell(_ band: RelativeLoadBand?, isCurrent: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return ZStack {
            if let band {
                shape.fill(KernLoadColor.band(band))
                Image(systemName: band.symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(Statement.ground)
            } else {
                shape.fill(Statement.raised)
            }
        }
        .overlay(shape.strokeBorder(isCurrent ? Statement.text.opacity(0.7) : Color.clear, lineWidth: 1.5).padding(-2.5))
        .frame(maxWidth: .infinity, minHeight: 24, maxHeight: 24)
    }
}

/// How many evaluated lifts rise, stay unclear or fall, as a ring.
private struct KernLoadDirectionDonut: View {
    let rising: Int
    let unclear: Int
    let falling: Int

    var body: some View {
        let parts: [(String, Int, Color)] = [("Rising", rising, Statement.good), ("Unclear", unclear, Statement.dim.opacity(0.6)),
                                             ("Falling", falling, KernLoadColor.falling)]
        Chart(parts.filter { $0.1 > 0 }, id: \.0) { part in
            SectorMark(angle: .value("Lifts", part.1), innerRadius: .ratio(0.68), angularInset: 2)
                .cornerRadius(4)
                .foregroundStyle(part.2)
        }
        .chartLegend(.hidden)
        .overlay {
            VStack(spacing: 0) {
                Text(verbatim: "\(rising + unclear + falling)").font(.kern(size: 22, .semibold)).monospacedDigit()
                Text("lifts").font(.kern(.caption2)).foregroundStyle(Statement.dim)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Of the last nights, which were read and which flagged.
private struct KernLoadNightsMeter: View {
    let strained: Int
    let read: Int
    let total: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<max(total, 1), id: \.self) { index in
                Capsule()
                    .fill(index < strained ? KernSoft.amber : (index < read ? Statement.good : Statement.raised))
                    .frame(height: 8)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The original's "your usual" drawing: eight weeks against a band, the last one lit.
private struct KernLoadBandDrawing: View {
    let tint: Color
    private let weeks: [CGFloat] = [0.44, 0.52, 0.48, 0.6, 0.5, 0.56, 0.54, 0.74]
    private let band: ClosedRange<CGFloat> = 0.42...0.64

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    Color.clear.frame(height: h * (1 - band.upperBound))
                    Rectangle().fill(tint.opacity(0.16))
                        .overlay(alignment: .topLeading) {
                            Text("Your usual").font(.kern(.caption, .semibold)).padding(.horizontal, 6).padding(.top, 2)
                        }
                        .frame(height: h * (band.upperBound - band.lowerBound))
                    Color.clear.frame(height: h * band.lowerBound)
                }
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(weeks.indices, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(i == weeks.count - 1 ? tint : tint.opacity(0.42))
                            .frame(height: h * weeks[i])
                    }
                }
            }
        }
        .frame(height: 110)
        .accessibilityHidden(true)
    }
}
