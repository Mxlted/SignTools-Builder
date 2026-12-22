import UserNotifications

/// Tells the user about failures while the window is out of sight.
@MainActor
final class FailureAlerts: NSObject, UNUserNotificationCenterDelegate {
    enum Topic: String { case jobs, builder }

    var open: () -> Void = {}
    // Notifications need an app bundle. The window tests run as a bare executable.
    private let center: UNUserNotificationCenter? =
        Bundle.main.bundleURL.pathExtension == "app" ? .current() : nil

    override init() {
        super.init()
        center?.delegate = self
    }

    func requestPermission() {
        center?.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    // One notification per topic, so a run of failed jobs updates it instead of filling the list.
    func post(_ topic: Topic, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        center?.add(UNNotificationRequest(identifier: topic.rawValue, content: content, trigger: nil))
    }

    func clear() {
        center?.removeAllDeliveredNotifications()
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        Task { @MainActor in self.open() }
        completionHandler()
    }
}
