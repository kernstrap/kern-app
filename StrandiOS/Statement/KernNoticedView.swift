import SwiftUI
import StrandAnalytics
import StrandCore
import WhoopStore

// LOCAL PATCH 166 (not upstream): the Noticed page, and the bell in the top bar that opens it (with a dot for
// anything new). The record itself is `KernNoticed`. Patterns come from the night tags (patch 163): a tag
// worn on four or more nights in the last 90 days, against the nights without it.

// LOCAL PATCH 263: the bell (`KernNoticedButton`) is gone; Noticed is on Progress and in More.

/// A tag's cost, from the tagged nights against the others.
struct KernTagPattern: Identifiable, Equatable {
    let tag: KernNightTag
    let nights: Int
    let restWith: Double
    let restWithout: Double
    let chargeWith: Double?
    let chargeWithout: Double?
    var id: String { tag.rawValue }

    static let minNights = 4

    /// `rest` and `charge` by wake day; `tagged` the wake days per tag.
    static func patterns(tagged: [KernNightTag: Set<String>], rest: [String: Double],
                         charge: [String: Double]) -> [KernTagPattern] {
        func mean(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }
        return tagged.compactMap { tag, days -> KernTagPattern? in
            guard tag != .nothing else { return nil }
            let with = days.compactMap { rest[$0] }
            let without = rest.filter { !days.contains($0.key) }.map(\.value)
            guard with.count >= minNights, without.count >= minNights,
                  let a = mean(with), let b = mean(without) else { return nil }
            return KernTagPattern(tag: tag, nights: with.count, restWith: a, restWithout: b,
                                  chargeWith: mean(days.compactMap { charge[$0] }),
                                  chargeWithout: mean(charge.filter { !days.contains($0.key) }.map(\.value)))
        }
        .sorted { ($0.restWithout - $0.restWith) > ($1.restWithout - $1.restWith) }
    }

    var line: String {
        // LOCAL PATCH 234: one phrase per measure, so a zero or a mixed pair reads plainly (it said
        // "costs you 0 Rest and 5 more Charge").
        func phrase(_ lower: Int, _ name: String) -> String {
            lower > 0 ? "\(lower) less \(name)" : lower < 0 ? "\(-lower) more \(name)" : "the same \(name)"
        }
        let d = Int((restWithout - restWith).rounded())
        guard let a = chargeWith, let b = chargeWithout else { return "\(tag.title) comes with \(phrase(d, "Rest"))" }
        let c = Int((b - a).rounded())
        if d == 0 && c == 0 { return "\(tag.title) made no difference to Rest or the next morning's Charge" }
        return "\(tag.title) comes with \(phrase(d, "Rest")) and \(phrase(c, "Charge")) the next morning"
    }
}

struct KernNoticedView: View {
    @EnvironmentObject private var repo: Repository
    @State private var notices: [KernNoticed.Notice] = []
    @State private var patterns: [KernTagPattern] = []
    @State private var loaded = false

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Noticed", subtitle: "Everything Kern told you, the last \(KernNoticed.keepDays) days")
            if !patterns.isEmpty {
                StatementSectionLabel(text: "Patterns from your tags")
                StatementCard {
                    ForEach(Array(patterns.enumerated()), id: \.element.id) { index, p in
                        if index > 0 { StatementRule() }
                        item(symbol: "chart.line.uptrend.xyaxis", color: Statement.sleep, title: p.line,
                             body: "Rest \(Int(p.restWith.rounded())) on \(p.nights) tagged nights, \(Int(p.restWithout.rounded())) on the others.",
                             foot: "pattern")
                    }
                }
            }
            ForEach(groups, id: \.day) { group in
                StatementSectionLabel(text: group.title)
                StatementCard {
                    ForEach(Array(group.notices.enumerated()), id: \.element.id) { index, n in
                        if index > 0 { StatementRule() }
                        item(symbol: n.kind.symbol, color: color(n.kind), title: n.title, body: n.body,
                             foot: "\(Statement.clock(Date(timeIntervalSince1970: TimeInterval(n.ts)))) · \(n.kind.name)")
                    }
                }
            }
            if loaded && notices.isEmpty {
                StatementCard {
                    // LOCAL PATCH 281: with patterns listed above, "Nothing yet" read as if the whole page
                    // were empty. It only ever meant the notices, so it says so when patterns are shown.
                    Text(patterns.isEmpty ? "Nothing yet" : "No other notices yet").font(.kern(.headline))
                    Text("Battery warnings, the illness watch, the morning question, found activities and your tags land here, and stay for \(KernNoticed.keepDays) days.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.top, 2)
                }
            }
            Text("Patterns need a tag on at least \(KernTagPattern.minNights) nights. They compare those nights with the untagged ones, so a tag used only on bad nights overstates its cost.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 4)
        }
        .task {
            notices = await KernNoticed.recent()
            KernNoticed.markSeen(notices)
            patterns = await loadPatterns()
            loaded = true   // LOCAL PATCH 281: after the patterns, so the empty card never shows before them
        }
    }

    private struct Group { let day: String; let title: String; let notices: [KernNoticed.Notice] }

    private var groups: [Group] {
        var order: [String] = [], byDay: [String: [KernNoticed.Notice]] = [:]
        for n in notices {
            let day = Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(n.ts)))
            if byDay[day] == nil { order.append(day) }
            byDay[day, default: []].append(n)
        }
        return order.map { day in
            let date = Date(timeIntervalSince1970: TimeInterval(byDay[day]![0].ts))
            let title = Calendar.current.isDateInToday(date) ? "Today"
                : (Calendar.current.isDateInYesterday(date) ? "Yesterday"
                   : date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
            return Group(day: day, title: title, notices: byDay[day]!)
        }
    }

    private func color(_ kind: KernNoticed.Kind) -> Color {
        switch kind {
        case .sleep, .tag, .pattern: return Statement.sleep
        case .battery, .activity, .effort, .training: return Statement.energy
        case .illness: return Statement.heart
        case .goal, .move: return Statement.good
        default: return Statement.dim
        }
    }

    /// LOCAL PATCH 195: a notice is stored with the words of its day. Kern says "Alarm" since patch 194, so the
    /// history does too, instead of "Smart alarm" beside a Settings page called Alarm. Shown, not rewritten.
    static func today(_ words: String) -> String {
        words.replacingOccurrences(of: "Smart alarm", with: "Alarm")
            .replacingOccurrences(of: "smart alarm", with: "alarm")
    }

    private func item(symbol: String, color: Color, title: String, body: String, foot: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.kern(.footnote, .semibold)).foregroundStyle(color)
                .frame(width: 30, height: 30).background(color.opacity(0.18), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.today(title)).font(.kern(.body, .semibold)).fixedSize(horizontal: false, vertical: true)
                if !body.isEmpty {
                    Text(Self.today(body)).font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
                }
                Text(foot).font(.kern(.caption)).foregroundStyle(Statement.dim)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }

    private func loadPatterns() async -> [KernTagPattern] {
        let entries = await repo.journalEntries(days: KernNoticed.keepDays)
        var tagged: [KernNightTag: Set<String>] = [:]
        for e in entries where e.answeredYes {
            if let tag = KernNightTag.from(question: e.question) { tagged[tag, default: []].insert(e.day) }
        }
        guard tagged.values.contains(where: { $0.count >= KernTagPattern.minNights }) else { return [] }
        let rest = Dictionary(await KernSleepScore.shared.series(repo: repo, days: KernNoticed.keepDays, readHealth: false)
            .map { ($0.day, $0.value) }, uniquingKeysWith: { _, b in b })
        var charge: [String: Double] = [:]
        for row in repo.days { if let r = row.recovery { charge[row.day] = r } }
        return KernTagPattern.patterns(tagged: tagged, rest: rest, charge: charge)
    }
}
