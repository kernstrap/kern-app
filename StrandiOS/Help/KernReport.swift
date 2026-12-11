import Foundation
import SwiftUI
import UIKit
import UserNotifications
import WhoopStore

// LOCAL PATCH (Kern 1.1.4): "Send a report" (Settings › Help). Reports go to their own small service with a key
// that can only send reports, never to the sync server. Nothing leaves the phone until Send, and the review
// screen shows what goes. One report every 10 minutes from a phone; one that cannot be sent waits on the phone
// and is tried again.

enum KernReportSpan: String, CaseIterable, Identifiable {
    case day = "24h", threeDays = "3d", week = "7d"
    var id: String { rawValue }
    var seconds: TimeInterval { switch self { case .day: 86_400; case .threeDays: 3 * 86_400; case .week: 7 * 86_400 } }
    var title: String {
        switch self {
        case .day: String(localized: "24 hours")
        case .threeDays: String(localized: "3 days")
        case .week: String(localized: "7 days")
        }
    }
}

struct KernReportDraft {
    var note = ""
    var details = true
    var log = true
    var span: KernReportSpan = .threeDays
    var night = true
    var freezes = true   // Kern 1.1.5: the freezes and crashes iOS recorded (KernDiagnostics)
    var contact = ""
}

/// What will be sent, built once for the review screen and sent exactly as reviewed.
struct KernPreparedReport {
    let nonce: String
    let body: Data              // deflated JSON, at most `KernReports.maxBody`
    let note: String
    let detailsLine: String?
    let logText: String?
    let logLines: Int
    let logTrimmed: Bool
    let nightLine: String?
    let freezesLine: String?
    let contact: String?
}

@MainActor
final class KernReports: ObservableObject {
    static let shared = KernReports()

    static let maxBody = 1_000_000
    static let cooldown: TimeInterval = 600
    private static let lastSentKey = "kern.report.lastSent"
    private static let sentKey = "kern.report.sent"

    @Published private(set) var pending = 0
    @Published private(set) var lastSent: Date?

    // LOCAL PATCH (Kern 1.1.6): `deleteCode` is the code the service gave this report, the only proof that this phone
    // sent it (the report key is in every copy of the app). Reports sent before 1.1.6 have none and can't be deleted.
    struct Sent: Codable, Identifiable { let id: String; let at: Double; let title: String; var deleteCode: String? = nil }

    private init() {
        let stamp = UserDefaults.standard.double(forKey: Self.lastSentKey)
        lastSent = stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil
        pending = Self.pendingFiles().count
    }

    // MARK: Where it goes

    private static func setting(_ key: String) -> String {
        let built = (Bundle.main.infoDictionary?[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return built.hasPrefix("$(") ? "" : built
    }

    static var endpoint: URL? {
        var host = setting("KernReportsHost")
        guard !host.isEmpty else { return nil }
        if !host.contains("://") { host = "https://" + host }
        while host.hasSuffix("/") { host.removeLast() }
        return URL(string: host + "/r")
    }

    static var key: String { setting("KernReportsKey") }
    static var configured: Bool { endpoint != nil && !key.isEmpty }

    var nextAllowed: Date? {
        guard let lastSent else { return nil }
        let next = lastSent.addingTimeInterval(Self.cooldown)
        return next > Date() ? next : nil
    }

    var sentReports: [Sent] {
        guard let data = UserDefaults.standard.data(forKey: Self.sentKey) else { return [] }
        return (try? JSONDecoder().decode([Sent].self, from: data)) ?? []
    }

    // MARK: Building

    func prepare(_ draft: KernReportDraft) async -> KernPreparedReport {
        let note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        let contact = draft.contact.trimmingCharacters(in: .whitespacesAndNewlines)
        var payload: [String: Any] = ["nonce": UUID().uuidString, "note": note]
        var detailsLine: String?
        if draft.details {
            let details = await Self.details()
            payload["details"] = details
            detailsLine = ["app", "device", "os", "strap"].compactMap { details[$0] }.joined(separator: " · ")
        }
        var nightLine: String?
        if draft.night, let night = await Self.lastNight() {
            payload["night"] = night.json
            nightLine = night.line
        }
        var freezesLine: String?
        if draft.freezes {
            let since = Date().addingTimeInterval(-(draft.log ? draft.span.seconds : KernReportSpan.week.seconds))
            let found = await Task.detached(priority: .userInitiated) { Self.diagnostics(since: since) }.value
            if !found.items.isEmpty {
                payload["diagnostics"] = found.items
                freezesLine = found.line
            } else {
                freezesLine = String(localized: "None recorded in that time")
            }
        }
        if !contact.isEmpty { payload["contact"] = contact }
        var logText: String?
        if draft.log, let live = AppModel.shared?.live {
            let since = Date().addingTimeInterval(-draft.span.seconds)
            let raw = live.exportableLogText(extraHeaderLines: ["Report log: last \(draft.span.title)"], since: since)
            logText = await Task.detached(priority: .userInitiated) { Self.withoutFigures(raw) }.value
            payload["logSpan"] = draft.span.rawValue
        }
        let nonce = payload["nonce"] as! String
        let built = await Task.detached(priority: .userInitiated) { () -> (Data, String?, Bool) in
            Self.fit(payload: payload, log: logText)
        }.value
        let lines = built.1.map { $0.split(separator: "\n", omittingEmptySubsequences: false).count } ?? 0
        return KernPreparedReport(nonce: nonce, body: built.0, note: note, detailsLine: detailsLine,
                                  logText: built.1, logLines: lines, logTrimmed: built.2,
                                  nightLine: nightLine, freezesLine: freezesLine,
                                  contact: contact.isEmpty ? nil : contact)
    }

    /// The kept iOS reports since `since`, newest first, within 600 KB of JSON (their call stacks are the point, so a
    /// report is sent whole or not at all), and one line saying what they are.
    nonisolated private static func diagnostics(since: Date) -> (items: [[String: Any]], line: String) {
        var items: [[String: Any]] = []
        var kinds: [String] = []
        var bytes = 0
        for (entry, url) in KernDiagnostics.entries(since: since) {
            guard let data = try? Data(contentsOf: url), bytes + data.count <= 600_000,
                  let json = try? JSONSerialization.jsonObject(with: data) else { continue }
            bytes += data.count
            items.append(["at": entry.at, "kinds": entry.kinds, "appVersion": entry.appVersion, "payload": json])
            kinds += entry.kinds
        }
        let hangs = kinds.filter { $0.hasPrefix("hang") }.count
        let crashes = kinds.filter { $0.hasPrefix("crash") }.count
        let other = kinds.count - hangs - crashes
        var parts: [String] = []
        if hangs > 0 { parts.append(hangs == 1 ? String(localized: "1 freeze") : String(localized: "\(hangs) freezes")) }
        if crashes > 0 { parts.append(crashes == 1 ? String(localized: "1 crash") : String(localized: "\(crashes) crashes")) }
        if other > 0 { parts.append(String(localized: "\(other) other")) }
        return (items, parts.joined(separator: ", "))
    }

    /// Deflates the report; a log that would push it past 1 MB keeps its newest part (said in its first line).
    nonisolated private static func fit(payload: [String: Any], log: String?) -> (Data, String?, Bool) {
        var log = log
        var trimmed = false
        for _ in 0..<6 {
            var body = payload
            if let log { body["log"] = log }
            let json = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
            let packed = (try? (json as NSData).compressed(using: .zlib) as Data) ?? json
            guard packed.count > maxBody * 95 / 100, let current = log, !current.isEmpty else {
                return (packed, log, trimmed)
            }
            let keep = Int(Double(current.utf8.count) * Double(maxBody) * 0.85 / Double(packed.count))
            var tail = String(decoding: current.utf8.suffix(max(0, keep)), as: UTF8.self)
            if let cut = tail.firstIndex(of: "\n") { tail = String(tail[tail.index(after: cut)...]) }
            log = "(Kern: the log was trimmed to its newest part to fit 1 MB)\n" + tail
            trimmed = true
        }
        var body = payload
        body["log"] = nil
        let json = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
        return ((try? (json as NSData).compressed(using: .zlib) as Data) ?? json, nil, true)
    }

    /// The log says what the app did, not the wearer's figures: heart rate and similar numbers are blanked, and
    /// (LOCAL PATCH, Kern 1.1.12, security audit) the labelled score, sleep, energy and body figures too. A figure
    /// the log prints without one of these labels still goes; the screen says "heart figures are blanked", which
    /// stays true.
    nonisolated static func withoutFigures(_ text: String) -> String {
        var out = text
        let patterns = [
            (#"\b\d{2,3}(\.\d+)?\s?bpm\b"#, "• bpm"),
            (#"\b(hr|rhr|bpm|hrv|rmssd|sdnn|spo2|resp|temp|skinTemp|ibi|rr)(\s?[=:]\s?)-?\d+(\.\d+)?"#, "$1$2•"),
            (#"\b(recovery|strain|score|sleepScore|readiness|efficiency|deep|rem|light|awake|asleep|kcal|calories|activeKcal|steps|weight|weightKg|bodyFat|vo2|vo2max)(\s?[=:]\s?)-?\d+(\.\d+)?"#, "$1$2•"),
            (#"\b\d+(\.\d+)?\s?(kcal|steps)\b"#, "• $2"),
        ]
        for (pattern, template) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            out = regex.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: template)
        }
        return out
    }

    private static func details() async -> [String: String] {
        var info: [String: String] = [:]
        info["app"] = LiveState.buildStamp ?? "Kern"
        var system = utsname()
        uname(&system)
        info["device"] = withUnsafeBytes(of: &system.machine) { raw in
            String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
        }
        info["os"] = "iOS " + UIDevice.current.systemVersion
        if let registry = AppModel.shared?.deviceRegistry,
           let device = registry.devices.first(where: { $0.id == registry.activeDeviceId }) {
            info["strap"] = device.model
        }
        return info
    }

    private struct Night { let json: [String: Any]; let line: String }

    /// The most recent night Kern worked out: its times, whether it was corrected, and its stages. No heart figures.
    private static func lastNight() async -> Night? {
        guard let repo = AppModel.shared?.repo else { return nil }
        let now = Int(Date().timeIntervalSince1970)
        // Imported nights and the ones Kern computed from the strap (a Bluetooth-only strap has only the latter).
        let imported = await repo.sleepSessions(from: now - 36 * 3600, to: now, limit: 20)
        let computed = await repo.computedSleepSessions(from: now - 36 * 3600, to: now, limit: 20)
        guard let night = (imported + computed).max(by: { $0.endTs < $1.endTs }) else { return nil }
        var json: [String: Any] = ["start": night.effectiveStartTs, "end": night.endTs,
                                   "detectedStart": night.startTs, "corrected": night.userEdited,
                                   "tz": TimeZone.current.secondsFromGMT()]
        if let efficiency = night.efficiency { json["efficiency"] = efficiency }
        if let sparse = night.stagingSparse { json["sparseMotion"] = sparse }
        if let stages = night.stagesJSON, stages.utf8.count < 40_000 { json["stages"] = stages }
        let format = Date.FormatStyle(date: .omitted, time: .shortened)
        let start = Date(timeIntervalSince1970: TimeInterval(night.effectiveStartTs)).formatted(format)
        let end = Date(timeIntervalSince1970: TimeInterval(night.endTs)).formatted(format)
        return Night(json: json, line: "\(start) – \(end)" + (night.userEdited ? String(localized: ", corrected") : ""))
    }

    // MARK: Sending

    enum Outcome { case sent(String), waiting }

    /// Kept on the phone first, then sent; one that cannot go now is sent by `retryPending`.
    func send(_ report: KernPreparedReport) async -> Outcome {
        let file = Self.folder.appendingPathComponent(report.nonce + ".report")
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try? report.body.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        lastSent = Date()
        UserDefaults.standard.set(lastSent!.timeIntervalSince1970, forKey: Self.lastSentKey)
        let title = report.note.components(separatedBy: .newlines).first.map { String($0.prefix(80)) } ?? ""
        if let (id, code) = await Self.upload(report.body) {
            try? FileManager.default.removeItem(at: file)
            remember(Sent(id: id, at: Date().timeIntervalSince1970, title: title, deleteCode: code))
            pending = Self.pendingFiles().count
            return .sent(id)
        }
        pending = Self.pendingFiles().count
        return .waiting
    }

    func retryPending() async {
        for file in Self.pendingFiles() {
            guard let body = try? Data(contentsOf: file) else { continue }
            guard let (id, code) = await Self.upload(body) else { break }
            try? FileManager.default.removeItem(at: file)
            remember(Sent(id: id, at: Date().timeIntervalSince1970, title: String(localized: "Sent later"), deleteCode: code))
        }
        pending = Self.pendingFiles().count
    }

    private func remember(_ sent: Sent) {
        // LOCAL PATCH (Kern 1.1.6): a retry answers with the same id and a fresh code, so the newer entry replaces it.
        let list = Array(([sent] + sentReports.filter { $0.id != sent.id }).prefix(20))
        UserDefaults.standard.set(try? JSONEncoder().encode(list), forKey: Self.sentKey)
        objectWillChange.send()
    }

    // LOCAL PATCH (Kern 1.1.6): delete a sent report from the service and from this list. Already gone on the
    // service (404) counts as deleted; anything else leaves the row as it is.
    enum DeleteOutcome { case deleted, failed }

    func delete(_ sent: Sent) async -> DeleteOutcome {
        guard let endpoint = Self.endpoint, !Self.key.isEmpty, let code = sent.deleteCode else { return .failed }
        var request = URLRequest(url: endpoint.appendingPathComponent(sent.id), timeoutInterval: 30)
        request.httpMethod = "DELETE"
        request.setValue(Self.key, forHTTPHeaderField: "X-Kern-Report")
        request.setValue(code, forHTTPHeaderField: "X-Kern-Delete")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode else { return .failed }
        // Only the service's own answers count: {"deleted": id}, or a 404 saying the report is already gone. Anything
        // else (a proxy's sign-in page answers 200 with HTML) leaves the row where it is.
        let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let deleted = status == 200 && answer?["deleted"] as? String == sent.id
        let gone = status == 404 && answer?["error"] as? String == "no such report"
        guard deleted || gone else { return .failed }
        let list = sentReports.filter { $0.id != sent.id }
        UserDefaults.standard.set(try? JSONEncoder().encode(list), forKey: Self.sentKey)
        objectWillChange.send()
        return .deleted
    }

    private static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("KernReports", isDirectory: true)
    }

    private static func pendingFiles() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return urls.filter { $0.pathExtension == "report" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// The report id and its delete code, or nil when it could not be sent now (no network, the service refused for
    /// the moment). LOCAL PATCH (Kern 1.1.6): the delete code.
    private static func upload(_ body: Data) async -> (id: String, deleteCode: String?)? {
        guard let endpoint, !key.isEmpty else { return nil }
        var request = URLRequest(url: endpoint, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "X-Kern-Report")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("deflate", forHTTPHeaderField: "Content-Encoding")
        request.httpBody = body
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = answer["id"] as? String else { return nil }
        return (id, answer["delete"] as? String)
    }
}

// MARK: - Screens

struct KernReportView: View {
    @ObservedObject private var reports = KernReports.shared
    @State private var draft = KernReportDraft()
    @State private var prepared: KernPreparedReport?
    @State private var preparing = false
    @State private var outcome: KernReports.Outcome?
    // LOCAL PATCH (Kern 1.1.6): deleting a sent report.
    @State private var deleting: KernReports.Sent?
    @State private var deletingNow = false
    @State private var deleteFailed = false
    @FocusState private var noteFocused: Bool

    var body: some View {
        StatementScreen {
            if let outcome {
                sentView(outcome)
            } else if let prepared {
                review(prepared)
            } else {
                write
            }
        }
        .kernPage("Send a report")
    }

    // Write it

    private var write: some View {
        VStack(alignment: .leading, spacing: 14) {
            StatementHeader(title: "Send a report", subtitle: "")
            StatementCard {
                ZStack(alignment: .topLeading) {
                    if draft.note.isEmpty {
                        Text("What went wrong, and when?").font(.kern(.body)).foregroundStyle(Statement.dim)
                            .padding(.top, 8).padding(.leading, 5)
                    }
                    TextEditor(text: $draft.note)
                        .font(.kern(.body)).foregroundStyle(Statement.text)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 120)
                        .focused($noteFocused)
                }
            }
            StatementSectionLabel(text: "Add to it")
            StatementCard {
                toggle("App and phone details", "Kern's version, the iPhone model and iOS, the strap model", $draft.details)
                StatementRule()
                toggle("The strap log", "Connection and sync lines; heart figures are blanked", $draft.log)
                if draft.log {
                    Picker("How far back", selection: $draft.span) {
                        ForEach(KernReportSpan.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.bottom, 10)
                }
                StatementRule()
                toggle("Freezes and crashes", "What iOS recorded about Kern stopping or freezing, with what the app was doing", $draft.freezes)
                StatementRule()
                toggle("Last night's details", "Sleep times and stages Kern worked out", $draft.night)
            }
            StatementSectionLabel(text: "An email for a reply")
            StatementCard {   // without one the report is anonymous (said under the card)
                TextField("Optional", text: $draft.contact)
                    .font(.kern(.body)).foregroundStyle(Statement.text)
                    .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(.vertical, 10)
            }
            note("Without one the report is anonymous.")
            primary(preparing ? "Getting it ready…" : "Review", enabled: !preparing && !draft.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                noteFocused = false
                preparing = true
                Task {
                    prepared = await reports.prepare(draft)
                    preparing = false
                }
            }
            if !KernReports.configured {
                note("This build has no report address, so a report waits on this phone.")
            }
            if reports.pending > 0 {
                note(reports.pending == 1 ? "One report is waiting to be sent." : "\(reports.pending) reports are waiting to be sent.")
            }
            if !reports.sentReports.isEmpty {
                StatementSectionLabel(text: "Sent from this phone")
                StatementCard {
                    ForEach(Array(reports.sentReports.prefix(5).enumerated()), id: \.element.id) { index, sent in
                        if index > 0 { StatementRule() }
                        // LOCAL PATCH (Kern 1.1.6): a bin for reports that can be deleted (sent from 1.1.6 on).
                        HStack(spacing: 8) {
                            StatementRow(label: sent.title, detail: Date(timeIntervalSince1970: sent.at).formatted(date: .abbreviated, time: .shortened),
                                         value: sent.id)
                            if sent.deleteCode != nil {
                                Button {
                                    deleteFailed = false
                                    deleting = sent
                                } label: {
                                    Image(systemName: "trash").font(.kern(.subheadline)).foregroundStyle(Statement.dim)
                                        .frame(width: 36, height: 36).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(deletingNow)
                                .accessibilityLabel(Text("Delete report \(sent.id)"))
                            }
                        }
                    }
                }
                if deleteFailed {
                    note("Couldn't reach the server, so the report is still there. Try again when you're online.")
                } else {
                    note("Deleting a report removes it from this phone and from the developer's server.")
                }
            }
        }
        .task { await reports.retryPending() }
        // LOCAL PATCH (Kern 1.1.6): confirm before deleting.
        .confirmationDialog("Delete this report?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { sent in
            Button("Delete", role: .destructive) {
                deletingNow = true
                Task {
                    deleteFailed = await reports.delete(sent) == .failed
                    deletingNow = false
                    deleting = nil
                }
            }
            Button("Keep it", role: .cancel) { deleting = nil }
        } message: { _ in
            Text("It is removed from this phone and from the developer's server.")
        }
    }

    // Review

    private func review(_ report: KernPreparedReport) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            StatementHeader(title: "Review", subtitle: "What will be sent")
            StatementCard {
                Text("\u{201C}\(report.note)\u{201D}").font(.kern(.body)).foregroundStyle(Statement.text)
                    .padding(.vertical, 8).fixedSize(horizontal: false, vertical: true)
                if let line = report.detailsLine {
                    StatementRule()
                    StatementRow(label: "Details", detail: line, value: "")
                }
                if let log = report.logText {
                    StatementRule()
                    NavigationLink {
                        KernReportLogView(text: log)
                    } label: {
                        StatementRow(label: "Strap log, last \(draft.span.title)",
                                     detail: "\(report.logLines.formatted()) lines" + (report.logTrimmed ? ", trimmed to fit" : ""),
                                     value: "View")
                    }
                    .buttonStyle(.kernPlain)
                }
                if let freezes = report.freezesLine {
                    StatementRule()
                    StatementRow(label: "Freezes and crashes", detail: freezes, value: "")
                }
                if let night = report.nightLine {
                    StatementRule()
                    StatementRow(label: "Last night", detail: night, value: "")
                }
                if let contact = report.contact {
                    StatementRule()
                    StatementRow(label: "Reply to", detail: contact, value: "")
                }
                StatementRule()
                StatementRow(label: "Size", value: ByteCountFormatter.string(fromByteCount: Int64(report.body.count), countStyle: .file))
                StatementRule()
                StatementRow(label: "To", detail: "Kern's developer, nobody else", value: "")
            }
            if KernExample.active {   // LOCAL PATCH (Kern 1.1.8): nothing goes out from the example
                primary("Send", enabled: false) {}
                note("Reports can't be sent while you look around with example data. Leave the example first, with the button at the top.")
            } else if let next = reports.nextAllowed {
                primary("Send", enabled: false) {}
                note("One report every 10 minutes from this phone. You can send this at \(next.formatted(date: .omitted, time: .shortened)).")
            } else {
                primary("Send", enabled: true) {
                    Task { outcome = await reports.send(report) }
                }
                note("One report every 10 minutes from this phone. If it can't be sent now, it waits and tries again.")
            }
            Button("Change it") { prepared = nil }
                .font(.kern(.body)).foregroundStyle(Statement.accent).buttonStyle(.kernPlain)
                .frame(maxWidth: .infinity)
        }
    }

    // Sent

    private func sentView(_ outcome: KernReports.Outcome) -> some View {
        VStack(spacing: 12) {
            StatementHeader(title: "Send a report", subtitle: "").frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: {
                if case .sent = outcome { return "checkmark.circle.fill" } else { return "clock.fill" }
            }())
            .font(.system(size: 54)).foregroundStyle(Statement.accent).padding(.top, 30)
            switch outcome {
            case .sent(let id):
                Text("Sent").font(.kern(.title2, .semibold)).foregroundStyle(Statement.text)
                Text("Report \(id). Mention it if you write about this.").font(.kern(.body)).foregroundStyle(Statement.dim)
                    .multilineTextAlignment(.center).padding(.horizontal, 16)
            case .waiting:
                Text("Waiting to send").font(.kern(.title2, .semibold)).foregroundStyle(Statement.text)
                Text("It couldn't be sent just now. It is kept on this phone and sent the next time Kern opens with a connection.")
                    .font(.kern(.body)).foregroundStyle(Statement.dim).multilineTextAlignment(.center).padding(.horizontal, 16)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // Pieces

    private func toggle(_ title: String, _ detail: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.kern(.body)).foregroundStyle(Statement.text)
                Text(detail).font(.kern(.footnote)).foregroundStyle(Statement.dim).fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(Statement.accent)
        .padding(.vertical, 8)
    }

    private func primary(_ title: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.kern(.body, .semibold)).foregroundStyle(enabled ? Color.black : Statement.dim)
                .frame(maxWidth: .infinity).padding(.vertical, 14)
                .background(enabled ? Statement.accent : Statement.accent.opacity(0.18), in: Capsule())
        }
        .buttonStyle(.kernPlain)
        .disabled(!enabled)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The log exactly as it will be sent.
struct KernReportLogView: View {
    let text: String
    var body: some View {
        ScrollView {
            Text(text.count > 400_000 ? "…" + String(text.suffix(400_000)) : text)
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(Statement.text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        }
        .background(Statement.ground.ignoresSafeArea())
        .navigationTitle("Strap log")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - New reports, for the developer's own phone

/// The dashboard server adds the newest open report to every sync reply (only the owner's build syncs there), and a
/// new one becomes an ordinary notification. The first reply only sets the starting point, so reports that were
/// already there are not announced.
enum KernReportAlerts {
    private static let lastKey = "kern.report.alert.last"
    static let enabledKey = "kern.report.alert.enabled"

    static func take(_ reports: [String: Any]) {
        guard let latest = reports["latest"] as? [String: Any], let id = latest["id"] as? String else { return }
        let defaults = UserDefaults.standard
        let last = defaults.string(forKey: lastKey)
        guard last != id else { return }
        defaults.set(id, forKey: lastKey)
        guard last != nil, defaults.object(forKey: enabledKey) as? Bool ?? true else { return }
        let open = (reports["open"] as? NSNumber)?.intValue ?? 1
        let content = UNMutableNotificationContent()
        content.title = String(localized: "New report \(id)")
        content.body = (latest["note"] as? String).map { String($0.prefix(120)) } ?? ""
        if open > 1 { content.subtitle = String(localized: "\(open) open on your dashboard") }
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "kern.report.\(id)", content: content,
                                                                     trigger: nil))
    }
}
