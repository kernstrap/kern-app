import Foundation

// LOCAL PATCH (not upstream): what the four Kern widgets show.
//
// The app writes one of these to the shared App Group whenever Today has loaded or a strap sync has
// landed, and the widgets draw it. It is the figures the app's own pages show, copied; a widget works
// nothing out.
public struct KernWidgetSnapshot: Codable, Equatable, Sendable {
    public static let key = "kern.widget.day.v1"
    public static let kinds = ["KernTodayWidget", "KernEnergyWidget", "KernSleepWidget", "KernHeartWidget"]

    /// When the app wrote it, and the local day it describes ("yyyy-MM-dd").
    public var updated: Double
    public var day: String

    public var active: Double?
    public var resting: Double?
    public var digestion: Double?
    public var total: Double?
    /// The mean active energy of the last finished days, when there are at least seven.
    public var usualActive: Double?
    /// Active kcal per local hour, 24 slots.
    public var hourly: [Double]
    public var steps: Int?

    /// The night that ended on this day, if one has.
    public var asleepMin: Double?
    public var inBedMin: Double?
    public var deepMin: Double?
    public var remMin: Double?
    public var lightMin: Double?
    public var awakeMin: Double?
    public var rest: Double?
    public var bedTs: Int?
    public var wakeTs: Int?
    /// LOCAL PATCH 119: true while the night may still be going on; its figures are so far.
    public var nightOpen: Bool?

    public var restingHr: Int?
    public var hrv: Double?
    public var latestBpm: Int?
    public var latestAt: Double?
    public var hrLow: Int?
    public var hrHigh: Int?
    /// The day's heart rate, one value per half hour since midnight, 0 where nothing was recorded.
    public var curve: [Double]

    public var charge: Double?

    public init(updated: Double, day: String) {
        self.updated = updated
        self.day = day
        hourly = []
        curve = []
    }

    public static func load() -> KernWidgetSnapshot? {
        guard let data = UserDefaults(suiteName: WatchScoreSnapshot.appGroupId)?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(KernWidgetSnapshot.self, from: data)
    }

    /// Returns false when the App Group could not be opened or nothing was written.
    @discardableResult
    public func save() -> Bool {
        guard let defaults = UserDefaults(suiteName: WatchScoreSnapshot.appGroupId),
              let data = try? JSONEncoder().encode(self) else { return false }
        defaults.set(data, forKey: Self.key)
        return true
    }
}
