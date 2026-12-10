import SwiftUI
import StrandAnalytics

// LOCAL PATCH 218 (not upstream): the two sheets the Kern Profile and Steps-and-sharing pages still opened in the
// original's look, rebuilt in Kern's parts.
//
// - `KernHRZoneEditorSheet` replaces `HRZoneEditorSheet` (Strand/Screens/HRZoneEditorView.swift): the same three
//   definitions (standard, % of max, beats), the same two local drafts seeded from the profile, the same
//   validation (`HRZones.validatedEdges` / `validatedBpmEdges`), the same steppers, and the same single store
//   call on Save (`profile.setHRZoneConfig`). The header's close button and the footer's Save became the sheet's
//   Cancel/Save; "Use the standard bands" is a button under the bands.
// - `KernStepsCalibrationSheet` replaces `StepsCalibrationSheet` (Strand/Screens/SettingsView.swift): the same
//   explainer, the no-motion note (family-aware), the current fit or its countdown, the estimated-vs-phone table
//   reconstructed with the same engine calls, and the manual coefficient slider committed on release. Done
//   closes, as the footer's Done did.

// MARK: - Heart-rate zones

struct KernHRZoneEditorSheet: View {
    let onClose: () -> Void
    @EnvironmentObject var profile: ProfileStore

    @State private var mode: HRZoneConfig.Mode = .auto
    @State private var percents: [Double] = []
    @State private var bpms: [Double] = []

    private static let percentStep: Double = 0.5
    private static let bpmStep: Double = 1
    private static let modes: [HRZoneConfig.Mode] = [.auto, .percent, .bpm]

    private var maxHR: Double { Double(profile.hrMax) }

    private var draftEdges: [Double]? {
        switch mode {
        case .auto:    return HRZones.zoneEdges
        case .percent: return HRZones.validatedEdges(lowerPercents: percents.map { $0 / 100.0 })
        case .bpm:     return HRZones.validatedBpmEdges(lowerBpm: bpms, maxHR: maxHR)
        }
    }

    private var previewSet: HRZoneSet {
        guard let edges = draftEdges else { return profile.hrZoneSet }
        switch mode {
        // LOCAL PATCH 133 (as in the original): the automatic bands are the profile's own.
        case .auto:
            return HRZones.zones(config: HRZoneConfig(), maxHR: maxHR,
                                 restingHR: profile.zoneRestingHr > 0 ? profile.zoneRestingHr : nil)
        case .percent: return HRZones.zones(maxHR: maxHR, edges: edges)
        case .bpm:     return HRZones.zones(bpmEdges: edges, maxHR: maxHR)
        }
    }

    private var draftConfig: HRZoneConfig {
        HRZoneConfig(mode: mode,
                     percentLowerBounds: percents.map { $0 / 100.0 },
                     bpmLowerBounds: bpms)
    }

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: String(localized: "Set your own bands"),
                                subtitle: String(localized: "Max heart rate \(profile.hrMax) bpm"))
                explainerCard
                modeCard
                bandsCard
                if mode != .auto {
                    Button { mode = .auto } label: { Text("Use the standard bands") }
                        .buttonStyle(KernButtonStyle(kind: .secondary))
                }
                scopeCard
            }
            .navigationTitle("Heart-rate zones")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { Text(verbatim: "") }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onClose).foregroundStyle(Statement.dim)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        profile.setHRZoneConfig(draftConfig)
                        onClose()
                    }
                    .foregroundStyle(draftEdges == nil ? Statement.faint : Statement.accent)
                    .disabled(draftEdges == nil)
                }
            }
        }
        .tint(Statement.accent)
        .environment(\.colorScheme, .dark)
        .presentationDetents([.large])
        .presentationBackground(Statement.ground)
        .onAppear(perform: seedDrafts)
    }

    private func seedDrafts() {
        guard percents.isEmpty else { return }
        let config = profile.hrZoneConfig
        mode = config.mode
        let resolved = profile.hrZoneSet
        percents = config.percentLowerBounds.isEmpty
            ? resolved.zones.map { ($0.lowerPct * 1000).rounded() / 10 }
            : config.percentLowerBounds.map { ($0 * 1000).rounded() / 10 }
        bpms = config.bpmLowerBounds.isEmpty
            ? resolved.zones.map { $0.lower.rounded(.up) }
            : config.bpmLowerBounds
    }

    // MARK: Cards

    private var explainerCard: some View {
        StatementCard {
            StatementCardTitle(title: String(localized: "What these are"))
            Text(profile.zoneRestingHr > 0
                 ? "Each zone starts at a heart rate. The standard bands work like Apple Watch: zones 2 to 5 start at 60, 70, 80 and 90 % of the way from your resting heart rate (\(Int(profile.zoneRestingHr)), from the strap's recent nights) to your maximum (\(profile.hrMax)). If you've had a threshold or lactate test, or you train to a coach's scheme, set your own here."
                 : "Each zone starts at a heart rate. Until the strap has five nights of resting heart rate, the standard bands start at 50, 60, 70, 80 and 90 % of your maximum; after that they work like Apple Watch, from your resting heart rate to your maximum. If you've had a threshold or lactate test, or you train to a coach's scheme, set your own here.")
                .font(.kern(.subheadline)).foregroundStyle(Statement.body)
                .fixedSize(horizontal: false, vertical: true)
            Text("Zone 5 always ends at your maximum heart rate, so only the five starting points are yours to move.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
        }
    }

    private var modeCard: some View {
        StatementCard {
            StatementCardTitle(title: String(localized: "How your zones are defined"))
            KernSegment(labels: [String(localized: "Standard"), String(localized: "% of max"), String(localized: "Beats")],
                        selection: Binding(get: { Self.modes.firstIndex(of: mode) ?? 0 },
                                           set: { mode = Self.modes[$0] }),
                        fill: true)
                .accessibilityLabel("How your zones are defined")
            Text(modeBlurb)
                .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
        }
    }

    private var modeBlurb: String {
        switch mode {
        case .auto:
            return String(localized: "The usual 50/60/70/80/90 % of your maximum heart rate.")
        case .percent:
            return String(localized: "You set the percentages. They move with your maximum heart rate, so re-estimating it shifts every band.")
        case .bpm:
            return String(localized: "You set the heart rates themselves. What a threshold or lactate test gives you. They stay put when your maximum changes.")
        }
    }

    private var bandsCard: some View {
        StatementCard {
            ForEach(Array(previewSet.zones.enumerated()), id: \.offset) { index, zone in
                if index > 0 { StatementRule().padding(.vertical, 8) }
                zoneRow(index: index, zone: zone)
            }
            if draftEdges == nil {
                StatementRule().padding(.vertical, 8)
                Label(validationMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.kern(.footnote)).foregroundStyle(Statement.energy)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func zoneRow(index: Int, zone: HRZone) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(Statement.zoneColors[min(max(zone.number, 0), Statement.zoneColors.count - 1)])
                .frame(width: 6, height: 34)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Zone \(zone.number)").font(.kern(.body)).foregroundStyle(Statement.text)
                Text(secondaryLabel(zone)).font(.kern(.caption)).foregroundStyle(Statement.dim)
            }
            Spacer(minLength: 8)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(valueLabel(index: index, zone: zone))
                    .font(.kern(.body, .semibold)).monospacedDigit()
                    .foregroundStyle(mode == .auto ? Statement.dim : Statement.text)
                    .frame(minWidth: 44, alignment: .trailing)
                Text(mode == .bpm ? "bpm" : "%").font(.kern(.caption)).foregroundStyle(Statement.dim)
            }
            .fixedSize()
            if mode != .auto {
                Stepper("Zone \(zone.number) starts at") {
                    adjust(index, up: true)
                } onDecrement: {
                    adjust(index, up: false)
                }
                .labelsHidden()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(rowAccessibilityLabel(index: index, zone: zone))
    }

    private var scopeCard: some View {
        StatementCard {
            StatementCardTitle(title: String(localized: "What this changes"))
            Text("Your bands set the live zone readout, the zone split on a workout, and the zones your coach prescribes in.")
                .font(.kern(.subheadline)).foregroundStyle(Statement.body)
                .fixedSize(horizontal: false, vertical: true)
            Text("They don't change your Strain score, which is measured against your heart-rate reserve on a published method with its own fixed thresholds, so your history stays comparable. They also don't change zone bars that came in with a strap app export, which carry the strap maker's own bands.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
        }
    }

    // MARK: Editing (the original's rules)

    private func adjust(_ index: Int, up: Bool) {
        switch mode {
        case .auto:
            return
        case .percent:
            guard percents.indices.contains(index) else { return }
            let step = Self.percentStep
            let next = ((percents[index] + (up ? step : -step)) / step).rounded() * step
            percents[index] = min(max(next, HRZones.minEdge * 100), (1.0 - HRZones.minEdgeGap) * 100)
        case .bpm:
            guard bpms.indices.contains(index) else { return }
            let step = Self.bpmStep
            let next = ((bpms[index] + (up ? step : -step)) / step).rounded() * step
            bpms[index] = min(max(next, HRZones.minBpmEdge), max(HRZones.minBpmEdge, maxHR - HRZones.minBpmGap))
        }
    }

    private func valueLabel(index: Int, zone: HRZone) -> String {
        switch mode {
        case .auto:
            return HRZoneEditorSheet.percentText(zone.lowerPct)
        case .percent:
            guard percents.indices.contains(index) else { return "—" }
            return HRZoneEditorSheet.percentText(percents[index] / 100.0)
        case .bpm:
            guard bpms.indices.contains(index) else { return "—" }
            return String(format: "%.0f", bpms[index].rounded())
        }
    }

    private func secondaryLabel(_ zone: HRZone) -> String {
        mode == .bpm ? percentRange(zone) : bpmRange(zone)
    }

    private func percentRange(_ zone: HRZone) -> String {
        String(localized: "\(HRZoneEditorSheet.percentText(zone.lowerPct))–\(HRZoneEditorSheet.percentText(zone.upperPct)) % of max")
    }

    private func bpmRange(_ zone: HRZone) -> String {
        let upper = zone.number == 5 ? zone.upper.rounded() : (zone.upper.rounded() - 1)
        return String(localized: "\(Int(zone.lower.rounded()))–\(Int(upper)) bpm")
    }

    private func rowAccessibilityLabel(index: Int, zone: HRZone) -> String {
        mode == .bpm
            ? String(localized: "Zone \(zone.number) starts at \(valueLabel(index: index, zone: zone)) bpm, \(percentRange(zone))")
            : String(localized: "Zone \(zone.number) starts at \(valueLabel(index: index, zone: zone)) percent of maximum, \(bpmRange(zone))")
    }

    private var validationMessage: String {
        mode == .bpm
            ? String(localized: "Each zone has to start above the one before it, and Zone 5 has to start below your maximum of \(profile.hrMax) bpm.")
            : String(localized: "Each zone has to start above the one before it. Adjust the bands so they rise in order.")
    }
}

// MARK: - Steps calibration

struct KernStepsCalibrationSheet: View {
    let repo: Repository
    let onClose: () -> Void
    @EnvironmentObject var profile: ProfileStore

    @State private var comparison: [StepsComparisonRow] = []
    @State private var sampleMotion: Double?
    @State private var draftManual: Double = 0
    @State private var didLoad = false

    private var strapHasNoMotion: Bool { !profile.stepsHasBankedMotion }

    @AppStorage("selectedWhoopModel") private var selectedWhoopModelRaw = WhoopModel.whoop4.rawValue
    @AppStorage(PuffinExperiment.deepDataKey) private var deepDataEnabled = false
    private var is5MG: Bool { selectedWhoopModelRaw == WhoopModel.whoop5mg.rawValue }

    private var sliderMax: Double {
        max(profile.stepsCalibrationCoefficient, profile.stepsManualCoefficient, 50) * 2
    }

    var body: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: String(localized: "Calibrate your steps"),
                                subtitle: is5MG ? String(localized: "Gen 5 strap · motion → steps")
                                                : String(localized: "Gen 4 strap · motion → steps"))
                explainerCard
                if strapHasNoMotion { noMotionNote }
                currentFitCard
                comparisonCard
                manualAdjustCard
            }
            .navigationTitle("Steps estimate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { Text(verbatim: "") }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onClose).foregroundStyle(Statement.accent)
                }
            }
        }
        .tint(Statement.accent)
        .environment(\.colorScheme, .dark)
        .presentationDetents([.large])
        .presentationBackground(Statement.ground)
        .task { await loadIfNeeded() }
    }

    // MARK: Cards

    private var explainerCard: some View {
        StatementCard {
            StatementCardTitle(title: String(localized: "How this works"))
            Text(is5MG
                 ? String(localized: "Kern estimates your steps from your strap's stored motion, calibrated to your phone's step count. It's an estimate, not a hardware step counter; normal Gen 5 history sync supplies the motion data.")
                 : String(localized: "Kern estimates your steps from your strap's motion, calibrated to your phone's step count. It's an estimate, not a step counter. A Gen 4 strap doesn't transmit steps."))
                .font(.kern(.subheadline)).foregroundStyle(Statement.body)
                .fixedSize(horizontal: false, vertical: true)
            Text("On the days your phone also counted steps, Kern learns how much your motion maps to steps, then applies that to the strap-only days. The more matching days it has, the more it trusts the estimate.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
        }
    }

    private var noMotionNote: some View {
        StatementCard {
            HStack(spacing: 8) {
                Image(systemName: "antenna.radiowaves.left.and.right.slash").foregroundStyle(Statement.energy)
                Text("No motion synced yet").font(.kern(.headline)).foregroundStyle(Statement.text)
            }
            .padding(.bottom, 8)
            Text(noMotionLead)
                .font(.kern(.subheadline)).foregroundStyle(Statement.body)
                .fixedSize(horizontal: false, vertical: true)
            Text(noMotionAction)
                .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
        }
    }

    private var noMotionLead: String {
        if is5MG {
            return String(localized: "We're not seeing motion from your Gen 5 strap yet. Keep Kern connected and let strap history finish syncing; the experimental R22 flags are not required. Account or Apple Health imports do not contain the raw strap motion this estimate needs.")
        }
        return String(localized: "We're not seeing any motion from your strap yet. Steps are estimated from your strap's banked motion history, so your strap needs to sync that history before Kern has anything to count.")
    }

    private var noMotionAction: String {
        if is5MG && !deepDataEnabled {
            return String(localized: "Open Kern near the strap and let Gen 5 history finish syncing. The step estimate and calibration fill in once enough stored motion has arrived; the legacy R22 experiment is not required.")
        }
        if is5MG {
            return String(localized: "Deep data is on: open Kern near your strap and let it sync its motion history (a full first-run sync can take a while). Once a day or two of motion lands, your step estimate and the calibration below fill in.")
        }
        return String(localized: "Open Kern near your strap and let it catch up (a full history sync can take a while on first run). Once a day or two of motion lands, your step estimate and the calibration below will start to fill in.")
    }

    private var currentFitCard: some View {
        StatementCard {
            StatementCardTitle(title: String(localized: "Current calibration"))
            if profile.stepsCalibrationCoefficient > 0 || profile.stepsManualCoefficient > 0 {
                let coeff = profile.stepsManualCoefficient > 0
                    ? profile.stepsManualCoefficient : profile.stepsCalibrationCoefficient
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(String(format: "%.1f", coeff))
                        .font(.kern(size: 30, .medium)).monospacedDigit()
                        .foregroundStyle(Statement.accent)
                    Text("steps per motion unit").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                }
                .padding(.bottom, 6)
                if profile.stepsManualCoefficient > 0 {
                    statLine(String(localized: "Source"), String(localized: "Manual (you set this by hand)"))
                } else {
                    statLine(String(localized: "Fitted from"),
                             profile.stepsCalibrationSampleDays == 1
                                 ? String(localized: "1 day your phone also counted")
                                 : String(localized: "\(profile.stepsCalibrationSampleDays) days your phone also counted"))
                    statLine(String(localized: "Confidence"), "\(StepsCalibrationFormat.confidenceLabel(profile.stepsCalibrationConfidence)) · \(Int((profile.stepsCalibrationConfidence * 100).rounded()))%")
                }
            } else {
                Text("Not calibrated yet").font(.kern(.body, .semibold)).foregroundStyle(Statement.text)
                // As the original: the countdown only when phone-step days are what is missing.
                if !strapHasNoMotion {
                    Text(StepsEstimateEngine.CalibrationStatus
                        .needsMoreDays(have: profile.stepsCalibrationSampleDays,
                                       need: StepsEstimateEngine.minCalibrationDays)
                        .headline)
                        .font(.kern(.body, .semibold)).foregroundStyle(Statement.accent)
                        .padding(.top, 4)
                    Text("These are the days where your phone also counted steps, so Kern can learn how your motion maps to steps. Or set the coefficient manually below.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                }
            }
        }
    }

    private var comparisonCard: some View {
        StatementCard {
            StatementCardTitle(title: String(localized: "Estimated vs your phone"))
            if comparison.isEmpty {
                Text("No days yet where both Kern and your phone counted steps. Once your phone logs a few days alongside the strap, they'll appear here so you can see how close the estimate is.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack {
                    Text("Day").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Est.").frame(width: 64, alignment: .trailing)
                    Text("Phone").frame(width: 64, alignment: .trailing)
                    Text(verbatim: "Δ").frame(width: 52, alignment: .trailing)
                }
                .font(.kern(.caption)).foregroundStyle(Statement.faint)
                .padding(.bottom, 6)
                ForEach(comparison) { row in
                    StatementRule()
                    HStack {
                        Text(Self.shortDay(row.day)).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(Self.grouped(row.estimated)).font(.kern(.footnote)).monospacedDigit()
                            .foregroundStyle(Statement.text).frame(width: 64, alignment: .trailing)
                        Text(Self.grouped(row.actual)).font(.kern(.footnote)).monospacedDigit()
                            .foregroundStyle(Statement.text).frame(width: 64, alignment: .trailing)
                        Text(verbatim: UnitFormatter.signedPercent(row.errorPct)).font(.kern(.footnote)).monospacedDigit()
                            .foregroundStyle(abs(row.errorPct) <= 15 ? Statement.vitals : Statement.energy)
                            .frame(width: 52, alignment: .trailing)
                    }
                    .padding(.vertical, 8)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(Self.shortDay(row.day)): estimated \(row.estimated) steps, phone \(row.actual) steps, \(Int(row.errorPct.rounded())) percent difference")
                }
                Text("These days are excluded from the estimate (your phone's real count is shown instead). They're here only so you can judge the estimate's accuracy.")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
        }
    }

    private var manualAdjustCard: some View {
        StatementCard {
            StatementCardTitle(title: String(localized: "Adjust manually"))
            Text("Override the automatic fit with your own steps-per-motion value. Useful if your phone has no step history to learn from, or the estimate runs consistently high or low. Set it back to auto by dragging to the far left.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(draftManual > 0 ? String(format: "%.1f", draftManual) : String(localized: "Auto"))
                    .font(.kern(size: 24, .medium)).monospacedDigit()
                    .foregroundStyle(draftManual > 0 ? Statement.accent : Statement.dim)
                Text(draftManual > 0 ? "steps / motion unit" : "fit from your phone")
                    .font(.kern(.footnote)).foregroundStyle(Statement.faint)
                Spacer()
            }
            .padding(.top, 10)
            Slider(value: $draftManual, in: 0...sliderMax, step: 0.5) {
                Text("Manual steps coefficient")
            } minimumValueLabel: {
                Text("Auto").font(.kern(.caption)).foregroundStyle(Statement.faint)
            } maximumValueLabel: {
                Text("High").font(.kern(.caption)).foregroundStyle(Statement.faint)
            } onEditingChanged: { editing in
                // Commit on release; a tiny drag snaps back to 0 (auto), as the original does.
                if !editing { profile.stepsManualCoefficient = draftManual < 0.5 ? 0 : draftManual }
            }
            .tint(Statement.accent)
            .accessibilityValue(draftManual > 0
                                ? "\(String(format: "%.1f", draftManual)) steps per motion unit"
                                : "Automatic")
            if let motion = sampleMotion {
                let effective = draftManual > 0 ? draftManual : profile.stepsCalibrationCoefficient
                if effective > 0 {
                    let preview = Int((motion * effective).rounded())
                    statLine(String(localized: "A typical recent day"),
                             draftManual > 0
                                 ? String(localized: "≈ \(Self.grouped(preview)) steps at this setting")
                                 : String(localized: "≈ \(Self.grouped(preview)) steps (auto)"))
                }
            }
            if draftManual > 0 {
                Text("Takes effect on the next analytics pass (after the next sync).")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim)
                    .padding(.top, 4)
            }
        }
    }

    private func statLine(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.kern(.footnote)).foregroundStyle(Statement.faint)
            Spacer(minLength: 12)
            Text(value).font(.kern(.footnote)).foregroundStyle(Statement.body)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 3)
    }

    // MARK: Data (the original's reconstruction, unchanged)

    private func loadIfNeeded() async {
        guard !didLoad else { return }
        didLoad = true
        draftManual = profile.stepsManualCoefficient

        let coeff = profile.stepsManualCoefficient > 0
            ? profile.stepsManualCoefficient : profile.stepsCalibrationCoefficient

        let appleRows = await repo.appleDailyRows()
        let phoneDays = appleRows
            .compactMap { row -> (day: String, steps: Int)? in
                guard let s = row.steps, s > 0 else { return nil }
                return (row.day, s)
            }
            .sorted { $0.day > $1.day }

        guard coeff > 0 else { return }
        let cal = StepsEstimateEngine.Calibration(coefficient: coeff,
                                                  sampleDays: profile.stepsCalibrationSampleDays,
                                                  confidence: profile.stepsCalibrationConfidence,
                                                  manual: profile.stepsManualCoefficient > 0)
        let dayParser = DateFormatter(); dayParser.locale = Locale(identifier: "en_US_POSIX"); dayParser.dateFormat = "yyyy-MM-dd"
        let calendar = Calendar.current
        var rows: [StepsComparisonRow] = []
        var motions: [Double] = []
        for entry in phoneDays.prefix(10) {
            guard let dayDate = dayParser.date(from: entry.day) else { continue }
            let mid = Int(calendar.startOfDay(for: dayDate).timeIntervalSince1970)
            let grav = await repo.gravitySamplesUnion(from: mid, to: mid + 86_400 - 1)
            let motion = StepsEstimateEngine.dayMotionIntensity(grav)
            guard motion > 0, let est = StepsEstimateEngine.estimate(motion: motion, calibration: cal) else { continue }
            motions.append(motion)
            rows.append(StepsComparisonRow(day: entry.day, estimated: est, actual: entry.steps))
            if rows.count >= 7 { break }
        }
        comparison = rows
        if !motions.isEmpty {
            let s = motions.sorted()
            sampleMotion = s[s.count / 2]
        }
    }

    private static func grouped(_ n: Int) -> String {
        let f = NumberFormatter(); f.numberStyle = .decimal
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    private static func shortDay(_ key: String) -> String {
        let inF = DateFormatter(); inF.locale = Locale(identifier: "en_US_POSIX"); inF.dateFormat = "yyyy-MM-dd"
        guard let d = inF.date(from: key) else { return key }
        let outF = DateFormatter(); outF.dateFormat = "EEE d MMM"
        return outF.string(from: d)
    }
}
