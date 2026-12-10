import SwiftUI
import StrandDesign
import WhoopStore

// LOCAL PATCH 119 (not upstream): a night that may still be going on is marked as unfinished on every
// screen that shows it. Patch 86 decided whether today's night is open (`StatementDay.nightOpen`, from
// `SleepWindowSettledness.nightStillOpen`) but only the Sleep page's headline sentence used it; the score
// ring, the Summary gauge, the Sleep page tiles and the widgets showed the night as done. This holds the
// one answer, resolved where StatementDay loads today, for the views that have no StatementDay of their
// own (the Sleep page).

@MainActor
final class KernNightOpen: ObservableObject {
    static let shared = KernNightOpen()

    /// The end of today's newest night while it may still be going on, nil once it is final.
    @Published private(set) var openEndTs: Int?

    func update(openEndTs: Int?) {
        if self.openEndTs != openEndTs { self.openEndTs = openEndTs }
    }

    /// Whether this night is today's newest one and may still be going on.
    func isOpen(_ night: Night?) -> Bool {
        guard let openEndTs, let night else { return false }
        return night.session.endTs == openEndTs
    }

    /// The sentence that explains it, the same wherever it is shown.
    nonisolated static func explanation(_ night: Night) -> String {
        "Data up to \(UnsettledNightReadout.timeString(night.session.endTs)). If you're still in bed or fall back "
            + "asleep, the time asleep and the score will change. It's final about 30 minutes after you're up."
    }
}

