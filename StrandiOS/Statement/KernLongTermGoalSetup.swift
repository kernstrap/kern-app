import SwiftUI
import WhoopStore
import StrandDesign
import StrandAnalytics

// LOCAL PATCH 216 (not upstream): setting a long-term goal and reviewing a goal the coach drafted, as Kern pages.
//
// `KernLongTermGoalSetupView` replaces `LongTermGoalSetupView` (Strand/Screens/Goals/LongTermGoalSetupView.swift)
// with its start packs (`LongTermStartPacksRow` / `LongTermStartPackSheet`, LongTermStartPacks.swift); the steps
// (area, template, value, weekly goal, preview), every suggestion (`LongTermGoalDraft`), the same-measure question,
// the goal limit, the pace gate with its reason and the commit are the original's. `KernCoachGoalSetupReviewView`
// replaces `CoachGoalSetupReviewView` (Strand/Screens/CoachGoalSetupReviewView.swift) with its routine editor; the
// checks and `CoachGoalSetupApplier` are the original's. Only the parts are Kern's. "Own goal" still opens the
// original guided flow (`CoachGoalOnboardingFlow`), in Kern's ground.

// MARK: - Long-term goal setup

struct KernLongTermGoalSetupView: View {
    var onDone: () -> Void = {}
    /// False when `onDone` closes the screen this one was pushed from (as the original).
    var dismissesItself = true
    /// Set when an AgeLess lever opens the setup (as the original).
    var prefill: AgeLessGoalPrefill? = nil

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var repo: Repository
    @ObservedObject private var goals = CoachGoalStore.shared
    @ObservedObject private var periodStore = PeriodGoalStore.shared
    @ObservedObject private var tracking = GoalTrackingStore.shared

    private enum Step: Int, CaseIterable { case area, template, value, weekly, preview }
    private typealias WeeklyChoice = LongTermGoalDraft.WeeklyChoice

    @State private var step: Step = .area
    @State private var area: GoalCatalogArea?
    @State private var template: GoalTemplate?
    @State private var sportIndex = 0
    @State private var target: Double = 0
    @State private var baseline: Double = 0
    @State private var countFromYearStart = true
    @State private var endDate = Date()
    @State private var hasDate = false
    @State private var targetDate = Date()
    @State private var openEnded = true
    @State private var fixedWeeks = 12
    @State private var weeklyOn = true
    @State private var weeklyTarget: Double = 3
    @State private var weeklyChoice: WeeklyChoice = .workouts
    @State private var title = ""
    @State private var autoTitle = ""
    @State private var motivation = ""
    @State private var riskReason = ""

    @State private var threshold: Double = 0
    @State private var band: Double = 1
    @State private var habitKey: String?
    @State private var habitWantsYes = true

    @State private var inputs = PeriodGoalInputs()
    @State private var series: [LongTermMetric: [GoalMilestones.Sample]] = [:]
    @State private var currentWeight: Double?
    @State private var loaded = false
    @State private var replaceCandidateId: UUID?
    @State private var replaceOffer: KernLTReplaceOffer?
    @State private var showLimit = false
    @State private var showRisk = false
    @StateObject private var journal = JournalCatalogStore()
    @State private var importedQuestions: [String] = []

    private var calendar: Calendar { TrainingPreferences.weekCalendar }
    private var now: Date { Date() }

    var body: some View {
        StatementScreen {
            StatementHeader(title: stepTitle, subtitle: stepSubtitle)
            progressDots
            switch step {
            case .area where prefill != nil: ProgressView().tint(Statement.accent).frame(maxWidth: .infinity, minHeight: 120)
            case .area: areaStep
            case .template: templateStep
            case .value: valueStep
            case .weekly: weeklyStep
            case .preview: previewStep
            }
            navigation
        }
        .tint(Statement.accent)
        .kernPage(String(localized: "New goal"))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }.foregroundStyle(Statement.accent)
            }
        }
        .task { await load() }
        .sheet(item: $replaceOffer) { offer in
            KernLTReplaceGoalSheet(existingTitle: goals.goal(id: offer.id)?.title,
                                   canKeepBoth: goals.hasRoom(),
                                   onReplace: { replaceOffer = nil; create(replacing: offer.id) },
                                   onKeepBoth: { replaceOffer = nil; create(replacing: nil) },
                                   onCancel: { replaceOffer = nil; replaceCandidateId = nil })
        }
        .alert("You're at the limit", isPresented: $showLimit) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Close or set aside a goal first, or raise the limit in the goal settings.")
        }
        .alert("This pace is faster than recommended", isPresented: $showRisk) {
            TextField("Why it's right for you", text: $riskReason)
            Button("Save anyway") { commitChecked(replacing: replaceCandidateId, acknowledging: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(safety?.warning ?? "")
        }
    }

    // MARK: Loading (the original's)

    private func load() async {
        guard !loaded else { return }
        loaded = true
        inputs = await tracking.loadFullPeriodInputs(repo: repo)
        importedQuestions = Array(Set(await repo.importedJournalEntries().map(\.question))).sorted()
        series = await tracking.loadLevelSeries(repo: repo, metrics: [.restingHr, .sleepHeartRate, .vo2max, .bodyFat,
                                                                      .leanMass, .waist, .sleepConsistency])
        let weights = await repo.weightDailyValues(days: GoalMeasure.weightWindowDays)
        currentWeight = weights.last { GoalMeasure.isPlausible($0.value, cfg: GoalMeasure.weightTrend) }?.value
        if let prefill { applyPrefill(prefill) }
    }

    private func applyPrefill(_ prefill: AgeLessGoalPrefill) {
        guard let item = GoalCatalog.template(prefill.template) else { return }
        area = item.area
        template = item
        sportIndex = 0
        suggest()
        let rhythm = item.shape == .consistency
        target = AgeLessGoalLink.target(prefill, goalCurrent: rhythm ? recentAgeLessPerWeek : currentLevel,
                                        step: rhythm ? perWeekStep.step : levelStep.step,
                                        range: rhythm ? perWeekStep.range : levelStep.range)
        suggestWeekly()
        step = .value
    }

    private var draft: LongTermGoalDraft {
        LongTermGoalDraft(template: template, sportIndex: sportIndex, target: target, baseline: baseline,
                          countFromYearStart: countFromYearStart, endDate: endDate, hasDate: hasDate,
                          targetDate: targetDate, openEnded: openEnded, fixedWeeks: fixedWeeks, weeklyOn: weeklyOn,
                          weeklyTarget: weeklyTarget, weeklyChoice: weeklyChoice, title: title, motivation: motivation,
                          threshold: threshold, band: band, habitKey: habitKey, habitWantsYes: habitWantsYes,
                          inputs: inputs, series: series, currentWeight: currentWeight,
                          profileWeightKg: ProfileStore.persistedWeightKg, now: now, calendar: calendar)
    }

    private func apply(_ d: LongTermGoalDraft) {
        target = d.target; baseline = d.baseline; endDate = d.endDate; hasDate = d.hasDate
        targetDate = d.targetDate; openEnded = d.openEnded; weeklyOn = d.weeklyOn; weeklyTarget = d.weeklyTarget
        weeklyChoice = d.weeklyChoice; title = d.title; threshold = d.threshold; band = d.band
        habitKey = d.habitKey; habitWantsYes = d.habitWantsYes
    }

    private var metric: LongTermMetric? { draft.metric }
    private var weeklyMetric: PeriodMetric? { draft.weeklyMetric }
    private var recentPerWeek: Double { draft.recentPerWeek }
    private var recentSessionsPerWeek: Double { draft.recentSessionsPerWeek }
    private var collectedSoFar: Double { draft.collectedSoFar }
    private var weeksToEnd: Double { draft.weeksToEnd }
    private var bestLast12Weeks: Double? { draft.bestLast12Weeks }
    private var currentLevel: Double? { draft.currentLevel }
    private var hasMeasuredStart: Bool { draft.hasMeasuredStart }
    private var levelStep: (step: Double, range: ClosedRange<Double>) { draft.levelStep }
    private var recentAgeLessPerWeek: Double? { draft.recentAgeLessPerWeek }
    private var hasLiftingLog: Bool { draft.hasLiftingLog }
    private var perWeekStep: (step: Double, range: ClosedRange<Double>) { draft.perWeekStep }
    private var safety: GoalSafetyGate.Assessment? { draft.safety }
    private func sumStep(_ value: Double) -> Double { draft.sumStep(value) }
    private func safeDate() -> Date { draft.safeDate() }
    private func suggest() { var d = draft; d.suggest(); apply(d) }
    private func resuggestSum() { var d = draft; d.resuggestSum(); apply(d) }
    private func suggestWeekly() { var d = draft; d.suggestWeekly(); apply(d) }

    // MARK: Creating (the original's)

    private func attemptCreate() {
        guard let template else { return }
        if let existing = draft.sameMeasureGoal(template, goals: goals, periods: periodStore) {
            replaceCandidateId = existing.id
            replaceOffer = KernLTReplaceOffer(id: existing.id)
        } else if !goals.hasRoom() {
            showLimit = true
        } else {
            create(replacing: nil)
        }
    }

    private func create(replacing: UUID?) {
        replaceCandidateId = replacing
        if safety?.requiresReason == true {
            showRisk = true
            return
        }
        commitChecked(replacing: replacing, acknowledging: false)
    }

    private func commitChecked(replacing: UUID?, acknowledging: Bool) {
        let ack: CoachGoal.RiskAcknowledgement? = acknowledging
            ? CoachGoalRisk.acknowledgement(verdict: safety?.verdict.rawValue ?? "veryAggressive", reason: riskReason)
            : nil
        guard draft.commit(goals: goals, periods: periodStore, replacing: replacing, acknowledgedRisk: ack) != nil
        else { return }
        StrandHaptic.commit.play()
        Task { await tracking.refresh(repo: repo) }
        onDone()
        if dismissesItself { dismiss() }
    }

    // MARK: Steps

    private var stepTitle: String {
        switch step {
        case .area: return String(localized: "What do you want to work on?")
        case .template: return String(localized: "Pick a goal")
        case .value:
            switch template?.shape {
            case .sum?, .best?, .target?: return String(localized: "How much, and by when?")
            default: return String(localized: "What are you aiming for?")
            }
        case .weekly: return String(localized: "Your weekly goal")
        case .preview: return String(localized: "This is your goal")
        }
    }

    private var stepSubtitle: String {
        switch step {
        case .area: return String(localized: "Every goal here is measured from your own data.")
        case .template: return String(localized: "Greyed goals say what they still need.")
        case .value: return String(localized: "Suggested from your recent weeks. Change anything.")
        case .weekly: return String(localized: "The week is where a long-term goal is made.")
        case .preview: return String(localized: "You can change it later.")
        }
    }

    private var progressDots: some View {
        HStack(spacing: 6) {
            ForEach(Step.allCases, id: \.rawValue) { s in
                Capsule().fill(s.rawValue <= step.rawValue ? Statement.accent : Statement.raised)
                    .frame(height: 4)
            }
        }
        .padding(.horizontal, 4)
        .accessibilityElement()
        .accessibilityLabel(Text("Step \(step.rawValue + 1) of \(Step.allCases.count)"))
    }

    private var areaStep: some View {
        let areas = GoalCatalogArea.allCases.filter { a in GoalCatalog.offered.contains { $0.area == a } }
        let weight = currentWeight ?? (ProfileStore.persistedWeightKg > 0 ? ProfileStore.persistedWeightKg : nil)
        let tints = [Statement.sleep, Statement.energy, Statement.good, Statement.vitals, Statement.accent, KernSoft.amber]
        return VStack(alignment: .leading, spacing: 14) {
            if loaded {
                KernLTStartPacksRow(packs: LongTermStartPack.packs(inputs: inputs, weight: weight)) {
                    onDone()
                    if dismissesItself { dismiss() }
                }
            }
            StatementSectionLabel(text: String(localized: "Areas"))
            StatementCard {
                ForEach(Array(areas.enumerated()), id: \.element.id) { index, a in
                    if index > 0 { StatementRule() }
                    Button {
                        area = a
                        template = nil
                        step = .template
                    } label: {
                        KernLTIconRow(symbol: a.icon, tint: tints[index % tints.count], title: a.title.localizedCatalogValue,
                                      note: GoalCatalog.offered.filter { $0.area == a }.prefix(2)
                                        .map { $0.title.localizedCatalogValue }.joined(separator: ", "))
                    }
                    .buttonStyle(.kernPlain)
                }
                StatementRule()
                NavigationLink {
                    KernCoachGoalOnboardingFlow(pushed: true)   // LOCAL PATCH 218: Kern's guided set-up
                } label: {
                    KernLTIconRow(symbol: "sparkles", tint: Statement.dim, title: String(localized: "Own goal"),
                                  note: String(localized: "Held without measuring it"))
                }
                .buttonStyle(.kernPlain)
            }
        }
    }

    private var templateStep: some View {
        StatementCard {
            let items = GoalCatalog.offered.filter { $0.area == area }
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let availability = GoalCatalog.availability(item.id, inputs: inputs, series: series,
                                                            hasWeight: currentWeight != nil || ProfileStore.persistedWeightKg > 0)
                if index > 0 { StatementRule() }
                Button {
                    guard availability == .available else { return }
                    template = item
                    sportIndex = 0
                    suggest()
                    step = .value
                } label: {
                    let note: String = {
                        if case .unavailable(let reason) = availability { return reason.localizedCatalogValue }
                        return item.blurb.localizedCatalogValue
                    }()
                    KernLTIconRow(symbol: item.icon, tint: Statement.accent, title: item.title.localizedCatalogValue,
                                  note: note, chevron: availability == .available)
                        .opacity(availability == .available ? 1 : 0.45)
                }
                .buttonStyle(.kernPlain)
            }
        }
    }

    @ViewBuilder
    private var valueStep: some View {
        if let template {
            VStack(alignment: .leading, spacing: 14) {
                if !template.sportChoices.isEmpty {
                    KernSegment(labels: template.sportChoices.map { $0.label.localizedCatalogValue },
                                selection: $sportIndex, fill: true)
                        .onChange(of: sportIndex) { _, _ in suggest() }
                }
                switch template.shape {
                case .sum: sumValue
                case .best: bestValue
                case .target: targetValue
                case .maintain: maintainValue
                case .consistency: rhythmValue
                case .average: averageValue
                }
            }
        }
    }

    private var sumValue: some View {
        StatementCard {
            if let metric {
                stepperRow(String(localized: "Target"), value: $target, step: sumStep(target), range: sumStep(0)...100_000_000,
                           text: LongTermFormat.value(target, metric))
                StatementRule()
                KernSettingsToggle(title: String(localized: "Count from the start of the year"), isOn: $countFromYearStart)
                    .onChange(of: countFromYearStart) { _, _ in resuggestSum(); suggestWeekly() }
                StatementRule()
                KernLTDateField(label: String(localized: "By"), selection: $endDate, from: now.addingTimeInterval(7 * 86_400))
                    .onChange(of: endDate) { _, _ in suggestWeekly() }
                StatementRule()
                VStack(alignment: .leading, spacing: 0) {
                    KernRow(label: String(localized: "So far"), value: LongTermFormat.value(collectedSoFar, metric))
                    KernRow(label: String(localized: "Your average"), value: String(localized: "\(LongTermFormat.value(recentPerWeek, metric))/week"))
                    let needed = draft.neededPerWeek  // LOCAL PATCH 222: the goal page's own figure
                    KernRow(label: String(localized: "Needed"), value: String(localized: "\(LongTermFormat.value(needed, metric))/week"))
                }
                if metric == .distanceTotal {
                    factLine(String(localized: "Only workouts with a distance count: from your phone, a watch or a file. A workout only the strap recorded has none."))
                }
            }
        }
    }

    private var bestValue: some View {
        StatementCard {
            stepperRow(String(localized: "Distance"), value: $target, step: 0.5, range: 1...200,
                       text: LongTermFormat.value(target, .longestDistance))
            HStack(spacing: 8) {
                ForEach([5.0, 10, 21.1, 42.2], id: \.self) { km in
                    Button(LongTermFormat.value(km, .longestDistance)) { target = km }
                        .buttonStyle(KernButtonStyle(kind: target == km ? .primary : .secondary, compact: true))
                }
            }
            .padding(.vertical, 6)
            factLine(String(localized: "Your longest in the last 12 weeks: \(bestLast12Weeks.map { LongTermFormat.value($0, .longestDistance) } ?? "–")"))
            if let best = bestLast12Weeks, best >= target {
                warning(String(localized: "You already managed this lately. Aim further?"), symbol: "exclamationmark.circle")
            }
            StatementRule().padding(.top, 8)
            if template?.id == .event {
                KernLTDateField(label: String(localized: "Race day"), selection: $targetDate, from: now.addingTimeInterval(14 * 86_400))
            } else {
                KernSettingsToggle(title: String(localized: "Reach it by a date"), isOn: $hasDate)
                if hasDate {
                    StatementRule()
                    KernLTDateField(label: String(localized: "By"), selection: $targetDate, from: now.addingTimeInterval(14 * 86_400))
                }
            }
        }
    }

    private var targetValue: some View {
        StatementCard {
            if let metric {
                if hasMeasuredStart {
                    KernRow(label: String(localized: "Start"), value: LongTermFormat.value(baseline, metric))
                } else {
                    stepperRow(String(localized: "Start"), value: $baseline, step: levelStep.step, range: levelStep.range,
                               text: LongTermFormat.value(baseline, metric))
                }
                StatementRule()
                stepperRow(String(localized: "Target"), value: $target, step: levelStep.step, range: levelStep.range,
                           text: LongTermFormat.value(target, metric))
                if metric == .weight {
                    factLine(currentWeight == nil ? String(localized: "No weigh-in yet: the start is from your profile.")
                                                  : String(localized: "Start from your weight trend."))
                } else if metric == .vo2max {
                    factLine(currentLevel == nil ? String(localized: "In ml/kg/min. No reading yet: set the start yourself.")
                                                 : String(localized: "In ml/kg/min, from your recent readings."))
                } else if metric == .restingHr {
                    factLine(String(localized: "Measured as the average of your last 28 nights. The goal counts as reached once that average holds at the target."))
                } else {
                    factLine(currentLevel == nil ? String(localized: "No reading yet: set the start yourself.")
                                                 : String(localized: "Start from your recent readings."))
                }
                StatementRule().padding(.top, 8)
                KernSettingsToggle(title: String(localized: "Reach it by a date"), isOn: $hasDate)
                    .onChange(of: hasDate) { _, on in if on { targetDate = safeDate() } }
                if hasDate {
                    StatementRule()
                    KernLTDateField(label: String(localized: "By"), selection: $targetDate, from: now.addingTimeInterval(14 * 86_400))
                    if let warning = safety?.warning {
                        self.warning(warning, symbol: "exclamationmark.triangle")
                    }
                } else {
                    factLine(String(localized: "Without a date the page shows your pace and when you reach the next mark."))
                }
            }
        }
    }

    private var maintainValue: some View {
        StatementCard {
            stepperRow(String(localized: "Weight"), value: $target, step: 0.5, range: 30...400,
                       text: LongTermFormat.value(target, .weight))
            StatementRule()
            stepperRow(String(localized: "Band"), value: $band, step: 0.5, range: 0.5...5,
                       text: String(localized: "± \(LongTermFormat.value(band, .weight))"))
            factLine(String(localized: "On track when four in five weigh-ins of the last four weeks are inside the band."))
        }
    }

    private var rhythmValue: some View {
        StatementCard {
            if let weeklyMetric {
                stepperRow(String(localized: "Per week"), value: $target, step: perWeekStep.step, range: perWeekStep.range,
                           text: LongTermFormat.perWeek(target, weeklyMetric))
                switch weeklyMetric {
                case .stepDays:
                    StatementRule()
                    stepperRow(String(localized: "Steps a day"), value: $threshold, step: 1_000, range: 2_000...30_000,
                               text: Int(threshold).formatted())
                case .sleepNights:
                    StatementRule()
                    stepperRow(String(localized: "Sleep a night"), value: $threshold, step: 0.25, range: 5...10,
                               text: LongTermFormat.hoursAndMinutes(threshold))
                case .habitDays:
                    StatementRule()
                    habitPicker
                case .workouts:
                    factLine(String(localized: "Your average lately: \(LongTermFormat.number(recentSessionsPerWeek)) a week"))
                default:
                    EmptyView()
                }
                StatementRule().padding(.top, 6)
                KernSettingsToggle(title: String(localized: "Keep it going without an end"), isOn: $openEnded)
                if openEnded {
                    factLine(String(localized: "Judged over a rolling 12 weeks from the first week on: on track from 80 % of weeks kept."))
                } else {
                    StatementRule()
                    Stepper(value: $fixedWeeks, in: 4...52) {
                        Text("For \(fixedWeeks) weeks").font(.kern(.body))
                    }
                    .padding(.vertical, 8)
                }
            }
        }
    }

    private var habitPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            let items = journal.resolvedItems(imported: importedQuestions)
            if items.isEmpty {
                factLine(String(localized: "Your journal has no habits yet. Add one in Journal first."))
            }
            HStack {
                Text("Habit").font(.kern(.body)).foregroundStyle(Statement.dim)
                Spacer(minLength: 8)
                Picker("Habit", selection: Binding(get: { habitKey ?? "" }, set: { habitKey = $0.isEmpty ? nil : $0; nameAfterHabit() })) {
                    Text("Choose").tag("")
                    ForEach(items) { item in Text(item.displayName ?? item.canonical).tag(item.canonical) }
                }
                .pickerStyle(.menu)
                .tint(Statement.accent)
            }
            .padding(.top, 6)
            KernSegment(labels: [String(localized: "Do it"), String(localized: "Avoid it")],
                        selection: Binding(get: { habitWantsYes ? 0 : 1 }, set: { habitWantsYes = $0 == 0 }), fill: true)
                .onChange(of: habitWantsYes) { _, _ in nameAfterHabit() }
                .padding(.bottom, 4)
        }
    }

    private func nameAfterHabit() {
        guard let template, template.id == .journalHabit else { return }
        let generic = template.title.localizedCatalogValue
        guard title.isEmpty || title == generic || title == autoTitle else { return }
        guard let key = habitKey else { title = generic; return }
        let name = journal.displayName(for: key)
        title = habitWantsYes ? String(localized: "Do: \(name)") : String(localized: "Avoid: \(name)")
        autoTitle = title
    }

    private var averageValue: some View {
        StatementCard {
            if let metric {
                stepperRow(metric == .paceAverage ? String(localized: "Pace") : String(localized: "Average"), value: $target,
                           step: levelStep.step, range: levelStep.range, text: LongTermFormat.value(target, metric))
                let last = metric == .paceAverage ? String(localized: "Your pace over the last 8 weeks")
                                                  : String(localized: "Your last 28 days")
                KernRow(label: last, value: currentLevel.map { LongTermFormat.value($0, metric) } ?? "–")
                if metric == .paceAverage {
                    factLine(String(localized: "Counts runs of 3 km or more: total time over total distance."))
                }
            }
        }
    }

    @ViewBuilder
    private var weeklyStep: some View {
        if let template {
            StatementCard {
                if let weekly = template.id.weeklyMetric {
                    factLine(String(localized: "This goal is measured by its weekly goal: \(LongTermFormat.perWeek(target, weekly)). Each week you keep counts."))
                } else if template.id == .sleepConsistency {
                    factLine(String(localized: "Regularity is judged night by night against the four nights before, so this goal needs no weekly goal."))
                } else {
                    KernSettingsToggle(title: String(localized: "Add a weekly goal"), isOn: $weeklyOn)
                    if weeklyOn {
                        StatementRule()
                        weeklyControls(template)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func weeklyControls(_ template: GoalTemplate) -> some View {
        switch template.id {
        case .distanceTotal, .timeTotal, .workoutsTotal:
            let weekly: PeriodMetric = template.id == .distanceTotal ? .distance
                : template.id == .timeTotal ? .trainingMinutes : .workouts
            stepperRow(String(localized: "This week"), value: $weeklyTarget, step: weekly == .trainingMinutes ? 10 : 1, range: 1...5_000,
                       text: LongTermFormat.perWeek(weeklyTarget, weekly))
            factLine(String(localized: "It follows the long-term goal: each new week gets what is still needed, never more than 10 % above your recent running weeks (20 % for other sports)."))
        case .stepsTotal:
            stepperRow(LongTermFormat.stepDaysLabel /* LOCAL PATCH 222 */, value: $weeklyTarget, step: 1, range: 1...7,
                       text: LongTermFormat.perWeek(weeklyTarget, .stepDays))
        case .stepsAverage:
            stepperRow(String(localized: "Step days"), value: $weeklyTarget, step: 1, range: 1...7,
                       text: String(localized: "\(LongTermFormat.number(weeklyTarget)) days from \(LongTermFormat.value(target, .stepsAverage)) steps"))
        case .longest, .event:
            stepperRow(String(localized: "Per week"), value: $weeklyTarget, step: 1, range: 1...300,
                       text: LongTermFormat.value(weeklyTarget, .distanceTotal))
        case .weightLose, .weightMaintain:
            KernSegment(labels: [String(localized: "Workouts"), String(localized: "Step days")],
                        selection: Binding(get: { weeklyChoice == .workouts ? 0 : 1 },
                                           set: { weeklyChoice = $0 == 0 ? .workouts : .stepDays }), fill: true)
                .onChange(of: weeklyChoice) { _, choice in weeklyTarget = choice == .workouts ? 3 : 5 }
                .padding(.vertical, 6)
            stepperRow(weeklyChoice == .workouts ? String(localized: "Workouts") : LongTermFormat.stepDaysLabel /* LOCAL PATCH 222 */,
                       value: $weeklyTarget, step: 1, range: 1...7,
                       text: LongTermFormat.number(weeklyTarget))
            factLine(String(localized: "Weight swings a kilo or two within a week, so the week counts what you do, not the scale."))
        case .weightGain, .leanMass:
            if hasLiftingLog {
                stepperRow(String(localized: "Working sets"), value: $weeklyTarget, step: 5, range: 5...300,
                           text: LongTermFormat.perWeek(weeklyTarget, .workingSets))
            } else {
                stepperRow(String(localized: "Workouts"), value: $weeklyTarget, step: 1, range: 1...14,
                           text: LongTermFormat.perWeek(weeklyTarget, .workouts))
            }
        case .bodyFat, .waist:
            stepperRow(String(localized: "Workouts"), value: $weeklyTarget, step: 1, range: 1...14,
                       text: LongTermFormat.perWeek(weeklyTarget, .workouts))
        case .vo2max, .restingHr, .sleepHeartRate:
            stepperRow(String(localized: "Zone 2+ minutes"), value: $weeklyTarget, step: 10, range: 30...1_200,
                       text: LongTermFormat.perWeek(weeklyTarget, .zoneMinutes))
            factLine(String(localized: "Time in zone 2 and above is what moves aerobic fitness. The WHO suggests 150 minutes a week."))
        case .sleepAverage:
            stepperRow(String(localized: "Nights"), value: $weeklyTarget, step: 1, range: 1...7,
                       text: String(localized: "\(LongTermFormat.number(weeklyTarget)) nights from \(LongTermFormat.hoursAndMinutes(max(5, target - 0.5)))"))
        case .hrvAverage, .recoveryAverage:
            stepperRow(String(localized: "Nights"), value: $weeklyTarget, step: 1, range: 1...7,
                       text: String(localized: "\(LongTermFormat.number(weeklyTarget)) nights from \(LongTermFormat.hoursAndMinutes(7))"))
            factLine(String(localized: "Nothing moves HRV and recovery as reliably as enough sleep, so the week counts nights of 7 hours or more."))
        case .paceAverage:
            stepperRow(String(localized: "Runs"), value: $weeklyTarget, step: 1, range: 1...14,
                       text: LongTermFormat.perWeek(weeklyTarget, .workouts))
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var previewStep: some View {
        if let template {
            VStack(alignment: .leading, spacing: 14) {
                StatementCard(lifted: true) {
                    HStack(spacing: 12) {
                        Image(systemName: template.icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(Statement.accent)
                            .frame(width: 40, height: 40)
                            .background(Statement.accent.opacity(0.18), in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title.isEmpty ? template.title.localizedCatalogValue : title)
                                .font(.kern(.body, .semibold)).foregroundStyle(Statement.text)
                            Label("Starting", systemImage: "hourglass").font(.kern(.caption)).foregroundStyle(Statement.dim)
                        }
                        Spacer(minLength: 0)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: previewValue).font(.kern(size: 40, .medium)).tracking(-0.5).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.6)
                        if let previewCaption {
                            Text(verbatim: previewCaption).font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                        }
                    }
                    .padding(.top, 14)
                }
                StatementCard {
                    TextField("Name", text: $title).font(.kern(.body)).frame(minHeight: 44)
                    StatementRule()
                    TextField("Why it matters to you (optional, stays on this device)", text: $motivation, axis: .vertical)
                        .lineLimit(1...3).font(.kern(.body)).padding(.vertical, 12)
                }
                Button { attemptCreate() } label: { Text("Set goal") }
                    .buttonStyle(KernButtonStyle())
            }
        }
    }

    private var previewValue: String {
        guard let template, let metric else { return "" }
        switch template.shape {
        case .best: return LongTermFormat.value(target, .longestDistance)
        case .consistency: return template.id.weeklyMetric.map { LongTermFormat.perWeek(target, $0) } ?? ""
        case .maintain: return String(localized: "\(LongTermFormat.value(target, metric)) ± \(LongTermFormat.value(band, metric))")
        case .sum, .target, .average: return LongTermFormat.value(target, metric)
        }
    }

    private var previewCaption: String? {
        guard let template else { return nil }
        switch template.shape {
        case .sum: return String(localized: "by \(LongTermFormat.shortDate(endDate))")
        case .best, .target:
            if hasDate { return String(localized: "by \(LongTermFormat.shortDate(targetDate))") }
            return metric == .vo2max ? "ml/kg/min" : nil
        case .consistency: return LongTermFormat.dayBar(template.id.weeklyMetric ?? .workouts, threshold: threshold)
        case .average: return String(localized: "target, as a 28-day average")
        case .maintain: return nil
        }
    }

    // MARK: Parts

    @ViewBuilder
    private var navigation: some View {
        if step != .area {
            HStack(spacing: 10) {
                Button("Back") {
                    if prefill != nil, step == .value { dismiss() }
                    else if let previous = Step(rawValue: step.rawValue - 1) { step = previous }
                }
                .buttonStyle(KernButtonStyle(kind: .secondary))
                if step == .value || step == .weekly {
                    Button("Next") {
                        if let next = Step(rawValue: step.rawValue + 1) { step = next }
                    }
                    .buttonStyle(KernButtonStyle())
                    .disabled(target <= 0 || (template?.id == .journalHabit && habitKey == nil))
                }
            }
            .padding(.top, 4)
        }
    }

    private func stepperRow(_ label: String, value: Binding<Double>, step: Double,
                            range: ClosedRange<Double>, text: String) -> some View {
        Stepper(value: value, in: range, step: step) {
            VStack(alignment: .leading, spacing: 0) {
                Text(label).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                Text(verbatim: text).font(.kern(.title3, .semibold)).monospacedDigit().foregroundStyle(Statement.text)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .padding(.vertical, 6)
    }

    private func factLine(_ text: String) -> some View {
        Text(verbatim: text).font(.kern(.footnote)).foregroundStyle(Statement.dim)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 4)
    }

    private func warning(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol).font(.kern(.footnote)).foregroundStyle(Statement.energy)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 4)
    }
}

// MARK: - Long-term setup parts

/// A row with a tinted icon square, a name and a grey line under it.
private struct KernLTIconRow: View {
    let symbol: String
    let tint: Color
    let title: String
    var note: String?
    var chevron = true

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.text)
                    .multilineTextAlignment(.leading)
                if let note, !note.isEmpty {
                    Text(note).font(.kern(.caption)).foregroundStyle(Statement.dim)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if chevron {
                Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.faint)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// A date row whose calendar rises from the bottom, as the original's `GoalDateField`.
private struct KernLTDateField: View {
    let label: String
    @Binding var selection: Date
    let from: Date
    @State private var open = false

    var body: some View {
        HStack {
            Text(label).font(.kern(.body)).foregroundStyle(Statement.text)
            Spacer()
            Button { open = true } label: {
                Text(selection, format: .dateTime.day().month(.abbreviated).year())
                    .font(.kern(.subheadline, .semibold)).monospacedDigit().foregroundStyle(Statement.accent)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Statement.raised, in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
            }
            .buttonStyle(.kernPlain)
        }
        .frame(minHeight: 50)
        .sheet(isPresented: $open) {
            VStack(spacing: 12) {
                DatePicker("", selection: $selection, in: from..., displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .tint(Statement.accent)
                Button { open = false } label: { Text("Done") }
                    .buttonStyle(KernButtonStyle())
            }
            .padding(20)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Statement.ground.ignoresSafeArea())
            .environment(\.colorScheme, .dark)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }
}

private struct KernLTReplaceOffer: Identifiable {
    let id: UUID
}

/// The question before a second goal that measures the same thing (the original's `ReplaceGoalSheet`).
private struct KernLTReplaceGoalSheet: View {
    let existingTitle: String?
    let canKeepBoth: Bool
    let onReplace: () -> Void
    let onKeepBoth: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Replace your existing goal?").font(.kern(size: 22, .medium)).foregroundStyle(Statement.text)
            Group {
                if let existingTitle {
                    Text("“\(existingTitle)” measures the same kind of thing. Replacing it closes that goal but keeps its history.")
                } else {
                    Text("A goal of this type is already active. Replacing it closes the old goal but keeps its history.")
                }
            }
            .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
            .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 10) {
                if canKeepBoth {
                    Button("Keep both", action: onKeepBoth).buttonStyle(KernButtonStyle())
                }
                Button("Replace it", action: onReplace).buttonStyle(KernButtonStyle(kind: .secondary))
                Button(action: onCancel) {
                    Text("Cancel").font(.kern(.body)).foregroundStyle(Statement.dim)
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
            }
        }
        .padding(24)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Statement.ground.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .presentationDetents([.height(340)])
        .presentationDragIndicator(.visible)
    }
}

/// The start packs as a row of panes above the areas (the original's `LongTermStartPacksRow`).
private struct KernLTStartPacksRow: View {
    let packs: [LongTermStartPack]
    var onAdded: () -> Void = {}
    @State private var open: LongTermStartPack?

    var body: some View {
        if !packs.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                StatementSectionLabel(text: String(localized: "Start packs"))
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(packs) { pack in
                            Button { open = pack } label: { card(pack) }.buttonStyle(.kernPlain)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            .sheet(item: $open) { pack in KernLTStartPackSheet(pack: pack, onAdded: onAdded) }
        }
    }

    private func card(_ pack: LongTermStartPack) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(pack.title, systemImage: pack.icon).font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.text)
            Text(verbatim: LongTermStartPackSheet.goalLine(pack.goal))
                .font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1)
            ForEach(pack.extraWeekly) { goal in
                Text(GoalFormat.title(goal)).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1)
            }
            Spacer(minLength: 0)
            Text("Look").font(.kern(.caption, .semibold)).foregroundStyle(Statement.accent)
        }
        .frame(width: 210, height: 124, alignment: .topLeading)
        .padding(14)
        .kernPane(cornerRadius: KernRadius.medium)
    }
}

/// One start pack: its long-term goal and the weekly goals that come with it (the original's
/// `LongTermStartPackSheet`, with its `add()`).
private struct KernLTStartPackSheet: View {
    let pack: LongTermStartPack
    var onAdded: () -> Void = {}

    @EnvironmentObject private var repo: Repository
    @ObservedObject private var goals = CoachGoalStore.shared
    @ObservedObject private var periodStore = PeriodGoalStore.shared
    @ObservedObject private var tracking = GoalTrackingStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<UUID> = []
    @State private var message: String?

    private var sameGoal: CoachGoal? {
        goals.activeGoal(measuringLike: pack.goal, weeklyMetric: GoalCatalog.template(for: pack.goal)?.id.weeklyMetric)
    }

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: pack.title, subtitle: "")
                StatementSectionLabel(text: String(localized: "Long-term goal"))
                StatementCard {
                    KernRow(label: pack.goal.title, value: LongTermStartPackSheet.goalLine(pack.goal))
                    if let same = sameGoal {
                        Text("“\(same.title)” already measures this.")
                            .font(.kern(.caption)).foregroundStyle(Statement.energy).padding(.bottom, 6)
                    }
                }
                StatementSectionLabel(text: String(localized: "Every week"))
                StatementCard {
                    if let measuring = pack.measuringWeekly {
                        KernRow(label: GoalFormat.title(measuring)) {
                            Text("Measures the goal").font(.kern(.caption)).foregroundStyle(Statement.dim)
                        }
                        if !pack.extraWeekly.isEmpty { StatementRule() }
                    }
                    ForEach(Array(pack.extraWeekly.enumerated()), id: \.element.id) { index, goal in
                        if index > 0 { StatementRule() }
                        KernSettingsToggle(title: GoalFormat.title(goal),
                                           detail: periodStore.canAdd(goal) != nil ? String(localized: "Already a goal") : nil,
                                           isOn: Binding(get: { chosen.contains(goal.id) },
                                                         set: { if $0 { chosen.insert(goal.id) } else { chosen.remove(goal.id) } }))
                    }
                }
                KernSettingsNote(text: String(localized: "Values are read from your last weeks. You can change each goal later."))
                if let message { KernSettingsNote(text: message, color: Statement.heart) }
            }
            .kernPage(pack.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Statement.accent)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { add() }.disabled(sameGoal != nil).foregroundStyle(Statement.accent)
                }
            }
            .onAppear { chosen = Set(pack.extraWeekly.filter { periodStore.canAdd($0) == nil }.map(\.id)) }
        }
        .environment(\.colorScheme, .dark)
        .presentationDetents([.medium, .large])
    }

    private func add() {
        guard goals.hasRoom() else {
            message = String(localized: "Close or set aside a goal first, or raise the limit in the goal settings.")
            return
        }
        let today = Repository.localDayKey(Date())
        var goal = pack.goal
        if let measuring = pack.measuringWeekly {
            switch periodStore.canAdd(measuring) {
            case nil:
                periodStore.commit(measuring, today: today)
            case .duplicate(let existingId)?:
                periodStore.link(existingId, to: goal.id)
                goal.measure?.weeklyGoalId = existingId
            case .limitReached?:
                message = String(localized: "You have reached your limit of \(GoalPrefs.periodLimit) weekly and monthly goals.")
                return
            }
        }
        for weekly in pack.extraWeekly where chosen.contains(weekly.id) {
            switch periodStore.canAdd(weekly) {
            case nil: periodStore.commit(weekly, today: today)
            case .duplicate(let existingId)?:
                if periodStore.goal(id: existingId)?.parentGoalId == nil { periodStore.link(existingId, to: goal.id) }
            case .limitReached?: break
            }
        }
        goals.commit(goal)
        StrandHaptic.commit.play()
        Task { await tracking.refresh(repo: repo) }
        onAdded()
        dismiss()
    }
}

// MARK: - A goal the coach drafted

struct KernCoachGoalSetupReviewView: View {
    let proposalId: UUID
    var onFinish: () -> Void = {}

    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var proposals = CoachGoalSetupProposalStore.shared
    @ObservedObject private var goals = CoachGoalStore.shared
    @ObservedObject private var actions = GoalActionStore.shared
    @ObservedObject private var tracking = GoalTrackingStore.shared

    @State private var goalDraft: CoachGoalSetupProposal.GoalDraft?
    @State private var routines: [CoachGoalSetupProposal.RoutineDraft] = []
    @State private var selectedRoutineIds: Set<UUID> = []
    @State private var periodGoals: [PeriodGoal] = []
    @State private var selectedPeriodGoalIds: Set<UUID> = []
    @State private var includeGoal = true
    @State private var rationale = ""
    @State private var editingRoutine: UUID?
    @State private var replaceCandidateId: UUID?
    @State private var showReplaceConfirm = false
    @State private var showRiskReason = false
    @State private var riskReason = ""
    @State private var errorMessage: String?
    @State private var loaded = false
    @State private var showWhy = false

    private var safety: GoalSafetyGate.Assessment? {
        // A plain read, never `ProfileStore()` in a body (the original's note, #goal-journey-freeze).
        goalDraft.map { GoalSafetyGate.assess(goal: $0.goal, bodyWeightKg: ProfileStore.persistedWeightKg) }
    }

    private var volume: GoalVolumeGate.Assessment? {
        goalDraft.map { GoalVolumeGate.assess(draft: $0.goal, against: goals.activeGoals,
                                              excludingId: $0.editingId) }
    }

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: periodGoals.isEmpty ? String(localized: "Review goal & routines")
                                                           : String(localized: "Review coach draft"),
                                subtitle: String(localized: "Nothing here is active until you confirm. Goal outcomes remain separate from routine completion."))
                if !rationale.isEmpty {
                    StatementSectionLabel(text: String(localized: "Coach's reasoning"))
                    StatementCard {
                        Text(rationale).font(.kern(.subheadline)).foregroundStyle(Statement.body)
                            .fixedSize(horizontal: false, vertical: true).padding(.vertical, 4)
                    }
                }
                if goalDraft != nil { goalSection }
                if !routines.isEmpty { routinesSection }
                if !periodGoals.isEmpty { periodGoalsSection }
                Button("Apply selection", action: attemptApply)
                    .buttonStyle(KernButtonStyle())
                    .disabled(!hasSelection)
                    .padding(.top, 4)
                Button(role: .destructive, action: decline) { Text("Decline draft") }
                    .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.heart))
            }
            .tint(Statement.accent)
            .kernPage(String(localized: "Coach draft"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Later") { dismiss() }.foregroundStyle(Statement.accent)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply selection", action: attemptApply).disabled(!hasSelection).foregroundStyle(Statement.accent)
                }
            }
            .onAppear(perform: load)
            .sheet(item: editingRoutineBinding) { id in
                if let draft = routines.first(where: { $0.id == id.id }) {
                    KernCoachRoutineDraftEditor(draft: draft, availableGoals: availableGoals) { changed in
                        if let index = routines.firstIndex(where: { $0.id == changed.id }) {
                            routines[index] = changed
                        }
                    }
                }
            }
            .confirmationDialog("Replace your existing goal?", isPresented: $showReplaceConfirm,
                                titleVisibility: .visible) {
                Button("Replace it") { proceedPastLimits() }
                if goals.hasRoom(replacing: goalDraft?.editingId) {
                    Button("Keep both") { replaceCandidateId = nil; proceedPastLimits() }
                }
                Button("Cancel", role: .cancel) { replaceCandidateId = nil }
            } message: {
                Text("A goal of this type is already active. Replacing it closes the old goal but keeps its history.")
            }
            .alert("Why this pace?", isPresented: $showRiskReason) {
                TextField("e.g. medical supervision", text: $riskReason)
                Button("Cancel", role: .cancel) {}
                Button("Apply anyway") { applySelection(acknowledgingRisk: true) }
            } message: {
                Text("This pace is faster than usually recommended. Add your reason before applying the goal.")
            }
            .alert("Can't apply this draft", isPresented: errorBinding) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: { Text(errorMessage ?? "Please review the draft.") }
        }
        .environment(\.colorScheme, .dark)
    }

    private var catalogTemplate: GoalTemplate? { goalDraft.flatMap { GoalCatalog.template(for: $0.goal) } }

    /// A field with its name beside it.
    private func labeledField(_ label: String, text: Binding<String>, numeric: Bool = false) -> some View {
        HStack {
            Text(label).font(.kern(.body))
            Spacer(minLength: 12)
            TextField(label, text: text).multilineTextAlignment(.trailing)
                .font(.kern(.body)).foregroundStyle(Statement.dim)
                .keyboardType(numeric ? .decimalPad : .default)
        }
        .frame(minHeight: 44)
    }

    @ViewBuilder
    private var goalSection: some View {
        StatementSectionLabel(text: String(localized: "Goal"))
        StatementCard {
            KernSettingsToggle(title: goalDraft?.operation == .update ? String(localized: "Apply goal changes")
                                                                     : String(localized: "Create this goal"),
                               isOn: Binding(get: { includeGoal }, set: { value in
                                   includeGoal = value
                                   if !value {
                                       for routine in routines where onlySupportsSetupGoal(routine) {
                                           selectedRoutineIds.remove(routine.id)
                                       }
                                   }
                               }))
            StatementRule()
            VStack(alignment: .leading, spacing: 0) {
                if let template = catalogTemplate {
                    HStack(spacing: 10) {
                        Text("Type").font(.kern(.body))
                        Spacer(minLength: 8)
                        Image(systemName: template.icon).foregroundStyle(Statement.accent).accessibilityHidden(true)
                        Text(template.title.localizedCatalogValue).font(.kern(.body)).foregroundStyle(Statement.dim)
                    }
                    .frame(minHeight: 44)
                } else {
                    HStack {
                        Text("Type").font(.kern(.body))
                        Spacer(minLength: 8)
                        Picker("Type", selection: goalKindBinding) {
                            ForEach(CoachGoal.Kind.templateFreeCases) { Text($0.label.localizedCatalogValue).tag($0) }
                        }
                        .pickerStyle(.menu)
                    }
                    .frame(minHeight: 44)
                }
                StatementRule()
                labeledField(String(localized: "Goal title"), text: goalTitleBinding)
                if let template = catalogTemplate {
                    if template.shape == .target {
                        StatementRule()
                        labeledField(String(localized: "Starting value"), text: goalNumberBinding(\.baseline), numeric: true)
                    }
                    StatementRule()
                    labeledField(template.shape == .consistency ? String(localized: "Per week") : String(localized: "Target"),
                                 text: goalNumberBinding(\.target), numeric: true)
                    evidenceLine
                } else if goalDraft?.goal.kind.isQuantified == true {
                    StatementRule()
                    labeledField(String(localized: "Starting value"), text: goalNumberBinding(\.baseline), numeric: true)
                    StatementRule()
                    labeledField(String(localized: "Target"), text: goalNumberBinding(\.target), numeric: true)
                    evidenceLine
                }
                if catalogTemplate.map({ [GoalShape.average, .maintain, .consistency].contains($0.shape) }) != true {
                    StatementRule()
                    KernSettingsToggle(title: String(localized: "Target date"), isOn: hasTargetDateBinding)
                    if goalDraft?.goal.targetDate != nil {
                        StatementRule()
                        DatePicker("Date", selection: goalDateBinding, displayedComponents: .date)
                            .font(.kern(.body)).frame(minHeight: 44)
                    }
                }
                StatementRule()
                Button { withAnimation(.snappy) { showWhy.toggle() } } label: {
                    HStack {
                        Text("Why it matters").font(.kern(.body)).foregroundStyle(Statement.text)
                        Spacer()
                        let count = goalDraft?.goal.motivationTags.count ?? 0
                        if count > 0 {
                            Text("\(count)").font(.kern(.subheadline)).foregroundStyle(Statement.dim).monospacedDigit()
                        }
                        Image(systemName: showWhy ? "chevron.up" : "chevron.down")
                            .font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                if showWhy {
                    ForEach(CoachGoal.MotivationTag.allCases) { tag in
                        let on = goalDraft?.goal.motivationTags.contains(tag) == true
                        Button { toggleTag(tag) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(on ? Statement.accent : Statement.dim)
                                Text(tag.label.localizedCatalogValue).font(.kern(.subheadline)).foregroundStyle(Statement.text)
                                Spacer()
                            }
                            .frame(minHeight: 36).contentShape(Rectangle())
                        }
                        .buttonStyle(.kernPlain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                if let warning = safety?.warning {
                    warningLine(warning, symbol: "exclamationmark.triangle")
                }
                if let warning = volume?.warning {
                    warningLine(warning, symbol: "calendar.badge.exclamationmark")
                }
            }
            .opacity(includeGoal ? 1 : 0.6)
        }
    }

    @ViewBuilder private var evidenceLine: some View {
        if let evidence = goalDraft?.baselineEvidence {
            Text("Local baseline: \(evidence.value.formatted()) · \(evidence.source)")
                .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.bottom, 6)
        }
    }

    private func warningLine(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol).font(.kern(.caption)).foregroundStyle(Statement.energy)
            .fixedSize(horizontal: false, vertical: true).padding(.vertical, 6)
    }

    private var routinesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            StatementSectionLabel(text: String(localized: "Routines"))
            StatementCard {
                ForEach(Array(routines.enumerated()), id: \.element.id) { index, routine in
                    if index > 0 { StatementRule() }
                    let unavailable = !includeGoal && onlySupportsSetupGoal(routine)
                    let selected = selectedRoutineIds.contains(routine.id)
                    HStack(alignment: .top, spacing: 10) {
                        Button {
                            if selected { selectedRoutineIds.remove(routine.id) } else { selectedRoutineIds.insert(routine.id) }
                        } label: {
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 20))
                                .foregroundStyle(selected ? Statement.accent : Statement.dim)
                                .frame(width: 30, height: 30)
                        }
                        .buttonStyle(.kernPlain).disabled(unavailable)
                        .accessibilityLabel(Text(routine.action.title))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        VStack(alignment: .leading, spacing: 3) {
                            Text(routine.action.title).font(.kern(.subheadline, .medium))
                            if !routine.action.requirement.displayLabel.isEmpty {
                                Text(routine.action.requirement.displayLabel)
                                    .font(.kern(.caption)).foregroundStyle(Statement.dim)
                            }
                            Text(linkedGoalNames(routine.action.goalIds).joined(separator: " · "))
                                .font(.kern(.caption)).foregroundStyle(Statement.dim)
                            if unavailable {
                                Text("Select the setup goal or link another active goal.")
                                    .font(.kern(.caption)).foregroundStyle(Statement.energy)
                            }
                        }
                        .padding(.top, 4)
                        Spacer()
                        Button("Edit") { editingRoutine = routine.id }.buttonStyle(.kernPlain)
                            .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.accent)
                            .padding(.top, 5).kernReach()
                    }
                    .padding(.vertical, 8)
                }
            }
        }
    }

    private var periodGoalsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            StatementSectionLabel(text: String(localized: "Weekly and monthly goals"))
            StatementCard {
                ForEach(Array(periodGoals.enumerated()), id: \.element.id) { index, goal in
                    if index > 0 { StatementRule() }
                    let selected = selectedPeriodGoalIds.contains(goal.id)
                    HStack(alignment: .top, spacing: 10) {
                        Button {
                            if selected { selectedPeriodGoalIds.remove(goal.id) } else { selectedPeriodGoalIds.insert(goal.id) }
                        } label: {
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 20))
                                .foregroundStyle(selected ? Statement.accent : Statement.dim)
                                .frame(width: 30, height: 30)
                        }
                        .buttonStyle(.kernPlain)
                        .accessibilityLabel(Text(selected ? "Selected" : "Not selected"))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(GoalFormat.title(goal)).font(.kern(.subheadline, .medium)).padding(.top, 4)
                            if !goal.sportFilter.isEmpty {
                                Text(GoalFormat.sports(goal)).font(.kern(.caption)).foregroundStyle(Statement.dim)
                            }
                            if let parent = parentName(goal.parentGoalId) {
                                Text("Serves \(parent)").font(.kern(.caption)).foregroundStyle(Statement.dim)
                            }
                            Stepper(value: $periodGoals[index].target, in: goal.metric.range(for: goal.period),
                                    step: goal.metric.step(for: goal.period)) {
                                Text(GoalFormat.amount(goal.target, goal.metric))
                                    .font(.kern(.subheadline, .semibold)).monospacedDigit()
                            }
                            if let note = periodGoalNote(goal) {
                                Label(note, systemImage: "exclamationmark.triangle")
                                    .font(.kern(.caption)).foregroundStyle(Statement.energy)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                    .opacity(selected ? 1 : 0.6)
                }
            }
        }
    }

    // MARK: The original's logic

    private func parentName(_ id: UUID?) -> String? {
        guard let id else { return nil }
        if id == goalDraft?.goal.id { return includeGoal ? goalDraft?.goal.title : nil }
        return goals.goal(id: id)?.title
    }

    private func periodGoalNote(_ goal: PeriodGoal) -> String? {
        if case .duplicate = PeriodGoalStore.shared.canAdd(goal) {
            return String(localized: "You already track this over the same period. Change that goal instead.")
        }
        return GoalConflicts.notes(adding: goal, actions: actions.actions, period: PeriodGoalStore.shared.goals,
                                   longTerm: goals.goals, today: Repository.localDayKey(Date())).first
    }

    private var availableGoals: [CoachGoal] {
        var values = goals.activeGoals
        if let setup = goalDraft?.goal, !values.contains(where: { $0.id == setup.id }) { values.insert(setup, at: 0) }
        return values
    }

    private var hasSelection: Bool {
        (includeGoal && goalDraft != nil) || !selectedRoutineIds.isEmpty || !selectedPeriodGoalIds.isEmpty
    }

    private func load() {
        guard !loaded else { return }; loaded = true
        guard let proposal = proposals.proposal(id: proposalId), proposal.status == .proposed else {
            errorMessage = "This draft is no longer waiting for review."
            return
        }
        goalDraft = proposal.goal
        routines = proposal.routines
        selectedRoutineIds = Set(proposal.routines.map(\.id))
        periodGoals = proposal.draftedPeriodGoals
        selectedPeriodGoalIds = Set(periodGoals.filter { PeriodGoalStore.shared.canAdd($0) == nil }.map(\.id))
        includeGoal = proposal.goal != nil
        rationale = proposal.rationale
    }

    private func attemptApply() {
        guard hasSelection else { return }
        for routine in routines where selectedRoutineIds.contains(routine.id) {
            if routine.operation == .update,
               (routine.editingId == nil
                || !actions.actions.contains(where: { $0.id == routine.editingId })) {
                errorMessage = "A routine this draft wanted to update no longer exists."
                return
            }
            let remaining = effectiveGoalIds(for: routine)
            if remaining.isEmpty {
                errorMessage = "Every selected routine must support at least one goal."
                return
            }
        }
        guard includeGoal, let draft = goalDraft else { applySelection(acknowledgingRisk: false); return }
        if let editingId = draft.editingId,
           goals.goal(id: editingId) == nil {
            errorMessage = "The goal this draft wanted to update no longer exists."
            return
        }
        if draft.goal.templateId != nil, draft.operation == .create {
            let weekly = GoalCatalog.template(for: draft.goal)?.id.weeklyMetric
            if let same = goals.activeGoal(measuringLike: draft.goal, weeklyMetric: weekly) {
                replaceCandidateId = same.id; showReplaceConfirm = true; return
            }
            if !goals.hasRoom() {
                errorMessage = "You already have \(CoachGoalStore.maxActiveGoals) active goals. Close or set one aside first."
                return
            }
            proceedPastLimits(); return
        }
        if let limit = goals.canAdd(kind: draft.goal.kind, replacing: draft.editingId) {
            switch limit {
            case .kindAlreadyActive(let id):
                replaceCandidateId = id; showReplaceConfirm = true
            case .tooManyActive:
                errorMessage = "You already have \(CoachGoalStore.maxActiveGoals) active goals. Close or set one aside first."
            }
            return
        }
        proceedPastLimits()
    }

    private func proceedPastLimits() {
        let existingAck: CoachGoal.RiskAcknowledgement?
        if let editingId = goalDraft?.editingId {
            existingAck = goals.goal(id: editingId)?.acknowledgedRisk
        } else {
            existingAck = nil
        }
        if safety?.requiresReason == true && existingAck == nil { showRiskReason = true }
        else { applySelection(acknowledgingRisk: false) }
    }

    private func applySelection(acknowledgingRisk: Bool) {
        let ack = acknowledgingRisk
            ? CoachGoalRisk.acknowledgement(verdict: safety?.verdict.rawValue ?? "veryAggressive",
                                            reason: riskReason) : nil
        let clear = !acknowledgingRisk && (safety?.verdict == .ok || safety?.verdict == .notApplicable)
        let selection = CoachGoalSetupApplier.Selection(
            goal: goalDraft, includeGoal: includeGoal, routines: routines,
            selectedRoutineIds: selectedRoutineIds, replacingGoalId: replaceCandidateId,
            acknowledgedRisk: ack, clearStaleAcknowledgement: clear,
            periodGoals: periodGoals, selectedPeriodGoalIds: selectedPeriodGoalIds)
        if let error = CoachGoalSetupApplier.apply(
            proposalId: proposalId, selection: selection, proposalStore: proposals,
            goalStore: goals, actionStore: actions) {
            errorMessage = error.localizedDescription
            return
        }
        Task { await tracking.refresh(repo: repo) }
        onFinish(); dismiss()
    }

    private func decline() {
        proposals.decide(proposalId, as: .declined)
        onFinish(); dismiss()
    }

    private func effectiveGoalIds(for routine: CoachGoalSetupProposal.RoutineDraft) -> [UUID] {
        guard !includeGoal, let setupId = goalDraft?.goal.id else { return routine.action.goalIds }
        return routine.action.goalIds.filter { $0 != setupId }
    }

    private func onlySupportsSetupGoal(_ routine: CoachGoalSetupProposal.RoutineDraft) -> Bool {
        guard let id = goalDraft?.goal.id else { return false }
        return !routine.action.goalIds.isEmpty && routine.action.goalIds.allSatisfy { $0 == id }
    }

    private func linkedGoalNames(_ ids: [UUID]) -> [String] {
        ids.compactMap { id in
            availableGoals.first(where: { $0.id == id }).map { $0.title.isEmpty ? $0.kind.label : $0.title }
        }
    }

    private var goalKindBinding: Binding<CoachGoal.Kind> {
        Binding(get: { goalDraft?.goal.kind ?? .custom }, set: { value in
            goalDraft?.goal.kind = value; goalDraft?.baselineEvidence = nil
        })
    }
    private var goalTitleBinding: Binding<String> {
        Binding(get: { goalDraft?.goal.title ?? "" }, set: { goalDraft?.goal.title = $0 })
    }
    private func goalNumberBinding(_ keyPath: WritableKeyPath<CoachGoal, Double?>) -> Binding<String> {
        Binding(get: { goalDraft?.goal[keyPath: keyPath].map { String(format: "%g", $0) } ?? "" },
                set: { goalDraft?.goal[keyPath: keyPath] = Double($0.replacingOccurrences(of: ",", with: ".")) })
    }
    private var hasTargetDateBinding: Binding<Bool> {
        Binding(get: { goalDraft?.goal.targetDate != nil }, set: { value in
            goalDraft?.goal.targetDate = value ? (goalDraft?.goal.targetDate ?? Date().addingTimeInterval(60 * 86_400)) : nil
        })
    }
    private var goalDateBinding: Binding<Date> {
        Binding(get: { goalDraft?.goal.targetDate ?? Date() }, set: { goalDraft?.goal.targetDate = $0 })
    }
    private func toggleTag(_ tag: CoachGoal.MotivationTag) {
        guard var values = goalDraft?.goal.motivationTags else { return }
        if let index = values.firstIndex(of: tag) { values.remove(at: index) } else { values.append(tag) }
        goalDraft?.goal.motivationTags = CoachGoal.MotivationTag.allCases.filter { values.contains($0) }
    }
    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }
    private var editingRoutineBinding: Binding<KernCGIdentifiedUUID?> {
        Binding(get: { editingRoutine.map(KernCGIdentifiedUUID.init) },
                set: { editingRoutine = $0?.id })
    }
}

private struct KernCGIdentifiedUUID: Identifiable {
    let id: UUID
    init(_ id: UUID) { self.id = id }
}

/// One routine of the coach's draft, changed before it is applied (the original's `CoachRoutineDraftEditor`).
private struct KernCoachRoutineDraftEditor: View {
    let draft: CoachGoalSetupProposal.RoutineDraft
    let availableGoals: [CoachGoal]
    let onSave: (CoachGoalSetupProposal.RoutineDraft) -> Void
    @Environment(\.dismiss) private var dismiss

    private enum Kind: String, CaseIterable, Identifiable {
        case steps, workout, sleep, calories, manual
        var id: String { rawValue }
    }
    @State private var title: String
    @State private var kind: Kind
    @State private var steps: Int
    @State private var sports: String
    @State private var minutes: Int
    @State private var hasMinimum: Bool
    @State private var daily: Bool
    @State private var weekdays: Set<Int>
    @State private var goalIds: Set<UUID>
    @State private var sleepHours: Double = 7.5
    @State private var activeKcal = 500
    private let journalRequirement: GoalAction.Requirement?

    init(draft: CoachGoalSetupProposal.RoutineDraft, availableGoals: [CoachGoal],
         onSave: @escaping (CoachGoalSetupProposal.RoutineDraft) -> Void) {
        self.draft = draft; self.availableGoals = availableGoals; self.onSave = onSave
        _title = State(initialValue: draft.action.title)
        switch draft.action.requirement {
        case .steps(let value):
            _kind = State(initialValue: .steps); _steps = State(initialValue: value)
            _sports = State(initialValue: "Walking"); _minutes = State(initialValue: 20)
            _hasMinimum = State(initialValue: true)
        case .workout(let values, let value):
            _kind = State(initialValue: .workout); _steps = State(initialValue: 10_000)
            _sports = State(initialValue: values.joined(separator: ", "))
            _minutes = State(initialValue: value ?? 20); _hasMinimum = State(initialValue: value != nil)
        case .sleep(let hours):
            _kind = State(initialValue: .sleep); _steps = State(initialValue: 10_000)
            _sports = State(initialValue: "Walking"); _minutes = State(initialValue: 20)
            _hasMinimum = State(initialValue: true); _sleepHours = State(initialValue: hours)
        case .activeCalories(let minimum):
            _kind = State(initialValue: .calories); _steps = State(initialValue: 10_000)
            _sports = State(initialValue: "Walking"); _minutes = State(initialValue: 20)
            _hasMinimum = State(initialValue: true); _activeKcal = State(initialValue: minimum)
        case .manual, .journal:
            _kind = State(initialValue: .manual); _steps = State(initialValue: 10_000)
            _sports = State(initialValue: "Walking"); _minutes = State(initialValue: 20)
            _hasMinimum = State(initialValue: true)
        }
        if case .journal = draft.action.requirement { journalRequirement = draft.action.requirement }
        else { journalRequirement = nil }
        switch draft.action.schedule {
        case .daily: _daily = State(initialValue: true); _weekdays = State(initialValue: Set(1...7))
        case .weekdays(let values): _daily = State(initialValue: false); _weekdays = State(initialValue: Set(values))
        }
        _goalIds = State(initialValue: Set(draft.action.goalIds))
    }

    /// The three types the original's segmented picker offers; a sleep or calories routine keeps its type and
    /// shows none of them selected, as there.
    private static let offered: [Kind] = [.steps, .workout, .manual]

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: String(localized: "Edit routine"), subtitle: "")
                StatementSectionLabel(text: String(localized: "Routine"))
                StatementCard {
                    TextField("Name", text: $title).font(.kern(.body)).frame(minHeight: 44)
                    StatementRule()
                    KernSegment(labels: [String(localized: "Steps"), String(localized: "Workout"), String(localized: "Manual")],
                                selection: Binding(get: { Self.offered.firstIndex(of: kind) ?? -1 },
                                                   set: { kind = Self.offered[$0] }), fill: true)
                        .padding(.vertical, 10)
                    if kind == .steps {
                        StatementRule()
                        Stepper(value: $steps, in: 1_000...50_000, step: 500) {
                            Text("\(steps.formatted()) steps").font(.kern(.body)).monospacedDigit()
                        }
                        .frame(minHeight: 44)
                    } else if kind == .workout {
                        StatementRule()
                        TextField("Activities", text: $sports).font(.kern(.body)).frame(minHeight: 44)
                        StatementRule()
                        KernSettingsToggle(title: String(localized: "Minimum duration"), isOn: $hasMinimum)
                        if hasMinimum {
                            StatementRule()
                            Stepper(value: $minutes, in: 5...240, step: 5) {
                                Text("\(minutes) minutes").font(.kern(.body)).monospacedDigit()
                            }
                            .frame(minHeight: 44)
                        }
                    }
                }
                StatementSectionLabel(text: String(localized: "Schedule"))
                StatementCard {
                    KernSettingsToggle(title: String(localized: "Every day"), isOn: $daily)
                    if !daily {
                        StatementRule()
                        HStack(spacing: 6) {
                            ForEach(1...7, id: \.self) { day in
                                let on = weekdays.contains(day)
                                Button {
                                    if on { weekdays.remove(day) } else { weekdays.insert(day) }
                                } label: {
                                    Text(shortWeekday(day)).font(.kern(.footnote, .semibold))
                                        .foregroundStyle(on ? Statement.ground : Statement.dim)
                                        .frame(maxWidth: .infinity, minHeight: 36)
                                        .background(on ? Statement.accent : Statement.raised,
                                                    in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
                                }
                                .buttonStyle(.kernPlain)
                                .accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }
                        .padding(.vertical, 10)
                    }
                }
                StatementSectionLabel(text: String(localized: "Supports goals"))
                StatementCard {
                    ForEach(Array(availableGoals.enumerated()), id: \.element.id) { index, goal in
                        if index > 0 { StatementRule() }
                        let on = goalIds.contains(goal.id)
                        Button {
                            if on { goalIds.remove(goal.id) } else { goalIds.insert(goal.id) }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(on ? Statement.accent : Statement.dim)
                                Text(goal.title.isEmpty ? goal.kind.label.localizedCatalogValue : goal.title)
                                    .font(.kern(.subheadline)).foregroundStyle(Statement.text)
                                Spacer()
                            }
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.kernPlain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            .tint(Statement.accent)
            .kernPage(String(localized: "Edit routine"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Statement.accent)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!canSave).foregroundStyle(Statement.accent)
                }
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !goalIds.isEmpty
            && (daily || !weekdays.isEmpty)
            && (kind != .workout || !sports.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func save() {
        var changed = draft
        changed.action.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .steps: changed.action.requirement = .steps(minimum: steps)
        case .manual: changed.action.requirement = journalRequirement ?? .manual
        case .sleep: changed.action.requirement = .sleep(minimumHours: sleepHours)
        case .calories: changed.action.requirement = .activeCalories(minimum: activeKcal)
        case .workout:
            changed.action.requirement = .workout(
                sports: sports.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }, minimumMinutes: hasMinimum ? minutes : nil)
        }
        changed.action.schedule = daily ? .daily : .weekdays(weekdays.sorted())
        changed.action.goalIds = availableGoals.map(\.id).filter { goalIds.contains($0) }
        onSave(changed); dismiss()
    }

    private func shortWeekday(_ value: Int) -> String {
        let names = Calendar.current.shortStandaloneWeekdaySymbols
        return names.indices.contains(value - 1) ? String(names[value - 1].prefix(2)) : "\(value)"
    }
}
