import SwiftUI
import Charts
import StrandAnalytics
import StrandCore
import WhoopStore

// LOCAL PATCH 164 (not upstream): the body clock. Kern's own nights only, as stored (corrections included);
// Apple Watch nights are left out, as everywhere since patch 162.
//
//   • an actogram: one bar per night, bed to wake, coloured by that night's Rest
//   • usual bedtime and wake (circular mean) and how far they move (circular deviation)
//   • regularity: the Sleep Regularity Index (Phillips 2017): the chance of being in the same state (asleep or
//     awake) at any moment and the same moment 24 h later, scaled to 0–100, from 5-minute steps
//   • weekend shift: mid-sleep on nights waking Saturday or Sunday against the others
//   • one finding, when there is one: Rest after late bedtimes against the rest
enum KernBodyClock {
    struct Night: Identifiable, Equatable {
        let start: Int
        let end: Int
        let rest: Double?
        var id: Int { start }
        var wakeDate: Date { Date(timeIntervalSince1970: TimeInterval(end)) }
    }

    struct Summary: Equatable {
        let nights: [Night]
        /// Minutes after local midnight (may be negative before midnight, so 23:30 is −30).
        let bedtime: Double
        let bedtimeSpread: Double
        let wake: Double
        let wakeSpread: Double
        let regularity: Double?
        /// Minutes; positive means later on weekends.
        let weekendShift: Double?
        let finding: String?
    }

    static let windowNights = 28

    @MainActor static func load(repo: Repository, nights count: Int = windowNights) async -> [Night] {
        let store = repo.sleepPresentation
        let revision = SleepPresentationRevision(repo: repo)
        guard let presentation = try? await store.presentation(repo: repo, revision: revision) else { return [] }
        await KernSleepScore.shared.refresh()
        var out: [Night] = []
        for offset in 0..<min(presentation.groups.count, count) {
            guard let night = try? await store.night(offset: offset, presentation: presentation, repo: repo,
                                                     revision: revision) else { continue }
            let start = night.session.effectiveStartTs, end = night.session.endTs
            guard end - start >= 3 * 3_600 else { continue }   // a nap is not a night
            out.append(Night(start: start, end: end, rest: Double(KernSleepScore.shared.result(for: night).total)))
        }
        return out.sorted { $0.start < $1.start }
    }

    /// Minutes after local midnight of a moment, folded to −12 h … +12 h around midnight.
    static func clockMinutes(_ ts: Int, calendar: Calendar = .current) -> Double {
        let date = Date(timeIntervalSince1970: TimeInterval(ts))
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        var m = Double((parts.hour ?? 0) * 60 + (parts.minute ?? 0)) + Double(parts.second ?? 0) / 60
        if m >= 12 * 60 { m -= 24 * 60 }
        return m
    }

    /// Circular mean and mean absolute deviation (minutes) of clock times.
    static func circular(_ minutes: [Double]) -> (mean: Double, spread: Double)? {
        guard !minutes.isEmpty else { return nil }
        let angles = minutes.map { $0 / 1_440 * 2 * Double.pi }
        let x = angles.map(cos).reduce(0, +), y = angles.map(sin).reduce(0, +)
        var mean = atan2(y, x) / (2 * Double.pi) * 1_440
        if mean >= 720 { mean -= 1_440 }
        let deviations = minutes.map { m -> Double in
            var d = (m - mean).truncatingRemainder(dividingBy: 1_440)
            if d > 720 { d -= 1_440 }
            if d < -720 { d += 1_440 }
            return abs(d)
        }
        return (mean, deviations.reduce(0, +) / Double(deviations.count))
    }

    /// The Sleep Regularity Index over the span the nights cover, in 5-minute steps; nil under a week.
    static func regularity(_ nights: [Night], step: Int = 300) -> Double? {
        guard nights.count >= 7, let first = nights.first?.start, let last = nights.map(\.end).max() else { return nil }
        func asleep(_ t: Int) -> Bool { nights.contains { t >= $0.start && t < $0.end } }
        var same = 0, total = 0
        var t = first - 3 * 3_600
        while t + 86_400 <= last {
            if asleep(t) == asleep(t + 86_400) { same += 1 }
            total += 1
            t += step
        }
        guard total > 0 else { return nil }
        return 200 * Double(same) / Double(total) - 100
    }

    static func summary(_ nights: [Night], calendar: Calendar = .current) -> Summary? {
        guard nights.count >= 3,
              let bed = circular(nights.map { clockMinutes($0.start, calendar: calendar) }),
              let wake = circular(nights.map { clockMinutes($0.end, calendar: calendar) }) else { return nil }

        let mid = { (n: Night) in clockMinutes((n.start + n.end) / 2, calendar: calendar) }
        let isWeekend = { (n: Night) in calendar.isDateInWeekend(n.wakeDate) }
        let weekend = nights.filter(isWeekend).map(mid), weekday = nights.filter { !isWeekend($0) }.map(mid)
        var shift: Double?
        if let a = circular(weekend)?.mean, let b = circular(weekday)?.mean {
            var d = a - b
            if d > 720 { d -= 1_440 }
            if d < -720 { d += 1_440 }
            shift = d
        }

        // Rest after late bedtimes: past the usual bedtime plus an hour, at a half hour.
        var finding: String?
        let cut = ((bed.mean + 60) / 30).rounded() * 30
        let scored = nights.filter { $0.rest != nil }
        let late = scored.filter { clockMinutes($0.start, calendar: calendar) > cut }.compactMap(\.rest)
        let early = scored.filter { clockMinutes($0.start, calendar: calendar) <= cut }.compactMap(\.rest)
        if late.count >= 3, early.count >= 3 {
            let a = late.reduce(0, +) / Double(late.count), b = early.reduce(0, +) / Double(early.count)
            if abs(a - b) >= 5 {
                finding = "Nights after a bedtime past \(clockText(cut)) scored Rest \(Int(a.rounded())) on average, earlier ones \(Int(b.rounded()))."
            }
        }
        if finding == nil, let earliest = nights.map({ clockMinutes($0.start, calendar: calendar) }).min(),
           let latest = nights.map({ clockMinutes($0.start, calendar: calendar) }).max(), latest - earliest >= 180 {
            finding = "Your bedtime moves the most: from \(clockText(earliest)) to \(clockText(latest)) over these nights."
        }
        return Summary(nights: nights, bedtime: bed.mean, bedtimeSpread: bed.spread, wake: wake.mean,
                       wakeSpread: wake.spread, regularity: regularity(nights), weekendShift: shift, finding: finding)
    }

    /// LOCAL PATCH 234: in the phone's own clock style (11:07 PM, or 23:07 on a 24-hour phone), as every
    /// other time in Kern is; `hourOnly` is the chart's axis ("9 PM" / "21").
    static func clockText(_ minutes: Double, hourOnly: Bool = false) -> String {
        var m = Int(minutes.rounded()) % 1_440
        if m < 0 { m += 1_440 }
        let date = Calendar.current.startOfDay(for: Date()).addingTimeInterval(TimeInterval(m * 60))
        return hourOnly ? date.formatted(.dateTime.hour()) : Statement.clock(date)
    }

    static func spreadText(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        return m < 60 ? "±\(m) min" : String(format: "±%d:%02d", m / 60, m % 60)
    }
}

/// The page, from the Sleep tab's Regularity tile.
struct KernBodyClockView: View {
    @EnvironmentObject private var repo: Repository
    @State private var summary: KernBodyClock.Summary?
    @State private var loaded = false

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Body clock", subtitle: summary.map { "Your last \($0.nights.count) nights" } ?? " ")
            if let summary {
                StatementCard { actogram(summary) }
                StatementTileGrid {
                    StatementTile(label: "Usual bedtime", value: KernBodyClock.clockText(summary.bedtime),
                                  color: Statement.sleep, note: KernBodyClock.spreadText(summary.bedtimeSpread))
                    StatementTile(label: "Usual wake", value: KernBodyClock.clockText(summary.wake),
                                  color: Statement.sleep, note: KernBodyClock.spreadText(summary.wakeSpread))
                    StatementTile(label: "Regularity", value: summary.regularity.map { "\(Int($0.rounded()))" } ?? "–",
                                  unit: summary.regularity == nil ? "" : "/ 100",
                                  note: summary.regularity == nil ? "Needs a week of nights" : "Same times day to day")
                    StatementTile(label: "Weekend shift",
                                  value: summary.weekendShift.map { ($0 >= 0 ? "+" : "−") + "\(Int(abs($0).rounded()))" } ?? "–",
                                  unit: summary.weekendShift == nil ? "" : "min",
                                  note: summary.weekendShift.map { $0 >= 0 ? "Later on weekends" : "Earlier on weekends" }
                                      ?? "Needs a weekend night")
                }
                if let finding = summary.finding {
                    StatementCard { Text(finding).font(.kern(.subheadline)) }
                }
                Text("Bars run from falling asleep to waking, coloured by Rest: purple 70 and over, orange 55 to 69, red under 55. The band is your usual window. Regularity is the chance of being asleep or awake at the same moment on consecutive days, 100 when every day is the same. Only nights the strap recorded; naps are left out.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 4)
            } else if loaded {
                StatementCard { Text("Needs three nights first.").font(.kern(.body)) }
            }
        }
        .task(id: SleepPresentationRevision(repo: repo)) {
            summary = KernBodyClock.summary(await KernBodyClock.load(repo: repo))
            loaded = true
        }
    }

    private func color(_ rest: Double?) -> Color {
        guard let rest else { return Statement.dim }
        return rest >= 70 ? Statement.sleep : (rest >= 55 ? Statement.energy : Statement.heart)
    }

    /// Hours after 18:00 the evening before the wake day, so a night reads as one bar top to bottom.
    private func hours(_ ts: Int, wake: Date) -> Double {
        let evening = Calendar.current.startOfDay(for: wake).addingTimeInterval(-6 * 3_600)
        return (Double(ts) - evening.timeIntervalSince1970) / 3_600
    }

    private func actogram(_ summary: KernBodyClock.Summary) -> some View {
        // Plotted as negative hours so earlier times sit higher, as on a clock face read top to bottom.
        let tops = summary.nights.map { hours($0.start, wake: $0.wakeDate) }
        let bottoms = summary.nights.map { hours($0.end, wake: $0.wakeDate) }
        let low = max(0, floor((tops.min() ?? 4) - 1)), high = min(24, ceil((bottoms.max() ?? 16) + 1))
        let usualTop = (summary.bedtime / 60) + 6, usualBottom = (summary.wake / 60) + 6
        let calendar = Calendar.current
        let first = calendar.startOfDay(for: summary.nights.first?.wakeDate ?? Date()).addingTimeInterval(-43_200)
        let last = calendar.startOfDay(for: summary.nights.last?.wakeDate ?? Date()).addingTimeInterval(43_200)
        return Chart {
            RectangleMark(xStart: .value("From", first), xEnd: .value("To", last),
                          yStart: .value("Usual bed", -usualTop), yEnd: .value("Usual wake", -usualBottom))
                .foregroundStyle(Statement.sleep.opacity(0.12))
            ForEach(summary.nights) { night in
                BarMark(x: .value("Night", night.wakeDate, unit: .day),
                        yStart: .value("Asleep", -hours(night.start, wake: night.wakeDate)),
                        yEnd: .value("Awake", -hours(night.end, wake: night.wakeDate)), width: .ratio(0.62))
                    .foregroundStyle(color(night.rest))
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            }
        }
        .chartYScale(domain: -high ... -low)
        .chartXScale(domain: first ... last)
        .chartYAxis {
            AxisMarks(position: .trailing, values: Array(stride(from: -high, through: -low, by: 3))) { value in
                AxisGridLine().foregroundStyle(Statement.rule)
                AxisValueLabel {
                    if let h = value.as(Double.self) { Text(KernBodyClock.clockText((-h - 6) * 60, hourOnly: true)).font(.kern(.caption2)) }
                }
            }
        }
        .chartXAxis {
            // LOCAL PATCH 195: fewer dates when the text is larger; eight of them ran into each other there.
            AxisMarks(values: .stride(by: .day, count: max(1, textSize > .large ? Int((Double(summary.nights.count) / 3.5).rounded(.up)) : summary.nights.count / 6))) { _ in
                AxisValueLabel(format: .dateTime.day().month(.abbreviated)).font(.kern(.caption2))
            }
        }
        .frame(height: 260)
    }
}
