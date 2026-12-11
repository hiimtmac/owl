import Dispatch
import Foundation
import OwlHistory
import Synchronization
import UserNotifications

/// Saves each Owl push to the device's local history before it is shown, sets the badge and
/// the category that gives it actions, and applies Quiet. It needs no tailnet connection and always completes, even if saving fails.
///
/// The system calls `didReceive` on a background queue and allows about 30 seconds. The save
/// and badge count run as a task while this call waits at most ``saveBudget``; the content is
/// then changed and handed over here, on the system's thread, so neither crosses threads.
final class NotificationService: UNNotificationServiceExtension {
	/// Saving takes milliseconds; the bound only matters if the store cannot be reached.
	static let saveBudget = DispatchTimeInterval.seconds(5)

	override func didReceive(
		_ request: UNNotificationRequest,
		withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
	) {
		guard let incoming = IncomingNotification(content: request.content),
			let content = request.content.mutableCopy() as? UNMutableNotificationContent
		else {
			contentHandler(request.content)
			return
		}
		let quiet = Self.location?.preferences.quiet == true
		// An explicit badge from the sender wins.
		let countsBadge = request.content.badge == nil
		let badge = BadgeResult()
		let done = DispatchSemaphore(value: 0)
		Task {
			await Self.save(incoming)
			if countsBadge {
				let delivered = await UNUserNotificationCenter.current().deliveredNotifications()
				badge.set(NotificationBadge.count(delivered.map(\.request.content)) + (quiet ? 0 : 1))
			}
			done.signal()
		}
		if done.wait(timeout: .now() + Self.saveBudget) == .timedOut {
			NSLog("Owl did not save a notification to history in time")
		}
		if quiet { NotificationBadge.quiet(content) }
		if let count = badge.value { content.badge = NSNumber(value: count) }
		// As with the badge, a sender's own category wins, though it then gets no Owl actions.
		if content.categoryIdentifier.isEmpty {
			content.categoryIdentifier = NotificationActions.category(for: incoming)
		}
		contentHandler(content)
	}

	private static let location = (Bundle.main.object(forInfoDictionaryKey: "OwlAppGroup") as? String)
		.map(HistoryLocation.init(appGroup:))

	/// Opened once per extension process; iOS may reuse the process for later pushes.
	private static let store: HistoryStore? = location?.storeURL.flatMap { try? HistoryStore.open(url: $0) }

	private static func save(_ incoming: IncomingNotification) async {
		guard let location, let store else { return }
		do {
			_ = try await store.save(incoming, scope: location.scopes.current, source: .serviceExtension)
		} catch {
			// History is best effort; the notification is shown regardless.
			NSLog("Owl could not save a notification to history: %@", String(describing: error))
		}
	}
}

/// The badge the task counted; read after it signals, or never if it ran out of time.
private final class BadgeResult: Sendable {
	private let count = Mutex<Int?>(nil)

	var value: Int? { count.withLock { $0 } }

	func set(_ value: Int) { count.withLock { $0 = value } }
}
