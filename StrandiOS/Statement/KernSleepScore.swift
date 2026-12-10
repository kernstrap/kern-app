import SwiftUI
import Charts
import StrandAnalytics

// LOCAL PATCH (not upstream): the night's score, worked out the way Apple Health scores it
// (`AppleStyleSleepScore`), and the bedtimes it needs.
//
// The earlier bedtimes are read from Apple Health, every source: nights an Apple Watch recorded before
// the strap and the nights this app wrote there. That is the history Health's own average is built from.
@MainActor
final class KernSleepScore: ObservableObject {
    static let shared = KernSleepScore()

    struct Bedtime: Identifiable, Equatable {
        let onset: Date
        let wake: Date
        var id: Date { onset }
    }

    /// Main sleeps of the last five weeks, oldest first.
    @Published private(set) var bedtimes: [Bedtime] = KernSleepScore.stored()
    private var loadedAt: Date?

    // LOCAL PATCH 67: the last list that loaded is kept. Health answers with nothing while the phone is
    // locked, which is when the morning sync runs, and that left the bedtime part of the score empty.
    private static let storedKey = "local.sleepScore.bedtimes"

    private static func stored() -> [Bedtime] {
        let flat = UserDefaults.standard.array(forKey: storedKey) as? [Double] ?? []
        return stride(from: 0, to: flat.count - 1, by: 2).map {
            Bedtime(onset: Date(timeIntervalSince1970: flat[$0]), wake: Date(timeIntervalSince1970: flat[$0 + 1]))
        }
    }

    func refresh(force: Bool = false) async {
        if !force, let loadedAt, Date().timeIntervalSince(loadedAt) < 300 { return }
        guard let health = HealthKitBridge.kernCurrent else { return }
        // LOCAL PATCH 181: 36 days (was 21). A night is compared with the 15 days before it, so with 21 any
        // night over a week old lost some of those and its score drifted from the one Trends shows.
        let nights = await health.kernSleepNights(days: 36).map { Bedtime(onset: $0.onset, wake: $0.wake) }
        // Nothing back is "could not read", not "no nights": keep what is held and ask again next time.
        guard !nights.isEmpty else { return }
        loadedAt = Date()
        if nights != bedtimes {
            bedtimes = nights
            UserDefaults.standard.set(nights.flatMap { [$0.onset.timeIntervalSince1970, $0.wake.timeIntervalSince1970] },
                                      forKey: Self.storedKey)
        }
    }

    /// When sleep began and ended, and the minutes awake between the two.
    static func sleptSpan(_ night: Night) -> (onset: Date, wake: Date, awakeMinutes: Double) {
        let all = night.intervals.sorted { $0.start < $1.start }
        let bed = night.onsetDate
        guard let first = all.firstIndex(where: { $0.stage != .awake }),
              let last = all.lastIndex(where: { $0.stage != .awake }) else {
            return (bed, Date(timeIntervalSince1970: TimeInterval(night.session.endTs)), night.stages.awake)
        }
        let awake = all[first...last].filter { $0.stage == .awake }.reduce(0.0) { $0 + ($1.end - $1.start) / 60 }
        return (bed.addingTimeInterval(all[first].start), bed.addingTimeInterval(all[last].end), awake)
    }

    /// How many times the night shows awake for a minute or more between falling asleep and the last waking.
    static func wakeUps(_ night: Night) -> Int {
        let all = night.intervals.sorted { $0.start < $1.start }
        guard let first = all.firstIndex(where: { $0.stage != .awake }),
              let last = all.lastIndex(where: { $0.stage != .awake }) else { return 0 }
        return all[first...last].filter { $0.stage == .awake && $0.end - $0.start >= 60 }.count
    }

    static func minutesOfDay(_ date: Date) -> Double {
        let parts = Calendar.current.dateComponents([.hour, .minute, .second], from: date)
        return Double(parts.hour ?? 0) * 60 + Double(parts.minute ?? 0) + Double(parts.second ?? 0) / 60
    }

    /// The nights before this one that its bedtime is compared with.
    func earlier(than night: Night, history: [Bedtime]? = nil) -> [Bedtime] {
        let onset = Self.sleptSpan(night).onset
        // Three hours clear of this night's own start, so the same night as Health holds it is not counted.
        return Array((history ?? bedtimes).filter { $0.wake <= onset.addingTimeInterval(-3 * 3_600)
            && onset.timeIntervalSince($0.onset) <= 15 * 86_400 }.suffix(AppleStyleSleepScore.maxPriorNights))
    }

    func result(for night: Night, history: [Bedtime]? = nil) -> AppleStyleSleepScore.Result {
        let span = Self.sleptSpan(night)
        return AppleStyleSleepScore.score(asleepMinutes: night.stages.asleep,
                                          awakeDuringSleepMinutes: span.awakeMinutes,
                                          wakeUps: Self.wakeUps(night),
                                          bedtimeMinutes: Self.minutesOfDay(span.onset),
                                          priorBedtimeMinutes: earlier(than: night, history: history)
                                              .map { Self.minutesOfDay($0.onset) })
    }

    /// LOCAL PATCH 157: the night score Today and the Sleep tab show, one per wake day over the last `days`
    /// days, for the Trends "Rest" card and the dashboard's Rest trend, which read the stored
    /// `sleep_performance` (a different formula) until now. Each night is compared with the bedtimes before
    /// it from Apple Health, read once for the whole span.
    func series(repo: Repository, days: Int, readHealth: Bool = true) async -> [(day: String, value: Double)] {
        let store = repo.sleepPresentation
        let revision = SleepPresentationRevision(repo: repo)
        guard let presentation = try? await store.presentation(repo: repo, revision: revision) else { return [] }
        var history = bedtimes
        if readHealth, let health = HealthKitBridge.kernCurrent {
            let read = await health.kernSleepNights(days: days + 21).map { Bedtime(onset: $0.onset, wake: $0.wake) }
            if !read.isEmpty { history = read }
        }
        let oldest = Date().addingTimeInterval(-Double(days) * 86_400)
        var byDay: [String: Double] = [:]
        for offset in 0..<presentation.groups.count {
            guard let night = try? await store.night(offset: offset, presentation: presentation, repo: repo,
                                                     revision: revision) else { continue }
            let wake = Date(timeIntervalSince1970: TimeInterval(night.session.endTs))
            if wake < oldest { break }
            let day = Repository.localDayKey(wake)
            if byDay[day] == nil { byDay[day] = Double(result(for: night, history: history).total) }
        }
        return byDay.map { (day: $0.key, value: $0.value) }.sorted { $0.day < $1.day }
    }

    static func clock(minutes: Double) -> String {
        let day = Calendar.current.startOfDay(for: Date())
        return Statement.clock(day.addingTimeInterval(minutes * 60))
    }
}

/// The three parts of the score, each against its maximum.
/// LOCAL PATCH 191: a card like the others on the page (it was the lifted one, with rows a size larger): the
/// heading with its icon, each part on one line over a thin bar with a short note. The longer account of each
/// part, and how the score compares with Apple Health's, opens on a tap.
struct KernSleepScoreCard: View {
    let result: AppleStyleSleepScore.Result
    var awakeMinutes: Double? = nil
    var wakeUps: Int? = nil

    @State private var how: StatementHow?

    /// Points are earned, so a broken night reads "0 of 20". Say what was measured beside it.
    private var interruptionsNote: String? {
        guard let wakeUps else { return nil }
        return wakeUps == 0 ? "No time awake during sleep" : "\(wakeUps) wake-\(wakeUps == 1 ? "up" : "ups") of a minute or more"
    }

    private var bedtimeNote: String {
        guard let off = result.bedtimeDeviationMinutes else { return "Joins the score after three nights in Apple Health" }
        if abs(off) <= 45 { return "Within 45 minutes of your usual time" }
        return "\(Statement.duration(minutes: abs(off))) \(off > 0 ? "later" : "earlier") than your usual time"
    }

    /// What the card says in short, at length.
    private var explanation: StatementHow {
        var how = StatementHow(title: "Sleep score", value: "\(result.total) · \(result.band)")
        how.rows.append(.init(label: "Duration", text: "\(result.duration) of 50 points, for the time asleep."))
        if let off = result.bedtimeDeviationMinutes {
            how.rows.append(.init(label: "Bedtime", text: "\(result.bedtime.map { "\($0)" } ?? "–") of 30. "
                + (abs(off) <= 45 ? "Asleep within 45 minutes of your usual time, so all the points."
                   : "Asleep \(Statement.duration(minutes: abs(off))) \(off > 0 ? "later" : "earlier") than your usual time. Early costs a quarter of what late does.")))
        } else {
            how.rows.append(.init(label: "Bedtime", text: "Joins the score once three earlier nights are in Apple Health. Until then the other two parts carry it."))
        }
        if let awakeMinutes, let wakeUps {
            how.rows.append(.init(label: "Interruptions", text: "\(result.interruptions) of 20. "
                + (wakeUps == 0 ? "No time awake during sleep, so all the points."
                   : "\(Statement.duration(minutes: awakeMinutes)) awake, \(wakeUps) wake-\(wakeUps == 1 ? "up" : "ups") of a minute or more. Each one costs about a point.")))
        } else {
            how.rows.append(.init(label: "Interruptions", text: "\(result.interruptions) of 20, for the time awake during sleep."))
        }
        how.note = "Scored the way Apple Health describes: time asleep, how close you fell asleep to your usual time, and time awake during sleep. Apple does not publish its exact sums, so Health can differ by a few points."
        return how
    }

    var body: some View {
        Button { how = explanation } label: {
            StatementCard {
                HStack(spacing: 6) {
                    KernEyebrow(text: "Sleep score", trailing: "\(result.total) · \(result.band)", icon: "star", tint: Statement.sleep)
                    Image(systemName: "info.circle").font(.system(size: 10, weight: .semibold)).foregroundStyle(Statement.dim)
                        .accessibilityHidden(true)
                }
                part("Duration", result.duration, 50, Statement.stage(.deep), note: nil)
                part("Bedtime", result.bedtime, 30, Statement.stage(.rem), note: bedtimeNote)
                part("Interruptions", result.interruptions, 20, Statement.stage(.awake), note: interruptionsNote)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .accessibilityHint("How the score is made")
        .sheet(item: $how) { StatementHowSheet(how: $0) }
    }

    private func part(_ name: String, _ points: Int?, _ of: Int, _ color: Color, note: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(name).font(.kern(.subheadline))
                Spacer(minLength: 8)
                Text(points.map { "\($0)" } ?? "–").font(.kern(.subheadline, .semibold)).monospacedDigit()
                Text("of \(of)").font(.kern(.caption)).foregroundStyle(Statement.dim).monospacedDigit()
            }
            KernBar(fraction: Double(points ?? 0) / Double(of), color: color)
            if let note { Text(note).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1).minimumScaleFactor(0.75) }
        }
        .padding(.top, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(points.map { "\($0)" } ?? "no score") of \(of)" + (note.map { ". \($0)" } ?? ""))
    }
}

/// This night's bedtime against the average of the nights before it.
struct KernBedtimeCard: View {
    let result: AppleStyleSleepScore.Result
    let onset: Date
    let earlier: [KernSleepScore.Bedtime]

    private struct Bar: Identifiable {
        let id: Int
        let day: Date
        /// Minutes after 18:00, so an evening and a small-hours bedtime sit on one scale.
        let late: Double
        let current: Bool
    }

    private static func late(_ date: Date) -> Double {
        let minutes = KernSleepScore.minutesOfDay(date)
        return minutes >= 1_080 ? minutes - 1_080 : minutes + 360
    }

    private var bars: [Bar] {
        var out = earlier.enumerated().map { Bar(id: $0.offset, day: $0.element.wake, late: Self.late($0.element.onset), current: false) }
        out.append(Bar(id: out.count, day: onset.addingTimeInterval(6 * 3_600), late: Self.late(onset), current: true))
        return out
    }

    private var sentence: String {
        guard let off = result.bedtimeDeviationMinutes else {
            return "An average bedtime needs three earlier nights in Apple Health. There are \(earlier.count)."
        }
        if abs(off) < 5 { return "You fell asleep at your average bedtime." }
        return "You fell asleep \(Statement.duration(minutes: abs(off))) \(off > 0 ? "later" : "earlier") than your average bedtime."
    }

    var body: some View {
        StatementCard {
            StatementCardTitle(title: "Bedtime", note: earlier.isEmpty ? nil : "Last \(earlier.count) nights")
            Text(sentence).font(.kern(.subheadline)).foregroundStyle(Statement.dim).padding(.top, 6)
            HStack(alignment: .top) {
                figure("Average bedtime", result.averageBedtimeMinutes.map(KernSleepScore.clock(minutes:)) ?? "–", Statement.good)
                Spacer(minLength: 8)
                figure("This night", Statement.clock(onset), Statement.sleep, trailing: true)
            }
            .padding(.top, 12)
            if bars.count > 1 {
                let average = result.averageBedtimeMinutes.map { $0 >= 1_080 ? $0 - 1_080 : $0 + 360 }
                Chart {
                    ForEach(bars) { bar in
                        BarMark(x: .value("Night", bar.id), y: .value("Bedtime", bar.late), width: .ratio(0.55))
                            .foregroundStyle(bar.current ? Statement.sleep : Statement.raised)
                            .cornerRadius(3)
                    }
                    if let average {
                        RuleMark(y: .value("Average", average))
                            .foregroundStyle(Statement.good)
                            .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                    }
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .chartXScale(domain: -0.5...(Double(bars.count) - 0.5))
                .frame(height: 96)
                .padding(.top, 12)
                .accessibilityLabel("Bedtimes of the last \(bars.count) nights. Taller is later.")
                HStack {
                    Text(bars.first.map { $0.day.formatted(.dateTime.day().month(.abbreviated)) } ?? "")
                    Spacer()
                    Text("Taller is later")
                    Spacer()
                    Text(bars.last.map { $0.day.formatted(.dateTime.day().month(.abbreviated)) } ?? "")
                }
                .font(.kern(.caption2)).foregroundStyle(Statement.dim).padding(.top, 4)
            }
        }
    }

    private func figure(_ label: String, _ value: String, _ color: Color, trailing: Bool = false) -> some View {
        VStack(alignment: trailing ? .trailing : .leading, spacing: 2) {
            Text(label).font(.kern(.footnote)).foregroundStyle(Statement.dim)
            Text(value).font(.kern(.title, .bold)).monospacedDigit().foregroundStyle(color)
        }
    }
}
