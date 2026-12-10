import SwiftUI
import StrandAnalytics

// LOCAL PATCH 216 (not upstream): Breathe as a Kern page. It replaces the original `BreathingView`
// (Strand/Screens/BreathingView.swift) wherever Kern opens it: the same three modes (Breathe, Resonance,
// Calm me), the same catalogue of rhythms and session lengths, the same per-phase strap buzz
// (`model.buzz(loops:gate:)` with `HapticPrefs.breathing`), the same opt-in audio pacer (`BreathTonePlayer`),
// the same live R-R RMSSD and its session outcome (stored under "breathe.lastOutcome"), the same
// `BiofeedbackController` for the resonance sweep and "Calm me", and the passive stress check-in card. Only
// the drawing is Kern's: the pacer is a ring that fills on the inhale in the sleep colours. Before a session
// the page is the choice of rhythm and length (as the original's new design); while one runs it is the
// pacer, the clock and the stop button. Nothing is stored that the original did not store.

struct KernBreathingView: View {
    var body: some View { KernBreathingContent() }
}

/// Holds the `BiofeedbackController`, built from the environment's model on first use (the original's
/// `ControllerBox`, which is private to its file).
@MainActor
private final class KernBreathControllerBox: ObservableObject {
    private var made: BiofeedbackController?
    func controller(model: AppModel, live: LiveState) -> BiofeedbackController {
        if let made { return made }
        let c = BiofeedbackController(model: model, live: live)
        made = c
        return c
    }
}

private struct KernBreathingContent: View {
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes (the smoothed heart rate, bond, wrist), not with
    // every packet (KernWatch).
    @StateObject private var modelWatch = KernWatched.modelValue { $0.bpm }
    private var model: AppModel { modelWatch.object }
    @StateObject private var liveWatch = KernWatched.live { [$0.bonded, $0.worn] }
    private var live: LiveState { liveWatch.object }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @StateObject private var controllerBox = KernBreathControllerBox()
    @StateObject private var fallbackNudge = StressNudgeCenter()
    @Environment(\.stressNudgeCenter) private var injectedNudge

    private var controller: BiofeedbackController { controllerBox.controller(model: model, live: live) }
    private var nudgeCenter: StressNudgeCenter { injectedNudge ?? fallbackNudge }

    // MARK: Mode, pace, length

    private enum Mode: Int, CaseIterable {
        case breathe, resonance, calm
        var label: String {
            switch self {
            case .breathe: return String(localized: "Breathe")
            case .resonance: return String(localized: "Resonance")
            case .calm: return String(localized: "Calm me")
            }
        }
    }
    @State private var mode: Mode = .breathe

    private enum PaceSelection: Hashable {
        case catalog(String)
        case resonance

        var label: String {
            switch self {
            case .catalog(let id):
                return String(localized: String.LocalizationValue(BreathProtocolCatalog.protocolById(id)?.title ?? id))
            case .resonance:
                return String(localized: "Resonance")
            }
        }
    }

    private enum SessionLength: Int, CaseIterable {
        case open, five, ten, fifteen
        var label: String {
            switch self {
            case .open: return String(localized: "Open")
            case .five: return String(localized: "5 min")
            case .ten: return String(localized: "10 min")
            case .fifteen: return String(localized: "15 min")
            }
        }
        var targetSeconds: Int? {
            switch self {
            case .open: return nil
            case .five: return 5 * 60
            case .ten: return 10 * 60
            case .fifteen: return 15 * 60
            }
        }
        static func from(recommendedMs: Int) -> SessionLength {
            switch recommendedMs {
            case ..<(7 * 60_000): return .five
            case ..<(12 * 60_000): return .ten
            default: return .fifteen
            }
        }
    }

    private enum Phase { case inhale, hold, exhale, textOnly }

    @State private var pace: PaceSelection = .catalog("coherence_5_5")
    @State private var sessionLength: SessionLength = .ten
    @State private var showAllPaces = false
    @State private var showEdu = false
    @State private var running = false

    @State private var orbProgress: CGFloat = 0
    @State private var phase: Phase = .inhale
    @State private var phaseLabel: String? = nil
    @State private var stageIndex = 0
    @State private var phaseDeadline: Date = .distantFuture
    @State private var sessionSeconds = 0
    @State private var breathCount = 0

    @State private var rrBuffer: [Int] = []
    @State private var rmssd: Double? = nil
    @State private var baselineRmssd: Double? = nil
    @State private var sessionRmssdSum: Double = 0
    @State private var sessionRmssdCount = 0
    @State private var sessionRmssdPeak: Double = 0
    @State private var endedOutcome: String? = nil

    @AppStorage("breathe.lastOutcome") private var lastStoredOutcome = ""
    @AppStorage("breathe.audioCues") private var audioCues = false
    @StateObject private var tonePlayer = BreathTonePlayer()

    private let phaseTimer = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()
    private let secondTimer = Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()
    private let rrWindow = 30
    private let reducedSteadyOrb: CGFloat = 0.5

    private var lockedBpm: Double? { BiofeedbackPrefs.lockedPace }

    private var selectedProtocol: BreathProtocol? {
        if case .catalog(let id) = pace { return BreathProtocolCatalog.protocolById(id) }
        return nil
    }

    private var isGuided: Bool { selectedProtocol?.mode == .guided }

    private var selectedBpm: Double {
        if case .resonance = pace { return lockedBpm ?? ResonanceEngine.fallbackBpm }
        guard let proto = selectedProtocol, proto.cycleDurationMs > 0 else { return 0 }
        return 60_000.0 / Double(proto.cycleDurationMs)
    }

    private var selectedTagline: String {
        if case .resonance = pace {
            return String(localized: "Your locked pace · \(UnitFormatter.localizedMark(String(format: "%.1f", lockedBpm ?? ResonanceEngine.fallbackBpm))) br/min")
        }
        return String(localized: String.LocalizationValue(selectedProtocol?.subtitle ?? ""))
    }

    private var modeIndex: Binding<Int> {
        Binding(get: { mode.rawValue }, set: { mode = Mode(rawValue: $0) ?? .breathe })
    }

    private var lengthIndex: Binding<Int> {
        Binding(get: { sessionLength.rawValue }, set: { sessionLength = SessionLength(rawValue: $0) ?? .ten })
    }

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Breathe", subtitle: "Paced by the strap's buzz, with your HRV as you go")
            KernSegment(labels: Mode.allCases.map(\.label), selection: modeIndex, fill: true)
                .accessibilityLabel("Breathe mode")
            KernStressCheckInCard(center: nudgeCenter) { startOneMinuteCue() }
            switch mode {
            case .breathe: breatheMode
            case .resonance: KernResonanceMode(controller: controller, live: live, lockedBpm: lockedBpm)
            case .calm: KernCalmMode(controller: controller, live: live, model: model)
            }
        }
        .kernPage("Breathe")
        .onReceive(phaseTimer) { now in
            guard running else { return }
            advance(now: now)
        }
        .onReceive(secondTimer) { _ in
            guard running else { return }
            sessionSeconds += 1
            if let target = sessionLength.targetSeconds, sessionSeconds >= target { stop() }
        }
        .onRRPackets(live) { rr in ingest(rr) }
        .onChange(of: pace) { _, newPace in
            if running { stop() }
            if case .catalog(let id) = newPace, let proto = BreathProtocolCatalog.protocolById(id) {
                sessionLength = SessionLength.from(recommendedMs: proto.recommendedDurationMs)
            }
        }
        .onChange(of: mode) { _, _ in
            if running { stop() }
            controller.stop()
        }
        .onChange(of: audioCues) { _, on in
            on ? tonePlayer.activate() : tonePlayer.deactivate()
        }
        .sheet(isPresented: $showEdu) { eduSheet }
        .onAppear {
            model.startRealtimeHR()
            _ = controller
            if audioCues { tonePlayer.activate() }
        }
        .onDisappear { model.stopRealtimeHR(); stop(); controller.stop(); tonePlayer.deactivate() }
    }

    // MARK: - Breathe mode

    @ViewBuilder private var breatheMode: some View {
        if running {
            sessionCard
            HStack(spacing: 10) {
                Button { stop() } label: { Label("Stop session", systemImage: "stop.fill") }
                    .buttonStyle(KernButtonStyle(tint: Statement.heart))
                Button { model.buzz(loops: 1) } label: { Label("Test buzz", systemImage: "waveform.path") }
                    .buttonStyle(KernButtonStyle(kind: .secondary))
                    .disabled(!live.bonded)
                    .frame(maxWidth: 150)
            }
        } else {
            KernIdleBreathOrb()
            rhythmCard
            setupCard
            Button { start() } label: { Label("Start session", systemImage: "play.fill") }
                .buttonStyle(KernButtonStyle())
        }
        if let line = outcomeLine { outcomeCard(line) }
        readouts
        coherenceCard
        if !live.bonded {
            kernBreathHint("Connect your strap for haptic guidance. You'll feel one pulse on the inhale, two on the exhale, so you can breathe with your eyes closed.")
        }
    }

    private var availablePaces: [PaceSelection] {
        var items = BreathProtocolCatalog.pickerProtocols.map { PaceSelection.catalog($0.id) }
        if lockedBpm != nil { items.append(.resonance) }
        return items
    }

    private var visiblePaces: [PaceSelection] {
        guard !showAllPaces else { return availablePaces }
        var items = Array(availablePaces.prefix(4))
        if !items.contains(pace) { items.append(pace) }
        return items
    }

    private var rhythmCard: some View {
        StatementCard {
            HStack {
                StatementCardTitle(title: "Pick a rhythm")
                Spacer()
                Button { showEdu = true } label: {
                    Image(systemName: "info.circle").font(.system(size: 14, weight: .semibold)).foregroundStyle(Statement.dim)
                }
                .buttonStyle(.kernPlain)
                .kernReach()
                .accessibilityLabel("Protocol info")
                .padding(.bottom, 8)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(visiblePaces, id: \.self) { item in
                    let on = item == pace
                    Button { pace = item } label: {
                        Text(item.label)
                            .font(.kern(.subheadline, .semibold))
                            .foregroundStyle(on ? Statement.ground : Statement.text)
                            .lineLimit(1).minimumScaleFactor(0.75)
                            .padding(.horizontal, 10)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(on ? Statement.accent : Statement.raised,
                                        in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.kernPlain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            if availablePaces.count > visiblePaces.count || showAllPaces {
                Button { withAnimation(.snappy) { showAllPaces.toggle() } } label: {
                    Text(showAllPaces ? "Show less" : "Show all")
                        .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.accent)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.kernPlain)
            }
            Text(selectedTagline).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
        }
    }

    private var setupCard: some View {
        StatementCard {
            Text("Session length").font(.kern(.caption)).foregroundStyle(Statement.dim)
            KernSegment(labels: SessionLength.allCases.map(\.label), selection: lengthIndex, fill: true)
                .padding(.vertical, 4)
            StatementRule().padding(.top, 8)
            KernSettingsToggle(title: "Audio cues", detail: "Soft tone on each phase · respects silent mode", isOn: $audioCues)
            if live.bonded {
                StatementRule()
                Button { model.buzz(loops: 1) } label: {
                    KernRow(label: "Test buzz") {
                        Image(systemName: "waveform.path").foregroundStyle(Statement.dim)
                    }
                    .frame(minHeight: 44)
                }
                .buttonStyle(.kernPlain)
            }
        }
    }

    /// The running session: the clock and the breaths, the pacer, the phase.
    private var sessionCard: some View {
        StatementCard(lifted: true) {
            HStack(alignment: .firstTextBaseline) {
                HStack(spacing: 6) {
                    Circle().fill(Statement.good).frame(width: 7, height: 7)
                    Text("Session live").font(.kern(.footnote, .semibold))
                    Text("·").foregroundStyle(Statement.faint)
                    Text(live.bonded ? "Haptics on" : "Visual only").font(.kern(.footnote))
                        .foregroundStyle(live.bonded ? Statement.dim : Statement.energy)
                }
                Spacer()
                Group {
                    if let target = sessionLength.targetSeconds {
                        Text("\(timeString(sessionSeconds)) / \(timeString(target))")
                    } else {
                        Text(timeString(sessionSeconds))
                    }
                }
                .font(.kern(.footnote, .semibold)).monospacedDigit()
            }
            HStack {
                Text(pace.label).font(.kern(.subheadline, .semibold))
                Button { showEdu = true } label: {
                    Image(systemName: "info.circle").font(.system(size: 12, weight: .semibold)).foregroundStyle(Statement.dim)
                }
                .buttonStyle(.kernPlain).kernReach()
                .accessibilityLabel("Protocol info")
                Spacer()
                Text(selectedBpm > 0 ? String(localized: "\(UnitFormatter.localizedMark(String(format: "%.1f", selectedBpm))) br/min")
                                     : (isGuided ? String(localized: "Guided") : ""))
                    .font(.kern(.caption)).monospacedDigit().foregroundStyle(Statement.dim)
                Text("· \(breathCount) breaths").font(.kern(.caption)).monospacedDigit().foregroundStyle(Statement.dim)
            }
            .padding(.top, 10)
            pacer
                .frame(height: 300)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            Text(phaseWord)
                .font(.kern(.title3, .medium)).foregroundStyle(KernSoft.sleep[0])
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
                .animation(.easeInOut(duration: 0.2), value: phaseWord)
            StatementRule().padding(.top, 12)
            KernSettingsToggle(title: "Audio cues", detail: "Soft tone on each phase · respects silent mode", isOn: $audioCues)
        }
    }

    /// The pacer: a ring track with a disc that widens on the inhale and narrows on the exhale, the live heart
    /// rate in its middle. Reduce Motion parks the disc at a steady size; the phase word and the buzz carry it.
    private var pacer: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            let scale = 0.5 + 0.5 * orbProgress
            ZStack {
                Circle().stroke(Statement.raised, lineWidth: 10).frame(width: d - 10, height: d - 10)
                Circle()
                    .fill(RadialGradient(colors: [KernSoft.sleep[0].opacity(0.55), KernSoft.sleep[1].opacity(0.16)],
                                         center: .center, startRadius: 0, endRadius: d / 2))
                    .overlay(Circle().strokeBorder(LinearGradient(colors: KernSoft.sleep, startPoint: .topLeading,
                                                                  endPoint: .bottomTrailing), lineWidth: 3))
                    .frame(width: d - 30, height: d - 30)
                    .scaleEffect(scale)
                    .accessibilityHidden(true)
                VStack(spacing: 0) {
                    Text(model.bpm.map { "\($0)" } ?? "—")
                        .font(.kern(size: 44, .medium)).monospacedDigit()
                        .contentTransition(.numericText())
                    Text("bpm").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                }
                .allowsHitTesting(false)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private var phaseWord: String {
        if let phaseLabel, !phaseLabel.isEmpty { return String(localized: String.LocalizationValue(phaseLabel)) }
        switch phase {
        case .inhale: return String(localized: "Breathe in…")
        case .hold: return String(localized: "Hold…")
        case .exhale: return String(localized: "Breathe out…")
        case .textOnly: return String(localized: "Follow the cue…")
        }
    }

    // MARK: - Outcome, readouts, coherence

    private var outcomeLine: String? {
        if running { return nil }
        if let endedOutcome {
            return endedOutcome == "—" ? String(localized: "No RMSSD · not enough R-R data")
                                       : String(localized: "RMSSD \(endedOutcome)")
        }
        if !lastStoredOutcome.isEmpty { return String(localized: "Last session: \(lastStoredOutcome)") }
        return nil
    }

    private func outcomeCard(_ line: String) -> some View {
        StatementCard {
            HStack(spacing: 10) {
                Image(systemName: "wind").font(.system(size: 14, weight: .semibold)).foregroundStyle(KernSoft.sleep[0])
                    .accessibilityHidden(true)
                Text(line).font(.kern(.footnote)).foregroundStyle(Statement.body)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if let chip = outcomeTrend {
                    Text(chip.text).font(.kern(.caption, .semibold)).monospacedDigit().foregroundStyle(chip.color)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(chip.color.opacity(0.16), in: Capsule())
                }
            }
        }
    }

    private var outcomeTrend: (text: String, color: Color)? {
        guard let source = endedOutcome ?? (lastStoredOutcome.isEmpty ? nil : lastStoredOutcome), source != "—",
              let pctRange = source.range(of: "%") else { return nil }
        let head = source[source.startIndex..<pctRange.lowerBound].replacingOccurrences(of: "+", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard let pct = Int(head) else { return nil }
        return ("\(pct >= 0 ? "+" : "−")\(abs(pct))% HRV", pct >= 0 ? Statement.good : Statement.dim)
    }

    private var readouts: some View {
        VStack(spacing: 12) {
            KernTileRow {
                KernTile(label: "Heart rate", icon: "heart.fill", tint: Statement.heart,
                         value: model.bpm.map { "\($0)" } ?? "—", unit: "bpm",
                         note: live.worn ? String(localized: "Live") : String(localized: "Strap not worn"))
                KernTile(label: "HRV", icon: "waveform.path.ecg", tint: Statement.vitals,
                         value: rmssd.map { String(format: "%.0f", $0) } ?? "—", unit: "ms",
                         note: rrBuffer.isEmpty ? String(localized: "Waiting for R-R") : String(localized: "Last \(rrBuffer.count) beats"))
            }
            KernTileRow {
                KernTile(label: "Pace", icon: "wind", tint: KernSoft.sleep[0],
                         value: selectedBpm > 0 ? UnitFormatter.localizedMark(String(format: "%.1f", selectedBpm)) : "—",
                         unit: "br/min", note: paceCaption)
                Color.clear.frame(maxWidth: .infinity)
            }
        }
    }

    private var paceCaption: String {
        if case .resonance = pace {
            let cycle = 60.0 / (lockedBpm ?? ResonanceEngine.fallbackBpm)
            let inn = cycle * BreathPacer.defaultInhaleFraction
            let out = cycle * (1 - BreathPacer.defaultInhaleFraction)
            return String(format: "%.0f / %.0fs", inn, out)
        }
        guard let proto = selectedProtocol, !proto.stages.isEmpty else {
            return isGuided ? String(localized: "Guided timer") : "—"
        }
        return proto.stages.map { String(format: "%.1f", Double($0.durationMs) / 1000.0) }.joined(separator: " · ") + "s"
    }

    private var coherenceCard: some View {
        StatementCard {
            HStack {
                StatementCardTitle(title: "Coherence estimate")
                Spacer()
                Text(coherenceLabel).font(.kern(.caption, .semibold)).foregroundStyle(coherenceColor).padding(.bottom, 8)
            }
            KernBar(fraction: coherenceFraction, color: KernSoft.sleep[1], height: 8)
                .accessibilityLabel("Coherence estimate")
                .accessibilityValue("\(Int(coherenceFraction * 100)) percent")
            Text("Estimate only: a higher RMSSD while paced usually means your parasympathetic \"rest\" branch is engaging. It is not a clinical reading; trends over a session matter more than any single number.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
        }
    }

    private var coherenceFraction: Double {
        guard let r = rmssd else { return 0 }
        return min(max(r / 120.0, 0), 1)
    }

    private var coherenceLabel: String {
        guard let r = rmssd else { return String(localized: "No data") }
        switch r {
        case ..<20: return String(localized: "Building")
        case ..<45: return String(localized: "Settling")
        case ..<80: return String(localized: "Coherent")
        default: return String(localized: "Deep calm")
        }
    }

    private var coherenceColor: Color {
        guard let r = rmssd else { return Statement.dim }
        switch r {
        case ..<20: return Statement.energy
        case ..<45: return Statement.dim
        default: return Statement.good
        }
    }

    // MARK: - About this pace

    private var eduSheet: some View {
        NavigationStack {
            StatementScreen {
                StatementHeader(title: "About this pace", subtitle: "")
                KernBreathShapes()
                StatementCard {
                    VStack(alignment: .leading, spacing: 12) {
                        if let proto = selectedProtocol {
                            Text(String(localized: String.LocalizationValue(proto.title))).font(.kern(.title3, .semibold))
                            Text(String(localized: String.LocalizationValue(proto.subtitle))).font(.kern(.subheadline))
                                .foregroundStyle(Statement.dim)
                            if proto.category == .presence {
                                Text(String(localized: String.LocalizationValue(BreathProtocolCatalog.presenceIntroTitle)))
                                    .font(.kern(.headline))
                                Text(String(localized: String.LocalizationValue(BreathProtocolCatalog.presenceIntroBody)))
                                    .font(.kern(.body)).foregroundStyle(Statement.body)
                            }
                            Text(String(localized: String.LocalizationValue(proto.edu))).font(.kern(.body)).foregroundStyle(Statement.body)
                            if let hint = proto.sessionHint {
                                Text(String(localized: String.LocalizationValue(hint))).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                            }
                            if let caution = proto.caution {
                                Text(String(localized: String.LocalizationValue(caution))).font(.kern(.footnote)).foregroundStyle(Statement.energy)
                            }
                        } else {
                            Text("Your locked resonance pace from the Resonance sweep.").font(.kern(.body))
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 4)
                }
                KernSettingsNote(text: String(localized: "Estimate only, not medical advice. Stop if you feel unwell."))
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showEdu = false }.foregroundStyle(Statement.accent)
                }
            }
        }
        .environment(\.colorScheme, .dark)
    }

    // MARK: - Session (the original's own logic, unchanged)

    private func startOneMinuteCue() {
        if running { stop() }
        let bpm = BiofeedbackPrefs.checkInLockedPace(useResonance: BiofeedbackPrefs.useResonancePace,
                                                     locked: lockedBpm) ?? ResonanceEngine.fallbackBpm
        let cycles = max(1, Int((60.0 * bpm / 60.0).rounded()))
        controller.startResonanceSession(bpm: bpm, cycles: cycles)
    }

    private func start() {
        running = true
        ScreenIdle.keepAwake(true)
        sessionSeconds = 0
        breathCount = 0
        stageIndex = 0
        phaseLabel = nil
        endedOutcome = nil
        baselineRmssd = rmssd
        sessionRmssdSum = 0
        sessionRmssdCount = 0
        sessionRmssdPeak = 0
        if isGuided {
            phase = .textOnly
            phaseLabel = selectedProtocol?.title
            phaseDeadline = .distantFuture
            if !reduceMotion { orbProgress = reducedSteadyOrb }
        } else {
            armCurrentStage(from: Date(), buzz: true)
        }
    }

    private func stop() {
        let wasRunning = running
        running = false
        ScreenIdle.keepAwake(false)
        phaseDeadline = .distantFuture
        phaseLabel = nil
        // #769: halt any pattern the strap is in the middle of, only when this trainer was buzzing.
        if wasRunning { model.stopHaptics() }
        if wasRunning { captureOutcome() }
        if reduceMotion {
            orbProgress = 0
        } else {
            withAnimation(.easeInOut(duration: 0.8)) { orbProgress = 0 }
        }
    }

    private func captureOutcome() {
        guard sessionSeconds >= 120 else { return }
        guard let base = baselineRmssd, base > 0, sessionRmssdCount > 0 else {
            endedOutcome = "—"
            return
        }
        let mean = sessionRmssdSum / Double(sessionRmssdCount)
        let pct = Int(((mean - base) / base * 100).rounded())
        let pctStr = String(format: "%+d%%", pct)
        let peakStr = String(format: "%.0f", sessionRmssdPeak)
        let core = String(localized: "\(pctStr) vs start · peak \(peakStr) ms")
        endedOutcome = core
        lastStoredOutcome = core
    }

    private func currentStages() -> [BreathStage] {
        if case .resonance = pace {
            let bpm = lockedBpm ?? ResonanceEngine.fallbackBpm
            let cycleMs = Int((60_000.0 / bpm).rounded())
            let inhaleMs = Int((Double(cycleMs) * BreathPacer.defaultInhaleFraction).rounded())
            return [BreathStage(type: .inhale, durationMs: inhaleMs),
                    BreathStage(type: .exhale, durationMs: max(1, cycleMs - inhaleMs))]
        }
        return selectedProtocol?.stages.filter { $0.durationMs > 0 } ?? []
    }

    private func armCurrentStage(from now: Date, buzz: Bool) {
        let stages = currentStages()
        guard !stages.isEmpty else { return }
        let stage = stages[stageIndex % stages.count]
        let mapped: Phase
        switch stage.type {
        case .inhale: mapped = .inhale
        case .hold: mapped = .hold
        case .exhale: mapped = .exhale
        case .textOnly: mapped = .textOnly
        }
        phase = mapped
        phaseLabel = stage.label
        let duration = Double(stage.durationMs) / 1000.0
        phaseDeadline = now.addingTimeInterval(duration)

        if reduceMotion {
            orbProgress = reducedSteadyOrb
        } else {
            withAnimation(.easeInOut(duration: duration)) {
                switch mapped {
                case .inhale: orbProgress = 1.0
                case .exhale: orbProgress = 0.0
                case .hold, .textOnly: break
                }
            }
        }

        if buzz {
            let loops = BreathProtocolPlayer.loops(for: stage.type)
            if loops > 0 { model.buzz(loops: UInt8(clamping: loops), gate: HapticPrefs.breathing) }
            if audioCues {
                switch mapped {
                case .inhale: tonePlayer.play(.inhale)
                case .exhale: tonePlayer.play(.exhale)
                case .hold, .textOnly: break
                }
            }
        }
    }

    private func advance(now: Date) {
        guard !isGuided, now >= phaseDeadline else { return }
        let stages = currentStages()
        guard !stages.isEmpty else { return }
        let completed = stages[stageIndex % stages.count]
        stageIndex += 1
        if completed.type == .exhale { breathCount += 1 }
        armCurrentStage(from: now, buzz: true)
    }

    private func ingest(_ rr: [Int]) {
        guard !rr.isEmpty else { return }
        rrBuffer.append(contentsOf: rr)
        if rrBuffer.count > rrWindow { rrBuffer.removeFirst(rrBuffer.count - rrWindow) }
        rmssd = computeRMSSD(rrBuffer)
        if running, let r = rmssd {
            if baselineRmssd == nil && sessionSeconds <= 60 { baselineRmssd = r }
            sessionRmssdSum += r
            sessionRmssdCount += 1
            sessionRmssdPeak = max(sessionRmssdPeak, r)
        }
    }

    private func computeRMSSD(_ intervals: [Int]) -> Double? {
        guard intervals.count >= 2 else { return nil }
        var sumSq = 0.0
        for i in 1..<intervals.count {
            let d = Double(intervals[i] - intervals[i - 1])
            sumSq += d * d
        }
        return (sumSq / Double(intervals.count - 1)).squareRoot()
    }

    private func timeString(_ total: Int) -> String { String(format: "%02d:%02d", total / 60, total % 60) }
}

// MARK: - Shared parts

/// A warning line for a page without a strap.
private func kernBreathHint(_ text: String) -> some View {
    HStack(alignment: .top, spacing: 10) {
        Image(systemName: "applewatch.radiowaves.left.and.right").foregroundStyle(Statement.energy)
            .accessibilityHidden(true)
        Text(text).font(.kern(.footnote)).foregroundStyle(Statement.body).fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
    }
    .padding(14)
    .background(Statement.energy.opacity(0.10), in: RoundedRectangle(cornerRadius: KernRadius.card, style: .continuous))
}

/// A small coloured state word with a dot, the Kern stand-in for the original's state pills.
private struct KernBreathPill: View {
    let text: String
    var color: Color = Statement.dim
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(.kern(.caption, .semibold)).foregroundStyle(color)
        }
        .padding(.bottom, 8)
    }
}

/// The calm breath before a session: rings in the sleep colours that swell and settle at the coherence pace.
private struct KernIdleBreathOrb: View {
    @State private var inhale = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Circle().fill(KernSoft.sleep[0].opacity(0.08 + Double(2 - i) * 0.05))
                    .frame(width: 92 + CGFloat(i) * 34, height: 92 + CGFloat(i) * 34)
                    .scaleEffect(inhale ? 1.08 + CGFloat(i) * 0.04 : 0.86)
            }
            Circle().fill(LinearGradient(colors: KernSoft.sleep, startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 92, height: 92)
                .scaleEffect(inhale ? 1.06 : 0.94)
            Image(systemName: "wind").font(.system(size: 32, weight: .semibold)).foregroundStyle(Statement.ground)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 180)
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 5.5).repeatForever(autoreverses: true)) { inhale = true }
        }
    }
}

/// The shape of a breath: the box (four equal sides) and the wave (one even swing), for the pace sheet.
private struct KernBreathShapes: View {
    var body: some View {
        StatementCard {
            HStack(spacing: 22) {
                VStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(KernSoft.sleep[1], style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .overlay {
                            ZStack {
                                Text("In").frame(maxHeight: .infinity, alignment: .top)
                                Text("Hold").frame(maxWidth: .infinity, alignment: .trailing)
                                Text("Out").frame(maxHeight: .infinity, alignment: .bottom)
                                Text("Hold").frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .font(.kern(.caption2, .semibold)).foregroundStyle(Statement.dim)
                            .padding(6)
                        }
                        .frame(width: 104, height: 104)
                    Text("Box").font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
                VStack(spacing: 8) {
                    Canvas { context, size in
                        var wave = Path()
                        let steps = 60
                        for i in 0...steps {
                            let x = size.width * CGFloat(i) / CGFloat(steps)
                            let y = size.height / 2 - sin(Double(i) / Double(steps) * 2 * .pi) * Double(size.height) * 0.38
                            if i == 0 { wave.move(to: CGPoint(x: x, y: y)) } else { wave.addLine(to: CGPoint(x: x, y: y)) }
                        }
                        context.stroke(wave, with: .linearGradient(Gradient(colors: KernSoft.sleep), startPoint: .zero,
                                                                   endPoint: CGPoint(x: size.width, y: 0)),
                                       style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    }
                    .frame(width: 130, height: 104)
                    Text("Wave").font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .accessibilityHidden(true)
        }
    }
}

/// The passive stress check-in (`StressCheckInCard`), in Kern's parts. Shown only while a nudge is pending.
private struct KernStressCheckInCard: View {
    @ObservedObject var center: StressNudgeCenter
    var onBreatheNow: () -> Void

    var body: some View {
        if let nudge = center.pending {
            StatementCard(lifted: true) {
                HStack {
                    StatementCardTitle(title: "Stress check-in")
                    Spacer()
                    KernBreathPill(text: String(localized: "Passive"))
                }
                Text("Your HRV dipped while you were still. Want a minute to breathe?")
                    .font(.kern(.subheadline)).fixedSize(horizontal: false, vertical: true)
                if let fast = nudge.fastRMSSD, let base = nudge.baselineRMSSD, base > 0 {
                    Text(String(format: String(localized: "RMSSD %.0f ms now vs your ~%.0f ms baseline (estimate from PPG-derived R-R)."),
                                fast, base))
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                }
                HStack(spacing: 8) {
                    Button { center.dismiss(); onBreatheNow() } label: { Label("Breathe now", systemImage: "wind") }
                        .buttonStyle(KernButtonStyle(compact: true))
                    Button("Not now") { center.dismiss() }
                        .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.text, compact: true))
                    Button("Turn off") { BiofeedbackPrefs.checkInEnabled = false; center.dismiss() }
                        .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.dim, compact: true))
                }
                .padding(.top, 12)
                Text("Relaxation guidance from your own numbers: not a health alert, and not a diagnosis. Trends matter more than any single number.")
                    .font(.kern(.caption)).foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
            }
            .transition(.opacity)
        }
    }
}

// MARK: - Resonance (the "find my pace" sweep and its result)

private struct KernResonanceMode: View {
    @ObservedObject var controller: BiofeedbackController
    @ObservedObject var live: LiveState
    let lockedBpm: Double?

    private var sweeping: Bool {
        if case .resonanceSweep = controller.session { return true }
        return false
    }

    var body: some View {
        StatementCard {
            HStack {
                StatementCardTitle(title: "Find your resonance pace")
                Spacer()
                KernBreathPill(text: live.bonded ? String(localized: "Haptics on") : String(localized: "Visual only"),
                               color: live.bonded ? Statement.good : Statement.energy)
            }
            Text("Everyone has a breathing pace (usually between 4.5 and 7 breaths a minute) where the heart's rhythm swings the most with each breath. We pace you through a few candidate paces, measure how your HRV responds, and lock the one that resonates best for you.")
                .font(.kern(.subheadline)).foregroundStyle(Statement.body).fixedSize(horizontal: false, vertical: true)
            Text("Estimate from PPG-derived R-R: relaxation guidance, not a clinical reading. Your pace drifts, so we date it and you can re-measure anytime.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
        }
        if sweeping {
            StatementCard(lifted: true) {
                HStack {
                    Text(controller.sweepLabel ?? String(localized: "Sweeping…")).font(.kern(.headline))
                    Spacer()
                    KernBreathPill(text: String(localized: "Live"), color: Statement.good)
                }
                KernBar(fraction: controller.sweepProgress, color: KernSoft.sleep[0], height: 8)
                    .accessibilityLabel("Sweep progress")
                    .accessibilityValue("\(Int(controller.sweepProgress * 100)) percent")
                    .padding(.vertical, 10)
                Button { controller.stop() } label: { Label("Stop sweep", systemImage: "stop.fill") }
                    .buttonStyle(KernButtonStyle(tint: Statement.heart))
            }
        } else {
            VStack(spacing: 10) {
                Button { controller.startSweep(quick: false) } label: { Label("Full sweep · ~13 min", systemImage: "waveform.path.ecg") }
                    .buttonStyle(KernButtonStyle())
                Button { controller.startSweep(quick: true) } label: { Label("Quick sweep · ~7 min", systemImage: "bolt") }
                    .buttonStyle(KernButtonStyle(kind: .secondary))
            }
            KernSettingsNote(text: String(localized: "Sit still and breathe with the buzz. You can stop anytime; a stopped sweep won't lock a pace."))
        }
        if let result = controller.lastSweep {
            resultCard(result)
        } else if let bpm = lockedBpm {
            StatementCard {
                HStack {
                    StatementCardTitle(title: "Your locked pace")
                    Spacer()
                    KernBreathPill(text: String(localized: "Locked"), color: Statement.good)
                }
                figure(bpm, size: 36)
                if let date = BiofeedbackPrefs.lockedPaceDate {
                    Text("Locked \(date.formatted(date: .abbreviated, time: .omitted)). Switch to Breathe to use it, or re-measure above.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                }
            }
        }
        if !live.bonded {
            kernBreathHint("Connect your strap for the felt cue. The sweep paces you with one buzz on the inhale, two on the exhale.")
        }
    }

    private func figure(_ bpm: Double, size: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(String(format: "%.1f", bpm)).font(.kern(size: size, .medium)).monospacedDigit().foregroundStyle(KernSoft.sleep[0])
            Text("br/min").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
        }
    }

    private func resultCard(_ result: ResonanceEngine.SweepResult) -> some View {
        StatementCard {
            HStack {
                StatementCardTitle(title: result.didLock ? "Your resonance pace" : "Couldn't lock today")
                Spacer()
                KernBreathPill(text: result.didLock ? String(localized: "Locked") : String(localized: "Fallback"),
                               color: result.didLock ? Statement.good : Statement.dim)
            }
            figure(result.lockedBpm, size: 40)
            if !result.didLock {
                Text("Not enough clean beat data to lock a pace today. Try again rested, sitting still with the strap snug. For now we'll pace you at 5.5 br/min (coherence).")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
            rsaCurve(result.scores).padding(.top, 12)
            if let date = BiofeedbackPrefs.lockedPaceDate, result.didLock {
                Text("Locked \(date.formatted(date: .abbreviated, time: .omitted)) · paces drift, re-measure anytime.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 10)
            }
        }
    }

    private func rsaCurve(_ scores: [ResonanceEngine.PaceScore]) -> some View {
        let maxRsa = scores.compactMap(\.rsaAmplitude).max() ?? 1
        return VStack(alignment: .leading, spacing: 8) {
            Text("RSA response by pace").font(.kern(.caption, .semibold)).foregroundStyle(Statement.dim)
            ForEach(scores, id: \.bpm) { s in
                HStack(spacing: 8) {
                    Text(String(format: "%.1f", s.bpm)).font(.kern(.caption)).monospacedDigit().foregroundStyle(Statement.dim)
                        .frame(width: 34, alignment: .leading)
                    KernBar(fraction: (s.rsaAmplitude ?? 0) / max(maxRsa, 0.0001),
                            color: KernSoft.sleep[1].opacity(s.scored ? 1 : 0.35), height: 7)
                    Text(s.rsaAmplitude.map { String(format: "%.1f", $0) } ?? "—")
                        .font(.kern(.caption)).monospacedDigit().foregroundStyle(s.scored ? Statement.body : Statement.faint)
                        .frame(width: 34, alignment: .trailing)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("RSA response by pace")
        .accessibilityValue(scores.map { s in
            let v = s.rsaAmplitude.map { String(format: "%.1f", $0) } ?? String(localized: "unscored")
            return String(localized: "\(String(format: "%.1f", s.bpm)) breaths per minute: \(v)")
        }.joined(separator: ", "))
    }
}

// MARK: - Calm me (the below-heart-rate metronome)

private struct KernCalmMode: View {
    @ObservedObject var controller: BiofeedbackController
    @ObservedObject var live: LiveState
    @ObservedObject var model: AppModel

    private var running: Bool {
        if case .calmMe = controller.session { return true }
        return false
    }

    /// Needs the encrypted channel (haptic-first) and a resting-band heart rate to start from.
    private var canRun: Bool { controller.canBuzz && (model.bpm.map { $0 >= 55 && $0 <= 120 } ?? false) }

    var body: some View {
        StatementCard {
            HStack {
                StatementCardTitle(title: "Calm me")
                Spacer()
                KernBreathPill(text: canRun ? String(localized: "Ready") : String(localized: "Strap needed"),
                               color: canRun ? Statement.dim : Statement.energy)
            }
            Text("The strap buzzes a gentle rhythm just below your current heart rate, a felt metronome to relax toward. It trails your heart down rather than yanking it, and stops on its own.")
                .font(.kern(.subheadline)).foregroundStyle(Statement.body).fixedSize(horizontal: false, vertical: true)
            Text("A relaxation rhythm, not cardiac control. It never paces below a safe rate and you can stop anytime. If your heart rate doesn't settle, we'll say so plainly.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
        }
        if running {
            StatementCard(lifted: true) {
                HStack {
                    StatementCardTitle(title: "Settling")
                    Spacer()
                    KernBreathPill(text: String(localized: "Live"), color: Statement.good)
                }
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(model.bpm.map { "\($0)" } ?? "—").font(.kern(size: 48, .medium)).monospacedDigit()
                        .foregroundStyle(Statement.heart).contentTransition(.numericText())
                    Image(systemName: "arrow.right").foregroundStyle(Statement.dim).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("target").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        Text(controller.calmTargetBpm.map { String(format: "%.0f", $0) } ?? "—")
                            .font(.kern(size: 22, .semibold)).monospacedDigit().foregroundStyle(KernSoft.sleep[0])
                    }
                    Spacer()
                }
                if let h0 = controller.calmStartHR {
                    Text("Started at \(h0) bpm · the rhythm trails your heart down.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 6)
                }
                Button { controller.stop() } label: { Label("Stop", systemImage: "stop.fill") }
                    .buttonStyle(KernButtonStyle(tint: Statement.heart))
                    .padding(.top, 12)
            }
        } else {
            Button { controller.startCalmMe() } label: { Label("Calm me · 3 min", systemImage: "heart.fill") }
                .buttonStyle(KernButtonStyle())
                .disabled(!canRun)
            if !controller.canBuzz {
                KernSettingsNote(text: String(localized: "Connect your strap. Calm me is a felt rhythm on the wrist, so it needs a bonded connection."))
            } else if !canRun {
                KernSettingsNote(text: String(localized: "Waiting for a resting heart rate. Start a live reading first, or come back when you're still."))
            }
        }
        if let outcome = controller.calmOutcome, !running {
            StatementCard {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: controller.calmDidNotFall ? "minus.circle" : "checkmark.circle")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(controller.calmDidNotFall ? Statement.dim : Statement.good)
                        .accessibilityHidden(true)
                    Text(outcome).font(.kern(.subheadline)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                if controller.calmDidNotFall {
                    Text("That's normal. A paced breath often settles things when a metronome alone doesn't.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                }
            }
        }
    }
}
