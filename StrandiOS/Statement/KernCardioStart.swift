import SwiftUI
import StrandDesign
import StrandAnalytics

// LOCAL PATCH 198 (not upstream): a cardio workout started with a target, in Kern's Soft look. Free, a
// heart-rate zone, intervals or a pace. Each choice is the original app's own: the zone is
// `requestCardio(targetZone:)` (`ZoneTrainingEngine`), intervals are the stored guidance plan
// (`WorkoutGuidancePreferences`, edited in the original `WorkoutPlanEditorView`), the pace is the stored pacer.
// Starting writes the same switches the original editor writes, so the live screen and the strap's buzzes at
// each change behave as before. Kern used to start every workout with no target.

enum KernCardioTarget: String, CaseIterable, Identifiable {
    case free, zone, intervals, pace
    var id: String { rawValue }

    var title: String {
        switch self {
        case .free: "Free"
        case .zone: "Zone"
        case .intervals: "Intervals"
        case .pace: "Pace"
        }
    }

    static let storedKey = "kern.cardio.target"
}

struct KernCardioStartView: View {
    let choice: KernWorkoutStartSheet.Choice
    /// Starts the workout with the zone chosen (nil for none); the sheet closes itself.
    let onStart: (Int?) -> Void

    @EnvironmentObject private var repo: Repository
    @EnvironmentObject private var profile: ProfileStore
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.connected] }
    private var live: LiveState { liveWatch.object }

    @AppStorage(KernCardioTarget.storedKey) private var targetRaw = KernCardioTarget.free.rawValue
    @AppStorage(WorkoutGuidancePreferences.pacerMetersKey) private var pacerMeters = 5000.0
    @AppStorage(WorkoutGuidancePreferences.pacerSecondsKey) private var pacerSeconds = 1800.0
    @State private var zone = ZoneTrainingPrefs.lastTargetZone() ?? 2
    @State private var plan: WorkoutGuidance? = WorkoutGuidancePreferences.storedPlan()
    @State private var templates = WorkoutGuidancePreferences.templates()
    @State private var editing = false
    @State private var naming = false
    @State private var templateName = ""
    @State private var countdown: Int?

    private var targets: [KernCardioTarget] { choice.gps ? KernCardioTarget.allCases : [.free, .zone, .intervals] }

    private var target: KernCardioTarget {
        let stored = KernCardioTarget(rawValue: targetRaw) ?? .free
        return targets.contains(stored) ? stored : .free
    }

    /// The plan the intervals run, or the original editor's starting plan when none is stored yet.
    private var shownPlan: WorkoutGuidance {
        plan ?? WorkoutGuidance(phases: [.init(kind: .warmup, seconds: 300), .init(kind: .work, seconds: 180),
                                         .init(kind: .recovery, seconds: 120), .init(kind: .cooldown, seconds: 300)])
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(choice.title).font(.kern(size: 26, .medium)).tracking(-0.4)
                    Text(statusLine).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                }
                .padding(.horizontal, 4)
                KernSegment(labels: targets.map(\.title),
                            selection: Binding(get: { targets.firstIndex(of: target) ?? 0 },
                                               set: { targetRaw = targets[$0].rawValue }),
                            fill: true)
                switch target {
                case .free: freeCard
                case .zone: zoneCard
                case .intervals: intervalsCard
                case .pace: paceCard
                }
                bodyCard
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                Button(action: beginCountdown) { Text("Start") }
                    .buttonStyle(KernButtonStyle(tint: Statement.text))
                    .disabled(countdown != nil || blocked != nil)
                if target == .intervals {
                    Button { templateName = ""; naming = true } label: { Text("Save as a template") }
                        .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.text))
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 8).padding(.top, 6)
            .background(Statement.ground.opacity(0.94))
        }
        .background(KernGround(strength: 0.7).ignoresSafeArea())
        .foregroundStyle(Statement.text)
        .kernPage(choice.title)
        .overlay { if let countdown { countdownView(countdown) } }
        .sheet(isPresented: $editing, onDismiss: reload) {
            KernCardioPlanEditor(gpsEnabled: choice.gps)   // LOCAL PATCH 215: was WorkoutPlanEditorView
        }
        .alert("Save as a template", isPresented: $naming) {
            TextField("Name", text: $templateName)
            Button("Save") {
                WorkoutGuidancePreferences.saveTemplate(name: templateName, plan: shownPlan)
                reload()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The intervals as they are now, to pick again another day.")
        }
    }

    private var statusLine: String {
        let strap = live.connected ? "strap connected" : "strap not connected"
        return (choice.gps ? "GPS on · " : "No GPS · ") + strap
    }

    /// Why Start cannot run the chosen target, or nil.
    private var blocked: String? {
        if target == .intervals, shownPlan.requiresGPS, !choice.gps { return "These intervals count metres, which needs GPS." }
        return nil
    }

    // MARK: The four

    private var freeCard: some View {
        StatementCard(lifted: true) {
            KernEyebrow(text: "No target", icon: "figure.run", tint: Statement.energy)
            Text("Time, heart rate and Strain as you go, with nothing to hold.")
                .font(.kern(.subheadline)).foregroundStyle(Statement.body).padding(.top, 6)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var zoneCard: some View {
        let zones = profile.hrZoneSet.zones
        return StatementCard(lifted: true) {
            KernEyebrow(text: "Stay in a zone", trailing: "the strap buzzes when you leave it", icon: "heart", tint: Statement.heart)
            VStack(spacing: 6) {
                ForEach(1...5, id: \.self) { number in
                    let band = zones.first { $0.number == number }
                    Button { zone = number } label: {
                        HStack(spacing: 10) {
                            Text("Zone \(number)").font(.kern(.subheadline, .semibold))
                            if let band {
                                Text("\(Int(band.lower.rounded()))–\(Int(band.upper.rounded()) - 1) bpm")
                                    .font(.kern(.footnote)).monospacedDigit().foregroundStyle(Statement.dim)
                            }
                            Spacer()
                            Image(systemName: zone == number ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(zone == number ? Statement.heart : Statement.faint)
                        }
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .background(Color.white.opacity(zone == number ? 0.08 : 0.03),
                                    in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.kernPlain)
                    .accessibilityAddTraits(zone == number ? .isSelected : [])
                }
            }
            .padding(.top, 10)
        }
    }

    private var intervalsCard: some View {
        let phases = shownPlan.phases
        let works = phases.filter { $0.kind == .work }
        let sameWork = Set(works.map { "\($0.seconds ?? 0)|\($0.meters ?? 0)" }).count == 1
        let heading = works.isEmpty ? "Intervals"
            : sameWork && works.count > 1 ? "\(works.count) × \(Self.length(works[0]))" : "\(works.count) work \(works.count == 1 ? "block" : "blocks")"
        return StatementCard(lifted: true) {
            KernEyebrow(text: heading, trailing: Self.total(phases), icon: "chart.bar", tint: Statement.heart)
            KernIntervalBlocks(phases: phases).frame(height: 46).padding(.top, 10).padding(.bottom, 6)
            ForEach(Array(Self.distinct(phases).enumerated()), id: \.offset) { index, phase in
                if index > 0 { StatementRule() }
                KernRow(label: WorkoutGuidanceText.title(phase.kind), dot: KernIntervalBlocks.color(phase.kind),
                        value: Self.length(phase))
            }
            if let blocked {
                Text(blocked).font(.kern(.footnote)).foregroundStyle(Statement.heart).padding(.top, 6)
            }
            if !templates.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(templates) { template in
                            Button {
                                let picked = WorkoutGuidance(phases: template.phases)
                                WorkoutGuidancePreferences.save(picked)
                                reload()
                            } label: {
                                Text(template.name).font(.kern(.footnote, .medium)).lineLimit(1)
                                    .padding(.horizontal, 12).frame(height: 34)
                                    .background(Color.white.opacity(0.07), in: Capsule())
                            }
                            .buttonStyle(.kernPlain)
                        }
                    }
                }
                .padding(.top, 10)
            }
            Button { editing = true } label: { Label("Change the intervals", systemImage: "slider.horizontal.3") }
                .buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.text, compact: true))
                .padding(.top, 12)
        }
    }

    private var paceCard: some View {
        let pace = pacerMeters > 0 ? pacerSeconds / (pacerMeters / 1000) : 0
        return StatementCard(lifted: true) {
            KernEyebrow(text: "Hold a pace", trailing: KernWorkoutUnits.pace(pace) + " /km", icon: "speedometer", tint: Statement.vitals)
            HStack(spacing: 10) {
                stepper("Distance", String(format: "%.1f km", pacerMeters / 1000),
                        minus: { pacerMeters = max(500, pacerMeters - 500) }, plus: { pacerMeters = min(100_000, pacerMeters + 500) })
                stepper("Time", KernWorkoutUnits.clock(pacerSeconds),
                        minus: { pacerSeconds = max(60, pacerSeconds - 60) }, plus: { pacerSeconds = min(36_000, pacerSeconds + 60) })
            }
            .padding(.top, 10)
            Text("Kern says whether you are ahead of the pace or behind it as you go.")
                .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 8)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func stepper(_ label: String, _ value: String, minus: @escaping () -> Void, plus: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.kern(.caption)).foregroundStyle(Statement.dim)
            HStack(spacing: 0) {
                Button(action: minus) { Image(systemName: "minus").frame(width: 40, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.kernPlain).accessibilityLabel("Less")
                Text(value).font(.kern(.body, .semibold)).monospacedDigit().frame(maxWidth: .infinity)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Button(action: plus) { Image(systemName: "plus").frame(width: 40, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.kernPlain).accessibilityLabel("More")
            }
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: KernRadius.medium, style: .continuous))
        }
        .frame(maxWidth: .infinity)
    }

    private var bodyCard: some View {
        let key = Repository.logicalDayKey(Date())
        let charge = ChargeDisplay.resolve(days: repo.days, displayDay: repo.today ?? repo.days.last(where: { $0.day == key }),
                                           selectedDayKey: key, isToday: true).pct
        return StatementCard {
            KernEyebrow(text: "Today's body", trailing: charge.map { "Charge \(Int($0.rounded()))" } ?? "No Charge yet",
                        icon: "bolt.heart", tint: Statement.good)
            Text(charge.map { KernChargePlan.advice(charge: $0).prefix(1).uppercased() + KernChargePlan.advice(charge: $0).dropFirst() + "." }
                 ?? "Kern has no Charge for today yet.")
                .font(.kern(.subheadline)).foregroundStyle(Statement.body).padding(.top, 6)
        }
    }

    // MARK: Words

    static func length(_ phase: WorkoutGuidance.Phase) -> String {
        if let meters = phase.meters { return meters >= 1000 ? String(format: "%.1f km", meters / 1000) : "\(Int(meters)) m" }
        if let seconds = phase.seconds {
            let s = Int(seconds)
            return s % 60 == 0 ? "\(s / 60) min" : KernWorkoutUnits.clock(seconds)
        }
        return ""
    }

    static func total(_ phases: [WorkoutGuidance.Phase]) -> String {
        let seconds = phases.compactMap(\.seconds).reduce(0, +)
        let meters = phases.compactMap(\.meters).reduce(0, +)
        var parts: [String] = []
        if seconds > 0 { parts.append("\(Int((seconds / 60).rounded())) min") }
        if meters > 0 { parts.append(meters >= 1000 ? String(format: "%.1f km", meters / 1000) : "\(Int(meters)) m") }
        return parts.joined(separator: " + ")
    }

    static func distinct(_ phases: [WorkoutGuidance.Phase]) -> [WorkoutGuidance.Phase] {
        var seen = Set<String>()
        return phases.filter { seen.insert("\($0.kind.rawValue)|\($0.seconds ?? 0)|\($0.meters ?? 0)").inserted }
    }

    // MARK: Start

    private func reload() {
        plan = WorkoutGuidancePreferences.storedPlan()
        templates = WorkoutGuidancePreferences.templates()
    }

    /// The target as the original app reads it at the start: the guidance switch and plan, the pacer switch.
    private func applyTarget() {
        let defaults = UserDefaults.standard
        defaults.set(target == .intervals, forKey: WorkoutGuidancePreferences.enabledKey)
        defaults.set(target == .pace, forKey: WorkoutGuidancePreferences.pacerKey)
        if target == .intervals, plan == nil { WorkoutGuidancePreferences.save(shownPlan) }
    }

    private func beginCountdown() {
        StrandHaptic.commit.play()
        withAnimation { countdown = 3 }
        Task { @MainActor in
            for next in [2, 1] {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard countdown != nil else { return }
                withAnimation { countdown = next }
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            start()
        }
    }

    private func start() {
        guard countdown != nil else { return }
        countdown = nil
        applyTarget()
        onStart(target == .zone ? zone : nil)
    }

    private func countdownView(_ value: Int) -> some View {
        ZStack {
            Statement.ground.opacity(0.92).ignoresSafeArea()
            Text("\(value)")
                .font(.kern(size: 120, .bold))
                .monospacedDigit()
                .foregroundStyle(Statement.energy)
                .contentTransition(.numericText(countsDown: true))
        }
        .onTapGesture(perform: start)   // a tap skips the countdown
    }
}

/// The intervals as blocks side by side: as wide as they are long, work tall and red, recovery lower and blue,
/// warm-up and cool-down low and grey.
struct KernIntervalBlocks: View {
    let phases: [WorkoutGuidance.Phase]

    static func color(_ kind: WorkoutGuidance.Phase.Kind) -> Color {
        switch kind {
        case .work: Statement.heart
        case .recovery: Statement.vitals
        case .warmup, .cooldown: Statement.faint
        }
    }

    private static func height(_ kind: WorkoutGuidance.Phase.Kind) -> CGFloat {
        switch kind {
        case .work: 0.9
        case .recovery: 0.45
        case .warmup, .cooldown: 0.35
        }
    }

    var body: some View {
        GeometryReader { proxy in
            // A metre counts as a third of a second, so distance blocks sit beside timed ones.
            let weights = phases.map { max(1, $0.seconds ?? ($0.meters ?? 0) / 3) }
            let total = max(1, weights.reduce(0, +))
            let gap: CGFloat = 3
            let width = proxy.size.width - gap * CGFloat(max(0, phases.count - 1))
            HStack(alignment: .bottom, spacing: gap) {
                ForEach(Array(phases.enumerated()), id: \.offset) { index, phase in
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Self.color(phase.kind))
                        .frame(width: max(4, width * CGFloat(weights[index] / total)),
                               height: proxy.size.height * Self.height(phase.kind))
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }
}
