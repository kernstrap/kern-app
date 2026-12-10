import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore

// LOCAL PATCH 216 (not upstream): the guides in Kern's own parts. They replace the original pages Kern opened
// on its ground (`kernForm`): the score guide (`ScoringGuideView`) together with "Your model" (`IntelligenceView`),
// which `ForgeHowScoresView` showed as two tabs of one page; "How Kern works" (`HowNoopWorksView`); "What each
// strap can do" (`NoopLimitationsView`); "About Apple Watch data" (`AppleWatchAboutView`) and the watch set-up
// (`AppleWatchSetupView`). The words are the originals'; the calls (the reanalysis, the Health permission) are
// the same ones.

// MARK: - Parts these pages share

/// A sheet of one of these pages: its own stack, the page, and Done.
private struct KGSheet<Content: View>: View {
    let title: String
    let onClose: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        NavigationStack {
            content()
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .principal) { Text(verbatim: "") } }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", action: onClose).foregroundStyle(Statement.accent)
                    }
                }
                .toolbarBackground(.hidden, for: .navigationBar)
        }
        .environment(\.colorScheme, .dark)
        .presentationDragIndicator(.visible)
    }
}

/// Running text inside a card.
private struct KGText: View {
    let text: String
    var color: Color = Statement.body
    var font: Font = .kern(.subheadline)

    init(_ text: String, color: Color = Statement.body, font: Font = .kern(.subheadline)) {
        self.text = text; self.color = color; self.font = font
    }

    var body: some View {
        Text(text).font(font).foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A card's head: a tinted mark, an eyebrow over a title.
private struct KGHead: View {
    let icon: String
    let tint: Color
    var eyebrow: String? = nil
    let title: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.kern(size: 15, .semibold)).foregroundStyle(tint)
                .frame(width: 32, height: 32).background(tint.opacity(0.18), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                if let eyebrow {
                    Text(eyebrow).font(.kern(.caption, .semibold)).foregroundStyle(tint)
                }
                Text(title).font(.kern(.body, .semibold)).foregroundStyle(Statement.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

/// A small dot-and-word label, Kern's stand-in for the original state pills.
private struct KGPill: View {
    let text: String
    let tint: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(tint).frame(width: 6, height: 6)
            Text(text).font(.kern(.caption, .semibold)).foregroundStyle(tint).lineLimit(1)
        }
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(tint.opacity(0.14), in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

/// A primary "Got it" at the foot of a guide, as the original sheets ended.
private struct KGGotIt: View {
    let onClose: () -> Void
    var body: some View {
        Button("Got it", action: onClose)
            .buttonStyle(KernButtonStyle())
            .padding(.top, 6)
    }
}

// MARK: - How the scores are made

/// The score sections, in Kern's colours.
private extension ScoreSection {
    var kernTint: Color {
        switch self {
        case .charge: return Statement.good
        case .effort: return Statement.energy
        case .rest: return Statement.sleep
        }
    }
}

/// The score guide as a sheet (Guides, the ⓘ on a score). Replaces `ScoringGuideView(initialSection:onClose:)`.
struct KernScoringGuideView: View {
    var initialSection: ScoreSection? = nil
    let onClose: () -> Void

    var body: some View {
        KGSheet(title: String(localized: "How Kern scores"), onClose: onClose) {
            KernHowScoresContent(initialSection: initialSection, onClose: onClose)
        }
    }
}

/// The score guide as a page of Settings ("How the scores are made"). Replaces `ForgeHowScoresView` there.
struct KernHowScoresPage: View {
    /// LOCAL PATCH 219: 1 opens on "Your model", for the routes that opened the original `IntelligenceView`.
    var initialPart = 0

    var body: some View {
        KernHowScoresContent(initialSection: nil, onClose: nil, initialPart: initialPart)
            .kernPage("How Kern scores")
    }
}

/// The guide in words and the model at work on this iPhone, as two parts of one page (as `ForgeHowScoresView`).
private struct KernHowScoresContent: View {
    let initialSection: ScoreSection?
    let onClose: (() -> Void)?

    @State private var part = 0

    init(initialSection: ScoreSection?, onClose: (() -> Void)?, initialPart: Int = 0) {   // LOCAL PATCH 219
        self.initialSection = initialSection
        self.onClose = onClose
        _part = State(initialValue: initialPart)
    }
    @State private var highlighted: ScoreSection?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            StatementScreen {
                StatementHeader(title: "How Kern scores", subtitle: "Charge, Strain and Rest")
                KernSegment(labels: ["Explained", "Your model"], selection: $part, fill: true)
                if part == 0 {
                    explained
                } else {
                    KernScoreModelSection()
                }
            }
            .task(id: initialSection) { await jump(to: initialSection, using: proxy) }
        }
    }

    @ViewBuilder private var explained: some View {
        StatementCard {
            KGText("Kern gives you three daily scores (Charge, Strain and Rest), each on a 0-100 scale. They're built from your strap's raw signals using published, peer-reviewed sport science, and computed entirely on your device. They are NOT the strap maker's scores: we don't have the strap maker's private algorithms and don't pretend to. They aim at the same three questions using open science, so they'll usually track the strap maker's scores in direction, but won't match number-for-number. And that's the point.")
            HStack(spacing: 16) {
                ForEach(ScoreSection.allCases) { section in
                    HStack(spacing: 6) {
                        Circle().fill(section.kernTint).frame(width: 8, height: 8)
                        Text(section.displayName).font(.kern(.caption)).foregroundStyle(Statement.dim)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, 12)
        }
        scoreCard(.charge,
                  headline: String(localized: "Charge: how recovered are you?"),
                  inputs: [String(localized: "HRV"), String(localized: "Resting heart rate"), String(localized: "Sleep"),
                           String(localized: "Breathing"), String(localized: "Skin temperature")],
                  body: String(localized: "Led by your heart-rate variability (HRV) measured against your own personal baseline, plus resting heart rate, last night's Rest, breathing rate, and a skin-temperature signal (an early illness or overreach flag). Higher HRV versus your baseline means more Charge. Kern needs a few nights to learn your baseline first. Until then you'll see “Calibrating”."),
                  vsWhoop: String(localized: "Same core idea as the strap maker's Recovery % (HRV-led recovery), but our weighting and baseline maths are our own, and openly documented."))
        scoreCard(.effort,
                  headline: String(localized: "Strain: how hard did your heart work?"),
                  inputs: [String(localized: "Heart rate"), String(localized: "Time"), String(localized: "Strength rating")],
                  body: String(localized: "Your cardiovascular load. Every minute of heart rate counts for more the closer it sits to your maximum, measured on your heart-rate reserve (Karvonen) with the maximum Kern learns from your workouts (or the one you enter). The day's load lands on a 0-100 curve fitted on 3,760 workouts, with a soft cap near the top, so easy days sit low and 100 stays out of reach. Outside workouts, heart rate below half your reserve does not count, so hours of standing and walking around do not add up to a hard day."),
                  vsWhoop: String(localized: "Same cardiovascular-load idea as the strap maker's Day Strain (0-21). The curve is fitted on the strap maker's own Strain for 3,760 workouts that people shared, and its top is rescaled from 21 to 100 so all three scores share one scale."))
        scoreCard(.rest,
                  headline: String(localized: "Rest: how restorative was your sleep?"),
                  inputs: [String(localized: "How long"), String(localized: "How well"), String(localized: "How regular"),
                           String(localized: "Deep and REM")],
                  body: String(localized: "A blend of how long you slept versus your personal need (the biggest factor), how efficiently (asleep versus in bed), how much was restorative (deep + REM sleep), and how consistent your sleep and wake timing is."),
                  vsWhoop: String(localized: "Similar in spirit to the strap maker's Sleep Performance %; our composite is our own."))
        StatementSectionLabel(text: "How sure is Kern?")
        StatementCard {
            HStack(spacing: 8) {
                KGPill(text: String(localized: "Solid"), tint: Statement.good)
                KGPill(text: String(localized: "Building"), tint: KernSoft.amber)
                KGPill(text: String(localized: "Calibrating"), tint: Statement.dim)
            }
            .padding(.bottom, 10)
            KGText("Every score carries a small honesty label. Calibrating means Kern is still learning your baseline, or doesn't have enough data yet. Building means there's enough to show, but it's thin. Solid means full inputs are present. When Kern can't compute a score honestly, it shows nothing rather than a fake number.")
        }
        KernSettingsNote(text: "These are independent approximations from a consumer strap, built on open science: not medical advice, and not the strap maker's official scores.")
        if let onClose { KGGotIt(onClose: onClose) }
    }

    /// One score: what flows into it, the question it answers, how, and how it differs from WHOOP's.
    private func scoreCard(_ section: ScoreSection, headline: String, inputs: [String], body: String, vsWhoop: String) -> some View {
        StatementCard {
            KGHead(icon: section.icon, tint: section.kernTint, eyebrow: section.displayName, title: headline)
            // The inputs as chips, the words of the original's drawing of threads running into the ring.
            KGFlow(items: inputs, tint: section.kernTint).padding(.vertical, 12)
            KGText(body)
            StatementRule().padding(.vertical, 12)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("vs the strap maker").font(.kern(.caption, .semibold)).foregroundStyle(section.kernTint)
                Text(vsWhoop).font(.kern(.footnote)).italic().foregroundStyle(Statement.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: KernRadius.card, style: .continuous)
                .strokeBorder(section.kernTint, lineWidth: 2)
                .opacity(highlighted == section ? 1 : 0)
        )
        .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: highlighted)
        .id(section.id)
    }

    /// The original's deep link: scroll to the section asked for and ring it for a moment.
    @MainActor
    private func jump(to section: ScoreSection?, using proxy: ScrollViewProxy) async {
        guard let section else { return }
        await Task.yield()
        if reduceMotion {
            proxy.scrollTo(section.id, anchor: .top)
        } else {
            withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(section.id, anchor: .top) }
        }
        highlighted = section
        guard !reduceMotion else { highlighted = nil; return }
        try? await Task.sleep(for: .seconds(1.6))
        guard !Task.isCancelled else { return }
        if highlighted == section { highlighted = nil }
    }
}

/// Words as small chips that wrap onto as many lines as they need.
private struct KGFlow: View {
    let items: [String]
    let tint: Color

    var body: some View {
        KGFlowLayout(spacing: 6) {
            ForEach(items, id: \.self) { item in
                Text(item).font(.kern(.caption, .medium)).foregroundStyle(Statement.text)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(tint.opacity(0.16), in: Capsule())
            }
        }
    }
}

private struct KGFlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += line + spacing; line = 0 }
            x += size.width + spacing
            widest = max(widest, x - spacing)
            line = max(line, size.height)
        }
        return CGSize(width: min(widest, width), height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += line + spacing; line = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}

// MARK: Your model (was `IntelligenceView`)

/// The windows of the day list.
private enum KGRange: Int, CaseIterable {
    case week = 7, month = 30, quarter = 90, half = 180, year = 365, all = 0
    var days: Int? { self == .all ? nil : rawValue }
    var label: String {
        switch self {
        case .week: return String(localized: "W")
        case .month: return String(localized: "M")
        case .quarter: return String(localized: "3M")
        case .half: return String(localized: "6M")
        case .year: return String(localized: "1Y")
        case .all: return String(localized: "ALL")
        }
    }
}

/// Kern's own scores at work on this iPhone: tomorrow's Charge, how the model weighs its inputs, the scored days
/// with what shaped each Charge, and the recompute the original offered in its bar.
private struct KernScoreModelSection: View {
    @EnvironmentObject private var intelligence: IntelligenceEngine
    @AppStorage(UnitPrefs.effortScaleKey) private var effortScaleRaw = EffortScale.hundred.rawValue
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.temperatureKey) private var temperatureRaw = ""
    @State private var range = 1   // a month, as the original
    @State private var explained = false

    private var effortScale: EffortScale { UnitPrefs.resolveEffortScale(effortScaleRaw) }
    private var temperatureUnit: TemperatureUnit {
        UnitPrefs.resolveTemperature(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric, override: temperatureRaw)
    }
    private var window: KGRange { KGRange.allCases[range] }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let f = forecast { forecastCard(f) }
            modelCard
            if intelligence.computing {
                StatementCard {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Crunching your raw streams…").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                    }
                }
            } else if let note = intelligence.note {
                StatementCard {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "moon.zzz.fill").foregroundStyle(Statement.good).accessibilityHidden(true)
                        KGText(note)
                    }
                }
            } else if intelligence.results.isEmpty {
                KGSyncingNote()
                StatementCard {
                    KGHead(icon: "brain.head.profile", tint: Statement.good, title: String(localized: "Building from your strap"))
                    KGText("This builds from the strap as it syncs. Strain and rest appear after you have worn it and slept a night. Charge needs about four nights of sleep to learn your baseline (you'll see \"Calibrating\" until then), and keeps sharpening over your first couple of weeks. A Gen 5 strap banks little history, so the night count can climb slowly or sit at 0 of 4 until you have worn it across a few nights. That's its sync limit, not a fault. Import your strap app export to skip the wait.")
                        .padding(.top, 10)
                }
            } else {
                HStack(alignment: .firstTextBaseline) {
                    StatementSectionLabel(text: "By day")
                    Spacer()
                    Text(filtered.count == 1 ? "1 day" : "\(filtered.count) days")
                        .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 8).padding(.horizontal, 4)
                }
                KernSegment(labels: KGRange.allCases.map(\.label), selection: $range, fill: true)
                if filtered.isEmpty {
                    StatementCard {
                        KGText("No scored days in this window. Widen the range or import more history.")
                    }
                } else {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(filtered) { day in dayCard(day) }
                    }
                }
            }
            // The original's bar button. `allowDayReuse: false`: a person asking for it again means it.
            Button { Task { await intelligence.analyzeRecent(allowDayReuse: false) } } label: {
                Label("Recompute", systemImage: "arrow.clockwise")
            }
            .buttonStyle(KernButtonStyle(kind: .secondary))
            .disabled(intelligence.computing)
        }
        .task { if intelligence.results.isEmpty { await intelligence.analyzeRecent() } }
    }

    private var filtered: [IntelligenceEngine.Computed] {
        guard let n = window.days else { return intelligence.results }
        let date = Calendar.current.date(byAdding: .day, value: -(n - 1), to: Date()) ?? Date()
        let cutoff = Self.dayFmt.string(from: date)
        return intelligence.results.filter { $0.day >= cutoff }
    }

    private static let dayFmt: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// The original's evening forecast, on the same inputs.
    private var forecast: RecoveryForecast? {
        let charge = intelligence.results.compactMap { $0.recovery }.reversed()
        let effort = intelligence.results.compactMap { $0.strain }.reversed()
        let sleeps = intelligence.results.compactMap { $0.sleepMin }
        let plannedHours = sleeps.isEmpty ? RecoveryForecaster.defaultNeedHours
            : (sleeps.reduce(0, +) / Double(sleeps.count)) / 60.0
        return RecoveryForecaster.forecast(recentCharge: Array(charge), recentEffort: Array(effort),
                                           todayEffort: intelligence.results.first?.strain,
                                           plannedSleepHours: plannedHours)
    }

    private func forecastCard(_ f: RecoveryForecast) -> some View {
        StatementCard(lifted: true) {
            VStack(spacing: 12) {
                Text("Tomorrow's Charge · estimate").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.good)
                KernRing(fraction: min(max(f.charge / 100, 0), 1), colors: KernSoft.charge, diameter: 150, lineWidth: 12, glow: true) {
                    VStack(spacing: 0) {
                        Text("\(Int(f.charge.rounded()))").font(.kern(size: 44, .medium)).monospacedDigit()
                        Text("± \(Int(f.band.rounded())) · \(StrandPalette.recoveryState(f.charge))")
                            .font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Tomorrow's Charge estimate \(Int(f.charge.rounded())) plus or minus \(Int(f.band.rounded()))")
                KGText("You'll likely wake around \(Int(f.charge.rounded())) ± \(Int(f.band.rounded())) Charge if you sleep about \(sleepHoursLabel(f.plannedSleepHours)) tonight.")
                KGText("Estimate from today's strain, your typical sleep and your \(f.nights)-night recovery baseline, not a measurement. Your real Charge is scored from tomorrow's HRV when you wake.",
                       color: Statement.dim, font: .kern(.footnote))
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func sleepHoursLabel(_ hours: Double) -> String {
        let half = (hours * 2).rounded() / 2
        let h = Int(half)
        let m = Int((half - Double(h)) * 60)
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    /// How the model weighs its inputs, folded as the new design folded it.
    private var modelCard: some View {
        StatementCard {
            Button { withAnimation(.snappy) { explained.toggle() } } label: {
                HStack {
                    Text("How this works").font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.text)
                    Spacer()
                    Image(systemName: explained ? "chevron.up" : "chevron.down").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Statement.dim)
                }
                .frame(minHeight: 36).contentShape(Rectangle())
            }
            .buttonStyle(.kernPlain)
            if explained {
                KGText("Charge weighs your HRV against your personal baseline (~55%), resting heart rate (~20%), rest quality (~15%), respiration (~5%) and skin-temperature deviation (~5%). Strain is a 0-\(UnitFormatter.effortScaleMax(effortScale)) cardiovascular load in which each minute of heart rate counts for more the closer it sits to your maximum. Rest is staged from movement and heart rate. Everything is computed here from the strap's raw data. It works for any day Kern collected raw streams.")
                    .padding(.vertical, 8)
                KernEyebrow(text: "Charge model").padding(.top, 4).padding(.bottom, 4)
                weightRow(String(localized: "Heart-rate variability"), "~55%", 0.55, Statement.sleep)
                weightRow(String(localized: "Resting heart rate"), "~20%", 0.20, Statement.heart)
                weightRow(String(localized: "Rest quality"), "~15%", 0.15, Statement.vitals)
                weightRow(String(localized: "Respiration"), "~5%", 0.05, Statement.accent)
                weightRow(String(localized: "Skin-temperature deviation"), "~5%", 0.05, KernSoft.amber)
                StatementRule().padding(.top, 6)
                KernRow(label: String(localized: "Strain"), value: "0-\(UnitFormatter.effortScaleMax(effortScale)) scale")
            }
        }
    }

    private func weightRow(_ label: String, _ percent: String, _ fraction: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label).font(.kern(.subheadline))
                Spacer()
                Text(percent).font(.kern(.caption, .semibold)).monospacedDigit().foregroundStyle(color)
            }
            KernBar(fraction: min(1, fraction / 0.55), color: color)
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(percent) of Charge")
    }

    private func dayTitle(_ day: String) -> String {
        guard let date = Self.dayFmt.date(from: day) else { return day }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(AppLanguage.activeLocale))
    }

    private func dayCard(_ d: IntelligenceEngine.Computed) -> some View {
        StatementCard {
            HStack(spacing: 10) {
                if let r = d.recovery {
                    KernRing(fraction: min(1, max(0, r / 100)), colors: KernSoft.charge, diameter: 26, lineWidth: 3.5) { EmptyView() }
                        .accessibilityHidden(true)
                }
                Text(dayTitle(d.day)).font(.kern(.body, .semibold))
                Spacer(minLength: 6)
                if d.recovery != nil {
                    KGPill(text: ChargeBreakdownFormat.tierTag(d.confidence), tint: confidenceTint(d.confidence))
                }
                Text(verbatim: d.source.badge).font(.kern(.caption, .medium))
                    .foregroundStyle(d.source == .computed ? Statement.good : Statement.accent)
            }
            HStack(spacing: 6) {
                stat(String(localized: "Charge"), d.recovery.map { "\(Int($0.rounded())) %" } ?? "—")
                stat(String(localized: "Strain"), d.strain.map { UnitFormatter.effortDisplay($0, scale: effortScale) } ?? "—")
                stat(String(localized: "Rest"), d.sleepMin.map { "\(Int($0 / 60))h \(Int($0.truncatingRemainder(dividingBy: 60)))m" } ?? "—")
                stat(String(localized: "HRV"), d.hrv.map { "\(Int($0.rounded()))" } ?? "—")
                stat(String(localized: "RHR"), d.rhr.map { "\($0)" } ?? "—")
            }
            .padding(.top, 10)
            if let s = d.strain {
                KernBar(fraction: min(1, max(0, s / 100)), color: Statement.energy, height: 5).padding(.top, 8)
            }
            if !d.drivers.isEmpty {
                StatementRule().padding(.top, 10)
                KernEyebrow(text: "What shaped it").padding(.top, 10).padding(.bottom, 2)
                ForEach(Array(d.drivers.enumerated()), id: \.offset) { _, raw in
                    driverRow(ChargeBreakdownFormat.displayDriver(raw, skinTempDevC: d.skinTempRel?.deviationC, unit: temperatureUnit))
                }
                if let rel = d.skinTempRel, ChargeBreakdownSection.showsSeparateSkinTempRow(drivers: d.drivers) {
                    KernRow(label: String(localized: "Skin temperature"),
                            detail: ChargeBreakdownFormat.skinTempTierWord(rel.tier),
                            value: ChargeBreakdownFormat.skinTempDeviationLabel(rel, unit: temperatureUnit))
                }
            }
        }
    }

    private func confidenceTint(_ confidence: ScoreConfidence) -> Color {
        switch confidence {
        case .solid: return Statement.good
        case .building: return KernSoft.amber
        case .calibrating: return Statement.dim
        }
    }

    private func driverRow(_ driver: ChargeDriver) -> some View {
        let tint: Color = driver.deltaPoints > 0 ? Statement.good : (driver.deltaPoints < 0 ? Statement.energy : Statement.dim)
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(LocalizedStringKey(driver.label)).font(.kern(.subheadline)).lineLimit(2)
                if !driver.baselineText.isEmpty {
                    Text(driver.baselineText).font(.kern(.caption)).foregroundStyle(Statement.dim)
                }
                Text(driver.verdict).font(.kern(.caption)).foregroundStyle(Statement.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            KernDeltaTrack(points: driver.deltaPoints).frame(width: 56)
            VStack(alignment: .trailing, spacing: 1) {
                Text(driver.valueText).font(.kern(.subheadline, .semibold)).monospacedDigit()
                Text(ChargeBreakdownFormat.chipLabel(deltaPoints: driver.deltaPoints))
                    .font(.kern(.caption, .semibold)).monospacedDigit().foregroundStyle(tint)
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(width: 84, alignment: .trailing)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(ChargeBreakdownFormat.driverAccessibilityLabel(driver)))
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1).minimumScaleFactor(0.7)
            Text(value).font(.kern(.subheadline, .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "Syncing strap history…" while an offload runs, in its own leaf so the live state ticks only here.
private struct KGSyncingNote: View {
    // LOCAL PATCH (Kern 1.1.5): redraws when what it shows changes, not with every heartbeat (KernWatch).
    @StateObject private var liveWatch = KernWatched.live { [$0.backfilling, $0.syncChunksThisSession] }
    private var live: LiveState { liveWatch.object }
    var body: some View {
        if live.backfilling {
            StatementCard {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Syncing strap history…").font(.kern(.subheadline))
                    Spacer()
                    if live.syncChunksThisSession > 0 {
                        Text("\(live.syncChunksThisSession) chunks pulled").font(.kern(.caption)).foregroundStyle(Statement.dim)
                    }
                }
            }
        }
    }
}

// MARK: - How Kern works

/// "How Kern works", the primer. Replaces `HowNoopWorksView(onClose:)`.
struct KernHowNoopWorksView: View {
    let onClose: () -> Void

    private static let primer: [(icon: String, tint: Color, eyebrow: String, title: String, body: String)] = [
        ("moon.zzz.fill", Statement.sleep, String(localized: "Sleep"), String(localized: "How your sleep is sorted"),
         String(localized: "Kern picks your main sleep as your longest real block, and (once it has learned your usual hours) the one nearest your normal sleep time. Everything else that day is a nap. You can always edit bed and wake times.")),
        ("gauge.with.dots.needle.67percent", Statement.good, String(localized: "Scores"), String(localized: "How your scores work"),
         String(localized: "Charge, Strain and Rest are scored on your own device from your strap data. Charge needs about four nights of sleep to learn your baseline (that's \"Calibrating\", counted as nights of 4 on the ring), and keeps sharpening over your first couple of weeks. A Gen 5 strap banks little history, so that count can sit at 0 of 4 until you have worn it across a few nights. That's the strap's sync limit, not a fault. Before there's a number, Kern shows what it can without faking one.")),
        ("dot.radiowaves.left.and.right", Statement.energy, String(localized: "Recording"), String(localized: "What \"recording\" means"),
         String(localized: "When your strap is connected Kern is saving data live. \"Last synced\" tells you how fresh it is. If it says \"Not recording\", reconnect.")),
        ("checkmark.seal.fill", Statement.accent, String(localized: "Provenance"), String(localized: "Where your numbers come from"),
         String(localized: "A badge shows whether a number was scored on-device by Kern, or imported from the strap's own app or Apple Health."))
    ]

    private static let methods: [(name: String, family: String, tint: Color, method: String)] = [
        (String(localized: "Charge"), String(localized: "Resting HR + sleep + HRV"), Statement.good,
         String(localized: "A baseline-normalized recovery score: your resting heart rate, sleep quality and night-to-night consistency, weighted against your own baseline, with heart-rate variability (rMSSD) leading wherever the strap gives us a clean reading.")),
        (String(localized: "Strain"), String(localized: "HR reserve · fitted curve"), Statement.energy,
         String(localized: "A cardiovascular load: each minute of heart rate weighs more the closer it sits to your maximum heart rate, summed over the day and placed on a 0-100 curve fitted on 3,760 workouts. Outside workouts, only heart rate above half your heart-rate reserve counts.")),
        (String(localized: "Rest"), String(localized: "Duration + efficiency + stages"), Statement.sleep,
         String(localized: "Sleep scored from how long you slept versus how much you needed, how efficient the night was, and the restorative (deep and REM) share of it.")),
        (String(localized: "Fitness Age"), String(localized: "Nes / HUNT VO2max"), Statement.accent,
         String(localized: "An estimated VO2max from the Nes / HUNT Fitness Study model (resting heart rate, age and activity), read against population norms to express it as a fitness age."))
    ]

    var body: some View {
        KGSheet(title: String(localized: "How Kern works"), onClose: onClose) {
            StatementScreen {
                StatementHeader(title: "How Kern works", subtitle: "Sleep, scores, recording, and where your numbers come from")
                StatementCard(lifted: true) {
                    KernEyebrow(text: "The one rule").padding(.bottom, 8)
                    KGText("Kern never shows you a number it had to make up. If a score isn't ready, it tells you why and what to do next. Everything here runs on your device, from your strap.")
                }
                ForEach(Array(Self.primer.enumerated()), id: \.offset) { _, item in
                    StatementCard {
                        KGHead(icon: item.icon, tint: item.tint, eyebrow: item.eyebrow, title: item.title)
                        KGText(item.body).padding(.top, 10)
                    }
                    .accessibilityElement(children: .combine)
                }
                StatementCard {
                    KGHead(icon: "function", tint: Statement.good, eyebrow: String(localized: "Method"),
                           title: String(localized: "How your scores are computed"))
                    KGText("Each score follows a published method, computed on your device. We name the method family so you can read up on it, and we never claim to reproduce another company's number exactly.")
                        .padding(.vertical, 10)
                    ForEach(Array(Self.methods.enumerated()), id: \.offset) { index, m in
                        if index > 0 { StatementRule() }
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(m.name).font(.kern(.subheadline, .semibold))
                                Text(m.family).font(.kern(.caption, .medium)).foregroundStyle(m.tint)
                                Spacer(minLength: 0)
                            }
                            Text(m.method).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 9)
                        .accessibilityElement(children: .combine)
                    }
                }
                KernSettingsNote(text: "Kern never makes up a number. When it can't compute one honestly it tells you what's missing and what to do, rather than showing a fake value.")
                KGGotIt(onClose: onClose)
            }
        }
    }
}

// MARK: - What each strap can do

/// "What each strap can do": what Kern reads off a WHOOP 4.0 and a 5.0/MG. Replaces `NoopLimitationsView()`.
struct KernNoopLimitationsView: View {
    private enum Mark {
        case full, partial, none
        var glyph: String { self == .full ? "checkmark" : (self == .partial ? "minus" : "xmark") }
        var tint: Color { self == .full ? Statement.good : (self == .partial ? KernSoft.amber : Statement.faint) }
        var spoken: String {
            switch self {
            case .full: return String(localized: "yes")
            case .partial: return String(localized: "partly")
            case .none: return String(localized: "no")
            }
        }
    }

    // The original's table, row for row (the reasons for each mark are in `NoopLimitationsView`).
    private let rows: [(feature: LocalizedStringKey, spoken: String, four: Mark, five: Mark)] = [
        ("Live heart rate", "Live heart rate", .full, .full),
        ("HRV (rMSSD)", "HRV", .full, .full),
        ("Sleep staging", "Sleep staging", .full, .full),
        ("Recovery & strain", "Recovery and strain", .full, .full),
        ("Respiratory rate", "Respiratory rate", .partial, .partial),
        ("Stress (on-device)", "Stress", .full, .full),
        ("Workout detection", "Workout detection", .full, .full),
        ("Skin temperature", "Skin temperature", .partial, .full),
        ("Steps", "Steps", .partial, .full),
        ("Blood oxygen (SpO₂ %)", "Blood oxygen", .none, .none),
        ("ECG", "ECG", .none, .partial),
        ("Blood pressure", "Blood pressure", .none, .none),
    ]

    var body: some View {
        StatementScreen {
            StatementHeader(title: "What each strap can do",
                            subtitle: "What Kern reads from each strap, worked out on this iPhone without an account.")
            StatementCard {
                HStack {
                    Text("Feature").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Gen 4").frame(width: 56)
                    Text("Gen 5").frame(width: 56)
                }
                .font(.kern(.caption, .semibold)).foregroundStyle(Statement.dim)
                .padding(.bottom, 4)
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    StatementRule()
                    HStack {
                        Text(row.feature).font(.kern(.subheadline)).frame(maxWidth: .infinity, alignment: .leading)
                        cell(row.four)
                        cell(row.five)
                    }
                    .padding(.vertical, 9)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(row.spoken): Gen 4 \(row.four.spoken), Gen 5 \(row.five.spoken)")
                }
            }
            StatementSectionLabel(text: "Legend")
            StatementCard {
                legend(.full, "Read live off the strap")
                legend(.partial, "On-device estimate, or experimental / firmware-gated")
                legend(.none, "Not from the strap. SpO₂ can be filled by importing a strap app or Health export.")
            }
        }
        .kernPage("What each strap can do")
    }

    private func cell(_ mark: Mark) -> some View {
        Image(systemName: mark.glyph).font(.system(size: 14, weight: .semibold)).foregroundStyle(mark.tint)
            .frame(width: 56).accessibilityHidden(true)
    }

    private func legend(_ mark: Mark, _ text: LocalizedStringKey) -> some View {
        HStack(spacing: 8) {
            cell(mark).frame(width: 28)
            Text(text).font(.kern(.footnote)).foregroundStyle(Statement.body)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 6)
    }
}

// MARK: - Apple Watch

/// How sure Kern is about a watch figure, in Kern's colours.
private enum KGWatchConfidence {
    case great, good, calibrating, unavailable
    var label: String {
        switch self {
        case .great: return String(localized: "Great")
        case .good: return String(localized: "Good")
        case .calibrating: return String(localized: "Calibrating")
        case .unavailable: return String(localized: "Not available")
        }
    }
    var tint: Color {
        switch self {
        case .great: return Statement.good
        case .good: return Statement.accent
        case .calibrating: return KernSoft.amber
        case .unavailable: return Statement.dim
        }
    }
}

/// "About Apple Watch data": what a watch does well, where it is lighter than a strap, and how sure Kern is.
/// Replaces `AppleWatchAboutView(onStartSetup:)`.
struct KernAppleWatchAboutView: View {
    var onStartSetup: (() -> Void)?

    init(onStartSetup: (() -> Void)? = nil) {
        self.onStartSetup = onStartSetup
    }

    private let metrics: [(icon: String, metric: String, confidence: KGWatchConfidence, detail: String)] = [
        ("bed.double.fill", String(localized: "Sleep / Rest"), .great,
         String(localized: "Apple's own sleep stages drive Rest directly. This is one of the watch's strengths.")),
        ("figure.walk", String(localized: "Steps & workouts"), .great,
         String(localized: "Steps, active energy and logged workouts feed Strain. Dense and reliable.")),
        ("lungs.fill", String(localized: "Fitness Age"), .great,
         String(localized: "Built from Apple's cardio-fitness VO₂ max estimate, the same number the Fitness app shows.")),
        ("flame.fill", String(localized: "Strain"), .good,
         String(localized: "Heart rate plus active energy give a solid daily cardiovascular load. An on-watch workout sharpens it further.")),
        ("heart.fill", String(localized: "Recovery / Charge"), .calibrating,
         String(localized: "Led by your heart-rate variability versus your own baseline. The watch samples HRV rather than streaming it, so this needs about a week of nights to calibrate. Until then Kern shows \u{201C}needs more data\u{201D}, never a guessed number.")),
        ("thermometer.medium", String(localized: "Skin temperature"), .good,
         String(localized: "From the watch's wrist-temperature sensor during sleep, on Series 8 and later. Older models don't have the sensor, so it reads \u{201C}not available\u{201D} rather than zero.")),
        ("drop.degreesign", String(localized: "Blood oxygen (SpO₂)"), .unavailable,
         String(localized: "Trend only where supported, and Apple removed the SpO₂ sensor from the newest US units, so on those it simply isn't there. Kern shows nothing rather than a fake reading.")),
    ]

    var body: some View {
        StatementScreen {
            StatementHeader(title: "About Apple Watch data",
                            subtitle: "What your watch is great at, where it's lighter than a chest strap, and how sure Kern is.")
            StatementCard(lifted: true) {
                KGHead(icon: "applewatch", tint: Statement.accent, title: String(localized: "Your Apple Watch as a device"))
                KGText("Kern can run off only an Apple Watch, no chest strap needed. The watch is the sensor; Kern does the thinking on your phone, computing Charge, Rest, Strain and your Fitness Age from your Health data, all on-device.")
                    .padding(.top, 10)
                KGText("The honest catch: a watch isn't a chest strap. It's brilliant at sleep, steps, workouts and fitness, and lighter on the dense heart-rate-variability a strap measures all night. So recovery takes about a week to calibrate, and a couple of metrics depend on your watch model. Kern is upfront about all of it. Every watch-derived number carries a confidence, and where the watch can't be honest, Kern shows nothing instead of a made-up figure.")
                    .padding(.top, 8)
            }
            StatementSectionLabel(text: "What the watch can do")
            StatementCard {
                KGText("Each metric, where your Apple Watch sits on it, and why.", color: Statement.dim, font: .kern(.footnote))
                    .padding(.bottom, 4)
                ForEach(Array(metrics.enumerated()), id: \.offset) { _, item in
                    StatementRule()
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 10) {
                            Image(systemName: item.icon).font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(item.confidence.tint).frame(width: 22).accessibilityHidden(true)
                            Text(item.metric).font(.kern(.subheadline, .semibold))
                            Spacer(minLength: 8)
                            KGPill(text: item.confidence.label, tint: item.confidence.tint)
                        }
                        Text(item.detail).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 10)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(item.metric). \(item.confidence.label). \(item.detail)")
                }
            }
            StatementCard {
                KGHead(icon: "waveform.path.ecg", tint: Statement.good, title: String(localized: "Why recovery calibrates over about a week"))
                KGText("Recovery, Kern's Charge score, is led by your heart-rate variability measured against your own personal baseline. A chest strap streams beat-to-beat data densely all night, so it can learn that baseline fast. An Apple Watch instead samples HRV, a handful of readings through the day plus overnight, so the signal is real but sparser.")
                    .padding(.top, 10)
                KGText("That's why a watch-only Charge starts out \u{201C}Calibrating\u{201D}. Kern needs about seven nights of your HRV to learn what normal looks like for you. Until it has them it withholds the score rather than guess. Once the baseline is set, your Charge appears with its confidence, on the same 0-100 scale as a strap's.")
                    .padding(.top, 8)
            }
            StatementCard {
                KGHead(icon: "drop.degreesign", tint: Statement.vitals, title: String(localized: "A note on blood oxygen and your model"))
                KGText("A couple of metrics depend on which Apple Watch you wear. Wrist temperature, which feeds skin temp, arrived with Series 8, so older watches don't report it. Blood oxygen is the bigger one: Apple removed the SpO₂ sensor from the newest US units over a patent dispute, so those simply don't measure it.")
                    .padding(.top, 10)
                KGText("Where a sensor isn't on your watch, Kern reads \u{201C}not available\u{201D} for that metric, never a zero, never an invented number. Everything else keeps working.")
                    .padding(.top, 8)
            }
            if let onStartSetup {
                StatementCard {
                    Text("Ready to connect your watch?").font(.kern(.body, .semibold))
                    KGText("Kern reads your Apple Watch data through Apple Health, on your phone, nothing leaves the device. You choose exactly what to share.",
                           color: Statement.dim, font: .kern(.footnote))
                        .padding(.vertical, 8)
                    Button(action: onStartSetup) { Label("Set up Apple Watch", systemImage: "applewatch") }
                        .buttonStyle(KernButtonStyle())
                        .accessibilityHint("Opens the Apple Watch setup and Health permission")
                }
            }
            KernSettingsNote(text: "These are independent estimates computed on your device from your Apple Health data, not medical advice. Confidence labels are honest about how much Kern knows so far.")
        }
        .kernPage("About Apple Watch data")
    }
}

/// Using Kern with only an Apple Watch: what to expect, then the Health permission (the bridge's own request).
/// Replaces `AppleWatchSetupView(onClose:)`.
struct KernAppleWatchSetupView: View {
    let onClose: () -> Void
    @EnvironmentObject private var health: HealthKitBridge
    @State private var permission = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        KGSheet(title: String(localized: "Apple Watch"), onClose: onClose) {
            StatementScreen {
                StatementHeader(title: "Use Kern with your watch", subtitle: permission ? "Connect Apple Health" : "What to expect")
                if permission { permissionBody } else { introBody }
            }
        }
    }

    private func go(_ toPermission: Bool) {
        if reduceMotion { permission = toPermission } else { withAnimation(.easeInOut(duration: 0.2)) { permission = toPermission } }
    }

    @ViewBuilder private var introBody: some View {
        StatementCard(lifted: true) {
            KGHead(icon: "applewatch", tint: Statement.accent, title: String(localized: "Your watch, Kern's brain"))
            KGText("No chest strap? No problem. Kern can run off only your Apple Watch. It reads your watch's data through Apple Health and works out your Charge, Rest, Strain and Fitness Age right here on your phone. Everything stays on the device.")
                .padding(.top, 10)
        }
        StatementSectionLabel(text: "What it's great at")
        StatementCard {
            bullet("bed.double.fill", Statement.good, String(localized: "Sleep & Rest"),
                   String(localized: "Apple's sleep stages are strong, and they drive your Rest score directly."))
            StatementRule()
            bullet("figure.walk", Statement.good, String(localized: "Steps & workouts"),
                   String(localized: "Steps, active energy and logged workouts feed your Strain. Dense and reliable."))
            StatementRule()
            bullet("bolt.heart.fill", Statement.good, String(localized: "Fitness Age"),
                   String(localized: "Built from the watch's cardio-fitness VO₂ max, the same number the Fitness app shows."))
        }
        StatementSectionLabel(text: "Where it's lighter than a strap")
        StatementCard {
            bullet("heart.fill", KernSoft.amber, String(localized: "Recovery takes about a week"),
                   String(localized: "A watch samples your heart-rate variability rather than streaming it all night, so your Charge score needs roughly seven nights to calibrate. Until then Kern shows \u{201C}needs more data\u{201D}, never a guessed number."))
            StatementRule()
            bullet("drop.degreesign", KernSoft.amber, String(localized: "A couple of metrics depend on your model"),
                   String(localized: "Wrist temperature needs Series 8 or later, and the newest US units dropped the blood-oxygen sensor. Where a sensor isn't there, Kern reads \u{201C}not available\u{201D} instead of zero."))
        }
        KernSettingsNote(text: "Want the full breakdown of every metric and how sure Kern is about each one? The \u{201C}About Apple Watch data\u{201D} page in Settings has the honest table.")
        Button("Continue") { go(true) }
            .buttonStyle(KernButtonStyle())
            .accessibilityHint("Goes to the Apple Health permission step")
    }

    private func bullet(_ icon: String, _ tint: Color, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(tint)
                .frame(width: 22).padding(.top, 2).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.kern(.subheadline, .semibold))
                Text(detail).font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(detail)")
    }

    @ViewBuilder private var permissionBody: some View {
        StatementCard {
            HStack {
                KGHead(icon: "heart.text.square.fill", tint: Statement.vitals, title: String(localized: "Connect Apple Health"))
                if health.auth == .authorized {
                    KGPill(text: health.syncing ? String(localized: "Syncing") : String(localized: "Connected"), tint: Statement.good)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                switch health.auth {
                case .unavailable:
                    KGText("Apple Health isn't available on this device, so there's nothing to connect here.")
                case .entitlementMissing:
                    KGText("This install can't connect to Apple Health directly. It was signed with a profile that doesn't include Apple's Health permission, so there's nothing to grant here.")
                    KGText("You can still bring your data in by importing a Health export from Data Sources. A build from the App Store, or one signed with a paid Apple Developer account, connects directly.",
                           color: Statement.dim, font: .kern(.footnote))
                case .unknown, .denied:
                    KGText("Kern reads your heart rate, HRV, resting heart rate, sleep, steps, energy and VO₂ max from Apple Health to compute your scores. It all stays on this iPhone, and you pick exactly what to share on the next screen.")
                    Button { Task { await health.requestAuthorization() } } label: {
                        Label("Allow Apple Health access", systemImage: "heart.fill")
                    }
                    .buttonStyle(KernButtonStyle())
                    .accessibilityHint("Shows the Apple Health permission sheet")
                    if health.auth == .denied {
                        KGText("If you don't see the prompt, turn Kern on under Settings › Health › Data Access & Devices.",
                               color: Statement.dim, font: .kern(.footnote))
                    }
                case .authorized:
                    KGText("You're connected. Kern is reading your Apple Watch data now. Your Charge score will spend its first week or so calibrating, then settle in.")
                    KGText("You can change what you share any time in Settings › Health › Data Access & Devices.",
                           color: Statement.dim, font: .kern(.footnote))
                }
                if let err = health.lastError {
                    KGText(err, color: Statement.heart, font: .kern(.footnote))
                }
            }
            .padding(.top, 12)
        }
        HStack(spacing: 12) {
            Button("Back") { go(false) }
                .buttonStyle(KernButtonStyle(kind: .secondary))
            if health.auth == .authorized {
                Button("Done", action: onClose).buttonStyle(KernButtonStyle())
            } else {
                Button("Not now", action: onClose).buttonStyle(KernButtonStyle(kind: .secondary, tint: Statement.dim))
            }
        }
    }
}
