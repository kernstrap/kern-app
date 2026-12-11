import Foundation
import GRDB
import WhoopStore

// LOCAL PATCH (Kern 1.1.8): "Look around with example data" on the first screen. For someone without a strap yet,
// and for Apple's beta reviewer, who has none. Offered only on a fresh install, where the database is still empty:
// the app fills it with the made-up weeks of `AppleDemoSeeder`, and leaving empties it again and puts the settings
// back as they were before. While the example is on, nothing goes out and nothing comes in: no strap scan or
// connect, no Apple Health request, no sync, no report, no backup.
enum KernExample {
    private static let activeKey = "kern.example.active"
    private static let snapshotFile = "kern-example-defaults.plist"

    /// True while the example data is what the app shows.
    static var active: Bool { UserDefaults.standard.bool(forKey: activeKey) }

    /// The settings as they were before the example, kept in a file beside the database (not in the defaults
    /// themselves, which the example changes).
    private static var snapshotURL: URL? {
        guard let db = try? StorePaths.defaultDatabasePath() else { return nil }
        return URL(fileURLWithPath: db).deletingLastPathComponent().appendingPathComponent(snapshotFile)
    }

    private static var domain: String? { Bundle.main.bundleIdentifier }

    /// Fill the empty store with the example and show it.
    @MainActor
    static func enter(model: AppModel) async {
        guard !active else { return }
        if let domain, let url = snapshotURL {
            let before = UserDefaults.standard.persistentDomain(forName: domain) ?? [:]
            if let data = try? PropertyListSerialization.data(fromPropertyList: before, format: .binary, options: 0) {
                try? data.write(to: url, options: .atomic)
            }
        }
        model.disconnect()   // a strap already linked must not sync real data under the example
        UserDefaults.standard.set(true, forKey: activeKey)
        DemoPerson.applyIfUnset(to: model.profile)
        DemoDataset.seedGoalsIfEmpty()
        if let store = await model.repo.storeHandle() {
            await AppleDemoSeeder.seedIfRequested(into: store)
        }
        model.live.batteryPct = 68
        await model.repo.refresh(days: 120)
    }

    /// Until then the profile → weigh-in observer stays quiet (set while leaving).
    nonisolated(unsafe) static var quietProfileUntil = Date.distantPast

    /// Empty the store and put the settings back as they were before the example.
    @MainActor
    static func leave(model: AppModel) async {
        guard active else { return }
        if let store = await model.repo.storeHandle() {
            try? await store.registryWriter.write { db in
                try db.execute(sql: "PRAGMA defer_foreign_keys = ON")
                let tables = try String.fetchAll(db, sql: """
                    SELECT name FROM pragma_table_list
                    WHERE schema = 'main' AND type IN ('table', 'virtual')
                      AND name NOT LIKE 'sqlite_%' AND name NOT LIKE 'grdb_%'
                    """)
                // Twice: delete triggers queue change rows (healthExportChange) in tables already emptied.
                for _ in 0..<2 {
                    for table in tables {
                        try db.execute(sql: "DELETE FROM \(table.quotedDatabaseIdentifier)")
                    }
                }
            }
        }
        // The profile keeps its values in memory and writes them back on change. Give it the values it would read
        // from the old settings (the defaults its `init` uses when a key is missing), then put the old settings back
        // over whatever those writes left.
        var before: [String: Any] = [:]
        if let url = snapshotURL, let data = try? Data(contentsOf: url),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            before = plist
        }
        before[activeKey] = nil
        let profile = model.profile
        // Its weight observer would store these restored values as a weigh-in (debounced 1.5 s).
        quietProfileUntil = Date().addingTimeInterval(4)
        profile.dateOfBirth = before["profile.dateOfBirth"] as? Date ?? ProfileStore.dateOfBirth(forAge: 30)
        profile.sex = before["profile.sex"] as? String ?? "male"
        profile.bodyFormulaSex = before["profile.bodyFormulaSex"] as? String ?? ""
        profile.weightKg = before["profile.weightKg"] as? Double ?? 75
        profile.heightCm = before["profile.heightCm"] as? Double ?? 178
        profile.waistCm = before["profile.waistCm"] as? Double ?? 0
        if let domain { UserDefaults.standard.setPersistentDomain(before, forName: domain) }
        // Per-key removals as well: the screens watch single keys, and these two bring the first screen back.
        if before["noop.onboarded"] == nil { UserDefaults.standard.removeObject(forKey: "noop.onboarded") }
        UserDefaults.standard.removeObject(forKey: activeKey)
        if let url = snapshotURL { try? FileManager.default.removeItem(at: url) }
        model.live.batteryPct = nil
        await model.repo.refresh(days: 120)
    }
}
