import SwiftUI
import StrandAnalytics

// LOCAL PATCH (not upstream): the Apple Watch's three rings, from the strap (`ActivityRings`): their goals.

enum KernRingGoals {
    static let moveKey = "local.rings.move"
    static let exerciseKey = "local.rings.exercise"
    static let standKey = "local.rings.stand"

    static var current: ActivityRings.Goals {
        let defaults = UserDefaults.standard
        let move = defaults.double(forKey: moveKey)
        let exercise = defaults.integer(forKey: exerciseKey)
        let stand = defaults.integer(forKey: standKey)
        return ActivityRings.Goals(moveKcal: move > 0 ? move : 400, exerciseMinutes: exercise > 0 ? exercise : 30,
                                   standHours: stand > 0 ? stand : 12)
    }

    /// LOCAL PATCH 191: the three-ring card left the Energy page (Move is the page's own ring, Exercise and
    /// Stand are tiles), so the colours live here: Move in the Energy ring's, the other two as they were.
    static let moveColor = Statement.energy
    static let exerciseColor = Statement.good
    static let standColor = Statement.vitals
}

// LOCAL PATCH 214: the goals sheet and page (`KernRingGoalsSheet`, `KernRingGoalsPage`) are the one goals home
// now, in KernGoalsHome.swift, with the weekly, monthly and long-term goals beside the day's.
