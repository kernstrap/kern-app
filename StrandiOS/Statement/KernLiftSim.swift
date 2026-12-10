#if DEBUG
import SwiftUI
import ActivityKit
import StrandTraining

// LOCAL PATCH 268: a scripted strength session for the simulator. `-kernLiftSim 1` starts a short routine and then
// drives the session only through the Lock Screen's own entry points (`WorkoutActivityActions`), with the ids the
// banner shows, as a tap on it would. After each step it writes what the session holds and what the banner holds to
// `Documents/kern-liftsim.log`, and says where they disagree. `-kernLiftSimStop N` stops after step N, so a
// screenshot shows the banner (drawn over the page) at that step.
@MainActor
final class KernLiftSim: ObservableObject {
    static let shared = KernLiftSim()
    @Published var banner: NOOPActivityAttributes.Workout?
    @Published var step = ""
    private var lines: [String] = []
    private var failures = 0

    static var requested: Bool { UserDefaults.standard.bool(forKey: "kernLiftSim") }
    private var stopAfter: Int { UserDefaults.standard.integer(forKey: "kernLiftSimStop") }

    static func runIfRequested(model: AppModel) async {
        guard requested else { return }
        await shared.run(model: model)
    }

    private var logURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("kern-liftsim.log")
    }

    private func write(_ line: String) {
        lines.append(line)
        try? lines.joined(separator: "\n").write(to: logURL, atomically: true, encoding: .utf8)
        print("LIFTSIM " + line)
    }

    private func current() -> NOOPActivityAttributes.Workout? {
        Activity<NOOPActivityAttributes>.activities
            .first { $0.attributes.title == LiveActivityController.workoutTitle && $0.activityState == .active }?
            .content.state.workout
    }

    private func wait(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

    private var count = 0

    /// One step: what was done, then both readouts, then whether they agree.
    private func record(_ what: String, model: AppModel, expect: ((NOOPActivityAttributes.Workout?) -> String?)? = nil) async -> Bool {
        // What a Lock Screen button now does before it returns: wait for the banner, then nothing more. The
        // banner is read straight after, so an update still on its way counts as a failure.
        await WorkoutActivityActions.settle?()
        let settled = LiveActivityController.sentUpdates == LiveActivityController.pushedUpdates
        // How long ActivityKit's own copy takes to show the update just handed over.
        let started = Date()
        var lagged = 0.0
        func agrees() -> Bool {
            let truth = model.session.strength
            let shown = current()
            let now = Int(Date().timeIntervalSince1970)
            let rest = truth?.activeTimer.flatMap { $0.kind != .timedSet && $0.pausedRemainingSeconds == nil && $0.endsAtTs > now ? $0.endsAtTs : nil }
            return shown?.nextSet?.id == truth?.nextSetReadout?.setId.uuidString
                && shown?.restEndsAt.map { Int($0.timeIntervalSince1970) } == rest
                && (shown?.pausedElapsedSeconds != nil) == (truth?.draft.state != .active)
        }
        while !agrees(), Date().timeIntervalSince(started) < 2 { await wait(0.05) }
        lagged = Date().timeIntervalSince(started)
        count += 1
        let shown = current()
        banner = shown
        step = "\(count). \(what)"
        let truth = model.session.strength
        let next = truth?.nextSetReadout
        let timer = truth?.activeTimer
        let now = Int(Date().timeIntervalSince1970)
        write("— \(count). \(what)   [updates handed to iOS before reading: \(settled ? "all" : "NOT all"); ActivityKit copy caught up after \(String(format: "%.2f", lagged)) s]")
        write("   session: next=\(next.map { "\($0.exercise) \($0.label) \($0.target ?? "-") canComplete=\($0.canCompleteWithoutOpening)" } ?? "none")"
              + " timer=\(timer.map { "\($0.kind) ends in \($0.endsAtTs - now)s paused=\($0.pausedRemainingSeconds != nil)" } ?? "none")"
              + " state=\(truth.map { "\($0.draft.state)" } ?? "no session")")
        if let shown {
            write("   banner:  next=\(shown.nextSet.map { "\($0.exercise) \($0.label) \($0.target ?? "-") canComplete=\($0.canComplete)" } ?? "none")"
                  + " rest=\(shown.restEndsAt.map { "ends in \(Int($0.timeIntervalSinceNow.rounded()))s" } ?? "none")"
                  + " sets=\(shown.setsDone ?? -1)/\(shown.setsTotal ?? -1) paused=\(shown.pausedElapsedSeconds != nil)"
                  + " notice=\(shown.notice ?? "-")")
        } else {
            write("   banner:  NONE")
        }
        var problems: [String] = []
        if let next, shown?.nextSet?.id != next.setId.uuidString { problems.append("banner names another set than the session") }
        if next == nil, shown?.nextSet != nil { problems.append("banner still names a set, the session has none") }
        let restRunning = timer.map { $0.kind != .timedSet && $0.pausedRemainingSeconds == nil && $0.endsAtTs > now } ?? false
        if restRunning != (shown?.restEndsAt != nil) { problems.append("rest: session \(restRunning ? "rests" : "does not rest"), banner \(shown?.restEndsAt != nil ? "shows a rest" : "shows none")") }
        if let timer, restRunning, let end = shown?.restEndsAt, Int(end.timeIntervalSince1970) != timer.endsAtTs {
            problems.append("rest end differs by \(Int(end.timeIntervalSince1970) - timer.endsAtTs)s")
        }
        if let extra = expect?(shown) { problems.append(extra) }
        if problems.isEmpty { write("   OK") } else { failures += problems.count; problems.forEach { write("   FAIL: \($0)") } }
        return stopAfter > 0 && count >= stopAfter
    }

    private func run(model: AppModel) async {
        lines = []
        write("Kern lift sim \(Date())")
        await wait(3)
        let repo = model.repo
        await repo.prepareNativeTraining()
        func ex(_ id: String, _ sets: Int, _ reps: Int, _ kg: Double?, rest: Int) -> RoutineExercise {
            RoutineExercise(exerciseId: "noop:\(id)",
                            sets: (0..<sets).map { _ in RoutineSetPlan(targetWeightKg: kg, repsMin: reps, repsMax: reps) },
                            restSeconds: rest)
        }
        let routine = TrainingRoutine(title: "Sim push", exercises: [
            ex("barbell-bench-press", 3, 6, 80, rest: 40),
            ex("lat-pulldown", 2, 10, 60, rest: 20),
            ex("pull-up", 1, 8, nil, rest: 20),
        ])
        await model.session.startStrength(routines: [routine])
        await wait(2.5)
        // Back to the page, as a wearer does before locking the phone; the banner is what is tested.
        model.session.minimize()
        if await record("session started", model: model, expect: { $0 == nil ? "no banner" : nil }) { return finish() }

        func complete(_ label: String) async -> Bool {
            guard let shown = current(), let next = shown.nextSet, let session = shown.strengthSessionId,
                  let sid = UUID(uuidString: session), let set = UUID(uuidString: next.id) else {
                write("   (no set on the banner to tap)")
                return await record(label + ". Nothing to tap", model: model)
            }
            let before = model.session.strength?.draft.exercises.flatMap(\.sets).filter(\.isCompleted).count ?? 0
            await WorkoutActivityActions.completeStrengthSet?(sid, set)
            return await record(label, model: model) { _ in
                let after = model.session.strength?.draft.exercises.flatMap(\.sets).filter(\.isCompleted).count ?? 0
                return next.canComplete && after != before + 1 ? "Set done on the banner did not complete the set" : nil
            }
        }
        func rest(_ seconds: Int, _ label: String) async -> Bool {
            guard let shown = current(), let end = shown.restEndsAt, let session = shown.strengthSessionId,
                  let sid = UUID(uuidString: session) else {
                return await record(label + ": no rest on the banner", model: model)
            }
            let before = model.session.strength?.activeTimer?.endsAtTs
            await WorkoutActivityActions.adjustStrengthRest?(sid, Int(end.timeIntervalSince1970), seconds, shown.restSetId.flatMap(UUID.init(uuidString:)))
            return await record(label, model: model) { _ in
                let after = model.session.strength?.activeTimer?.endsAtTs
                if seconds == 0 { return after != nil ? "Skip left the rest running" : nil }
                guard let before, let after else { return "the rest went away" }
                return after - before != seconds ? "rest moved \(after - before)s, not \(seconds)s" : nil
            }
        }

        if await complete("Set done: bench 1") { return finish() }
        if await rest(-15, "rest −15") { return finish() }
        if await rest(15, "rest +15") { return finish() }
        if await rest(15, "rest +15 again (straight after)") { return finish() }
        if await rest(-15, "rest −15 again (straight after)") { return finish() }
        if await rest(0, "Skip") { return finish() }
        if await complete("Set done: bench 2") { return finish() }
        // Three quick taps, as fast as a thumb: each reads the end the banner shows right then.
        for _ in 0..<3 {
            if let shown = current(), let end = shown.restEndsAt, let s = shown.strengthSessionId, let sid = UUID(uuidString: s) {
                await WorkoutActivityActions.adjustStrengthRest?(sid, Int(end.timeIntervalSince1970), 15, shown.restSetId.flatMap(UUID.init(uuidString:)))
                await WorkoutActivityActions.settle?()
            }
        }
        if await record("three quick +15 taps", model: model, expect: { shown in
            guard let timer = model.session.strength?.activeTimer else { return "the rest went away" }
            return timer.endsAtTs - timer.startedAtTs < 40 + 45 - 2 ? "not every tap counted (rest \(timer.endsAtTs - timer.startedAtTs)s)" : nil
        }) { return finish() }
        if await complete("Set done during the rest: bench 3") { return finish() }
        // Let lat pulldown's rest run out by itself (20 s).
        if await complete("Set done: pulldown 1") { return finish() }
        await wait(22)
        if await record("rest ran out by itself", model: model) { return finish() }
        if await complete("Set done: pulldown 2") { return finish() }
        if await rest(0, "Skip") { return finish() }
        if await record("pull-up: no weight planned", model: model, expect: { shown in
            shown?.nextSet == nil ? "no set shown" : nil
        }) { return finish() }
        if await complete("Set done: pull-up 1") { return finish() }
        if await record("every set ticked", model: model, expect: { shown in
            shown?.nextSet != nil ? "banner still offers a set" : shown?.restEndsAt != nil ? "a rest after the last set" : nil
        }) { return finish() }
        // Pause and resume from the logger; the banner follows.
        model.session.strength?.toggleWorkoutPause()
        if await record("paused", model: model, expect: { $0?.pausedElapsedSeconds == nil ? "banner not paused" : nil }) { return finish() }
        model.session.strength?.toggleWorkoutPause()
        if await record("resumed", model: model, expect: { $0?.pausedElapsedSeconds != nil ? "banner still paused" : nil }) { return finish() }
        finish()
    }

    private func finish() {
        write(failures == 0 ? "DONE: no disagreements" : "DONE: \(failures) failures")
    }
}

/// The banner as the Lock Screen draws it, over the page, while the sim runs.
struct KernLiftSimOverlay: View {
    @ObservedObject private var sim = KernLiftSim.shared

    var body: some View {
        if KernLiftSim.requested {
            VStack(alignment: .leading, spacing: 8) {
                Text(sim.step).font(.system(size: 13, weight: .bold)).foregroundStyle(.yellow)
                if let banner = sim.banner {
                    KernStrengthBanner(workout: banner.restSettled(), bpm: 112)
                        .padding(14)
                        .background(KernActivityColor.ground, in: RoundedRectangle(cornerRadius: 22))
                } else {
                    Text("No banner").foregroundStyle(.red)
                }
            }
            .padding(12)
            .background(.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 26))
            .padding(.horizontal, 10)
            .environment(\.colorScheme, .dark)
            .allowsHitTesting(false)
        }
    }
}
#endif
