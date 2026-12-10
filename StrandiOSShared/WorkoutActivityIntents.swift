import AppIntents
import Foundation

/// The Lock Screen / Dynamic Island workout controls reach the app through this bridge. The intent type has
/// to compile into the widget extension (the button lives there), but a `LiveActivityIntent` always RUNS in
/// the app's process, launching it in the background if needed; the app installs the handler at launch, so
/// in the widget process it simply stays nil and is never called.
@MainActor
enum WorkoutActivityActions {
    static var togglePause: (() -> Void)?
    /// LOCAL PATCH 91: the Lock Screen's two-tap End (`ActiveSessionController.lockScreenEnd`).
    static var lockScreenEnd: (() -> Void)?
    static var completeStrengthSet: ((UUID, UUID) async -> Void)?
    static var adjustStrengthRest: ((UUID, Int, Int, UUID?) async -> Void)?
    /// LOCAL PATCH 268: waits until the banner shows what the action changed, before the intent returns and iOS
    /// may suspend Kern again.
    static var settle: (() async -> Void)?
}

/// Complete only the set named by the Live Activity. A delayed action cannot complete the next set.
struct CompleteStrengthSetIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Complete strength set"
    static let isDiscoverable = false

    @Parameter(title: "Session") var sessionId: String
    @Parameter(title: "Set") var setId: String

    init() {}
    init(sessionId: String, setId: String) {
        self.sessionId = sessionId
        self.setId = setId
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let session = UUID(uuidString: sessionId), let set = UUID(uuidString: setId) {
            await WorkoutActivityActions.completeStrengthSet?(session, set)
        }
        await WorkoutActivityActions.settle?()   // LOCAL PATCH 268
        return .result()
    }
}

/// Change only the rest timer whose end was displayed when this button was tapped.
struct AdjustStrengthRestIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Adjust strength rest"
    static let isDiscoverable = false

    @Parameter(title: "Session") var sessionId: String
    @Parameter(title: "Rest end") var expectedEnd: Int
    @Parameter(title: "Seconds") var seconds: Int
    /// LOCAL PATCH 268: the set the rest follows, which names the rest when the end has moved meanwhile.
    @Parameter(title: "Rest after set") var restSetId: String?

    init() {}
    init(sessionId: String, expectedEnd: Int, seconds: Int, restSetId: String? = nil) {
        self.sessionId = sessionId
        self.expectedEnd = expectedEnd
        self.seconds = seconds
        self.restSetId = restSetId
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let session = UUID(uuidString: sessionId) {
            await WorkoutActivityActions.adjustStrengthRest?(session, expectedEnd, seconds, restSetId.flatMap(UUID.init(uuidString:)))
        }
        await WorkoutActivityActions.settle?()   // LOCAL PATCH 268
        return .result()
    }
}

/// Pause or resume the running workout from the Live Activity, without opening NOOP. Ending is deliberately
/// NOT an intent: the End control opens the app and asks, so a tap in a pocket can never finish a run.
struct ToggleWorkoutPauseIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause or resume workout"
    static let isDiscoverable = false

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        WorkoutActivityActions.togglePause?()
        await WorkoutActivityActions.settle?()   // LOCAL PATCH 268
        return .result()
    }
}

/// LOCAL PATCH 91: End on the Lock Screen. The first tap asks for a second; the second ends and saves.
struct EndWorkoutFromLockScreenIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "End workout"
    static let isDiscoverable = false

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        WorkoutActivityActions.lockScreenEnd?()
        await WorkoutActivityActions.settle?()   // LOCAL PATCH 268
        return .result()
    }
}
