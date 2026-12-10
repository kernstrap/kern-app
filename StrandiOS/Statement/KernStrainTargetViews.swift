import SwiftUI
import StrandAnalytics
import StrandDesign
import WhoopStore

// LOCAL PATCH (Kern 1.1.3, not upstream): the Strain target from the wearer's own weeks, and ways to reach
// it. The maths is `KernStrainTarget`; every screen reads the day's target through
// `ForgeToday.effortTargetStored`, so the chosen mode is the one every screen shows.

/// A number of Strain points on the wearer's scale (0–100, or 0–21 with one decimal).
func kernStrainPoints(_ stored: Double, scale: EffortScale) -> String {
    let v = UnitFormatter.effortValue(stored, scale: scale)
    return scale == .whoop ? String(format: "%.1f", v) : String(Int(v.rounded()))
}

/// The wearer's recent workouts as the suggestions read them, once per data change.
@MainActor
enum KernStrainActivities {
    private static var cache: (seq: Int, activities: [KernStrainTarget.Activity])?

    static func cached(seq: Int) -> [KernStrainTarget.Activity]? { cache?.seq == seq ? cache?.activities : nil }

    static func load(repo: Repository) async -> [KernStrainTarget.Activity] {
        if let hit = cached(seq: repo.refreshSeq) { return hit }
        let seq = repo.refreshSeq
        let rows = await repo.workoutRows(days: KernStrainTarget.windowDays)
        let out = rows.compactMap { row -> KernStrainTarget.Activity? in
            guard let effort = row.strain, effort > 0 else { return nil }
            let minutes = (row.durationS ?? Double(row.endTs - row.startTs)) / 60
            guard minutes > 0 else { return nil }
            return KernStrainTarget.Activity(sport: row.sport, start: Date(timeIntervalSince1970: TimeInterval(row.startTs)),
                                             minutes: minutes, effort: effort, steps: row.steps)
        }
        cache = (seq, out)
        return out
    }
}

/// "Ways to get there" on Today's training card.
struct KernStrainWays: View {
    let ways: [KernStrainTarget.Way]
    let scale: EffortScale
    var why: (() -> Void)?

    private func icon(_ sport: String) -> String {
        let s = sport.lowercased()
        if s.contains("walk") || s.contains("hik") { return "figure.walk" }
        if s.contains("run") { return "figure.run" }
        if s.contains("cycl") || s.contains("bik") || s.contains("ride") { return "figure.outdoor.cycle" }
        if s.contains("swim") { return "figure.pool.swim" }
        if s.contains("strength") || s.contains("weight") { return "dumbbell.fill" }
        return "figure.mixed.cardio"
    }

    private func when(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "today's" }
        if cal.isDateInYesterday(date) { return "yesterday's" }
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: date), to: cal.startOfDay(for: Date())).day ?? 0
        if days < 7 { return date.formatted(.dateTime.weekday(.wide)) + "'s" }
        return date.formatted(.dateTime.day().month(.abbreviated)) + "'s"
    }

    private func title(_ way: KernStrainTarget.Way) -> String {
        "Like \(when(way.like.start)) \(way.like.sport.lowercased())"
    }

    private func detail(_ way: KernStrainTarget.Way) -> String {
        let length = Int(way.like.minutes.rounded())
        if let steps = way.steps {
            return "≈ \(steps.formatted(.number)) steps, about \(way.minutes) min"
        }
        return way.minutes <= length ? "\(way.minutes) of its \(length) min" : "\(way.minutes) min at the same pace"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Ways to get there").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                .padding(.bottom, 4)
            ForEach(Array(ways.enumerated()), id: \.offset) { index, way in
                if index > 0 { StatementRule() }
                HStack(spacing: 10) {
                    Image(systemName: icon(way.like.sport)).font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Statement.text)
                        .frame(width: 28, height: 28)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Statement.raised))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title(way)).font(.kern(.subheadline, .semibold)).lineLimit(1)
                        Text(detail(way)).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    Text("+\(kernStrainPoints(way.adds, scale: scale))").font(.kern(.footnote, .semibold))
                        .monospacedDigit().foregroundStyle(Statement.energy)
                }
                .padding(.vertical, 7)
                .accessibilityElement(children: .combine)
            }
            HStack {
                Text("Rough figures from your own workouts.").font(.kern(.caption2)).foregroundStyle(Statement.dim)
                Spacer(minLength: 6)
                if let why {
                    Button("Why this target", action: why).font(.kern(.caption2, .semibold))
                        .foregroundStyle(Statement.dim).buttonStyle(.kernPlain)
                }
            }
            .padding(.top, 2)
        }
    }
}

/// A small "Personal" tag.
struct KernPersonalTag: View {
    var text = "Personal"
    var body: some View {
        Text(text.uppercased()).font(.system(size: 9, weight: .bold)).tracking(0.3)
            .foregroundStyle(Statement.energy)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(Statement.energy.opacity(0.16)))
    }
}

/// Settings › Strain target.
struct KernStrainTargetSettingsView: View {
    @EnvironmentObject private var repo: Repository
    @AppStorage(ForgeToday.strainTargetModeKey) private var modeRaw = KernStrainTarget.Mode.formula.rawValue
    @AppStorage(ForgeToday.strainWaysKey) private var waysOn = true
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    @Environment(\.kernPush) private var push

    private var scale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }
    private var mode: KernStrainTarget.Mode { KernStrainTarget.Mode(rawValue: modeRaw) ?? .formula }
    private var charge: Double? { repo.today?.recovery }
    private var personal: KernStrainTarget.Personal? {
        KernStrainTarget.personal(charge: charge, history: ForgeToday.strainHistory)
    }

    private func band(_ r: ClosedRange<Double>) -> String {
        let t = ForgeToday.targetText(r, scale: scale)
        return "\(t.low) – \(t.high)"
    }

    private func option(_ m: KernStrainTarget.Mode, _ title: String, _ detail: String, tag: Bool = false) -> some View {
        Button { modeRaw = m.rawValue } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: mode == m ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 17)).foregroundStyle(mode == m ? Statement.accent : Statement.dim)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title).font(.kern(.body, .semibold))
                        if tag { KernPersonalTag(text: "Experimental") }
                    }
                    Text(detail).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.kernPlain)
        .accessibilityAddTraits(mode == m ? .isSelected : [])
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(.kern(.subheadline))
            Spacer(minLength: 8)
            Text(value).font(.kern(.subheadline)).foregroundStyle(Statement.dim).monospacedDigit()
        }
        .padding(.vertical, 8)
    }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Strain target", subtitle: "How Kern sets the day's target from your Charge")
            StatementCard {
                option(.formula, "Kern's formula",
                       "The same for everyone: Charge 50 asks for about \(band(KernChargePlan.effortTargetStored(charge: 50)!)), "
                       + "Charge 85 for about \(band(KernChargePlan.effortTargetStored(charge: 85)!)).")
                StatementRule()
                option(.personal, "Personal",
                       "From your own Strain over the last 4 weeks: a low Charge asks for one of your easier days, "
                       + "a high one for one of your bigger days. Never more than "
                       + "\(kernStrainPoints(KernStrainTarget.maxBelowFormula, scale: scale)) below the formula "
                       + "or \(kernStrainPoints(KernStrainTarget.maxAboveFormula, scale: scale)) above it.",
                       tag: true)
                if let p = personal, p.quiet {
                    KernSettingsNote(text: "Your last 4 weeks were quiet (a typical day \(kernStrainPoints(p.typical, scale: scale))). "
                                     + "A personal target follows that and asks for less than the formula.")
                        .padding(.bottom, 6)
                }
            }
            StatementCard {
                StatementCardTitle(title: "Today, both ways")
                if let formula = KernChargePlan.effortTargetStored(charge: charge) {
                    row("Kern's formula", band(formula))
                    StatementRule()
                    row("Personal", personal.map { band($0.band) } ?? "not yet")
                } else {
                    row("Today's Charge", "not yet")
                }
                StatementRule()
                row("Days with Strain, last 4 weeks",
                    "\(ForgeToday.strainHistory.count) (needs \(KernStrainTarget.minimumDays))")
                if let push, charge != nil {
                    StatementRule()
                    Button { push(KernSettingsRoute.strainTargetWhy) } label: {
                        HStack {
                            Text("Why this target").font(.kern(.subheadline))
                            Spacer()
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Statement.dim)
                        }
                        .padding(.vertical, 8).contentShape(Rectangle())
                    }
                    .buttonStyle(.kernPlain)
                }
            }
            StatementCard {
                Toggle(isOn: $waysOn) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Ways to get there").font(.kern(.body))
                        Text("On Today, how much of one of your recent workouts would reach the target")
                            .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(Statement.good)
                .padding(.vertical, 6)
            }
        }
    }
}

/// Why this target: the last four weeks as dots, both bands over them, and what each part comes from.
struct KernStrainTargetWhyView: View {
    @EnvironmentObject private var repo: Repository
    @AppStorage(ForgeToday.strainTargetModeKey) private var modeRaw = KernStrainTarget.Mode.formula.rawValue
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue

    private var scale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }
    private var charge: Double? { repo.today?.recovery }

    /// The window's days in date order, with today's Strain so far last.
    private var points: [(day: String, strain: Double, today: Bool)] {
        let today = ForgeToday.todayKey()
        let fromKey = ForgeToday.dayKey(Calendar.current.date(byAdding: .day, value: -KernStrainTarget.windowDays, to: Date()) ?? Date())
        return repo.days.filter { $0.day >= fromKey && $0.day <= today }
            .sorted { $0.day < $1.day }
            .compactMap { d in d.strain.map { (d.day, $0, d.day == today) } }
    }

    private func band(_ r: ClosedRange<Double>) -> String {
        let t = ForgeToday.targetText(r, scale: scale)
        return "\(t.low) – \(t.high)"
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.kern(.subheadline))
            Spacer(minLength: 8)
            Text(value).font(.kern(.subheadline)).foregroundStyle(Statement.dim).monospacedDigit()
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 8)
    }

    private func chart(formula: ClosedRange<Double>, personal: ClosedRange<Double>?) -> some View {
        let pts = points
        let top = max(60, (pts.map(\.strain).max() ?? 0) + 8, formula.upperBound + 6, (personal?.upperBound ?? 0) + 6)
        return Canvas { ctx, size in
            let y = { (v: Double) in size.height * (1 - CGFloat(v / top)) }
            func bandRect(_ r: ClosedRange<Double>) -> CGRect {
                CGRect(x: 0, y: y(r.upperBound), width: size.width, height: y(r.lowerBound) - y(r.upperBound))
            }
            let f = bandRect(formula)
            ctx.fill(Path(f), with: .color(Statement.dim.opacity(0.10)))
            for edge in [f.minY, f.maxY] {
                var p = Path(); p.move(to: CGPoint(x: 0, y: edge)); p.addLine(to: CGPoint(x: size.width, y: edge))
                ctx.stroke(p, with: .color(Statement.dim.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            if let personal {
                let r = bandRect(personal)
                ctx.fill(Path(r), with: .color(Statement.energy.opacity(0.14)))
                for edge in [r.minY, r.maxY] {
                    var p = Path(); p.move(to: CGPoint(x: 0, y: edge)); p.addLine(to: CGPoint(x: size.width, y: edge))
                    ctx.stroke(p, with: .color(Statement.energy), lineWidth: 1)
                }
            }
            let n = max(pts.count, 1)
            for (i, pt) in pts.enumerated() {
                let x = (CGFloat(i) + 0.5) / CGFloat(n) * size.width
                let r: CGFloat = pt.today ? 4 : 3
                ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y(pt.strain) - r, width: 2 * r, height: 2 * r)),
                         with: .color(pt.today ? Statement.energy : Statement.body))
            }
        }
        .frame(height: 130)
        .accessibilityLabel("Strain on each of the last \(pts.count) days, with the target ranges")
    }

    private func legend(_ color: Color, dashed: Bool, _ text: String) -> some View {
        HStack(spacing: 4) {
            Rectangle().fill(color).frame(width: 14, height: dashed ? 1 : 1.5).opacity(dashed ? 0.6 : 1)
            Text(text)
        }
        .font(.kern(.caption2)).foregroundStyle(Statement.dim)
    }

    var body: some View {
        let personal = KernStrainTarget.personal(charge: charge, history: ForgeToday.strainHistory)
        let usingPersonal = modeRaw == KernStrainTarget.Mode.personal.rawValue && personal != nil
        StatementScreen {
            StatementHeader(title: "Why this target",
                            subtitle: (usingPersonal ? "Personal" : "Kern's formula")
                                + (charge.map { " · Charge \(Int($0.rounded()))" } ?? ""))
            if let formula = KernChargePlan.effortTargetStored(charge: charge) {
                StatementCard {
                    StatementCardTitle(title: "Strain, last 4 weeks")
                    chart(formula: formula, personal: personal?.band)
                    HStack(spacing: 12) {
                        if let personal { legend(Statement.energy, dashed: false, "yours \(band(personal.band))") }
                        legend(Statement.dim, dashed: true, "formula \(band(formula))")
                    }
                    .padding(.top, 6).padding(.bottom, 4)
                }
                StatementCard {
                    if let p = personal {
                        row("Your typical day", kernStrainPoints(p.typical, scale: scale))
                        StatementRule()
                        row("Your bigger days (top quarter)", "\(kernStrainPoints(p.bigDays, scale: scale))+")
                        StatementRule()
                        row("Charge \(Int((charge ?? 0).rounded())) asks for",
                            "a day bigger than \(Int((p.percentile * 100).rounded())) % of yours")
                        StatementRule()
                        let gap = p.fromFormula
                        row("Against the formula",
                            abs(gap) < 0.5 ? "the same"
                                : "\(kernStrainPoints(abs(gap), scale: scale)) \(gap < 0 ? "lower" : "higher")"
                                    + (p.limited ? " (held at the limit)" : ""))
                    } else {
                        row("Days with Strain, last 4 weeks",
                            "\(ForgeToday.strainHistory.count) of \(KernStrainTarget.minimumDays) needed")
                        Text("Until then the target is Kern's formula: the same band for everyone at your Charge.")
                            .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                            .fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
                    }
                }
                StatementCard {
                    StatementCardTitle(title: "What worked for you")
                    Text("Which Strain levels left you with a good Charge the next morning. Needs about 8 weeks with Strain.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                    let have = min(repo.days.filter { $0.strain != nil }.count, KernStrainTarget.whatWorkedDays)
                    ProgressView(value: Double(have), total: Double(KernStrainTarget.whatWorkedDays))
                        .tint(Statement.accent).padding(.top, 6)
                    Text("\(have) of \(KernStrainTarget.whatWorkedDays) days").font(.kern(.caption2))
                        .foregroundStyle(Statement.dim).padding(.bottom, 6)
                }
                if usingPersonal {
                    Button { modeRaw = KernStrainTarget.Mode.formula.rawValue } label: {
                        Text("Use Kern's formula instead").font(.kern(.subheadline, .semibold))
                            .frame(maxWidth: .infinity).padding(.vertical, 10)
                            .background(Capsule().fill(Statement.raised))
                    }
                    .buttonStyle(.plain)
                }
            } else {
                KernSettingsNote(text: "There is no Charge for today yet, so there is no target.")
            }
        }
    }
}
