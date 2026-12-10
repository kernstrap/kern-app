import SwiftUI
import StrandDesign
import StrandAnalytics

// LOCAL PATCH 216 (not upstream): the goal editors in Kern's own parts. They replace, on iOS, the original
// app's `PeriodGoalSetupView` (the new weekly or monthly goal: suggestions, start packs, the step-by-step
// setup), `PeriodGoalEditSheet` (a goal's target), `GoalActionEditorView` (a daily goal of any kind) and
// `DailyGoalSheet` (the steps, calories and sleep daily goals). Same stores, same checks (`canAdd`,
// `GoalConflicts`), same commits and haptics as the originals; only the page is Kern's. Opened from the goals
// home (`KernRingGoalsPage`) and a goal's own page.

// MARK: - Shared parts

/// The seven weekdays as round chips, starting on the wearer's training week start. `1` is Sunday, as in
/// `Calendar` and the stores.
private struct KernGoalEdWeekdays: View {
    @Binding var selection: Set<Int>

    var body: some View {
        let order = (0..<7).map { ((TrainingPreferences.firstWeekday - 1 + $0) % 7) + 1 }
        let symbols = Calendar.autoupdatingCurrent.shortStandaloneWeekdaySymbols
        HStack(spacing: 6) {
            ForEach(order, id: \.self) { weekday in
                let on = selection.contains(weekday)
                Button {
                    if on { selection.remove(weekday) } else { selection.insert(weekday) }
                    StrandHaptic.selection.play()
                } label: {
                    Text(String(symbols[weekday - 1].prefix(2)))
                        .font(.kern(.footnote, .medium))
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .foregroundStyle(on ? Statement.ground : Statement.text)
                        .background(Capsule().fill(on ? Statement.accent : Statement.raised))
                        .contentShape(Capsule())
                }
                .buttonStyle(.kernPlain)
                .accessibilityLabel(Text(symbols[weekday - 1]))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.vertical, 6)
    }
}

/// A row's name at the leading edge and a menu picker at the trailing one.
private struct KernGoalEdPickerRow<Selection: Hashable, Options: View>: View {
    let title: String
    @Binding var selection: Selection
    @ViewBuilder var options: () -> Options

    var body: some View {
        HStack {
            Text(title).font(.kern(.body))
            Spacer(minLength: 8)
            Picker(title, selection: $selection) { options() }
                .pickerStyle(.menu)
                .labelsHidden()
                .tint(Statement.accent)
        }
        .frame(minHeight: 44)
    }
}

/// A warning line (a clash with another goal, a big jump in volume).
private struct KernGoalEdWarning: View {
    let text: String
    var color: Color = Statement.energy

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12, weight: .semibold))
                .padding(.top, 2)
                .accessibilityHidden(true)
            Text(text).font(.kern(.footnote)).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 4)
    }
}

/// A goal's icon in its identity colour, in a small rounded square.
private func kernGoalEdIcon(_ symbol: String, _ tint: Color, size: CGFloat = 34) -> some View {
    Image(systemName: symbol).font(.system(size: size * 0.44, weight: .semibold)).foregroundStyle(tint)
        .frame(width: size, height: size)
        .background(tint.opacity(0.18), in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
        .accessibilityHidden(true)
}

/// The wearer's recent periods as small columns with a dashed line at a level: how often that level would
/// have been reached (the original `LevelHistoryColumns` in Kern's colours).
private struct KernGoalEdLevelColumns: View {
    let values: [Double]
    let line: Double

    var body: some View {
        let top = max(line * 1.3, values.max() ?? 0, 0.0001)
        GeometryReader { geo in
            ZStack(alignment: .bottomLeading) {
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(values.indices, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(values[i] >= line - 1e-9 ? Statement.good : Statement.raised)
                            .frame(height: max(2, geo.size.height * CGFloat(values[i] / top)))
                            .frame(maxWidth: .infinity)
                    }
                }
                Path { p in
                    let y = geo.size.height * CGFloat(1 - line / top)
                    p.move(to: CGPoint(x: 0, y: y))
                    p.addLine(to: CGPoint(x: geo.size.width, y: y))
                }
                .stroke(Statement.dim, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
        .frame(height: 30)
        .accessibilityHidden(true)
    }
}

/// The sheet's Cancel and Save (or Done), in Kern's accent.
private struct KernGoalEdToolbar: ToolbarContent {
    let confirm: String
    let canConfirm: Bool
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel", action: onCancel).foregroundStyle(Statement.accent)
        }
        ToolbarItem(placement: .confirmationAction) {
            Button(confirm, action: onConfirm).fontWeight(.semibold)
                .foregroundStyle(canConfirm ? Statement.accent : Statement.dim)
                .disabled(!canConfirm)
        }
    }
}

// MARK: - New weekly or monthly goal

/// LOCAL PATCH 216: `PeriodGoalSetupView` in Kern's parts. The first goal is set up step by step; after that
/// the page lists suggestions from the wearer's own data, where one tap adds a goal, the start packs, and the
/// way into the step-by-step setup or a long-term goal.
struct KernPeriodGoalSetupView: View {
    var initialPeriod: PeriodGoal.Period? = nil

    @EnvironmentObject private var repo: Repository
    @ObservedObject private var store = PeriodGoalStore.shared
    @ObservedObject private var tracking = GoalTrackingStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var inputs: PeriodGoalInputs?
    @State private var guided = false
    @State private var period: PeriodGoal.Period = .week
    @State private var preset: PeriodMetric?
    @State private var addedIds: Set<String> = []
    @AppStorage(AppleInspiredColorsPrefs.enabledKey) private var appleColors = AppleInspiredColorsPrefs.defaultEnabled

    var body: some View {
        Group {
            if guided || store.goals.isEmpty {
                KernGuidedPeriodGoalSetup(initialPeriod: initialPeriod ?? period, preset: preset,
                                          inputs: inputs ?? tracking.periodInputs) { dismiss() }
            } else {
                quickList
            }
        }
        .kernPage("New goal")
        .task {
            if let initialPeriod { period = initialPeriod }
            inputs = await tracking.loadFullPeriodInputs(repo: repo)
        }
    }

    private var effectiveInputs: PeriodGoalInputs { inputs ?? tracking.periodInputs }

    private var periodIndex: Binding<Int> {
        Binding(get: { period == .week ? 0 : 1 }, set: { period = $0 == 0 ? .week : .month })
    }

    private var quickList: some View {
        StatementScreen {
            StatementHeader(title: "New goal", subtitle: "Suggestions from your own data. One tap adds one.")
            KernSegment(labels: ["Weekly", "Monthly"], selection: periodIndex, fill: true)

            StatementSectionLabel(text: "Suggested for you")
            StatementCard {
                let items = suggestions
                if items.isEmpty {
                    Text("Nothing Kern can measure yet. Wear the strap for a few days, or set one up step by step.")
                        .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
                }
                ForEach(Array(items.enumerated()), id: \.element.metric) { index, item in
                    if index > 0 { StatementRule() }
                    suggestionRow(item)
                }
            }

            KernStartPacks(period: period, inputs: effectiveInputs)

            KernMoreList {
                Button { guided = true } label: {
                    KernMoreRow(icon: "list.number", color: Statement.accent, title: "Set up step by step",
                                detail: "Choose what, how much and the details yourself")
                }
                KernPageLink("goal-setup-long-term") {
                    KernLongTermGoalSetupView(onDone: { dismiss() }, dismissesItself: false)
                } label: {
                    KernMoreRow(icon: "flag", color: Statement.energy, title: "A long-term goal instead",
                                detail: "A target with a date: a race, a weight, a habit")
                }
            }
            .buttonStyle(.kernPlain)
        }
    }

    private struct Suggestion {
        let metric: PeriodMetric
        let goal: PeriodGoal
        let usual: Double?
        let exists: Bool
    }

    /// Available metrics, most relevant first; those already tracked over this period sink to the end.
    private var suggestions: [Suggestion] {
        let now = Date()
        let calendar = TrainingPreferences.weekCalendar
        let order: [PeriodMetric] = [.workouts, .stepDays, .sleepNights, .trainingMinutes, .distance, .workingSets,
                                     .sleepAverage, .zoneMinutes, .restDays, .activeEnergy, .hydrationDays,
                                     .strengthMinutes, .moderateMinutes, .vigorousMinutes]
        let items: [Suggestion] = order.compactMap { metric in
            guard PeriodGoalTracker.availability(metric, inputs: effectiveInputs, now: now, calendar: calendar)
                    == .available else { return nil }
            var goal = PeriodGoal(metric: metric, period: period, target: metric.defaultTarget(for: period),
                                  threshold: metric.defaultThreshold)
            let rec = PeriodGoalTracker.recommendation(for: goal, inputs: effectiveInputs, now: now, calendar: calendar)
            if let rec { goal.target = rec.recommended.value }
            return Suggestion(metric: metric, goal: goal, usual: rec?.usual, exists: store.canAdd(goal) != nil)
        }
        return items.filter { !$0.exists } + items.filter(\.exists)
    }

    private func existing(_ item: Suggestion) -> PeriodGoal? {
        store.openGoals.first { $0.metric == item.metric && $0.period == period }
    }

    /// One suggestion: what is measured, the suggested target and the wearer's usual. The row opens the
    /// step-by-step setup with the metric chosen; the plus adds it as it is.
    private func suggestionRow(_ item: Suggestion) -> some View {
        let key = "\(item.metric.rawValue)-\(period.rawValue)"
        let added = addedIds.contains(key)
        let identity = goalIdentityColor(item.metric, appleColors: appleColors)
        let conflict = item.exists ? nil : GoalConflicts.notes(adding: item.goal, actions: GoalActionStore.shared.actions,
                                                               period: store.goals, longTerm: CoachGoalStore.shared.goals,
                                                               today: Repository.localDayKey(Date())).first
        return HStack(spacing: 12) {
            Button {
                guard !item.exists else { return }
                preset = item.metric
                guided = true
            } label: {
                HStack(spacing: 12) {
                    kernGoalEdIcon(item.metric.icon, item.exists ? Statement.dim : identity, size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.metric.label.localizedCatalogValue).font(.kern(.subheadline, .medium))
                            .foregroundStyle(item.exists ? Statement.dim : Statement.text)
                        Group {
                            if item.exists {
                                Text("Already a goal: \(existing(item).map(GoalFormat.title) ?? GoalFormat.title(item.goal))")
                                    .foregroundStyle(Statement.dim)
                            } else if let conflict {
                                Text(conflict).foregroundStyle(Statement.energy)
                            } else if let usual = item.usual {
                                Text("\(GoalFormat.title(item.goal)) · usually \(GoalFormat.amount(usual, item.metric))")
                                    .foregroundStyle(Statement.dim)
                            } else {
                                Text("\(GoalFormat.title(item.goal)) · \(item.metric.blurb.localizedCatalogValue)")
                                    .foregroundStyle(Statement.dim)
                            }
                        }
                        .font(.kern(.caption))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 6)
                }
                .padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.kernPlain)
            .disabled(item.exists)
            .accessibilityHint(item.exists ? Text("") : Text("Customize"))
            if !item.exists {
                Button {
                    store.commit(item.goal, today: Repository.localDayKey(Date()))
                    addedIds.insert(key)
                    StrandHaptic.commit.play()
                    Task { await tracking.refresh(repo: repo) }
                } label: {
                    Image(systemName: added ? "checkmark.circle.fill" : "plus.circle.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(added ? Statement.good : Statement.accent)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                .disabled(added)
                .accessibilityLabel(added ? Text("Added") : Text("Add \(GoalFormat.title(item.goal))"))
            }
        }
    }
}

// MARK: Step by step

/// LOCAL PATCH 216: the original `GuidedPeriodGoalSetup` in Kern's parts: period, what, how much,
/// fine-tuning, preview.
private struct KernGuidedPeriodGoalSetup: View {
    let initialPeriod: PeriodGoal.Period
    let preset: PeriodMetric?
    let inputs: PeriodGoalInputs
    let onDone: () -> Void

    @EnvironmentObject private var repo: Repository
    @ObservedObject private var store = PeriodGoalStore.shared
    @ObservedObject private var tracking = GoalTrackingStore.shared
    @ObservedObject private var longTerm = CoachGoalStore.shared
    @StateObject private var journal = JournalCatalogStore()
    @State private var importedQuestions: [String] = []
    @AppStorage(AppleInspiredColorsPrefs.enabledKey) private var appleColors = AppleInspiredColorsPrefs.defaultEnabled

    private enum Step: Int, CaseIterable { case period, metric, amount, fineTune, preview }
    @State private var step: Step = .period
    @State private var draft = PeriodGoal(metric: .workouts, period: .week, target: 3)
    @State private var level: Int = 1          // 0 easy, 1 recommended, 2 ambitious, 3 own value
    @State private var sportText = ""
    @State private var restDays: Set<Int> = Set(TrainingPreferences.restWeekdays)
    @State private var onlyThisPeriod = false
    @State private var configured = false
    @State private var limitMessage: String?

    private var calendar: Calendar { TrainingPreferences.weekCalendar }

    var body: some View {
        StatementScreen {
            StatementHeader(title: title, subtitle: subtitle)
            progressDots
            switch step {
            case .period:   periodStep
            case .metric:   metricStep
            case .amount:   amountStep
            case .fineTune: fineTuneStep
            case .preview:  previewStep
            }
            navigationButtons
        }
        .onAppear(perform: configure)
        .task { importedQuestions = Array(Set(await repo.importedJournalEntries().map(\.question))).sorted() }
    }

    private func configure() {
        guard !configured else { return }
        configured = true
        draft.period = initialPeriod
        if let preset {
            select(preset)
            step = .amount
        }
    }

    private var title: String {
        switch step {
        case .period:   return String(localized: "What kind of goal?")
        case .metric:   return String(localized: "What do you want to reach?")
        case .amount:   return String(localized: "How much?")
        case .fineTune: return String(localized: "Fine-tune")
        case .preview:  return String(localized: "This is how it will look")
        }
    }

    private var subtitle: String {
        switch step {
        case .period:   return String(localized: "Weekly goals shape your week. Monthly goals give it room.")
        case .metric:   return String(localized: "Only what Kern can measure from your data.")
        case .amount:   return String(localized: "Read from your last weeks. The recommended level sits a little above your usual.")
        case .fineTune: return String(localized: "Optional. Skip it if you like.")
        case .preview:  return String(localized: "The row your goals page will show.")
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

    // Step 1

    private var periodStep: some View {
        VStack(spacing: 10) {
            Button {
                draft.period = .week
                advance()
            } label: {
                bigChoice(icon: "calendar.badge.clock", title: "This week, every week",
                          detail: "Repeats every week until you change it.", selected: draft.period == .week)
            }
            .buttonStyle(.kernPlain)
            Button {
                draft.period = .month
                advance()
            } label: {
                bigChoice(icon: "calendar", title: "This month, every month",
                          detail: "More room: a slow week can be made up.", selected: draft.period == .month)
            }
            .buttonStyle(.kernPlain)
            KernPageLink("goal-guided-long-term") {
                KernLongTermGoalSetupView(onDone: onDone, dismissesItself: false)
            } label: {
                bigChoice(icon: "flag.checkered", title: "Long-term",
                          detail: "A target with a date: a race, a weight, a habit.", selected: false)
            }
            .buttonStyle(.kernPlain)
        }
    }

    private func bigChoice(icon: String, title: String, detail: String, selected: Bool) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 20, weight: .semibold)).foregroundStyle(Statement.accent)
                .frame(width: 34).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.kern(.body, .semibold)).foregroundStyle(Statement.text)
                Text(detail).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                .accessibilityHidden(true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kernPane()
        .overlay(RoundedRectangle(cornerRadius: KernRadius.card, style: .continuous)
            .strokeBorder(Statement.accent, lineWidth: selected ? 2 : 0))
        .contentShape(Rectangle())
    }

    // Step 2

    private var metricStep: some View {
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(PeriodMetric.allCases) { metric in metricTile(metric) }
            }
            if draft.metric == .habitDays { habitPicker }
        }
    }

    private func metricTile(_ metric: PeriodMetric) -> some View {
        let availability = PeriodGoalTracker.availability(metric, inputs: inputs, now: Date(), calendar: calendar)
        let available = availability == .available
        let selected = draft.metric == metric
        return Button {
            select(metric)
            if metric != .habitDays { advance() }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: metric.icon).font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(available ? goalIdentityColor(metric, appleColors: true) : Statement.faint)
                    .accessibilityHidden(true)
                Text(metric.label.localizedCatalogValue).font(.kern(.subheadline, .medium))
                    .foregroundStyle(available ? Statement.text : Statement.faint)
                    .multilineTextAlignment(.leading)
                Group {
                    if case .unavailable(let reason) = availability {
                        Text(reason.localizedCatalogValue).foregroundStyle(Statement.faint)
                    } else {
                        Text(metric.blurb.localizedCatalogValue).foregroundStyle(Statement.dim)
                    }
                }
                .font(.kern(.caption)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
            .padding(12)
            .background(Statement.surface, in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous)
                .strokeBorder(selected ? Statement.accent : Color.clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .disabled(!available)
        .accessibilityElement(children: .combine)
    }

    private var habitPicker: some View {
        VStack(alignment: .leading, spacing: 14) {
            StatementSectionLabel(text: "Which habit?")
            StatementCard {
                // The journal's own list, starter questions included: `items` holds only edited ones.
                let items = journal.resolvedItems(imported: importedQuestions)
                if items.isEmpty {
                    Text("Your journal has no habits yet. Add one in Journal first.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.vertical, 6)
                }
                KernGoalEdPickerRow(title: String(localized: "Habit"),
                                    selection: Binding(get: { draft.habitKey ?? "" },
                                                       set: { draft.habitKey = $0.isEmpty ? nil : $0 })) {
                    Text("Choose").tag("")
                    ForEach(items) { item in Text(item.displayName ?? item.canonical).tag(item.canonical) }
                }
                StatementRule()
                KernSegment(labels: [String(localized: "Do it"), String(localized: "Avoid it")],
                            selection: Binding(get: { draft.habitWantsYes ? 0 : 1 }, set: { draft.habitWantsYes = $0 == 0 }),
                            fill: true)
                    .padding(.vertical, 8)
                Text(draft.habitWantsYes ? "Counts days you log it with yes." : "Counts days you log it with no.")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim)
            }
        }
    }

    private func select(_ metric: PeriodMetric) {
        draft.metric = metric
        draft.threshold = metric.defaultThreshold
        draft.sportFilter = metric == .distance ? ["Running"] : []
        sportText = draft.sportFilter.joined(separator: ", ")
        draft.target = recommendation?.recommended.value ?? metric.defaultTarget(for: draft.period)
        level = recommendation == nil ? 3 : 1
    }

    // Step 3

    private var recommendation: PeriodRecommendation? {
        PeriodGoalTracker.recommendation(for: draft, inputs: inputs, now: Date(), calendar: calendar)
    }

    private var history: [Double] {
        PeriodGoalTracker.historyTotals(for: draft, inputs: inputs, now: Date(), calendar: calendar)
    }

    private var periodsWord: String {
        draft.period == .week ? String(localized: "weeks") : String(localized: "months")
    }

    private var amountStep: some View {
        let rec = recommendation
        let metric = draft.metric
        return VStack(alignment: .leading, spacing: 12) {
            if metric.hasThreshold || metric.hasSportFilter {
                StatementCard {
                    if metric.hasThreshold { thresholdControl }
                    if metric.hasThreshold && metric.hasSportFilter { StatementRule() }
                    if metric.hasSportFilter { sportControl }
                }
            }
            if let rec {
                Text("Your last \(rec.easy.periods) \(periodsWord): usually \(GoalFormat.amount(rec.usual, metric))")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 4)
                levelCard(0, title: String(localized: "Easy"), value: rec.easy, note: nil)
                levelCard(1, title: String(localized: "Recommended"), value: rec.recommended,
                          note: String(localized: "A little above your usual"))
                levelCard(2, title: String(localized: "Ambitious"), value: rec.ambitious, note: nil)
            } else {
                Text("Not enough history yet to recommend a value. After two \(periodsWord) Kern will suggest one.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            StatementCard {
                Stepper(value: Binding(get: { GoalFormat.display(draft.target, metric) },
                                       set: { draft.target = GoalFormat.stored($0, metric); level = 3 }),
                        in: displayRange, step: metric.step(for: draft.period)) {
                    KernRow(label: level == 3 ? String(localized: "Your own value") : String(localized: "Or set your own"),
                            value: GoalFormat.amount(draft.target, metric))
                }
                .overlay(alignment: .leading) {
                    if level == 3 { Capsule().fill(Statement.accent).frame(width: 3, height: 22).offset(x: -10) }
                }
            }
            if let guideline = metric.guideline(for: draft.period) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "book.closed").foregroundStyle(Statement.dim).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(guideline.text.localizedCatalogValue).font(.kern(.footnote)).foregroundStyle(Statement.body)
                        Text(guideline.source).font(.kern(.caption)).foregroundStyle(Statement.faint)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 4)
            }
        }
    }

    private var displayRange: ClosedRange<Double> {
        let r = draft.metric.range(for: draft.period)
        return GoalFormat.display(r.lowerBound, draft.metric)...GoalFormat.display(r.upperBound, draft.metric)
    }

    @ViewBuilder private var thresholdControl: some View {
        if draft.metric == .stepDays {
            Stepper(value: Binding(get: { draft.threshold ?? 8_000 }, set: { draft.threshold = $0; refreshLevels() }),
                    in: 2_000...30_000, step: 500) {
                KernRow(label: String(localized: "A day counts from"),
                        value: String(localized: "\(Int(draft.threshold ?? 8_000).formatted()) steps"))
            }
        } else {
            Stepper(value: Binding(get: { draft.threshold ?? 7 }, set: { draft.threshold = $0; refreshLevels() }),
                    in: 4...11, step: 0.5) {
                KernRow(label: String(localized: "A night counts from"),
                        value: "\((draft.threshold ?? 7).formatted(.number.precision(.fractionLength(0...1)))) h")
            }
        }
    }

    private var sportControl: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Sports, e.g. Running (empty = all)", text: $sportText)
                .font(.kern(.body))
                .frame(minHeight: 44)
                .onSubmit(applySports)
                .onChange(of: sportText) { _ in applySports() }
            let recent = Array(Set(inputs.workouts.suffix(80).map(\.sport))).sorted().prefix(6)
            if !recent.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(Array(recent), id: \.self) { sport in
                            let on = draft.sportFilter.contains(sport)
                            Button {
                                var parts = draft.sportFilter
                                if let i = parts.firstIndex(of: sport) { parts.remove(at: i) } else { parts.append(sport) }
                                sportText = parts.joined(separator: ", ")
                                applySports()
                            } label: {
                                Text(sport).font(.kern(.caption, .medium))
                                    .foregroundStyle(on ? Statement.ground : Statement.text)
                                    .padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(Capsule().fill(on ? Statement.accent : Statement.raised))
                            }
                            .buttonStyle(.kernPlain)
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .padding(.bottom, 4)
            }
        }
    }

    private func applySports() {
        draft.sportFilter = sportText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        refreshLevels()
    }

    private func refreshLevels() {
        guard let rec = recommendation, level < 3 else { return }
        draft.target = [rec.easy, rec.recommended, rec.ambitious][level].value
    }

    private func levelCard(_ index: Int, title: String, value: PeriodRecommendation.Level, note: String?) -> some View {
        let selected = level == index
        return Button {
            level = index
            draft.target = value.value
            StrandHaptic.selection.play()
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title).font(.kern(.subheadline, selected ? .semibold : .regular))
                    Text(GoalFormat.amount(value.value, draft.metric)).font(.kern(.subheadline, .semibold)).monospacedDigit()
                    Spacer()
                    Text("\(value.hits) of \(value.periods)").font(.kern(.caption)).monospacedDigit()
                        .foregroundStyle(value.hits * 3 < value.periods ? Statement.energy : Statement.dim)
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16)).foregroundStyle(selected ? Statement.accent : Statement.faint)
                }
                .foregroundStyle(Statement.text)
                KernGoalEdLevelColumns(values: history, line: value.value)
                Text(note ?? String(localized: "Reached in \(value.hits) of your last \(value.periods)"))
                    .font(.kern(.caption)).foregroundStyle(Statement.dim)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Statement.surface, in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous)
                .strokeBorder(selected ? Statement.accent : Color.clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // Step 4

    private var fineTuneStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            if draft.metric.usesRestDays {
                StatementSectionLabel(text: "Your rest days")
                StatementCard {
                    KernGoalEdWeekdays(selection: $restDays)
                    Text("Training goals spread their pace over the other days. This applies to all of them; a single goal can differ in its details.")
                        .font(.kern(.caption)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                }
            }
            StatementCard {
                KernSettingsToggle(title: draft.period == .week ? String(localized: "Only this week")
                                                                : String(localized: "Only this month"),
                                   detail: String(localized: "Off: it repeats until you change it."),
                                   isOn: $onlyThisPeriod)
                if !longTerm.activeGoals.isEmpty {
                    StatementRule()
                    KernGoalEdPickerRow(title: String(localized: "Serves a long-term goal"), selection: $draft.parentGoalId) {
                        Text("None").tag(UUID?.none)
                        ForEach(longTerm.activeGoals) { goal in
                            Text(goal.title.isEmpty ? goal.kind.label.localizedCatalogValue : goal.title).tag(Optional(goal.id))
                        }
                    }
                }
            }
        }
    }

    // Step 5

    private var previewSnapshot: PeriodGoalSnapshot? {
        var goal = finalDraft
        goal.targetHistory = [.init(fromDay: Repository.localDayKey(Date()), target: goal.target)]
        return PeriodGoalTracker.snapshots(goals: [goal], inputs: inputs, parents: longTerm.goals, frozen: [],
                                           corrections: [], now: Date(), calendar: calendar).first
    }

    private var finalDraft: PeriodGoal {
        var goal = draft
        goal.oneOffPeriodStart = onlyThisPeriod
            ? PeriodGoalTracker.periodDays(goal.period, containing: Repository.localDayKey(Date()), calendar: calendar).first
            : nil
        return goal
    }

    private var previewStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let snapshot = previewSnapshot {
                StatementCard { KernGoalEdPreviewRow(snapshot: snapshot) }
            }
            if let warning = volumeWarning { KernGoalEdWarning(text: warning) }
            ForEach(GoalConflicts.notes(adding: finalDraft, actions: GoalActionStore.shared.actions,
                                        period: store.goals, longTerm: longTerm.goals,
                                        today: Repository.localDayKey(Date())), id: \.self) { note in
                KernGoalEdWarning(text: note)
            }
            if let limitMessage { KernGoalEdWarning(text: limitMessage, color: Statement.heart) }
        }
    }

    /// A volume goal well above the wearer's usual gets a gentle note, never a block.
    private var volumeWarning: String? {
        guard [.trainingMinutes, .distance, .workingSets, .zoneMinutes].contains(draft.metric),
              let usual = recommendation?.usual, usual > 0, draft.target > usual * 1.1 else { return nil }
        let percent = Int(((draft.target / usual - 1) * 100).rounded())
        return String(localized: "That is \(percent) % above your usual. Raising volume by about 10 % a week is easier on the body.")
    }

    // Navigation

    private var navigationButtons: some View {
        HStack(spacing: 10) {
            if step != .period {
                Button("Back") {
                    withAnimation(.snappy(duration: 0.3)) { step = Step(rawValue: step.rawValue - 1) ?? .period }
                }
                .buttonStyle(KernButtonStyle(kind: .secondary))
            }
            switch step {
            case .period:
                EmptyView()
            case .metric:
                if draft.metric == .habitDays {
                    Button("Next") { advance() }.buttonStyle(KernButtonStyle(kind: .primary)).disabled(draft.habitKey == nil)
                }
            case .amount, .fineTune:
                Button("Next") { advance() }.buttonStyle(KernButtonStyle(kind: .primary))
            case .preview:
                Button("Create goal") { create() }.buttonStyle(KernButtonStyle(kind: .primary))
            }
        }
        .padding(.top, 6)
    }

    private func advance() {
        withAnimation(.snappy(duration: 0.3)) { step = Step(rawValue: step.rawValue + 1) ?? .preview }
    }

    private func create() {
        let goal = finalDraft
        if let error = store.canAdd(goal) {
            switch error {
            case .limitReached:
                limitMessage = String(localized: "You have reached your limit of \(GoalPrefs.periodLimit) weekly and monthly goals. Raise it in goal settings or end one.")
            case .duplicate:
                limitMessage = String(localized: "You already track this over the same period.")
            }
            return
        }
        if draft.metric.usesRestDays { TrainingPreferences.setRestWeekdays(Array(restDays)) }
        store.commit(goal, today: Repository.localDayKey(Date()))
        StrandHaptic.commit.play()
        Task { await tracking.refresh(repo: repo) }
        onDone()
    }
}

/// The preview of a new goal, drawn as the goals home draws its rows: icon, name, figure, bar, state.
private struct KernGoalEdPreviewRow: View {
    let snapshot: PeriodGoalSnapshot

    var body: some View {
        let tint = snapshot.identityColor
        HStack(spacing: 12) {
            kernGoalEdIcon(snapshot.goal.metric.icon, tint, size: 30)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(GoalFormat.shortName(snapshot.goal)).font(.kern(.subheadline, .medium)).lineLimit(2)
                    Spacer(minLength: 8)
                    Text(GoalFormat.progress(snapshot)).font(.kern(.subheadline, .semibold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                if snapshot.state != .noData {
                    KernBar(fraction: max(0, snapshot.result.fraction), color: tint, height: 5)
                }
                Text([snapshot.style.wordText, GoalFormat.remainingLine(snapshot)].filter { !$0.isEmpty }
                        .joined(separator: " · "))
                    .font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(2)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(GoalFormat.accessibility(snapshot))
    }
}

// MARK: Start packs

/// LOCAL PATCH 216: the original `StartPacksView`: two or three goals that go together, from the wearer's
/// own levels, added in one go from a sheet.
private struct KernStartPacks: View {
    let period: PeriodGoal.Period
    let inputs: PeriodGoalInputs
    @State private var openPack: StartPacksView.Pack?

    private var packs: [StartPacksView.Pack] {
        let now = Date()
        let calendar = TrainingPreferences.weekCalendar
        func make(_ metric: PeriodMetric, sports: [String] = []) -> PeriodGoal? {
            guard PeriodGoalTracker.availability(metric, inputs: inputs, now: now, calendar: calendar) == .available
            else { return nil }
            var goal = PeriodGoal(metric: metric, period: period, target: metric.defaultTarget(for: period),
                                  threshold: metric.defaultThreshold, sportFilter: sports)
            if let rec = PeriodGoalTracker.recommendation(for: goal, inputs: inputs, now: now, calendar: calendar) {
                goal.target = rec.recommended.value
            }
            return goal
        }
        return [
            StartPacksView.Pack(id: "fit", title: String(localized: "Stay fit"), icon: "figure.mixed.cardio",
                                goals: [make(.workouts), make(.stepDays)].compactMap { $0 }),
            StartPacksView.Pack(id: "run", title: String(localized: "Build running"), icon: "figure.run",
                                goals: [make(.workouts, sports: ["Running"]), make(.distance, sports: ["Running"])].compactMap { $0 }),
            StartPacksView.Pack(id: "sleep", title: String(localized: "Sleep better"), icon: "moon.stars.fill",
                                goals: [make(.sleepNights), make(.restDays)].compactMap { $0 }),
            StartPacksView.Pack(id: "strength", title: String(localized: "Strength"), icon: "dumbbell.fill",
                                goals: [make(.workouts, sports: ["Strength"]), make(.workingSets)].compactMap { $0 }),
            StartPacksView.Pack(id: "recovery", title: String(localized: "Recovery"), icon: "leaf.fill",
                                goals: [make(.restDays), make(.sleepNights)].compactMap { $0 }),
        ].filter { $0.goals.count >= 2 }
    }

    var body: some View {
        let available = packs
        if !available.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                StatementSectionLabel(text: "Start packs")
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(available) { pack in
                            Button { openPack = pack } label: { packCard(pack) }.buttonStyle(.kernPlain)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            .sheet(item: $openPack) { pack in KernStartPackSheet(pack: pack) }
        }
    }

    private func packCard(_ pack: StartPacksView.Pack) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: pack.icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(Statement.accent)
                Text(pack.title).font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.text)
            }
            ForEach(pack.goals) { goal in
                Text(GoalFormat.title(goal)).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1)
            }
            Spacer(minLength: 0)
            Text("Look").font(.kern(.caption, .semibold)).foregroundStyle(Statement.accent)
        }
        .frame(width: 200, height: 112, alignment: .topLeading)
        .padding(14)
        .kernPane(cornerRadius: KernRadius.medium)
    }
}

private struct KernStartPackSheet: View {
    let pack: StartPacksView.Pack
    @EnvironmentObject private var repo: Repository
    @ObservedObject private var store = PeriodGoalStore.shared
    @ObservedObject private var tracking = GoalTrackingStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<UUID> = []
    @State private var message: String?

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: pack.title, subtitle: "")
                StatementCard {
                    ForEach(Array(pack.goals.enumerated()), id: \.element.id) { index, goal in
                        if index > 0 { StatementRule() }
                        let taken = store.canAdd(goal) != nil
                        KernSettingsToggle(title: GoalFormat.title(goal),
                                           detail: taken ? String(localized: "Already a goal") : nil,
                                           isOn: Binding(get: { chosen.contains(goal.id) },
                                                         set: { if $0 { chosen.insert(goal.id) } else { chosen.remove(goal.id) } }))
                            .disabled(taken)
                    }
                }
                KernSettingsNote(text: "Values are read from your last weeks. You can change each goal later.")
                if let message { KernGoalEdWarning(text: message, color: Statement.heart) }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                KernGoalEdToolbar(confirm: String(localized: "Add"), canConfirm: !chosen.isEmpty,
                                  onCancel: { dismiss() }, onConfirm: add)
            }
            .onAppear { chosen = Set(pack.goals.filter { store.canAdd($0) == nil }.map(\.id)) }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }

    private func add() {
        let today = Repository.localDayKey(Date())
        for goal in pack.goals where chosen.contains(goal.id) {
            if store.canAdd(goal) == .limitReached {
                message = String(localized: "You have reached your limit of \(GoalPrefs.periodLimit) weekly and monthly goals.")
                break
            }
            if store.canAdd(goal) == nil { store.commit(goal, today: today) }
        }
        StrandHaptic.commit.play()
        Task { await tracking.refresh(repo: repo) }
        if message == nil { dismiss() }
    }
}

// MARK: - A goal's target

/// LOCAL PATCH 216: `PeriodGoalEditSheet` in Kern's parts: the target, and the step or sleep threshold, from
/// this week or month on.
struct KernPeriodGoalEditSheet: View {
    let goalId: UUID
    let onChange: () -> Void
    @ObservedObject private var store = PeriodGoalStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var target: Double = 1
    @State private var threshold: Double?
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: "Change goal", subtitle: store.goal(id: goalId).map(GoalFormat.title) ?? "")
                if let goal = store.goal(id: goalId) {
                    StatementCard {
                        Stepper(value: Binding(get: { GoalFormat.display(target, goal.metric) },
                                               set: { target = GoalFormat.stored($0, goal.metric) }),
                                in: GoalFormat.display(goal.metric.range(for: goal.period).lowerBound, goal.metric)
                                    ... GoalFormat.display(goal.metric.range(for: goal.period).upperBound, goal.metric),
                                step: goal.metric.step(for: goal.period)) {
                            KernRow(label: String(localized: "Target"), value: GoalFormat.amount(target, goal.metric))
                        }
                        if goal.metric == .stepDays {
                            StatementRule()
                            Stepper(value: Binding(get: { threshold ?? 8_000 }, set: { threshold = $0 }),
                                    in: 2_000...30_000, step: 500) {
                                KernRow(label: String(localized: "A day counts from"),
                                        value: String(localized: "\(Int(threshold ?? 8_000).formatted()) steps"))
                            }
                        } else if goal.metric == .sleepNights {
                            StatementRule()
                            Stepper(value: Binding(get: { threshold ?? 7 }, set: { threshold = $0 }), in: 4...11, step: 0.5) {
                                KernRow(label: String(localized: "A night counts from"),
                                        value: "\((threshold ?? 7).formatted(.number.precision(.fractionLength(0...1)))) h")
                            }
                        }
                    }
                    KernSettingsNote(text: String(localized: "Applies from this \(GoalFormat.periodWord(goal.period)) on; earlier ones keep their target."))
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                KernGoalEdToolbar(confirm: String(localized: "Save"), canConfirm: true, onCancel: { dismiss() }, onConfirm: save)
            }
            .onAppear {
                guard !loaded, let goal = store.goal(id: goalId) else { return }
                loaded = true
                target = goal.target
                threshold = goal.threshold
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }

    private func save() {
        guard let index = store.goals.firstIndex(where: { $0.id == goalId }) else { dismiss(); return }
        store.setTarget(goalId, target, today: Repository.localDayKey(Date()))
        if store.goals[index].threshold != threshold { store.goals[index].threshold = threshold }
        StrandHaptic.commit.play()
        onChange()
        dismiss()
    }
}

// MARK: - A daily goal of any kind

/// LOCAL PATCH 216: `GoalActionEditorView` in Kern's parts: a daily goal to create or change (steps, a
/// workout, sleep, calories, or one ticked by hand or by the journal), its schedule, how long it runs and the
/// long-term goals it serves.
struct KernGoalActionEditorView: View {
    let editingId: UUID?
    let onSave: () -> Void

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = GoalActionStore.shared
    @ObservedObject private var goals = CoachGoalStore.shared

    private enum Kind: String, CaseIterable, Identifiable {
        case steps, workout, sleep, calories, manual
        var id: String { rawValue }
        var label: String {
            switch self {
            case .steps:    return String(localized: "Steps")
            case .workout:  return String(localized: "Workout")
            case .sleep:    return String(localized: "Sleep")
            case .calories: return String(localized: "Calories")
            case .manual:   return String(localized: "Manual")
            }
        }
    }

    @State private var title = ""
    @State private var kind: Kind = .steps
    @State private var sleepHours: Double = 7.5
    @State private var activeKcal = 500
    @State private var steps = 10_000
    @State private var workout = ""
    @State private var minimumMinutes = 20
    @State private var hasMinimum = true
    @State private var daily = true
    @State private var weekdays: Set<Int> = Set(1...7)
    @State private var goalIds: Set<UUID> = []
    @State private var loaded = false
    @State private var runs: DailyGoalSheet.Runs = .ongoing
    @State private var showsAsRing = true
    @State private var endDate = Calendar.current.date(byAdding: .month, value: 1, to: Date()) ?? Date()
    @State private var fromJournal = false
    @State private var journalQuestion = ""
    @State private var journalWantsYes = true
    @StateObject private var journal = JournalCatalogStore()

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: editingId == nil ? "New daily goal" : "Edit daily goal", subtitle: "")
                StatementCard {
                    TextField("Name", text: $title).font(.kern(.body)).frame(minHeight: 44)
                    StatementRule()
                    KernSegment(labels: Kind.allCases.map(\.label),
                                selection: Binding(get: { Kind.allCases.firstIndex(of: kind) ?? 0 },
                                                   set: { kind = Kind.allCases[$0] }),
                                fill: true)
                        .padding(.vertical, 8)
                    kindControls
                }
                if kind != .manual && (kind != .workout || hasMinimum) {
                    StatementCard {
                        KernSettingsToggle(title: String(localized: "Show as a ring"),
                                           detail: String(localized: "Up to three daily goals are rings; the others are counted below them."),
                                           isOn: $showsAsRing)
                    }
                }
                StatementSectionLabel(text: "How long it runs")
                StatementCard {
                    KernSegment(labels: DailyGoalSheet.Runs.allCases.map(\.label),
                                selection: Binding(get: { DailyGoalSheet.Runs.allCases.firstIndex(of: runs) ?? 0 },
                                                   set: { runs = DailyGoalSheet.Runs.allCases[$0] }),
                                fill: true)
                        .padding(.vertical, 8)
                    if runs == .untilDate {
                        StatementRule()
                        DatePicker("Last day", selection: $endDate, in: Date()..., displayedComponents: .date)
                            .font(.kern(.body)).tint(Statement.accent).frame(minHeight: 44)
                    }
                }
                StatementSectionLabel(text: "Schedule")
                StatementCard {
                    KernSettingsToggle(title: String(localized: "Every day"), isOn: $daily)
                    if !daily {
                        StatementRule()
                        KernGoalEdWeekdays(selection: $weekdays)
                    }
                }
                StatementSectionLabel(text: "Supports goals")
                StatementCard {
                    ForEach(Array(goals.activeGoals.enumerated()), id: \.element.id) { index, goal in
                        if index > 0 { StatementRule() }
                        Button {
                            if goalIds.contains(goal.id) { goalIds.remove(goal.id) } else { goalIds.insert(goal.id) }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: goalIds.contains(goal.id) ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 18))
                                    .foregroundStyle(goalIds.contains(goal.id) ? Statement.accent : Statement.faint)
                                Text(goal.title.isEmpty ? goal.kind.label.localizedCatalogValue : goal.title)
                                    .font(.kern(.body)).foregroundStyle(Statement.text)
                                Spacer()
                            }
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.kernPlain)
                    }
                    if !goals.activeGoals.isEmpty { StatementRule() }
                    Button("Use local suggestions") {
                        goalIds.formUnion(GoalAttributionSuggester.suggestedGoalIds(
                            for: suggestionText, goals: goals.activeGoals))
                    }
                    .font(.kern(.body, .semibold)).foregroundStyle(Statement.accent)
                    .buttonStyle(.kernPlain)
                    .frame(minHeight: 44)
                }
                if editingId != nil {
                    StatementCard {
                        Button {
                            if let editingId { store.remove(editingId) }
                            onSave(); dismiss()
                        } label: {
                            Text("Delete daily goal").font(.kern(.body)).foregroundStyle(Statement.heart)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.kernPlain)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                KernGoalEdToolbar(confirm: String(localized: "Save"), canConfirm: canSave, onCancel: { dismiss() }, onConfirm: save)
            }
            .onAppear(perform: load)
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder private var kindControls: some View {
        switch kind {
        case .steps:
            StatementRule()
            Stepper(value: $steps, in: 1_000...50_000, step: 500) {
                KernRow(label: String(localized: "At least"), value: String(localized: "\(steps.formatted()) steps"))
            }
            note("Read from your daily step total: strap or Health, whichever your source preference resolves to. An estimate, not an exact count.")
        case .sleep:
            StatementRule()
            Stepper(value: $sleepHours, in: 4...12, step: 0.5) {
                KernRow(label: String(localized: "At least"), value: String(format: "%.1f h", sleepHours))
            }
        case .calories:
            StatementRule()
            Stepper(value: $activeKcal, in: 100...2_000, step: 50) {
                KernRow(label: String(localized: "At least"), value: String(localized: "\(activeKcal.formatted()) kcal"))
            }
            note("Checked against Kern's own active-energy estimate, not a measured figure.")
        case .workout:
            StatementRule()
            KernGoalEdPickerRow(title: String(localized: "Activity"), selection: $workout) {
                Text("Any workout").tag("")
                ForEach(sportChoices, id: \.self) { Text($0).tag($0) }
            }
            StatementRule()
            KernSettingsToggle(title: String(localized: "Minimum duration"), isOn: $hasMinimum)
            if hasMinimum {
                StatementRule()
                Stepper(value: $minimumMinutes, in: 5...240, step: 5) {
                    KernRow(label: String(localized: "At least"), value: String(localized: "\(minimumMinutes) minutes"))
                }
            }
        case .manual:
            StatementRule()
            KernSettingsToggle(title: String(localized: "Tick off from the journal"), isOn: $fromJournal)
            if fromJournal {
                let items = journal.items.filter { !$0.hidden }
                StatementRule()
                KernGoalEdPickerRow(title: String(localized: "Journal entry"), selection: $journalQuestion) {
                    Text("Choose").tag("")
                    ForEach(items) { item in Text(item.displayName ?? item.canonical).tag(item.canonical) }
                }
                StatementRule()
                KernSegment(labels: [String(localized: "Do it"), String(localized: "Avoid it")],
                            selection: Binding(get: { journalWantsYes ? 0 : 1 }, set: { journalWantsYes = $0 == 0 }),
                            fill: true)
                    .padding(.vertical, 8)
                note(journalWantsYes ? "Done the day you log it with yes." : "Done the day you log it with no.")
            } else {
                note("If it is still open the next day, Kern asks whether you did it.")
            }
        }
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.kern(.caption)).foregroundStyle(Statement.dim)
            .fixedSize(horizontal: false, vertical: true).padding(.bottom, 6)
    }

    /// The sports in the wearer's recorded workouts, most frequent first, plus the one already set.
    private var sportChoices: [String] {
        var counts: [String: Int] = [:]
        for row in GoalTrackingStore.shared.periodInputs.workouts where !row.sport.isEmpty {
            counts[row.sport, default: 0] += 1
        }
        var sports = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
        if !workout.isEmpty && !sports.contains(workout) { sports.insert(workout, at: 0) }
        return Array(sports.prefix(15))
    }

    private var suggestionText: String { kind == .workout ? workout : (kind == .steps ? "steps walking" : title) }
    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (daily || !weekdays.isEmpty)
            && !(kind == .manual && fromJournal && journalQuestion.isEmpty)
    }

    private func load() {
        guard !loaded else { return }; loaded = true
        guard let id = editingId, let action = store.actions.first(where: { $0.id == id }) else { return }
        title = action.title
        goalIds = Set(action.goalIds)
        switch action.requirement {
        case .steps(let minimum): kind = .steps; steps = minimum
        case .manual: kind = .manual
        case .journal(let question, let wantsYes):
            kind = .manual; fromJournal = true; journalQuestion = question; journalWantsYes = wantsYes
        case .sleep(let hours): kind = .sleep; sleepHours = hours
        case .activeCalories(let minimum): kind = .calories; activeKcal = minimum
        case .workout(let sports, let minutes):
            kind = .workout; workout = sports.joined(separator: ", ")
            hasMinimum = minutes != nil; minimumMinutes = minutes ?? 20
        }
        switch action.schedule {
        case .daily: daily = true
        case .weekdays(let values): daily = false; weekdays = Set(values)
        }
        showsAsRing = action.showsAsRing != false
        if let endsOn = action.endsOn {
            if endsOn == Repository.localDayKey(Date()) { runs = .todayOnly }
            else {
                runs = .untilDate
                endDate = PeriodGoalTracker.date(endsOn, calendar: .autoupdatingCurrent) ?? endDate
            }
        }
    }

    private func save() {
        let endsOn: String?
        switch runs {
        case .ongoing: endsOn = nil
        case .untilDate: endsOn = Repository.localDayKey(endDate)
        case .todayOnly: endsOn = Repository.localDayKey(Date())
        }
        let requirement: GoalAction.Requirement
        switch kind {
        case .steps: requirement = .steps(minimum: steps)
        case .manual:
            requirement = fromJournal && !journalQuestion.isEmpty
                ? .journal(question: journalQuestion, wantsYes: journalWantsYes) : .manual
        case .sleep: requirement = .sleep(minimumHours: sleepHours)
        case .calories: requirement = .activeCalories(minimum: activeKcal)
        case .workout:
            let sports = workout.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            requirement = .workout(sports: sports, minimumMinutes: hasMinimum ? minimumMinutes : nil)
        }
        let existing = editingId.flatMap { id in store.actions.first { $0.id == id } }
        store.upsert(GoalAction(id: existing?.id ?? UUID(),
                               title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                               requirement: requirement,
                               schedule: daily ? .daily : .weekdays(weekdays.sorted()),
                               goalIds: goals.activeGoals.map(\.id).filter { goalIds.contains($0) },
                               isActive: existing?.isActive ?? true,
                               createdAt: existing?.createdAt ?? Date(),
                               endsOn: endsOn,
                               showsAsRing: showsAsRing ? existing?.showsAsRing.flatMap { $0 ? true : nil } : false))
        onSave(); dismiss()
    }
}

// MARK: - Steps, calories, sleep

/// LOCAL PATCH 216: `DailyGoalSheet` in Kern's parts: one of the three measured daily goals, its number on a
/// wheel with the wearer's usual under it, how long it runs, its days, the ring, and turning it off.
struct KernDailyGoalSheet: View {
    typealias Slot = DailyGoalSlot
    typealias Runs = DailyGoalSlot.Runs

    let slot: Slot
    let onSave: () -> Void

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = GoalActionStore.shared
    @ObservedObject private var tracking = GoalTrackingStore.shared
    @AppStorage(AppleInspiredColorsPrefs.enabledKey) private var appleColors = AppleInspiredColorsPrefs.defaultEnabled

    @State private var value: Double = 0
    @State private var runs: Runs = .ongoing
    @State private var endDate = Calendar.current.date(byAdding: .month, value: 1, to: Date()) ?? Date()
    @State private var weekdays: Set<Int> = Set(1...7)
    @State private var showsAsRing = true
    @State private var loaded = false

    private var today: String { Repository.localDayKey(Date()) }
    private var existing: GoalAction? { slot.current(in: store.actions, today: today) }

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: slot.title, subtitle: "")
                StatementCard { valuePicker }
                if let hint = usualHint {
                    Text(hint).font(.kern(.footnote)).foregroundStyle(Statement.dim).frame(maxWidth: .infinity)
                }
                ForEach(conflictNotes, id: \.self) { KernGoalEdWarning(text: $0) }
                StatementSectionLabel(text: "How long it runs")
                StatementCard {
                    KernSegment(labels: Runs.allCases.map(\.label),
                                selection: Binding(get: { Runs.allCases.firstIndex(of: runs) ?? 0 },
                                                   set: { runs = Runs.allCases[$0] }),
                                fill: true)
                        .padding(.vertical, 8)
                    if runs == .untilDate {
                        StatementRule()
                        DatePicker("Last day", selection: $endDate, in: Date()..., displayedComponents: .date)
                            .font(.kern(.body)).tint(Statement.accent).frame(minHeight: 44)
                    }
                }
                if runs != .todayOnly {
                    StatementSectionLabel(text: "On these days")
                    StatementCard { KernGoalEdWeekdays(selection: $weekdays) }
                }
                StatementCard {
                    KernSettingsToggle(title: String(localized: "Show as a ring"),
                                       detail: String(localized: "Up to three daily goals are rings; the others are counted below them."),
                                       isOn: $showsAsRing)
                }
                if existing != nil {
                    Button(action: turnOff) {
                        Label("Turn this goal off", systemImage: "xmark.circle")
                    }
                    .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.heart))
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                KernGoalEdToolbar(confirm: String(localized: "Done"), canConfirm: runs == .todayOnly || !weekdays.isEmpty,
                                  onCancel: { dismiss() }, onConfirm: save)
            }
            .onAppear(perform: load)
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }

    private var valuePicker: some View {
        let tint = goalIdentityColor(slot.metric, appleColors: appleColors)
        return VStack(spacing: 4) {
            Image(systemName: slot.icon).font(.system(size: 22, weight: .semibold)).foregroundStyle(tint)
                .accessibilityHidden(true)
            Picker(slot.title, selection: $value) {
                ForEach(slot.values, id: \.self) { Text(slot.format($0)).font(.kern(.title3)).tag($0) }
            }
            .pickerStyle(.wheel)
            .frame(height: 140)
            Text(slot == .sleep ? String(localized: "a night") : String(localized: "a day"))
                .font(.kern(.caption)).foregroundStyle(Statement.dim)
        }
        .frame(maxWidth: .infinity)
    }

    /// Another goal measuring the same thing with a different number, if saving this one would make one.
    private var conflictNotes: [String] {
        let draft = GoalAction(id: existing?.id ?? UUID(), title: slot.title, requirement: slot.requirement(value),
                               goalIds: [], createdAt: existing?.createdAt ?? Date())
        return GoalConflicts.notes(adding: draft, actions: store.actions, period: PeriodGoalStore.shared.goals,
                                   longTerm: CoachGoalStore.shared.goals, today: today)
    }

    /// The wearer's own usual over recent weeks, so the number on the wheel is a choice, not a guess.
    private var usualHint: String? {
        let inputs = tracking.periodInputs
        let days = inputs.days.suffix(28)
        let values: [Double]
        switch slot {
        case .steps: values = days.compactMap { $0.steps.map(Double.init) }
        case .sleep: values = days.compactMap { $0.totalSleepMin.map { $0 / 60 } }
        case .activeCalories: values = inputs.activeKcalByDay.sorted { $0.key < $1.key }.suffix(28).map(\.value)
        }
        guard values.count >= 7 else { return nil }
        let sorted = values.sorted()
        let median = sorted[sorted.count / 2]
        return String(localized: "Usually \(slot.format(slot == .sleep ? (median * 4).rounded() / 4 : (median / 100).rounded() * 100))")
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let existing {
            value = slot.value(of: existing.requirement) ?? slot.defaultValue
            showsAsRing = existing.showsAsRing != false
            if case .weekdays(let days) = existing.schedule { weekdays = Set(days) }
            if let endsOn = existing.endsOn {
                if endsOn == today { runs = .todayOnly }
                else {
                    runs = .untilDate
                    endDate = PeriodGoalTracker.date(endsOn, calendar: .autoupdatingCurrent) ?? endDate
                }
            }
        } else {
            value = slot.defaultValue
        }
        value = slot.nearest(value)
    }

    private func save() {
        slot.save(in: store, value: value, runs: runs, endsOn: Repository.localDayKey(endDate), weekdays: weekdays,
                  showsAsRing: showsAsRing, today: today)
        StrandHaptic.commit.play()
        onSave()
        dismiss()
    }

    /// Off keeps the goal and its history (it moves to the ended goals); it can be set again any time.
    private func turnOff() {
        slot.turnOff(in: store, today: today, yesterday: Repository.localDayKey(
            Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()))
        onSave()
        dismiss()
    }
}
