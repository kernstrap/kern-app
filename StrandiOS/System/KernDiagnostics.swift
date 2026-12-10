#if os(iOS)
import Foundation
import MetricKit

// LOCAL PATCH (Kern 1.1.5): the freezes and crashes iOS records for Kern, kept whole on this phone so "Send a report"
// can carry them. That file kept only one summary line each in the strap log; the stacks, which say which code was
// slow, were dropped. Nothing here leaves the phone except inside a report the wearer sends.
//
// Bounded: at most `maxFiles` reports and `maxBytes` together, the oldest removed first.
enum KernDiagnostics {
    static let maxFiles = 40
    static let maxBytes = 6 * 1024 * 1024

    struct Entry: Codable, Equatable {
        let file: String
        let kinds: [String]          // "hang 1.2s", "crash SIGSEGV", ...
        let at: Double               // when iOS says it happened (the payload's end), unix seconds
        let appVersion: String
    }

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("KernDiagnostics", isDirectory: true)
    }

    /// Keep one payload. The same payload again (iOS also returns it in `pastDiagnosticPayloads`) is kept once.
    static func store(_ payload: MXDiagnosticPayload) {
        let data = payload.jsonRepresentation()
        guard !data.isEmpty else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = Int(payload.timeStampEnd.timeIntervalSince1970)
        let name = "\(stamp)-\(Self.fnv(data)).json"
        let url = folder.appendingPathComponent(name)
        guard !fm.fileExists(atPath: url.path) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        var target = url
        try? target.setResourceValues(values)
        prune()
    }

    /// The kept reports that happened at or after `since`, newest first, with what each holds.
    static func entries(since: Date = .distantPast) -> [(entry: Entry, url: URL)] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "json" }.compactMap { url -> (Entry, URL)? in
            let name = url.deletingPathExtension().lastPathComponent
            guard let stamp = Double(name.split(separator: "-").first ?? ""), stamp >= since.timeIntervalSince1970,
                  let data = try? Data(contentsOf: url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            return (Entry(file: url.lastPathComponent, kinds: summary(json), at: stamp,
                          appVersion: version(json)), url)
        }
        .sorted { $0.0.at > $1.0.at }
    }

    /// "hang 1.2s", "crash EXC_BAD_ACCESS", "CPU exception", ... from a payload's JSON.
    static func summary(_ json: [String: Any]) -> [String] {
        var out: [String] = []
        for hang in json["hangDiagnostics"] as? [[String: Any]] ?? [] {
            let meta = hang["diagnosticMetaData"] as? [String: Any]
            out.append("hang " + ((meta?["hangDuration"] as? String) ?? ""))
        }
        for crash in json["crashDiagnostics"] as? [[String: Any]] ?? [] {
            let meta = crash["diagnosticMetaData"] as? [String: Any]
            let what = (meta?["exceptionType"] as? NSNumber).map { "exception \($0)" }
                ?? (meta?["signal"] as? NSNumber).map { "signal \($0)" } ?? ""
            out.append(("crash " + what).trimmingCharacters(in: .whitespaces))
        }
        if !(json["cpuExceptionDiagnostics"] as? [Any] ?? []).isEmpty { out.append("CPU exception") }
        if !(json["diskWriteExceptionDiagnostics"] as? [Any] ?? []).isEmpty { out.append("disk-write exception") }
        if !(json["appLaunchDiagnostics"] as? [Any] ?? []).isEmpty { out.append("slow launch") }
        return out.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func version(_ json: [String: Any]) -> String {
        for key in ["hangDiagnostics", "crashDiagnostics", "cpuExceptionDiagnostics",
                    "diskWriteExceptionDiagnostics", "appLaunchDiagnostics"] {
            if let first = (json[key] as? [[String: Any]])?.first,
               let meta = first["diagnosticMetaData"] as? [String: Any],
               let version = meta["appVersion"] as? String {
                return (meta["appBuildVersion"] as? String).map { "\(version) (\($0))" } ?? version
            }
        }
        return "?"
    }

    private static func prune() {
        let all = entries()
        var total = 0
        for (index, item) in all.enumerated() {
            let size = (try? item.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            total += size
            if index >= maxFiles || total > maxBytes { try? FileManager.default.removeItem(at: item.url) }
        }
    }

    private static func fnv(_ data: Data) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in data { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return String(hash, radix: 16)
    }
}
#endif
