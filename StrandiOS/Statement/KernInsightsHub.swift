import SwiftUI
import StrandDesign
import StrandAnalytics
import WhoopStore

// LOCAL PATCH 218 (not upstream): "What moves you" as a Kern page. Replaces upstream's `InsightsHubView`
// (Strand/Screens/InsightsHubView.swift) wherever Kern opens it (the `.insightsHub` route, the "What moves
// you" row on the journal's analysis page). Same view model (`InsightsHubViewModel`), same load on every
// refresh, same re-rank when the outcome changes. Everything the original shows is here: the outcome switch
// (Charge / HRV / Rest / RHR), one card per ranked, lag-aware behaviour (its picture, lead/lag, the engine's
// sentence, with/without means and counts, the effect badge, Cohen's d with its word, the confidence tier),
// the empty note, the alcohol and caffeine dose-response cards (curve, prior/contradiction notes, the
// caffeine timing note, the evening what-if with its dose switch, per-unit and projected tiles) and the
// "How to read this" note. The original's two card designs (classic and new) are merged into one Kern card.
// Its decorative page picture is left out.

struct KernInsightsHubView: View {
    @EnvironmentObject private var repo: Repository
    @StateObject private var model = InsightsHubViewModel()
    @State private var outcome: InsightsHubViewModel.Outcome = .recovery

    private typealias Outcome = InsightsHubViewModel.Outcome

    var body: some View {
        StatementScreen {
            StatementHeader(title: String(localized: "What moves you"),
                            subtitle: String(localized: "Patterns in your own data: association, not cause."))
            if !model.loaded {
                StatementCard {
                    HStack(spacing: 10) {
                        ProgressView().tint(Statement.dim)
                        Text("Reading your journal and outcomes…").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    }
                    .frame(minHeight: 44)
                }
            } else {
                movers
                dose
                method
            }
        }
        .kernPage(String(localized: "What moves you"))   // the row that opens it says so; the analysis above it is "What works"
        .task(id: repo.refreshSeq) { await model.load(repo: repo) }
        .onChange(of: outcome) { _, new in model.rankFor(new) }
    }

    private var outcomeIndex: Binding<Int> {
        Binding(get: { Outcome.allCases.firstIndex(of: outcome) ?? 0 },
                set: { outcome = Outcome.allCases[max(0, min(Outcome.allCases.count - 1, $0))] })
    }

    // MARK: What moves your outcome

    @ViewBuilder private var movers: some View {
        StatementSectionLabel(text: String(localized: "What moves your \(outcome.outcomeName.lowercased())"))
        KernSegment(labels: Outcome.allCases.map(\.label), selection: outcomeIndex, fill: true)
            .accessibilityLabel("Outcome metric")
        if model.ranked.isEmpty {
            StatementCard {
                Text(String(localized: "Not enough overlap between your journal answers and \(outcome.outcomeName.lowercased()) yet. Keep logging. Each behaviour needs days both with and without it before Kern can read its effect."))
                    .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            ForEach(model.ranked.indices, id: \.self) { i in
                moverCard(model.ranked[i])
            }
        }
    }

    private func moverCard(_ r: RankedEffect) -> some View {
        let e = r.effect
        let good: Bool? = e.delta == 0 ? nil : (e.delta > 0) == outcome.higherIsBetter
        let verdict: Color = good == nil ? Statement.dim
            : good == true ? Statement.good : (r.fdrSignificant ? Statement.heart : Statement.energy)
        let amount = e.pctChange.map { "\(Int(abs($0).rounded())) %" }
            ?? UnitFormatter.localizedMark(String(format: "%.1f", abs(e.delta)))
        let advice: String? = good == nil ? nil
            : good == true ? String(localized: "Something worth keeping.")
                           : String(localized: "Worth trying a few days without it.")
        let look = BehaviourLook.of(r.behavior)
        return StatementCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: look.symbol)
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(verdict)
                        .frame(width: 34, height: 34)
                        .background(verdict.opacity(0.16), in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: r.behavior).font(.kern(.body, .semibold)).foregroundStyle(Statement.text)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(String(localized: "\(ForgeEffectWording.lag(r.lag)) · \(e.nWith + e.nWithout) days together"))
                            .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    }
                    Spacer(minLength: 0)
                    KernIHConfidencePill(confidence: r.confidence)
                }
                if e.delta != 0 {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Image(systemName: e.delta > 0 ? "arrow.up" : "arrow.down").font(.system(size: 18, weight: .bold))
                            Text(verbatim: amount).font(.kern(size: 26, .medium)).monospacedDigit()
                        }
                        .foregroundStyle(Statement.text)
                        Text(verbatim: outcome.outcomeName)
                            .font(.kern(.subheadline, .semibold)).foregroundStyle(verdict)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(verdict.opacity(0.16), in: Capsule())
                            .fixedSize()
                        Spacer(minLength: 0)
                    }
                }
                Text(verbatim: [r.sentence(), advice].compactMap { $0 }.joined(separator: " "))
                    .font(.kern(.subheadline)).foregroundStyle(Statement.body)
                    .fixedSize(horizontal: false, vertical: true)
                StatementRule()
                HStack(spacing: 10) {
                    KernIHTile(label: String(localized: "With"), value: outcome.format(e.meanWith),
                               caption: "n = \(e.nWith)", color: verdict)
                    KernIHTile(label: String(localized: "Without"), value: outcome.format(e.meanWithout),
                               caption: "n = \(e.nWithout)", color: Statement.text)
                }
                HStack {
                    Text("Effect size").font(.kern(.caption)).foregroundStyle(Statement.dim)
                    Spacer()
                    Text(verbatim: UnitFormatter.effectSize(e.cohensD))
                        .font(.kern(.caption, .semibold)).monospacedDigit().foregroundStyle(verdict)
                    Text(InsightsHubView.effectMagnitudeWord(e.cohensD))
                        .font(.kern(.caption)).foregroundStyle(Statement.faint)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(String(localized: "\(r.sentence()) Cohen's d \(String(format: "%.2f", e.cohensD)). \(KernIHConfidencePill.word(r.confidence))"))
    }

    // MARK: Dose-response

    @ViewBuilder private var dose: some View {
        StatementSectionLabel(text: String(localized: "Dose-response"))
        if model.doseCards.isEmpty {
            StatementCard {
                Text(String(localized: "Log alcohol or late caffeine with an amount and Kern fits a personal dose curve: how much each extra unit tends to move your numbers. Until then it shows typical patterns, clearly labelled as not yet yours."))
                    .font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            ForEach(model.doseCards) { card in
                KernIHDoseCard(card: card)
            }
        }
    }

    // MARK: How to read this

    private var method: some View {
        StatementCard {
            VStack(alignment: .leading, spacing: 6) {
                Text("How to read this").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                Text(String(localized: "Everything here is a pattern in your own logged days: an association with an effect size and confidence, never a cause or a diagnosis. Population patterns are shown as \u{201C}typical\u{201D} and are always overridden by your own data once you have enough of it. Approximations, not the strap maker\u{2019}s scores; not a medical device."))
                    .font(.kern(.footnote)).foregroundStyle(Statement.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Parts

/// The engine's Solid / Building / Calibrating tier as a Kern capsule.
private struct KernIHConfidencePill: View {
    let confidence: ScoreConfidence

    private var text: String {
        switch confidence {
        case .solid: return String(localized: "Solid")
        case .building: return String(localized: "Building")
        case .calibrating: return String(localized: "Calibrating")
        }
    }

    private var color: Color {
        switch confidence {
        case .solid: return Statement.good
        case .building: return Statement.accent
        case .calibrating: return Statement.dim
        }
    }

    static func word(_ c: ScoreConfidence) -> String {
        switch c {
        case .solid: return String(localized: "Solid signal.")
        case .building: return String(localized: "Building. Keep logging.")
        case .calibrating: return String(localized: "Calibrating. Too thin to read yet.")
        }
    }

    var body: some View {
        Text(text).font(.kern(.caption, .semibold)).foregroundStyle(color).lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.16), in: Capsule())
            .fixedSize()
    }
}

/// A small figure with its label and caption, on the raised colour.
private struct KernIHTile: View {
    let label: String
    let value: String
    let caption: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1)
            Text(verbatim: value).font(.kern(.title3, .semibold)).monospacedDigit().foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(caption).font(.kern(.caption)).foregroundStyle(Statement.faint).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Statement.raised, in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// One dose-response card: the prior-shrunk curve, the per-unit read, the honesty notes and the evening
/// what-if, as the original's `DoseResponseCardView`.
private struct KernIHDoseCard: View {
    let card: InsightsHubViewModel.DoseCard
    @State private var previewDose: Int = 2

    private var tint: Color { card.outcomeName == "HRV" ? Statement.sleep : Statement.good }

    var body: some View {
        let r = card.response
        StatementCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: card.symbol)
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(tint)
                        .frame(width: 30, height: 30).background(tint.opacity(0.16), in: Circle())
                        .accessibilityHidden(true)
                    Text(card.title).font(.kern(.body, .semibold)).foregroundStyle(Statement.text)
                    Spacer(minLength: 8)
                    KernIHConfidencePill(confidence: r.confidence)
                }
                Text(ForgeEffectWording.dose(r, outcome: card.outcomeName))
                    .font(.kern(.subheadline)).foregroundStyle(Statement.body)
                    .fixedSize(horizontal: false, vertical: true)
                KernIHDoseCurve(points: r.curve, accent: tint)
                    .frame(height: 132)
                    .accessibilityLabel(curveAccessibilityLabel(r))
                if r.priorDominated {
                    note(String(localized: "Based mostly on typical patterns, not yet yours. Log a few more \(card.unitLabel.lowercased()) days and this becomes yours."),
                         color: Statement.dim)
                } else if r.contradictsPrior {
                    note(String(localized: "In your data so far, this doesn\u{2019}t move your \(card.outcomeName) the way it typically does."),
                         color: Statement.good)
                }
                if card.timingProxy {
                    Text("\u{201C}Dose\u{201D} here is timing (later in the day = stronger), not milligrams.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.faint)
                        .fixedSize(horizontal: false, vertical: true)
                }
                StatementRule()
                forecast(r)
            }
        }
    }

    @ViewBuilder private func forecast(_ r: DoseResponse) -> some View {
        let delta = r.delta(fromDose: 1, toDose: previewDose)
        let projected = card.latestOutcome.map { max(0, min(card.outcomeCeiling, $0 + delta)) }
        let stepLabel = previewDose <= 1 ? String(localized: "no extra") : card.stepLabel(previewDose)
        VStack(alignment: .leading, spacing: 10) {
            Text(card.forecastOverline).font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
            KernSegment(labels: card.doseChoices.map { card.doseChoiceLabel($0) },
                        selection: Binding(get: { card.doseChoices.firstIndex(of: previewDose) ?? 0 },
                                           set: { previewDose = card.doseChoices[max(0, min(card.doseChoices.count - 1, $0))] }),
                        fill: true)
                .accessibilityLabel("Preview dose")
            Text(forecastSentence(delta: delta, stepLabel: stepLabel))
                .font(.kern(.subheadline)).foregroundStyle(Statement.body)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                KernIHTile(label: String(localized: "Per extra \(card.unitNoun)"),
                           value: signed(r.perUnit, suffix: card.outcomeSuffix),
                           caption: r.priorDominated ? String(localized: "typical") : String(localized: "your data"),
                           color: r.perUnit < 0 ? Statement.heart : Statement.good)
                KernIHTile(label: String(localized: "Tomorrow\u{2019}s \(card.outcomeName)"),
                           value: projected.map { "\(Int($0.rounded()))\(card.outcomeSuffix)" } ?? "—",
                           caption: projected != nil ? String(localized: "projected · \(stepLabel)") : String(localized: "needs a recent day"),
                           color: tint)
            }
        }
    }

    private func forecastSentence(delta: Double, stepLabel: String) -> String {
        if previewDose <= 1 {
            return String(localized: "No extra tonight. Your \(card.outcomeName.lowercased()) forecast stays where it is.")
        }
        let magText = "\(Int(abs(delta).rounded()))\(card.outcomeSuffix)"
        let lower = delta <= 0
        if card.response.priorDominated {
            return lower
                ? String(localized: "A \(stepLabel) tonight tends to line up with about \(magText) lower on tomorrow\u{2019}s \(card.outcomeName.lowercased()) for you, based on typical patterns.")
                : String(localized: "A \(stepLabel) tonight tends to line up with about \(magText) higher on tomorrow\u{2019}s \(card.outcomeName.lowercased()) for you, based on typical patterns.")
        }
        return lower
            ? String(localized: "A \(stepLabel) tonight tends to line up with about \(magText) lower on tomorrow\u{2019}s \(card.outcomeName.lowercased()) for you, based on \(card.response.nUser) of your \(card.unitLabel.lowercased()) days.")
            : String(localized: "A \(stepLabel) tonight tends to line up with about \(magText) higher on tomorrow\u{2019}s \(card.outcomeName.lowercased()) for you, based on \(card.response.nUser) of your \(card.unitLabel.lowercased()) days.")
    }

    private func note(_ text: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(color)
            Text(text).font(.kern(.footnote)).foregroundStyle(Statement.body)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Statement.raised, in: RoundedRectangle(cornerRadius: KernRadius.small, style: .continuous))
    }

    private func signed(_ v: Double, suffix: String) -> String {
        let rounded = (abs(v) * 10).rounded() / 10
        let sign = v < 0 ? "−" : (v > 0 ? "+" : "")
        let body = rounded == rounded.rounded() ? "\(Int(rounded))" : String(format: "%.1f", rounded)
        return "\(sign)\(body)\(suffix)"
    }

    private func curveAccessibilityLabel(_ r: DoseResponse) -> String {
        r.priorDominated
            ? String(localized: "Dose-response curve. Each extra \(card.unitNoun) lines up with about \(signed(r.perUnit, suffix: card.outcomeSuffix)) on \(card.outcomeName), typical patterns.")
            : String(localized: "Dose-response curve. Each extra \(card.unitNoun) lines up with about \(signed(r.perUnit, suffix: card.outcomeSuffix)) on \(card.outcomeName), your own data.")
    }
}

/// The prior-shrunk curve: dose across, the modelled change up and down around a dashed zero line, with the
/// dose labels under it.
private struct KernIHDoseCurve: View {
    let points: [DoseCurvePoint]
    let accent: Color

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let maxAbs = max(1.0, points.map { abs($0.outcomeDelta) }.max() ?? 1.0)
                let yFor: (Double) -> CGFloat = { d in h - CGFloat((d / maxAbs + 1) / 2) * h }
                let n = max(1, points.count - 1)
                let xFor: (Int) -> CGFloat = { i in CGFloat(i) / CGFloat(n) * w }
                let zeroY = yFor(0)
                ZStack(alignment: .topLeading) {
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: zeroY))
                        p.addLine(to: CGPoint(x: w, y: zeroY))
                    }
                    .stroke(Statement.rule, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    Path { p in
                        guard !points.isEmpty else { return }
                        p.move(to: CGPoint(x: xFor(0), y: zeroY))
                        for (i, pt) in points.enumerated() { p.addLine(to: CGPoint(x: xFor(i), y: yFor(pt.outcomeDelta))) }
                        p.addLine(to: CGPoint(x: xFor(points.count - 1), y: zeroY))
                        p.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [accent.opacity(0.24), accent.opacity(0.03)], startPoint: .top, endPoint: .bottom))
                    Path { p in
                        for (i, pt) in points.enumerated() {
                            let point = CGPoint(x: xFor(i), y: yFor(pt.outcomeDelta))
                            if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
                        }
                    }
                    .stroke(accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    ForEach(points.indices, id: \.self) { i in
                        Circle().fill(accent).frame(width: 6, height: 6)
                            .position(x: xFor(i), y: yFor(points[i].outcomeDelta))
                    }
                }
            }
            HStack {
                ForEach(points.indices, id: \.self) { i in
                    Text(verbatim: "\(points[i].dose)").font(.kern(.caption2)).monospacedDigit().foregroundStyle(Statement.faint)
                    if i < points.count - 1 { Spacer(minLength: 0) }
                }
            }
        }
        .accessibilityElement()
    }
}
