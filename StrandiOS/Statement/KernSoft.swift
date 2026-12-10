import SwiftUI
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

// LOCAL PATCH 185: the Soft look.
//
// Rounder cards without an edge line, thick rings that run from a topic's colour into its neighbour, a week
// strip over Today, tiles with a small chart, headings in ordinary case. The tokens stay in `KernNight` and
// `Statement`; this file holds the parts the pages share.

enum KernSoft {
    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(KernNight.rgb(r, g, b)) }

    /// The two ends of each topic's ring.
    static let sleep = [rgb(143, 139, 255), rgb(95, 180, 255)]
    static let charge = [rgb(52, 211, 153), rgb(163, 232, 107)]
    static let effort = [rgb(255, 157, 60), rgb(255, 95, 109)]
    /// LOCAL PATCH 190: the Heart page's ring.
    static let heart = [rgb(255, 90, 120), rgb(255, 150, 110)]
    /// A raised level, between calm and high.
    static let amber = rgb(255, 206, 84)

    /// A week of one daily figure ending on the day shown, oldest first, the shown day's own value last.
    /// One reading for Today's tiles and the Heart page's, so their averages are the same figure.
    /// LOCAL PATCH 202: `shownDay` is the day `shown` was measured on. A figure carried from last night (or read
    /// before 04:00) is yesterday's, and it was appended as today on top of yesterday's own row, so yesterday
    /// counted twice. `KernDayWindow` puts it on its own day; seven distinct days at most.
    @MainActor
    static func week(_ days: [DailyMetric], endingOn dayStart: Date, shown: Double?, shownDay: String? = nil,
                     value: (DailyMetric) -> Double?) -> [Double] {
        var byDay: [String: Double] = [:]
        for row in days where byDay[row.day] == nil { if let v = value(row) { byDay[row.day] = v } }
        // Noon, so the 04:00 day the row is stored under is this calendar day.
        let end = Repository.logicalDayKey(dayStart.addingTimeInterval(12 * 3600))
        return KernDayWindow.values(byDay: byDay, endingOn: end, count: 7, shown: shown, shownDay: shownDay)
    }

    /// The week's average once it has three days, as Today's tiles print it.
    static func weekAverage(_ series: [Double]) -> Int? {
        series.count >= 3 ? Int((series.reduce(0, +) / Double(series.count)).rounded()) : nil
    }

    /// The wash at the top of every page.
    static let wash = rgb(24, 34, 51)
    /// The note card's tint, top left.
    static let noteTint = rgb(31, 31, 54)

    /// One word for a Charge, on the thresholds `KernChargePlan.advice` uses.
    static func chargeWord(_ charge: Double) -> String {
        charge < KernChargePlan.lowCharge ? "Low" : charge < KernChargePlan.highCharge ? "Steady" : "High"
    }
}

/// A thick ring with whatever belongs inside it. `fraction` nil draws only the track.
struct KernRing<Content: View>: View {
    let fraction: Double?
    let colors: [Color]
    var diameter: CGFloat = 168
    var lineWidth: CGFloat = 14
    var glow = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        let lead = colors.first ?? Statement.accent
        ZStack {
            if glow {
                Circle()
                    .fill(RadialGradient(colors: [lead.opacity(0.34), lead.opacity(0)],
                                         center: .center, startRadius: diameter * 0.18, endRadius: diameter * 0.5))
            }
            Circle().stroke(Statement.raised, lineWidth: lineWidth)
            if let fraction, fraction > 0.01 {
                Circle()
                    .trim(from: 0, to: max(0.005, min(1, fraction)))
                    .stroke(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            content().padding(.horizontal, lineWidth + 6)
        }
        .padding(lineWidth / 2)
        .frame(width: diameter, height: diameter)
    }
}

/// A figure over its name, three to a row under a page's ring.
struct KernStat: View {
    let label: String
    let value: String
    var opens = false

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 3) {
                Text(label)
                if opens { Image(systemName: "info.circle").font(.system(size: 10, weight: .semibold)) }
            }
            .font(.kern(.caption)).foregroundStyle(Statement.dim)
            Text(value).font(.kern(.subheadline, .semibold)).monospacedDigit().foregroundStyle(Statement.text)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A small line over a fading fill, a dot on its last value. Fewer than two values draw nothing.
struct KernSpark: View {
    let values: [Double]
    let color: Color

    var body: some View {
        Canvas { context, size in
            guard values.count > 1, let low = values.min(), let high = values.max() else { return }
            let span = max(high - low, 0.0001)
            let step = size.width / CGFloat(values.count - 1)
            let points = values.enumerated().map { index, value in
                CGPoint(x: min(CGFloat(index) * step, size.width - 3),
                        y: size.height - 5 - CGFloat((value - low) / span) * (size.height - 10))
            }
            var line = Path()
            line.addLines(points)
            var area = line
            area.addLine(to: CGPoint(x: points[points.count - 1].x, y: size.height))
            area.addLine(to: CGPoint(x: 0, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(0.30), color.opacity(0)]),
                                                     startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            let end = points[points.count - 1]
            context.fill(Path(ellipseIn: CGRect(x: end.x - 3, y: end.y - 3, width: 6, height: 6)), with: .color(color))
        }
        .accessibilityHidden(true)
    }
}

/// LOCAL PATCH 190: the hours under a chart of the day, 00 at its leading edge and 24 at its trailing one.
struct KernHourAxis: View {
    var body: some View {
        HStack(spacing: 0) {
            ForEach([0, 6, 12, 18], id: \.self) { hour in
                Text(String(format: "%02d", hour)).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .overlay(alignment: .trailing) { Text("24") }
        .font(.kern(.caption2)).foregroundStyle(Statement.dim)
        .accessibilityHidden(true)
    }
}

/// The day's 24 hours as round-topped bars; hours still to come, and empty ones, are stubs in the track colour.
struct KernHourBars: View {
    let values: [Double]
    /// The last hour that has begun.
    let through: Int
    var drawn: CGFloat = 1
    var colors: [Color] = KernSoft.effort

    var body: some View {
        Canvas { context, size in
            let count = max(values.count, 1)
            let slot = size.width / CGFloat(count)
            let width = max(2, slot * 0.68)
            let peak = max(values.max() ?? 0, 1)
            for (hour, value) in values.enumerated() {
                // LOCAL PATCH 191: an hour with nothing in it is a stub in the track colour too. In the bar's own
                // colour, a past day's quiet evening read as a dashed line of energy.
                let future = hour > through || value < 0.5
                let height = future ? 3 : max(3, CGFloat(value / peak) * size.height * drawn)
                let rect = CGRect(x: CGFloat(hour) * slot + (slot - width) / 2, y: size.height - height, width: width, height: height)
                let bar = Path(roundedRect: rect, cornerRadius: width / 2, style: .continuous)
                if future {
                    context.fill(bar, with: .color(Statement.raised))
                } else {
                    context.fill(bar, with: .linearGradient(Gradient(colors: colors),
                                                            startPoint: CGPoint(x: rect.midX, y: size.height),
                                                            endPoint: CGPoint(x: rect.midX, y: 0)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Seven days over Today, each with its Charge as a small ring; a tap opens that day. The strip ends today
/// unless the day shown is older than that, in which case it ends three days after it.
struct KernWeekStrip: View {
    /// The Charge the page shows for the day it is on, so the strip's ring for that day is the same figure.
    let shownCharge: Double?

    @EnvironmentObject private var repo: Repository
    @ObservedObject private var selection = HealthDate.shared

    private var days: [Date] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let shown = calendar.startOfDay(for: selection.shown)
        let back = calendar.dateComponents([.day], from: shown, to: today).day ?? 0
        let end = back <= 6 ? today : min(today, calendar.date(byAdding: .day, value: 3, to: shown) ?? shown)
        return (0..<7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: end) }
    }

    var body: some View {
        let calendar = Calendar.current
        let shown = calendar.startOfDay(for: selection.shown)
        let byDay = Dictionary(repo.days.map { ($0.day, $0.recovery) }, uniquingKeysWith: { first, _ in first })
        // LOCAL PATCH 193: today's ring is the figure today's page gives (a score carried from the last night
        // included), whichever day is open. It was empty until today was opened and filled once it was.
        let today = calendar.startOfDay(for: Date())
        let todayKey = Repository.logicalDayKey(Date())
        let todayCharge = ChargeDisplay.resolve(days: repo.days,
                                                displayDay: repo.today ?? repo.days.last(where: { $0.day == todayKey }),
                                                selectedDayKey: todayKey, isToday: true).pct
        HStack(spacing: 0) {
            ForEach(days, id: \.self) { date in
                let isShown = date == shown
                // Noon, so the 04:00 day the row is stored under is this calendar day.
                let stored = byDay[Repository.logicalDayKey(date.addingTimeInterval(12 * 3600))] ?? nil
                let charge = isShown ? (shownCharge ?? stored) : (date == today ? todayCharge ?? stored : stored)
                Button { withAnimation(.snappy(duration: 0.35)) { selection.set(date) } } label: {
                    VStack(spacing: 5) {
                        Text(date.formatted(.dateTime.weekday(.narrow)))
                            .font(.kern(.caption2, .medium)).foregroundStyle(isShown ? Statement.text : Statement.dim)
                        KernRing(fraction: charge.map { $0 / 100 }, colors: KernSoft.charge, diameter: 28, lineWidth: 3.5) { EmptyView() }
                        Text(date.formatted(.dateTime.day()))
                            .font(.kern(.caption, .medium)).monospacedDigit()
                            .foregroundStyle(isShown ? Statement.text : Statement.body)
                    }
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .background(Capsule().fill(Color.white.opacity(isShown ? 0.09 : 0)).frame(width: 40))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                .accessibilityLabel(Statement.longDay(date) + (charge.map { ", Charge \(Int($0.rounded()))" } ?? ", no Charge"))
                .accessibilityAddTraits(isShown ? .isSelected : [])
            }
        }
    }
}

/// Where one input pushed the Charge: a dot left of the middle pulled it down, right of it lifted it.
struct KernDeltaTrack: View {
    let points: Int

    var body: some View {
        let tint: Color = points > 0 ? Statement.good : (points < 0 ? Statement.energy : Statement.dim)
        GeometryReader { proxy in
            let reach = max(-1, min(1, Double(points) / 10))
            ZStack(alignment: .leading) {
                Capsule().fill(Statement.raised).frame(height: 6)
                Capsule().fill(Color.white.opacity(0.16)).frame(width: 2, height: 10).offset(x: proxy.size.width / 2 - 1)
                Circle().fill(tint).frame(width: 12, height: 12)
                    .overlay(Circle().strokeBorder(Statement.surface, lineWidth: 2.5).padding(-2.5))
                    .offset(x: (proxy.size.width - 12) * CGFloat(0.5 + reach * 0.5))
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }
}

/// The sheet behind the round + beside the tab bar: the things Kern lets the wearer add by hand.
struct KernAddSheet: View {
    let onStartWorkout: () -> Void
    let onPastWorkout: () -> Void
    /// LOCAL PATCH 213: a weigh-in, the other thing logged every week (its home is Body).
    var onWeighIn: (() -> Void)? = nil
    var onJournal: (() -> Void)? = nil   // LOCAL PATCH 214

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add").font(.kern(size: 24, .medium)).tracking(-0.4)
                .padding(.horizontal, 4).padding(.top, 22)
                .accessibilityAddTraits(.isHeader)
            KernMoreList {
                Button(action: onStartWorkout) {
                    KernMoreRow(icon: "figure.walk", color: Statement.energy, title: "Start a workout",
                                detail: "Kern scores it from the strap while it runs")
                }
                Button(action: onPastWorkout) {
                    KernMoreRow(icon: "clock.arrow.circlepath", color: Statement.energy, title: "Add a past workout",
                                detail: "Scored from the strap for the time you pick")
                }
                if let onWeighIn {   // LOCAL PATCH 213
                    Button(action: onWeighIn) {
                        KernMoreRow(icon: "scalemass.fill", color: Statement.accent, title: "Log weight",
                                    detail: "A weigh-in, kept on the Body page")
                    }
                }
                if let onJournal {   // LOCAL PATCH 214
                    Button(action: onJournal) {
                        KernMoreRow(icon: "book.closed.fill", color: Statement.sleep, title: "Journal",
                                    detail: "Alcohol, caffeine, your own questions")
                    }
                }
            }
            .buttonStyle(.kernPlain)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Statement.ground.ignoresSafeArea())
        .foregroundStyle(Statement.text)
        .presentationDetents([.height(260 + (onWeighIn == nil ? 0 : 70) + (onJournal == nil ? 0 : 70))])   // LOCAL PATCH 213, 214: a row more each
        .presentationDragIndicator(.visible)
    }
}

// MARK: - LOCAL PATCH 191: the parts every topic page is built from
//
// Heart got its skeleton in patch 190 with these written into the page. Energy and Sleep follow it, so the
// tile, the thin bar, the one-line row and the small switch live here and the three pages share them.

/// Tiles side by side, each as tall as the tallest of them.
struct KernTileRow<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(alignment: .top, spacing: 12) { content() }
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// One figure as a tile: its name with an icon or a dot, the figure and its unit, a small chart or bar, and
/// one line of note. Two to a row (`KernTileRow`).
struct KernTile<Chart: View>: View {
    let label: String
    var icon: String?
    var dot: Color?
    var tint: Color
    var trailing: String?
    var opens: Bool
    let value: String
    var unit: String
    var note: String?
    var size: CGFloat
    /// LOCAL PATCH 192: an "i" in place of the chevron, for a tile that explains its figure.
    var info: Bool
    /// LOCAL PATCH 192: how many lines the note may take; the older tiles carry longer notes.
    var noteLines: Int
    @ViewBuilder var chart: () -> Chart

    init(label: String, icon: String? = nil, dot: Color? = nil, tint: Color = Statement.dim, trailing: String? = nil,
         opens: Bool = false, value: String, unit: String = "", note: String? = nil, size: CGFloat = 28,
         info: Bool = false, noteLines: Int = 1, @ViewBuilder chart: @escaping () -> Chart) {
        self.label = label; self.icon = icon; self.dot = dot; self.tint = tint; self.trailing = trailing
        self.opens = opens; self.value = value; self.unit = unit; self.note = note; self.size = size
        self.info = info; self.noteLines = noteLines
        self.chart = chart
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if let dot { Circle().fill(dot).frame(width: 8, height: 8) }
                if let icon {
                    Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(tint)
                        .accessibilityHidden(true)
                }
                Text(label).font(.kern(.footnote, .semibold)).foregroundStyle(Statement.text).lineLimit(1)
                Spacer(minLength: 4)
                if let trailing {
                    Text(trailing).font(.kern(.caption)).monospacedDigit().foregroundStyle(Statement.dim).lineLimit(1)
                }
                if opens || info {
                    Image(systemName: info ? "info.circle" : "chevron.right").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(info ? Statement.dim : Statement.faint)
                        .accessibilityHidden(true)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(.kern(size: size, .semibold)).tracking(-0.5).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                if !unit.isEmpty { Text(unit).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1) }
            }
            chart()
            if let note {
                Text(note).font(.kern(.caption)).foregroundStyle(Statement.dim)
                    .lineLimit(noteLines).minimumScaleFactor(noteLines == 1 ? 0.75 : 1)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 13)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .kernPane()
        .accessibilityElement(children: .combine)
    }
}

extension KernTile where Chart == EmptyView {
    init(label: String, icon: String? = nil, dot: Color? = nil, tint: Color = Statement.dim, trailing: String? = nil,
         opens: Bool = false, value: String, unit: String = "", note: String? = nil, size: CGFloat = 28,
         info: Bool = false, noteLines: Int = 1) {
        self.init(label: label, icon: icon, dot: dot, tint: tint, trailing: trailing, opens: opens, value: value,
                  unit: unit, note: note, size: size, info: info, noteLines: noteLines) { EmptyView() }
    }
}

/// A thin bar filled to a share of its width.
struct KernBar: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Statement.raised)
                if fraction > 0 {
                    Capsule().fill(color).frame(width: max(height, proxy.size.width * CGFloat(min(1, fraction))))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// A row inside a card: a name, a grey detail beside it (or under it when `stacked`), its figure at the
/// trailing edge. One size for every card's rows.
struct KernRow<Trailing: View>: View {
    let label: String
    var detail: String?
    var dot: Color?
    var stacked: Bool
    @ViewBuilder var trailing: () -> Trailing

    init(label: String, detail: String? = nil, dot: Color? = nil, stacked: Bool = false,
         @ViewBuilder trailing: @escaping () -> Trailing) {
        self.label = label; self.detail = detail; self.dot = dot; self.stacked = stacked; self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: stacked ? .center : .firstTextBaseline, spacing: 8) {
            if let dot {
                Circle().fill(dot).frame(width: 8, height: 8)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 }
            }
            if stacked {
                VStack(alignment: .leading, spacing: 1) {
                    Text(label).font(.kern(.subheadline))
                    if let detail {
                        Text(detail).font(.kern(.caption)).foregroundStyle(Statement.dim)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                Text(label).font(.kern(.subheadline))
                if let detail { Text(detail).font(.kern(.caption)).foregroundStyle(Statement.dim).lineLimit(1) }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }
}

extension KernRow where Trailing == Text {
    init(label: String, detail: String? = nil, dot: Color? = nil, stacked: Bool = false, value: String) {
        self.init(label: label, detail: detail, dot: dot, stacked: stacked) {
            Text(value).font(.kern(.subheadline, .semibold)).monospacedDigit()
        }
    }
}

/// A small switch between two or three views of one chart, at the trailing edge of the card's heading.
struct KernSegment: View {
    let labels: [String]
    @Binding var selection: Int
    /// LOCAL PATCH 192: across the whole width, for a range switch that stands on a line of its own.
    var fill = false

    var body: some View {
        HStack(spacing: 0) {
            ForEach(labels.indices, id: \.self) { index in
                Button { selection = index } label: {
                    Text(labels[index]).font(.kern(.caption, .medium))
                        .foregroundStyle(index == selection ? Statement.text : Statement.dim)
                        .lineLimit(1)
                        .padding(.horizontal, 10).padding(.vertical, fill ? 6 : 4)
                        .frame(maxWidth: fill ? .infinity : nil)
                        .background(Color.white.opacity(index == selection ? 0.14 : 0),
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        // Taller than it looks, so a thumb finds it.
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.kernPlain)
                .accessibilityAddTraits(index == selection ? .isSelected : [])
            }
        }
        .padding(.horizontal, 2)
        .background { RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Statement.raised).padding(.vertical, 6) }
        .padding(.vertical, -6)
    }
}
