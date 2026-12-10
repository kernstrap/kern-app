import SwiftUI
import StrandTraining

// LOCAL PATCH 227: "Share strength workouts". A build that carries a share key (`KERN_SHARE_KEY`, made for a friend)
// can send each strength workout's wrist motion and ticked sets to the Kern server, one press per workout, so rep
// counting can be learned from more than one person. It replaces the original "Help teach the app" row, which sent
// sport recordings to the NOOP Forge relay. What a package holds is in `KernStrengthShare`.

/// One recorded strength workout on this phone.
struct KernSharedWorkout: Identifiable, Equatable {
    let id: String            // the folder, "strength-<workoutId>"
    let started: Date
    let seconds: Int
    let sets: Int
    let exercises: Int
    var sentAt: Date?
}

@MainActor
final class KernStrengthSharing: ObservableObject {
    static let shared = KernStrengthSharing()
    private static let sentKey = "local.kern.share.sent"       // folder -> sent time
    private static let idsKey = "local.kern.share.ids"         // folder -> random share id (a resend replaces it)
    static let maxBytes = 48 * 1024 * 1024

    @Published private(set) var workouts: [KernSharedWorkout] = []
    @Published private(set) var sending: String?
    @Published var failure: String?

    /// The build's share key; no key, no page.
    static var key: String {
        let built = (Bundle.main.infoDictionary?["KernShareKey"] as? String) ?? ""
        return built.hasPrefix("$(") ? "" : built.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static var available: Bool { !key.isEmpty && KernSync.baseURL != nil }

    private var folder: URL? {
        (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil,
                                       create: false))?.appendingPathComponent("OpenWhoop/RawImuSessions", isDirectory: true)
    }

    private func manifest(_ id: String) -> StrengthMotionRecorder.Manifest? {
        guard let url = folder?.appendingPathComponent(id).appendingPathComponent("kern-strength.json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(StrengthMotionRecorder.Manifest.self, from: data)
    }

    func reload() {
        let sent = UserDefaults.standard.dictionary(forKey: Self.sentKey) as? [String: Double] ?? [:]
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder?.path ?? "")) ?? []
        workouts = names.filter { $0.hasPrefix("strength-") }.compactMap { id in
            // Only a finished workout: one still recording would be cut off.
            guard let m = manifest(id), m.closedAtMs != nil else { return nil }
            let done = m.sets.filter(\.completed)
            let seconds = Int(((m.closedAtMs ?? m.firstStartMs) - m.firstStartMs) / 1_000)
            return KernSharedWorkout(id: id, started: Date(timeIntervalSince1970: TimeInterval(m.firstStartMs) / 1_000),
                                     seconds: seconds, sets: Set(done.map(\.setId)).count,
                                     exercises: Set(done.map(\.exerciseIndex)).count,
                                     sentAt: sent[id].map { Date(timeIntervalSince1970: $0) })
        }
        .filter { $0.sets > 0 }
        .sorted { $0.started > $1.started }
    }

    private func shareId(_ folder: String) -> String {
        var ids = UserDefaults.standard.dictionary(forKey: Self.idsKey) as? [String: String] ?? [:]
        if let id = ids[folder] { return id }
        let id = UUID().uuidString.lowercased()
        ids[folder] = id
        UserDefaults.standard.set(ids, forKey: Self.idsKey)
        return id
    }

    func send(_ workout: KernSharedWorkout, titles: [String: String], firmware: String?) async {
        guard sending == nil, let base = KernSync.baseURL, let m = manifest(workout.id) else { return }
        sending = workout.id
        failure = nil
        defer { sending = nil }
        let seconds = ImuSessionFileStore.shared.allSeconds(workout.id)
            .map { KernStrengthShare.Second(ts: $0.ts, columns: $0.columns) }
        let ticks = m.sets.map {
            KernStrengthShare.Tick(atMs: $0.atMs, exerciseIndex: $0.exerciseIndex, exerciseId: $0.exerciseId,
                                   setIndex: $0.setIndex, reps: $0.reps, weightKg: $0.weightKg, completed: $0.completed)
        }
        let day = DateFormatter.kernShareDay.string(from: workout.started)
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let id = shareId(workout.id)
        guard let raw = KernStrengthShare.package(shareId: id, seconds: seconds, ticks: ticks, exerciseTitles: titles,
                                                  day: day, appVersion: version, firmware: firmware),
              let packed = try? (raw as NSData).compressed(using: .zlib) as Data else {
            failure = String(localized: "This workout has no motion to send.")
            return
        }
        guard packed.count <= Self.maxBytes else {
            failure = String(localized: "This workout is too large to send.")
            return
        }
        var request = URLRequest(url: base.appendingPathComponent("api/backup"), timeoutInterval: 120)
        var parts = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)
        parts?.queryItems = [URLQueryItem(name: "share", value: id)]
        request.url = parts?.url
        request.httpMethod = "PUT"
        request.setValue("Bearer \(Self.key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        do {
            let session = URLSession(configuration: .ephemeral)
            defer { session.finishTasksAndInvalidate() }
            let (_, response) = try await session.upload(for: request, from: packed)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                failure = code == 507 ? String(localized: "The server has no room for more workouts.")
                    : String(localized: "The server did not take it (\(code)). Try again later.")
                return
            }
            var sent = UserDefaults.standard.dictionary(forKey: Self.sentKey) as? [String: Double] ?? [:]
            sent[workout.id] = Date().timeIntervalSince1970
            UserDefaults.standard.set(sent, forKey: Self.sentKey)
            reload()
        } catch {
            failure = String(localized: "Could not reach the server. Try again with a connection.")
        }
    }
}

private extension DateFormatter {
    static let kernShareDay: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

struct KernStrengthSharingView: View {
    // LOCAL PATCH (Kern 1.1.5): read, not watched. It publishes with every heartbeat and nothing here shows that (KernWatch).
    private var model: AppModel { KernWatched.model }
    @ObservedObject private var sharing = KernStrengthSharing.shared
    @State private var titles: [String: String] = [:]

    var body: some View {
        StatementScreen {
            StatementHeader(title: "Share strength workouts",
                            subtitle: "Send your lifts so Kern can learn to count reps")
            StatementSectionLabel(text: "What is sent")
            StatementCard {
                Text("For each workout you send: how your wrist moved (100 times a second, the strap's motion sensor), and the sets you ticked with exercise, reps and weight.")
                    .font(.kern(.body)).foregroundStyle(Statement.text).fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 6)
                StatementRule()
                line("Times counted from the start of the workout, and the day")
                line("No heart rate, no name, no device or strap number, no place")
                line("Nothing goes until you press Send on a workout")
            }
            StatementSectionLabel(text: "Your workouts")
            StatementCard {
                if sharing.workouts.isEmpty {
                    Text("No recorded strength workouts yet. Wrist motion is recorded during a live strength workout on a Gen 5 strap, with the switch on in Training settings.")
                        .font(.kern(.footnote)).foregroundStyle(Statement.dim)
                        .fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
                }
                ForEach(Array(sharing.workouts.enumerated()), id: \.element.id) { index, workout in
                    if index > 0 { StatementRule() }
                    row(workout)
                }
            }
            if let failure = sharing.failure {
                Text(failure).font(.kern(.footnote)).foregroundStyle(Statement.heart).padding(.horizontal, 16)
            }
            Text("Kept on Kern's server. Ask the person who gave you this app to delete what you sent.")
                .font(.kern(.footnote)).foregroundStyle(Statement.dim).padding(.horizontal, 16)
                .fixedSize(horizontal: false, vertical: true)
        }
        .kernPage("Share strength workouts")
        .task {
            sharing.reload()
            titles = Dictionary((await model.repo.nativeTrainingExercises()).map { ($0.id, $0.title) },
                                uniquingKeysWith: { a, _ in a })
        }
    }

    private func line(_ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Statement.dim)
            Text(text).font(.kern(.footnote)).foregroundStyle(Statement.text).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 5)
    }

    private func row(_ workout: KernSharedWorkout) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(workout.started.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
                    .font(.kern(.body)).foregroundStyle(Statement.text)
                Text("\(workout.sets) sets · \(workout.exercises) exercises · \(max(1, workout.seconds / 60)) min")
                    .font(.kern(.footnote)).foregroundStyle(Statement.dim)
            }
            Spacer(minLength: 8)
            if sharing.sending == workout.id {
                ProgressView()
            } else if workout.sentAt != nil {
                Label("Sent", systemImage: "checkmark.circle.fill").font(.kern(.footnote, .semibold))
                    .foregroundStyle(Statement.good)
            } else {
                Button("Send") {
                    Task { await sharing.send(workout, titles: titles, firmware: model.live.strapFirmware) }
                }
                .font(.kern(.body, .semibold)).foregroundStyle(Statement.text)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(Capsule().fill(Statement.text.opacity(0.12)))
                .buttonStyle(.kernPlain)
                .disabled(sharing.sending != nil)
            }
        }
        .frame(minHeight: 56)
    }
}
