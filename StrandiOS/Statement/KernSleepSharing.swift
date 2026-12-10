import SwiftUI
import StrandAnalytics
import WhoopStore

// LOCAL PATCH 235: "Share sleep answers". Off until he turns it on through the sheet that says what is sent. What a
// package holds is in `KernSleepShare`. Each night goes under its own random id, which only this phone knows, so
// "Delete what I sent" can take each one back.

struct KernSharedNight: Codable, Identifiable, Equatable {
    let start: Int              // the night as Kern had it: the key
    var kernEnd: Int
    var givenStart: Int?
    var givenEnd: Int?
    var answer: String
    let shareId: String
    var sentAt: Double?
    var bytes: Int?
    var id: Int { start }
}

@MainActor
final class KernSleepSharing: ObservableObject {
    static let shared = KernSleepSharing()
    static let enabledKey = "local.kern.sleepShare.enabled"
    private static let nightsKey = "local.kern.sleepShare.nights"
    /// Answers waiting longer than this are dropped rather than sent late with data that has aged out.
    private static let keepPending: TimeInterval = 14 * 86_400

    @Published private(set) var nights: [KernSharedNight] = []
    @Published private(set) var busy = false
    @Published var failure: String?

    static var available: Bool { KernStrengthSharing.available }
    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    private init() { load() }

    private func load() {
        let data = UserDefaults.standard.data(forKey: Self.nightsKey)
        nights = data.flatMap { try? JSONDecoder().decode([KernSharedNight].self, from: $0) } ?? []
    }

    private func save() {
        nights.sort { $0.start > $1.start }
        UserDefaults.standard.set(try? JSONEncoder().encode(nights), forKey: Self.nightsKey)
    }

    // MARK: Answers

    /// A night the wearer answered. Kept and sent only while sharing is on; a second answer for the same night
    /// replaces the first under the same id.
    func answered(kernStart: Int, kernEnd: Int, givenStart: Int?, givenEnd: Int?, answer: KernSleepShare.Answer,
                  model: AppModel) async {
        guard Self.available, Self.enabled else { return }
        if let i = nights.firstIndex(where: { abs($0.start - kernStart) <= 600 }) {
            nights[i].kernEnd = kernEnd; nights[i].givenStart = givenStart; nights[i].givenEnd = givenEnd
            nights[i].answer = answer.rawValue; nights[i].sentAt = nil
        } else {
            nights.append(KernSharedNight(start: kernStart, kernEnd: kernEnd, givenStart: givenStart, givenEnd: givenEnd,
                                          answer: answer.rawValue, shareId: UUID().uuidString.lowercased()))
        }
        save()
        await sendPending(model: model)
    }

    /// Sends what has not gone yet (an answer given offline). Called after each answer and when the app starts.
    func sendPending(model: AppModel) async {
        guard Self.available, Self.enabled, !busy, let base = KernSync.baseURL else { return }
        busy = true
        defer { busy = false }
        let cutoff = Int(Date().timeIntervalSince1970 - Self.keepPending)
        nights.removeAll { $0.sentAt == nil && $0.start < cutoff }
        for night in nights where night.sentAt == nil {
            guard let packed = await package(night, model: model) else { continue }
            var request = URLRequest(url: base.appendingPathComponent("api/backup"), timeoutInterval: 60)
            var parts = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)
            parts?.queryItems = [URLQueryItem(name: "share", value: night.shareId)]
            request.url = parts?.url
            request.httpMethod = "PUT"
            request.setValue("Bearer \(KernStrengthSharing.key)", forHTTPHeaderField: "Authorization")
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            let session = URLSession(configuration: .ephemeral)
            defer { session.finishTasksAndInvalidate() }
            guard let (_, response) = try? await session.upload(for: request, from: packed),
                  let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                failure = String(localized: "Could not send yet. Kern tries again next time it opens.")
                save()
                return
            }
            if let i = nights.firstIndex(where: { $0.start == night.start }) {
                nights[i].sentAt = Date().timeIntervalSince1970
                nights[i].bytes = packed.count
            }
            failure = nil
        }
        save()
    }

    private func package(_ night: KernSharedNight, model: AppModel) async -> Data? {
        let repo = model.repo
        guard let raw = await repo.storeHandle() else { return nil }
        let given = (night.givenStart, night.givenEnd)
        let window = KernSleepShare.window(kernStart: night.start, kernEnd: night.kernEnd,
                                           givenStart: given.0, givenEnd: given.1)
        let lo = window.lowerBound, hi = window.upperBound, id = repo.deviceId
        let hr = (try? await raw.hrSamples(deviceId: id, from: lo, to: hi, limit: Int.max)) ?? []
        let gravity = (try? await raw.gravitySamples(deviceId: id, from: lo, to: hi, limit: Int.max)) ?? []
        let steps = (try? await raw.stepSamples(deviceId: id, from: lo, to: hi, limit: Int.max)) ?? []
        let phone = (try? await raw.events(deviceId: PhoneUse.deviceId, from: lo, to: hi, limit: 5_000)) ?? []
        let unlocks = KernSleepShare.unlocks(unlocked: phone.filter { $0.kind == PhoneUse.unlockedKind }.map(\.ts),
                                             locked: phone.filter { $0.kind == PhoneUse.lockedKind }.map(\.ts))
        // The stages of the stored night that overlaps Kern's night the most.
        let sessions = await repo.sleepSessions(from: night.start - 43_200, to: night.kernEnd + 43_200)
        let session = sessions.max { overlap($0, night) < overlap($1, night) }
        let stages = session.map { Self.stages($0.stagesJSON) } ?? []
        let wakeDay = Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(given.1 ?? night.kernEnd)))
        let tags = await repo.journalEntries(days: 40).filter { $0.day == wakeDay && $0.answeredYes }
            .compactMap { KernNightTag.from(question: $0.question)?.title }
        let minutes = KernSleepShare.minutes(window: window, hr: hr, gravity: gravity, steps: steps)
        guard minutes.contains(where: { $0.hr != nil }),
              let answer = KernSleepShare.Answer(rawValue: night.answer) else { return nil }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let offset = TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(night.start)))
        guard let json = KernSleepShare.package(
            shareId: night.shareId, kernStart: night.start, kernEnd: night.kernEnd, givenStart: given.0,
            givenEnd: given.1, answer: answer, tags: tags, stages: stages, window: window, minutes: minutes,
            unlocks: unlocks, utcOffsetSeconds: offset, appVersion: version, strap: nil,
            firmware: model.live.strapFirmware) else { return nil }
        return try? (json as NSData).compressed(using: .zlib) as Data
    }

    private func overlap(_ s: CachedSleepSession, _ n: KernSharedNight) -> Int {
        max(0, min(s.endTs, n.kernEnd) - max(s.startTs, n.start))
    }

    private static func stages(_ json: String?) -> [KernSleepShare.Stage] {
        guard let data = json?.data(using: .utf8),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return rows.compactMap { row in
            guard let s = (row["start"] as? NSNumber)?.intValue, let e = (row["end"] as? NSNumber)?.intValue,
                  let stage = row["stage"] as? String else { return nil }
            return KernSleepShare.Stage(start: s, end: e, stage: stage)
        }
    }

    // MARK: Taking it back

    /// Removes every sent night from the server and turns sharing off. Nights the server could not be reached
    /// for stay listed, so another press can finish the job.
    func deleteAll() async {
        guard !busy, let base = KernSync.baseURL else { return }
        busy = true
        defer { busy = false }
        UserDefaults.standard.set(false, forKey: Self.enabledKey)
        nights.removeAll { $0.sentAt == nil }
        var left: [KernSharedNight] = []
        for night in nights {
            var parts = URLComponents(url: base.appendingPathComponent("api/backup"), resolvingAgainstBaseURL: false)
            parts?.queryItems = [URLQueryItem(name: "share", value: night.shareId)]
            guard let url = parts?.url else { left.append(night); continue }
            var request = URLRequest(url: url, timeoutInterval: 30)
            request.httpMethod = "DELETE"
            request.setValue("Bearer \(KernStrengthSharing.key)", forHTTPHeaderField: "Authorization")
            let session = URLSession(configuration: .ephemeral)
            defer { session.finishTasksAndInvalidate() }
            guard let (_, response) = try? await session.data(for: request),
                  let http = response as? HTTPURLResponse, http.statusCode == 200 else { left.append(night); continue }
        }
        nights = left
        failure = left.isEmpty ? nil : String(localized: "\(left.count) nights could not be deleted yet. Try again with a connection.")
        save()
    }
}

// MARK: - Screens

/// The row under the morning question. Off: a switch that opens the consent sheet. On: a link to the page.
struct KernSleepSharingRow: View {
    @AppStorage(KernSleepSharing.enabledKey) private var enabled = false
    @State private var asking = false

    var body: some View {
        if enabled {
            KernSettingsLink(KernSettingsRoute.sleepSharing, "Share sleep answers", detail: "On · sent after each answer")
        } else {
            KernSettingsToggle(title: "Share sleep answers", detail: "Help Kern learn when people fall asleep and wake",
                               isOn: Binding(get: { false }, set: { if $0 { asking = true } }))
                .sheet(isPresented: $asking) { KernSleepShareConsent { enabled = true; asking = false } }
        }
    }
}

struct KernSleepShareConsent: View {
    let onShare: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("SHARE SLEEP ANSWERS").font(.kern(.caption, .semibold)).foregroundStyle(Statement.dim)
                    Text("Send your answered nights?").font(.kern(size: 26, .medium)).foregroundStyle(Statement.text)
                    Text("Each morning you answer, that night goes to the Kern server of the person who gave you this app, to make the sleep times better for everyone.")
                        .font(.kern(.subheadline)).foregroundStyle(Statement.body)
                    section("SENT, FOR EACH ANSWERED NIGHT", dot: Statement.sleep, lines: [
                        "The times Kern guessed and the times you gave",
                        "Heart rate and movement from the strap, once a minute, an hour either side of the night",
                        "The stages Kern worked out",
                        "When the phone was unlocked in the night",
                        "What was going on, if you tagged it",
                    ])
                    section("NEVER SENT", dot: Statement.faint, lines: [
                        "Your name, Apple ID or location",
                        "Nights you didn't answer, scores, other health data",
                    ])
                    Text("You can delete what was sent at any time.").font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 22).padding(.top, 28)
            }
            Button(action: onShare) {
                Text("Share my answers").font(.kern(.body, .semibold)).foregroundStyle(Color.black)
                    .frame(maxWidth: .infinity).frame(height: 52).background(Statement.text, in: Capsule())
            }
            .buttonStyle(.kernPlain).padding(.horizontal, 20)
            Button("Not now") { dismiss() }.font(.kern(.subheadline, .medium)).foregroundStyle(Statement.dim)
                .frame(maxWidth: .infinity).padding(.vertical, 16).buttonStyle(.kernPlain)
        }
        .background(Statement.ground.ignoresSafeArea())
        .presentationDetents([.large])
    }

    private func section(_ title: String, dot: Color, lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.kern(.caption, .semibold)).foregroundStyle(Statement.dim).padding(.top, 10)
            ForEach(lines, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Circle().fill(dot).frame(width: 6, height: 6).offset(y: -2)
                    Text(line).font(.kern(.footnote)).foregroundStyle(Statement.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

struct KernSleepSharingView: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    @ObservedObject private var sharing = KernSleepSharing.shared
    @AppStorage(KernSleepSharing.enabledKey) private var enabled = false
    @State private var confirmDelete = false

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Share sleep answers", subtitle: "")
            StatementCard {
                KernSettingsToggle(title: "Send answered nights", detail: "Sent by itself after each answer", isOn: $enabled)
            }
            if !sharing.nights.isEmpty {
                StatementCard {
                    VStack(spacing: 0) {
                        ForEach(sharing.nights) { night in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(day(night.givenEnd ?? night.kernEnd)).font(.kern(.subheadline, .medium))
                                        .foregroundStyle(Statement.text)
                                    Text(detail(night)).font(.kern(.caption)).foregroundStyle(Statement.dim)
                                }
                                Spacer()
                                Text(night.sentAt == nil ? "Waiting" : "Sent").font(.kern(.caption, .semibold))
                                    .foregroundStyle(night.sentAt == nil ? Statement.dim : Statement.good)
                            }
                            .padding(.vertical, 10)
                        }
                    }
                }
                let sent = sharing.nights.filter { $0.sentAt != nil }
                let kb = sent.compactMap(\.bytes).reduce(0, +) / 1_024
                Text("Sent under a random number, not your name. \(sent.count) nights, \(kb) KB.")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim)
            }
            if let failure = sharing.failure {
                Text(failure).font(.kern(.footnote)).foregroundStyle(Statement.energy)
            }
            if sharing.nights.contains(where: { $0.sentAt != nil }) {
                Button { confirmDelete = true } label: {
                    Text(sharing.busy ? "Working…" : "Delete what I sent").font(.kern(.subheadline, .medium))
                        .foregroundStyle(Statement.heart).frame(maxWidth: .infinity).padding(.vertical, 12)
                }
                .buttonStyle(.kernPlain).disabled(sharing.busy)
            }
        }
        .kernPage("Share sleep answers")
        .task { await sharing.sendPending(model: model) }
        .confirmationDialog("Delete every night you sent?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete and stop sharing", role: .destructive) { Task { await sharing.deleteAll() } }
        } message: {
            Text("They are removed from the server and sharing turns off.")
        }
    }

    private func day(_ ts: Int) -> String {
        Date(timeIntervalSince1970: TimeInterval(ts)).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    private func detail(_ n: KernSharedNight) -> String {
        func clock(_ ts: Int) -> String { Statement.clock(Date(timeIntervalSince1970: TimeInterval(ts))) }
        let said: String
        switch n.answer {
        case "woke": said = "woke \(clock(n.givenEnd ?? n.kernEnd))"
        case "changed": said = "changed to \(clock(n.givenStart ?? n.start)) – \(clock(n.givenEnd ?? n.kernEnd))"
        default: said = "right"
        }
        return "\(clock(n.start)) – \(clock(n.kernEnd)) · you said: \(said)"
    }
}
