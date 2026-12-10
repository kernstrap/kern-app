import WidgetKit
import SwiftUI
import StrandDesign

// LOCAL PATCH (not upstream): the four Kern widgets, in the Health look the app uses (DESIGN.md).
// Today, Energy, Sleep and Heart, each small and medium. They draw `KernWidgetSnapshot`, which the app
// writes when Today loads and when a strap sync lands; nothing is computed here.

// MARK: Colours (the app's tokens, which live in the app target)

private enum Kern {
    static func pair(_ light: (Double, Double, Double), _ dark: (Double, Double, Double)) -> Color {
        Color(uiColor: UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0 / 255, green: c.1 / 255, blue: c.2 / 255, alpha: 1)
        })
    }
    static let surface = pair((255, 255, 255), (28, 28, 30))
    static let raised = pair((229, 229, 234), (44, 44, 46))
    static let text = pair((17, 17, 20), (245, 245, 247))
    static let dim = pair((107, 107, 115), (152, 152, 159))
    static let energy = pair((255, 112, 20), (255, 149, 40))
    static let heart = pair((255, 45, 85), (255, 69, 96))
    static let sleep = pair((88, 86, 214), (125, 122, 255))
    static let good = pair((36, 170, 92), (48, 209, 88))
    static let awake = pair((255, 107, 94), (255, 122, 110))
    static let rem = pair((50, 173, 230), (100, 210, 255))
    static let light = pair((10, 132, 255), (64, 156, 255))
    static let deep = pair((58, 52, 201), (94, 92, 230))

    static func whole(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "–" }
        return Int(value.rounded()).formatted()
    }

    static func duration(_ minutes: Double?) -> String {
        guard let minutes, minutes.isFinite else { return "–" }
        let total = Int(minutes.rounded())
        return total < 60 ? "\(total) m" : "\(total / 60) h \(total % 60) m"
    }

    static func clock(_ ts: Double?) -> String? {
        ts.map { Date(timeIntervalSince1970: $0).formatted(date: .omitted, time: .shortened) }
    }
}

// MARK: Timeline

struct KernEntry: TimelineEntry {
    let date: Date
    /// Nil when the app has not written a day yet, or the one it wrote is not today's.
    let snapshot: KernWidgetSnapshot?
}

struct KernProvider: TimelineProvider {
    private static let dayKey: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private func current(at date: Date) -> KernEntry {
        let stored = KernWidgetSnapshot.load()
        // Yesterday's figures are not today's: past midnight the widget empties until the app writes again.
        let fresh = stored.flatMap { $0.day == Self.dayKey.string(from: date) ? $0 : nil }
        return KernEntry(date: date, snapshot: fresh)
    }

    func placeholder(in context: Context) -> KernEntry { KernEntry(date: Date(), snapshot: nil) }

    func getSnapshot(in context: Context, completion: @escaping (KernEntry) -> Void) {
        completion(current(at: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<KernEntry>) -> Void) {
        let now = Date()
        var entries = [current(at: now)]
        // One more entry just after midnight, so the day turns over without the app.
        if let midnight = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)) {
            entries.append(current(at: midnight.addingTimeInterval(1)))
        }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(30 * 60))))
    }
}

// MARK: Shared pieces

private struct KernTitle: View {
    let text: String
    let symbol: String
    let color: Color
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.caption2.weight(.bold)).foregroundStyle(color)
            Text(text).font(.caption.weight(.semibold)).foregroundStyle(color)
            Spacer(minLength: 0)
        }
    }
}

private struct KernFigure: View {
    let value: String
    let unit: String
    var size: CGFloat = 34
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value).font(.system(size: size, weight: .bold)).monospacedDigit()
                .foregroundStyle(Kern.text).minimumScaleFactor(0.5).lineLimit(1)
            if !unit.isEmpty {
                Text(unit).font(.caption.weight(.medium)).foregroundStyle(Kern.dim).lineLimit(1)
            }
        }
    }
}

private struct KernLine: View {
    let label: String
    let value: String
    var color: Color? = nil
    var body: some View {
        HStack(spacing: 6) {
            if let color { RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8) }
            Text(label).font(.caption).foregroundStyle(Kern.dim).lineLimit(1)
            Spacer(minLength: 4)
            Text(value).font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(Kern.text).lineLimit(1)
        }
    }
}

private struct KernEmpty: View {
    let title: String
    let symbol: String
    let color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            KernTitle(text: title, symbol: symbol, color: color)
            Spacer(minLength: 0)
            Text("Open Kern").font(.headline).foregroundStyle(Kern.text)
            Text("Today's figures appear after the app has synced.").font(.caption2).foregroundStyle(Kern.dim)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

private func asOf(_ snapshot: KernWidgetSnapshot) -> String {
    "as of " + (Kern.clock(snapshot.updated) ?? "–")
}

// MARK: Energy

private struct KernGauge: View {
    let active: Double?
    let usual: Double?
    var body: some View {
        let share = active.map { value in usual.map { min(1, value / max(1, $0)) } ?? 0.5 } ?? 0
        ZStack {
            Circle().trim(from: 0, to: 0.75).stroke(Kern.raised, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(135))
            Circle().trim(from: 0, to: 0.75 * max(0.01, share))
                .stroke(Kern.energy, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(135))
                .opacity(active == nil ? 0 : 1)
            VStack(spacing: 0) {
                Text(Kern.whole(active)).font(.system(size: 26, weight: .bold)).monospacedDigit()
                    .foregroundStyle(Kern.text).minimumScaleFactor(0.5).lineLimit(1)
                Text("KCAL").font(.system(size: 9, weight: .semibold)).kerning(0.8).foregroundStyle(Kern.dim)
            }
            .padding(.horizontal, 12)
        }
    }
}

private struct KernHourBars: View {
    let values: [Double]
    var body: some View {
        let top = max(values.max() ?? 0, 1)
        GeometryReader { geo in
            HStack(alignment: .bottom, spacing: 1.5) {
                ForEach(0..<24, id: \.self) { hour in
                    let value = hour < values.count ? values[hour] : 0
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(value > 0 ? Kern.energy : Kern.raised)
                        .frame(height: max(2, geo.size.height * value / top))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }
}

struct KernEnergyView: View {
    @Environment(\.widgetFamily) private var family
    let entry: KernEntry

    var body: some View {
        if let snapshot = entry.snapshot {
            if family == .systemSmall {
                VStack(spacing: 4) {
                    KernTitle(text: "Energy", symbol: "flame.fill", color: Kern.energy)
                    KernGauge(active: snapshot.active, usual: snapshot.usualActive)
                    Text("\(Kern.whole(snapshot.total)) total").font(.caption2).foregroundStyle(Kern.dim)
                }
            } else {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 5) {
                        KernTitle(text: "Energy", symbol: "flame.fill", color: Kern.energy)
                        KernFigure(value: Kern.whole(snapshot.active), unit: "active")
                        Spacer(minLength: 0)
                        KernLine(label: "Resting", value: Kern.whole(snapshot.resting))
                        KernLine(label: "Total", value: Kern.whole(snapshot.total))
                    }
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(asOf(snapshot)).font(.caption2).foregroundStyle(Kern.dim)
                        KernHourBars(values: snapshot.hourly)
                        HStack {
                            Text("00"); Spacer(); Text("12"); Spacer(); Text("24")
                        }
                        .font(.system(size: 9)).foregroundStyle(Kern.dim)
                    }
                }
            }
        } else {
            KernEmpty(title: "Energy", symbol: "flame.fill", color: Kern.energy)
        }
    }
}

// MARK: Sleep

private struct KernStageRing: View {
    let snapshot: KernWidgetSnapshot
    var body: some View {
        let inBed = max(snapshot.inBedMin ?? 0, 1)
        let parts: [(Double, Color)] = [(snapshot.deepMin ?? 0, Kern.deep), (snapshot.lightMin ?? 0, Kern.light),
                                        (snapshot.remMin ?? 0, Kern.rem), (snapshot.awakeMin ?? 0, Kern.awake)]
        ZStack {
            Circle().stroke(Kern.raised, lineWidth: 10)
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                let before = parts.prefix(index).reduce(0) { $0 + $1.0 } / inBed
                let share = part.0 / inBed
                if share > 0.02 {
                    Circle().trim(from: before + 0.008, to: before + share - 0.008)
                        .stroke(part.1, style: StrokeStyle(lineWidth: 10, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                }
            }
            VStack(spacing: 0) {
                // LOCAL PATCH 119: a night that may still be going on reads "so far".
                if let rest = snapshot.rest {
                    Text(Kern.whole(rest)).font(.system(size: 26, weight: .bold)).monospacedDigit()
                        .foregroundStyle(snapshot.nightOpen == true ? Kern.dim : Kern.text)
                    Text(snapshot.nightOpen == true ? "SO FAR" : "SCORE").font(.system(size: 9, weight: .semibold)).kerning(0.8).foregroundStyle(Kern.dim)
                } else {
                    Text(Kern.duration(snapshot.asleepMin)).font(.system(size: 17, weight: .bold)).monospacedDigit()
                        .foregroundStyle(Kern.text).minimumScaleFactor(0.5).lineLimit(1)
                    Text("ASLEEP").font(.system(size: 9, weight: .semibold)).kerning(0.8).foregroundStyle(Kern.dim)
                }
            }
            .padding(.horizontal, 12)
        }
    }
}

struct KernSleepView: View {
    @Environment(\.widgetFamily) private var family
    let entry: KernEntry

    var body: some View {
        if let snapshot = entry.snapshot, snapshot.asleepMin != nil {
            if family == .systemSmall {
                VStack(spacing: 4) {
                    KernTitle(text: "Sleep", symbol: "moon.fill", color: Kern.sleep)
                    KernStageRing(snapshot: snapshot)
                    Text(Kern.duration(snapshot.asleepMin) + (snapshot.nightOpen == true ? " so far" : " asleep")).font(.caption2).foregroundStyle(Kern.dim)
                }
            } else {
                HStack(spacing: 14) {
                    VStack(spacing: 4) {
                        KernTitle(text: "Sleep", symbol: "moon.fill", color: Kern.sleep)
                        KernStageRing(snapshot: snapshot)
                    }
                    .frame(width: 104)
                    VStack(alignment: .leading, spacing: 5) {
                        KernFigure(value: Kern.duration(snapshot.asleepMin), unit: snapshot.nightOpen == true ? "so far" : "asleep", size: 24)
                        if let bed = Kern.clock(snapshot.bedTs.map(Double.init)), let wake = Kern.clock(snapshot.wakeTs.map(Double.init)) {
                            Text("\(bed) to \(wake)").font(.caption2).foregroundStyle(Kern.dim)
                        }
                        Spacer(minLength: 0)
                        KernLine(label: "Deep", value: Kern.duration(snapshot.deepMin), color: Kern.deep)
                        KernLine(label: "REM", value: Kern.duration(snapshot.remMin), color: Kern.rem)
                        KernLine(label: "Light", value: Kern.duration(snapshot.lightMin), color: Kern.light)
                        KernLine(label: "Awake", value: Kern.duration(snapshot.awakeMin), color: Kern.awake)
                    }
                }
            }
        } else if entry.snapshot != nil {
            VStack(alignment: .leading, spacing: 6) {
                KernTitle(text: "Sleep", symbol: "moon.fill", color: Kern.sleep)
                Spacer(minLength: 0)
                Text("No sleep yet today").font(.headline).foregroundStyle(Kern.text)
                Text("Tonight's sleep appears after you wake.").font(.caption2).foregroundStyle(Kern.dim)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            KernEmpty(title: "Sleep", symbol: "moon.fill", color: Kern.sleep)
        }
    }
}

// MARK: Heart

private struct KernCurve: View {
    let values: [Double]
    var body: some View {
        let present = values.filter { $0 > 0 }
        let low = (present.min() ?? 50) - 4, high = (present.max() ?? 100) + 4
        GeometryReader { geo in
            Path { path in
                var drawing = false
                for (index, value) in values.enumerated() {
                    guard value > 0 else { drawing = false; continue }
                    let point = CGPoint(x: geo.size.width * (CGFloat(index) + 0.5) / 48,
                                        y: geo.size.height * CGFloat(1 - (value - low) / max(1, high - low)))
                    if drawing { path.addLine(to: point) } else { path.move(to: point) }
                    drawing = true
                }
            }
            .stroke(Kern.heart, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
    }
}

struct KernHeartView: View {
    @Environment(\.widgetFamily) private var family
    let entry: KernEntry

    var body: some View {
        if let snapshot = entry.snapshot {
            let shown = snapshot.latestBpm ?? snapshot.restingHr
            let caption = snapshot.latestBpm != nil ? (Kern.clock(snapshot.latestAt).map { "at \($0)" } ?? "latest") : "resting"
            if family == .systemSmall {
                VStack(alignment: .leading, spacing: 4) {
                    KernTitle(text: "Heart", symbol: "heart.fill", color: Kern.heart)
                    Spacer(minLength: 0)
                    KernFigure(value: shown.map(String.init) ?? "–", unit: "bpm", size: 40)
                    Text(caption).font(.caption2).foregroundStyle(Kern.dim)
                    Spacer(minLength: 0)
                    KernLine(label: "Resting", value: snapshot.restingHr.map(String.init) ?? "–")
                }
            } else {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 5) {
                        KernTitle(text: "Heart", symbol: "heart.fill", color: Kern.heart)
                        KernFigure(value: shown.map(String.init) ?? "–", unit: "bpm")
                        Text(caption).font(.caption2).foregroundStyle(Kern.dim)
                        Spacer(minLength: 0)
                        KernLine(label: "Resting", value: snapshot.restingHr.map(String.init) ?? "–")
                        KernLine(label: "HRV", value: snapshot.hrv.map { Kern.whole($0) + " ms" } ?? "–")
                    }
                    VStack(alignment: .trailing, spacing: 4) {
                        if let low = snapshot.hrLow, let high = snapshot.hrHigh {
                            Text("\(low) to \(high) today").font(.caption2).foregroundStyle(Kern.dim)
                        }
                        KernCurve(values: snapshot.curve)
                        HStack {
                            Text("00"); Spacer(); Text("12"); Spacer(); Text("24")
                        }
                        .font(.system(size: 9)).foregroundStyle(Kern.dim)
                    }
                }
            }
        } else {
            KernEmpty(title: "Heart", symbol: "heart.fill", color: Kern.heart)
        }
    }
}

// MARK: Today

private struct KernCell: View {
    let label: String
    let value: String
    let symbol: String
    let color: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(color)
                Text(label).font(.caption2).foregroundStyle(Kern.dim).lineLimit(1)
            }
            Text(value).font(.system(size: 17, weight: .bold)).monospacedDigit().foregroundStyle(Kern.text)
                .minimumScaleFactor(0.6).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct KernTodayView: View {
    @Environment(\.widgetFamily) private var family
    let entry: KernEntry

    var body: some View {
        if let snapshot = entry.snapshot {
            let sleep = KernCell(label: snapshot.nightOpen == true ? "Sleep so far" : "Sleep", value: Kern.duration(snapshot.asleepMin), symbol: "moon.fill", color: Kern.sleep)
            let energy = KernCell(label: "Active", value: snapshot.active == nil ? "–" : Kern.whole(snapshot.active) + " kcal",
                                  symbol: "flame.fill", color: Kern.energy)
            let heart = KernCell(label: "Heart", value: (snapshot.latestBpm ?? snapshot.restingHr).map { "\($0) bpm" } ?? "–",
                                 symbol: "heart.fill", color: Kern.heart)
            let charge = KernCell(label: "Charge", value: Kern.whole(snapshot.charge), symbol: "bolt.fill", color: Kern.good)
            if family == .systemSmall {
                VStack(spacing: 10) {
                    HStack(spacing: 8) { sleep; energy }
                    HStack(spacing: 8) { heart; charge }
                    Text(asOf(snapshot)).font(.system(size: 9)).foregroundStyle(Kern.dim)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Today").font(.headline).foregroundStyle(Kern.text)
                        Spacer()
                        Text(asOf(snapshot)).font(.caption2).foregroundStyle(Kern.dim)
                    }
                    HStack(spacing: 10) { sleep; energy; heart; charge }
                    HStack(spacing: 10) {
                        KernCell(label: "Sleep score", value: Kern.whole(snapshot.rest), symbol: "bed.double.fill", color: Kern.sleep)
                        KernCell(label: "Total", value: snapshot.total == nil ? "–" : Kern.whole(snapshot.total) + " kcal",
                                 symbol: "sum", color: Kern.energy)
                        KernCell(label: "Resting", value: snapshot.restingHr.map { "\($0) bpm" } ?? "–", symbol: "heart", color: Kern.heart)
                        KernCell(label: "Steps", value: snapshot.steps.map { $0.formatted() } ?? "–", symbol: "figure.walk", color: Kern.light)
                    }
                }
            }
        } else {
            KernEmpty(title: "Today", symbol: "circle.dotted", color: Kern.light)
        }
    }
}

// MARK: Widgets

private func kernWidget<Content: View>(kind: String, name: String, about: String,
                                       @ViewBuilder view: @escaping (KernEntry) -> Content) -> some WidgetConfiguration {
    StaticConfiguration(kind: kind, provider: KernProvider()) { entry in
        view(entry).containerBackground(Kern.surface, for: .widget)
    }
    .configurationDisplayName(name)
    .description(about)
    .supportedFamilies([.systemSmall, .systemMedium])
}

struct KernTodayWidget: Widget {
    var body: some WidgetConfiguration {
        kernWidget(kind: "KernTodayWidget", name: "Today", about: "Sleep, active energy, heart rate and Charge.") { KernTodayView(entry: $0) }
    }
}

struct KernEnergyWidget: Widget {
    var body: some WidgetConfiguration {
        kernWidget(kind: "KernEnergyWidget", name: "Energy", about: "Active energy against your usual day, and the day by hour.") { KernEnergyView(entry: $0) }
    }
}

struct KernSleepWidget: Widget {
    var body: some WidgetConfiguration {
        kernWidget(kind: "KernSleepWidget", name: "Sleep", about: "Last night's stages, time asleep and Rest.") { KernSleepView(entry: $0) }
    }
}

struct KernHeartWidget: Widget {
    var body: some WidgetConfiguration {
        kernWidget(kind: "KernHeartWidget", name: "Heart", about: "The latest heart rate, resting rate and the day's curve.") { KernHeartView(entry: $0) }
    }
}
