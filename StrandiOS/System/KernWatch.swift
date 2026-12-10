import Combine
import Foundation

/// LOCAL PATCH (Kern 1.1.5): lets a view watch a few facts of `LiveState` or `AppModel` instead of the whole object.
///
/// `LiveState` publishes with every heart rate and R-R value, and the strap streams all day, so a view holding it as an
/// `@EnvironmentObject` runs its body several times a second for as long as it is on screen, whether or not it shows a
/// heart rate. `AppModel` does the same, less often, through its smoothed `bpm`. A view that shows a battery level or a
/// connection state holds a `KernWatch` instead: it runs again only when one of the values its `key` returns changes.
/// The same gate upstream gave its Test Centre (`SettingsLiveGate`), with the facts chosen by each view.
@MainActor
final class KernWatch<Object: ObservableObject>: ObservableObject
where Object.ObjectWillChangePublisher == ObservableObjectPublisher {
    let object: Object
    private var subscription: AnyCancellable?

    init<Key: Equatable>(_ object: Object, _ key: @escaping (Object) -> Key) {
        self.object = object
        var last = key(object)
        // `objectWillChange` fires before the new value is stored, so the comparison waits for the main queue.
        subscription = object.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak object] _ in
                MainActor.assumeIsolated {
                    guard let self, let object else { return }
                    let now = key(object)
                    if now != last {
                        last = now
                        self.objectWillChange.send()
                    }
                }
            }
    }
}

/// The app's one `AppModel` and its `LiveState`, read without watching them. The app builds the model before any
/// view exists, so these are set whenever a view's body runs.
@MainActor
enum KernWatched {
    static var model: AppModel { AppModel.shared! }
    static var live: LiveState { model.live }

    /// Several facts at once: `KernWatched.live { [$0.connected, $0.batteryPct] }`.
    static func live(_ key: @escaping (LiveState) -> [AnyHashable]) -> KernWatch<LiveState> { KernWatch(live, key) }
    static func model(_ key: @escaping (AppModel) -> [AnyHashable]) -> KernWatch<AppModel> { KernWatch(model, key) }
    /// One fact that is Equatable but not Hashable: `KernWatched.modelValue { $0.cyclePhase }`.
    static func liveValue<Key: Equatable>(_ key: @escaping (LiveState) -> Key) -> KernWatch<LiveState> { KernWatch(live, key) }
    static func modelValue<Key: Equatable>(_ key: @escaping (AppModel) -> Key) -> KernWatch<AppModel> { KernWatch(model, key) }
}
