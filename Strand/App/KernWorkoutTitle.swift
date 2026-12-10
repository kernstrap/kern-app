import Foundation
import StrandCore
import WhoopStore

// LOCAL PATCH 91 (not upstream): the name Kern shows for a workout, the way Apple's Workout app names
// them: "Outdoor Walk" with a route, "Indoor Walk" without, and the catalogue's own name otherwise. The
// stored sport stays the catalogue name ("Walking"), so history, Health and scoring are unchanged.
enum KernWorkoutTitle {
    static func title(sport: String, gps: Bool) -> String {
        switch (sport, gps) {
        case ("Walking", true): return String(localized: "Outdoor Walk")
        case ("Walking", false): return String(localized: "Indoor Walk")
        case ("Running", true): return String(localized: "Outdoor Run")
        case ("Running", false): return String(localized: "Indoor Run")
        case ("Cycling", true): return String(localized: "Outdoor Cycle")
        case ("Cycling", false): return String(localized: "Indoor Cycle")
        case ("Hiking", _): return String(localized: "Hike")
        default: return WorkoutSource.localizedDisplaySport(sport)
        }
    }

    /// LOCAL PATCH 121: a stored workout's name. One without a route counts as outdoor when the wearer
    /// said so (`KernWorkoutPlace`), as a walk added afterwards from the strap's data has no route.
    static func title(row: WorkoutRow, gps: Bool) -> String {
        title(sport: row.sport, gps: gps || KernWorkoutPlace.isOutdoor(row))
    }
}

/// LOCAL PATCH 121: which workouts without a route were outdoors, by the wearer's word. Kept on the
/// phone (UserDefaults), keyed by start and sport, the workout's natural key; only the name uses it.
enum KernWorkoutPlace {
    private static let key = "kern.workout.outdoor"

    /// Sports whose name says indoor or outdoor.
    static func hasPlace(_ sport: String) -> Bool { ["Walking", "Running", "Cycling"].contains(sport) }

    static func id(startTs: Int, sport: String) -> String { "\(startTs)|\(sport)" }

    static func isOutdoor(_ row: WorkoutRow) -> Bool {
        hasPlace(row.sport) && (UserDefaults.standard.stringArray(forKey: key) ?? []).contains(id(startTs: row.startTs, sport: row.sport))
    }

    static func set(startTs: Int, sport: String, outdoor: Bool) {
        var ids = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        let id = id(startTs: startTs, sport: sport)
        if outdoor { ids.insert(id) } else { ids.remove(id) }
        UserDefaults.standard.set(Array(ids).sorted(), forKey: key)
    }
}
