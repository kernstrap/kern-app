import SwiftUI
import Charts
import StrandAnalytics
import StrandCore
import WhoopStore

// LOCAL PATCH (not upstream): Body, from Browse. Weight, body fat and lean mass as Apple Health and Kern hold
// them, and VO₂max from the Apple Watch beside the strap's own estimate. Nothing here is new data: all of it
// was stored and reachable only as bare rows in All metrics.

struct KernBodyView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    // LOCAL PATCH 214: the body's other pages, while on (Settings › Experiments › Strap turns them on).
    @AppStorage(HealthspanFeature.defaultsKey) private var agelessOn = false
    @AppStorage(RhythmAgeFeature.defaultsKey) private var rhythmAgeOn = false

    @State private var weight: [StatementDayPoint] = []
    @State private var bodyFat: [(day: String, value: Double)] = []
    @State private var lean: [(day: String, value: Double)] = []
    @State private var appleVO2: [(day: String, value: Double)] = []
    @State private var strapVO2: [(day: String, value: Double)] = []
    @State private var loaded = false

    /// VO₂max readings further apart than this are called out as disagreeing.
    private static let vo2Disagree = 5.0

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Body", subtitle: subtitle)
            if let last = weight.last {
                StatementFigure(value: String(format: "%.1f", locale: .current, last.value),
                                caption: "kg · \(last.date.formatted(.dateTime.day().month(.abbreviated)))",
                                color: Statement.accent)
            } else if loaded {
                StatementFigure(value: "–", caption: "no weight recorded", color: Statement.accent)
            }
            if weight.count > 1 { weightCard }
            // LOCAL PATCH 213: the weigh-ins and logging one; Body is weight's one home (was the original Weight page).
            if loaded { KernWeighInsCard { await load() } }
            if loaded, bodyFat.last != nil || lean.last != nil {
                StatementTileGrid {
                    // LOCAL PATCH 192: icons before the names, as the other pages' tiles.
                    StatementTile(label: "Body fat", value: bodyFat.last.map { String(format: "%.1f", locale: .current, $0.value) } ?? "–",
                                  unit: "%", color: Statement.accent, icon: "drop", note: fatNote)
                    StatementTile(label: "Lean mass", value: lean.last.map { String(format: "%.1f", locale: .current, $0.value) } ?? "–",
                                  unit: "kg", color: Statement.accent, icon: "figure.strengthtraining.traditional",
                                  note: lean.last.map { Self.shortDay($0.day) } ?? "Not measured")
                }
            }
            if loaded, appleVO2.last != nil || strapVO2.last != nil { vo2Card }
            if !loaded {
                ForEach(0..<2, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: KernRadius.card, style: .continuous).fill(Statement.surface).frame(height: 180)   // LOCAL PATCH 184: shared size
                }
                .accessibilityLabel("Loading")
            }
            // LOCAL PATCH 214: the lab book (bloods, blood pressure, your own measurements) had no way in from Kern,
            // and AgeLess and the daily rhythm said "shown on Health", a page Kern does not have. Their home is here.
            // LOCAL PATCH 267: AgeLess and the daily rhythm are cards with their figures, not rows to another page.
            if agelessOn || rhythmAgeOn { KernBodyAgeCards(ageless: agelessOn, rhythm: rhythmAgeOn) }
            KernMoreList {
                NavigationLink(value: MoreDestination.labBook) {
                    KernMoreRow(icon: "books.vertical.fill", color: Statement.vitals, title: "Lab book",
                                detail: "Blood tests, blood pressure and measurements you keep")
                }
            }
            .buttonStyle(.kernPlain)
            Text("Weight and body composition come from Apple Health and the weigh-ins logged in Kern. The VO₂max bands are the 10th, 25th, 50th and 75th percentiles of the FRIEND registry (Kaminsky 2015, US treadmill tests) for your age and the sex in Profile, after Loopr. Wrist and strap estimates can be 13–15 % off, so the trend says more than one figure.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
        }
        .refreshable { await load() }
        .task(id: repo.refreshSeq) { await load() }
    }

    private var subtitle: String {
        guard let first = weight.first, let last = weight.last, weight.count > 1 else { return "Weight and fitness" }
        let change = last.value - first.value
        let sign = change < 0 ? "−" : "+"
        return "\(sign)\(String(format: "%.1f", locale: .current, abs(change))) kg since \(first.date.formatted(.dateTime.day().month(.abbreviated).year()))"
    }

    private var fatNote: String {
        guard let last = bodyFat.last else { return "Not measured" }
        guard let first = bodyFat.first, first.day != last.day else { return Self.shortDay(last.day) }
        let change = last.value - first.value
        return "\(Self.shortDay(last.day)) · \(change < 0 ? "down" : "up") from \(String(format: "%.1f", locale: .current, first.value))"
    }

    private var weightCard: some View {
        let values = weight.map(\.value)
        let low = (values.min() ?? 60) - 1
        let high = (values.max() ?? 100) + 1
        return StatementCard {
            KernEyebrow(text: "Weight", trailing: "\(weight.count) weigh-ins · kg", icon: "scalemass", tint: Statement.accent)
                .padding(.bottom, 8)   // LOCAL PATCH 192
            Chart(weight) { point in
                LineMark(x: .value("Day", point.date, unit: .day), y: .value("kg", point.value))
                    .foregroundStyle(Statement.accent)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                PointMark(x: .value("Day", point.date, unit: .day), y: .value("kg", point.value))
                    .foregroundStyle(Statement.accent)
                    .symbolSize(18)
            }
            .chartYScale(domain: low...max(high, low + 4))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated)).foregroundStyle(Statement.dim)
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(Statement.rule)
                    AxisValueLabel().foregroundStyle(Statement.dim)
                }
            }
            .frame(height: 140)
            .accessibilityLabel("Weight by day")
        }
    }

    // LOCAL PATCH 94: the Apple Watch figure is the number; the strap's estimate (Jurca fitted to those
    // readings, `KernVO2`) is the second line and carries on once the watch is no longer worn.
    // LOCAL PATCH 170: the Apple Watch figure leads only while it is recent.
    static let appleFreshDays = 30

    private var appleIsFresh: Bool {
        guard let day = appleVO2.last?.day,
              let date = StatementDayPoint.points([(day: day, value: 0)], strap: true).first?.date else { return false }
        return Date().timeIntervalSince(date) < Double(Self.appleFreshDays) * 86_400
    }

    private var vo2Card: some View {
        let fromApple = appleIsFresh || strapVO2.last == nil
        let headline = fromApple ? (appleVO2.last ?? strapVO2.last) : strapVO2.last
        return StatementCard {
            // LOCAL PATCH 192: the heading and figure of the other pages' cards (the figure was 40 pt, bold, blue).
            KernEyebrow(text: "VO₂max", trailing: "ml/kg/min", icon: "lungs", tint: Statement.accent)
            if let headline {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(String(format: "%.1f", locale: .current, headline.value))
                        .font(.kern(size: 28, .semibold)).tracking(-0.5).monospacedDigit()
                    Text(fromApple ? "Apple Watch · \(Self.shortDay(headline.day))" : "Strap estimate · \(Self.shortDay(headline.day))")
                        .font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
                .padding(.top, 6).padding(.bottom, 6)
                gauge(headline.value)
            }
            if let last = appleVO2.last {
                StatementRow(label: "Apple Watch",
                             detail: fromApple ? "\(appleVO2.count) readings, measured during walks and runs"
                                : "Last measured \(Self.shortDay(last.day)); no readings since the watch came off",
                             value: String(format: "%.1f", locale: .current, last.value))
                StatementRule()
            }
            StatementRow(label: "Strap estimate",
                         detail: strapVO2.last.map { "\(Self.shortDay($0.day)) · from weight, resting pulse and age, fitted to your Apple Watch readings" }
                            ?? "Weekly, once the strap has a week of nights",
                         value: strapVO2.last.map { String(format: "%.1f", locale: .current, $0.value) } ?? "–")
            if appleIsFresh, let apple = appleVO2.last?.value, let strap = strapVO2.last?.value, abs(apple - strap) > Self.vo2Disagree {
                Text("These disagree by \(Int(abs(apple - strap).rounded())). The Apple Watch figure is the one to go by.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.heart).padding(.top, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // LOCAL PATCH 171: where the figure sits among people of the same age and sex (FRIEND 2015, after Loopr).
    private var normsMale: Bool? {
        switch profile.sex {
        case "male": return true
        case "female": return false
        default: return profile.bodyFormulaSex == "female" ? false : (profile.bodyFormulaSex == "male" ? true : nil)
        }
    }

    @ViewBuilder
    private func gauge(_ value: Double) -> some View {
        if let male = normsMale, let row = KernFitnessNorms.row(age: profile.age, male: male) {
            let low = min(row.p10 - 7, value - 2), high = max(row.p75 + 7, value + 2)
            let edges = [low] + row.cuts + [high]
            let colors = [Statement.heart, Statement.energy, Statement.dim, Statement.good.opacity(0.7), Statement.good]
            VStack(alignment: .leading, spacing: 4) {
                GeometryReader { geo in
                    let x = { (v: Double) in geo.size.width * (v - low) / (high - low) }
                    ZStack(alignment: .leading) {
                        ForEach(0..<5, id: \.self) { i in
                            RoundedRectangle(cornerRadius: 3).fill(colors[i].opacity(0.75))
                                .frame(width: max(0, x(edges[i + 1]) - x(edges[i]) - 2), height: 10)
                                .offset(x: x(edges[i]))
                        }
                        RoundedRectangle(cornerRadius: 1.5).fill(Statement.text)
                            .frame(width: 3, height: 24).offset(x: x(value) - 1.5)
                    }
                    .frame(height: 24)
                }
                .frame(height: 24)
                HStack {
                    ForEach(row.cuts, id: \.self) { cut in
                        Text(String(format: "%.0f", cut)).font(.kern(.caption2)).foregroundStyle(Statement.dim).monospacedDigit()
                        if cut != row.cuts.last { Spacer() }
                    }
                }
                .padding(.horizontal, 24)
                Text(normsLine(value, row: row, male: male)).font(.kern(.footnote)).foregroundStyle(Statement.body).padding(.top, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, 6)
            .accessibilityElement(children: .combine)
        }
    }

    private func normsLine(_ value: Double, row: KernFitnessNorms.Row, male: Bool) -> String {
        let group = "\(male ? "men" : "women") aged \(row.ageLower) to \(row.ageUpper)"
        let middle = String(format: "%.1f", locale: .current, row.p50)
        if let p = KernFitnessNorms.percentile(value, row: row) {
            let gap = row.p50 - value
            let tail = gap > 0 ? " The middle is \(middle), \(Int(gap.rounded())) above you." : " The middle is \(middle)."
            return "About the \(Self.ordinal(p)) percentile for \(group).\(tail)"
        }
        return value < row.p10 ? "Under the 10th percentile for \(group). The middle is \(middle)."
            : "Above the 75th percentile for \(group)."
    }

    private static func ordinal(_ n: Int) -> String {
        let suffix = (11...13).contains(n % 100) ? "th" : (["th", "st", "nd", "rd"] + Array(repeating: "th", count: 6))[n % 10]
        return "\(n)\(suffix)"
    }

    private static func shortDay(_ key: String) -> String {
        StatementDayPoint.points([(day: key, value: 0)], strap: true).first?
            .date.formatted(.dateTime.day().month(.abbreviated)) ?? key
    }

    private func load() async {
        let apple = MetricResolver.appleHealthSource
        weight = StatementDayPoint.points(await repo.weightDailyValues(days: 730), strap: false)
        bodyFat = await repo.series(key: "body_fat", source: apple, days: 730)
        lean = await repo.series(key: "lean_mass", source: apple, days: 730)
        appleVO2 = await repo.series(key: "vo2max", source: apple, days: 730)
        strapVO2 = await repo.exploreSeries(key: "vo2max_est", source: Repository.whoopSource, days: 730)
        loaded = true
    }
}
