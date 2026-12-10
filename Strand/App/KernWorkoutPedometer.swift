import Foundation
#if os(iOS)
@preconcurrency import CoreMotion
#endif

// LOCAL PATCH 91 (not upstream): live steps, cadence and step distance for a running on-foot workout.
//
// The phone's own step counter (`CMPedometer.startUpdates`), which the motion coprocessor keeps anyway, so
// it costs next to nothing. It reports totals from the workout's start; time spent paused is taken out by
// remembering the count at the pause and subtracting what came in until the resume. The strap's counter
// arrives only with a sync, minutes late, so it is the saved figure afterwards (`WorkoutDetailView`
// prefers it once offloaded) and this is the live one. macOS has no pedometer: everything stays nil.
@MainActor
final class KernWorkoutPedometer: ObservableObject {
    @Published private(set) var steps: Int?
    @Published private(set) var distanceM: Double?
    @Published private(set) var cadenceSpm: Double?
    private(set) var cadenceAt: Date?

    private var rawSteps = 0
    private var rawDistance = 0.0
    private var excludedSteps = 0
    private var excludedDistance = 0.0
    private var pausedAtSteps: Int?
    private var pausedAtDistance: Double?
    private var running = false

    #if os(iOS)
    private let pedometer = CMPedometer()
    #endif

    /// Counts from `start`, which may lie in the past (a workout restored after the app was killed).
    func start(from start: Date) {
        stop()
        rawSteps = 0; rawDistance = 0; excludedSteps = 0; excludedDistance = 0
        pausedAtSteps = nil; pausedAtDistance = nil
        steps = nil; distanceM = nil; cadenceSpm = nil; cadenceAt = nil
        #if os(iOS)
        guard CMPedometer.isStepCountingAvailable() else { return }
        switch CMPedometer.authorizationStatus() {
        case .denied, .restricted: return
        default: break
        }
        running = true
        steps = 0
        pedometer.startUpdates(from: start) { [weak self] data, _ in
            guard let data else { return }
            let count = data.numberOfSteps.intValue
            let meters = data.distance?.doubleValue
            let cadence = data.currentCadence?.doubleValue
            Task { @MainActor [weak self] in self?.receive(steps: count, meters: meters, cadence: cadence) }
        }
        #endif
    }

    func pause() {
        guard running, pausedAtSteps == nil else { return }
        pausedAtSteps = rawSteps
        pausedAtDistance = rawDistance
        cadenceSpm = nil
    }

    func resume() {
        guard let steps = pausedAtSteps else { return }
        excludedSteps += max(0, rawSteps - steps)
        excludedDistance += max(0, rawDistance - (pausedAtDistance ?? rawDistance))
        pausedAtSteps = nil
        pausedAtDistance = nil
        publish()
    }

    func stop() {
        #if os(iOS)
        if running { pedometer.stopUpdates() }
        #endif
        running = false
    }

    /// Cadence only while it is current: the counter stops reporting when the walker stops.
    func cadence(at now: Date) -> Double? {
        guard let at = cadenceAt, now.timeIntervalSince(at) <= 10 else { return nil }
        return cadenceSpm
    }

    private func receive(steps count: Int, meters: Double?, cadence: Double?) {
        guard running else { return }
        rawSteps = max(rawSteps, count)
        if let meters { rawDistance = max(rawDistance, meters) }
        if pausedAtSteps == nil, let cadence, cadence > 0 {
            cadenceSpm = cadence * 60     // steps per second → per minute
            cadenceAt = Date()
        }
        publish()
    }

    private func publish() {
        let countedSteps = (pausedAtSteps ?? rawSteps) - excludedSteps
        let countedDistance = (pausedAtDistance ?? rawDistance) - excludedDistance
        steps = max(0, countedSteps)
        distanceM = countedDistance > 0 ? countedDistance : nil
    }
}
