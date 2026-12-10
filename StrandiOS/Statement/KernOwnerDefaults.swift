import Foundation

// LOCAL PATCH 228: Kern's choices that used to be on for everyone are now off until turned on. A build made with
// the owner's sync token (`KernSync.token`) stores them as on, once; a phone that already stored a value, either
// way, keeps it.
@MainActor
enum KernOwnerDefaults {
    private static let doneKey = "local.owner.defaults.v1"

    static func seedOnce(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: doneKey) else { return }
        defaults.set(true, forKey: doneKey)
        guard !KernSync.token.isEmpty else { return }
        for key in [BLEManager.liveStepsEnabledKey, AlarmActions.skipWhenUpKey] where defaults.object(forKey: key) == nil {
            defaults.set(true, forKey: key)
        }
    }
}
