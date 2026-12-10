import SwiftUI
import StrandDesign
import StrandAnalytics

// LOCAL PATCH 214 (not upstream): the one home of goals. Energy › Goals held the day's ring goals and the step
// goal; the weekly, monthly and long-term goals were on the original "My goals" overview
// (`GoalsOverviewScreen`), reached from the goal widget, notices, the Goals shortcut and Siri. Now one Kern
// page holds all of them, with each goal's progress: every way to goals opens it (`GoalsOverviewScreen` on iOS
// in Kern's look, `KernTabRoutes`), and the goal settings are a row of its ⋯ menu. The stores, the tracking and
// the editors are the original app's; a goal's own page and the editors open in Kern's ground (`kernForm`).

/// The goals home: the day's goals (rings and steps), the daily goals, the weekly and monthly goals and the
/// long-term ones. Kept under the name Settings, the Energy page and the debug pages already open.
struct KernRingGoalsPage: View {
    @Environment(\.kernInStrain) private var inStrain   // LOCAL PATCH 256
    @EnvironmentObject private var repo: Repository
    @Environment(\.kernPush) private var push
    @AppStorage(KernRingGoals.moveKey) private var move = 400.0
    @AppStorage(KernRingGoals.exerciseKey) private var exercise = 30
    @AppStorage(KernRingGoals.standKey) private var stand = 12
    @AppStorage("momentum.stepGoal") private var stepGoal = 0   // the key of `KernGoalsView`'s step goal before
    @AppStorage(AppleInspiredColorsPrefs.enabledKey) private var appleColors = AppleInspiredColorsPrefs.defaultEnabled

    @ObservedObject private var goals = CoachGoalStore.shared
    @ObservedObject private var periodGoals = PeriodGoalStore.shared
    @ObservedObject private var actions = GoalActionStore.shared
    @ObservedObject private var tracking = GoalTrackingStore.shared
    @ObservedObject private var drafts = CoachGoalSetupProposalStore.shared

    private enum Sheet: Identifiable {
        case journey(UUID), edit(UUID), daily(UUID?), slot(DailyGoalSheet.Slot), draft(UUID), longTermSetup, intro
        var id: String {
            switch self {
            case .journey(let id): return "journey-\(id)"
            case .edit(let id): return "edit-\(id)"
            case .daily(let id): return "daily-\(id?.uuidString ?? "new")"
            case .slot(let slot): return "slot-\(slot.rawValue)"
            case .draft(let id): return "draft-\(id)"
            case .longTermSetup: return "long-term"
            case .intro: return "intro"
            }
        }
    }
    @State private var sheet: Sheet?
    @State private var showPaused = false

    private var today: String { Repository.localDayKey(Date()) }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Goals", subtitle: "Each day, week and month, and the ones further off") {
                menu
            }
            // LOCAL PATCH 256: as Strain's Goals tab the title is the tab's, and the ⋯ stands on its own.
            if inStrain { HStack { Spacer(); menu } }
            if let motivation = tracking.motivation, !motivation.unseen.isEmpty {
                StatementCard {
                    Button { open(GoalsRoute.badges); GoalPrefs.markBadgesSeen(motivation.unseen.map(\.id)) } label: {
                        KernMoreRow(icon: "rosette", color: Statement.energy,
                                    title: motivation.unseen.count == 1 ? "A new badge" : "\(motivation.unseen.count) new badges",
                                    detail: motivation.unseen.map(\.title).prefix(2).joined(separator: " · "))
                    }
                    .buttonStyle(.kernPlain)
                }
            }
            if !drafts.pending.isEmpty {
                StatementCard {
                    ForEach(Array(drafts.pending.enumerated()), id: \.element.id) { index, proposal in
                        if index > 0 { StatementRule() }
                        Button { sheet = .draft(proposal.id) } label: {
                            KernMoreRow(icon: "sparkles", color: Statement.accent, title: "A goal the coach drafted",
                                        detail: "Review it before it starts")
                        }
                        .buttonStyle(.kernPlain)
                    }
                }
            }
            questions
            dayCard
            dailySection
            periodSection(.week)
            periodSection(.month)
            longTermSection
            lookingBack
            if !paused.isEmpty { pausedSection }
            KernSettingsNote(text: "Only Move reaches the Fitness app: Apple keeps exercise minutes and stand hours for its own watch. Without a step goal, the day's steps are held against your own recent normal.")
        }
        .kernPage("Goals")
        .kernGoalsRouteDestinations()
        .task { await tracking.refresh(repo: repo) }
        .onDisappear { Task { await repo.refresh() } }
        .sheet(item: $sheet) { which in
            // LOCAL PATCH 216: Kern's own sheets (they were the original ones in Kern's ground).
            Group {
                switch which {
                case .journey(let id): KernJourneyView(goalId: id)
                case .edit(let id): KernPeriodGoalEditSheet(goalId: id) { refresh() }
                case .daily(let id): KernGoalActionEditorView(editingId: id, onSave: refresh)
                case .slot(let slot): KernDailyGoalSheet(slot: slot, onSave: refresh)
                case .draft(let id): KernCoachGoalSetupReviewView(proposalId: id, onFinish: refresh)
                case .longTermSetup: NavigationStack { KernLongTermGoalSetupView(onDone: { sheet = nil; refresh() }) }
                case .intro: KernGoalsIntroSheet()
                }
            }
            .environmentObject(repo)
        }
        .onAppear {
            // The explainer, once, on the first visit, and whenever What's New asks for it (as the original did).
            if !UserDefaults.standard.bool(forKey: GoalPrefs.introSeenKey) || GoalsIntroRequest.consume() { sheet = .intro }
        }
        .onReceive(NotificationCenter.default.publisher(for: GoalsIntroRequest.notification)) { _ in
            if GoalsIntroRequest.consume() { sheet = .intro }
        }
    }

    private func refresh() { Task { await tracking.refresh(repo: repo) } }

    /// A page of the goals area or of Settings, pushed on whatever stack this page is in.
    private func open<V: Hashable>(_ value: V) {
        push?(value)
    }

    // MARK: The ⋯ menu: new goals, the settings, the explainer

    private var menu: some View {
        Menu {
            Button("New weekly goal", systemImage: "plus") { open(GoalsRoute.setup(.week)) }
            Button("New monthly goal", systemImage: "plus") { open(GoalsRoute.setup(.month)) }
            Button("New long-term goal", systemImage: "flag") { sheet = .longTermSetup }
            Button("New daily goal", systemImage: "checkmark.circle") { sheet = .daily(nil) }
            Divider()
            Button("Goal settings", systemImage: "gearshape") { open(KernSettingsRoute.goals) }
            Button("How goals work", systemImage: "questionmark.circle") { sheet = .intro }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold)).foregroundStyle(Statement.dim)
                .frame(width: 36, height: 36)
                .background(Color.white.opacity(0.07), in: Circle())
        }
        .accessibilityLabel("Goal options")
    }

    // MARK: The day's goals: the rings and the steps

    private var dayCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            StatementSectionLabel(text: "Every day")
            StatementCard {
                Stepper(value: $move, in: 100...2_000, step: 10) {
                    ringGoal("Move", "\(Statement.whole(move)) kcal", KernRingGoals.moveColor)
                }
                StatementRule()
                Stepper(value: $exercise, in: 5...180, step: 5) {
                    ringGoal("Exercise", "\(exercise) min", KernRingGoals.exerciseColor)
                }
                StatementRule()
                Stepper(value: $stand, in: 6...16) {
                    ringGoal("Stand", "\(stand) h", KernRingGoals.standColor)
                }
                StatementRule()
                Stepper(value: $stepGoal, in: 0...30_000, step: 500) {
                    ringGoal("Steps", stepGoal > 0 ? stepGoal.formatted() : "Not set", Statement.text)
                }
            }
        }
    }

    private func ringGoal(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.kern(.footnote)).foregroundStyle(Statement.dim)
            Text(value).font(.kern(.title3, .bold)).monospacedDigit().foregroundStyle(color)
        }
        .padding(.vertical, 4)
    }

    // MARK: Daily goals (habits ticked or measured each day)

    private var dailyActions: [GoalAction] {
        actions.actions.filter { $0.isActive && !$0.hasEnded(today: today) }
    }

    @ViewBuilder private var dailySection: some View {
        let list = dailyActions
        StatementSectionLabel(text: "Daily goals")
        StatementCard {
            ForEach(Array(list.enumerated()), id: \.element.id) { index, action in
                if index > 0 { StatementRule() }
                dailyRow(action)
            }
            if !list.isEmpty { StatementRule() }
            addRow(list.isEmpty ? "Add a daily goal" : "Add another daily goal") { sheet = .daily(nil) }
        }
    }

    private func dailyRow(_ action: GoalAction) -> some View {
        let occurrence = tracking.todayActions.first { $0.action.id == action.id }
        let done = occurrence?.isCompleted ?? false
        let color = GoalActionOccurrence(action: action, day: today, isCompleted: false, isAutomatic: false)
            .identityColor(appleColors: appleColors)
        let tick: Bool = {
            if case .manual = action.requirement { return true }
            return false
        }()
        let state: String = {
            guard let occurrence else { return "Not due today" }
            if occurrence.isCompleted { return "Done today" }
            if occurrence.measured != nil { return occurrence.detailLine }
            return "Not done yet"
        }()
        return HStack(spacing: 12) {
            Button {
                if tick, let occurrence {
                    actions.toggleManual(action.id, day: occurrence.day)
                    StrandHaptic.selection.play()
                    refresh()
                } else {
                    edit(action)
                }
            } label: {
                Image(systemName: done ? "checkmark.circle.fill" : (tick ? "circle" : icon(action.requirement)))
                    .font(.system(size: 18, weight: .semibold)).foregroundStyle(done ? Statement.good : color)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.kernPlain)
            .accessibilityLabel(tick ? (done ? "Not done yet" : "Mark done") : "Change \(action.title)")
            Button { edit(action) } label: {
                goalText(title: action.title, detail: state, value: rowValue(action.requirement),
                         fraction: tick ? nil : (occurrence?.fraction ?? (done ? 1 : nil)), color: color)
            }
            .buttonStyle(.kernPlain)
        }
    }

    private func edit(_ action: GoalAction) {
        if let slot = DailyGoalSheet.Slot.allCases.first(where: { $0.current(in: actions.actions, today: today)?.id == action.id }) {
            sheet = .slot(slot)
        } else {
            sheet = .daily(action.id)
        }
    }

    private func rowValue(_ requirement: GoalAction.Requirement) -> String {
        switch requirement {
        case .journal: return "Journal"
        case .manual: return ""
        default: return requirement.displayLabel
        }
    }

    private func icon(_ requirement: GoalAction.Requirement) -> String {
        switch requirement {
        case .steps: return "figure.walk"
        case .sleep: return "moon.stars.fill"
        case .activeCalories: return "flame.fill"
        case .workout: return "figure.mixed.cardio"
        case .manual: return "checkmark.circle"
        case .journal: return "book.closed"
        }
    }

    // MARK: Weekly and monthly goals

    private func snapshots(_ period: PeriodGoal.Period) -> [PeriodGoalSnapshot] {
        tracking.periodSnapshots.filter { $0.goal.period == period && $0.goal.status == .active }
    }

    private var paused: [PeriodGoalSnapshot] { tracking.periodSnapshots.filter { $0.goal.status == .paused } }

    @ViewBuilder private func periodSection(_ period: PeriodGoal.Period) -> some View {
        let items = snapshots(period)
        let days = items.first?.periodDays
            ?? PeriodGoalTracker.periodDays(period, containing: today, calendar: TrainingPreferences.weekCalendar)
        let left = days.filter { $0 >= today }.count
        let label = period == .week ? "This week" : "This month"
        HStack(alignment: .firstTextBaseline) {
            StatementSectionLabel(text: label)
            Spacer()
            if !items.isEmpty {
                Text(left == 1 ? "ends today" : "\(left) days left").font(.kern(.caption)).foregroundStyle(Statement.dim)
                    .padding(.top, 8).padding(.horizontal, 4)
            }
        }
        StatementCard {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, snapshot in
                if index > 0 { StatementRule() }
                Button { open(GoalsRoute.detail(snapshot.id)) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: snapshot.goal.metric.icon).font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(snapshot.identityColor).frame(width: 30, height: 30)
                            .background(snapshot.identityColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        goalText(title: GoalFormat.shortName(snapshot.goal), detail: periodDetail(snapshot),
                                 detailColor: GoalStatusStyle.needsAttention(snapshot.state) || snapshot.state == .achieved
                                    ? snapshot.style.foreground : Statement.dim,
                                 value: GoalFormat.progress(snapshot),
                                 fraction: snapshot.state == .noData ? nil : snapshot.result.fraction,
                                 color: snapshot.identityColor)
                    }
                }
                .buttonStyle(.kernPlain)
                .contextMenu { periodMenu(snapshot) }
            }
            if items.count > 1 {
                StatementRule()
                Button { open(GoalsRoute.list(period)) } label: {
                    KernMoreRow(icon: "list.bullet", color: Statement.dim, title: "Change, pause or end one")
                }
                .buttonStyle(.kernPlain)
            }
            if !items.isEmpty { StatementRule() }
            addRow(period == .week ? "Add a weekly goal" : "Add a monthly goal") { open(GoalsRoute.setup(period)) }
        }
    }

    private func periodDetail(_ snapshot: PeriodGoalSnapshot) -> String {
        var parts = [snapshot.style.wordText]
        if snapshot.currentStreak > 1 {
            parts.append(snapshot.goal.period == .week ? "\(snapshot.currentStreak) weeks in a row"
                                                        : "\(snapshot.currentStreak) months in a row")
        }
        if let parent = snapshot.goal.parentGoalId.flatMap({ goals.goal(id: $0) }) {
            parts.append("for \(parent.title.isEmpty ? parent.kind.label.localizedCatalogValue : parent.title)")
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private func periodMenu(_ snapshot: PeriodGoalSnapshot) -> some View {
        Button("Change goal", systemImage: "slider.horizontal.3") { sheet = .edit(snapshot.id) }
        Menu {
            ForEach(CoachGoal.PauseReason.allCases) { reason in
                Button(reason.label.localizedCatalogValue) { periodGoals.pause(snapshot.id, reason: reason); refresh() }
            }
        } label: { Label("Pause", systemImage: "pause") }
        Button("End goal", systemImage: "flag.checkered") { periodGoals.end(snapshot.id); refresh() }
    }

    // MARK: Long-term goals

    private var longTerm: [GoalTrackingSnapshot] {
        let pinned = GoalPrefs.pinnedLongTermIds
        func rank(_ s: GoalTrackingSnapshot) -> Int {
            if pinned.contains(s.id) { return 0 }
            switch s.health {
            case .atRisk, .attention, .decisionNeeded: return 1
            default: return 2
            }
        }
        let all = tracking.snapshots.filter { $0.goal.status == .active || $0.goal.status == .paused }
        return all.enumerated().sorted { a, b in
            rank(a.element) != rank(b.element) ? rank(a.element) < rank(b.element) : a.offset < b.offset
        }.map(\.element)
    }

    @ViewBuilder private var longTermSection: some View {
        let items = longTerm
        StatementSectionLabel(text: "Further off")
        StatementCard {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, snapshot in
                if index > 0 { StatementRule() }
                longTermRow(snapshot)
                    .contextMenu {
                        let pinned = GoalPrefs.pinnedLongTermIds.contains(snapshot.id)
                        Button(pinned ? "Unpin from Today" : "Keep on Today", systemImage: pinned ? "pin.slash" : "pin") {
                            GoalPrefs.setPinned(snapshot.id, !pinned)
                            tracking.objectWillChange.send()
                        }
                        Button("Add a weekly goal for it", systemImage: "plus") { open(GoalsRoute.setup(.week)) }
                    }
            }
            if !items.isEmpty { StatementRule() }
            addRow("Add a long-term goal") { sheet = .longTermSetup }
        }
    }

    @ViewBuilder private func longTermRow(_ snapshot: GoalTrackingSnapshot) -> some View {
        let tint = appleColors ? CoachIconColors.color(for: "coach.goal.\(snapshot.goal.kind.rawValue)") : Statement.accent
        if let content = LongTermGoalContent(snapshot) {
            let attention = content.style.tone == .warning || content.style.tone == .critical
            Button { open(GoalsRoute.longTermDetail(snapshot.id)) } label: {
                HStack(spacing: 12) {
                    longTermIcon(GoalCatalog.template(for: snapshot.goal)?.icon ?? snapshot.goal.kind.icon, tint)
                    goalText(title: content.title,
                             detail: ([content.style.wordText] + [content.heroCaption].compactMap { $0 }).joined(separator: " · "),
                             detailColor: attention ? content.style.foreground : Statement.dim,
                             value: content.heroValue,
                             fraction: content.stats.first { $0.fraction != nil }?.fraction, color: tint)
                }
            }
            .buttonStyle(.kernPlain)
        } else {
            let style = GoalStatusStyle.of(snapshot.health)
            // LOCAL PATCH 222: the big number is the measured value, as on the other rows and in the coach list; the
            // target (the one every screen states, `displayTarget`) goes in the line under it. Showing the target
            // in the value's place read as "4 sessions/week" beside the list's "14", and as "7,0 km" for a run
            // goal with no run since it was set.
            let unit = snapshot.goal.kind.displayUnit
            let amount = { (v: Double) in "\(GoalTrackingSnapshot.amountText(v, snapshot.goal.kind)) \(unit)" }
            let targetText = snapshot.displayTarget.map { String(localized: "target \(amount($0))") }
            let byText = snapshot.goal.targetDate.map {
                String(localized: "by \($0.formatted(.dateTime.day().month(.abbreviated).year()))")
            }
            Button { sheet = .journey(snapshot.id) } label: {
                HStack(spacing: 12) {
                    longTermIcon(snapshot.goal.kind.icon, tint)
                    goalText(title: snapshot.displayTitle,
                             detail: ([style.wordText] + [targetText, byText].compactMap { $0 }).joined(separator: " · "),
                             detailColor: snapshot.health == .onTrack || snapshot.health == .building ? Statement.dim : style.foreground,
                             value: snapshot.measurement.map { amount($0.value) } ?? "",
                             fraction: snapshot.progressFraction, color: tint)
                }
            }
            .buttonStyle(.kernPlain)
        }
    }

    private func longTermIcon(_ symbol: String, _ tint: Color) -> some View {
        Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(tint)
            .frame(width: 30, height: 30)
            .background(tint.opacity(0.18), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: Looking back, paused goals

    @ViewBuilder private var lookingBack: some View {
        let lastWeek = snapshots(.week).compactMap(\.history.last)
        let achieved = lastWeek.filter { $0.outcome == .achieved }.count
        StatementSectionLabel(text: "Looking back")
        KernMoreList {
            Button { open(GoalsRoute.review) } label: {
                KernMoreRow(icon: "calendar", color: Statement.accent, title: "Weekly review",
                            detail: lastWeek.isEmpty ? "After your first full week" : "Last week: \(achieved) of \(lastWeek.count) achieved")
            }
            if tracking.motivation != nil {
                Button { open(GoalsRoute.badges) } label: {
                    KernMoreRow(icon: "rosette", color: Statement.energy, title: "Badges and records")
                }
            }
            Button { open(GoalsRoute.archive) } label: {
                KernMoreRow(icon: "archivebox", color: Statement.dim, title: "Ended goals")
            }
        }
        .buttonStyle(.kernPlain)
    }

    @ViewBuilder private var pausedSection: some View {
        Button { withAnimation(.snappy) { showPaused.toggle() } } label: {
            HStack {
                StatementSectionLabel(text: "Paused · \(paused.count)")
                Spacer()
                Image(systemName: showPaused ? "chevron.up" : "chevron.down").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Statement.dim).padding(.top, 8)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        if showPaused {
            StatementCard {
                ForEach(Array(paused.enumerated()), id: \.element.id) { index, snapshot in
                    if index > 0 { StatementRule() }
                    HStack {
                        Text(GoalFormat.title(snapshot.goal)).font(.kern(.subheadline))
                        Spacer()
                        Button("Resume") { periodGoals.resume(snapshot.id); refresh() }
                            .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.accent)
                            .buttonStyle(.kernPlain)
                    }
                    .frame(minHeight: 44)
                }
            }
        }
    }

    // MARK: Questions the original overview asked

    /// A weekly goal whose long-term goal ended, and a long-term rate goal with no weekly goal under it yet.
    @ViewBuilder private var questions: some View {
        let pending = PeriodGoalStore.pendingChainQuestions
        ForEach(periodGoals.openGoals.filter { pending.contains($0.id) }) { goal in
            StatementCard {
                Text("The goal \(GoalFormat.title(goal)) served has ended. Keep it running as a habit, or end it too?")
                    .font(.kern(.subheadline)).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 18) {
                    Button("Keep it") { answerChain(goal.id, keep: true) }
                    Button("End it") { answerChain(goal.id, keep: false) }
                }
                .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.accent).buttonStyle(.kernPlain)
                .padding(.top, 10)
            }
        }
        ForEach(linkCandidates) { goal in
            let name = goal.title.isEmpty ? goal.kind.label.localizedCatalogValue : goal.title
            StatementCard {
                Text("Add a weekly goal that steps up with \(name)?").font(.kern(.subheadline))
                    .fixedSize(horizontal: false, vertical: true)
                Text("Kern suggests each step at the start of a week; you confirm it.").font(.kern(.caption))
                    .foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
                HStack(spacing: 18) {
                    Button("Add weekly goal") { addLinkedWeekly(goal) }
                    Button("No thanks") { dismissLinkOffer(goal.id) }
                }
                .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.accent).buttonStyle(.kernPlain)
                .padding(.top, 10)
            }
        }
    }

    private var linkCandidates: [CoachGoal] {
        let dismissed = Set(UserDefaults.standard.stringArray(forKey: GoalsOverviewView.linkOfferDismissedKey) ?? [])
        let served = Set(periodGoals.openGoals.compactMap(\.parentGoalId))
        return goals.activeGoals.filter { goal in
            goal.status == .active && PeriodGoalTracker.rampMetric(for: goal.kind) != nil
                && !served.contains(goal.id) && !dismissed.contains(goal.id.uuidString)
        }
    }

    /// The original overview's `addLinkedWeekly`: the week's step on the way to the long-term goal.
    private func addLinkedWeekly(_ goal: CoachGoal) {
        guard let metric = PeriodGoalTracker.rampMetric(for: goal.kind) else { return }
        let start = goal.baseline ?? metric.defaultTarget(for: .week)
        var target = start
        if let end = goal.target, let date = goal.targetDate {
            let week = 7.0 * 86_400
            let total = max(1, Int((date.timeIntervalSince(goal.createdAt) / week).rounded()))
            let index = max(0, Int(Date().timeIntervalSince(goal.createdAt) / week))
            target = PeriodRampPlan.target(start: start, goal: end, totalWeeks: total, weekIndex: index,
                                           step: metric.step(for: .week))
        }
        let range = metric.range(for: .week)
        target = min(range.upperBound, max(range.lowerBound, target))
        let draft = PeriodGoal(metric: metric, period: .week, target: target, parentGoalId: goal.id)
        if periodGoals.canAdd(draft) == nil {
            periodGoals.commit(draft, today: today)
            StrandHaptic.commit.play()
        }
        dismissLinkOffer(goal.id)
        refresh()
    }

    private func dismissLinkOffer(_ id: UUID) {
        var dismissed = UserDefaults.standard.stringArray(forKey: GoalsOverviewView.linkOfferDismissedKey) ?? []
        dismissed.append(id.uuidString)
        UserDefaults.standard.set(dismissed, forKey: GoalsOverviewView.linkOfferDismissedKey)
        tracking.objectWillChange.send()
    }

    private func answerChain(_ id: UUID, keep: Bool) {
        var pending = PeriodGoalStore.pendingChainQuestions
        pending.remove(id)
        PeriodGoalStore.pendingChainQuestions = pending
        if keep {
            if let index = periodGoals.goals.firstIndex(where: { $0.id == id }) { periodGoals.goals[index].parentGoalId = nil }
        } else {
            periodGoals.end(id)
        }
        refresh()
    }

    // MARK: Parts

    /// A goal's words and its progress: the name, how it is going, the figure, and a bar when there is one.
    private func goalText(title: String, detail: String, detailColor: Color = Statement.dim, value: String,
                          fraction: Double?, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.kern(.subheadline, .medium)).foregroundStyle(Statement.text).lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if !value.isEmpty {
                    Text(value).font(.kern(.subheadline, .semibold)).monospacedDigit().foregroundStyle(Statement.text)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            if let fraction { KernBar(fraction: max(0, fraction), color: color, height: 5) }
            if !detail.isEmpty {
                Text(detail).font(.kern(.caption)).foregroundStyle(detailColor).lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func addRow(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "plus.circle.fill").font(.system(size: 18)).foregroundStyle(Statement.accent)
                    .frame(width: 30)
                Text(title).font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.accent)
                Spacer()
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
    }
}

/// The goals sheet of the Energy page: the goals home in a stack of its own, with a path so its rows push.
struct KernRingGoalsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            KernRingGoalsPage()
                .kernSettingsDestinations()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .kernPush(onto: $path)
        .presentationDetents([.large])
    }
}

extension View {
    /// The goals area's pages (a goal, a list, a new goal, the review, the badges), Kern's own since patch 216. Registered by the goals home, as the original overview registered `goalsRouteDestinations`.
    func kernGoalsRouteDestinations() -> some View {
        navigationDestination(for: GoalsRoute.self) { route in
            // LOCAL PATCH 216: Kern's pages (they were the original ones in Kern's ground).
            switch route {
            case .detail(let id): KernPeriodGoalDetailView(goalId: id)
            case .longTermDetail(let id): KernLongTermGoalPage(goalId: id)
            case .list(let period): KernPeriodGoalsListView(period: period)
            case .longTerm: KernCoachGoalJourneyView()
            case .archive: KernGoalsArchiveView()
            case .review: KernGoalsReviewScreen()
            case .settings: KernGoalsView()
            case .setup(let period): KernPeriodGoalSetupView(initialPeriod: period)
            case .badges: KernGoalBadgesView()
            }
        }
    }
}
