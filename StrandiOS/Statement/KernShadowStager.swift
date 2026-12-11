import Combine
import Foundation
import StrandAnalytics
import WhoopProtocol
import WhoopStore

// LOCAL PATCH 168 (not upstream): a second sleep stager, run in the shadow.
//
// It is not trusted with the screens yet. Nothing shown, nothing scored from it.
@MainActor
enum KernShadowStager {
    static let device = "kern-shadow", kind = "KERN_SHADOW_STAGES"

    private static var subscription: AnyCancellable?
    private static weak var model: AppModel?
    private static var running = false
    /// LOCAL PATCH 181: kept across launches. `lastInput` is the night as Kern stored it (bounds and stages);
    /// while it is the same, the night is not read and staged again at every refresh.
    private static let lastRecordedKey = "local.shadowStages.lastRecorded"
    private static let lastInputKey = "local.shadowStages.lastInput"
    private static var lastRecorded: String {
        get { UserDefaults.standard.string(forKey: lastRecordedKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: lastRecordedKey) }
    }

    /// LOCAL PATCH (Kern 1.1.9): the "Sleep stages" choice, "learned" (the default) or "kern".
    static let choiceKey = "kern.sleepStages"
    static var learnedChosen: Bool { UserDefaults.standard.string(forKey: choiceKey) != "kern" }
    private static var installFailed = false

    /// LOCAL PATCH (Kern 1.1.9): loads the model before `AppModel` exists, so the first analysis pass of a launch
    /// (and the AI-49 rebuild) already stages with it. Was a background load after launch while it was shadow only.
    static func install() {
        guard let first = load("kern-stage-first"), let second = load("kern-stage-second"),
              let pair = SleepStageModel(first: first, second: second, version: "renoop:\(first.source.prefix(12))")
        else { installFailed = true; return }
        SleepStageLearned.model = pair
        SleepStageLearned.enabled = learnedChosen
    }

    /// LOCAL PATCH (Kern 1.1.9): the setting changed.
    static func choose(learned: Bool) {
        UserDefaults.standard.set(learned ? "learned" : "kern", forKey: choiceKey)
        SleepStageLearned.enabled = learned
    }

    static func start(model: AppModel) {
        self.model = model
        guard !installFailed, SleepStageLearned.model != nil else {
            log("shadow stages: model files missing or not this build's columns, off")
            return
        }
        log("sleep stages: \(SleepStageLearned.active ? "learned model" : "Kern's own")")
        subscription = model.repo.$refreshSeq.dropFirst()
            .debounce(for: .seconds(10), scheduler: RunLoop.main)
            .sink { _ in Task { await run() } }
        Task { await run() }
    }

    nonisolated private static func load(_ name: String) -> SleepStageTrees? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return SleepStageTrees(text: text)
    }

    private static func log(_ line: String) { model?.live.append(log: line, domain: nil) }

    private static func run() async {
        // LOCAL PATCH (Kern 1.1.9): with "Sleep stages: Learned" the stored night is the model's own; nothing to compare.
        guard !running, let model, SleepStageLearned.model != nil, !SleepStageLearned.active else { return }
        running = true
        defer { running = false }
        let repo = model.repo
        let store = repo.sleepPresentation
        let revision = SleepPresentationRevision(repo: repo)
        guard let presentation = try? await store.presentation(repo: repo, revision: revision),
              let night = try? await store.night(offset: 0, presentation: presentation, repo: repo, revision: revision)
        else { return }
        let start = night.session.effectiveStartTs, end = night.session.endTs
        let now = Int(Date().timeIntervalSince1970)
        guard end - start >= 3 * 3_600, end > now - 36 * 3_600, let raw = await repo.storeHandle() else { return }
        let input = "\(start)|\(end)|\(fnv1a(night.session.stagesJSON ?? ""))"
        guard UserDefaults.standard.string(forKey: lastInputKey) != input else { return }
        let id = repo.deviceId
        let lo = start - SleepStageFeatures.reach - 60, hi = end + SleepStageFeatures.reach + 60
        let grav = (try? await raw.gravitySamples(deviceId: id, from: lo, to: hi, limit: Int.max)) ?? []
        let hr = (try? await raw.hrSamples(deviceId: id, from: lo, to: hi, limit: Int.max)) ?? []
        let rr = (try? await raw.rrIntervals(deviceId: id, from: lo, to: hi, limit: Int.max)) ?? []
        let inputs = KernSendable((grav, rr))   // LOCAL PATCH 181: handed to the task, not used here after
        let shadow = await Task.detached(priority: .utility) { @Sendable in
            SleepStageLearned.stageSession(start: start, end: end, grav: inputs.value.0, hr: hr, rr: inputs.value.1)
        }.value
        let kern = (night.session.stagesJSON?.data(using: .utf8))
            .flatMap { try? JSONDecoder().decode([StageSegment].self, from: $0) } ?? []
        let ours = minutes(shadow ?? []), theirs = minutes(kern)
        func json(_ m: [String: Int]) -> String {
            "{" + ["deep", "light", "rem", "wake"].map { "\"\($0)\":\(m[$0] ?? 0)" }.joined(separator: ",") + "}"
        }
        let payload = "{\"start\":\(start),\"end\":\(end),\"staged\":\(shadow != nil),"
            + "\"model\":\(json(ours)),\"kern\":\(json(theirs))}"
        UserDefaults.standard.set(input, forKey: lastInputKey)
        guard payload != lastRecorded else { return }
        lastRecorded = payload
        try? await raw.recordEvent(deviceId: device, ts: now, kind: kind, payloadJSON: payload)
        func line(_ m: [String: Int]) -> String {
            "deep \(m["deep"] ?? 0) light \(m["light"] ?? 0) rem \(m["rem"] ?? 0) wake \(m["wake"] ?? 0)"
        }
        if shadow == nil {
            log("shadow stages: night \(start)-\(end) not staged (motion or heart rate under 80 % of the window)")
        } else {
            log("shadow stages: night \(start)-\(end) model \(line(ours)) | kern \(line(theirs)) (min)")
        }
    }

    /// A stable hash (Swift's `hashValue` changes at every launch).
    private static func fnv1a(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return hash
    }

    private static func minutes(_ segments: [StageSegment]) -> [String: Int] {
        var seconds: [String: Int] = [:]
        for s in segments { seconds[s.stage, default: 0] += max(0, s.end - s.start) }
        return seconds.mapValues { Int((Double($0) / 60).rounded()) }
    }
}
