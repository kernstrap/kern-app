import SwiftUI
import StrandDesign
import StrandAnalytics

// LOCAL PATCH 216 (not upstream): the goals area's other pages as Kern pages. The list of one period's goals
// (`PeriodGoalsListView`), the ended goals (`GoalsArchiveView`), the weekly review (`GoalsReviewScreen`), the
// badges and records (`GoalBadgesView`), the long-term goals with their lifecycle (`CoachGoalJourneyView`) and
// the first-visit explainer (`GoalsIntroSheet`) were the original screens on Kern's ground (`kernForm`). Same
// stores, same calls, every fact and action; drawn with Kern's parts and the goal marks in KernGoalDetail.swift.

// MARK: - One period's goals

/// Every open weekly (or monthly) goal, sorted by whether it needs attention, with the order Today shows set by
/// moving goals up and down. Replaces `PeriodGoalsListView` on iOS.
struct KernPeriodGoalsListView: View {
    let period: PeriodGoal.Period
    @EnvironmentObject private var repo: Repository
    @ObservedObject private var store = PeriodGoalStore.shared
    @ObservedObject private var tracking = GoalTrackingStore.shared
    @State private var reordering = false

    private var snapshots: [PeriodGoalSnapshot] {
        tracking.periodSnapshots.filter { $0.goal.period == period && $0.goal.isOpen }
    }

    private var title: String { period == .week ? String(localized: "Weekly goals") : String(localized: "Monthly goals") }

    var body: some View {
        let items = snapshots
        let days = items.first?.periodDays ?? PeriodGoalTracker.periodDays(
            period, containing: Repository.localDayKey(Date()), calendar: TrainingPreferences.weekCalendar)
        let onCourse = items.filter { [.onTrack, .ahead, .achieved].contains($0.state) }.count
        StatementScreen {
            StatementHeader(title: title,
                            subtitle: (items.isEmpty ? String(localized: "No goals yet")
                                                     : String(localized: "\(onCourse) of \(items.count) on course"))
                                + " · " + GoalFormat.range(days)) {
                if items.count > 1 {
                    Button(reordering ? "Done" : "Arrange") { withAnimation(.snappy) { reordering.toggle() } }
                        .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.accent)
                        .buttonStyle(.kernPlain).kernReach()
                }
            }
            if reordering {
                arrangeList(items)
            } else {
                group(String(localized: "Needs attention"), items.filter { GoalStatusStyle.needsAttention($0.state) })
                group(String(localized: "On course"), items.filter { !GoalStatusStyle.needsAttention($0.state) && $0.state != .achieved })
                group(String(localized: "Achieved"), items.filter { $0.state == .achieved })
            }
            StatementCard {
                NavigationLink(value: GoalsRoute.setup(period)) {
                    HStack(spacing: 10) {
                        Image(systemName: "plus.circle.fill").font(.system(size: 18)).foregroundStyle(Statement.accent)
                        Text(period == .week ? "Add a weekly goal" : "Add a monthly goal")
                            .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.accent)
                        Spacer()
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
            }
        }
        .kernPage(title)
    }

    @ViewBuilder private func group(_ title: String, _ items: [PeriodGoalSnapshot]) -> some View {
        if !items.isEmpty {
            StatementSectionLabel(text: title)
            ForEach(items) { snapshot in
                NavigationLink(value: GoalsRoute.detail(snapshot.id)) {
                    StatementCard { KernPeriodGoalCard(snapshot: snapshot) }
                }
                .buttonStyle(.kernPlain)
            }
        }
    }

    /// The order Today shows, set by moving goals up and down.
    private func arrangeList(_ items: [PeriodGoalSnapshot]) -> some View {
        StatementCard {
            Text("Today shows the first three.").font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.bottom, 6)
            ForEach(Array(items.enumerated()), id: \.element.id) { index, snapshot in
                if index > 0 { StatementRule() }
                HStack(spacing: 10) {
                    Text("\(index + 1).").font(.kern(.footnote)).monospacedDigit().foregroundStyle(Statement.dim)
                    Text(GoalFormat.title(snapshot.goal)).font(.kern(.subheadline)).lineLimit(2)
                    Spacer()
                    Button { move(index, by: -1, count: items.count) } label: {
                        Image(systemName: "arrow.up").frame(width: 36, height: 36)
                    }
                    .disabled(index == 0)
                    .accessibilityLabel(Text("Move up"))
                    Button { move(index, by: 1, count: items.count) } label: {
                        Image(systemName: "arrow.down").frame(width: 36, height: 36)
                    }
                    .disabled(index == items.count - 1)
                    .accessibilityLabel(Text("Move down"))
                }
                .buttonStyle(.kernPlain)
                .foregroundStyle(Statement.accent)
            }
        }
    }

    private func move(_ index: Int, by delta: Int, count: Int) {
        let target = index + delta
        guard target >= 0, target < count else { return }
        store.move(fromOffsets: IndexSet(integer: index), toOffset: delta > 0 ? target + 1 : target, within: period)
        StrandHaptic.selection.play()
        Task { await tracking.refresh(repo: repo) }
    }
}

/// One weekly or monthly goal as a card's content: icon, name, period, state; its days or bar; what is left;
/// the last periods as chips.
private struct KernPeriodGoalCard: View {
    let snapshot: PeriodGoalSnapshot

    var body: some View {
        let goal = snapshot.goal
        let r = snapshot.result
        let identity = snapshot.identityColor
        let tint = KernGoalLook.track(snapshot)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: goal.metric.icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(identity)
                    .frame(width: 30, height: 30)
                    .background(identity.opacity(0.18), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(GoalFormat.title(goal)).font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.text)
                        .lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Text(caption).font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(GoalFormat.progress(snapshot)).font(.kern(.subheadline, .semibold)).monospacedDigit().lineLimit(1)
                    KernGoalLook.stateLabel(snapshot.style, font: .kern(.caption, .medium))
                }
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Statement.faint)
            }
            let counts = goal.metric.aggregation == .count || goal.metric.aggregation == .hitDays
            if counts && goal.period == .week {
                KernGoalDots(days: snapshot.dayDots(), tint: tint, diameter: 18)
            } else if goal.metric.aggregation == .average {
                KernGoalColumns(values: snapshot.dayValues.enumerated().map { $0.offset <= snapshot.todayIndex ? $0.element : nil },
                                target: r.target, tint: tint, height: 34)
            } else {
                KernGoalPace(fraction: r.fraction, pace: snapshot.state == .achieved ? nil : r.paceFraction, tint: tint,
                             height: 6, segments: snapshot.trackSegments)
            }
            Text(GoalFormat.remainingLine(snapshot)).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            if !snapshot.history.isEmpty { KernGoalPeriodChips(snapshot: snapshot) }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(GoalFormat.accessibility(snapshot)))
        .accessibilityAddTraits(.isButton)
    }

    private var caption: String {
        let goal = snapshot.goal
        var parts: [String] = [goal.period == .week ? String(localized: "Week") : String(localized: "Month")]
        if goal.oneOffPeriodStart != nil {
            parts.append(goal.period == .week ? String(localized: "only this week") : String(localized: "only this month"))
        }
        return parts.joined(separator: " · ")
    }
}

/// The last periods as compact chips, the running one hollow, and the series when there is one.
private struct KernGoalPeriodChips: View {
    let snapshot: PeriodGoalSnapshot

    var body: some View {
        HStack(spacing: 4) {
            ForEach(snapshot.history.suffix(8)) { entry in
                Capsule(style: .continuous)
                    .fill(KernGoalLook.color(GoalStatusStyle.of(entry.outcome).tone).opacity(entry.outcome == .noData ? 0.3 : 1))
                    .frame(width: 18, height: 6)
            }
            Spacer().frame(width: 4)
            Capsule(style: .continuous).strokeBorder(KernGoalLook.track(snapshot), lineWidth: 1.5).frame(width: 18, height: 6)
            Spacer()
            if snapshot.currentStreak > 0 {
                Text(snapshot.goal.period == .week ? String(localized: "\(snapshot.currentStreak) weeks in a row")
                                                   : String(localized: "\(snapshot.currentStreak) months in a row"))
                    .font(.kern(.caption)).foregroundStyle(Statement.dim)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(snapshot.history.suffix(8).map { GoalStatusStyle.of($0.outcome).wordText }.joined(separator: ", ")))
    }
}

// MARK: - Ended goals

/// Ended weekly, monthly and daily goals with how they went, and the way to the past long-term goals.
/// Replaces `GoalsArchiveView` on iOS.
struct KernGoalsArchiveView: View {
    @ObservedObject private var store = PeriodGoalStore.shared
    @ObservedObject private var longTerm = CoachGoalStore.shared
    @ObservedObject private var actions = GoalActionStore.shared

    var body: some View {
        let ended = store.goals.filter { $0.status == .ended }.sorted { ($0.endedAt ?? $0.createdAt) > ($1.endedAt ?? $1.createdAt) }
        let past = longTerm.goals.filter { [.achieved, .abandoned, .archived].contains($0.status) }
        let today = Repository.localDayKey(Date())
        let endedDaily = actions.actions.filter { $0.hasEnded(today: today) }.sorted { ($0.endsOn ?? "") > ($1.endsOn ?? "") }
        StatementScreen {
            StatementHeader(title: String(localized: "Ended goals"), subtitle: String(localized: "Ended goals keep their history here."))
            if ended.isEmpty && past.isEmpty && endedDaily.isEmpty {
                KernSettingsNote(text: String(localized: "Nothing here yet."))
            }
            if !ended.isEmpty {
                StatementSectionLabel(text: String(localized: "Weekly and monthly"))
                StatementCard {
                    ForEach(Array(ended.enumerated()), id: \.element.id) { index, goal in
                        if index > 0 { StatementRule() }
                        let results = store.results(for: goal.id)
                        let achieved = results.filter { $0.outcome == .achieved }.count
                        KernRow(label: GoalFormat.title(goal),
                                detail: results.isEmpty ? String(localized: "No finished period")
                                                        : String(localized: "Reached \(achieved) of \(results.count)"),
                                stacked: true) {
                            Menu {
                                Button("Delete", systemImage: "trash", role: .destructive) { store.remove(goal.id) }
                            } label: {
                                Image(systemName: "ellipsis").foregroundStyle(Statement.dim).frame(width: 32, height: 32)
                            }
                            .accessibilityLabel(Text("Options"))
                        }
                        .contextMenu { Button("Delete", role: .destructive) { store.remove(goal.id) } }
                    }
                }
            }
            if !endedDaily.isEmpty {
                StatementSectionLabel(text: String(localized: "Daily"))
                StatementCard {
                    ForEach(Array(endedDaily.enumerated()), id: \.element.id) { index, action in
                        if index > 0 { StatementRule() }
                        KernRow(label: action.title, detail: endedLine(action), stacked: true) {
                            Menu {
                                Button("Delete", systemImage: "trash", role: .destructive) { actions.remove(action.id) }
                            } label: {
                                Image(systemName: "ellipsis").foregroundStyle(Statement.dim).frame(width: 32, height: 32)
                            }
                            .accessibilityLabel(Text("Options"))
                        }
                        .contextMenu { Button("Delete", role: .destructive) { actions.remove(action.id) } }
                    }
                }
            }
            if !past.isEmpty {
                KernMoreList {
                    NavigationLink(value: GoalsRoute.longTerm) {
                        KernMoreRow(icon: "flag.checkered", color: Statement.accent,
                                    title: String(localized: "Past long-term goals: \(past.count)"))
                    }
                }
                .buttonStyle(.kernPlain)
            }
        }
        .kernPage(String(localized: "Ended goals"))
    }

    private func endedLine(_ action: GoalAction) -> String {
        let label = action.requirement.displayLabel
        guard let endsOn = action.endsOn, let date = PeriodGoalTracker.date(endsOn, calendar: .autoupdatingCurrent) else {
            return label
        }
        if label.isEmpty { return String(localized: "Ended \(date.formatted(.dateTime.day().month(.abbreviated).year()))") }
        return String(localized: "\(label) · ended \(date.formatted(.dateTime.day().month(.abbreviated).year()))")
    }
}

// MARK: - Looking back

/// How the last finished week and month went, against the period before, with a one-tap way to adjust the
/// next one. Replaces `GoalsReviewScreen` on iOS (the weekly digest keeps embedding `GoalsReviewBlock`).
struct KernGoalsReviewScreen: View {
    var body: some View {
        StatementScreen {
            StatementHeader(title: String(localized: "Looking back"), subtitle: String(localized: "How your last week and month went."))
            KernGoalsReviewBlock(period: .week)
            KernGoalsReviewBlock(period: .month)
            KernSettingsNote(text: String(localized: "Earlier weeks are in Trends, in the week in review."))
        }
        .kernPage(String(localized: "Looking back"))
    }
}

/// One finished period's goals: the original `GoalsReviewBlock` for the last finished period, in Kern's parts.
private struct KernGoalsReviewBlock: View {
    let period: PeriodGoal.Period
    @EnvironmentObject private var repo: Repository
    @ObservedObject private var store = PeriodGoalStore.shared
    @ObservedObject private var tracking = GoalTrackingStore.shared

    private struct Line: Identifiable {
        let id: UUID
        let goal: PeriodGoal
        let entry: PeriodGoalSnapshot.HistoryEntry
        let previous: PeriodGoalSnapshot.HistoryEntry?
        let snapshot: PeriodGoalSnapshot
    }

    private var lines: [Line] {
        tracking.periodSnapshots.filter { $0.goal.period == period }.compactMap { snapshot in
            guard let index = snapshot.history.indices.last else { return nil }
            return Line(id: snapshot.id, goal: snapshot.goal, entry: snapshot.history[index],
                        previous: index > 0 ? snapshot.history[index - 1] : nil, snapshot: snapshot)
        }
    }

    var body: some View {
        let items = lines
        if !items.isEmpty {
            let achieved = items.filter { $0.entry.outcome == .achieved }.count
            let previousAchieved = items.compactMap(\.previous).filter { $0.outcome == .achieved }.count
            StatementSectionLabel(text: period == .week ? String(localized: "Last week") : String(localized: "Last month"))
            StatementCard {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(achieved) of \(items.count) achieved").font(.kern(.title3, .semibold))
                    Spacer()
                    if items.contains(where: { $0.previous != nil }) {
                        let delta = achieved - previousAchieved
                        Text(delta == 0 ? String(localized: "same as before")
                             : (delta > 0 ? String(localized: "+\(delta) on the period before")
                                          : String(localized: "\(delta) on the period before")))
                            .font(.kern(.caption)).foregroundStyle(Statement.dim)
                    }
                }
                .padding(.bottom, 6)
                ForEach(items) { line in
                    StatementRule()
                    let style = GoalStatusStyle.of(line.entry.outcome)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(GoalFormat.shortName(line.goal)).font(.kern(.subheadline))
                            Spacer()
                            KernGoalLook.stateLabel(style, font: .kern(.caption, .medium))
                        }
                        KernBar(fraction: line.entry.fraction, color: KernGoalLook.color(style.tone), height: 5)
                        Text("\(GoalFormat.amount(line.entry.value, line.goal.metric)) of \(GoalFormat.amount(line.entry.target, line.goal.metric))")
                            .font(.kern(.caption)).foregroundStyle(Statement.dim)
                    }
                    .padding(.vertical, 9)
                }
                if let sentence = summarySentence(items) {
                    Text(sentence).font(.kern(.footnote)).foregroundStyle(Statement.body)
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                }
                nextPeriodSuggestions(items)
            }
        }
    }

    private func summarySentence(_ items: [Line]) -> String? {
        if let best = items.filter({ $0.entry.outcome == .achieved }).max(by: { $0.entry.fraction < $1.entry.fraction }) {
            return String(localized: "\(GoalFormat.shortName(best.goal)) went best: \(Int((best.entry.fraction * 100).rounded())) % of the target.")
        }
        if let closest = items.max(by: { $0.entry.fraction < $1.entry.fraction }), closest.entry.fraction > 0 {
            return String(localized: "Closest: \(GoalFormat.shortName(closest.goal)) at \(Int((closest.entry.fraction * 100).rounded())) %.")
        }
        return nil
    }

    @ViewBuilder private func nextPeriodSuggestions(_ items: [Line]) -> some View {
        let adjustable = items.compactMap { line -> (Line, Double)? in
            guard let suggestion = GoalMaintenance.adjustment(for: line.snapshot) else { return nil }
            return (line, suggestion)
        }
        if !adjustable.isEmpty {
            StatementRule().padding(.top, 10)
            Text(period == .week ? "Next week" : "Next month").font(.kern(.subheadline, .semibold)).padding(.top, 10)
            ForEach(adjustable, id: \.0.id) { line, value in
                HStack {
                    Text("\(GoalFormat.shortName(line.goal)): \(GoalFormat.amount(value, line.goal.metric))?").font(.kern(.footnote))
                    Spacer()
                    Button("Take it") {
                        store.setTarget(line.id, value, today: Repository.localDayKey(Date()))
                        StrandHaptic.commit.play()
                        Task { await tracking.refresh(repo: repo) }
                    }
                    .font(.kern(.footnote, .semibold)).foregroundStyle(Statement.accent)
                    .buttonStyle(.kernPlain).kernReach(8)
                }
                .frame(minHeight: 36)
            }
        }
    }
}

// MARK: - Badges and records

/// Personal records, the badge count and the next badge, then every badge by family: earned ones in colour with
/// their date, the rest as outlines. Opening it marks the badges as seen. Replaces `GoalBadgesView` on iOS.
struct KernGoalBadgesView: View {
    @ObservedObject private var tracking = GoalTrackingStore.shared

    var body: some View {
        StatementScreen {
            StatementHeader(title: String(localized: "Achievements"), subtitle: String(localized: "Earned from your own data, on this device."))
            if let motivation = tracking.motivation {
                recordsCard(motivation)
                summaryCard(motivation)
                ForEach(GoalMotivation.BadgeFamily.allCases, id: \.self) { family in
                    let items = motivation.badges.filter { $0.family == family }
                    StatementCard {
                        StatementCardTitle(title: family.title, note: "\(items.filter(\.isEarned).count)/\(items.count)")
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 10, alignment: .top)], spacing: 14) {
                            ForEach(items) { KernBadgeMedal(badge: $0, diameter: 60) }
                        }
                    }
                }
            } else {
                KernSettingsNote(text: String(localized: "Badges are switched off in the goal settings."))
            }
        }
        .kernPage(String(localized: "Achievements"))
        .onAppear {
            if let motivation = tracking.motivation { GoalPrefs.markBadgesSeen(motivation.earned.map(\.id)) }
        }
    }

    private func summaryCard(_ motivation: GoalMotivationSnapshot) -> some View {
        let next = GoalMotivation.BadgeFamily.allCases
            .compactMap { GoalMotivation.nextBadge(in: $0, badges: motivation.badges,
                                                   progressValue: motivation.progressValue(for: $0)) }
            .max { $0.fraction < $1.fraction }
        return StatementCard {
            StatementCardTitle(title: String(localized: "Badges"), note: "\(motivation.earned.count)/\(motivation.badges.count)")
            if motivation.earned.isEmpty {
                Text("Your first badge comes with your first 10,000-step day or your first reached weekly goal.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(motivation.earned.prefix(3)) { badge in
                        KernBadgeMedal(badge: badge, diameter: 56).frame(maxWidth: .infinity)
                    }
                }
            }
            if let next {
                StatementRule().padding(.vertical, 10)
                HStack(spacing: 12) {
                    KernBadgeMedal(badge: next.badge, diameter: 40, showsCaption: false)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(String(localized: "Next: \(next.badge.title)")).font(.kern(.subheadline, .semibold))
                        KernBar(fraction: next.fraction, color: KernBadgeMedal.tint(next.badge.family), height: 6)
                    }
                }
            }
        }
    }

    private func recordsCard(_ motivation: GoalMotivationSnapshot) -> some View {
        let r = motivation.records
        return StatementCard {
            StatementCardTitle(title: String(localized: "Personal records"))
            if let day = r.bestStepDay {
                record("trophy.fill", String(localized: "Best day"), String(localized: "\(day.steps.formatted()) steps"), date: day.day)
            }
            if let week = r.bestStepWeek {
                record("calendar", String(localized: "Best week"), String(localized: "\(week.steps.formatted()) steps"), date: week.start)
            }
            if let week = r.mostWorkoutsWeek {
                record("figure.run", String(localized: "Most workouts in a week"), "\(week.count)", date: week.start)
            }
            if r.longestStepStreak > 0 {
                record("flame.fill", String(localized: "Longest step streak"), String(localized: "\(r.longestStepStreak) days"), date: nil)
            }
            if r.bestStepDay == nil && r.mostWorkoutsWeek == nil {
                Text("Records appear once there are steps or workouts on record.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim)
            }
        }
    }

    private func record(_ symbol: String, _ label: String, _ value: String, date: String?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(Statement.energy)
                .frame(width: 22).accessibilityHidden(true)
            KernRow(label: label,
                    detail: date.flatMap { PeriodGoalTracker.date($0, calendar: .autoupdatingCurrent) }?
                        .formatted(.dateTime.day().month(.abbreviated).year()),
                    stacked: true, value: value)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A badge as a medal: filled in its family's colour once earned, a dashed outline with the figure while ahead.
private struct KernBadgeMedal: View {
    let badge: GoalMotivation.Badge
    var diameter: CGFloat = 58
    var showsCaption = true

    static func tint(_ family: GoalMotivation.BadgeFamily) -> Color {
        let apple = UserDefaults.standard.object(forKey: AppleInspiredColorsPrefs.enabledKey) as? Bool
            ?? AppleInspiredColorsPrefs.defaultEnabled
        return apple ? family.tint(appleColors: true) : Statement.accent
    }

    var body: some View {
        let tint = Self.tint(badge.family)
        VStack(spacing: 5) {
            ZStack {
                if badge.isEarned {
                    Circle().fill(LinearGradient(colors: [tint, tint.opacity(0.75)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Circle().strokeBorder(Color.white.opacity(0.3), lineWidth: 2).padding(4)
                } else {
                    Circle().fill(Statement.raised.opacity(0.5))
                    Circle().strokeBorder(Statement.faint, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }
                VStack(spacing: 0) {
                    Image(systemName: badge.family.symbol).font(.system(size: diameter * 0.29, weight: .bold))
                    Text(badge.shortValue).font(.kern(size: diameter * 0.17, .bold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.4).frame(maxWidth: diameter * 0.78)
                }
                .foregroundStyle(badge.isEarned ? Statement.ground : Statement.dim)
            }
            .frame(width: diameter, height: diameter)
            if showsCaption {
                Text(badge.title).font(.kern(.caption))
                    .foregroundStyle(badge.isEarned ? Statement.text : Statement.dim)
                    .multilineTextAlignment(.center).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if let day = badge.earnedOn, let date = PeriodGoalTracker.date(day, calendar: .autoupdatingCurrent) {
                    Text(date.formatted(.dateTime.day().month(.abbreviated).year())).font(.kern(.caption2)).foregroundStyle(Statement.faint)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(badge.isEarned ? String(localized: "Badge: \(badge.title)")
                                                : String(localized: "Badge ahead: \(badge.title)")))
    }
}

// MARK: - Long-term goals and their lifecycle

/// The long-term goals as the coach keeps them: how they stand at a glance, each goal's weeks, measurement and
/// route, its next step and the decision when its date has passed; editing, pausing, closing, setting aside and
/// deleting; adding one with the guided setup or the one-page editor; the coach's drafts; past goals. The goals
/// home shows the same goals as rows; this page is where their lifecycle lives (and the archive's "Past
/// long-term goals" leads here). Replaces `CoachGoalJourneyView` on iOS.
struct KernCoachGoalJourneyView: View {
    @EnvironmentObject private var coach: AICoachEngine
    @EnvironmentObject private var repo: Repository
    @ObservedObject private var goalStore = CoachGoalStore.shared
    @ObservedObject private var actionStore = GoalActionStore.shared
    @ObservedObject private var trackingStore = GoalTrackingStore.shared
    @ObservedObject private var proposalStore = CoachGoalSetupProposalStore.shared
    @AppStorage(AppleInspiredColorsPrefs.enabledKey) private var appleColors = AppleInspiredColorsPrefs.defaultEnabled

    private enum GoalSheet: Identifiable {
        case edit(UUID), newGoal, journey(UUID), proposal(UUID)
        var id: String {
            switch self {
            case .edit(let id): return "edit-\(id)"
            case .newGoal: return "newGoal"
            case .journey(let id): return "journey-\(id)"
            case .proposal(let id): return "proposal-\(id)"
            }
        }
    }
    @State private var goalSheet: GoalSheet?
    /// Pushed, not presented: this page can sit inside a sheet, and a sheet from a sheet reset the wizard.
    @State private var showGuidedSetup = false
    // Literal titles and stored bindings, as the original (#goal-journey-freeze).
    @State private var setAsideGoalId: UUID?
    @State private var showSetAsideConfirm = false
    @State private var deleteGoalId: UUID?
    @State private var showDeleteConfirm = false
    @State private var pauseGoalId: UUID?
    @State private var showPauseConfirm = false
    @State private var showPastGoals = true

    private var activeGoals: [CoachGoal] { goalStore.activeGoals }
    private var canAddMore: Bool { activeGoals.count < CoachGoalStore.maxActiveGoals }

    var body: some View {
        StatementScreen {
            StatementHeader(title: String(localized: "Long-term goals"), subtitle: String(localized: "Each goal's weeks, route and next step"))
            if !proposalStore.pending.isEmpty { draftsCard }
            if !activeGoals.isEmpty { portfolioSummary }
            ForEach(sortedActiveGoals) { goalCard($0) }
            if canAddMore {
                addGoalSection
            } else {
                KernSettingsNote(text: String(localized: "You have the maximum of \(CoachGoalStore.maxActiveGoals) active goals. Set one aside or close one out to add another."))
            }
            if !pastGoals.isEmpty { pastGoalsSection }
        }
        .kernPage(String(localized: "Long-term goals"))
        .task { await trackingStore.refresh(repo: repo) }
        // LOCAL PATCH 221: an edited target showed the old one until relaunch (tap-through 7 Dec).
        .onChange(of: goalStore.goals) { _, _ in refreshTracking() }
        .sheet(item: $goalSheet, onDismiss: refreshTracking) { which in
            switch which {
            // LOCAL PATCH 218: the one-page editor is Kern's (KernGoalEditing.swift).
            case .edit(let id): KernCoachGoalEditorView(isOnboarding: false, editingGoalId: id)
            case .newGoal: KernCoachGoalEditorView(isOnboarding: false)
            case .journey(let id): KernJourneyView(goalId: id).environmentObject(coach)
            case .proposal(let id): KernCoachGoalSetupReviewView(proposalId: id, onFinish: refreshTracking)
            }
        }
        .navigationDestination(isPresented: $showGuidedSetup) {
            KernCoachGoalOnboardingFlow(pushed: true) {   // LOCAL PATCH 218: Kern's guided set-up
                UserDefaults.standard.set(true, forKey: CoachView.goalOnboardingAskedKey)
            }
        }
        .confirmationDialog("Set this goal aside?", isPresented: $showSetAsideConfirm, titleVisibility: .visible) {
            if let id = setAsideGoalId {
                Button("Injury or health") { goalStore.setAside(id, reason: "injury or health"); refreshTracking() }
                Button("Life got busy") { goalStore.setAside(id, reason: "life got busy"); refreshTracking() }
                Button("Priorities changed") { goalStore.setAside(id, reason: "priorities changed"); refreshTracking() }
                Button("No particular reason") { goalStore.setAside(id, reason: ""); refreshTracking() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It stays in your history. Nothing is lost, and there's nothing to justify.")
        }
        .confirmationDialog("Delete this goal?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            if let id = deleteGoalId {
                Button("Delete goal", role: .destructive) {
                    goalStore.remove(id)
                    actionStore.removeGoal(id)
                    GoalContributionStore.shared.removeGoal(id)
                    refreshTracking()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the goal and its history from the device. There is no undo.")
        }
        .confirmationDialog("Pause this goal?", isPresented: $showPauseConfirm, titleVisibility: .visible) {
            if let id = pauseGoalId {
                ForEach(CoachGoal.PauseReason.allCases) { reason in
                    Button(reason.label.localizedCatalogValue) { goalStore.pause(id, reason: reason); refreshTracking() }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Goal monitoring and flexible streaks freeze. Existing planned sessions stay in Your plan.")
        }
    }

    private func confirmSetAside(_ id: UUID) { setAsideGoalId = id; showSetAsideConfirm = true }
    private func confirmDelete(_ id: UUID) { deleteGoalId = id; showDeleteConfirm = true }
    private func confirmPause(_ id: UUID) { pauseGoalId = id; showPauseConfirm = true }
    private func refreshTracking() { Task { await trackingStore.refresh(repo: repo) } }

    private var sortedActiveGoals: [CoachGoal] {
        activeGoals.sorted { lhs, rhs in
            let lh = trackingStore.snapshot(for: lhs.id)?.health.rawValue ?? GoalTrackingSnapshot.Health.building.rawValue
            let rh = trackingStore.snapshot(for: rhs.id)?.health.rawValue ?? GoalTrackingSnapshot.Health.building.rawValue
            if lh != rh { return lh < rh }
            return (lhs.targetDate ?? .distantFuture) < (rhs.targetDate ?? .distantFuture)
        }
    }

    private var pastGoals: [CoachGoal] {
        goalStore.goals
            .filter { $0.status == .achieved || $0.status == .abandoned || $0.status == .archived }
            .sorted { ($0.closure?.date ?? $0.createdAt) > ($1.closure?.date ?? $1.createdAt) }
    }

    private func tint(_ goal: CoachGoal) -> Color {
        appleColors ? CoachIconColors.color(for: "coach.goal.\(goal.kind.rawValue)") : Statement.accent
    }

    /// The coach's goal drafts still waiting for review.
    private var draftsCard: some View {
        StatementCard {
            ForEach(Array(proposalStore.pending.enumerated()), id: \.element.id) { index, proposal in
                if index > 0 { StatementRule() }
                Button { goalSheet = .proposal(proposal.id) } label: {
                    KernMoreRow(icon: "sparkles", color: Statement.accent, title: String(localized: "A goal the coach drafted"),
                                detail: CoachSetupDraftsCard.summary(proposal))
                }
                .buttonStyle(.kernPlain)
            }
        }
    }

    private var portfolioSummary: some View {
        let snapshots = activeGoals.compactMap { trackingStore.snapshot(for: $0.id) }
        let stable = snapshots.filter { $0.health == .onTrack }.count
        let attention = snapshots.filter { $0.health == .attention }.count
        let action = snapshots.filter { $0.health == .atRisk || $0.health == .decisionNeeded }.count
        return StatementCard(lifted: true) {
            StatementCardTitle(title: String(localized: "Your goals at a glance"))
            HStack(alignment: .top, spacing: 0) {
                KernStat(label: String(localized: "On track"), value: "\(stable)")
                // LOCAL PATCH 223: the cards' own words, so "action 3" over cards saying "At risk" reads as one count.
                KernStat(label: String(localized: "Needs attention"), value: "\(attention)")
                KernStat(label: String(localized: "At risk"), value: "\(action)")
            }
            if let first = sortedActiveGoals.first, let snapshot = trackingStore.snapshot(for: first.id) {
                Text(snapshot.localizedNextAction).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
            }
        }
    }

    private var addGoalSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { showGuidedSetup = true } label: {
                Label(activeGoals.isEmpty ? "Set up with a few questions" : "Add another goal", systemImage: "sparkles")
            }
            .buttonStyle(KernButtonStyle())
            .accessibilityHint("A short, guided setup.")
            Button { goalSheet = .newGoal } label: {
                Text(activeGoals.isEmpty ? "Or fill it in all at once" : "Add without the questions")
            }
            .buttonStyle(KernButtonStyle(kind: .secondary))
        }
    }

    private func goalCard(_ goal: CoachGoal) -> some View {
        let snapshot = trackingStore.snapshot(for: goal.id)
        return StatementCard {
            HStack(spacing: 10) {
                Button { goalSheet = .journey(goal.id) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: goal.kind.icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(tint(goal))
                            .frame(width: 30, height: 30)
                            .background(tint(goal).opacity(0.18), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(goal.title.isEmpty ? goal.kind.label.localizedCatalogValue : goal.title)
                                .font(.kern(.subheadline, .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                            if let snapshot {
                                Text(LocalizedStringKey(snapshot.health.label)).font(.kern(.caption, .medium))
                                    .foregroundStyle(KernGoalLook.color(snapshot.health.tone))
                            } else {
                                Text(goalSubtitle(goal)).font(.kern(.caption)).foregroundStyle(Statement.dim)
                            }
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Statement.faint)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                .accessibilityLabel("Open your \(goal.kind.label.localizedCatalogValue) journey: progress, route and plan history")
                manageMenu(goal)
            }
            if let snapshot {
                StatementRule().padding(.vertical, 10)
                trackingSummary(snapshot)
            }
        }
    }

    /// Edit, pause or resume, achieved, set aside, delete: rare and mostly one-way, so behind a menu.
    private func manageMenu(_ goal: CoachGoal) -> some View {
        Menu {
            Button("Edit goal", systemImage: "slider.horizontal.3") { goalSheet = .edit(goal.id) }
            Divider()
            if goal.status == .paused {
                Button("Resume", systemImage: "play") { goalStore.resume(goal.id); refreshTracking() }
            } else {
                Button("Pause", systemImage: "pause") { confirmPause(goal.id) }
            }
            Button("Achieved", systemImage: "checkmark.seal") { goalStore.markAchieved(goal.id); refreshTracking() }
            Button("Set aside", systemImage: "moon.zzz") { confirmSetAside(goal.id) }
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete(goal.id) }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(Statement.dim)
                .frame(width: 36, height: 36).background(Color.white.opacity(0.07), in: Circle())
        }
        .accessibilityLabel("Manage this goal: edit, pause, mark achieved, set aside or delete")
    }

    @ViewBuilder private func trackingSummary(_ snapshot: GoalTrackingSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            KernGoalWeekChips(recent: snapshot.recentWeeks, current: snapshot.currentWeek)
            HStack(spacing: 8) {
                Text(weekProgressLine(snapshot))
                Spacer(minLength: 8)
                if snapshot.currentStreak > 0 || snapshot.bestStreak > 0 {
                    Text("Series \(snapshot.currentStreak) · best \(snapshot.bestStreak)")
                }
            }
            .font(.kern(.footnote)).foregroundStyle(Statement.dim)
            if let line = snapshot.measurementLine {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(line).font(.kern(.subheadline)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    // LOCAL PATCH 223: named as the trend, so it doesn't read as a second verdict beside the
                    // goal's health ("At risk" over "Behind" looked like two answers to one question).
                    (Text("Trend") + Text(" · ") + Text(JourneyExplain.label(for: snapshot.trend.verdict))).font(.kern(.caption, .medium))
                        .foregroundStyle(trendColor(snapshot.trend.verdict))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(Statement.raised))
                }
                if let fraction = snapshot.progressFraction {
                    KernBar(fraction: fraction, color: Statement.good, height: 6)
                }
                if let note = overshootNote(snapshot) {
                    Text(note).font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
                if let route = snapshot.routeLine {
                    Text(route).font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(snapshot.localizedNextAction).font(.kern(.footnote)).foregroundStyle(Statement.body)
                .fixedSize(horizontal: false, vertical: true)
            if snapshot.health == .decisionNeeded, (ProactiveCoach.daysPastTarget(snapshot.goal) ?? 0) >= 1 {
                HStack(spacing: 18) {
                    Button("I reached it") { goalStore.markAchieved(snapshot.id); refreshTracking() }
                    Button("Extend") { goalSheet = .edit(snapshot.id) }
                    Button("Set aside") { confirmSetAside(snapshot.id) }
                }
                .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.accent).buttonStyle(.kernPlain)
                .padding(.top, 4)
            }
        }
    }

    private func trendColor(_ verdict: JourneyExplain.TrendVerdict) -> Color {
        switch verdict {
        case .ahead: return Statement.good
        case .onTrack: return Statement.accent
        case .behind: return KernSoft.amber
        case .notMeasurable: return Statement.dim
        }
    }

    private func weekProgressLine(_ snapshot: GoalTrackingSnapshot) -> String {
        let week = snapshot.currentWeek
        guard week.planned > 0 else { return String(localized: "Nothing planned this week") }
        let required = GoalTrackingEngine.requiredCompletions(for: week.planned)
        return String(localized: "\(week.completed) of \(week.planned) done · \(required) needed")
    }

    private func overshootNote(_ snapshot: GoalTrackingSnapshot) -> String? {
        guard let raw = snapshot.rawProgressFraction else { return nil }
        if raw < 0 { return String(localized: "Currently behind your starting point.") }
        if raw > 1 { return String(localized: "Past your target: worth closing this goal or setting a new one.") }
        return nil
    }

    @ViewBuilder private var pastGoalsSection: some View {
        Button { withAnimation(.snappy) { showPastGoals.toggle() } } label: {
            HStack {
                StatementSectionLabel(text: String(localized: "Past goals · \(pastGoals.count)"))
                Spacer()
                Image(systemName: showPastGoals ? "chevron.up" : "chevron.down").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Statement.dim).padding(.top, 8)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        if showPastGoals {
            StatementCard {
                ForEach(Array(pastGoals.enumerated()), id: \.element.id) { index, goal in
                    if index > 0 { StatementRule() }
                    Button { goalSheet = .journey(goal.id) } label: {
                        KernSettingsRowLabel(title: goal.title.isEmpty ? goal.kind.label.localizedCatalogValue : goal.title,
                                             detail: pastGoalLine(goal),
                                             symbol: goal.status == .achieved ? "checkmark.seal.fill" : "archivebox.fill",
                                             tint: goal.status == .achieved ? Statement.good : Statement.dim)
                    }
                    .buttonStyle(.kernPlain)
                }
            }
        }
    }

    private func pastGoalLine(_ goal: CoachGoal) -> String {
        let status = goal.status == .achieved ? String(localized: "Achieved") : String(localized: "Set aside")
        guard let date = goal.closure?.date else { return status }
        return status + " · " + date.formatted(date: .abbreviated, time: .omitted)
    }

    private func goalSubtitle(_ goal: CoachGoal) -> String {
        var parts: [String] = []
        // LOCAL PATCH 222: the one countdown.
        if let line = goal.weeksToGoText() { parts.append(line) }
        let gate = GoalSafetyGate.assess(goal: goal, bodyWeightKg: ProfileStore.persistedWeightKg)
        if gate.verdict == .aggressive || gate.verdict == .veryAggressive {
            parts.append(goal.acknowledgedRisk != nil ? String(localized: "brisk pace, acknowledged") : String(localized: "brisk pace"))
        }
        return parts.isEmpty ? String(localized: "No target date set") : parts.joined(separator: " · ")
    }
}

// MARK: - The explainer

/// How goals work, the first time the goals home opens and from its ⋯ menu: the original's five pages as one
/// scrolling Kern sheet, each with the piece it explains drawn in Kern's marks. Done marks it seen, as the
/// original's Skip and "Let's go" did. Replaces `GoalsIntroSheet` on iOS.
struct KernGoalsIntroSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: String(localized: "How goals work"), subtitle: "")
                page(String(localized: "Your goals belong together"),
                     String(localized: "A long-term goal, the month that serves it and the week you can change today.")) {
                    VStack(alignment: .leading, spacing: 8) {
                        chainRow("flag.checkered", String(localized: "Half marathon in March"), 0)
                        chainRow("calendar", String(localized: "60 km in October"), 18)
                        chainRow("calendar.badge.clock", String(localized: "3 runs a week"), 36)
                        chainRow("checkmark.circle", String(localized: "Today: run 30 min"), 54)
                    }
                }
                page(String(localized: "How to read the bar"),
                     String(localized: "The mark moves through the week and shows where your plan stands today. If the bar is longer, you are ahead.")) {
                    VStack(alignment: .leading, spacing: 12) {
                        trackRow(0.2, 0.45, .close, String(localized: "Bar behind the mark: catch up a little"))
                        trackRow(0.55, 0.45, .onTrack, String(localized: "Bar past the mark: you're ahead of plan"))
                        trackRow(1.0, nil, .achieved, String(localized: "Bar full: goal reached"))
                    }
                }
                page(String(localized: "What the states mean"),
                     String(localized: "Every state is a word and a symbol, never colour alone.")) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach([PeriodGoalState.achieved, .onTrack, .close, .behind, .outOfReach, .protected], id: \.self) { state in
                            KernGoalLook.stateLabel(GoalStatusStyle.of(state))
                        }
                    }
                }
                page(String(localized: "Time off is planned in"),
                     String(localized: "Ill or paused, the week is protected: it doesn't count as missed and your series stays.")) {
                    VStack(alignment: .leading, spacing: 10) {
                        KernGoalDots(days: [
                            .init(id: "1", state: .met, label: "M"), .init(id: "2", state: .noData, label: "T"),
                            .init(id: "3", state: .noData, label: "W"), .init(id: "4", state: .noData, label: "T"),
                            .init(id: "5", state: .met, label: "F"), .init(id: "6", state: .rest, label: "S"),
                            .init(id: "7", state: .met, label: "S"),
                        ], tint: Statement.good, diameter: 20)
                        KernGoalHistoryBars(bars: [
                            .init(id: "a", fraction: 1, tint: Statement.good), .init(id: "b", fraction: 0.85, tint: Statement.good),
                            .init(id: "c", fraction: 0.3, tint: Statement.accent.opacity(0.45)), .init(id: "d", fraction: 1, tint: Statement.good),
                        ], height: 34)
                        Label("Protected week: series kept", systemImage: "shield").font(.kern(.caption)).foregroundStyle(Statement.accent)
                    }
                }
                page(String(localized: "Five kinds of goals"),
                     String(localized: "Collect, reach a value, beat your best, keep a rhythm or raise an average. Each long-term goal shows what fits it, and only what Kern can measure.")) {
                    VStack(alignment: .leading, spacing: 9) {
                        shapeRow("sum", String(localized: "Collect: 642 of 1,000 km")) { KernGoalPace(fraction: 0.64, tint: Statement.good, height: 5) }
                        shapeRow("arrow.down.right", String(localized: "Reach a value: 96 kg, target 80")) { KernGoalPace(fraction: 0.2, tint: Statement.good, height: 5) }
                        shapeRow("flag.checkered", String(localized: "Beat your best: 8.4 of 10 km")) { KernGoalPace(fraction: 0.84, tint: Statement.good, height: 5) }
                        shapeRow("calendar.badge.checkmark", String(localized: "Keep a rhythm: 3× a week")) {
                            KernGoalWeekDots(weeks: [.init(id: 0, label: "", state: .kept), .init(id: 1, label: "", state: .kept),
                                                     .init(id: 2, label: "", state: .missed), .init(id: 3, label: "", state: .kept)])
                        }
                        shapeRow("chart.bar", String(localized: "Raise an average: 7 h 34 min")) {
                            KernGoalColumns(values: [6.8, 7.2, 7.9, 7.4, 8.1, 7.6, 7.3], target: 7.5, tint: Statement.accent, height: 18)
                        }
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { finish() }.foregroundStyle(Statement.accent) }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
        }
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: GoalPrefs.introSeenKey)
        dismiss()
    }

    private func page<Demo: View>(_ title: String, _ text: String, @ViewBuilder demo: () -> Demo) -> some View {
        let drawn = demo()
        return StatementCard {
            drawn.frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Statement.raised.opacity(0.5), in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
            Text(title).font(.kern(.headline)).padding(.top, 12)
            Text(text).font(.kern(.subheadline)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 3)
        }
    }

    private func chainRow(_ icon: String, _ text: String, _ indent: CGFloat) -> some View {
        Label(text, systemImage: icon).font(.kern(.footnote)).padding(.leading, indent)
    }

    private func trackRow(_ fraction: Double, _ pace: Double?, _ state: PeriodGoalState, _ note: String) -> some View {
        let style = GoalStatusStyle.of(state)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label("Runs", systemImage: "figure.run").font(.kern(.subheadline))
                Spacer()
                KernGoalLook.stateLabel(style, font: .kern(.caption, .medium))
            }
            KernGoalPace(fraction: fraction, pace: pace, tint: KernGoalLook.color(style.tone), height: 8)
            Text(note).font(.kern(.caption)).foregroundStyle(Statement.dim)
        }
    }

    private func shapeRow<Visual: View>(_ icon: String, _ text: String, @ViewBuilder visual: () -> Visual) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(Statement.accent)
                .frame(width: 20).accessibilityHidden(true)
            Text(text).font(.kern(.caption)).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
            visual().frame(width: 84).accessibilityHidden(true)
        }
    }
}
