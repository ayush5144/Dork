import AppKit
@preconcurrency import UserNotifications

/// Shows a macOS notification when a tab needs the user while Dork or that tab is not in front.
/// Clicking the notification brings Dork forward on that tab.
@MainActor
enum AttentionNotifier {
    private static var authorized: Bool?
    private static let delegate = Delegate()

    /// Notifications need a real app bundle; a development build run from the terminal has none.
    private static var available: Bool { Bundle.main.bundleIdentifier != nil && Bundle.main.bundlePath.hasSuffix(".app") }

    static func setUp() {
        guard available else { return }
        UNUserNotificationCenter.current().delegate = delegate
    }

    static func notify(tab: Tab, title: String, body: String) {
        guard available else { return }
        let request = makeRequest(
            tabID: tab.id.uuidString,
            title: title.isEmpty ? tab.displayTitle : title,
            subtitle: tab.workspace?.name ?? "",
            body: body
        )
        if authorized == true {
            UNUserNotificationCenter.current().add(request)
            return
        }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            if granted { UNUserNotificationCenter.current().add(request) }
            DispatchQueue.main.async { MainActor.assumeIsolated { authorized = granted } }
        }
    }

    nonisolated private static func makeRequest(tabID: String, title: String, subtitle: String, body: String) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        content.subtitle = subtitle
        content.body = body
        content.userInfo = ["tab": tabID]
        content.sound = .default
        return UNNotificationRequest(identifier: tabID, content: content, trigger: nil)
    }

    private final class Delegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
        func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
            let tabID = (response.notification.request.content.userInfo["tab"] as? String).flatMap(UUID.init(uuidString:))
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    NSApp.activate()
                    if let tabID, let tab = WorkspaceStore.shared.tab(id: tabID) { WorkspaceStore.shared.select(tab) }
                }
            }
            completionHandler()
        }

        func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
            completionHandler([.banner, .sound])
        }
    }
}
