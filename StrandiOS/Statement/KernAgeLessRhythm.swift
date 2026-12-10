import SwiftUI
import Charts
import StrandDesign
import StrandAnalytics
import WhoopStore
import WhoopProtocol

// LOCAL PATCH 216 (not upstream): AgeLess, Daily rhythm and Rhythm as Kern pages. They were the original screens
// (`AgeLessScreen` with `HealthspanDetailView` / `HealthspanSection`, `RhythmAgeDetailView`, `RhythmHost` with
// `RhythmView` and its consent gate) shown on Kern's ground through `.kernForm()`. Same resolvers and the same
// numbers: `HealthspanSnapshot.load`, `RhythmAgeSnapshot.load`, the original Rhythm load and `RhythmScreener`; the
// words come from the original helpers (`HealthspanSection`, `HealthspanDetailView.title/body`, `RhythmAgeText`).
// Only the drawn motifs of the two About sheets are left out (decoration); every figure, note, link and step is here.

// MARK: - Shared parts

private enum KernAgeTone {
    /// Years removed: the young side.
    static let young = Statement.good
    /// Years added: the old side.
    static let old = Statement.energy

    static func text(_ years: Double?) -> Color {
        guard let years else { return Statement.faint }
        if years > 0.05 { return old }
        if years < -0.05 { return young }
        return Statement.dim
    }

    static func tick(_ years: Double, max: Double) -> Color {
        if years > 0.05 { return old.opacity(0.4 + 0.6 * min(1, years / max)) }
        if years < -0.05 { return young.opacity(0.4 + 0.6 * min(1, -years / max)) }
        return Statement.raised
    }
}

/// A sheet in Kern's look with a Done button.
private struct KernAgeSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    var subtitle = ""
    @ViewBuilder var content: () -> Content

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: title, subtitle: subtitle)
                content()
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.foregroundStyle(Statement.accent)
                }
            }
        }
        .environment(\.colorScheme, .dark)
    }
}

private struct KernAgeParagraph: View {
    let title: String?
    let text: String

    init(_ title: String? = nil, _ text: String) { self.title = title; self.text = text }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title { Text(title).font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.text) }
            Text(text).font(.kern(.subheadline)).foregroundStyle(Statement.body)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
    }
}

/// A study link row: its name, the citation, an arrow out.
private struct KernAgeStudyLink: View {
    let title: String
    let citation: String
    let url: URL

    var body: some View {
        Link(destination: url) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.kern(.subheadline)).foregroundStyle(Statement.text)
                    Text(verbatim: citation).font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Statement.accent)
            }
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
    }
}

/// An empty or waiting state inside a card: an icon and the words.
private struct KernAgeNote: View {
    let symbol: String
    let title: String?
    let text: String

    var body: some View {
        StatementCard {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(Statement.accent)
                    .frame(width: 32, height: 32).background(Statement.accent.opacity(0.18), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    if let title { Text(title).font(.kern(.subheadline, .semibold)) }
                    Text(text).font(.kern(.subheadline)).foregroundStyle(Statement.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
        }
    }
}

private func kernAgeDayDate(_ day: String) -> Date? { HealthspanSection.date(day) }

/// One point of an "Over time" chart.
private struct KernAgePoint: Identifiable {
    let date: Date
    let value: Double
    var id: Date { date }
}

// MARK: - AgeLess

/// AgeLess: the week's AgeLess age against the actual age, Aging speed, what the week says, the biggest levers,
/// every measure grouped as sleep, activity and fitness, and the age over time. Until there is a week, why not.
struct KernAgeLessScreen: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @State private var snapshot: HealthspanSnapshot?
    @State private var emptyReason = HealthspanEmptyReason.unknown
    @State private var loaded = false
    @State private var index: Int?
    @State private var showsAbout = false

    private var sex: HealthspanEngine.Sex? { HealthspanEngine.Sex(profileValue: profile.sex) }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "AgeLess", subtitle: subtitle) {
                Button { showsAbout = true } label: {
                    Image(systemName: "info.circle").font(.system(size: 17, weight: .semibold)).foregroundStyle(Statement.dim)
                        .frame(width: 36, height: 36).background(Color.white.opacity(0.07), in: Circle())
                }
                .buttonStyle(.kernPlain)
                .accessibilityLabel("About AgeLess")
            }
            if sex == nil {
                KernAgeNote(symbol: "person", title: nil, text: "Set your sex in your profile to see your AgeLess age.")
                KernMoreList {
                    NavigationLink(value: KernSettingsRoute.profile) {
                        KernMoreRow(icon: "person.fill", color: Statement.accent, title: "Profile", detail: "Sex, age, height and weight")
                    }
                }
                .buttonStyle(.kernPlain)
            } else if let snapshot, !snapshot.weeks.isEmpty {
                let shown = min(max(index ?? snapshot.weeks.count - 1, 0), snapshot.weeks.count - 1)
                let week = snapshot.weeks[shown]
                weekSwitcher(snapshot, shown: shown)
                hero(week)
                if let pace = week.pace { paceCard(week, pace: pace) }
                narrative(week)
                if !week.levers.isEmpty { KernAgeLessLevers(week: week) }
                ForEach(HealthspanDomain.allCases, id: \.self) { domain($0, week: week, today: snapshot.today) }
                if shown > 0 { trend(snapshot, shown: shown) }
            } else if loaded {
                emptyState
            } else {
                KernAgeNote(symbol: "hourglass", title: nil, text: "Reading your AgeLess age…")
            }
            KernMoreList {
                Button { showsAbout = true } label: {
                    KernMoreRow(icon: "info.circle", color: Statement.accent, title: "About AgeLess",
                                detail: "What it is, the studies, how it's calculated")
                }
            }
            .buttonStyle(.kernPlain)
            KernSettingsNote(text: "Beta. Not a medical value.")
        }
        .kernPage("AgeLess")
        .sheet(isPresented: $showsAbout) { KernAgeLessAboutSheet() }
        .task(id: repo.refreshSeq) { await load() }
    }

    private var subtitle: String {
        guard let week = snapshot?.weeks.last else { return "Weekly · Beta" }
        return week.isProvisional ? "Weekly · Provisional" : "Weekly · Beta"
    }

    private func load() async {
        if let sex {
            snapshot = await HealthspanSnapshot.load(repo: repo, age: profile.age, sex: sex)
            emptyReason = snapshot == nil ? HealthspanEmptyReason(await HealthspanSnapshot.gap(repo: repo)) : .unknown
        } else {
            snapshot = nil
        }
        loaded = true
    }

    @ViewBuilder private var emptyState: some View {
        switch emptyReason {
        case .steps:
            KernAgeNote(symbol: "figure.walk", title: nil,
                        text: "AgeLess needs your daily steps. Bring them in from Apple Health, or set up the step estimate in Settings.")
        case .measures(let missing):
            let names = missing.map(HealthspanSection.componentName).formatted(.list(type: .and))
            KernAgeNote(symbol: "hourglass", title: nil, text: String(localized: "AgeLess still needs: \(names)"))
        case .nights(let nights):
            KernAgeNote(symbol: "hourglass", title: nil,
                        text: String(localized: "Your AgeLess age appears after 30 nights of sleep data. \(nights) so far."))
        case .unknown:
            KernAgeNote(symbol: "hourglass", title: nil, text: "Your AgeLess age appears after 30 nights of sleep data.")
        }
    }

    // MARK: Week

    private func weekSwitcher(_ snapshot: HealthspanSnapshot, shown: Int) -> some View {
        let week = snapshot.weeks[shown]
        return HStack {
            Button { index = shown - 1 } label: {
                Image(systemName: "chevron.left").font(.system(size: 14, weight: .semibold)).frame(width: 44, height: 44)
            }
            .disabled(shown == 0)
            .accessibilityLabel("Previous week")
            Spacer()
            VStack(spacing: 2) {
                Text(verbatim: weekRange(week.day)).font(.kern(.subheadline, .semibold))
                if week.isProvisional {
                    Text("Based on \(week.coveredDays) of 182 days so far").font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
            }
            Spacer()
            Button { index = shown + 1 } label: {
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).frame(width: 44, height: 44)
            }
            .disabled(shown >= snapshot.weeks.count - 1)
            .accessibilityLabel("Next week")
        }
        .buttonStyle(.kernPlain)
        .foregroundStyle(Statement.dim)
        .kernPane(cornerRadius: KernRadius.medium)
    }

    private func weekRange(_ saturday: String) -> String {
        guard let start = kernAgeDayDate(saturday) else { return saturday }
        let end = start.addingTimeInterval(6 * 86_400)
        let f = Date.FormatStyle.dateTime.day().month(.abbreviated)
        return "\(start.formatted(f)) – \(end.formatted(f))"
    }

    // MARK: Hero

    private func hero(_ week: HealthspanWeek) -> some View {
        let age = week.result.healthspanAge, actual = week.result.chronologicalAge
        let gap = age - actual
        let projected = week.pace.map { HealthspanEngine.projectedAge(currentAge: age, pace: $0) }
        let used = week.result.componentsUsed, all = HealthspanEngine.Component.allCases.count
        return StatementCard(lifted: true) {
            VStack(spacing: 4) {
                Text("AgeLess age").font(.kern(.footnote, .semibold)).foregroundStyle(gap <= 0 ? KernAgeTone.young : KernAgeTone.old)
                Text(HealthspanSection.years(age)).font(.kern(size: 52, .medium)).tracking(-0.6).monospacedDigit()
                Text(abs(gap) < 0.05 ? String(localized: "Your actual age, \(HealthspanSection.years(actual))")
                     : gap < 0 ? String(localized: "\(HealthspanSection.years(-gap)) years younger than your \(HealthspanSection.years(actual))")
                     : String(localized: "\(HealthspanSection.years(gap)) years older than your \(HealthspanSection.years(actual))"))
                    .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            KernAgeLine(actual: actual, age: age, projected: projected)
                .frame(height: 54)
                .padding(.top, 14)
            if used < all {
                Text("Based on \(used) of \(all) measures").font(.kern(.caption)).foregroundStyle(Statement.dim)
                    .frame(maxWidth: .infinity).padding(.top, 8)
            }
        }
    }

    private func paceCard(_ week: HealthspanWeek, pace: Double) -> some View {
        StatementCard {
            StatementCardTitle(title: "Aging speed", note: HealthspanPaceSlider.paceText(pace))
            KernPaceScale(pace: pace)
            Text("In 6 months: \(HealthspanSection.years(HealthspanEngine.projectedAge(currentAge: week.result.healthspanAge, pace: pace))) if the last 30 days continue")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 10)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func narrative(_ week: HealthspanWeek) -> some View {
        let n = HealthspanEngine.narrative(result: week.result, pace: week.pace, levers: week.levers)
        return StatementCard {
            Text(HealthspanDetailView.title(n.kind)).font(.kern(.headline))
            Text(HealthspanDetailView.body(n)).font(.kern(.subheadline)).foregroundStyle(Statement.body)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
        }
    }

    // MARK: Measures

    private func domain(_ d: HealthspanDomain, week: HealthspanWeek, today: String) -> some View {
        let total = week.result.years(in: d)
        let recent = week.recentResult
        let components = HealthspanEngine.Component.allCases.filter { $0.domain == d }
        return StatementCard {
            HStack(alignment: .firstTextBaseline) {
                Text(HealthspanSection.domainName(d)).font(.kern(.headline))
                Spacer()
                Text(HealthspanSection.signedYears(total)).font(.kern(.subheadline, .semibold)).monospacedDigit()
                    .foregroundStyle(KernAgeTone.text(total))
            }
            if d == HealthspanDomain.allCases.first {
                Text("▼ 6-month average · ↑↓ last 30 days").font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 2)
            }
            ForEach(Array(components.enumerated()), id: \.element) { i, c in
                if i > 0 { StatementRule() }
                let contribution = week.result.contributions.first { $0.component == c }
                let recentContribution = recent?.contributions.first { $0.component == c }
                let trend: HealthspanEngine.Trend? = {
                    guard let w = contribution, let wv = w.value, let r = recentContribution, let rv = r.value else { return nil }
                    return HealthspanEngine.trend(windowValue: wv, recentValue: rv, windowYears: w.years, recentYears: r.years)
                }()
                KernAgeMeasureRow(component: c, value: week.inputs.value(c),
                                  years: contribution?.value == nil ? nil : contribution?.years,
                                  scale: HealthspanEngine.barScale(c, age: week.inputs.age, sex: week.inputs.sex),
                                  trend: trend,
                                  note: HealthspanSection.note(c, week: week, today: today),
                                  thin: HealthspanSection.isThin(c, week: week, today: today))
            }
        }
    }

    // MARK: Over time

    private func trend(_ snapshot: HealthspanSnapshot, shown: Int) -> some View {
        let week = snapshot.weeks[shown]
        let weeks = Array(snapshot.weeks.prefix(shown + 1))
        let points: [KernAgePoint] = weeks.compactMap { w in kernAgeDayDate(w.day).map { KernAgePoint(date: $0, value: w.result.healthspanAge) } }
        let actual = week.result.chronologicalAge
        let values = weeks.map(\.result.healthspanAge) + [actual]
        let lo = (values.min() ?? 0).rounded(.down) - 1, hi = (values.max() ?? 0).rounded(.up) + 1
        let change = week.result.healthspanAge - weeks[0].result.healthspanAge
        return StatementCard {
            StatementCardTitle(title: "Over time")
            Text(HealthspanSection.sinceLine(change, since: kernAgeDayDate(weeks[0].day)))
                .font(.kern(.subheadline)).foregroundStyle(Statement.body)
            Chart {
                RuleMark(y: .value("Actual age", actual))
                    .foregroundStyle(Statement.dim)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                ForEach(points) { p in
                    LineMark(x: .value("Week", p.date), y: .value("AgeLess age", p.value))
                        .foregroundStyle(KernAgeTone.young)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.monotone)
                    PointMark(x: .value("Week", p.date), y: .value("AgeLess age", p.value))
                        .foregroundStyle(KernAgeTone.young)
                        .symbolSize(p.date == points.last?.date ? 46 : 14)
                }
            }
            .chartYScale(domain: lo...hi)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated)).foregroundStyle(Statement.dim)
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine().foregroundStyle(Statement.rule)
                    AxisValueLabel {
                        if let v = value.as(Double.self) { Text(HealthspanSection.years(v)).foregroundStyle(Statement.dim) }
                    }
                }
            }
            .frame(height: 150)
            .padding(.top, 10)
            .accessibilityLabel(Text("AgeLess age by week; dashed line is your actual age"))
            Text("Dashed line: your actual age").font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 6)
        }
    }
}

/// Ten years either side of the actual age: the actual age marked in the middle, the AgeLess age as a dot with
/// the stretch between them filled, and where the last 30 days lead in six months as a ring.
private struct KernAgeLine: View {
    let actual: Double
    let age: Double
    let projected: Double?

    private func x(_ value: Double, _ width: CGFloat) -> CGFloat {
        CGFloat(HealthspanAgeGauge.fraction(value, actualAge: actual)) * width
    }

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let tone = age <= actual ? KernAgeTone.young : KernAgeTone.old
            let ax = x(age, w), mid = w / 2
            ZStack(alignment: .topLeading) {
                Capsule().fill(Statement.raised).frame(height: 6).offset(y: 14)
                Capsule().fill(tone).frame(width: max(6, abs(ax - mid)), height: 6).offset(x: min(ax, mid), y: 14)
                Rectangle().fill(Statement.text).frame(width: 2, height: 18).offset(x: mid - 1, y: 8)
                if let projected {
                    Circle().strokeBorder(tone.opacity(0.8), lineWidth: 2).frame(width: 12, height: 12)
                        .offset(x: x(projected, w) - 6, y: 11)
                }
                Circle().fill(tone).frame(width: 14, height: 14)
                    .overlay(Circle().strokeBorder(Statement.surface, lineWidth: 2.5).padding(-2.5))
                    .offset(x: ax - 7, y: 10)
                HStack {
                    Text("−10 yrs")
                    Spacer()
                    Text("Your age")
                    Spacer()
                    Text("+10 yrs")
                }
                .font(.kern(.caption2)).foregroundStyle(Statement.dim)
                .offset(y: 32)
                .frame(width: w)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if projected != nil {
                HStack(spacing: 4) {
                    Circle().strokeBorder(Statement.dim, lineWidth: 1.5).frame(width: 8, height: 8)
                    Text("in 6 months")
                }
                .font(.kern(.caption2)).foregroundStyle(Statement.dim)
                .offset(y: 14)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("AgeLess age \(HealthspanSection.years(age)), actual age \(HealthspanSection.years(actual))"))
    }
}

/// Aging speed on a scale from −1.0× to 3.0×, the calendar's 1.0× in the middle: the slow side in the young
/// colour, the fast side in the old one, a mark at the pace.
private struct KernPaceScale: View {
    let pace: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Slow", systemImage: "leaf.fill").foregroundStyle(KernAgeTone.young)
                Spacer()
                Label("Fast", systemImage: "flame.fill").foregroundStyle(KernAgeTone.old)
            }
            .font(.kern(.caption, .medium))
            Canvas { context, size in
                for i in 0...40 {
                    let tx = Double(i) / 40 * size.width
                    let major = i % 10 == 0
                    let h: CGFloat = major ? 18 : 11
                    let tick = i < 20 ? KernAgeTone.young : i == 20 ? Statement.dim : KernAgeTone.old
                    context.fill(Path(roundedRect: CGRect(x: min(max(tx - 0.75, 0), size.width - 1.5), y: size.height - h,
                                                          width: 1.5, height: h), cornerRadius: 0.75),
                                 with: .color(tick.opacity(major ? 0.9 : 0.5)))
                }
                let x = (min(3, max(-1, pace)) + 1) / 4 * size.width
                context.fill(Path(roundedRect: CGRect(x: min(max(x - 1.5, 0), size.width - 3), y: 0, width: 3, height: size.height),
                                  cornerRadius: 1.5), with: .color(Statement.text))
            }
            .frame(height: 26)
            HStack {
                Text(verbatim: HealthspanPaceSlider.paceText(-1))
                Spacer()
                Text(verbatim: HealthspanPaceSlider.paceText(1))
                Spacer()
                Text(verbatim: HealthspanPaceSlider.paceText(3))
            }
            .font(.kern(.caption2)).monospacedDigit().foregroundStyle(Statement.dim)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Aging speed \(HealthspanPaceSlider.paceText(pace)), \(HealthspanSection.paceState(pace))"))
    }
}

/// One measure on its curve: coloured ticks for the years each value would add or remove, ▼ at the six-month
/// average, the years with an arrow for where the last 30 days are heading, and what it stands on.
private struct KernAgeMeasureRow: View {
    let component: HealthspanEngine.Component
    let value: Double?
    let years: Double?
    let scale: HealthspanEngine.BarScale
    var trend: HealthspanEngine.Trend?
    var note: String?
    var thin = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(HealthspanSection.componentName(component)).font(.kern(.subheadline))
                Spacer(minLength: 8)
                if let trend {
                    Image(systemName: trend.rising ? "arrow.up" : "arrow.down").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(trend.better ? KernAgeTone.young : KernAgeTone.old)
                }
                Text(years.map { HealthspanSection.signedYears($0) } ?? "—").font(.kern(.subheadline, .semibold)).monospacedDigit()
                    .foregroundStyle(KernAgeTone.text(years))
            }
            bar
            if note != nil || thin {
                (Text(note ?? "").foregroundColor(Statement.dim)
                 + Text(thin ? (note == nil ? "" : " · ") + String(localized: "thin data") : "").foregroundColor(KernAgeTone.old))
                    .font(.kern(.caption))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(summary))
    }

    private var summary: String {
        let name = HealthspanSection.componentName(component)
        guard let value, let years else { return [name, String(localized: "No data yet"), note].compactMap { $0 }.joined(separator: ", ") }
        return [name, HealthspanSection.value(component, value), HealthspanSection.signedYears(years), note,
                thin ? String(localized: "thin data") : nil].compactMap { $0 }.joined(separator: ", ")
    }

    private var bar: some View {
        VStack(spacing: 3) {
            GeometryReader { g in
                let w = g.size.width
                Canvas { context, size in
                    let n = max(scale.ticks.count, 1)
                    let step = size.width / CGFloat(n)
                    let maxPos = max(0.3, scale.ticks.map(\.years).max() ?? 0)
                    let maxNeg = max(0.3, -(scale.ticks.map(\.years).min() ?? 0))
                    for (i, t) in scale.ticks.enumerated() {
                        context.fill(Path(roundedRect: CGRect(x: CGFloat(i) * step + 1, y: 22, width: max(1, step - 2), height: 8),
                                          cornerRadius: 1.5),
                                     with: .color(KernAgeTone.tick(t.years, max: t.years > 0 ? maxPos : maxNeg)))
                    }
                    if let value {
                        let x = scale.position(value) * size.width
                        var down = Path()
                        down.move(to: CGPoint(x: x - 5, y: 12)); down.addLine(to: CGPoint(x: x + 5, y: 12))
                        down.addLine(to: CGPoint(x: x, y: 19)); down.closeSubpath()
                        context.fill(down, with: .color(Statement.text))
                    }
                }
                if let value {
                    Text(HealthspanSection.value(component, value)).font(.kern(.caption, .semibold)).monospacedDigit()
                        .fixedSize()
                        .position(x: min(max(scale.position(value) * w, 36), w - 36), y: 4)
                }
            }
            .frame(height: 32)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            HStack {
                Text(HealthspanSection.value(component, scale.range.lowerBound))
                Spacer()
                Text(HealthspanSection.value(component, scale.range.upperBound))
            }
            .font(.kern(.caption2)).monospacedDigit().foregroundStyle(Statement.faint)
        }
    }
}

/// The steps that would lower the age most: all of them together at the top, then each ranked with a bar as long
/// as its gain against the biggest, the step from today's value, and setting it as a goal (or the goal running).
private struct KernAgeLessLevers: View {
    let week: HealthspanWeek
    @ObservedObject private var goals = CoachGoalStore.shared

    private var combinedYears: Double? {
        var after = week.inputs
        for l in week.levers { after.set(l.component, l.newValue) }
        return HealthspanEngine.compute(after).map { $0.deltaYears - week.result.deltaYears }
    }

    var body: some View {
        let biggest = week.levers.map { -$0.years }.max() ?? 1
        StatementCard {
            StatementCardTitle(title: "Biggest levers", note: combinedYears.map { HealthspanSection.signedYears($0) })
            ForEach(Array(week.levers.enumerated()), id: \.element.component) { rank, lever in
                if rank > 0 { StatementRule() }
                row(rank + 1, lever, share: -lever.years / max(biggest, 0.01))
            }
        }
    }

    private func row(_ rank: Int, _ lever: HealthspanEngine.Lever, share: Double) -> some View {
        let c = lever.component
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 12) {
                Text(verbatim: "\(rank)").font(.kern(.subheadline, .semibold)).monospacedDigit().foregroundStyle(KernAgeTone.young)
                    .frame(width: 28, height: 28).background(KernAgeTone.young.opacity(0.16), in: Circle())
                VStack(alignment: .leading, spacing: 5) {
                    Text(HealthspanSection.componentName(c)).font(.kern(.subheadline))
                    KernBar(fraction: max(0.04, min(1, share)), color: KernAgeTone.young, height: 5)
                    Text(verbatim: "\(HealthspanSection.value(c, lever.currentValue)) → \(HealthspanSection.value(c, lever.newValue))")
                        .font(.kern(.caption)).monospacedDigit().foregroundStyle(Statement.dim)
                }
                Text(HealthspanSection.signedYears(lever.years)).font(.kern(.subheadline, .semibold)).monospacedDigit()
                    .foregroundStyle(KernAgeTone.text(lever.years))
                    .frame(minWidth: 64, alignment: .trailing)
            }
            .accessibilityElement(children: .combine)
            goalLink(lever).padding(.leading, 40)
        }
        .padding(.vertical, 10)
    }

    @ViewBuilder private func goalLink(_ lever: HealthspanEngine.Lever) -> some View {
        if let running = AgeLessGoalLink.runningGoal(for: lever.component, in: goals.goals) {
            KernPageLink("ageless-goal-\(running.id)") { KernLongTermGoalPage(goalId: running.id) } label: {
                HStack(spacing: 4) {
                    Text("Goal running")
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                }
                .font(.kern(.caption, .semibold)).foregroundStyle(Statement.dim)
                .frame(minHeight: 32).contentShape(Rectangle())
            }
            .buttonStyle(.kernPlain)
        } else if let prefill = AgeLessGoalLink.prefill(for: lever) {
            KernPageLink("ageless-set-goal-\(lever.component)") { KernLongTermGoalSetupView(prefill: prefill) } label: {
                Label("Set as goal", systemImage: "target")
                    .font(.kern(.caption, .semibold)).foregroundStyle(Statement.accent)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Statement.accent.opacity(0.14), in: Capsule())
                    .contentShape(Rectangle())
            }
            .buttonStyle(.kernPlain)
        }
    }
}

/// What AgeLess is, the studies behind each measure (linked), and how it's calculated.
struct KernAgeLessAboutSheet: View {
    private static let studies: [(component: HealthspanEngine.Component, citation: String, doi: String)] = [
        (.sleepConsistency, "Windred et al., Sleep 2024", "10.1093/sleep/zsad253"),
        (.sleepDuration, "Saint-Maurice et al., Sleep 2024", "10.1093/sleep/zsad312"),
        (.dailySteps, "Paluch et al., Lancet Public Health 2022", "10.1016/S2468-2667(21)00302-9"),
        (.zone13, "Lee et al., Circulation 2022", "10.1161/CIRCULATIONAHA.121.058162"),
        (.zone45, "Ahmadi et al., Eur Heart J 2022", "10.1093/eurheartj/ehac572"),
        (.strength, "Momma et al., Br J Sports Med 2022", "10.1136/bjsports-2021-105061"),
        (.vo2max, "Kodama et al., JAMA 2009", "10.1001/jama.2009.681"),
        (.restingHR, "Zhang et al., CMAJ 2016", "10.1503/cmaj.150535"),
        (.leanMass, "Jayedi et al., Int J Obes 2022", "10.1038/s41366-022-01165-5"),
    ]
    private static let method = URL(string: "https://doi.org/10.1186/s12911-016-0342-z")!

    var body: some View {
        KernAgeSheet(title: "AgeLess", subtitle: "How young does your everyday life keep you?") {
            StatementCard {
                KernAgeParagraph(nil, "AgeLess shows how old your body seems, measured by sleep, movement and fitness. Sleep well, move a lot, stay fit, and the number gets younger.")
                StatementRule()
                KernAgeParagraph("Getting younger is possible", "Small steps count. AgeLess shows you which one helps you most.")
                StatementRule()
                KernAgeParagraph("Your pace", "Aging speed shows where your last month is taking you.")
            }
            StatementSectionLabel(text: "Built on science")
            StatementCard {
                Text("Each of the nine measures is linked to a long, healthy life in large studies with tens of thousands of people. Tap a study to read it.")
                    .font(.kern(.subheadline)).foregroundStyle(Statement.body).fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 6)
                ForEach(Self.studies, id: \.doi) { study in
                    StatementRule()
                    KernAgeStudyLink(title: HealthspanSection.componentName(study.component), citation: study.citation,
                                     url: URL(string: "https://doi.org/" + study.doi)!)
                }
                StatementRule()
                KernAgeStudyLink(title: String(localized: "Method: effective age"),
                                 citation: "Spiegelhalter, BMC Med Inform Decis Mak 2016", url: Self.method)
            }
            StatementSectionLabel(text: "How it's calculated")
            StatementCard {
                KernAgeParagraph(nil, "Nine measures of sleep, activity and fitness over the last six months, each compared with a recommendation for good long-term health. Large studies link every measure to all-cause mortality; the difference in risk is turned into years. Meeting every recommendation reads exactly at your age.")
                KernAgeParagraph(nil, "Moderate activity counts minutes in workouts at 40 to 80 % of your heart-rate reserve, vigorous activity above 80 %. The reserve runs from your average sleeping heart rate to your maximum heart rate.")
                KernAgeParagraph(nil, "Aging speed assumes your last 30 days continue for six months: 1.0× ages with the calendar, below 1.0× slower, below 0 you get younger.")
                KernAgeParagraph(nil, "Computed on your device from the studies above. It is an estimate to motivate healthy habits, not a medical or biological age and not a prediction of lifespan.")
            }
            KernSettingsNote(text: "Beta. Not a medical value.")
        }
    }
}

// MARK: - Daily rhythm

/// Daily rhythm: the rhythm age against the calendar age, the day hour by hour against the study's typical day,
/// three plain comparisons, the one step that helps most, and the history. Until there is a reading, why not.
struct KernRhythmAgeDetailView: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    @State private var snapshot: RhythmAgeSnapshot?
    @State private var history: [(day: String, advance: Double)] = []
    @State private var showsAbout = false

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Daily rhythm", subtitle: "Weekly · Beta") {
                Button { showsAbout = true } label: {
                    Image(systemName: "info.circle").font(.system(size: 17, weight: .semibold)).foregroundStyle(Statement.dim)
                        .frame(width: 36, height: 36).background(Color.white.opacity(0.07), in: Circle())
                }
                .buttonStyle(.kernPlain)
                .accessibilityLabel("About the rhythm age")
            }
            switch snapshot {
            case nil:
                KernAgeNote(symbol: "sun.and.horizon", title: nil, text: "Reading your daily rhythm…")
            case .empty?:
                KernAgeNote(symbol: "sun.and.horizon", title: nil,
                            text: "Your daily rhythm appears after three days of wearing a Gen 5 strap day and night.")
            case .collecting(let hours)?:
                StatementCard {
                    Text("\(Int(hours.rounded(.down))) of 72 hours collected").font(.kern(.headline))
                    KernBar(fraction: min(hours, 72) / 72, color: Statement.good).padding(.vertical, 10)
                    Text("Wear your strap day and night, and charge it at different times so no part of the day stays empty.")
                        .font(.kern(.subheadline)).foregroundStyle(Statement.body).fixedSize(horizontal: false, vertical: true)
                }
            case .reading(let r)?:
                reading(r)
            }
            KernMoreList {
                Button { showsAbout = true } label: {
                    KernMoreRow(icon: "info.circle", color: Statement.accent, title: "About the rhythm age",
                                detail: "Beta, not a medical value")
                }
            }
            .buttonStyle(.kernPlain)
        }
        .kernPage("Daily rhythm")
        .sheet(isPresented: $showsAbout) { KernRhythmAgeAboutSheet() }
        .task(id: repo.refreshSeq) { (snapshot, history) = await RhythmAgeSnapshot.load(repo: repo) }
    }

    @ViewBuilder private func reading(_ r: RhythmAgeSnapshot.Reading) -> some View {
        let actual = Double(max(profile.age, 1))
        StatementCard(lifted: true) {
            VStack(spacing: 4) {
                Text("Rhythm age · last 7 days").font(.kern(.footnote, .semibold))
                    .foregroundStyle(r.advance <= 0 ? KernAgeTone.young : KernAgeTone.old)
                Text(HealthspanSection.years(actual + r.advance)).font(.kern(size: 52, .medium)).tracking(-0.6).monospacedDigit()
                Text(abs(r.advance) < 0.05 ? String(localized: "Your calendar age, \(Int(actual))")
                     : r.advance < 0 ? String(localized: "\(HealthspanSection.years(-r.advance)) years younger than your \(Int(actual))")
                     : String(localized: "\(HealthspanSection.years(r.advance)) years older than your \(Int(actual))"))
                    .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            KernAgeLine(actual: actual, age: actual + r.advance, projected: nil)
                .frame(height: 54).padding(.top, 14)
        }
        KernRhythmDayCard(hourly: r.hourly)
        StatementCard {
            KernRhythmSteps(title: "Movement over the day", steps: ["Less", "Like most people", "More"],
                            selected: RhythmStepRow.index(RhythmAge.movementLevel(mesorMg: r.mesor)))
            StatementRule()
            KernRhythmSteps(title: "Day vs night", steps: ["Hardly any difference", "Like most people", "Clear difference"],
                            selected: RhythmStepRow.index(RhythmAge.contrastLevel(amplitudeMg: r.amplitude)))
            if let start = RhythmAge.busiestWindowStart(r.hourly) {
                StatementRule()
                StatementRow(label: "Most active", value: RhythmAgeText.window(start))
            }
        }
        StatementCard {
            Label("What helps most", systemImage: "figure.walk").font(.kern(.headline)).foregroundStyle(KernAgeTone.young)
            Text(RhythmAgeText.lever(r)).font(.kern(.subheadline)).foregroundStyle(Statement.body)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
        }
        .accessibilityElement(children: .combine)
        if history.count >= 2 { trend }
    }

    private var trend: some View {
        let points: [KernAgePoint] = history.compactMap { p in kernAgeDayDate(p.day).map { KernAgePoint(date: $0, value: p.advance) } }
        let values = history.map(\.advance) + [0]
        let lo = (values.min() ?? 0).rounded(.down) - 1, hi = (values.max() ?? 0).rounded(.up) + 1
        return StatementCard {
            StatementCardTitle(title: "Over time")
            Chart {
                RuleMark(y: .value("Your age", 0))
                    .foregroundStyle(Statement.dim)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                ForEach(points) { p in
                    LineMark(x: .value("Day", p.date), y: .value("Years", p.value))
                        .foregroundStyle(KernAgeTone.young)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.monotone)
                }
                if let last = points.last {
                    PointMark(x: .value("Day", last.date), y: .value("Years", last.value))
                        .foregroundStyle(KernAgeTone.young).symbolSize(46)
                }
            }
            .chartYScale(domain: lo...hi)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated)).foregroundStyle(Statement.dim)
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine().foregroundStyle(Statement.rule)
                    AxisValueLabel {
                        if let v = value.as(Double.self) { Text(HealthspanSection.signedNumber(v)).foregroundStyle(Statement.dim) }
                    }
                }
            }
            .frame(height: 150)
            .accessibilityLabel(Text("Rhythm age by day, in years older or younger than you; dashed line is your actual age"))
            Text("Years older (above zero) or younger (below zero) than you").font(.kern(.caption)).foregroundStyle(Statement.dim)
                .padding(.top, 6)
        }
    }
}

/// The week's movement per clock hour as 24 bars against the study's typical day (dashed), and what it shows.
private struct KernRhythmDayCard: View {
    let hourly: [Double?]

    private var top: Double { max(1, (hourly.compactMap { $0 } + RhythmAge.typicalDay).max() ?? 1) }

    var body: some View {
        StatementCard {
            StatementCardTitle(title: "Your day", note: "Movement per hour, average of the week")
            Chart {
                ForEach(0..<24, id: \.self) { h in
                    if h < hourly.count, let v = hourly[h] {
                        RectangleMark(xStart: .value("Hour", Double(h) + 0.14), xEnd: .value("Hour", Double(h) + 0.86),
                                      yStart: .value("Movement", 0), yEnd: .value("Movement", v))
                            .foregroundStyle(LinearGradient(colors: KernSoft.charge.reversed(), startPoint: .bottom, endPoint: .top))
                            .clipShape(RoundedRectangle(cornerRadius: 2))
                    }
                }
                ForEach(0..<24, id: \.self) { h in
                    LineMark(x: .value("Hour", Double(h) + 0.5), y: .value("Movement", RhythmAge.typicalDay[h]),
                             series: .value("Line", "typical"))
                        .foregroundStyle(Statement.dim)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                        .interpolationMethod(.catmullRom)
                }
            }
            .chartXScale(domain: 0...24)
            .chartYScale(domain: 0...top * 1.05)
            .chartYAxis(.hidden)
            .chartXAxis {
                AxisMarks(values: [0, 6, 12, 18, 24]) { value in
                    AxisGridLine().foregroundStyle(Statement.rule)
                    AxisValueLabel {
                        if let h = value.as(Double.self) { Text(RhythmAgeText.hour(Int(h))).foregroundStyle(Statement.dim) }
                    }
                }
            }
            .frame(height: 140)
            .accessibilityLabel(Text("Movement per hour, average of the week"))
            HStack(spacing: 16) {
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(Statement.good).frame(width: 10, height: 10)
                    Text("You")
                }
                HStack(spacing: 5) {
                    Capsule().stroke(Statement.dim, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])).frame(width: 16, height: 2)
                    Text("Typical day in the study")
                }
            }
            .font(.kern(.caption)).foregroundStyle(Statement.dim)
            .padding(.top, 8)
            .accessibilityElement(children: .combine)
            if let sentence = RhythmAgeText.daySentence(hourly) {
                Text(sentence).font(.kern(.subheadline)).foregroundStyle(Statement.body)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
            }
        }
    }
}

/// A measure on three plain steps, the wearer's step lit: the old colour when it trails the study.
private struct KernRhythmSteps: View {
    let title: LocalizedStringKey
    let steps: [LocalizedStringKey]
    let selected: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.kern(.subheadline))
            HStack(spacing: 4) {
                ForEach(steps.indices, id: \.self) { i in
                    let on = i == selected
                    let tone = selected == 0 ? KernAgeTone.old : KernAgeTone.young
                    Text(steps[i]).font(.kern(.caption, on ? .semibold : nil))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(on ? tone : Statement.dim)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .padding(.horizontal, 4)
                        .background(on ? tone.opacity(0.16) : Statement.raised,
                                    in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
                }
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(steps[min(max(selected, 0), steps.count - 1)]))
    }
}

/// What the rhythm age is, how it differs from AgeLess, the study (linked), and how it's calculated.
struct KernRhythmAgeAboutSheet: View {
    private static let paper = URL(string: "https://doi.org/10.1038/s41746-024-01111-x")!
    private static let citation = "Shim, Fleisch & Barata, npj Digital Medicine 2024"

    var body: some View {
        KernAgeSheet(title: "Daily rhythm", subtitle: "How young does your daily rhythm keep you?") {
            StatementCard {
                KernAgeParagraph(nil, "Your strap feels every move you make. Over a week that shows how much you move, how clearly your days stand out from your nights and when you are most active. A large study turned exactly this rhythm into an age.")
                StatementRule()
                KernAgeParagraph("Small changes count", "Getting up for a few minutes every hour already shows in your rhythm.")
            }
            StatementSectionLabel(text: "Two views of your age")
            StatementCard {
                viewRow("hourglass", "AgeLess", "Adds up nine habits, from sleep to fitness, each measured against its own large study. Shows which habit helps you most.")
                StatementRule()
                viewRow("sun.and.horizon", "Rhythm age", "One model, built from the movement of 53,218 people and tested as a whole. Looks only at how your day moves and needs nothing but your strap.")
                StatementRule()
                KernAgeParagraph("Why the two can differ", "AgeLess counts your steps. The rhythm age also sees the hours between your walks. If you walk a lot but sit for long stretches in between, AgeLess rates you well and the rhythm age less so.")
            }
            StatementSectionLabel(text: "Built on science")
            StatementCard {
                Text("Built from a week of wrist movement of 53,218 people aged 40 to 69 in the UK Biobank, then tested on further people in the UK and the US. Tap to read the study.")
                    .font(.kern(.subheadline)).foregroundStyle(Statement.body).fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 6)
                StatementRule()
                KernAgeStudyLink(title: String(localized: "Rhythm age"), citation: Self.citation, url: Self.paper)
            }
            StatementSectionLabel(text: "How it's calculated")
            StatementCard {
                KernAgeParagraph(nil, "Kern draws a smooth 24-hour curve through every minute of the last seven days. Its average height is your movement over the day and its swing the difference between day and night. The study's model turns these, the time the curve peaks and your age into years.")
                KernAgeParagraph(nil, "Your strap measures movement its own way. Kern translates it into the study's measure with a table built from one person's week of raw strap data, so for very active people the result may come out too low.")
                KernAgeParagraph(nil, "It needs three days of wear, day and night, without the same hours missing every day. Kern calculates it once a day on your device. Below age 40 it is a rough guide.")
            }
            KernSettingsNote(text: "Beta. Not a medical value.")
        }
    }

    private func viewRow(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(KernAgeTone.young)
                .frame(width: 32, height: 32).background(KernAgeTone.young.opacity(0.16), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.kern(.subheadline, .semibold))
                Text(text).font(.kern(.subheadline)).foregroundStyle(Statement.body).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 8)
    }
}

// MARK: - Rhythm (beat-to-beat picture)

/// Rhythm: the consent gate until it is accepted, then last night's beat-to-beat picture. Loads the night as
/// `RhythmHost` does (the newest banked sleep, its R-R and gravity, five-minute still windows screened by
/// `RhythmScreener`) and shows what `RhythmView` showed, in Kern's parts.
struct KernRhythmHost: View {
    @EnvironmentObject private var repo: Repository
    var onClose: (() -> Void)? = nil

    @AppStorage(RhythmConsent.acceptedVersionKey) private var acceptedVersion = ""
    @AppStorage(RhythmConsent.enabledKey) private var enabled = false

    @State private var night: RhythmScreener.NightRhythmSummary?
    @State private var windows: [RhythmScreener.WindowResult] = []
    @State private var emptyReason: RhythmEmptyState = .gatheringData
    @State private var loaded = false
    @State private var exportURL: URL?
    @State private var checked = false

    init(onClose: (() -> Void)? = nil) { self.onClose = onClose }

    private var consentGiven: Bool { enabled && RhythmConsent.isAccepted(acceptedVersion) }

    var body: some View {
        Group {
            if consentGiven { visualization } else { gate }
        }
        .kernPage("Heart rhythm")
        .toolbar {
            if let onClose {
                ToolbarItem(placement: .cancellationAction) {
                    Button(action: onClose) { Image(systemName: "xmark") }
                        .foregroundStyle(Statement.dim)
                        .accessibilityLabel("Close Rhythm")
                }
            }
        }
        .task(id: "\(consentGiven)|\(repo.refreshSeq)") {
            guard consentGiven, !loaded else { return }
            await load()
            loaded = true
        }
        .task(id: windows.count) { exportURL = buildExportURL() }
    }

    // MARK: Consent gate

    private var gate: some View {
        StatementScreen {
            StatementHeader(title: "Before you turn on Rhythm",
                            subtitle: "An experimental picture of your beat-to-beat timing. Please read these first.")
            StatementCard {
                ForEach(Array(RhythmConsent.points.enumerated()), id: \.offset) { i, point in
                    if i > 0 { StatementRule() }
                    KernAgeParagraph(point.0, point.1)
                }
            }
            KernSettingsNote(text: "This is a wellness visualization, not a screening test. It does not tell you to see a clinician and it names no condition. This is not legal or medical advice.")
            StatementCard {
                Toggle(isOn: $checked) {
                    Text("I understand this is an experimental wellness feature, not a medical device or a diagnosis.")
                        .font(.kern(.subheadline)).fixedSize(horizontal: false, vertical: true)
                }
                .tint(Statement.good)
                .padding(.vertical, 6)
            }
            Button("Turn on Rhythm") {
                acceptedVersion = RhythmConsent.currentVersion
                enabled = true
            }
            .buttonStyle(KernButtonStyle(kind: .primary))
            .disabled(!checked)
            if let onClose {
                Button("Not now", action: onClose).buttonStyle(KernButtonStyle(kind: .secondary))
            }
        }
    }

    // MARK: Picture

    private var headlineWindow: RhythmScreener.WindowResult? {
        let readable = windows.filter { $0.label != .unreadable }
        return readable.first(where: { $0.label == .varied })
            ?? readable.first(where: { $0.label == .occasionalEctopy })
            ?? readable.first
    }

    private var allPoints: [RhythmScreener.PoincarePoint] { windows.flatMap { $0.poincare } }

    private var visualization: some View {
        StatementScreen {
            StatementHeader(title: "Heart rhythm", subtitle: "An experimental picture of your beat-to-beat timing")
            Text("Experimental").font(.kern(.caption, .semibold)).foregroundStyle(Statement.sleep)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Statement.sleep.opacity(0.16), in: Capsule())
                .padding(.horizontal, 4)
            if allPoints.isEmpty {
                emptyState
            } else {
                summaryCard
                plotCard
                StatementSectionLabel(text: "The numbers")
                StatementTileGrid {
                    StatementTile(label: "Short axis", value: fmt(headlineWindow?.sd1, "%.0f"), unit: "ms", color: Statement.sleep, note: "SD1")
                    StatementTile(label: "Long axis", value: fmt(headlineWindow?.sd2, "%.0f"), unit: "ms", color: Statement.sleep, note: "SD2")
                    StatementTile(label: "Cloud shape", value: fmt(headlineWindow?.sd1sd2, "%.2f"), color: Statement.vitals, note: "SD1:SD2 ratio")
                    StatementTile(label: "Beat-to-beat", value: percent(headlineWindow?.normRmssd), color: Statement.vitals, note: "variation index")
                    StatementTile(label: "Extra / skipped", value: percent(headlineWindow?.ectopicFraction), color: Statement.sleep, note: "of beats")
                    StatementTile(label: "Beats read", value: headlineWindow.map { "\($0.nBeats)" } ?? "—", note: "clean intervals")
                }
                if let exportURL {
                    ShareLink(item: exportURL) { Label("Share", systemImage: "square.and.arrow.up") }
                        .buttonStyle(KernButtonStyle(kind: .secondary))
                }
            }
            StatementCard {
                StatementCardTitle(title: "How this is measured")
                Text("During quiet, still, resting windows, Kern looks at the timing between your heartbeats (R-R intervals) and draws their Poincaré scatter. From the cloud it computes its short and long axes (SD1, SD2) and a few plain regularity numbers. Movement and noisy windows are skipped, not shown. These are transparent, published descriptive statistics: a picture of your timing, never a clinical measurement.")
                    .font(.kern(.subheadline)).foregroundStyle(Statement.body).fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "info.circle").font(.system(size: 13)).foregroundStyle(Statement.dim).accessibilityHidden(true)
                Text("Experimental wellness visualization: not a diagnosis, not an ECG, and not a medical device. It cannot detect any heart condition. Beat-to-beat variation has many ordinary, benign causes. If you feel unwell or are worried, contact a qualified professional; in an emergency, your local emergency service. Everything is computed on your device.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16)
        }
    }

    @ViewBuilder private var emptyState: some View {
        switch emptyReason {
        case .deviceBanksBeats:
            KernAgeNote(symbol: "waveform.path", title: String(localized: "This device can't support a rhythm reading"),
                        text: String(localized: "Rhythm needs beat-to-beat timing measured one beat at a time. Your device stores its heartbeats in batches, so the exact spacing between them isn't recoverable. Nothing is wrong with your night."))
        case .deviceNoMotion:
            KernAgeNote(symbol: "waveform.path", title: String(localized: "This device can't support a rhythm reading"),
                        text: String(localized: "Rhythm reads only during still, resting windows, and this device doesn't record the stillness signal it needs to find them. Nothing is wrong with your night."))
        case .none, .gatheringData:
            KernAgeNote(symbol: "waveform.path", title: String(localized: "No clear reading yet"),
                        text: String(localized: "Rhythm only looks during quiet, still, resting windows, so it needs a calm night's worth of steady beats. Once there's a clean window, the scatter and its description show here."))
        }
    }

    private var summaryCard: some View {
        let label = night?.overall ?? headlineWindow?.label ?? .unreadable
        return StatementCard(lifted: true) {
            StatementCardTitle(title: "Last night", note: confidenceText)
            HStack(spacing: 6) {
                Image(systemName: Self.statusIcon(label))
                Text(chipLabel(label))
            }
            .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.sleep)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Statement.sleep.opacity(0.16), in: Capsule())
            Text(headlineDetail).font(.kern(.subheadline)).foregroundStyle(Statement.body)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
            if let hw = headlineWindow {
                VStack(spacing: 10) {
                    fractionRow("Beat-to-beat variation", hw.normRmssd, Statement.vitals)
                    fractionRow("Extra or skipped beats", hw.ectopicFraction, Statement.sleep)
                }
                .padding(.top, 12)
                .accessibilityHidden(true)
            }
        }
    }

    private func fractionRow(_ label: String, _ frac: Double?, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label).font(.kern(.caption)).foregroundStyle(Statement.dim)
                Spacer()
                Text(percent(frac)).font(.kern(.caption, .semibold)).monospacedDigit()
            }
            KernBar(fraction: max(0, min(1, frac ?? 0)), color: tint)
        }
    }

    private var plotCard: some View {
        StatementCard {
            StatementCardTitle(title: "Beat-to-beat scatter")
            KernPoincarePlot(points: allPoints)
                .frame(height: 220)
                .background(Statement.raised.opacity(0.5), in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
            Text("Each dot pairs one heartbeat interval with the next. A tight line along the diagonal means a steady beat; a rounder, more spread-out cloud means the timing varied more.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
        }
    }

    private func chipLabel(_ label: RhythmRegularity) -> String {
        switch label {
        case .steady: return String(localized: "Steady")
        case .occasionalEctopy: return String(localized: "Some variation")
        case .varied: return String(localized: "More varied")
        case .unreadable: return String(localized: "No clear reading")
        }
    }

    private static func statusIcon(_ label: RhythmRegularity) -> String {
        switch label {
        case .steady: return "checkmark.circle.fill"
        case .occasionalEctopy, .varied: return "waveform.path.ecg"
        case .unreadable: return "questionmark.circle"
        }
    }

    private var headlineDetail: String {
        switch night?.overall ?? headlineWindow?.label ?? .unreadable {
        case .steady:
            return String(localized: "Across the quiet windows we could read, your beat-to-beat timing held a tight, even shape.")
        case .occasionalEctopy:
            return String(localized: "Mostly steady, with a few isolated extra or skipped beats. Very common and usually nothing.")
        case .varied:
            return String(localized: "The scatter looked rounder and more spread out than a tight, steady beat. This has many ordinary causes and is not a diagnosis.")
        case .unreadable:
            return String(localized: "There wasn't a calm, still window clean enough to describe. Try again after a settled night.")
        }
    }

    private var confidenceText: String {
        let readable = night?.readableWindows ?? windows.filter { $0.label != .unreadable }.count
        switch headlineWindow?.confidence ?? .calibrating {
        case .solid: return String(localized: "Solid")
        case .building: return readable <= 1 ? String(localized: "Building (1 window)") : String(localized: "Building")
        case .calibrating: return String(localized: "Calibrating")
        }
    }

    private func fmt(_ value: Double?, _ format: String) -> String {
        guard let value else { return "—" }
        return String(format: format, value)
    }

    private func percent(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.0f%%", value * 100)
    }

    /// The night's descriptive data as a CSV for the share sheet (`RhythmExport`: data only, never a verdict).
    private func buildExportURL() -> URL? {
        guard let night, !windows.isEmpty else { return nil }
        let csv = RhythmExport.csv(summary: night, windows: windows)
        let url = NoopScratch.file("rhythm.csv")
        return (try? csv.write(to: url, atomically: true, encoding: .utf8)) != nil ? url : nil
    }

    // MARK: Load (as `RhythmHost.load`)

    private func load() async {
        guard let lastSleep = (await repo.allSleepSessions(days: 14)).last else { return }
        let lo = lastSleep.effectiveStartTs
        let hi = lastSleep.endTs
        guard hi > lo else { return }
        let rrRows = await repo.rrIntervals(from: lo, to: hi, limit: 200_000)
        guard !rrRows.isEmpty else { return }
        let grav = await repo.gravitySamplesUnion(from: lo, to: hi, limit: 200_000)

        let windowSec = 5 * 60
        var results: [RhythmScreener.WindowResult] = []
        var t = lo
        while t < hi {
            let wEnd = min(t + windowSec, hi)
            let wRR = rrRows.filter { $0.ts >= t && $0.ts < wEnd }
            if wRR.count >= RhythmScreener.windowMinBeats {
                let wGrav = grav.filter { $0.ts >= t && $0.ts < wEnd }
                let input = RhythmScreener.WindowInput(rr: wRR, motionStill: Self.isStill(wGrav))
                results.append(RhythmScreener.screenWindow(input))
            }
            t = wEnd
        }
        windows = results
        night = RhythmScreener.summarizeNight(results)
        emptyReason = RhythmScreener.classifyEmptyState(
            windows: results,
            hadMotionSignal: !grav.isEmpty,
            beatsAreBanked: RhythmScreener.nightBeatsAreBanked(
                rrMs: rrRows.map { Double($0.rrMs) }, tsSec: rrRows.map { $0.ts }))
    }

    private static func isStill(_ grav: [GravitySample]) -> Bool {
        guard grav.count >= 4 else { return false }
        let mags = grav.map { ($0.x * $0.x + $0.y * $0.y + $0.z * $0.z).squareRoot() }
        let mean = mags.reduce(0, +) / Double(mags.count)
        guard mean > 0 else { return false }
        let variance = mags.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(mags.count)
        return (variance.squareRoot() / mean) < 0.03
    }
}

/// The Poincaré scatter: each interval against the next, 300 to 1500 ms on both axes, the diagonal for reference.
private struct KernPoincarePlot: View {
    let points: [RhythmScreener.PoincarePoint]
    private let lo: Double = 300
    private let hi: Double = 1500

    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height)
            let inset: CGFloat = 10
            let plot = s - inset * 2
            let originX = (size.width - s) / 2
            func map(_ v: Double) -> CGFloat {
                let clamped = Swift.min(Swift.max(v, lo), hi)
                return inset + CGFloat((clamped - lo) / (hi - lo)) * plot
            }
            var diag = Path()
            diag.move(to: CGPoint(x: originX + inset, y: s - inset))
            diag.addLine(to: CGPoint(x: originX + s - inset, y: inset))
            ctx.stroke(diag, with: .color(Statement.rule), lineWidth: 1)
            let r: CGFloat = 1.6
            for p in points {
                let x = originX + map(p.x)
                let y = s - map(p.y)
                ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                         with: .color(Statement.sleep.opacity(0.6)))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - LOCAL PATCH 267: AgeLess and the daily rhythm in Health › Body

/// LOCAL PATCH 267: each age as a card of its own in Body, with its figure; a tap opens the full page. Read once
/// per data refresh.
struct KernBodyAgeCards: View {
    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    let ageless: Bool
    let rhythm: Bool

    @State private var week: HealthspanWeek?
    @State private var reading: RhythmAgeSnapshot.Reading?
    @State private var loaded = false

    @MainActor private static var cache: (seq: Int, week: HealthspanWeek?, reading: RhythmAgeSnapshot.Reading?)?

    var body: some View {
        Group {
            if ageless {
                NavigationLink(value: MoreDestination.ageless) {
                    card(title: "AgeLess age", symbol: "hourglass",
                         age: week.map { $0.result.healthspanAge }, actual: week.map { $0.result.chronologicalAge },
                         note: week?.pace.map { "Aging speed: \(HealthspanPaceSlider.paceText($0))" },
                         empty: HealthspanEngine.Sex(profileValue: profile.sex) == nil
                            ? "Set your sex in your profile to see it" : "Appears after 30 nights of sleep data")
                }
            }
            if rhythm {
                NavigationLink(value: MoreDestination.rhythmAge) {
                    let actual = Double(max(profile.age, 1))
                    card(title: "Rhythm age · last 7 days", symbol: "waveform.path",
                         age: reading.map { actual + $0.advance }, actual: reading.map { _ in actual },
                         note: reading.flatMap { RhythmAge.busiestWindowStart($0.hourly) }.map { "Most active \(RhythmAgeText.window($0))" },
                         empty: "Appears after three days of wearing the strap day and night")
                }
            }
        }
        .buttonStyle(.kernPlain)
        .task(id: repo.refreshSeq) { await load() }
    }

    private func card(title: String, symbol: String, age: Double?, actual: Double?, note: String?, empty: String) -> some View {
        StatementCard {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Label(title, systemImage: symbol).font(.kern(.footnote, .semibold))
                        .foregroundStyle(age.flatMap { a in actual.map { a - $0 <= 0 ? KernAgeTone.young : KernAgeTone.old } } ?? Statement.dim)
                    if let age, let actual {
                        let gap = age - actual
                        Text(HealthspanSection.years(age)).font(.kern(size: 34, .medium)).tracking(-0.4).monospacedDigit()
                        Text(abs(gap) < 0.05 ? String(localized: "Your actual age")
                             : gap < 0 ? String(localized: "\(HealthspanSection.years(-gap)) years younger than your \(HealthspanSection.years(actual))")
                             : String(localized: "\(HealthspanSection.years(gap)) years older than your \(HealthspanSection.years(actual))"))
                            .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        if let note { Text(note).font(.kern(.caption)).foregroundStyle(Statement.dim) }
                    } else {
                        Text(loaded ? empty : "Reading…").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Statement.faint)
            }
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        if let cache = Self.cache, cache.seq == repo.refreshSeq {
            week = cache.week; reading = cache.reading; loaded = true; return
        }
        var newWeek: HealthspanWeek?
        if ageless, let sex = HealthspanEngine.Sex(profileValue: profile.sex) {
            newWeek = await HealthspanSnapshot.load(repo: repo, age: profile.age, sex: sex)?.weeks.last
        }
        var newReading: RhythmAgeSnapshot.Reading?
        if rhythm, case .reading(let r) = await RhythmAgeSnapshot.load(repo: repo).0 { newReading = r }
        guard !Task.isCancelled else { return }
        week = newWeek; reading = newReading; loaded = true
        Self.cache = (repo.refreshSeq, newWeek, newReading)
    }
}
