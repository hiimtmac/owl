import AppIntents
import OwlCore
import OwlHistory
import SwiftUI
import UIKit
import UserNotifications

@main
struct OwlApp: App {
	@UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

	var body: some Scene {
		WindowGroup {
			RootView(model: delegate.model)
		}
	}
}

/// Receives the APNs token and notification interactions, which SwiftUI does not surface.
///
/// The notification delegate conformance is main-actor-isolated, so its async methods run and
/// finish on the main thread, where UIKit requires their completion handlers to be called.
final class AppDelegate: NSObject, UIApplicationDelegate, @MainActor UNUserNotificationCenterDelegate {
	let model = AppModel()

	override init() {
		super.init()
		// The Mark All as Read intent can run as soon as the app launches in the background.
		unsafe AppDependencyManager.shared.add(dependency: self.model)
	}

	func application(
		_ application: UIApplication,
		didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
	) -> Bool {
		let center = UNUserNotificationCenter.current()
		center.delegate = self
		center.setNotificationCategories(NotificationActions.categories)
		return true
	}

	func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
		model.received(deviceToken: deviceToken.map { unsafe String(format: "%02x", $0) }.joined())
	}

	func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
		model.registrationFailed(error)
	}

	/// Shows Owl notifications while the app is open, only in the list when Quiet, and saves
	/// them to history. The extension has already run by now, so this also picks up its save.
	func userNotificationCenter(
		_ center: UNUserNotificationCenter,
		willPresent notification: UNNotification
	) async -> UNNotificationPresentationOptions {
		if let incoming = IncomingNotification(content: notification.request.content) {
			await model.record(incoming, source: .app)
		}
		return model.quiet ? [.list] : [.banner, .list, .sound]
	}

	/// A tap saves the notification, in case the extension did not, and opens its detail.
	///
	/// Actions arrive here when the content extension forwards them (Open Link) or did not load.
	/// Mark as Read runs with the app in the background; the others bring it forward.
	func userNotificationCenter(
		_ center: UNUserNotificationCenter,
		didReceive response: UNNotificationResponse
	) async {
		guard let incoming = IncomingNotification(content: response.notification.request.content) else { return }
		switch response.actionIdentifier {
		case NotificationActions.markRead:
			await model.markRead(incoming, source: .action)
		case NotificationActions.openLink:
			await model.record(incoming, source: .action)
			if let link = incoming.link { _ = await UIApplication.shared.open(link) }
		case NotificationActions.copySSH:
			await model.record(incoming, source: .action)
			UIPasteboard.general.string = incoming.owl.ssh?.command
			model.open(notification: incoming.owl.id)
		default:
			await model.record(incoming, source: .tap)
			model.open(notification: incoming.owl.id)
		}
	}
}
