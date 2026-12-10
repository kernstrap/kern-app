import SwiftUI
import StrandAnalytics
import WhoopStore

// LOCAL PATCH 172 (not upstream): this week's training on the Energy tab, after Loopr's weekly dose. Minutes
// from every heart rate the strap stored (one mean per minute) in Kern's own zones; the maths is
// `KernWeeklyTraining`.
struct KernWeekTrainingCard: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore

    struct WeekRow: Identifiable {
        let start: Date
        let week: KernWeeklyTraining.Week
        var id: Date { start }
    }

    @State private var weeks: [WeekRow] = []

    /// LOCAL PATCH 202: the week the Units page sets ("Week starts on"), as goals and the weekly digest cut it.
    /// It was always Monday, so with a Sunday week this card and the goals counted different weeks.
    private static var calendar: Calendar { TrainingPreferences.weekCalendar }

    var body: some View {
        Group {
            if let now = weeks.first {
                StatementCard {
                    // LOCAL PATCH 191: the heading and rows every card on the page uses.
                    KernEyebrow(text: "This week's training", trailing: "1 dot = 5 min", icon: "calendar", tint: Statement.energy)
                    Text(TrainingPreferences.weekStart == .sunday   // LOCAL PATCH 202
                         ? "Sunday to Saturday. Every minute the strap saw, not only workouts."
                         : "Monday to Sunday. Every minute the strap saw, not only workouts.")
                        .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 6)
                    line(name: "Zone 2", range: range(2), done: now.week.zone2, target: KernWeeklyTraining.zone2Target,
                         color: Statement.energy)
                    line(name: "Hard", range: "zones 4 and 5, from \(Int(zone(4)?.lower.rounded() ?? 0)) bpm",
                         done: now.week.hard, target: KernWeeklyTraining.hardTarget, color: Statement.heart)
                    if let pace = paceLine(now.week) {
                        Text(pace).font(.kern(.subheadline)).padding(.top, 10).fixedSize(horizontal: false, vertical: true)
                    }
                    if weeks.count > 1 {
                        StatementRule().padding(.top, 8)
                        ForEach(weeks.dropFirst()) { row in
                            KernRow(label: weekTitle(row.start),
                                    detail: row.week.daysWithData < 7 ? "\(row.week.daysWithData) days with the strap" : nil,
                                    value: row.week.daysWithData == 0 ? "–"
                                        : "\(Int(row.week.zone2)) Z2 · \(Int(row.week.hard)) hard")
                                .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
        }
        .task(id: repo.refreshSeq) { await load() }
    }

    private func zone(_ n: Int) -> HRZone? { profile.hrZoneSet.zones.first { $0.number == n } }

    private func range(_ n: Int) -> String {
        guard let z = zone(n) else { return "" }
        return "\(Int(z.lower.rounded())) – \(Int(z.upper.rounded()) - 1) bpm"
    }

    private func line(name: String, range: String, done: Double, target: Double, color: Color) -> some View {
        let total = Int(target / 5), full = min(total, Int(done / 5))
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).font(.kern(.subheadline, .semibold))
                Text(range).font(.kern(.caption)).foregroundStyle(Statement.dim)
                Spacer()
                Text("\(Int(done))").font(.kern(.subheadline, .semibold)).monospacedDigit()
                Text("of \(Int(target)) min").font(.kern(.caption)).foregroundStyle(Statement.dim)
            }
            KernChipFlow(spacing: 4) {
                ForEach(0..<total, id: \.self) { i in
                    Circle().fill(i < full ? color : Color.clear)
                        .overlay(Circle().stroke(i < full ? color : Statement.rule, lineWidth: 1.5))
                        .frame(width: 11, height: 11)
                }
            }
        }
        .padding(.top, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name): \(Int(done)) of \(Int(target)) minutes")
    }

    private func paceLine(_ week: KernWeeklyTraining.Week) -> String? {
        let cal = Self.calendar
        let today = cal.startOfDay(for: Date())
        guard let start = weeks.first?.start,
              let passed = cal.dateComponents([.day], from: start, to: today).day else { return nil }
        let left = 7 - passed
        let z2 = KernWeeklyTraining.perDayLeft(done: week.zone2, target: KernWeeklyTraining.zone2Target, daysLeft: left)
        let hard = KernWeeklyTraining.perDayLeft(done: week.hard, target: KernWeeklyTraining.hardTarget, daysLeft: left)
        switch (z2, hard) {
        case (nil, nil): return "Both targets met this week."
        case (let z?, nil): return "Hard minutes done. Zone 2 needs about \(z) a day for the rest of the week."
        case (nil, let h?): return "Zone 2 done. About \(h) hard minutes a day would make the rest."
        case (let z?, let h?):
            return left == 1 ? "Today would need \(z) minutes of Zone 2 and \(h) hard."
                : "To make both: about \(z) minutes of Zone 2 and \(h) hard a day, \(left) days including today."
        }
    }

    private func weekTitle(_ start: Date) -> String {
        let end = Self.calendar.date(byAdding: .day, value: 6, to: start) ?? start
        return "\(start.formatted(.dateTime.day().month(.abbreviated))) – \(end.formatted(.dateTime.day().month(.abbreviated)))"
    }

    private func load() async {
        let cal = Self.calendar
        guard let thisWeek = cal.dateInterval(of: .weekOfYear, for: Date())?.start else { return }
        let zones = profile.hrZoneSet
        var out: [WeekRow] = []
        for back in 0..<4 {
            guard let start = cal.date(byAdding: .day, value: -7 * back, to: thisWeek),
                  let end = cal.date(byAdding: .day, value: 7, to: start) else { continue }
            let buckets = await repo.hrBuckets(from: Int(start.timeIntervalSince1970),
                                               to: Int(min(end, Date()).timeIntervalSince1970), bucketSeconds: 60)
            let week = KernWeeklyTraining.week(minutes: buckets.map { ($0.ts, $0.bpm) }, zones: zones) {
                Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval($0)))
            }
            out.append(WeekRow(start: start, week: week))
        }
        // Weeks before the strap are left off, except this one.
        weeks = out.enumerated().filter { $0.offset == 0 || $0.element.week.daysWithData > 0 }.map(\.element)
    }
}
