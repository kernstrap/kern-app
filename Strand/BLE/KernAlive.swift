import Foundation

/// LOCAL PATCH 89 (not upstream): strap data arriving means Kern is running. At most once every five
/// minutes this calls `onAlive`, which on the iPhone pushes back the reminder that fires only when Kern
/// has stopped (`KernAliveReminder`). Nothing is set on the Mac, so there it does nothing.
enum KernAlive {
    nonisolated(unsafe) static var onAlive: (@Sendable () -> Void)?
    nonisolated(unsafe) private static var last: TimeInterval = 0
    static let minInterval: TimeInterval = 300

    static func noteData(now: TimeInterval = Date().timeIntervalSince1970) {
        guard now - last >= minInterval else { return }
        last = now
        onAlive?()
    }
}
