import SwiftUI
import Charts
import StrandAnalytics
import StrandCore

// LOCAL PATCH (not upstream): stress on the Heart page. Both figures were already worked out and stored by
// the app and shown on no Kern screen: the day's level (`stress`, 0 to 3, from the night's resting pulse and
// HRV against the wearer's own normal, `StressMath`) and the hour-by-hour curve (`DaytimeStress`, the same
// proxy from the day's pulse and beat-to-beat, the one upstream's Stress screen draws).
//
// LOCAL PATCH 251: the figure, its word and the week are now the mean of the day's scored hours
// (`DaytimeStress.Result.dayMean`), read with the personal baseline (on by default), so the word and the bars
// beside it say the same thing. The night's level is no longer shown: it was the night's pulse and HRV, which
// Charge already reads.

/// The words for a level on the 0 to 3 scale.
enum KernStressLevel {
    static func word(_ level: Double) -> String {
        switch level {
        case ..<1: return "Calm"
        case ..<2: return "Raised"
        default: return "High"
        }
    }

    /// LOCAL PATCH 252: the 0 to 3 level shown out of 100. Only the figure changes; the words keep their
    /// bands (calm under 33, raised under 67, high above).
    static func score(_ level: Double) -> Int { Int((min(max(level, 0), 3) / 3 * 100).rounded()) }
    static func text(_ level: Double?) -> String { level.map { String(score($0)) } ?? "–" }
}

struct KernStressCard: View {
    /// The day shown; the curve runs from its midnight to `now` (the end of the day for a past day).
    let now: Date
    let isToday: Bool

    @EnvironmentObject private var repo: Repository
    @State private var weekMeans: [String: Double] = [:]
    @State private var curve: DaytimeStress.Result?
    @State private var loaded = false

    private var dayKey: String { Repository.localDayKey(now) }
    private var level: Double? { curve?.dayMean }
    private var week: [(day: String, value: Double?)] {
        (0..<7).reversed().map { back in
            let key = HealthspanWindow.dayKey(dayKey, plus: -back)
            return (key, back == 0 ? level : weekMeans[key])
        }
    }
    private var scoredHours: Int { curve?.scored.count ?? 0 }

    var body: some View {
        StatementCard {
            StatementCardTitle(title: "Stress", note: "0 calm · 100 high")
            if !loaded {
                RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous).fill(Statement.raised).frame(height: 190)   // LOCAL PATCH 184: shared size
                    .accessibilityLabel("Loading")
            } else {
                figure
                if let curve, !curve.scored.isEmpty {
                    Text("Hour by hour").font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 12)
                    hours(curve).frame(height: 110).padding(.top, 4)
                    if curve.activityMaskedHours > 0 {
                        Text("Grey hours were active; moving raises the pulse, so they are not judged.")
                            .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 4)
                    }
                }
                StatementRule().padding(.top, 12)
                weekRow.padding(.top, 8)
                if let curve, curve.hrOnlyFallback {
                    Text("No beat-to-beat history to compare with yet, so the hours are judged on pulse alone.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 8)
                }
            }
        }
        .task(id: "\(repo.refreshSeq)|\(dayKey)") { await load() }
    }

    private var figure: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(KernStressLevel.text(level))
                .font(.kern(size: 44, .bold)).monospacedDigit().foregroundStyle(Statement.heart)
            VStack(alignment: .leading, spacing: 1) {
                Text(level.map { "\(KernStressLevel.word($0)) \(isToday ? "today" : "that day")" } ?? "Not scored yet")
                    .font(.kern(.headline))
                Text(level == nil ? (isToday ? "No hours scored yet today" : "No hours scored that day")
                     : "Average of \(scoredHours) scored \(scoredHours == 1 ? "hour" : "hours"), pulse and HRV "
                       + (PuffinExperiment.stressPersonalBaselineEnabled ? "against your usual days" : "against the day's calmest hours"))
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private struct HourBar: Identifiable {
        let id: Int
        let level: Double
        let masked: Bool
    }

    private func hours(_ result: DaytimeStress.Result) -> some View {
        let bars = result.hours.compactMap { point -> HourBar? in
            if point.maskedForActivity { return HourBar(id: point.hour, level: 0.4, masked: true) }
            return point.level.map { HourBar(id: point.hour, level: max($0, 0.08), masked: false) }
        }
        return Chart(bars) { bar in
            RectangleMark(xStart: .value("From", Double(bar.id) + 0.15), xEnd: .value("To", Double(bar.id) + 0.85),
                          yStart: .value("Zero", 0.0), yEnd: .value("Level", Double(KernStressLevel.score(bar.level))))
                .foregroundStyle(bar.masked ? Statement.raised : Statement.heart.opacity(0.35 + 0.65 * min(bar.level, 3) / 3))
                .cornerRadius(2)
                // LOCAL PATCH 194: a bar read out as its hour and level; VoiceOver had "10,2 to 10,8, 0 to 2,33".
                .accessibilityLabel(String(format: "%02d:00", bar.id))
                .accessibilityValue(bar.masked ? "Active, not judged"
                                    : "\(KernStressLevel.score(bar.level)) of 100")
        }
        .chartXScale(domain: 0...24)
        .chartYScale(domain: 0...100)
        .chartXAxis {
            AxisMarks(values: [0, 6, 12, 18, 24]) { value in
                AxisValueLabel { Text(String(format: "%02d", value.as(Int.self) ?? 0)).foregroundStyle(Statement.dim) }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0, 50, 100]) { _ in
                AxisGridLine().foregroundStyle(Statement.rule)
                AxisValueLabel().foregroundStyle(Statement.dim)
            }
        }
        .accessibilityLabel("Stress by hour")
    }

    private var weekRow: some View {
        HStack(spacing: 0) {
            ForEach(week, id: \.day) { item in
                VStack(spacing: 2) {
                    Text(Self.weekday(item.day)).font(.kern(.caption)).foregroundStyle(Statement.dim)
                    Text(KernStressLevel.text(item.value))
                        .font(.kern(.footnote, .semibold)).monospacedDigit()
                        .foregroundStyle(item.value == nil ? Statement.dim : Statement.heart)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Stress over the last seven days")
    }

    private static func weekday(_ key: String) -> String {
        let parser = DateFormatter()
        parser.calendar = Calendar(identifier: .gregorian)
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: key) else { return "" }
        return date.formatted(.dateTime.weekday(.abbreviated))
    }

    private func load() async {
        let personal = PuffinExperiment.stressPersonalBaselineEnabled
        curve = await StressDayCurve.today(repo: repo, now: now, personalBaseline: personal)?.result
        loaded = true
        // The six days before, each scored the same way to its own end, one at a time after the figure is up.
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: now)
        for back in 1...6 {
            guard !Task.isCancelled, let dayStart = calendar.date(byAdding: .day, value: -back, to: start),
                  let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart)?.addingTimeInterval(-1) else { return }
            let mean = await StressDayCurve.today(repo: repo, now: dayEnd, personalBaseline: personal)?.result.dayMean
            guard !Task.isCancelled else { return }
            weekMeans[Repository.localDayKey(dayStart)] = mean
        }
    }
}

// MARK: - LOCAL PATCH 190: the Heart page's short Stress card

/// Stress at a glance on the Heart page: the day's word, the hours as bars in their level's colour, and one
/// line counting the hours that were not calm. The full card, with the figure and the week, is the page behind
/// it. Reads the same two stored series as `KernStressCard`.
struct KernStressStrip: View {
    let now: Date
    let isToday: Bool

    @EnvironmentObject private var repo: Repository
    @State private var level: Double?
    @State private var curve: DaytimeStress.Result?
    @State private var loaded = false

    private var dayKey: String { Repository.localDayKey(now) }

    private var trailing: String {
        guard loaded else { return "›" }
        return (level.map { "\(KernStressLevel.score($0)) · \(KernStressLevel.word($0))" } ?? "Not scored yet") + " ›"   // LOCAL PATCH 252
    }

    /// Hours with a level of their own; hours spent moving carry none.
    private var scored: [DaytimeStress.HourPoint] {
        (curve?.hours ?? []).filter { $0.level != nil && !$0.maskedForActivity }
    }

    private var note: String {
        let scored = scored
        guard !scored.isEmpty else { return isToday ? "No hours scored yet today." : "No hours scored that day." }
        let raised = scored.filter { ($0.level ?? 0) >= 1 }
        let hours = "\(scored.count) scored \(scored.count == 1 ? "hour" : "hours")"
        guard !raised.isEmpty else { return "Calm through \(scored.count == 1 ? "the one scored hour" : "all \(hours)")." }
        let peak = curve?.peak.map { ", highest around \(String(format: "%02d:00", $0.hour))" } ?? ""
        return "\(raised.count) of \(hours) raised or high\(peak)."
    }

    static func color(_ level: Double) -> Color {
        switch level {
        case ..<1: return Statement.vitals
        case ..<2: return KernSoft.amber
        default: return Statement.heart
        }
    }

    @Environment(\.kernOpenHealth) private var openHealth   // LOCAL PATCH 254

    var body: some View {
        // LOCAL PATCH 254: Stress is a part of Health; the strip opens Health there (was a page with this one card).
        if let openHealth {
            Button { openHealth(.stress) } label: { strip }
                .buttonStyle(.kernPlain)
                .accessibilityHint("Opens Stress on Health")
                .task(id: "\(repo.refreshSeq)|\(dayKey)") { await load() }
        } else {
            NavigationLink {
                KernSubPage(title: "Stress", subtitle: Statement.longDay(now)) { KernStressCard(now: now, isToday: isToday) }
            } label: { strip }
            .buttonStyle(.kernPlain)
            .accessibilityHint("Opens Stress")
            .task(id: "\(repo.refreshSeq)|\(dayKey)") { await load() }
        }
    }

    private var strip: some View {
            StatementCard {
                KernEyebrow(text: "Stress", trailing: trailing, icon: "brain.head.profile", tint: Statement.vitals)
                bars.frame(height: 46).padding(.top, 12)
                KernHourAxis().padding(.top, 4)
                // LOCAL PATCH (Kern 1.1.0): the note's line is held while the hours load, so the card does not grow
                // under the reader when it arrives.
                Text(loaded ? note : " ").font(.kern(.footnote)).foregroundStyle(Statement.body)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                    .accessibilityHidden(!loaded)
            }
            .contentShape(Rectangle())
    }

    /// 24 round-topped bars: a scored hour in its level's colour, an hour spent moving as a grey bar, an hour
    /// with nothing as a stub.
    private var bars: some View {
        let byHour = Dictionary((curve?.hours ?? []).map { ($0.hour, $0) }, uniquingKeysWith: { first, _ in first })
        return Canvas { context, size in
            let slot = size.width / 24
            let width = max(2, slot * 0.68)
            for hour in 0..<24 {
                let point = byHour[hour]
                var height: CGFloat = 3
                var color = Statement.raised
                if let point, point.maskedForActivity {
                    height = size.height * 0.22
                } else if let level = point?.level {
                    height = max(5, CGFloat(min(level, 3) / 3) * size.height)
                    color = Self.color(level)
                }
                let rect = CGRect(x: CGFloat(hour) * slot + (slot - width) / 2, y: size.height - height, width: width, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: width / 2, style: .continuous), with: .color(color))
            }
        }
        .accessibilityLabel("Stress by hour")
    }

    private func load() async {
        let result = await StressDayCurve.today(repo: repo, now: now,
                                                personalBaseline: PuffinExperiment.stressPersonalBaselineEnabled)?.result
        guard !Task.isCancelled else { return }
        level = result?.dayMean   // LOCAL PATCH 251: the day's hours, as the bars below it
        curve = result
        loaded = true
    }
}
