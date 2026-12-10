import WidgetKit
import SwiftUI
import StrandDesign

/// The widget extension entry point. Bundles the glanceable widget, the three-rings widget
/// (redesign §9), the energy widget, the live-HR Live Activity, the heart-rate trace widget (#1957),
/// the stress curve widget (#2040), the Coach brief widget, the strap-sync Live Activity and the ten
/// fitness widgets (`NOOPFitnessWidgets`).
///
/// The brief widget renders whatever `CoachBriefScheduler` last stored, and that store is now fed by
/// this fork's OWN brief (`AICoachEngine.generateBriefText`) rather than a second generation path, so
/// the widget, the notification and the Coach transcript quote one model run.
@main
struct NOOPWidgetBundle: WidgetBundle {
    /// The widgets follow the app's design choice, which the app mirrors into the App Group.
    init() {
        let on = UserDefaults(suiteName: WatchScoreSnapshot.appGroupId)?.bool(forKey: WatchScoreSnapshot.forgeDesignKey) ?? false
        NoopVisualStyle.skin = on ? .forge : .standard
        NoopVisualStyle.forgeProfile = NoopVisualStyle.ForgeColorProfile.resolve(
            UserDefaults(suiteName: WatchScoreSnapshot.appGroupId)?.string(forKey: NoopVisualStyle.ForgeColorProfile.storageKey))
    }

    // LOCAL PATCH: the four Kern widgets replace the original set (the glance, rings, energy, heart,
    // stress, coach, goal and fitness widgets), which drew another design and, re-signed, half of which
    // showed nothing. The two Live Activities stay: live heart rate and the strap sync.
    var body: some Widget {
        KernTodayWidget()
        KernEnergyWidget()
        KernSleepWidget()
        KernHeartWidget()
        NOOPLiveActivity()
        SyncLiveActivity()
    }
}
