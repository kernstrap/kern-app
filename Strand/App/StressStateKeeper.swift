import Foundation

// LOCAL PATCH 199 (upstream 4675c8503): the stress check-in keeps its state in memory.
import StrandAnalytics

/// Holds the stress check-in's detector state in memory and decides when it reaches the preferences.
///
/// The detector advances on every R-R packet, about once a second. Writing each step to `UserDefaults` woke every
/// `@AppStorage` reader and redrew all tabs with it (measured on an iPhone, 2026-12-03). A changed state is
/// written at most once per `interval`; one that carries a nudge is written at once, so a relaunch cannot repeat
/// it; leaving the app writes whatever is outstanding.
struct StressStateKeeper {
    static let interval: TimeInterval = 60

    private(set) var state: StressOnsetDetector.State
    private var saved: StressOnsetDetector.State
    private var savedAt: Date?
    private let save: (StressOnsetDetector.State) -> Void

    init(load: () -> StressOnsetDetector.State = BiofeedbackPrefs.loadStressState,
         save: @escaping (StressOnsetDetector.State) -> Void = BiofeedbackPrefs.saveStressState) {
        let stored = load()
        state = stored
        saved = stored
        self.save = save
    }

    mutating func advance(to next: StressOnsetDetector.State, at now: Date) {
        state = next
        guard let savedAt else {
            // The first packet after a launch starts the minute rather than writing.
            self.savedAt = now
            if next.lastFireAt != saved.lastFireAt { flush(at: now) }
            return
        }
        // `abs`: a clock set back must not hold the next write off until it has caught up.
        if next.lastFireAt != saved.lastFireAt || abs(now.timeIntervalSince(savedAt)) >= Self.interval {
            flush(at: now)
        }
    }

    mutating func flush(at now: Date) {
        savedAt = now
        guard state != saved else { return }
        save(state)
        saved = state
    }
}
