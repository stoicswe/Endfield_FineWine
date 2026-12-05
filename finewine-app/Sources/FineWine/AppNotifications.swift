import Foundation
import UserNotifications

/// The app's one delegate for its notifications. macOS allows a single delegate and a single
/// set of categories per app, so each kind of notification registers its category and what to
/// do with an answer here.
@MainActor
final class AppNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AppNotifications()

    private var categories: [String: UNNotificationCategory] = [:]
    private var handlers: [String: (UNNotificationResponse) -> Void] = [:]

    func register(_ category: UNNotificationCategory, handler: @escaping (UNNotificationResponse) -> Void) {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        categories[category.identifier] = category
        handlers[category.identifier] = handler
        center.setNotificationCategories(Set(categories.values))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let category = response.notification.request.content.categoryIdentifier
        nonisolated(unsafe) let response = response
        nonisolated(unsafe) let completionHandler = completionHandler
        Task { @MainActor in
            if let handler = AppNotifications.shared.handlers[category] { handler(response) }
            else { AppModel.shared.openMainWindow() }
            completionHandler()
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner])
    }
}
