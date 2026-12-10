import Foundation
import CryptoKit
import SwiftUI

// LOCAL PATCH. The coach's text-search model (Nomic, 344 MB) is no longer inside the app. The wearer can download
// it from the coach's Memory page: the same pinned file and checksum `Tools/bootstrap-nomic.sh` used, from its
// public page, through a background transfer like the exercise pack (it continues while Kern is closed and resumes
// after a failure). Until it is there the coach's memory uses keyword search, as it always did when the model was
// slow.
@MainActor
final class KernCoachModel: ObservableObject {
    static let shared = KernCoachModel()

    static let filename = "nomic-embed-text-v2-moe.Q4_K_M.gguf"
    static let source = URL(string: "https://huggingface.co/nomic-ai/nomic-embed-text-v2-moe-GGUF/resolve/ffbcf4c99e5d617dda10ec8c0e9f75754b0cbb80/nomic-embed-text-v2-moe.Q4_K_M.gguf")!
    static let sha256 = "b5fb2811647b8ef461519a68a3bf67014a84a66a130c8a2af9413ff9f06d3f22"
    static let expectedBytes: Int64 = 344_120_288
    static let backgroundIdentifier = "app.kern.coach-model"

    enum State: Equatable {
        case absent
        case downloading(Double)
        case checking
        case ready
        case failed(String)
    }

    @Published private(set) var state: State

    /// Where the downloaded model lives: Application Support, kept out of the iCloud backup.
    nonisolated static var installedURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("CoachModel", isDirectory: true).appendingPathComponent(filename)
    }

    /// The model the coach loads: one built into the app (a build made with it) or the downloaded one.
    nonisolated static var modelURL: URL {
        let name = (filename as NSString).deletingPathExtension
        if let bundled = Bundle.main.url(forResource: name, withExtension: "gguf") { return bundled }
        return installedURL
    }

    nonisolated static var isInstalled: Bool { FileManager.default.fileExists(atPath: modelURL.path) }

    private let downloader = ExerciseMediaDownloader(identifier: backgroundIdentifier, background: true)

    private init() {
        state = Self.isInstalled ? .ready : .absent
        attach()
        // A transfer still running from before (the app was closed) shows as downloading again.
        downloader.pendingTransfer { [weak self] running in
            guard running else { return }
            Task { @MainActor in if self?.state == .absent { self?.state = .downloading(0) } }
        }
    }

    private func attach() {
        downloader.attach(expectedBytes: Self.expectedBytes, onProgress: { [weak self] value in
            Task { @MainActor in self?.state = .downloading(value) }
        }, onCompletion: { [weak self] result in
            Task { @MainActor in await self?.finish(result) }
        })
    }

    func download() {
        guard state != .ready else { return }
        state = .downloading(0)
        downloader.start(url: Self.source)
    }

    func cancel() {
        downloader.discard()
        state = Self.isInstalled ? .ready : .absent
    }

    func remove() {
        try? FileManager.default.removeItem(at: Self.installedURL)
        state = Self.isInstalled ? .ready : .absent
        Task { await CoachSemanticMemory.shared.unload() }
    }

    private func finish(_ result: Result<URL, Error>) async {
        switch result {
        case .failure(let error):
            if case ExerciseMediaTransferError.cancelled = error { state = Self.isInstalled ? .ready : .absent; return }
            state = .failed(String(localized: "The download stopped. Tap to try again; it continues where it left off."))
        case .success(let file):
            state = .checking
            let target = Self.installedURL
            let ok = await Task.detached(priority: .utility) { () -> Bool in
                defer { try? FileManager.default.removeItem(at: file) }
                guard Self.digest(of: file) == Self.sha256 else { return false }
                let fm = FileManager.default
                try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.removeItem(at: target)
                do { try fm.moveItem(at: file, to: target) } catch { return false }
                var url = target
                var values = URLResourceValues(); values.isExcludedFromBackup = true
                try? url.setResourceValues(values)
                return true
            }.value
            state = ok ? .ready : .failed(String(localized: "The file did not match. Tap to download it again."))
        }
    }

    /// SHA-256 of a file read in 4 MB pieces, so 344 MB never sits in memory at once.
    nonisolated private static func digest(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = autoreleasepool { (try? handle.read(upToCount: 4 << 20)) ?? Data() }
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// The row on the coach's Memory page.
struct KernCoachModelRow: View {
    @ObservedObject private var model = KernCoachModel.shared

    var body: some View {
        StatementCard {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Smarter memory").font(.kern(.body)).foregroundStyle(Statement.text)
                    Text(detail).font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true)
                    if case .downloading(let value) = model.state {
                        ProgressView(value: value).tint(Statement.accent).padding(.top, 4)
                    }
                }
                Spacer(minLength: 8)
                trailing
            }
            .padding(.vertical, 8)
            if model.state == .ready, FileManager.default.fileExists(atPath: KernCoachModel.installedURL.path) {
                StatementRule()
                Button { model.remove() } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Remove the download").font(.kern(.body)).foregroundStyle(Statement.text)
                        Text("Back to matching words; frees 344 MB").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
                }
                .buttonStyle(.kernPlain)
            }
        }
        if model.state == .absent {
            Text("Without it the coach still remembers, by matching words.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim)
        }
    }

    private var detail: String {
        switch model.state {
        case .absent: return String(localized: "Finds what you told the coach by meaning, not just matching words. On this phone only.")
        case .downloading(let value):
            let done = Int((Double(KernCoachModel.expectedBytes) * value / 1_000_000).rounded())
            return String(localized: "Downloading · \(done) of 344 MB. You can leave this page.")
        case .checking: return String(localized: "Checking the download…")
        case .ready: return String(localized: "On this phone · 344 MB")
        case .failed(let text): return text
        }
    }

    @ViewBuilder private var trailing: some View {
        switch model.state {
        case .absent, .failed:
            pill(model.state == .absent ? "344 MB" : "Retry") { model.download() }
        case .downloading:
            pill("Cancel") { model.cancel() }
        case .checking:
            ProgressView().tint(Statement.dim)
        case .ready:
            Text("Ready").font(.kern(.footnote, .semibold)).foregroundStyle(Statement.good)
        }
    }

    private func pill(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.kern(.footnote, .semibold)).foregroundStyle(Statement.accent)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Statement.accent.opacity(0.16), in: Capsule())
        }
        .buttonStyle(.kernPlain)
    }
}
