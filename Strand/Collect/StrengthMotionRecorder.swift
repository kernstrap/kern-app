import Combine
import Foundation
import StrandTraining

// LOCAL PATCH 205 (not upstream): records the WHOOP 5.0/MG's 100 Hz wrist motion while a live strength session
// runs, so reps can be counted offline against the logged sets. The rules are `StrengthMotionRecording`
// (StrandTraining, unit-tested); the strap writes are `BLEManager.startStrengthImuCapture` and its stops. This
// class only gathers the inputs, applies the plan, keeps the persisted marker and writes the workout's manifest.
//
// The checks, by where they live:
// - check 1 start / check 5 reconnect: `evaluate` runs on the session edge, on every bond (a short settle after
//   it), on battery and sync changes, on the setting and once a minute while a session is live.
// - check 2 stop funnel: `setLiveSession` is called from `ActiveSessionController.strength`'s didSet, which every
//   start, restore, finish, discard and clear passes through; the BLE side also stops on disconnect, strap
//   removal and a strap switch.
// - check 3 cap: the plan, the one-minute timer, and `BLEManager.strengthImuBackstop` on every frame.
// - check 4 launch/restore: the marker in UserDefaults (`markerKey`), checked once the launch restore settles.
// - check 8 logs: every decision that sends or refuses is written to the strap log here or in BLEManager.
@MainActor
final class StrengthMotionRecorder {
    typealias Policy = StrengthMotionRecording

    /// Check 7: "Record wrist motion during strength workouts". Default on.
    static let enabledKey = "training.recordStrengthMotion"
    static var enabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
    /// Check 4: "the strap may be streaming for session X".
    static let markerKey = "kern.strengthMotion.marker"
    /// How long after a bond before a start goes out, so it does not land in the middle of the handshake.
    static let bondSettleSeconds: TimeInterval = 3
    static let tickSeconds: TimeInterval = 60

    private unowned let app: AppModel
    private var session: Policy.Session?
    private var sessionStateKnown = false
    private var evaluating = false
    /// A trigger that arrived while a plan was being applied; it is not dropped, the plan runs again after.
    private var evaluateAgain = false
    private var lastEnabled = StrengthMotionRecorder.enabled
    private var lastIdleReason: Policy.Reason?
    private var tick: Timer?
    private var cancellables: Set<AnyCancellable> = []

    init(app: AppModel) {
        self.app = app
        // Received on the main queue so the published value has landed (a @Published sink runs in willSet).
        app.live.$bonded.removeDuplicates().dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] bonded in
                guard let self else { return }
                guard bonded else { self.evaluate(reason: "strap disconnected"); return }
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.bondSettleSeconds) { [weak self] in
                    self?.evaluate(reason: "strap connected")   // check 1 (later connect), check 4, check 5
                }
            }
            .store(in: &cancellables)
        app.live.$batteryPct.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.evaluate(reason: "battery changed") }   // check 6
            .store(in: &cancellables)
        app.live.$backfilling.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.evaluate(reason: "history sync changed") }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                let now = Self.enabled
                guard now != self.lastEnabled else { return }
                self.lastEnabled = now
                self.evaluate(reason: now ? "switched on" : "switched off")   // check 7
            }
            .store(in: &cancellables)
    }

    // MARK: Inputs from the session controller

    /// Check 2: the single funnel. nil for no session or a retrospective one.
    func setLiveSession(_ draft: WorkoutDraft?) {
        let next = draft.map { d in
            Policy.Session(id: (d.trainingSessionId ?? d.id).uuidString, workoutId: d.id.uuidString,
                           startedAtMs: Int64(d.startedAt) * 1_000)
        }
        guard next != session else { return }
        let reason = next == nil ? "session ended" : (session == nil ? "session started" : "session replaced")
        session = next
        evaluate(reason: reason)
    }

    /// Check 4: the launch restore has run, so "no session" is now the truth and an orphaned marker can be handled.
    func sessionStateSettled() {
        guard !sessionStateKnown else { return }
        sessionStateKnown = true
        evaluate(reason: "launch check")
    }

    /// A set was ticked or unticked in the live session: its time goes into the workout's manifest, so the motion
    /// can be matched to the sets later (`NativeWorkoutSet` itself carries no completion time).
    func noteSet(workoutId: UUID, exerciseId: String, exerciseIndex: Int, setId: UUID, setIndex: Int,
                 reps: Int?, weightKg: Double?, completed: Bool) {
        guard let marker = Self.loadMarker(), marker.workoutId == workoutId.uuidString else { return }
        updateManifest(marker) { manifest in
            manifest.sets.append(.init(atMs: Self.nowMs(), exerciseId: exerciseId, exerciseIndex: exerciseIndex,
                                       setId: setId.uuidString, setIndex: setIndex, reps: reps,
                                       weightKg: weightKg, completed: completed))
        }
    }

    // MARK: The decision

    private func inputs() -> Policy.Inputs {
        let ble = app.ble
        return Policy.Inputs(session: session, sessionStateKnown: sessionStateKnown, enabled: Self.enabled,
                             isWhoop5: ble.isWhoop5, connected: app.live.bonded && app.live.connected,
                             deviceId: ble.deviceId, batteryPercent: app.live.batteryPct,
                             offloadInProgress: app.live.backfilling,
                             otherCaptureActive: ble.rawCaptureHeldByOther, streaming: ble.strengthImuStreaming,
                             marker: Self.loadMarker(), nowMs: Self.nowMs())
    }

    /// Applies the plan until it changes nothing. Three rounds cover the longest chain (stop a replaced
    /// session, clear its marker, start the new one); a refused write ends the loop rather than retrying.
    func evaluate(reason: String) {
        guard !evaluating else { evaluateAgain = true; return }
        evaluating = true
        defer { evaluating = false }
        var passes = 0
        repeat {
            evaluateAgain = false
            passes += 1
            for _ in 0..<3 {
                let plan = Policy.plan(inputs())
                noteIdle(plan.idleReason, trigger: reason)
                guard plan.changesSomething, apply(plan, trigger: reason) else { break }
            }
        } while evaluateAgain && passes < 3
        updateTick()
    }

    /// Returns false when a strap write was refused, so the loop does not ask again at once.
    private func apply(_ plan: Policy.Plan, trigger: String) -> Bool {
        let ble = app.ble
        var ok = true
        switch plan.command {
        case .start(let s)?:
            let first = Self.loadMarker().flatMap { $0.sessionId == s.id ? $0.firstStartMs : nil } ?? Self.nowMs()
            let deadline = Date(timeIntervalSince1970: TimeInterval(first + Policy.maxRecordingSeconds * 1_000) / 1_000)
            ok = ble.startStrengthImuCapture(sessionId: s.id, deadline: deadline, reason: trigger)
        case .stop(let why)?:
            ble.stopStrengthImuCapture(reason: "\(why.rawValue); \(trigger)")
        case .release(let why)?:
            ble.releaseStrengthImuCapture(reason: why.rawValue)
        case .orphanStop(let why)?:
            log("Strength motion: \(why.rawValue) - sending the stop pair once (\(trigger))")
            _ = ble.sendOrphanStrengthImuStop(reason: why.rawValue)
        case nil:
            break
        }
        // A refused start writes no marker: nothing was asked of the strap.
        guard ok else { return false }
        switch plan.marker {
        case .keep:
            break
        case .write(let marker):
            let previous = Self.loadMarker()
            Self.saveMarker(marker)
            if previous == nil {
                // The first start of this workout: open its motion window (named after the workout) and manifest.
                ImuSessionFileStore.shared.start(id: marker.fileId, deviceId: marker.deviceId, fromMs: marker.firstStartMs)
                log("Strength motion: recording workout \(marker.workoutId) into \(marker.fileId)")
            }
            if marker.finished, previous?.finished != true {
                log("Strength motion: session latched off (\(marker.finishReason ?? "")); not started again for it")
                closeWindow(marker, reason: marker.finishReason ?? "finished")
            }
        case .clear(let marker):
            Self.clearMarker()
            closeWindow(marker, reason: plan.idleReason?.rawValue ?? "cleared")
            log("Strength motion: marker for workout \(marker.workoutId) cleared")
        }
        // Spans in the manifest follow what was actually sent.
        if case .start? = plan.command, let marker = Self.loadMarker() {
            updateManifest(marker) { $0.spans.append(.init(startMs: Self.nowMs(), endMs: nil, endReason: nil)) }
        }
        if let why = plan.command.flatMap(Self.stopReason), let marker = Self.loadMarker() {
            closeOpenSpan(marker, reason: why)
        }
        return true
    }

    private static func stopReason(_ command: Policy.Command) -> String? {
        switch command {
        case .stop(let why), .release(let why): return why.rawValue
        case .start, .orphanStop: return nil
        }
    }

    /// One line per change of the reason nothing records, so a strap log explains a silent session (check 8).
    private func noteIdle(_ reason: Policy.Reason?, trigger: String) {
        guard reason != lastIdleReason else { return }
        lastIdleReason = reason
        guard session != nil, let reason, reason != .noLiveSession else { return }
        log("Strength motion: not recording - \(reason.rawValue) (\(trigger))")
    }

    /// Check 3 (and a second chance for check 2): while a session is live, the strap holds a stream for it, or a
    /// marker is still open, the plan runs once a minute even if nothing else happens.
    private func updateTick() {
        let wanted = session != nil || app.ble.strengthImuStreaming || Self.loadMarker() != nil
        if wanted, tick != nil { return }
        if !wanted { tick?.invalidate(); tick = nil; return }
        tick = Timer.scheduledTimer(withTimeInterval: Self.tickSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.evaluate(reason: "minute check") }
        }
    }

    private func log(_ line: String) { app.live.append(log: AppModel.stamped(line)) }

    // MARK: Marker

    static func loadMarker() -> Policy.Marker? {
        UserDefaults.standard.data(forKey: markerKey).flatMap { try? JSONDecoder().decode(Policy.Marker.self, from: $0) }
    }
    private static func saveMarker(_ marker: Policy.Marker) {
        UserDefaults.standard.set(try? JSONEncoder().encode(marker), forKey: markerKey)
    }
    private static func clearMarker() { UserDefaults.standard.removeObject(forKey: markerKey) }
    private static func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1_000) }

    // MARK: Per-workout manifest

    /// Beside the workout's motion files: which workout, when the strap was streaming, and when each set was ticked.
    struct Manifest: Codable {
        struct Span: Codable { var startMs: Int64; var endMs: Int64?; var endReason: String? }
        struct SetMark: Codable {
            var atMs: Int64; var exerciseId: String; var exerciseIndex: Int; var setId: String; var setIndex: Int
            var reps: Int?; var weightKg: Double?; var completed: Bool
        }
        var workoutId: String
        var sessionId: String
        var deviceId: String
        var firstStartMs: Int64
        var closedAtMs: Int64?
        var closeReason: String?
        var spans: [Span] = []
        var sets: [SetMark] = []
    }

    private func manifestURL(_ marker: Policy.Marker) -> URL? {
        guard let base = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                      appropriateFor: nil, create: true) else { return nil }
        // The same folder `ImuSessionFileStore` keeps this workout's .imus segments in.
        let dir = base.appendingPathComponent("OpenWhoop/RawImuSessions/\(marker.fileId)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("kern-strength.json")
    }

    private func updateManifest(_ marker: Policy.Marker, _ body: (inout Manifest) -> Void) {
        guard let url = manifestURL(marker) else { return }
        var manifest = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Manifest.self, from: $0) }
            ?? Manifest(workoutId: marker.workoutId, sessionId: marker.sessionId, deviceId: marker.deviceId,
                        firstStartMs: marker.firstStartMs)
        body(&manifest)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        if let data = try? encoder.encode(manifest) { try? data.write(to: url, options: .atomic) }
    }

    private func closeOpenSpan(_ marker: Policy.Marker, reason: String) {
        updateManifest(marker) { manifest in
            guard let last = manifest.spans.indices.last, manifest.spans[last].endMs == nil else { return }
            manifest.spans[last].endMs = Self.nowMs()
            manifest.spans[last].endReason = reason
        }
    }

    /// The workout's recording is over: close the motion window so no later frame lands in it.
    private func closeWindow(_ marker: Policy.Marker, reason: String) {
        let now = Self.nowMs()
        ImuSessionFileStore.shared.complete(id: marker.fileId, toMs: now)
        closeOpenSpan(marker, reason: reason)
        updateManifest(marker) { manifest in
            if manifest.closedAtMs == nil { manifest.closedAtMs = now; manifest.closeReason = reason }
        }
    }
}
