import SwiftUI
import Combine
import StrandDesign
import StrandAnalytics
import WhoopStore

// LOCAL PATCH 216 (not upstream): the journal's analysis, "What works", as a Kern page. It replaces the
// original `InsightsView(showsJournalCard: false)` that `KernJournalView` opened in Kern's ground
// (`.kernForm()`). The answers are logged on the journal page itself, so this page holds only what they do:
// the ranked behaviour effects against Charge, HRV, Rest and resting HR, the personal experiment, what each
// activity costs the next morning, the relationships between the measures, the mood check-in and its links,
// and the caffeine log. The load is the original's (`InsightsView.shape`, the same reads and the same #833
// cache on the repository), and every control writes where the original's did (the experiment's
// `noop.experiment.*` defaults, `saveJournalAnswer`, `saveMood`, `CaffeineLogStore.shared`).
//
// With the coach on and set up, the coach-only duplicate-question review is back here as a card (it lived in
// the original journal card's edit mode, which the Kern journal page does not carry): the same request
// (`journalDuplicateReply`), the same cached reply and dismissals (the `journal.duplicateScan*` and
// `journal.dismissedDuplicatePairs` defaults the original card used), and the same merge into the catalog.

/// The journal analysis: what your answers do.
struct KernInsightsView: View {
    typealias Outcome = InsightsView.Outcome

    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var router: NavRouter
    @EnvironmentObject private var coach: AICoachEngine
    @Environment(\.scenePhase) private var scenePhase

    @StateObject private var catalog = JournalCatalogStore()

    @State private var outcome: Outcome = .recovery
    @AppStorage("noop.experiment.behaviour")    private var experimentBehaviour = ""
    @AppStorage("noop.experiment.outcome")      private var experimentOutcomeRaw = InsightsView.Outcome.recovery.rawValue
    @AppStorage("noop.experiment.startedDay")   private var experimentStartedDay = ""
    @AppStorage("noop.experiment.durationDays") private var experimentDurationDays = 14
    @AppStorage("noop.experiment.baselineDays") private var experimentBaselineDays = 14

    @State private var behaviours: [String: Set<String>] = [:]
    @State private var controls: [String: Set<String>] = [:]
    @State private var outcomeByKey: [String: [String: Double]] = [:]
    @State private var seriesByKey: [String: [(day: String, value: Double)]] = [:]
    @State private var numericJournalByKey: [String: [String: Double]] = [:]
    @State private var importedQuestions: [String] = []
    @State private var activityCosts: [ActivityCost] = []
    @State private var loaded = false
    @State private var ranked: [BehaviorEffect] = []
    @State private var relationships: [KernJARelationship] = []
    @State private var experimentCandidates: [String] = []
    @State private var experiment: KernJAExperiment?
    @State private var currentDayKey = Repository.localDayKey(Date())

    private static let outcomeKeys = ["recovery", "hrv", "sleep_performance", "rhr"]
    private static let lengths = [7, 14, 28]

    var body: some View {
        StatementScreen {
            StatementHeader(title: "What works", subtitle: "Patterns in your own data: association, not cause")
            if !loaded {
                StatementCard {
                    HStack(spacing: 10) {
                        ProgressView().tint(Statement.dim)
                        Text("Reading your journal and outcomes…").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    }
                    .frame(minHeight: 44)
                }
            } else {
                behaviourSection
                experimentSection
                activityCostSection
                relationshipsSection
            }
            KernJAMindSection()
            KernJACaffeineSection()
            if CoachFeaturePrefs.isEnabled && coach.isConfigured {
                KernJADuplicateReview(catalog: catalog, importedQuestions: importedQuestions, ready: loaded) {
                    Task { await load() }
                }
            }
            StatementSectionLabel(text: "Further")
            KernMoreList {
                Button { router.openInsightsHub() } label: {
                    KernMoreRow(icon: "wand.and.sparkles", color: Statement.accent, title: "What moves you",
                                detail: "Ranked, lag-aware: which habits move your Charge, and your alcohol and caffeine dose-response")
                }
            }
            .buttonStyle(.kernPlain)
        }
        .kernPage("What works")
        .task(id: "\(repo.refreshSeq)|\(currentDayKey)") { await load(allowCache: true) }
        .onChange(of: outcome) { _, _ in recomputeRanked() }
        .onChange(of: experimentBehaviour) { _, _ in recomputeExperiment() }
        .onChange(of: experimentOutcomeRaw) { _, _ in recomputeExperiment() }
        .onChange(of: experimentStartedDay) { _, _ in recomputeExperiment() }
        .onChange(of: experimentDurationDays) { _, _ in recomputeExperiment() }
        .onChange(of: experimentBaselineDays) { _, _ in recomputeExperiment() }
        .onAppear { refreshCurrentDayKey() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { refreshCurrentDayKey() } }
    }

    private func refreshCurrentDayKey() {
        let key = Repository.localDayKey(Date())
        if key != currentDayKey { currentDayKey = key }
    }

    // MARK: Load (the original's reads, shaping and cache)

    private func load(allowCache: Bool = false) async {
        if allowCache, repo.insightsLoadedSeq == repo.refreshSeq, repo.insightsLoadedDayKey == currentDayKey,
           let cached = repo.insightsCache {
            apply(cached)
            return
        }
        let imported = await repo.importedJournalEntries()
        let native = await repo.nativeJournalEntries()
        let mergedDays = repo.days
        var rawSeries: [String: [(day: String, value: Double)]] = [:]
        for key in Self.outcomeKeys {
            rawSeries[key] = await repo.series(key: key, source: "my-whoop").map { (day: $0.day, value: $0.value) }
        }
        let workouts = await repo.workoutRows()
        let shaped = await Task.detached(priority: .userInitiated) {
            InsightsView.shape(imported: imported, native: native, mergedDays: mergedDays,
                               rawSeries: rawSeries, workouts: workouts)
        }.value
        apply(shaped)
        repo.insightsCache = shaped
        repo.insightsLoadedSeq = repo.refreshSeq
        repo.insightsLoadedDayKey = currentDayKey
    }

    private func apply(_ c: InsightsLoadCache) {
        behaviours = c.behaviours
        controls = c.controls
        importedQuestions = c.importedQuestions
        outcomeByKey = c.outcomeByKey
        seriesByKey = c.seriesByKey
        numericJournalByKey = c.numericJournalByKey
        activityCosts = c.activityCosts
        loaded = true
        recomputeRanked()
        relationships = computeRelationships()
        recomputeExperiment()
    }

    private func recomputeRanked() {
        ranked = BehaviorInsights.rank(behaviors: behaviours, controls: controls,
                                       outcomeByDay: outcomeByKey[outcome.key] ?? [:], outcome: outcome.outcomeName)
    }

    // MARK: Behaviour effects

    @ViewBuilder private var behaviourSection: some View {
        StatementSectionLabel(text: "What moves your \(outcome.outcomeName.lowercased())")
        KernSegment(labels: Outcome.allCases.map(\.label), selection: outcomeIndex, fill: true)
        StatementCard {
            if behaviours.isEmpty {
                kernJANote("Log behaviours on the journal page. After a few days of answers, Kern ranks how each one moves your Charge, HRV and Rest. Importing a strap app export (which includes its journal) backfills history at once.")
            } else if ranked.isEmpty {
                kernJANote("Not enough overlap between your journal answers and \(outcome.outcomeName.lowercased()) to measure an effect yet. Keep logging. Effects need days both with and without each behaviour.")
            } else {
                ForEach(Array(ranked.enumerated()), id: \.offset) { index, effect in
                    if index > 0 { StatementRule() }
                    effectRow(effect)
                }
            }
        }
    }

    private var outcomeIndex: Binding<Int> {
        Binding(get: { Outcome.allCases.firstIndex(of: outcome) ?? 0 },
                set: { outcome = Outcome.allCases[max(0, min(Outcome.allCases.count - 1, $0))] })
    }

    private func effectRow(_ e: BehaviorEffect) -> some View {
        let good: Bool? = e.delta == 0 ? nil : (e.delta > 0) == outcome.higherIsBetter
        let tint = good == nil ? Statement.dim : (good == true ? Statement.good : Statement.heart)
        let sign = e.delta > 0 ? "+" : e.delta < 0 ? "−" : ""
        let value = e.pctChange.map { "\(sign)\(Int(abs($0).rounded()))%" }
            ?? sign + UnitFormatter.localizedMark(String(format: "%.1f", abs(e.delta)))
        return KernJAEffectRow(title: e.behavior,
                               note: e.significant ? "Clear pattern" : "Still exploring",
                               value: value, fraction: max(-1, min(1, e.cohensD / 0.8)), tint: tint) {
            VStack(alignment: .leading, spacing: 6) {
                Text(BehaviorInsights.sentence(e)).font(.kern(.footnote)).foregroundStyle(Statement.body)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text("With \(formatOutcome(e.meanWith, outcome)) · n = \(e.nWith)")
                    Spacer()
                    Text("Without \(formatOutcome(e.meanWithout, outcome)) · n = \(e.nWithout)")
                }
                .font(.kern(.caption)).monospacedDigit().foregroundStyle(Statement.dim)
                Text("Effect size \(UnitFormatter.effectSize(e.cohensD)), \(magnitudeWord(e.cohensD))\(e.significant ? ", statistically significant" : ", exploratory")")
                    .font(.kern(.caption)).foregroundStyle(Statement.faint)
            }
        }
    }

    // MARK: Personal experiment

    @ViewBuilder private var experimentSection: some View {
        StatementSectionLabel(text: "Personal experiment")
        StatementCard {
            if let snapshot = experiment {
                activeExperiment(snapshot)
            } else {
                experimentSetup
            }
        }
    }

    @ViewBuilder private var experimentSetup: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Run a clean personal test").font(.kern(.body, .semibold))
                Spacer(minLength: 8)
                KernJAPill(text: "Local only", color: Statement.dim)
            }
            Text("Pick one behaviour you log, one outcome, and a short window. Kern compares the days you log the behaviour against your behaviour-free days before the start.")
                .font(.kern(.subheadline)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
            if experimentCandidates.isEmpty {
                Text("Log at least one behaviour before starting an experiment.")
                    .font(.kern(.subheadline)).foregroundStyle(Statement.faint)
            } else {
                StatementRule()
                HStack {
                    Text("Behaviour").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    Spacer(minLength: 8)
                    Menu {
                        ForEach(experimentCandidates, id: \.self) { q in
                            Button { experimentBehaviour = q } label: { Text(verbatim: q) }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(verbatim: resolvedBehaviour ?? "").font(.kern(.subheadline, .semibold)).lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(Statement.accent)
                    }
                    .accessibilityLabel("Experiment behaviour")
                }
                .frame(minHeight: 40)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Outcome").font(.kern(.caption)).foregroundStyle(Statement.dim)
                    KernSegment(labels: Outcome.allCases.map(\.label), selection: experimentOutcomeIndex, fill: true)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Window").font(.kern(.caption)).foregroundStyle(Statement.dim)
                    KernSegment(labels: ["7 days", "14 days", "28 days"], selection: experimentLengthIndex, fill: true)
                }
                Button { startExperiment() } label: { Label("Start experiment", systemImage: "flask.fill") }
                    .buttonStyle(KernButtonStyle(kind: .primary))
                    .disabled(resolvedBehaviour == nil)
                    .padding(.top, 4)
            }
        }
        .padding(.vertical, 2)
    }

    private func activeExperiment(_ s: KernJAExperiment) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: s.behavior).font(.kern(.body, .semibold)).lineLimit(2)
                    Text("Started \(s.startDay) · testing \(s.outcome.outcomeName.lowercased())")
                        .font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
                Spacer(minLength: 8)
                KernJAPill(text: s.daysElapsed >= s.durationDays ? "Complete" : "Day \(s.daysElapsed) of \(s.durationDays)",
                           color: s.daysElapsed >= s.durationDays ? Statement.good : Statement.accent)
            }
            Text(experimentReading(s)).font(.kern(.subheadline)).foregroundStyle(Statement.body)
                .fixedSize(horizontal: false, vertical: true)
            KernTileRow {
                measure("Baseline", s.baselineMean.map { formatOutcome($0, s.outcome) } ?? "—",
                        "\(s.baselineCount) days without it", Statement.text)
                measure("Intervention", s.interventionMean.map { formatOutcome($0, s.outcome) } ?? "—",
                        "\(s.interventionCount) logged days", Statement.accent)
            }
            KernTileRow {
                measure("Change", formatDelta(s.delta, s.outcome),
                        s.delta == nil ? "needs baseline and logged days" : "vs behaviour-free baseline", deltaColor(s))
                measure("Compliance", "\(Int(s.compliance.rounded()))%", s.loggedToday ? "logged today" : "not logged today",
                        s.loggedToday ? Statement.good : Statement.energy)
            }
            VStack(alignment: .leading, spacing: 6) {
                KernBar(fraction: s.progress, color: Statement.accent)
                    .accessibilityLabel("Experiment progress")
                HStack {
                    Text("\(s.daysElapsed) of \(s.durationDays) days").font(.kern(.caption)).foregroundStyle(Statement.dim)
                    Spacer()
                    KernJAPill(text: s.confidenceLabel, color: s.confidenceColor)
                }
            }
            HStack(spacing: 8) {
                Button { Task { await markToday(true) } } label: { Label("Done today", systemImage: "checkmark.circle.fill") }
                    .buttonStyle(KernButtonStyle(kind: .primary, compact: true))
                    .disabled(s.loggedToday)
                Button { Task { await markToday(false) } } label: { Label("Skip today", systemImage: "xmark.circle") }
                    .buttonStyle(KernButtonStyle(kind: .secondary, compact: true))
                Button { experimentStartedDay = "" } label: { Label("End", systemImage: "stop.circle") }
                    .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.heart, compact: true))
                    .accessibilityHint("Ends the experiment plan. Journal and metric history stay untouched.")
            }
        }
        .padding(.vertical, 2)
    }

    private func measure(_ label: String, _ value: String, _ caption: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1)
            Text(value).font(.kern(size: 22, .semibold)).monospacedDigit().foregroundStyle(tint)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(caption).font(.kern(.caption)).foregroundStyle(Statement.faint).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Statement.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var resolvedBehaviour: String? {
        let saved = experimentBehaviour.trimmingCharacters(in: .whitespacesAndNewlines)
        if !saved.isEmpty, experimentCandidates.contains(saved) { return saved }
        return experimentCandidates.first
    }

    private var experimentOutcomeIndex: Binding<Int> {
        Binding(get: { Outcome.allCases.firstIndex(of: Outcome(rawValue: experimentOutcomeRaw) ?? .recovery) ?? 0 },
                set: { experimentOutcomeRaw = Outcome.allCases[max(0, min(Outcome.allCases.count - 1, $0))].rawValue })
    }

    private var experimentLengthIndex: Binding<Int> {
        Binding(get: { Self.lengths.firstIndex(of: experimentDurationDays) ?? 1 },
                set: { experimentDurationDays = Self.lengths[max(0, min(Self.lengths.count - 1, $0))] })
    }

    /// The original's `computeExperimentCandidates`: logged behaviours, then imported wordings, then the saved
    /// pick, without the catalog's hidden questions.
    private func recomputeExperiment() {
        let saved = experimentBehaviour.trimmingCharacters(in: .whitespacesAndNewlines)
        let hidden = Set(catalog.hiddenQuestions.map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
        let raw = behaviours.keys.sorted() + importedQuestions + (saved.isEmpty ? [] : [saved])
        var seen = Set<String>()
        var out: [String] = []
        for q in raw {
            let t = q.trimmingCharacters(in: .whitespaces)
            let key = t.lowercased()
            if !t.isEmpty, !hidden.contains(key), seen.insert(key).inserted { out.append(t) }
        }
        experimentCandidates = out
        experiment = computeExperiment()
    }

    private func computeExperiment() -> KernJAExperiment? {
        guard !experimentStartedDay.isEmpty, let outcome = Outcome(rawValue: experimentOutcomeRaw),
              let behavior = resolvedBehaviour else { return nil }
        let today = Repository.localDayKey(Date())
        let duration = max(1, experimentDurationDays)
        let logged = behaviours[behavior] ?? []
        guard let core = PersonalExperiment.snapshot(outcomeByDay: outcomeByKey[outcome.key] ?? [:],
                                                     loggedDays: logged,
                                                     controlDays: controls[behavior] ?? [],
                                                     startedDay: experimentStartedDay,
                                                     today: today,
                                                     durationDays: duration,
                                                     baselineWindowDays: experimentBaselineDays)
        else { return nil }
        return KernJAExperiment(behavior: behavior, outcome: outcome, startDay: experimentStartedDay,
                                durationDays: duration, daysElapsed: core.daysElapsed,
                                baselineMean: core.baselineMean, baselineCount: core.baselineCount,
                                interventionMean: core.interventionMean, interventionCount: core.interventionCount,
                                loggedToday: logged.contains(today), compliance: core.compliancePct)
    }

    private func startExperiment() {
        guard let behavior = resolvedBehaviour else { return }
        experimentBehaviour = behavior
        if !Self.lengths.contains(experimentDurationDays) { experimentDurationDays = 14 }
        if Outcome(rawValue: experimentOutcomeRaw) == nil { experimentOutcomeRaw = Outcome.recovery.rawValue }
        experimentBaselineDays = experimentDurationDays
        experimentStartedDay = Repository.localDayKey(Date())
    }

    private func markToday(_ yes: Bool) async {
        guard let behavior = experiment?.behavior else { return }
        await repo.saveJournalAnswer(day: Repository.localDayKey(Date()), question: behavior, answeredYes: yes)
        await load()
    }

    private func experimentReading(_ s: KernJAExperiment) -> String {
        guard let delta = s.delta else {
            return String(localized: "Collect a few logged intervention days before reading the effect. Baseline and imported metrics stay in place.")
        }
        if abs(delta) < 0.05 {
            return String(localized: "\(s.outcome.outcomeName) is flat against baseline on logged intervention days.")
        }
        let amount = formatDelta(abs(delta), s.outcome, sign: false)
        let movedGood = s.outcome.higherIsBetter ? delta > 0 : delta < 0
        return movedGood
            ? String(localized: "\(s.outcome.outcomeName) is \(amount) better than baseline on days you logged this behaviour.")
            : String(localized: "\(s.outcome.outcomeName) is \(amount) worse than baseline on days you logged this behaviour.")
    }

    private func deltaColor(_ s: KernJAExperiment) -> Color {
        guard let delta = s.delta, abs(delta) >= 0.05 else { return Statement.dim }
        return (s.outcome.higherIsBetter ? delta > 0 : delta < 0) ? Statement.good : Statement.heart
    }

    // MARK: Activity cost

    @ViewBuilder private var activityCostSection: some View {
        StatementSectionLabel(text: "What each activity costs your Charge")
        StatementCard {
            if activityCosts.isEmpty {
                kernJANote("Tag a few sessions of the same activity and Kern will learn its cost to your next morning.")
            } else {
                ForEach(Array(activityCosts.enumerated()), id: \.element.sport) { index, cost in
                    if index > 0 { StatementRule() }
                    costRow(cost)
                }
            }
        }
    }

    private func costRow(_ cost: ActivityCost) -> some View {
        let costing = cost.delta >= ActivityCostEngine.barelyMovesPoints
        let lifting = cost.delta <= -ActivityCostEngine.barelyMovesPoints
        let tint = costing ? Statement.heart : lifting ? Statement.good : Statement.dim
        return KernJAEffectRow(title: cost.sport,
                               note: "\(cost.n) sessions · next-morning Charge",
                               value: String(format: "%@%.0f", cost.delta >= 0 ? "−" : "+", abs(cost.delta)),
                               fraction: max(-1, min(1, -cost.delta / 20)), tint: tint) {
            VStack(alignment: .leading, spacing: 6) {
                Text(ForgeEffectWording.cost(cost)).font(.kern(.footnote)).foregroundStyle(Statement.body)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text("Next morning \(Int(cost.meanNextMorning.rounded()))")
                    Spacer()
                    Text("Rest days \(Int(cost.baselineMean.rounded()))")
                }
                .font(.kern(.caption)).monospacedDigit().foregroundStyle(Statement.dim)
                Text(cost.daysToBaseline.map { String(localized: "Back to baseline after \($0) days") }
                     ?? String(localized: "Not back to baseline within 7 days"))
                    .font(.kern(.caption)).foregroundStyle(Statement.faint)
                Text(cost.confidence == .solid ? "Solid: enough sessions" : "Still building: a few more sessions")
                    .font(.kern(.caption)).foregroundStyle(Statement.faint)
            }
        }
    }

    // MARK: Relationships between the measures

    @ViewBuilder private var relationshipsSection: some View {
        StatementSectionLabel(text: "How your measures move together")
        StatementCard {
            if relationships.isEmpty {
                kernJANote("Not enough overlapping history to correlate your measures yet.")
            } else {
                ForEach(Array(relationships.enumerated()), id: \.element.id) { index, rel in
                    if index > 0 { StatementRule() }
                    KernJAEffectRow(title: rel.title, note: rel.corr.pApprox < 0.05 ? "Clear pattern" : "Still exploring",
                                    value: UnitFormatter.correlation(rel.corr.r), fraction: rel.corr.r,
                                    tint: abs(rel.corr.r) >= 0.3 ? Statement.accent : Statement.dim) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(relationshipSentence(rel)).font(.kern(.footnote)).foregroundStyle(Statement.body)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(rel.blurb).font(.kern(.caption)).foregroundStyle(Statement.faint)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    /// The original's four pairings, on the same series.
    private func computeRelationships() -> [KernJARelationship] {
        func series(_ key: String) -> [(day: String, value: Double)] { seriesByKey[key] ?? [] }
        var out: [KernJARelationship] = []
        if let c = CorrelationEngine.pearson(CorrelationEngine.alignByDay(series("sleep_performance"), series("recovery"))) {
            out.append(.init(id: "sleep-rec", title: String(localized: "Rest ↔ Charge"),
                             blurb: String(localized: "How closely a good night tracks next-morning charge."), corr: c))
        }
        if let c = CorrelationEngine.pearson(CorrelationEngine.alignByDay(series("hrv"), series("recovery"))) {
            out.append(.init(id: "hrv-rec", title: String(localized: "HRV ↔ Charge"),
                             blurb: String(localized: "Heart-rate variability as the engine behind your charge score."), corr: c))
        }
        if let c = CorrelationEngine.pearson(CorrelationEngine.alignByDay(series("rhr"), series("recovery"))) {
            out.append(.init(id: "rhr-rec", title: String(localized: "Resting HR ↔ Charge"),
                             blurb: String(localized: "A lower resting heart rate usually means a higher charge."), corr: c))
        }
        if let c = CorrelationEngine.lagged(x: series("recovery"), y: series("recovery"), lagDays: 1) {
            out.append(.init(id: "rec-lag", title: String(localized: "Charge → Next-day charge"),
                             blurb: String(localized: "How much one day's charge carries into the next."), corr: c))
        }
        return out
    }

    private func relationshipSentence(_ rel: KernJARelationship) -> String {
        let r = rel.corr.r
        let strength: String = {
            switch abs(r) {
            case ..<0.1: return String(localized: "No")
            case ..<0.3: return String(localized: "A weak")
            case ..<0.5: return String(localized: "A moderate")
            case ..<0.7: return String(localized: "A strong")
            default: return String(localized: "A very strong")
            }
        }()
        let dir = r > 0 ? String(localized: "positive") : (r < 0 ? String(localized: "negative") : String(localized: "flat"))
        return String(localized: "\(strength) \(dir) relationship (r = \(String(format: "%.2f", r)), n = \(rel.corr.n)).")
    }

    // MARK: Formatting

    private func formatOutcome(_ v: Double, _ outcome: Outcome) -> String {
        switch outcome {
        case .recovery, .sleep: return "\(Int(v.rounded()))%"
        case .hrv: return "\(Int(v.rounded())) ms"
        case .rhr: return "\(Int(v.rounded())) bpm"
        }
    }

    private func formatDelta(_ delta: Double?, _ outcome: Outcome, sign: Bool = true) -> String {
        guard let delta else { return "—" }
        let prefix = sign ? (delta > 0 ? "+" : (delta < 0 ? "−" : "")) : ""
        let value = Int(abs(delta).rounded())
        switch outcome {
        case .recovery, .sleep: return "\(prefix)\(value)%"
        case .hrv: return "\(prefix)\(value) ms"
        case .rhr: return "\(prefix)\(value) bpm"
        }
    }

    private func magnitudeWord(_ d: Double) -> String {
        switch abs(d) {
        case ..<0.2: return String(localized: "negligible")
        case ..<0.5: return String(localized: "small")
        case ..<0.8: return String(localized: "moderate")
        default: return String(localized: "large")
        }
    }
}

// MARK: - Parts

@MainActor private func kernJANote(_ text: String) -> some View {
    Text(text).font(.kern(.subheadline)).foregroundStyle(Statement.dim)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
}

private struct KernJAPill: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text).font(.kern(.caption, .semibold)).foregroundStyle(color).lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.16), in: Capsule())
    }
}

private struct KernJARelationship: Identifiable {
    let id: String
    let title: String
    let blurb: String
    let corr: Correlation
}

private struct KernJAExperiment {
    let behavior: String
    let outcome: InsightsView.Outcome
    let startDay: String
    let durationDays: Int
    let daysElapsed: Int
    let baselineMean: Double?
    let baselineCount: Int
    let interventionMean: Double?
    let interventionCount: Int
    let loggedToday: Bool
    let compliance: Double

    var progress: Double { min(1, Double(daysElapsed) / Double(max(durationDays, 1))) }
    var delta: Double? {
        guard let interventionMean, let baselineMean else { return nil }
        return interventionMean - baselineMean
    }
    /// The original's `experimentConfidence`.
    private var paired: Int { min(baselineCount, interventionCount) }
    var confidenceLabel: String {
        if paired >= 10, compliance / 100 >= 0.65 { return String(localized: "Stronger signal") }
        if paired >= 5 { return String(localized: "Early signal") }
        return String(localized: "Low signal")
    }
    var confidenceColor: Color {
        if paired >= 10, compliance / 100 >= 0.65 { return Statement.good }
        if paired >= 5 { return Statement.accent }
        return Statement.energy
    }
}

/// One finding as a line: its name and how sure, a bar from the middle for direction and size, the figure.
/// A tap opens what it rests on (the Kern twin of `ForgeEffectRow`).
private struct KernJAEffectRow<Detail: View>: View {
    let title: String
    var note: String?
    let value: String
    let fraction: Double
    let tint: Color
    @ViewBuilder var detail: () -> Detail
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.snappy) { open.toggle() } } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.kern(.subheadline, .medium)).foregroundStyle(Statement.text)
                            .multilineTextAlignment(.leading)
                        if let note { Text(note).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1) }
                    }
                    Spacer(minLength: 6)
                    GeometryReader { proxy in
                        let half = proxy.size.width / 2
                        let length = half * CGFloat(min(1, abs(fraction)))
                        ZStack(alignment: .leading) {
                            Capsule().fill(Statement.raised)
                            Capsule().fill(tint).frame(width: max(length, 2))
                                .offset(x: fraction >= 0 ? half : half - length)
                        }
                    }
                    .frame(width: 64, height: 6)
                    .accessibilityHidden(true)
                    Text(value).font(.kern(.subheadline, .semibold)).monospacedDigit().foregroundStyle(tint)
                        .lineLimit(1).frame(minWidth: 48, alignment: .trailing)
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Statement.faint).accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.kernPlain)
            .accessibilityAddTraits(open ? .isSelected : [])
            if open { detail().padding(.bottom, 8).transition(.opacity) }
        }
    }
}

// MARK: - Mood (the original `MindSection`)

/// The daily mood check-in and what tracks it: the same `MoodStore` rows, the same gates (seven days, |r| at
/// least 0.3), the same neutral colour for every face.
private struct KernJAMindSection: View {
    @EnvironmentObject private var repo: Repository
    @State private var todayMood: Int?
    @State private var editing = false
    @State private var lines: [Line] = []
    @State private var moodDays = 0

    private struct Line: Identifiable {
        let id: String
        let text: String
        let caption: String
        let strength: Double
    }

    var body: some View {
        StatementSectionLabel(text: "Mood")
        StatementCard {
            if let mood = todayMood, !editing {
                HStack(spacing: 12) {
                    Text(MoodStore.face(for: mood)).font(.system(size: 26)).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Today's mood").font(.kern(.caption)).foregroundStyle(Statement.dim)
                        Text(MoodStore.label(for: mood)).font(.kern(.body, .semibold))
                    }
                    .accessibilityElement(children: .combine)
                    Spacer()
                    Button("Edit") { editing = true }
                        .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.accent)
                        .buttonStyle(.kernPlain).kernReach()
                        .accessibilityLabel("Edit today's mood")
                }
                .frame(minHeight: 44)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text("How's your mood today?").font(.kern(.body, .semibold))
                    HStack(spacing: 8) {
                        ForEach(Array(MoodStore.scale), id: \.self) { value in
                            let selected = todayMood == value
                            Button { select(value) } label: {
                                Text(MoodStore.face(for: value)).font(.system(size: 24))
                                    .frame(maxWidth: .infinity, minHeight: 46)
                                    .background(selected ? Statement.sleep.opacity(0.22) : Statement.raised,
                                                in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous)
                                        .strokeBorder(selected ? Statement.sleep : .clear, lineWidth: 1.5))
                            }
                            .buttonStyle(.kernPlain)
                            .accessibilityLabel("\(MoodStore.label(for: value)), mood \(value) of 5")
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            if !lines.isEmpty {
                StatementRule().padding(.vertical, 8)
                Text("What tracks your mood (\(moodDays) check-ins)").font(.kern(.caption)).foregroundStyle(Statement.dim)
                ForEach(lines) { line in
                    HStack(alignment: .top, spacing: 10) {
                        KernRing(fraction: line.strength, colors: KernSoft.sleep, diameter: 22, lineWidth: 3) { EmptyView() }
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(line.text).font(.kern(.subheadline)).fixedSize(horizontal: false, vertical: true)
                            Text(line.caption).font(.kern(.caption)).foregroundStyle(Statement.dim)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 8)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        KernSettingsNote(text: "Self-tracking, not a clinical assessment. If low mood persists, talk to a professional. You deserve support.")
            .task(id: repo.refreshSeq) { await load() }
    }

    private func select(_ value: Int) {
        todayMood = value
        editing = false
        Task {
            await repo.saveMood(day: Repository.localDayKey(Date()), value: value)
            await load()
        }
    }

    /// The original's load: mood against HRV, Charge and sleep duration from the merged days.
    private func load() async {
        let mood = await repo.moodSeries()
        let todayKey = Repository.localDayKey(Date())
        let todayValue = mood.last(where: { $0.day == todayKey }).map { Int($0.value.rounded()) }
        let days = repo.days
        func body(_ pick: (DailyMetric) -> Double?) -> [(day: String, value: Double)] {
            days.compactMap { d in pick(d).map { (day: d.day, value: $0) } }
        }
        let candidates: [(id: String, name: String, series: [(day: String, value: Double)])] = [
            ("mind-hrv", "HRV", body { $0.avgHrv }),
            ("mind-recovery", String(localized: "recovery"), body { $0.recovery }),
            ("mind-sleep", String(localized: "sleep duration"), body { $0.totalSleepMin })
        ]
        var built: [Line] = []
        if mood.count >= 7 {
            var scored: [(id: String, name: String, corr: Correlation)] = []
            for c in candidates {
                guard let corr = CorrelationEngine.pearson(CorrelationEngine.alignByDay(c.series, mood)),
                      corr.n >= 7, abs(corr.r) >= 0.3 else { continue }
                scored.append((c.id, c.name, corr))
            }
            built = scored.sorted { abs($0.corr.r) > abs($1.corr.r) }.prefix(3).map { item in
                let strength: String = abs(item.corr.r) < 0.5 ? String(localized: "Moderate")
                    : abs(item.corr.r) < 0.7 ? String(localized: "Strong") : String(localized: "Very strong")
                let text = item.corr.r > 0
                    ? String(localized: "Days with higher \(item.name) tend to be your better-mood days.")
                    : String(localized: "Days with higher \(item.name) tend to be your lower-mood days.")
                return Line(id: item.id, text: text,
                            caption: String(localized: "\(strength) link · r = \(String(format: "%+.2f", item.corr.r)) · n = \(item.corr.n) days"),
                            strength: min(1, abs(item.corr.r)))
            }
        }
        todayMood = todayValue
        moodDays = mood.count
        lines = built
    }
}

// MARK: - Caffeine (the original `CaffeineLogCard`)

/// Log an intake (time and an optional amount) and the rough "still active" estimate, with the optional
/// bedtime cutoff. The same shared store and the same `noop.caffeine.*` settings as the original card.
private struct KernJACaffeineSection: View {
    @ObservedObject private var store = CaffeineLogStore.shared
    @State private var tick = Date()
    private let ticker = Timer.publish(every: 60, on: .main, in: .common).autoconnect()
    @State private var mgDraft = ""
    @AppStorage(CaffeineLogCard.cutoffEnabledKey) private var cutoffEnabled = false
    @AppStorage(CaffeineLogCard.bedtimeMinutesKey) private var bedtimeMinutes = 23 * 60

    var body: some View {
        StatementSectionLabel(text: "Caffeine")
        StatementCard {
            active
            if cutoffEnabled, lateCount > 0 {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "moon.zzz").font(.kern(.footnote)).accessibilityHidden(true)
                    Text(lateCount == 1
                         ? String(localized: "A logged caffeine is past your bedtime cutoff. It may still be on board and keep you up. Just a timing heads-up.")
                         : String(localized: "\(lateCount) logged caffeines are past your bedtime cutoff. They may still be on board and keep you up. Just a timing heads-up."))
                        .font(.kern(.footnote)).fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Statement.energy)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Statement.energy.opacity(0.12), in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
                .padding(.top, 8)
                .accessibilityElement(children: .combine)
            }
            StatementRule().padding(.vertical, 8)
            HStack {
                TextField("Amount (optional)", text: $mgDraft)
                    .font(.kern(.body)).keyboardType(.numberPad)
                Text("mg").font(.kern(.footnote)).foregroundStyle(Statement.dim)
            }
            .frame(minHeight: 40)
            HStack(spacing: 6) {
                Text("Had it").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                Spacer(minLength: 4)
                ForEach([0, 1, 2, 3], id: \.self) { hours in
                    Button { log(hoursAgo: hours) } label: {
                        Text(hours == 0 ? "Now" : "\(hours)h ago").font(.kern(.footnote, .medium))
                            .foregroundStyle(Statement.text)
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(Statement.raised, in: Capsule())
                    }
                    .buttonStyle(.kernPlain)
                }
            }
            .padding(.bottom, 4)
            StatementRule().padding(.vertical, 6)
            KernSettingsToggle(title: "Cutoff before bed",
                               detail: "Warn me when I log caffeine too close to bedtime. A timing guide from your own bedtime, not a measurement.",
                               isOn: $cutoffEnabled)
            if cutoffEnabled {
                HStack {
                    Text("Bedtime").font(.kern(.subheadline))
                    Spacer()
                    DatePicker("", selection: bedtime, displayedComponents: .hourAndMinute).labelsHidden()
                        .accessibilityLabel("Bedtime")
                }
                .frame(minHeight: 44)
                Text("Stop caffeine after about \(timeLabel(CaffeineDecay.cutoffMinutesSinceMidnight(bedtimeMinutes: bedtimeMinutes))) to keep most of it cleared by \(timeLabel(bedtimeMinutes)).")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 4)
            }
            if !store.intakes.isEmpty {
                StatementRule().padding(.vertical, 6)
                Text("Logged today").font(.kern(.caption)).foregroundStyle(Statement.dim)
                ForEach(store.intakes) { intake in
                    HStack {
                        Text(intakeLabel(intake)).font(.kern(.subheadline)).monospacedDigit()
                        Spacer()
                        if intake.isImported {
                            Text("Apple Health").font(.kern(.caption)).foregroundStyle(Statement.dim)
                        } else {
                            Button { store.remove(intake.id) } label: {
                                Image(systemName: "minus.circle.fill").font(.system(size: 17)).foregroundStyle(Statement.heart)
                            }
                            .buttonStyle(.kernPlain).kernReach(10)
                            .accessibilityLabel("Remove caffeine intake at \(Self.time.string(from: intake.at))")
                        }
                    }
                    .frame(minHeight: 36)
                }
            }
        }
        KernSettingsNote(text: "A rough estimate from what you logged and a typical 5 to 6 hour half-life, not a measurement.")
            .onReceive(ticker) { tick = $0 }
    }

    @ViewBuilder private var active: some View {
        let _ = tick
        let est = store.estimate()
        if est.hasActive {
            VStack(alignment: .leading, spacing: 3) {
                Text(est.totalRemainingMg.map { String(localized: "About \(Int($0.rounded())) mg may still be active") }
                     ?? String(localized: "Caffeine may still be active"))
                    .font(.kern(.body, .semibold))
                Text(detail(est)).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)
        } else {
            Text(store.intakes.isEmpty ? "No caffeine logged. Log an intake to see an estimate."
                                       : "Estimated mostly cleared. Nothing logged is likely still active.")
                .font(.kern(.subheadline)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func detail(_ est: CaffeineActiveEstimate) -> String {
        let recent = est.hoursSinceMostRecentActive.map { hrs -> String in
            if hrs < 1 { return String(localized: "under an hour") }
            let r = Int(hrs.rounded())
            return r == 1 ? String(localized: "1 hour") : String(localized: "\(r) hours")
        }
        let count = est.activeIntakeCount
        switch (recent, count > 1) {
        case (let r?, true): return String(localized: "most recent intake about \(r) ago · \(count) intakes still in the estimate. Rough guide only, based on what you logged.")
        case (let r?, false): return String(localized: "most recent intake about \(r) ago. Rough guide only, based on what you logged.")
        case (nil, true): return String(localized: "\(count) intakes still in the estimate. Rough guide only, based on what you logged.")
        case (nil, false): return String(localized: "Rough guide only, based on what you logged.")
        }
    }

    private var lateCount: Int {
        store.intakes.filter { intake in
            let c = Calendar.current.dateComponents([.hour, .minute], from: intake.at)
            return CaffeineDecay.isPastCutoff(intakeMinutes: (c.hour ?? 0) * 60 + (c.minute ?? 0),
                                              bedtimeMinutes: bedtimeMinutes)
        }.count
    }

    private var bedtime: Binding<Date> {
        Binding(get: {
            var c = DateComponents()
            c.hour = bedtimeMinutes / 60
            c.minute = bedtimeMinutes % 60
            return Calendar.current.date(from: c) ?? Date()
        }, set: { date in
            let c = Calendar.current.dateComponents([.hour, .minute], from: date)
            bedtimeMinutes = min(max((c.hour ?? 23) * 60 + (c.minute ?? 0), 0), 24 * 60 - 1)
        })
    }

    private func log(hoursAgo: Int) {
        let mg = Double(mgDraft.trimmingCharacters(in: .whitespaces))
        let at = Calendar.current.date(byAdding: .hour, value: -hoursAgo, to: Date()) ?? Date()
        store.log(at: at, mg: mg)
        mgDraft = ""
        StrandHaptic.selection.play()
    }

    private func intakeLabel(_ intake: CaffeineIntake) -> String {
        let time = Self.time.string(from: intake.at)
        if let mg = intake.mg { return String(localized: "\(time) · \(Int(mg.rounded())) mg") }
        return String(localized: "\(time) · amount not logged")
    }

    private func timeLabel(_ minutes: Int) -> String {
        var c = DateComponents()
        c.hour = minutes / 60
        c.minute = minutes % 60
        return Self.time.string(from: Calendar.current.date(from: c) ?? Date())
    }

    private static var time: DateFormatter { AppClock.hourMinuteFormatter() }
}

// MARK: - Duplicate questions (coach only)

/// The coach-only review of journal questions that are one habit in several wordings (a WHOOP export can carry
/// several). The original journal card's review, with its request, cache, dismissals and merge; shown only
/// with the coach on and set up, and the request is made only when the wearer taps.
private struct KernJADuplicateReview: View {
    @ObservedObject var catalog: JournalCatalogStore
    let importedQuestions: [String]
    let ready: Bool
    let onChanged: () -> Void

    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var coach: AICoachEngine

    private enum ScanState: Equatable { case idle, running, done, failed }
    @State private var scan: ScanState = .idle
    @State private var candidates: [JournalMerge.Candidate] = []
    @State private var counts: [String: Int] = [:]
    @State private var targets: [String: String] = [:]
    @AppStorage("journal.dismissedDuplicatePairs") private var dismissedPairsRaw = ""
    @AppStorage("journal.duplicateScanFingerprint") private var scanFingerprint = ""
    @AppStorage("journal.duplicateScanReply") private var scanReply = ""

    private var dismissedPairs: Set<String> { Set(dismissedPairsRaw.split(separator: "\n").map(String.init)) }

    var body: some View {
        StatementSectionLabel(text: "Duplicate questions")
        StatementCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(scan == .idle
                     ? "A strap app export can carry several wordings for the same habit, which splits its history. Your coach model compares the wordings; no answers or dates are sent."
                     : "Your coach model grouped the wordings it takes for the same habit. Merging joins their history so an effect is ranked on all of it, and never deletes an answer; separate them again on the journal page at any time. Check each group before merging.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                switch scan {
                case .idle:
                    Button { Task { await loadDuplicates() } } label: {
                        Label("Find duplicate questions", systemImage: "arrow.triangle.merge")
                    }
                    .buttonStyle(KernButtonStyle(kind: .secondary, compact: true))
                    .disabled(!ready)
                case .running:
                    HStack(spacing: 8) {
                        ProgressView().tint(Statement.dim)
                        Text("Comparing your questions…").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    }
                    .frame(minHeight: 40)
                case .failed:
                    Text("The coach model could not be reached, so nothing was compared. Check the connection or your provider in Coach settings, then try again.")
                        .font(.kern(.subheadline)).foregroundStyle(Statement.energy).fixedSize(horizontal: false, vertical: true)
                    checkAgain
                case .done:
                    ForEach(candidates) { candidate in
                        StatementRule()
                        candidateBlock(candidate)
                    }
                    if candidates.isEmpty {
                        Text("Nothing left to review.").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    }
                    checkAgain
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var checkAgain: some View {
        Button { Task { await loadDuplicates(force: true) } } label: { Label("Check again", systemImage: "arrow.clockwise") }
            .buttonStyle(KernButtonStyle(kind: .secondary, compact: true))
            .disabled(scan == .running || !ready)
    }

    private func candidateBlock(_ candidate: JournalMerge.Candidate) -> some View {
        let kept = target(for: candidate)
        return VStack(alignment: .leading, spacing: 4) {
            ForEach(candidate.questions, id: \.self) { question in
                let isKept = question == kept
                Button { targets[candidate.id] = question } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: isKept ? "largecircle.fill.circle" : "circle").font(.kern(.footnote))
                            .foregroundStyle(isKept ? Statement.accent : Statement.faint)
                        Text(verbatim: question).font(.kern(.subheadline)).foregroundStyle(Statement.text)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Text("\(counts[question] ?? 0)").font(.kern(.caption)).monospacedDigit().foregroundStyle(Statement.dim)
                            .accessibilityLabel("\(counts[question] ?? 0) answers")
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                .accessibilityAddTraits(isKept ? [.isSelected] : [])
            }
            Text("Keeps: \(kept). Tap another wording to keep that one instead.")
                .font(.kern(.caption)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Merge") { merge(candidate, into: kept) }
                    .buttonStyle(KernButtonStyle(kind: .primary, compact: true))
                Button("Not the same") { dismiss(candidate) }
                    .buttonStyle(KernButtonStyle(kind: .secondary, compact: true))
            }
            .padding(.top, 6)
        }
        .padding(.vertical, 4)
    }

    private func target(for candidate: JournalMerge.Candidate) -> String {
        targets[candidate.id].flatMap { candidate.questions.contains($0) ? $0 : nil } ?? candidate.suggestedTarget
    }

    /// The original card's `loadDuplicates`: one request, or none when the catalog has not moved since the last.
    private func loadDuplicates(force: Bool = false) async {
        guard CoachFeaturePrefs.isEnabled, coach.isConfigured else { candidates = []; return }
        let answerCounts = await repo.journalQuestionCounts()
        let list = AICoachEngine.journalQuestionList(catalog.resolvedItems(imported: importedQuestions).map(\.canonical))
        counts = answerCounts
        let fingerprint = AICoachEngine.journalCatalogFingerprint(list)
        if list.count < 2 {
            candidates = []
            targets = [:]
            scanReply = ""
            scanFingerprint = fingerprint
            scan = .done
            return
        }
        if !force, fingerprint == scanFingerprint {
            if apply(scanReply, list: list) { return }
            scanFingerprint = ""
            scanReply = ""
        }
        candidates = []
        scan = .running
        guard let reply = await coach.journalDuplicateReply(for: list) else {
            scan = .failed
            return
        }
        guard apply(reply, list: list) else { return }
        scanReply = reply
        scanFingerprint = fingerprint
    }

    @discardableResult
    private func apply(_ reply: String, list: [String]) -> Bool {
        switch AICoachEngine.journalDuplicateReview(from: reply, questions: list, counts: counts, dismissed: dismissedPairs) {
        case let .candidates(found): candidates = found
        case .noDuplicates: candidates = []
        case .invalid:
            candidates = []
            scan = .failed
            return false
        }
        targets = targets.filter { id, _ in candidates.contains { $0.id == id } }
        scan = .done
        return true
    }

    private func merge(_ candidate: JournalMerge.Candidate, into target: String) {
        for question in candidate.questions where question != target {
            catalog.merge(question, into: target)
        }
        candidates.removeAll { $0.id == candidate.id }
        targets[candidate.id] = nil
        StrandHaptic.commit.play()
        repo.journalAliasesChanged()
        Task {
            counts = await repo.journalQuestionCounts()
            onChanged()
        }
    }

    private func dismiss(_ candidate: JournalMerge.Candidate) {
        var pairs = dismissedPairs
        for (i, a) in candidate.questions.enumerated() {
            for b in candidate.questions.dropFirst(i + 1) { pairs.insert(JournalMerge.pairKey(a, b)) }
        }
        dismissedPairsRaw = pairs.sorted().joined(separator: "\n")
        candidates.removeAll { $0.id == candidate.id }
        targets[candidate.id] = nil
    }
}
