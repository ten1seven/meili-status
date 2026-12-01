import Foundation
import UserNotifications

/// Posts usage alerts through Notification Center. Clicking one switches the menu to that workspace.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    /// Called on the main actor with the workspace id of a clicked notification.
    @MainActor var onOpen: ((String) -> Void)?

    private var center: UNUserNotificationCenter { .current() }

    override private init() {
        super.init()
        center.delegate = self
    }

    /// Asks once; later calls return the stored answer. Returns whether alerts may be shown.
    func requestAuthorization() async -> Bool {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional: return true
        case .denied: return false
        default: return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        }
    }

    func post(id: String, title: String, body: String, workspaceId: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["workspaceId": workspaceId]
        // Reusing the id replaces an earlier alert for the same workspace instead of stacking them.
        center.add(UNNotificationRequest(identifier: "usage.\(id)", content: content, trigger: nil))
    }

    // A menu bar app is always "frontmost" as far as alerts go, so ask for banners explicitly.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let workspaceId = response.notification.request.content.userInfo["workspaceId"] as? String
        Task { @MainActor in
            if let workspaceId, !workspaceId.isEmpty { self.onOpen?(workspaceId) }
            completionHandler()
        }
    }
}
