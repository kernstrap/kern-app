import SwiftUI
import StrandAnalytics
import WhoopStore

// LOCAL PATCH 264: streaks as a core part of Kern, shown where he already looks (Home, Strain › Goals, Sleep's
// Night, Strain's Activity), like WHOOP and Apple do. Four fixed streaks with built-in levels ("don't let the user
// change them, use built-in values"):
//
//   sleep    nights in a row with a sleep score of 85 or more (the score the Sleep page shows)
//   move     days in a row the move goal was met (the Activity ring's active energy against the move goal)
//   workouts weeks in a row with three workouts or more (the workout list Strain shows)
//   bedtime  nights in a row asleep within 30 minutes of the usual bedtime (the bedtimes the sleep score reads)
//
// Each figure comes from the same source the page showing it reads, so a streak and the page can't disagree.

/// One streak: how long it runs now, its best, and the last few days or weeks as kept or missed.
struct KernStreak: Identifiable, Equatable {
    enum Kind: String, CaseIterable { case sleep, move, workouts, bedtime }

    let kind: Kind
    let current: Int
    let longest: Int
    /// Oldest first; nil where there is nothing on record.
    let recent: [Bool?]
    /// What today still needs to keep the run going, when it is at stake today.
    let toKeep: String?

    var id: Kind { kind }

    var title: String {
        switch kind {
        case .sleep: return "Sleep 85+"
        case .move: return "Move goal"
        case .workouts: return "3 workouts a week"
        case .bedtime: return "Regular bedtime"
        }
    }

    var unit: String {
        switch kind {
        case .sleep, .bedtime: return current == 1 ? "night" : "nights"
        case .move: return current == 1 ? "day" : "days"
        case .workouts: return current == 1 ? "week" : "weeks"
        }
    }

    /// "5 nights in a row of 85+ sleep"
    var sentence: String {
        switch kind {
        case .sleep: return "\(current) nights in a row of 85+ sleep"
        case .move: return "Move goal: \(current) days running"
        case .workouts: return "\(current) weeks in a row with 3+ workouts"
        case .bedtime: return "\(current) nights in a row near your usual bedtime"
        }
    }

    /// The best so far, or how far to it.
    var note: String {
        if let toKeep { return toKeep }
        if current >= longest { return current > 1 ? "Your best yet" : "" }
        let left = longest - current
        return "\(left) more for your best (\(longest))"
    }

    var tint: Color {
        switch kind {
        case .sleep, .bedtime: return Statement.sleep
        case .move, .workouts: return Statement.energy
        }
    }
}

@MainActor
enum KernStreakMath {
    static let sleepLevel = 85.0
    static let workoutsPerWeek = 3
    static let bedtimeWindow = 30.0
    static let recentCount = 14

    /// A daily streak from day keys and whether each kept it. Today counts only once it is kept, so a day still
    /// under way does not break the run.
    static func daily(_ kind: KernStreak.Kind, days: [(day: String, kept: Bool)], today: String,
                      toKeep: String? = nil) -> KernStreak {
        let byDay = Dictionary(days.map { ($0.day, $0.kept) }, uniquingKeysWith: { _, last in last })
        let rows = byDay.filter { $0.key != today || $0.value }.sorted { $0.key < $1.key }
        let runs = StreakCalculator.streaks(dayKeys: rows.map(\.key), qualified: rows.map(\.value), today: today)
        let calendar = Calendar.current
        let todayDate = Date()   // `today` is always the local day of now
        let recent: [Bool?] = (0..<recentCount).reversed().map { back in
            guard let date = calendar.date(byAdding: .day, value: -back, to: todayDate) else { return nil }
            return byDay[Repository.localDayKey(date)]
        }
        let keptToday = byDay[today] == true
        return KernStreak(kind: kind, current: runs.current, longest: max(runs.longest, runs.current), recent: recent,
                          toKeep: keptToday || runs.current == 0 ? nil : toKeep)
    }

    /// Weeks in a row with enough workouts. The week under way counts once it has enough.
    static func weekly(workoutStarts: [Date], now: Date = Date()) -> KernStreak {
        let calendar = Calendar.current
        guard let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start else {
            return KernStreak(kind: .workouts, current: 0, longest: 0, recent: [], toKeep: nil)
        }
        func count(_ back: Int) -> Int {
            guard let start = calendar.date(byAdding: .weekOfYear, value: -back, to: thisWeek),
                  let end = calendar.date(byAdding: .weekOfYear, value: 1, to: start) else { return 0 }
            return workoutStarts.filter { $0 >= start && $0 < end }.count
        }
        let weeks = 26
        let counts = (0..<weeks).map(count)   // 0 = this week
        let kept = counts.map { $0 >= workoutsPerWeek }
        var current = kept[0] ? 1 : 0
        var back = 1
        while back < weeks, kept[back] { current += 1; back += 1 }
        var longest = 0, run = 0
        for keptWeek in kept.reversed() { run = keptWeek ? run + 1 : 0; longest = max(longest, run) }
        let left = workoutsPerWeek - counts[0]
        let toKeep = !kept[0] && current > 0 ? (left == 1 ? "1 more workout this week to keep it" : "\(left) more workouts this week to keep it") : nil
        let recent: [Bool?] = Array(kept.prefix(8).reversed())
        return KernStreak(kind: .workouts, current: current, longest: max(longest, current), recent: recent, toKeep: toKeep)
    }

    /// Nights asleep within the window of the usual bedtime, the usual being the mean of the nights before each.
    static func bedtimes(_ nights: [KernSleepScore.Bedtime]) -> [(day: String, kept: Bool)] {
        let sorted = nights.sorted { $0.onset < $1.onset }
        var out: [(day: String, kept: Bool)] = []
        for (index, night) in sorted.enumerated() {
            let prior = sorted[..<index].suffix(AppleStyleSleepScore.maxPriorNights).map { KernSleepScore.minutesOfDay($0.onset) }
            guard prior.count >= AppleStyleSleepScore.minPriorNights,
                  let usual = AppleStyleSleepScore.circularMean(Array(prior)) else { continue }
            let off = abs(AppleStyleSleepScore.circularDifference(KernSleepScore.minutesOfDay(night.onset), usual))
            out.append((day: Repository.localDayKey(night.wake), kept: off <= bedtimeWindow))
        }
        return out
    }
}

/// The streaks, read once for every place that shows them.
@MainActor
final class KernStreaks: ObservableObject {
    static let shared = KernStreaks()
    @Published private(set) var all: [KernStreak] = []
    /// LOCAL PATCH (Kern 1.1.0): read at least once this launch; Home waits for it before it shows.
    @Published private(set) var loaded = false
    private var loadedAt: Date?
    private var loading = false

    func streak(_ kind: KernStreak.Kind) -> KernStreak? { all.first { $0.kind == kind } }

    /// What Home shows: one at stake today first, then the longest running; at most two, none under 2.
    var highlights: [KernStreak] {
        let running = all.filter { $0.current >= 2 }
        let atStake = running.filter { $0.toKeep != nil }.sorted { $0.current > $1.current }
        let rest = running.filter { $0.toKeep == nil }.sorted { $0.current > $1.current }
        return Array((atStake.prefix(1) + rest).prefix(2))
    }

    func refresh(repo: Repository, profile: ProfileStore, force: Bool = false) async {
        if loading { return }
        if !force, let loadedAt, Date().timeIntervalSince(loadedAt) < 600 { return }
        loading = true
        defer { loading = false }
        let today = Repository.localDayKey(Date())

        let scores = await KernSleepScore.shared.series(repo: repo, days: 60)
        let sleep = KernStreakMath.daily(.sleep, days: scores.map { (day: $0.day, kept: $0.value >= KernStreakMath.sleepLevel) },
                                         today: today)

        let goal = KernRingGoals.current.moveKcal
        let summaries = await repo.energySummaries(days: 60, profile: Repository.analyticsProfile(profile))
        let moveDays = summaries.compactMap { summary in summary.activeBurnedSoFar.map { (day: summary.day, kept: $0 >= goal) } }
        let todayActive = summaries.last { $0.day == today }?.activeBurnedSoFar ?? 0
        let move = KernStreakMath.daily(.move, days: moveDays, today: today,
                                        toKeep: "\(Statement.whole(max(0, goal - todayActive))) kcal to keep it today")

        let rows = await repo.workoutRows(days: 26 * 7, reconcileHrCap: 0)
        let workouts = KernStreakMath.weekly(workoutStarts: rows.map { Date(timeIntervalSince1970: TimeInterval($0.startTs)) })

        await KernSleepScore.shared.refresh()
        let bedtime = KernStreakMath.daily(.bedtime, days: KernStreakMath.bedtimes(KernSleepScore.shared.bedtimes), today: today)

        all = [sleep, move, workouts, bedtime]
        loadedAt = Date()
        loaded = true
    }
}

/// A streak as one quiet line, on the page its measure lives on (Sleep's Night, Strain's Activity). Nothing
/// under a run of 2.
struct KernStreakLine: View {
    let kind: KernStreak.Kind
    @ObservedObject private var streaks = KernStreaks.shared
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore

    var body: some View {
        line.task(id: repo.refreshSeq) { await streaks.refresh(repo: repo, profile: profile) }
    }

    /// Only on today's page: a run is about now, and on an older day it would read as that day's.
    @ObservedObject private var selection = HealthDate.shared

    @ViewBuilder private var line: some View {
        if selection.isToday, let streak = streaks.streak(kind), streak.current >= 2 {
            HStack(spacing: 6) {
                Image(systemName: "flame.fill").font(.system(size: 11, weight: .semibold))
                Text(lineText(streak)).font(.kern(.footnote, .medium))
            }
            .foregroundStyle(streak.tint)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
        }
    }

    private func lineText(_ streak: KernStreak) -> String {
        switch streak.kind {
        case .sleep: return "\(ordinal(streak.current)) night in a row over 85"
        case .move: return "\(ordinal(streak.current)) day in a row on your move goal"
        case .workouts: return "\(ordinal(streak.current)) week in a row with 3+ workouts"
        case .bedtime: return "\(ordinal(streak.current)) night in a row near your usual bedtime"
        }
    }

    private func ordinal(_ n: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .ordinal
        return formatter.string(from: NSNumber(value: n)) ?? "\(n)"
    }
}

/// A streak as a card on Home: the run in a badge, the sentence, and what is next.
struct KernStreakCard: View {
    let streak: KernStreak

    var body: some View {
        HStack(spacing: 12) {
            Text("\(streak.current)").font(.kern(.body, .bold)).monospacedDigit()
                .foregroundStyle(streak.toKeep != nil ? Statement.dim : streak.tint)
                .frame(width: 40, height: 40)
                .background((streak.toKeep != nil ? Statement.raised : streak.tint.opacity(0.16)),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(streak.sentence).font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.text)
                if !streak.note.isEmpty {
                    Text(streak.note).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Statement.surface, in: RoundedRectangle(cornerRadius: KernRadius.card, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Home's streaks: at most two, nothing on a day with no run going.
struct KernHomeStreaks: View {
    @ObservedObject private var streaks = KernStreaks.shared
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @Environment(\.kernOpenPart) private var openPart

    var body: some View {
        VStack(spacing: 8) {
            ForEach(streaks.highlights) { streak in
                Button {
                    openPart?(KernPagePart(page: .strain, id: "goals", title: "Goals", words: ""))
                } label: { KernStreakCard(streak: streak) }
                .buttonStyle(.kernPlain)
            }
        }
        .task(id: repo.refreshSeq) { await streaks.refresh(repo: repo, profile: profile) }
    }
}

/// Strain › Goals: every streak with its last days or weeks, then the badges earned and the next ones.
struct KernStreaksSection: View {
    @ObservedObject private var streaks = KernStreaks.shared
    @ObservedObject private var tracking = GoalTrackingStore.shared
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Streaks").font(.kern(size: 19, .semibold)).tracking(-0.3).accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 4).padding(.top, 8)
            ForEach(streaks.all) { streak in
                StatementCard {
                    HStack(alignment: .firstTextBaseline) {
                        Text(streak.title).font(.kern(.body, .semibold))
                        Spacer(minLength: 8)
                        Text(streak.current > 0 ? "\(streak.current) \(streak.unit) in a row" : "Not running")
                            .font(.kern(.subheadline, .semibold))
                            .foregroundStyle(streak.current > 0 ? streak.tint : Statement.dim)
                    }
                    HStack(spacing: 4) {
                        ForEach(Array(streak.recent.enumerated()), id: \.offset) { _, kept in
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(kept == true ? streak.tint : Statement.raised.opacity(kept == nil ? 0.5 : 1))
                                .frame(height: 14)
                        }
                    }
                    .padding(.top, 8)
                    .accessibilityHidden(true)
                    Text(streak.longest > 0 ? "Best \(streak.longest) · \(streak.note.isEmpty ? (streak.kind == .workouts ? "last 8 weeks" : "last 14 days") : streak.note)"
                         : (streak.kind == .workouts ? "Last 8 weeks" : "Last 14 days"))
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 6)
                }
            }
            if let motivation = tracking.motivation {
                badges(motivation)
            }
        }
        .task(id: repo.refreshSeq) { await streaks.refresh(repo: repo, profile: profile) }
    }

    /// The badges earned last, and the ones closest ahead.
    private func badges(_ motivation: GoalMotivationSnapshot) -> some View {
        let earned = motivation.badges.filter(\.isEarned).sorted { ($0.earnedOn ?? "") > ($1.earnedOn ?? "") }
        let ahead = motivation.badges.filter { !$0.isEarned }
        let shown = Array(earned.prefix(2)) + Array(ahead.prefix(4 - min(2, earned.count)))
        return StatementCard {
            Text("Badges").font(.kern(.footnote)).foregroundStyle(Statement.dim)
            HStack(alignment: .top, spacing: 0) {
                ForEach(shown) { badge in
                    VStack(spacing: 4) {
                        Text(KernBadgeText.short(badge)).font(.kern(.footnote, .bold)).monospacedDigit()
                            .foregroundStyle(badge.isEarned ? Statement.text : Statement.dim)
                            .frame(width: 46, height: 46)
                            .overlay(Circle().strokeBorder(badge.isEarned ? Statement.energy : Statement.raised, lineWidth: 2))
                        Text(KernBadgeText.name(badge)).font(.kern(.caption2)).foregroundStyle(Statement.dim)
                            .multilineTextAlignment(.center).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.top, 8)
        }
    }
}

/// Badge words, short enough for a circle and a line under it.
enum KernBadgeText {
    static func short(_ badge: GoalMotivation.Badge) -> String {
        badge.threshold >= 1_000_000 ? "\(badge.threshold / 1_000_000)M"
            : badge.threshold >= 1_000 ? "\(badge.threshold / 1_000)k" : "\(badge.threshold)"
    }

    static func name(_ badge: GoalMotivation.Badge) -> String {
        switch badge.family {
        case .dailySteps: return "steps in a day"
        case .lifetimeSteps: return "steps in all"
        case .stepStreak: return "step-goal days"
        case .weeksReached: return "weekly goals"
        case .workouts: return "workouts"
        }
    }
}
