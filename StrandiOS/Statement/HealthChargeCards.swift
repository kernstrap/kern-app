import SwiftUI
import Charts
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

// LOCAL PATCH: the Charge topic's cards in the Health look (DESIGN.md). Replaces the links to the
// original app's Charge, Effort and Rest detail pages with the same facts drawn here.

/// What shaped today's Charge, its last two weeks, and the two scores that sit beside it.
struct HealthChargeCards: View {
    @EnvironmentObject private var repo: Repository
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    let day: StatementDay

    /// LOCAL PATCH 181: the day on screen, not always today, so an earlier day explains its own Charge.
    private var todayKey: String { day.isToday ? Repository.logicalDayKey(Date()) : Repository.localDayKey(day.dayStart) }
    private var displayDay: DailyMetric? {
        (day.isToday ? repo.today : nil) ?? repo.days.last(where: { $0.day == todayKey })
    }
    private var display: ChargeDisplay {
        ChargeDisplay.resolve(days: repo.days, displayDay: displayDay, selectedDayKey: todayKey, isToday: day.isToday)
    }

    /// The night the score belongs to: today's own row, else the carried last-scored night. The same
    /// resolver the original Charge page uses, so both always explain the same night.
    private var row: DailyMetric? {
        let calibrating: Bool = { if case .calibrating = display { return true } else { return false } }()
        return TodayView.lastScoredRecoveryDay(days: repo.days, selectedDayKey: todayKey, isToday: day.isToday,
                                               todayScored: displayDay?.recovery != nil,
                                               isCalibrating: calibrating) ?? displayDay
    }

    private var history: [StatementDayPoint] {
        StatementDayPoint.points(repo.days.filter { $0.day <= todayKey }.suffix(14).compactMap { d in d.recovery.map { (day: d.day, value: $0) } },
                                 strap: true)
    }

    private var effortScale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }

    private var effortText: String {
        guard let effort = day.effort else { return "–" }
        return String(format: effortScale == .whoop ? "%.1f" : "%.0f", locale: .current, UnitFormatter.effortValue(effort, scale: effortScale))
    }

    var body: some View {
        let breakdown = ChargeBreakdownFormat.compute(row: row, baselines: repo.chargeBaselines(forDay: row?.day),
                                                     restScore: day.rest)
        nightBody(breakdown)   // LOCAL PATCH 180
    }

    private static func percent(_ weight: Double) -> String { "\(Int((weight * 100).rounded())) %" }

    /// LOCAL PATCH 165: what moved Charge most, and what did little, in plain words.
    static func reason(_ drivers: [ChargeDriver]) -> String? {
        guard let top = drivers.max(by: { abs($0.deltaPoints) < abs($1.deltaPoints) }) else { return nil }
        func name(_ d: ChargeDriver) -> String { d.label.prefix(1).lowercased() + d.label.dropFirst() }
        if abs(top.deltaPoints) < 2 { return "Nothing moved it much: every input sat close to your usual." }
        let verb = top.deltaPoints < 0 ? "pulled it down" : "lifted it"
        var line = "Mostly your \(name(top)), which \(verb) "
            + "\(abs(top.deltaPoints)) point\(abs(top.deltaPoints) == 1 ? "" : "s")."
        // LOCAL PATCH 194: a second input that pushed the same way at least half as hard is named with the first.
        // "Mostly your heart rate variability, which pulled it down 19 points" stood over a row reading
        // "Sleep quality −17 pts", which the sentence left out altogether.
        if let second = drivers
            .filter({ $0.label != top.label && ($0.deltaPoints < 0) == (top.deltaPoints < 0)
                && abs($0.deltaPoints) >= 3 && abs($0.deltaPoints) * 2 >= abs(top.deltaPoints) })
            .max(by: { abs($0.deltaPoints) < abs($1.deltaPoints) }) {
            line = "Mostly your \(name(top)) and \(name(second)), which \(verb) "
                + "\(abs(top.deltaPoints)) and \(abs(second.deltaPoints)) points."
        }
        let quiet = drivers.filter { abs($0.deltaPoints) <= 1 && $0.label != top.label }.map(name)
        if !quiet.isEmpty {
            let list = quiet.count == 1 ? quiet[0] : quiet.dropLast().joined(separator: ", ") + " and " + quiet.last!
            line += " \(list.prefix(1).uppercased() + list.dropFirst()) did next to nothing."
        }
        return line
    }

    /// LOCAL PATCH 194: a driver's figure in the page's own form: "37 %" with the space every other percentage
    /// in Kern has (it was "37%"), and a deviation that rounds to nothing without a sign ("0,0 °C vs usual" for
    /// "+0,0 °C vs usual"; the original prints the plus on purpose, to match its Android twin).
    static func kernValue(_ text: String) -> String {
        text.replacingOccurrences(of: #"(\d)%"#, with: "$1 %", options: .regularExpression)
            .replacingOccurrences(of: #"^[+\-−]0([.,]0+) "#, with: "0$1 ", options: .regularExpression)
    }

    private func driverRow(_ driver: ChargeDriver) -> some View {
        let usual = driver.baselineText.isEmpty ? nil : ForgeToday.driverUsual(driver.baselineText)
        let tint: Color = driver.deltaPoints > 0 ? Statement.good : (driver.deltaPoints < 0 ? Statement.energy : Statement.dim)
        // LOCAL PATCH 185: between the name and the value, where this input pushed the score.
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                // LOCAL PATCH 192: the page's one row size.
                Text(LocalizedStringKey(driver.label)).font(.kern(.subheadline)).lineLimit(2).minimumScaleFactor(0.85)
                if let usual { Text(usual).font(.kern(.caption)).foregroundStyle(Statement.dim) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            KernDeltaTrack(points: driver.deltaPoints).frame(width: 64)
            VStack(alignment: .trailing, spacing: 1) {
                Text(Self.kernValue(ForgeToday.driverValue(driver.valueText))).font(.kern(.subheadline, .semibold)).monospacedDigit()
                Text(ChargeBreakdownFormat.chipLabel(deltaPoints: driver.deltaPoints))
                    .font(.kern(.caption, .semibold)).monospacedDigit().foregroundStyle(tint)
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(width: 104, alignment: .trailing)
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(ChargeBreakdownFormat.driverAccessibilityLabel(driver)))
    }

    // MARK: LOCAL PATCH 180: the night look's Charge page

    private var weightsText: String {
        "Charge compares last night's heart rate variability, resting heart rate, breathing, skin temperature and sleep with your own usual values. Weights: heart rate variability \(Self.percent(RecoveryScorer.wHRV)), resting heart rate \(Self.percent(RecoveryScorer.wRHR)), sleep \(Self.percent(RecoveryScorer.wSleep)), breathing \(Self.percent(RecoveryScorer.wResp)), skin temperature \(Self.percent(RecoveryScorer.wSkinTemp)); a missing one is left out and the rest share its weight. The points beside each are what that input alone moved the score, so they need not add up. Nights you tagged alcohol or ill are left out of your usual values."
    }

    private var adviceLine: String {
        guard let charge = day.charge else { return "No Charge yet" }
        return KernChargePlan.advice(charge: charge).prefix(1).uppercased() + KernChargePlan.advice(charge: charge).dropFirst()
    }

    private var targetNote: String {
        guard display.carriedCaption == nil, let target = ForgeToday.effortTargetStored(charge: day.charge) else {
            return "Strain so far"   // LOCAL PATCH 194: Kern's word; the tile above it is named Effort
        }
        let text = ForgeToday.targetText(target, scale: effortScale)
        return "Target \(text.low) to \(text.high)"
    }

    @ViewBuilder private func nightBody(_ breakdown: (drivers: [ChargeDriver], confidence: ScoreConfidence)?) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            // LOCAL PATCH 185: the Soft look's head: the ring in a card with its one word, the advice and the reason
            // under it.
            StatementCard {
            VStack(spacing: 8) {
                KernDraw { drawn in
                    KernRing(fraction: day.charge.map { $0 / 100 * Double(drawn) }, colors: KernSoft.charge, glow: true) {
                        VStack(spacing: 0) {
                            Text(day.charge.map { String(Int($0.rounded())) } ?? "–").font(.kern(size: 50, .semibold))
                                .tracking(-1).monospacedDigit()
                            if let charge = day.charge {
                                Text(KernSoft.chargeWord(charge)).font(.kern(.footnote, .medium)).foregroundStyle(Statement.body)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, 6)
                .accessibilityElement(children: .combine)
                Text(adviceLine).font(.kern(.body, .medium)).foregroundStyle(Statement.text)   // LOCAL PATCH 184: shared size
                    .multilineTextAlignment(.center)
                let line = breakdown.flatMap { Self.reason($0.drivers) }
                    ?? day.chargeCaption ?? (day.charge == nil ? "It is scored after a night the strap has synced." : nil)
                if let line {
                    Text(line).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            }
            if let breakdown {
                StatementCard {
                    // LOCAL PATCH 192: headings with their icon, as on Heart, Energy and Sleep.
                    KernEyebrow(text: "What shaped it", trailing: ForgeChargeDetailView.confidenceWord(breakdown.confidence),
                                icon: "bolt", tint: Statement.good)
                        .padding(.bottom, 3)
                    ForEach(Array(breakdown.drivers.enumerated()), id: \.offset) { index, driver in
                        if index > 0 { StatementRule() }
                        driverRow(driver)
                    }
                    Text("The dot shows where each one pushed the score: left of the middle pulled it down, right lifted it.")
                        .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 8)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if case .calibrating(let nights) = display {
                StatementCard {
                    Text("Still calibrating").font(.kern(.subheadline, .semibold))
                    Text(ChargeBreakdownFormat.calibrationCountdown(nightsRemaining: nights))
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            // LOCAL PATCH 192: two tiles in place of the card of two facts with coloured figures.
            KernTileRow {
                KernTile(label: "Strain", icon: "flame", tint: Statement.energy, value: effortText, note: targetNote)
                KernTile(label: "Rest", icon: "moon", tint: Statement.sleep,
                         value: day.rest.map { String(Int($0.rounded())) } ?? "–", note: "Last night")
            }
            if !history.isEmpty {
                StatementCard {
                    let average = history.map(\.value).reduce(0, +) / Double(history.count)
                    KernEyebrow(text: "Last 14 days", trailing: "average \(Int(average.rounded()))",
                                icon: "chart.line.uptrend.xyaxis", tint: Statement.good)
                        .padding(.bottom, 8)
                    // LOCAL PATCH 185: a line over a fading fill, a dot on each day.
                    Chart(history) { point in
                        AreaMark(x: .value("Day", point.date, unit: .day), y: .value("Charge", point.value))
                            .foregroundStyle(.linearGradient(colors: [Statement.good.opacity(0.30), Statement.good.opacity(0)],
                                                             startPoint: .top, endPoint: .bottom))
                            .interpolationMethod(.monotone)
                        LineMark(x: .value("Day", point.date, unit: .day), y: .value("Charge", point.value))
                            .foregroundStyle(Statement.good)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                            .interpolationMethod(.monotone)
                        PointMark(x: .value("Day", point.date, unit: .day), y: .value("Charge", point.value))
                            .foregroundStyle(Statement.good)
                            .symbolSize(point.id == history.last?.id ? 46 : 14)
                    }
                    .chartYScale(domain: 0...100)
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                            AxisValueLabel(format: .dateTime.day().month(.abbreviated)).foregroundStyle(Statement.dim)
                        }
                    }
                    .chartYAxis(.hidden)
                    .frame(height: 96)
                    .accessibilityLabel("Charge over the last 14 days")
                }
            }
            KernMoreList {
                NavigationLink {
                    KernSubPage(title: "How Charge works") {
                        StatementCard {
                            Text(weightsText).font(.kern(.subheadline)).foregroundStyle(Statement.body)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } label: {
                    KernMoreRow(icon: "info.circle", color: Statement.good, title: "How Charge works", detail: "Inputs and their weights")
                }
            }
            .buttonStyle(.kernPlain)
        }
    }
}
