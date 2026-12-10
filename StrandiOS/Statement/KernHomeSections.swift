import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore

// LOCAL PATCH (Kern 1.1.2): Home step 4. Evening Home, and four more sections: Goals, Last night's journal, Weight
// and Training load. Each section reads its data only while it is on Home, Home waits for it like the others
// (`contentReady`), and each draws at a height the skeleton knows, so nothing grows or pops in after the page shows.

// MARK: - Evening Home (item 10)

/// From an hour the wearer picks until 4:00 the next morning, today's Home puts Sleep first.
enum KernEveningHome {
    static let enabledKey = "kern.home.evening"
    static let hourKey = "kern.home.eveningHour"
    static let usualHour = 20
    static let hours = Array(18...23)
    /// The morning hour the usual order comes back.
    static let endHour = 4

    /// Whether `now` falls in the evening window that starts at `startHour`.
    static func isEvening(_ now: Date, startHour: Int, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: now)
        return hour >= startHour || hour < endHour
    }

    /// The next moment the answer of `isEvening` changes after `now`: the start hour or 4:00.
    static func nextChange(after now: Date, startHour: Int, calendar: Calendar = .current) -> Date {
        let target = isEvening(now, startHour: startHour, calendar: calendar) ? endHour : startHour
        return calendar.nextDate(after: now, matching: DateComponents(hour: target, minute: 0, second: 0),
                                 matchingPolicy: .nextTime) ?? now.addingTimeInterval(3600)
    }

    /// The sections in their evening order: Sleep first (added when the layout has no Sleep), the rest as set.
    static func order(_ sections: [KernHomeSection]) -> [KernHomeSection] {
        [.sleep] + sections.filter { $0 != .sleep }
    }
}

// MARK: - Goals (item 11)

/// This week's goals: how many are on course and the first three, as the Goals page lists them.
struct KernHomeGoals: View {
    @ObservedObject private var tracking = GoalTrackingStore.shared
    @Environment(\.kernPush) private var push

    static let mostRows = 3
    static let rowHeight: CGFloat = 44

    /// The card's height for `count` weekly goals, so the skeleton holds exactly its place.
    static func height(count: Int) -> CGFloat { 56 + CGFloat(max(1, min(mostRows, count))) * rowHeight }

    @MainActor static var weeklyCount: Int { weekly(GoalTrackingStore.shared).count }

    @MainActor static func weekly(_ tracking: GoalTrackingStore) -> [PeriodGoalSnapshot] {
        tracking.periodSnapshots.filter { $0.goal.period == .week && $0.goal.status == .active }
    }

    var body: some View {
        let items = Self.weekly(tracking)
        let onCourse = items.filter { [.onTrack, .ahead, .achieved].contains($0.state) }.count
        Button { push?(TabRoute.goals) } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("This week").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                    Spacer(minLength: 8)
                    Text(items.isEmpty ? String(localized: "No weekly goals") : String(localized: "\(onCourse) of \(items.count) on course"))
                        .font(.kern(.subheadline, .semibold))
                        .foregroundStyle(items.isEmpty ? Statement.dim : (onCourse == items.count ? Statement.good : Statement.text))
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Statement.faint)
                }
                .frame(height: 42)
                if items.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "plus.circle.fill").font(.system(size: 18)).foregroundStyle(Statement.accent)
                        Text("Set a weekly goal").font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.accent)
                        Spacer(minLength: 0)
                    }
                    .frame(height: Self.rowHeight)
                } else {
                    ForEach(items.prefix(Self.mostRows)) { snapshot in row(snapshot) }
                }
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: Self.height(count: items.count), alignment: .top)
            .contentShape(Rectangle())
            .kernPane(cornerRadius: KernRadius.card)
        }
        .buttonStyle(.kernPlain)
        .accessibilityHint("Opens Goals")
    }

    private func row(_ snapshot: PeriodGoalSnapshot) -> some View {
        let tint = snapshot.identityColor
        let attention = snapshot.state == .close || snapshot.state == .behind
        return HStack(spacing: 10) {
            Image(systemName: snapshot.goal.metric.icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(tint.opacity(0.18), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(GoalFormat.shortName(snapshot.goal)).font(.kern(.footnote, .semibold)).lineLimit(1)
                    Spacer(minLength: 6)
                    Text(GoalFormat.progress(snapshot)).font(.kern(.footnote, .semibold)).monospacedDigit()
                        .foregroundStyle(attention ? KernSoft.amber : Statement.text)
                }
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Statement.raised)
                        Capsule().fill(tint)
                            .frame(width: max(4, proxy.size.width * CGFloat(min(1, max(0, snapshot.result.fraction)))))
                    }
                }
                .frame(height: 5)
            }
        }
        .frame(height: Self.rowHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(GoalFormat.shortName(snapshot.goal)), \(GoalFormat.progress(snapshot))")
    }
}

// MARK: - Last night's journal (item 11)

/// One day's journal answers, as the Journal page keeps them.
struct KernHomeJournal: Equatable {
    /// The questions answered yes, by their display name.
    var yes: [String]
    var noCount: Int
    /// Numeric answers: display name and value.
    var numbers: [(String, String)]

    var isEmpty: Bool { yes.isEmpty && noCount == 0 && numbers.isEmpty }

    static func == (a: KernHomeJournal, b: KernHomeJournal) -> Bool {
        a.yes == b.yes && a.noCount == b.noCount && a.numbers.map(\.0) == b.numbers.map(\.0) && a.numbers.map(\.1) == b.numbers.map(\.1)
    }

    /// Answers for the journal day `dayKey` ("yyyy-MM-dd"): the night and day leading into that morning.
    @MainActor
    static func load(repo: Repository, dayKey: String) async -> KernHomeJournal {
        let answers = await repo.nativeJournalAnswers(day: dayKey)
        let numeric = await repo.nativeJournalNumeric(day: dayKey)
        let yes = answers.filter { $0.value && numeric[$0.key] == nil }.map { label($0.key) }.sorted()
        let no = answers.filter { !$0.value && numeric[$0.key] == nil }.count
        let numbers = numeric.sorted { $0.key < $1.key }
            .map { (label($0.key), $0.value.formatted(.number.precision(.fractionLength(0...1)))) }
        return KernHomeJournal(yes: yes, noCount: no, numbers: numbers)
    }

    /// "Did you drink any alcohol?" reads as "Drink any alcohol" on a chip; a renamed question keeps its name.
    static func label(_ canonical: String) -> String {
        let shown = JournalLabel.display(canonical)
        guard shown == canonical else { return shown }
        var text = canonical.trimmingCharacters(in: .whitespaces)
        for prefix in ["Did you ", "Were you ", "Have you ", "Do you "] where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
            break
        }
        if text.hasSuffix("?") { text.removeLast() }
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}

/// The day's journal answers as chips; tapping opens the Journal.
struct KernHomeJournalCard: View {
    let journal: KernHomeJournal
    let isToday: Bool
    @Environment(\.kernHomeAction) private var run

    var body: some View {
        Button { run?(.journal) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(isToday ? "Last night and yesterday" : "That night and the day before")
                        .font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Statement.faint)
                }
                KernChipFlow(spacing: 6) {
                    ForEach(journal.yes, id: \.self) { chip($0, tint: Statement.good) }
                    ForEach(journal.numbers, id: \.0) { chip("\($0.0): \($0.1)", tint: Statement.vitals) }
                }
                if journal.noCount > 0 {
                    Text(journal.noCount == 1 ? "1 more answered no" : "\(journal.noCount) more answered no")
                        .font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .kernPane(cornerRadius: KernRadius.card)
        }
        .buttonStyle(.kernPlain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Journal. Yes: \(journal.yes.joined(separator: ", ")). \(journal.noCount) answered no.")
        .accessibilityHint("Opens the journal")
    }

    private func chip(_ text: String, tint: Color) -> some View {
        Text(text).font(.kern(.caption, .medium)).foregroundStyle(Statement.text).lineLimit(1)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(tint.opacity(0.16), in: Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(0.35), lineWidth: 1))
    }
}


// MARK: - Weight (item 11)

/// The latest weigh-in, its change over about 30 days, and the last 30 days as a line.
struct KernHomeWeightCard: View {
    let weight: KernHomeWeight?
    @Environment(\.kernPush) private var push
    @Environment(\.kernHomeAction) private var run

    static let height: CGFloat = 112

    var body: some View {
        Button { if weight == nil { run?(.weighIn) } else { push?(TabRoute.weight) } } label: {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Latest").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                    Text(weight.map { UnitFormatter.massFromKilograms($0.kg, system: system) } ?? "–")
                        .font(.kern(size: 26, .semibold)).tracking(-0.4).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    Text(caption).font(.kern(.caption)).foregroundStyle(weight == nil ? Statement.accent : Statement.dim)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(width: 128, alignment: .leading)
                line.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: Self.height)
            .contentShape(Rectangle())
            .kernPane(cornerRadius: KernRadius.card)
        }
        .buttonStyle(.kernPlain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(weight.map { "Weight \(UnitFormatter.massFromKilograms($0.kg, system: system)), \(caption)" } ?? "No weigh-in yet")
        .accessibilityHint(weight == nil ? "Weigh in" : "Opens Weight")
    }

    private var system: UnitSystem {
        UnitSystem(rawValue: UserDefaults.standard.string(forKey: UnitPrefs.systemKey) ?? "") ?? .metric
    }

    private var caption: String {
        guard let weight else { return String(localized: "Weigh in ›") }
        guard let change = weight.change30 else {
            guard let date = weight.date else { return "" }
            if Calendar.current.isDateInToday(date) { return String(localized: "Today") }
            if Calendar.current.isDateInYesterday(date) { return String(localized: "Yesterday") }
            return date.formatted(.dateTime.day().month(.abbreviated))
        }
        if abs(change) < 0.05 { return String(localized: "Steady for 30 days") }
        let text = UnitFormatter.massFromKilograms(abs(change), system: system)
        return change < 0 ? String(localized: "−\(text) in 30 days") : String(localized: "+\(text) in 30 days")
    }

    @ViewBuilder
    private var line: some View {
        let values = weight?.recent ?? []
        if values.count >= 2 {
            KernSpark(values: values, color: Statement.vitals)
        } else {
            Text(weight == nil ? "No weigh-ins yet" : "One weigh-in in 30 days")
                .font(.kern(.caption)).foregroundStyle(Statement.dim)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Training load (item 11)

/// Strength and cardio against their usual range, read the way the Training load page reads them.
struct KernHomeLoad: Equatable {
    var strength: TrainingLoadModel.Lane?
    var cardio: TrainingLoadModel.Lane?
    var strengthVerdict: LaneVerdict?
    var cardioVerdict: LaneVerdict?

    static func == (a: KernHomeLoad, b: KernHomeLoad) -> Bool {
        a.strengthVerdict == b.strengthVerdict && a.cardioVerdict == b.cardioVerdict
            && a.strength?.sevenDayTotal == b.strength?.sevenDayTotal && a.cardio?.sevenDayTotal == b.cardio?.sevenDayTotal
    }

    /// The page's own preparation (`TrainingLoadModel.snapshot`), without the page's side jobs.
    @MainActor
    static func load(repo: Repository) async -> KernHomeLoad {
        let prepared = await TrainingLoadModel.snapshot(repo: repo).prepared
        return KernHomeLoad(strength: prepared.strength, cardio: prepared.cardio,
                            strengthVerdict: prepared.strengthVerdict, cardioVerdict: prepared.cardioVerdict)
    }
}

struct KernHomeLoadCard: View {
    let load: KernHomeLoad?
    @Environment(\.kernPush) private var push

    static let height: CGFloat = 132

    var body: some View {
        Button { push?(TabRoute.trainingLoad) } label: {
            VStack(alignment: .leading, spacing: 12) {
                lane(.strength, load?.strength, load?.strengthVerdict)
                StatementRule()
                lane(.cardio, load?.cardio, load?.cardioVerdict)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: Self.height)
            .contentShape(Rectangle())
            .kernPane(cornerRadius: KernRadius.card)
        }
        .buttonStyle(.kernPlain)
        .accessibilityHint("Opens Training load")
    }

    private func lane(_ lane: TrainingLane, _ reading: TrainingLoadModel.Lane?, _ verdict: LaneVerdict?) -> some View {
        let tint = KernLoadColor.lane(lane)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: lane.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(tint)
                    .frame(width: 16)
                Text(lane.title).font(.kern(.subheadline, .semibold))
                Spacer(minLength: 8)
                Text(verdict?.label ?? String(localized: "Not enough history"))
                    .font(.kern(.footnote, .semibold))
                    .foregroundStyle(verdict.map(KernLoadColor.verdict) ?? Statement.dim).lineLimit(1)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Statement.faint)
            }
            if let range = reading?.relative.personalRange, let total = reading?.sevenDayTotal {
                let top = max(range.usualUpperBound * 1.35, total, 1)
                KernLoadRangeBar(value: total / top,
                                 usual: (range.usualLowerBound / top)...(range.usualUpperBound / top), color: tint)
            } else {
                Capsule().fill(Statement.raised).frame(height: 10)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(lane.title): \(verdict?.label ?? String(localized: "not enough history"))")
    }
}
