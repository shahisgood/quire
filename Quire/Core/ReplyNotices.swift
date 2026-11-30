import UIKit
import UserNotifications

/// "Reply ready" notifications, for a reply that finishes while you're away from Quire (it can
/// now carry on in the background; see `BackgroundReplies`). Off until you turn it on in Settings,
/// which is when iOS asks.
enum ReplyNotices {
    /// Asks iOS, the first time; afterwards, says what was decided.
    static func authorize() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let current = await center.notificationSettings()
        switch current.authorizationStatus {
        case .authorized, .provisional, .ephemeral: return true
        case .denied: return false
        default: return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        }
    }

    /// One notice per chat: a newer reply in the same chat replaces the older one.
    static func post(chatId: String, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title.isEmpty ? "Reply ready" : title
        content.body = body.isEmpty ? "Your reply is ready." : body
        content.sound = .default
        content.threadIdentifier = chatId
        content.userInfo = ["chat": chatId]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "reply.\(chatId)", content: content, trigger: nil))
    }

    /// Takes back every notice still in Notification Centre (each carries a chat's name and the
    /// start of a reply): when everything is erased.
    static func clearDelivered() {
        let center = UNUserNotificationCenter.current()
        center.removeAllDeliveredNotifications()
        center.removeAllPendingNotificationRequests()
    }
}

/// Opens the chat a tapped notice is about, by way of the same queue the Home Screen's quick
/// actions use, so it works whether Quire was running or not. While you're in Quire, notices
/// aren't shown at all: the toast says it there.
final class ReplyNoticeDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ReplyNoticeDelegate()

    /// Answered on the main queue, as UIKit expects of the completion handler.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = response.notification.request.content.userInfo["chat"] as? String
        DispatchQueue.main.async {
            if let id { QuickActions.shared.pending = .open(chatId: id) }
            completionHandler()
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        DispatchQueue.main.async { completionHandler([]) }
    }
}
