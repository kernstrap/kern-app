import Foundation
import WhoopProtocol
import WhoopStore

// LOCAL PATCH 166 (not upstream): one record of everything Kern noticed or told the wearer. Before this a
// notice lived only as a notification (gone once dismissed) or in the bell's `UpdateStore`, which expires
// within days and which Kern never shows.
//
// Each notice is an event in the database (device `kern-notice`, kind `KERN_NOTICE`, payload
// `{"k": kind, "t": title, "b": body}`), so it is in the backups and reaches the dashboard with the sync. The
// Noticed page (`KernNoticedView`) lists the last 90 days. `AlertInbox.post` records every alert it posts
// (battery, illness, move, smart alarm, goals, backup); Kern's own notices record themselves.
enum KernNoticed {
    static let deviceId = "kern-notice"
    static let eventKind = "KERN_NOTICE"
    static let keepDays = 90
    /// The same notice again within this time is not recorded twice (an alert refreshed by every sync).
    static let repeatWindow: TimeInterval = 6 * 3_600
    private static let lastKey = "local.noticed.last"
    static let seenKey = "local.noticed.seen"

    enum Kind: String, CaseIterable {
        case sleep, tag, battery, illness, effort, activity, alarm, move, goal, backup, pattern, training, other

        var symbol: String {
            switch self {
            case .sleep: return "moon.fill"
            case .tag: return "tag.fill"
            case .battery: return "battery.25"
            case .illness: return "heart.text.square.fill"
            case .effort: return "flame.fill"
            case .activity: return "figure.walk"
            case .alarm: return "alarm.fill"
            case .move: return "figure.stand"
            case .goal: return "target"
            case .backup: return "externaldrive.fill"
            case .pattern: return "chart.line.uptrend.xyaxis"
            case .training: return "chart.bar.fill"
            case .other: return "bell.fill"
            }
        }

        var name: String {
            switch self {
            case .sleep: return "sleep"
            case .tag: return "your tags"
            case .battery: return "battery"
            case .illness: return "illness watch"
            case .effort: return "effort"
            case .activity: return "activity"
            case .alarm: return "alarm"
            case .move: return "move reminder"
            case .goal: return "goals"
            case .backup: return "backup"
            case .pattern: return "pattern"
            case .training: return "training load"
            case .other: return "Kern"
            }
        }
    }

    struct Notice: Identifiable, Equatable {
        let ts: Int
        let kind: Kind
        let title: String
        let body: String
        var id: String { "\(ts)|\(kind.rawValue)|\(title)" }
    }

    /// Set at launch; the store comes from it.
    @MainActor static weak var repo: Repository?

    /// Records a notice. Safe from any thread.
    static func record(_ kind: Kind, title: String, body: String, at date: Date = Date()) {
        Task { @MainActor in
            let key = "\(kind.rawValue)|\(title)"
            var last = UserDefaults.standard.dictionary(forKey: lastKey) as? [String: Double] ?? [:]
            if let previous = last[key], date.timeIntervalSince1970 - previous < repeatWindow { return }
            guard let store = await repo?.storeHandle() else { return }
            let payload = ["k": kind.rawValue, "t": title, "b": body]
            guard let data = try? JSONSerialization.data(withJSONObject: payload),
                  let json = String(data: data, encoding: .utf8) else { return }
            do {
                try await store.recordEvent(deviceId: deviceId, ts: Int(date.timeIntervalSince1970), kind: eventKind,
                                            payloadJSON: json)
            } catch { return }
            last[key] = date.timeIntervalSince1970
            last = last.filter { date.timeIntervalSince1970 - $0.value < 2 * 86_400 }
            UserDefaults.standard.set(last, forKey: lastKey)
            NotificationCenter.default.post(name: .kernNoticedChanged, object: nil)
        }
    }

    /// The last `keepDays`, newest first.
    @MainActor static func recent(now: Date = Date()) async -> [Notice] {
        guard let store = await repo?.storeHandle() else { return [] }
        let to = Int(now.timeIntervalSince1970) + 60
        let events = (try? await store.events(deviceId: deviceId, from: to - keepDays * 86_400, to: to, limit: 5_000)) ?? []
        return events.filter { $0.kind == eventKind }.compactMap { event -> Notice? in
            func text(_ key: String) -> String? { if case .string(let v)? = event.payload[key] { return v }; return nil }
            guard let title = text("t") else { return nil }
            return Notice(ts: event.ts, kind: Kind(rawValue: text("k") ?? "") ?? .other, title: title, body: text("b") ?? "")
        }
        .sorted { $0.ts > $1.ts }
    }

    /// Whether anything arrived since the page was last opened (the dot on the bell).
    @MainActor static func hasUnseen(_ notices: [Notice]) -> Bool {
        guard let newest = notices.first?.ts else { return false }
        return newest > UserDefaults.standard.integer(forKey: seenKey)
    }

    @MainActor static func markSeen(_ notices: [Notice]) {
        if let newest = notices.first?.ts { UserDefaults.standard.set(newest, forKey: seenKey) }
        NotificationCenter.default.post(name: .kernNoticedChanged, object: nil)
    }
}

extension Notification.Name {
    /// LOCAL PATCH 166: a notice was recorded or the list was read.
    static let kernNoticedChanged = Notification.Name("kern.noticed.changed")
}
