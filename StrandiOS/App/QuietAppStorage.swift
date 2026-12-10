import SwiftUI

// LOCAL PATCH 63: a stand-in for SwiftUI's `@AppStorage`, for the iPhone app only.
//
// Every key in this app has a dot in it ("noop.onboarded", "chart.style"). SwiftUI cannot watch such a
// key on its own, so its `@AppStorage` listens for "some default changed" and redraws on every write
// to UserDefaults, whatever the key. The app writes defaults all the time (battery, Health anchors,
// sync marks) and has some 700 of these, six of them on the App itself, so each write rebuilt the
// whole window: 100 to 200 ms of layout, seen in a profile on the phone on 22 Nov. This one reads the
// value again on that same notice and only redraws when ITS value is different.
//
// Named `AppStorage` on purpose: a type in the app's own module wins over the imported one, so no
// call site changes. The Mac app does not compile this file and keeps SwiftUI's.

final class QuietDefaultsBox<Value: Equatable>: ObservableObject {
    private(set) var value: Value
    private let store: UserDefaults
    private let read: (UserDefaults) -> Value
    private let save: (UserDefaults, Value) -> Void
    private var token: NSObjectProtocol?

    init(store: UserDefaults, read: @escaping (UserDefaults) -> Value,
         save: @escaping (UserDefaults, Value) -> Void) {
        self.store = store
        self.read = read
        self.save = save
        self.value = read(store)
        // On the main queue: straight away for a write made on the main thread, next turn otherwise.
        token = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: store, queue: .main
        ) { [weak self] _ in self?.reload() }
    }

    deinit {
        if let token { NotificationCenter.default.removeObserver(token) }
    }

    private func reload() {
        let fresh = read(store)
        guard fresh != value else { return }
        objectWillChange.send()
        value = fresh
    }

    func write(_ newValue: Value) {
        guard newValue != value else { return }
        objectWillChange.send()
        value = newValue
        save(store, newValue)
    }
}

@propertyWrapper
struct AppStorage<Value: Equatable>: DynamicProperty {
    @StateObject private var box: QuietDefaultsBox<Value>

    fileprivate init(store: UserDefaults?, read: @escaping (UserDefaults) -> Value,
                     save: @escaping (UserDefaults, Value) -> Void) {
        let store = store ?? .standard
        _box = StateObject(wrappedValue: QuietDefaultsBox(store: store, read: read, save: save))
    }

    var wrappedValue: Value {
        get { box.value }
        nonmutating set { box.write(newValue) }
    }

    var projectedValue: Binding<Value> {
        let box = box
        return Binding(get: { box.value }, set: { box.write($0) })
    }
}

private func quietPlain<T>(_ key: String, _ fallback: T) -> (UserDefaults) -> T {
    { ($0.object(forKey: key) as? T) ?? fallback }
}

private func quietOptional<T>(_ key: String) -> (UserDefaults) -> T? {
    { $0.object(forKey: key) as? T }
}

private func quietSave<T>(_ key: String) -> (UserDefaults, T) -> Void {
    { $0.set($1, forKey: key) }
}

private func quietSaveOptional<T>(_ key: String) -> (UserDefaults, T?) -> Void {
    { store, value in
        if let value { store.set(value, forKey: key) } else { store.removeObject(forKey: key) }
    }
}

extension AppStorage where Value == Bool {
    init(wrappedValue: Bool, _ key: String, store: UserDefaults? = nil) {
        // `bool(forKey:)` also reads "YES", 1 and the like, as SwiftUI's does.
        self.init(store: store,
                  read: { $0.object(forKey: key) == nil ? wrappedValue : $0.bool(forKey: key) },
                  save: quietSave(key))
    }
}

extension AppStorage where Value == Int {
    init(wrappedValue: Int, _ key: String, store: UserDefaults? = nil) {
        self.init(store: store,
                  read: { $0.object(forKey: key) == nil ? wrappedValue : $0.integer(forKey: key) },
                  save: quietSave(key))
    }
}

extension AppStorage where Value == Double {
    init(wrappedValue: Double, _ key: String, store: UserDefaults? = nil) {
        self.init(store: store,
                  read: { $0.object(forKey: key) == nil ? wrappedValue : $0.double(forKey: key) },
                  save: quietSave(key))
    }
}

extension AppStorage where Value == String {
    init(wrappedValue: String, _ key: String, store: UserDefaults? = nil) {
        self.init(store: store, read: { $0.string(forKey: key) ?? wrappedValue }, save: quietSave(key))
    }
}

extension AppStorage where Value == Data {
    init(wrappedValue: Data, _ key: String, store: UserDefaults? = nil) {
        self.init(store: store, read: quietPlain(key, wrappedValue), save: quietSave(key))
    }
}

extension AppStorage where Value == URL {
    init(wrappedValue: URL, _ key: String, store: UserDefaults? = nil) {
        self.init(store: store, read: { $0.url(forKey: key) ?? wrappedValue },
                  save: { $0.set($1, forKey: key) })
    }
}

extension AppStorage where Value: RawRepresentable, Value.RawValue == String {
    init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) {
        self.init(store: store,
                  read: { $0.string(forKey: key).flatMap(Value.init(rawValue:)) ?? wrappedValue },
                  save: { $0.set($1.rawValue, forKey: key) })
    }
}

extension AppStorage where Value: RawRepresentable, Value.RawValue == Int {
    init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) {
        self.init(store: store,
                  read: { ($0.object(forKey: key) as? Int).flatMap(Value.init(rawValue:)) ?? wrappedValue },
                  save: { $0.set($1.rawValue, forKey: key) })
    }
}

extension AppStorage where Value == Bool? {
    init(_ key: String, store: UserDefaults? = nil) {
        self.init(store: store, read: quietOptional(key), save: quietSaveOptional(key))
    }
}

extension AppStorage where Value == Int? {
    init(_ key: String, store: UserDefaults? = nil) {
        self.init(store: store, read: quietOptional(key), save: quietSaveOptional(key))
    }
}

extension AppStorage where Value == Double? {
    init(_ key: String, store: UserDefaults? = nil) {
        self.init(store: store, read: quietOptional(key), save: quietSaveOptional(key))
    }
}

extension AppStorage where Value == String? {
    init(_ key: String, store: UserDefaults? = nil) {
        self.init(store: store, read: quietOptional(key), save: quietSaveOptional(key))
    }
}

extension AppStorage where Value == Data? {
    init(_ key: String, store: UserDefaults? = nil) {
        self.init(store: store, read: quietOptional(key), save: quietSaveOptional(key))
    }
}
