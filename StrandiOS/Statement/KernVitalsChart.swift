import SwiftUI
import StrandAnalytics
import WhoopStore

// LOCAL PATCH 129 (not upstream): Vitals the way Apple Health's Vitals reads a night. One column per vital, a
// ring placed by how far the night's value sits from the wearer's own baseline (High / Typical / Low), and a
// headline that counts the outliers. Two or more outliers is the signal Apple uses; Kern says so in the same
// plain words. The dots come from the same `BodyVitalReading`s the per-vital cards show (their `banding`
// and the `z` folded from the same history), so a dot sits outside the typical band exactly when its card
// says "outside your range".

/// One night's vitals as dots.
struct KernVitalsNight: Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case rhr, resp, skin, spo2, sleep, hrv
        var id: String { rawValue }

        init?(readingKey: String) {
            switch readingKey {
            case "rhr": self = .rhr
            case "resp": self = .resp
            case "skin": self = .skin
            case "hrv": self = .hrv
            default: return nil   // "spo2" comes from the strap's own night summary instead
            }
        }

        var symbol: String {
            switch self {
            case .rhr: return "heart.fill"
            case .resp: return "lungs.fill"
            case .skin: return "thermometer.medium"
            case .spo2: return "drop.fill"
            case .sleep: return "bed.double.fill"
            case .hrv: return "waveform.path.ecg"
            }
        }

        /// LOCAL PATCH 131: the label in the finger readout.
        var shortName: String {
            switch self {
            case .rhr: return "Resting HR"
            case .resp: return "Breathing"
            case .skin: return "Skin temp"
            case .spo2: return "Blood oxygen"
            case .sleep: return "Sleep"
            case .hrv: return "HRV"
            }
        }

        var name: String {
            switch self {
            case .rhr: return "Resting heart rate"
            case .resp: return "Breathing"
            case .skin: return "Skin temperature"
            case .spo2: return "Blood oxygen"
            case .sleep: return "Sleep duration"
            case .hrv: return "HRV"
            }
        }
    }

    struct Dot: Equatable, Identifiable {
        let kind: Kind
        /// Robust z against the own baseline; nil while learning.
        let z: Double?
        let outlier: Bool
        /// LOCAL PATCH 131: what a finger on the column reads, e.g. "Resting HR 54 bpm · typical 50–58".
        var readout: String = ""
        var learning: Bool { z == nil }
        var id: String { kind.rawValue }
    }

    let dayKey: String
    let dots: [Dot]

    var outliers: Int { dots.filter(\.outlier).count }
    var judged: Int { dots.filter { !$0.learning }.count }
    var measured: Int { dots.count }

    func dot(_ kind: Kind) -> Dot? { dots.first { $0.kind == kind } }

    /// "Typical", "1 outlier", "2 outliers"; "Learning" while nothing is judged yet.
    /// LOCAL PATCH 194: in sentence case, as "16 nights with outliers" on the page it opens.
    var headline: String {
        if dots.isEmpty { return "No vitals" }
        if judged == 0 { return "Learning" }
        switch outliers {
        case 0: return "Typical"
        case 1: return "1 outlier"
        default: return "\(outliers) outliers"
        }
    }

    /// Apple's signal: several vitals off at once.
    var several: Bool { outliers >= 2 }
}

enum KernVitalsChart {
    private static let keyParser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Local midnight of a `yyyy-MM-dd` day key.
    static func dayStart(_ dayKey: String) -> Date? { keyParser.date(from: dayKey) }

    /// Sleep duration's own baseline, the same robust fold as the other vitals (minutes asleep).
    static let sleepCfg = MetricCfg(minVal: 60, maxVal: 960, floorSpread: 20, halfLifeB: 14.0, halfLifeS: 21.0)
    /// The strap's SpO2 has no personal baseline: the population floor the Blood O₂ reading already uses
    /// (95–100 % typical), placed so 95 % sits on the edge of the typical band.
    static let spo2Typical: ClosedRange<Double> = 95...100

    static func night(dayKey: String, readings: [BodyVitalReading], spo2Average: Double?,
                      days: [DailyMetric]) -> KernVitalsNight {
        var dots: [KernVitalsNight.Dot] = []
        for r in readings where r.value != nil && r.day == dayKey {
            guard let kind = KernVitalsNight.Kind(readingKey: r.key) else { continue }
            let judged = r.banding.basis == .personal && r.z != nil
            dots.append(.init(kind: kind, z: judged ? r.z : nil, outlier: judged && r.banding.band == .outOfRange,
                              readout: readout(kind, value: r.value.map(r.format), unit: r.unit,
                                               typical: judged ? r.typical.map { "\(r.format($0.lowerBound))–\(r.format($0.upperBound))" } : nil)))
        }
        if let a = spo2Average, (70...100).contains(a) {
            let z = (a - 97.5) / 1.25   // 95 % → −2, the typical band's edge
            dots.append(.init(kind: .spo2, z: z, outlier: !spo2Typical.contains(a),
                              readout: readout(.spo2, value: String(Int(a.rounded())), unit: "%", typical: "95–100")))
        }
        if let s = sleepDot(dayKey: dayKey, days: days) { dots.append(s) }
        let order = KernVitalsNight.Kind.allCases
        dots.sort { (order.firstIndex(of: $0.kind) ?? 0) < (order.firstIndex(of: $1.kind) ?? 0) }
        return KernVitalsNight(dayKey: dayKey, dots: dots)
    }

    static func sleepDot(dayKey: String, days: [DailyMetric]) -> KernVitalsNight.Dot? {
        guard let minutes = days.last(where: { $0.day == dayKey })?.totalSleepMin, minutes > 0 else { return nil }
        let history = VitalBands.calendarSeries(days.filter { $0.day < dayKey }
            .map { (day: $0.day, value: $0.totalSleepMin.flatMap { $0 > 0 ? $0 : nil }) })
        guard sleepCfg.minVal <= minutes, minutes <= sleepCfg.maxVal else { return nil }
        let state = Baselines.foldHistory(history, cfg: sleepCfg)
        let value = Statement.duration(minutes: minutes)
        guard state.trusted else {
            return .init(kind: .sleep, z: nil, outlier: false, readout: readout(.sleep, value: value, unit: "", typical: nil))
        }
        let z = Baselines.deviation(minutes, state: state).z
        let sig = Baselines.sigma(state), k = VitalBands.sigmaK
        let typical = "\(Statement.duration(minutes: max(0, state.baseline - k * sig)))–\(Statement.duration(minutes: state.baseline + k * sig))"
        return .init(kind: .sleep, z: z, outlier: abs(z) > VitalBands.sigmaK,
                     readout: readout(.sleep, value: value, unit: "", typical: typical))
    }

    /// LOCAL PATCH 131: "Resting HR 54 bpm · typical 50–58", or "· learning your range" without a baseline.
    static func readout(_ kind: KernVitalsNight.Kind, value: String?, unit: String, typical: String?) -> String {
        let shown = [value, unit.isEmpty ? nil : unit].compactMap { $0 }.joined(separator: " ")
        return "\(kind.shortName) \(shown.isEmpty ? "–" : shown) · " + (typical.map { "typical \($0)" } ?? "learning your range")
    }

    /// The strap's SpO2 for the night that ended on `dayKey`: its main session, read the way the Sleep tab reads it.
    @MainActor
    static func spo2(repo: Repository, dayKey: String) async -> KernNightSpO2.Summary? {
        guard let start = dayStart(dayKey) else { return nil }
        let startTs = Int(start.timeIntervalSince1970)
        // The strap's own (computed) nights first; imported sessions only when it has none that day.
        var sessions = await repo.computedSleepSessions(from: startTs - 18 * 3600, to: startTs + 86_400)
            .filter { $0.endTs >= startTs && $0.endTs < startTs + 86_400 }
        if sessions.isEmpty { sessions = await repo.sleepSessions(from: startTs - 18 * 3600, to: startTs + 86_400) }
        guard let main = sessions.filter({ $0.endTs >= startTs && $0.endTs < startTs + 86_400 })
            .max(by: { ($0.endTs - $0.effectiveStartTs) < ($1.endTs - $1.effectiveStartTs) }),
              let store = await repo.storeHandle() else { return nil }
        let from = main.effectiveStartTs, to = main.endTs
        guard to > from, let aux = try? await store.v18AuxSamples(deviceId: repo.deviceId, from: from, to: to, limit: Int.max),
              !aux.isEmpty else { return nil }
        return KernNightSpO2.summary(aux, from: from, to: to)
    }

    /// One night per day ending on `end`, oldest first, each through the same resolver as the D view.
    /// LOCAL PATCH 131: SpO2 is the same strap night summary the D view and the Sleep tab read
    /// (`spo2(repo:dayKey:)`), so the three can never disagree. Past nights are kept in memory once read;
    /// nights without strap data return at once (no aux rows).
    @MainActor
    static func history(repo: Repository, end: Date, nights: Int) async -> [KernVitalsNight] {
        let rows = repo.vitalMetricRows
        let days = repo.days
        let calendar = Calendar.current
        let endStart = calendar.startOfDay(for: end)
        let todayKey = Repository.localDayKey(Date())
        var out: [KernVitalsNight] = []
        for back in stride(from: nights - 1, through: 0, by: -1) {
            guard let nightDay = calendar.date(byAdding: .day, value: -back, to: endStart) else { continue }
            let key = Repository.localDayKey(nightDay)
            let readings = StatementDay.vitals(rows: rows, now: nightDay.addingTimeInterval(12 * 3600))
            let average: Double?
            if key < todayKey, let cached = spo2Cache[key] {
                average = cached
            } else {
                average = await spo2(repo: repo, dayKey: key)?.average
                if key < todayKey { spo2Cache[key] = .some(average) }
            }
            out.append(night(dayKey: key, readings: readings, spo2Average: average, days: days))
            if back % 10 == 0 { await Task.yield() }
        }
        return out
    }

    /// LOCAL PATCH 131: finished nights' strap SpO2 averages (nil = the night had none), read once per launch.
    @MainActor private static var spo2Cache: [String: Double?] = [:]

    /// The sentence under the headline when several vitals are off, plus what the illness watch knows.
    static func note(_ night: KernVitalsNight, illness: IllnessSignalEngine.Result?) -> String? {
        var parts: [String] = []
        if night.several {
            parts.append("Several vitals are outside your typical range. That can happen with illness, alcohol, a late meal or a hard day.")
        } else if let illness, illness.level == .raised || illness.level == .alreadyUnwell, !illness.firedSignals.isEmpty {
            parts.append("The illness watch sees \(illness.firedSignals.joined(separator: ", ").lowercased()) moving together. Consider taking it easy.")
        }
        if let illness, !illness.suppressedBy.isEmpty, !parts.isEmpty {
            parts.append("Your log mentions \(illness.suppressedBy.joined(separator: " and ").lowercased()), which can explain it.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    static func dateLine(_ dayKey: String) -> String {
        guard let date = dayStart(dayKey) else { return dayKey }
        return "Night into " + date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
    }
}

// MARK: - The D chart

struct KernVitalsChartView: View {
    let night: KernVitalsNight
    var compact = false
    /// LOCAL PATCH 131: a finger dragged across the grid shows the column's actual number and typical range.
    var scrubbable = false
    /// LOCAL PATCH 134: a touch that ends without moving (a tap) calls this, so a scrubbable chart inside a card
    /// can still open its page.
    var onTap: (() -> Void)? = nil
    @State private var selected: KernVitalsNight.Kind?

    private var height: CGFloat { compact ? 132 : 210 }
    private let labelWidth: CGFloat = 62

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                grid
                VStack(alignment: .leading) {
                    band("High"); band("Typical"); band("Low")
                }
                .frame(width: labelWidth)
            }
            .frame(height: height)
            HStack(spacing: 0) {
                ForEach(KernVitalsNight.Kind.allCases) { kind in
                    Image(systemName: kind.symbol)
                        .font(.kern(size: compact ? 13 : 16, .semibold))
                        .foregroundStyle(night.dot(kind) == nil ? Statement.dim.opacity(0.45) : Statement.dim)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(kind.name)
                }
                Color.clear.frame(width: labelWidth, height: 1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibility)
    }

    private func select(atX x: CGFloat, col: CGFloat) {
        let kinds = KernVitalsNight.Kind.allCases
        let kind = kinds[min(max(Int(x / max(col, 1)), 0), kinds.count - 1)]
        guard kind != selected else { return }
        selected = kind
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func band(_ text: String) -> some View {
        Text(text).font(compact ? .caption2 : .footnote).foregroundStyle(Statement.dim)
            .frame(maxHeight: .infinity).padding(.leading, 8)
    }

    private var grid: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let col = w / CGFloat(KernVitalsNight.Kind.allCases.count)
            ZStack(alignment: .topLeading) {
                Rectangle().stroke(Statement.rule, lineWidth: 1)
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h / 3)); p.addLine(to: CGPoint(x: w, y: h / 3))
                    p.move(to: CGPoint(x: 0, y: 2 * h / 3)); p.addLine(to: CGPoint(x: w, y: 2 * h / 3))
                }
                .stroke(Statement.rule, lineWidth: 1)
                Path { p in
                    for i in 1..<KernVitalsNight.Kind.allCases.count {
                        p.move(to: CGPoint(x: col * CGFloat(i), y: 0)); p.addLine(to: CGPoint(x: col * CGFloat(i), y: h))
                    }
                }
                .stroke(Statement.rule, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                if let selected, let index = KernVitalsNight.Kind.allCases.firstIndex(of: selected) {
                    Rectangle().fill(Statement.raised)
                        .frame(width: col, height: h)
                        .position(x: col * (CGFloat(index) + 0.5), y: h / 2)
                }
                ForEach(Array(KernVitalsNight.Kind.allCases.enumerated()), id: \.element) { index, kind in
                    if let dot = night.dot(kind) {
                        ring(dot)
                            .position(x: col * (CGFloat(index) + 0.5), y: h * (1 - Self.height(dot.z)))
                    }
                }
                if let selected, let dot = night.dot(selected) {
                    Text(dot.readout)
                        .font(.kern(.footnote, .semibold)).monospacedDigit()
                        .foregroundStyle(dot.outlier ? Statement.heart : Statement.text)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Statement.surface, in: Capsule())
                        .overlay(Capsule().stroke(Statement.rule, lineWidth: 1))
                        .frame(width: w, alignment: .center)
                        .position(x: w / 2, y: 18)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            // LOCAL PATCH 193: a sideways drag reads the columns and a tap shows one for a moment; an
            // up-and-down drag scrolls the page. The drag that was here began at the first touch and kept the
            // page from scrolling wherever a finger landed on the chart.
            .kernScrub { place in
                guard scrubbable else { return }
                guard let place else { selected = nil; return }
                select(atX: place.x, col: col)
            }
            .onTapGesture { location in
                if let onTap { onTap(); return }
                guard scrubbable else { return }
                select(atX: location.x, col: col)
                let shown = selected
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { if selected == shown { selected = nil } }
            }
        }
    }

    private func ring(_ dot: KernVitalsNight.Dot) -> some View {
        let size: CGFloat = compact ? 12 : 16
        let color = dot.learning ? Statement.dim : dot.outlier ? Statement.heart : Statement.vitals
        return Circle().stroke(color, style: StrokeStyle(lineWidth: compact ? 2.5 : 3.5, dash: dot.learning ? [2, 2] : []))
            .frame(width: size, height: size)
    }

    /// Where a z sits, 0 at the bottom: the typical band holds |z| ≤ 2 (the same `VitalBands.sigmaK` that
    /// decides in or out of range), High and Low each hold the next two σ, clamped at the edges.
    static func height(_ z: Double?) -> CGFloat {
        guard let z else { return 0.5 }
        let k = VitalBands.sigmaK
        let c = min(max(z, -2 * k + 0.2), 2 * k - 0.2)
        let p: Double
        if c > k { p = 2.0 / 3 + (c - k) / k / 3 }
        else if c < -k { p = (c + 2 * k) / k / 3 }
        else { p = 1.0 / 3 + (c + k) / (2 * k) / 3 }
        return CGFloat(p)
    }

    private var accessibility: String {
        let parts = night.dots.map { dot -> String in
            let where_ = dot.learning ? "still learning" : dot.outlier ? ((dot.z ?? 0) > 0 ? "high" : "low") : "typical"
            return "\(dot.kind.name) \(where_)"
        }
        return ([night.headline] + parts).joined(separator: ", ")
    }
}

/// The pill under the chart: "Typical range · 5 measurements".
struct KernVitalsPill: View {
    let night: KernVitalsNight

    /// LOCAL PATCH 193: which vitals are out and which way, where the pill repeated the count the headline
    /// above it gives ("1 Outlier", then "1 outlier"; "Typical", then "Typical range").
    private var left: String {
        let out = night.dots.filter(\.outlier).map { dot -> String in
            let up = (dot.z ?? 0) > 0
            return "\(dot.kind.shortName) \(dot.kind == .sleep ? (up ? "long" : "short") : (up ? "high" : "low"))"
        }
        if out.isEmpty { return night.judged == 0 ? "Learning your range" : "Measurements" }
        if out.count <= 2 { return out.joined(separator: ", ") }
        return out.prefix(2).joined(separator: ", ") + " and \(out.count - 2) more"
    }
    var body: some View {
        HStack {
            Text(left)
                .font(.kern(.subheadline))
                .foregroundStyle(night.outliers == 0 ? Statement.text : Statement.heart)
                .lineLimit(1).minimumScaleFactor(0.8)
            Spacer()
            Text(night.outliers == 0 && night.judged > 0 ? "\(night.measured)"
                 : "\(night.measured) measurement\(night.measured == 1 ? "" : "s")")
                .font(.kern(.subheadline, .semibold)).foregroundStyle(Statement.dim)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(Statement.raised, in: Capsule())
    }
}

// MARK: - W / M / 6M

struct KernVitalsHistoryView: View {
    let nights: [KernVitalsNight]
    var onPick: (KernVitalsNight) -> Void

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let col = w / CGFloat(max(nights.count, 1))
            ZStack(alignment: .topLeading) {
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h - 1)); p.addLine(to: CGPoint(x: w, y: h - 1))
                }
                .stroke(Statement.rule, lineWidth: 1)
                ForEach(Array(nights.enumerated()), id: \.element.dayKey) { index, night in
                    mark(night, col: col, h: h)
                        .position(x: col * (CGFloat(index) + 0.5), y: h / 2)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { location in
                let i = Int(location.x / max(col, 1))
                if nights.indices.contains(i), nights[i].measured > 0 { onPick(nights[i]) }
            }
        }
        .frame(height: 150)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(nights.filter { $0.outliers > 0 }.count) of \(nights.filter { $0.measured > 0 }.count) nights with an outlier")
    }

    @ViewBuilder private func mark(_ night: KernVitalsNight, col: CGFloat, h: CGFloat) -> some View {
        let width = max(2, min(col * 0.6, 18))
        if night.measured == 0 {
            Color.clear.frame(width: 1, height: 1)
        } else if night.outliers == 0 {
            Circle().fill(night.judged == 0 ? Statement.dim.opacity(0.5) : Statement.vitals.opacity(0.7))
                .frame(width: min(width, 7), height: min(width, 7))
                .frame(height: h, alignment: .bottom).padding(.bottom, 6)
        } else {
            let barHeight = min(h - 24, CGFloat(night.outliers) * (h - 24) / 4)
            VStack(spacing: 2) {
                if col >= 14 {
                    Text("\(night.outliers)").font(.kern(.caption2, .bold)).foregroundStyle(Statement.heart)
                }
                Capsule().fill(night.several ? Statement.heart : Statement.heart.opacity(0.55))
                    .frame(width: width, height: max(width, barHeight))
            }
            .frame(height: h, alignment: .bottom).padding(.bottom, 4)
        }
    }
}
