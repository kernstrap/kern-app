import Foundation
@preconcurrency import UserNotifications

// LOCAL PATCH 181 (not upstream): one place that registers notification buttons.
//
// `setNotificationCategories` replaces the whole set. Six features each read the set and wrote it back with
// their own added, and two of those running together could each write a set without the other's, which left
// a notification with no buttons. Here every category is kept in one table, changed on one queue, and the
// whole table is written each time.
enum NotificationCategories {
    private static let queue = DispatchQueue(label: "kern.notification-categories")
    nonisolated(unsafe) private static var table: [String: UNNotificationCategory] = [:]

    /// Adds or replaces these categories; the others registered stay.
    static func register(_ categories: Set<UNNotificationCategory>) {
        queue.async {
            for category in categories { table[category.identifier] = category }
            UNUserNotificationCenter.current().setNotificationCategories(Set(table.values))
        }
    }
}
