import SwiftUI
import UserNotifications

enum PushPermission { case granted, askable, blocked }

/// Notifications travel through the push service the server already uses, so the phone trades
/// its Apple token for one of that service's before handing it over.
@MainActor
final class PushRegistration: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// The delegate the system makes. Set in `init`, so it may not make itself here.
    static private(set) var shared: PushRegistration!
    private var waiting: [CheckedContinuation<Data?, Never>] = []
    /// Set by the app, so a tapped notification can open where it points.
    var opened: ((URL) -> Void)?

    override init() {
        super.init()
        PushRegistration.shared = self
    }

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    static func permission() async -> PushPermission {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: .granted
        case .notDetermined: .askable
        default: .blocked
        }
    }

    static func ask() async -> Bool { (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])) ?? false }

    @discardableResult
    func sync(_ store: LocalStore) async -> Bool {
        guard await Self.permission() == .granted, let apple = await appleToken() else { return false }
        let deviceId = store.deviceId()
        #if DEBUG
        let development = true
        #else
        let development = false
        #endif
        let body: JSONObject = ["type": "apns", "deviceId": deviceId, "development": development, "appId": "de.jannekeipert.musiccollector",
                                "deviceToken": apple.map { String(format: "%02x", $0) }.joined(), "projectId": "0aa09257-7b1a-416d-a2ac-e0f7882fa4e7"]
        var request = URLRequest(url: URL(string: "https://exp.host/--/api/v2/push/getExpoPushToken")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = JSON.data(body)
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let token = (JSON.parse(data) as? JSONObject)?.obj("data")?.str("expoPushToken") else { return false }
        return (try? await NotificationsAPI.register(deviceId: deviceId, pushToken: token, label: UIDevice.current.model)) != nil
    }

    private func appleToken() async -> Data? {
        await withCheckedContinuation { continuation in
            waiting.append(continuation)
            if waiting.count == 1 { UIApplication.shared.registerForRemoteNotifications() }
        }
    }
    private func settle(_ token: Data?) {
        let due = waiting
        waiting = []
        for continuation in due { continuation.resume(returning: token) }
    }
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) { settle(token) }
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) { settle(nil) }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        // The push service wraps what the server attached in `body`.
        guard let sent = response.notification.request.content.userInfo["body"] as? [String: Any], let handle = sent["handle"] as? String,
              let url = URL(string: "musiccollector://profiles/\(handle.urlEncoded)") else { return }
        await MainActor.run { PushRegistration.shared.opened?(url) }
    }
}
