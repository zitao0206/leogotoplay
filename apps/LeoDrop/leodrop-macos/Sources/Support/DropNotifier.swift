import Foundation
import UserNotifications

/// 本地通知。只在真有内容到位时推，同一状态不重复推。
final class DropNotifier: @unchecked Sendable {
    static let shared = DropNotifier()

    private var didRequest = false

    func requestAuthorizationIfNeeded() {
        guard !didRequest else { return }
        didRequest = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// 权限被拒时不报错、不重试：菜单栏红点和 App 内角标是兜底。
    func notify(title: String, body: String, identifier: String = UUID().uuidString) {
        requestAuthorizationIfNeeded()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }
}
