import SwiftUI
import Charts
import StrandAnalytics
import WhoopProtocol

// LOCAL PATCH 176: "Heart settled" on the Sleep page and its page of recent nights. The figures come from
// `KernHeartSettle` in the core; nothing here computes, scores or stores.

@MainActor
enum KernHeartSettleLoad {
    /// Nights on the page and behind "usually".
    static let recentNights = 14
    /// A night is about 22 000 samples at one a second; well above that so none is cut short.
    private static let sampleLimit = 80_000
    /// Finished nights do not change; the shown night is always read afresh.
    /// LOCAL PATCH 181: with the time each was worked out. A night under two days old is worked out again
    /// after half an hour, since its heart rate can still arrive with a late offload (a night out of range).
    private static var cache: [String: (night: KernHeartSettle.Night, at: Int)] = [:]

    static func night(start: Int, end: Int, repo: Repository) async -> KernHeartSettle.Night? {
        let hr = await repo.hrSamples(from: start, to: end, limit: sampleLimit)
        return KernHeartSettle.night(start: start, end: end, hr: hr)
    }

    /// The last nights (naps left out), oldest first, the same nights the body clock reads.
    static func recent(repo: Repository) async -> [KernHeartSettle.Night] {
        let nights = await KernBodyClock.load(repo: repo, nights: recentNights)
        let now = Int(Date().timeIntervalSince1970)
        var out: [KernHeartSettle.Night] = []
        for n in nights {
            let key = "\(n.start):\(n.end)"
            if let hit = cache[key], now - n.end > 48 * 3_600 || now - hit.at < 1_800 { out.append(hit.night); continue }
            guard let s = await night(start: n.start, end: n.end, repo: repo) else { continue }
            if now - n.end > 3 * 3_600 { cache[key] = (s, now) }
            out.append(s)
        }
        return out
    }

    static func usual(_ nights: [KernHeartSettle.Night]) -> Int? { KernHeartSettle.usualMinutes(nights) }

    static func within(_ minutes: Int) -> String { Statement.duration(minutes: Double(minutes)) }

    static func note(_ night: KernHeartSettle.Night, usual: Int?) -> String {
        let took = within(night.settledAfterMinutes)
        if night.settledLate {
            let usually = usual.map { u in u <= KernHeartSettle.lateMinutes ? "; it usually settles within \(within(u))" : "" } ?? ""
            return "Your heart took \(took) to settle after you fell asleep\(usually). A late meal, alcohol, a late workout or a cold coming on often keep it up."
        }
        let usually = usual.map { $0 <= KernHeartSettle.lateMinutes ? ", as it usually does" : "" } ?? ""
        return "Your heart settled within \(took) of falling asleep\(usually)."
    }
}

/// The Sleep page card: the night's heart rate in quarter hours, the band within 3 beats of its low, and
/// where it first got there.
struct KernHeartSettleCard: View {
    let night: KernHeartSettle.Night
    let usual: Int?

    var body: some View {
        StatementCard {
            KernPageLink("heart-settle") { KernHeartSettleView() } label: {
                HStack(alignment: .firstTextBaseline) {
                    Text("Heart settled").font(.kern(.headline))
                    Spacer(minLength: 8)
                    Text(KernHeartSettleLoad.within(night.settledAfterMinutes)).font(.kern(.headline))
                        .foregroundStyle(night.settledLate ? Statement.energy : Statement.dim)
                    Image(systemName: "chevron.right").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.dim)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.kernPlain)
            Text(KernHeartSettleLoad.note(night, usual: usual))
                .font(.kern(.footnote)).foregroundStyle(Statement.text)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
            KernHeartSettleChart(night: night).padding(.top, 10)
            HStack(spacing: 14) {
                Label { Text("settled") } icon: { Circle().fill(Statement.text).frame(width: 7, height: 7) }
                // The low's bpm is Resting's, shown above; only its time is new here.
                Label { Text("lowest at \(Statement.clock(Date(timeIntervalSince1970: TimeInterval(night.lowAt))))") } icon: {
                    Circle().strokeBorder(Statement.heart, lineWidth: 2).frame(width: 8, height: 8)
                }
            }
            .labelStyle(KernHeartSettleLegendStyle())
            .font(.kern(.caption)).foregroundStyle(Statement.dim).padding(.top, 6)
        }
    }
}

private struct KernHeartSettleLegendStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) { configuration.icon; configuration.title }
    }
}

struct KernHeartSettleChart: View {
    let night: KernHeartSettle.Night

    private struct Point: Identifiable {
        let id: Int
        let date: Date
        let bpm: Double
        let segment: Int
    }

    /// Quarter hours plotted at their middle; a gap starts a new segment so the line does not bridge it.
    private var points: [Point] {
        var out: [Point] = [], segment = 0, inGap = false
        for (i, v) in night.curve.enumerated() {
            guard let v else { inGap = true; continue }
            if inGap { segment += 1; inGap = false }
            let ts = night.start + i * KernHeartSettle.stepSeconds + KernHeartSettle.stepSeconds / 2
            out.append(Point(id: i, date: Date(timeIntervalSince1970: TimeInterval(min(ts, night.end))), bpm: v, segment: segment))
        }
        return out
    }

    var body: some View {
        let pts = points
        let low = night.low, top = max(pts.map(\.bpm).max() ?? low + 10, low + 8) + 2
        let settledIndex = night.settledAfterMinutes * 60 / KernHeartSettle.stepSeconds - 1
        let settled = pts.first { $0.id == settledIndex }
        let from = Date(timeIntervalSince1970: TimeInterval(night.start)), to = Date(timeIntervalSince1970: TimeInterval(night.end))
        Chart {
            RectangleMark(xStart: .value("From", from), xEnd: .value("To", to),
                          yStart: .value("Low", low), yEnd: .value("Band", low + KernHeartSettle.bandBpm))
                .foregroundStyle(Statement.heart.opacity(0.14))
            ForEach(pts) { p in
                LineMark(x: .value("Time", p.date), y: .value("bpm", p.bpm), series: .value("Segment", p.segment))
                    .foregroundStyle(Statement.heart)
                    .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            }
            if let settled {
                RuleMark(x: .value("Settled", settled.date))
                    .foregroundStyle(Statement.dim)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                PointMark(x: .value("Settled", settled.date), y: .value("bpm", settled.bpm))
                    .foregroundStyle(Statement.text).symbolSize(40)
            }
            PointMark(x: .value("Lowest", Date(timeIntervalSince1970: TimeInterval(night.lowAt + 150))), y: .value("bpm", low))
                .symbol { Circle().strokeBorder(Statement.heart, lineWidth: 2).background(Circle().fill(Statement.surface)).frame(width: 8, height: 8) }
        }
        .chartXScale(domain: from...to)
        .chartYScale(domain: (low - 2)...top)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisValueLabel(format: .dateTime.hour().minute()).foregroundStyle(Statement.dim)
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine().foregroundStyle(Statement.rule)
                AxisValueLabel().foregroundStyle(Statement.dim)
            }
        }
        .frame(height: 120)
        .accessibilityLabel("Heart rate through the night, settled within \(KernHeartSettleLoad.within(night.settledAfterMinutes))")
    }
}

/// The recent nights: how long each took to settle, and how it is worked out.
struct KernHeartSettleView: View {
    @EnvironmentObject private var repo: Repository
    @State private var nights: [KernHeartSettle.Night] = []
    @State private var loaded = false

    private static let dayLabel: DateFormatter = {
        let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEE d"); return f
    }()

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Heart overnight", subtitle: nights.isEmpty ? " " : "Your last \(nights.count) nights")
            if !nights.isEmpty {
                let usual = KernHeartSettleLoad.usual(nights)
                let late = nights.filter(\.settledLate).count
                StatementCard {
                    Text("Time to settle").font(.kern(.headline))
                    Text((usual.map { "Usually within \(KernHeartSettleLoad.within($0)). " } ?? "")
                         + "\(late) of the last \(nights.count) nights took longer than \(KernHeartSettleLoad.within(KernHeartSettle.lateMinutes)).")
                        .font(.kern(.footnote)).foregroundStyle(Statement.text).padding(.top, 2)
                    bars.padding(.top, 10)
                }
                StatementCard {
                    ForEach(Array(nights.reversed().prefix(7).enumerated()), id: \.offset) { i, n in
                        if i > 0 { StatementRule() }
                        HStack(alignment: .firstTextBaseline) {
                            Text(Self.dayLabel.string(from: Date(timeIntervalSince1970: TimeInterval(n.end))))
                            Text("· asleep \(Statement.clock(Date(timeIntervalSince1970: TimeInterval(n.start))))")
                                .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                            Spacer(minLength: 8)
                            Text(KernHeartSettleLoad.within(n.settledAfterMinutes)).fontWeight(.semibold)
                                .foregroundStyle(n.settledLate ? Statement.energy : Statement.text)
                        }
                        .padding(.vertical, 6)
                    }
                }
                Text("Settled is the first quarter hour after falling asleep whose heart rate came within 3 beats of the night's lowest five minutes, which is the reading shown as Resting. Orange is longer than \(KernHeartSettleLoad.within(KernHeartSettle.lateMinutes)). Usually is the middle of these nights. Only nights the strap recorded; naps are left out.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 4)
            } else if loaded {
                StatementCard { Text("No nights with heart rate yet.").font(.kern(.body)) }
            }
        }
        .task(id: SleepPresentationRevision(repo: repo)) {
            nights = await KernHeartSettleLoad.recent(repo: repo)
            loaded = true
        }
    }

    private var bars: some View {
        Chart {
            ForEach(Array(nights.enumerated()), id: \.offset) { _, n in
                BarMark(x: .value("Night", Self.dayLabel.string(from: Date(timeIntervalSince1970: TimeInterval(n.end)))),
                        y: .value("Minutes", n.settledAfterMinutes))
                    .foregroundStyle(n.settledLate ? Statement.energy : Statement.sleep)
                    .cornerRadius(3)
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0, 120, 240, 360]) { v in
                AxisGridLine().foregroundStyle(Statement.rule)
                AxisValueLabel { Text(v.as(Int.self).map { $0 == 0 ? "0" : "\($0 / 60) h" } ?? "").foregroundStyle(Statement.dim) }
            }
        }
        .chartXAxis {
            AxisMarks { _ in AxisValueLabel(orientation: .verticalReversed).foregroundStyle(Statement.dim) }
        }
        .frame(height: 170)
        .accessibilityLabel("Time to settle, night by night")
    }
}
