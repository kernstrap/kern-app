#if os(iOS)
import Foundation
import ActivityKit

/// Live Activity attributes for an active live-HR / workout session. Shared between the app (which
/// starts/updates the activity) and the widget extension (which renders it on the Lock Screen and in
/// the Dynamic Island).
public struct NOOPActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var bpm: Int?
        public var recovery: Int?
        public var bonded: Bool
        // Effort / strain on NOOP's 0–100 axis (#446): one more stat in the Dynamic Island expanded
        // region. OPTIONAL with a nil default so an activity started by an older build still decodes.
        public var effort: Int?
        /// Present while a workout session runs; the activity then shows the workout instead of the plain
        /// live-HR summary. OPTIONAL so an activity started by an older build still decodes.
        public var workout: Workout?

        public init(bpm: Int?, recovery: Int?, bonded: Bool, effort: Int? = nil, workout: Workout? = nil) {
            self.bpm = bpm
            self.recovery = recovery
            self.bonded = bonded
            self.effort = effort
            self.workout = workout
        }
    }

    /// The running workout, with absolute times so elapsed time and a rest countdown are counted by the
    /// system rather than by per-second pushes.
    public struct Workout: Codable, Hashable {
        public enum Kind: String, Codable, Hashable { case strength, cardio }
        public struct NextSet: Codable, Hashable {
            public var id: String
            public var exercise: String
            public var label: String
            public var heading: String
            public var target: String?
            public var canComplete: Bool

            public init(id: String, exercise: String, label: String, heading: String,
                        target: String?, canComplete: Bool) {
                self.id = id
                self.exercise = exercise
                self.label = label
                self.heading = heading
                self.target = target
                self.canComplete = canComplete
            }
        }
        public var kind: Kind
        public var title: String
        /// Elapsed time counts from here once pauses are taken out.
        public var elapsedAnchor: Date
        /// Frozen elapsed seconds while paused; nil while running.
        public var pausedElapsedSeconds: Int?
        public var zone: Int?
        public var distanceM: Double?
        public var paceSecPerKm: Double?
        public var setsDone: Int?
        public var setsTotal: Int?
        public var restEndsAt: Date?
        public var restStartedAt: Date?
        /// Optional for activities started by an older build.
        public var strengthSessionId: String?
        public var nextSet: NextSet?
        /// Why the last strap double-tap was not logged, already localized by the app. OPTIONAL so an
        /// activity started by an older build still decodes.
        public var notice: String?
        /// SF Symbol for the sport, chosen by the app from the stored sport key. `title` is the localized
        /// name ("Laufen"), which the widget cannot map back to a sport. OPTIONAL for older activities.
        public var symbol: String?
        // LOCAL PATCH 91: live steps, average speed (a sport read in km/h), active kcal, and whether the
        // Lock Screen's End is waiting for its second tap. Optional so an older activity still decodes.
        public var steps: Int?
        public var speedKmh: Double?
        public var kcal: Int?
        public var endArmed: Bool?
        /// LOCAL PATCH 268: the set the running rest follows. A rest's −15 / +15 / Skip name the rest by it, not
        /// only by its end, which every tap moves: a second quick tap still carried the end before the first.
        /// Optional so an older activity still decodes.
        public var restSetId: String?

        public init(kind: Kind, title: String, elapsedAnchor: Date, pausedElapsedSeconds: Int?, zone: Int?,
                    distanceM: Double?, paceSecPerKm: Double?, setsDone: Int?, setsTotal: Int?,
                    restEndsAt: Date?, restStartedAt: Date? = nil,
                    strengthSessionId: String? = nil, nextSet: NextSet? = nil,
                    notice: String? = nil, symbol: String? = nil,
                    steps: Int? = nil, speedKmh: Double? = nil, kcal: Int? = nil, endArmed: Bool? = nil,
                    restSetId: String? = nil) {
            self.restSetId = restSetId
            self.steps = steps
            self.speedKmh = speedKmh
            self.kcal = kcal
            self.endArmed = endArmed
            self.kind = kind
            self.title = title
            self.elapsedAnchor = elapsedAnchor
            self.pausedElapsedSeconds = pausedElapsedSeconds
            self.zone = zone
            self.distanceM = distanceM
            self.paceSecPerKm = paceSecPerKm
            self.setsDone = setsDone
            self.setsTotal = setsTotal
            self.restEndsAt = restEndsAt
            self.restStartedAt = restStartedAt
            self.strengthSessionId = strengthSessionId
            self.nextSet = nextSet
            self.notice = notice
            self.symbol = symbol
        }
    }

    /// Static title shown for the session.
    public var title: String

    public init(title: String = "Live HR") {
        self.title = title
    }
}
#endif
