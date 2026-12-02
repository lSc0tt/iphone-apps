import FirebaseFirestore
import FirebaseMessaging
import UIKit
import UserNotifications

// Push notifications for messages, likes, comments, follows, reviews, bookings and payments.
// The Cloud Functions in firebase/functions/ send them to every phone listed under
// users/{uid}/devices/{fcmToken}; this file keeps that list up to date for this phone.
//
// Pushes only arrive once the APNs key is uploaded in the Firebase console
// (Project settings → Cloud Messaging → Apple app configuration). See the README.

/// Hooks Firebase Messaging up to Apple's push service and shows pushes while the app is open.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate, MessagingDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        Backend.configure()
        UNUserNotificationCenter.current().delegate = self
        if Backend.isConfigured { Messaging.messaging().delegate = self }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        guard Backend.isConfigured else { return }
        Messaging.messaging().apnsToken = deviceToken
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        print("Push registration failed: \(error.localizedDescription)")
    }

    func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        Task { @MainActor in Push.tokenChanged(fcmToken) }
    }

    /// Shows the banner even when Artist Sphere is open (iOS hides it by default).
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}

/// Which account this phone's push token is saved under.
@MainActor
enum Push {
    private static var uid: String?
    private static var token: String?
    /// "uid/token" last written, so the same token isn't written again on every launch.
    private static var saved: String?

    /// After sign-in: asks once for permission, then registers this phone for the account.
    static func start(uid: String) {
        guard Backend.isConfigured else { return }
        self.uid = uid
        Task {
            let center = UNUserNotificationCenter.current()
            // Asks the first time only; after that this returns the user's answer straight away.
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            UIApplication.shared.registerForRemoteNotifications()
            await sync()
        }
    }

    static func tokenChanged(_ new: String?) {
        token = new
        Task { await sync() }
    }

    private static func sync() async {
        guard let uid, let token, saved != "\(uid)/\(token)" else { return }
        do {
            try await device(uid, token).setData(["platform": "ios", "updatedAt": FieldValue.serverTimestamp()])
            saved = "\(uid)/\(token)"
        } catch {
            print("Couldn't save the push token: \(error.localizedDescription)")
        }
    }

    /// Before signing out (while still signed in, so the rules allow it): this phone stops getting
    /// the account's pushes.
    static func stop() async {
        if let uid, let token { try? await device(uid, token).delete() }
        uid = nil
        saved = nil
    }

    /// Deleting the account: every phone's entry goes, not just this one's.
    static func forgetAll(uid: String) async {
        let list = try? await Backend.db.collection("users/\(uid)/devices").getDocuments()
        for d in list?.documents ?? [] { try? await d.reference.delete() }
        self.uid = nil
        saved = nil
    }

    private static func device(_ uid: String, _ token: String) -> DocumentReference {
        Backend.db.collection("users").document(uid).collection("devices").document(token)
    }
}
