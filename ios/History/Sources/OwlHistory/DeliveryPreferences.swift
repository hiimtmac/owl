import Foundation

/// How this device presents Owl pushes, in the App Group's shared defaults. The app writes it;
/// the extension reads it for every push.
public struct DeliveryPreferences: Sendable {
	private let suiteName: String
	private static let quietKey = "quiet"

	public init(suiteName: String) {
		self.suiteName = suiteName
	}

	private var defaults: UserDefaults { UserDefaults(suiteName: suiteName) ?? .standard }

	/// Quiet pushes are still saved to history, but shown without sound or lighting the screen,
	/// and do not count toward the badge. Unlike `owl mute`, nothing stops sending.
	public var quiet: Bool {
		get { defaults.bool(forKey: Self.quietKey) }
		nonmutating set { defaults.set(newValue, forKey: Self.quietKey) }
	}
}

extension HistoryLocation {
	public var preferences: DeliveryPreferences { DeliveryPreferences(suiteName: appGroup) }
}

#if canImport(UserNotifications)
	public import UserNotifications

	/// The badge is the number of Owl notifications still in Notification Center that were not
	/// delivered quietly. Only the service extension sets it on arrival, and only when the sender
	/// did not; whatever removes notifications recomputes it.
	public enum NotificationBadge {
		/// Marks a notification the extension made quiet, so later counts skip it.
		public static let quietKey = "owl-quiet"

		/// Makes `content` quiet: no sound, passive interruption, and marked for ``count(_:)``.
		public static func quiet(_ content: UNMutableNotificationContent) {
			content.sound = nil
			content.interruptionLevel = .passive
			content.userInfo[quietKey] = true
		}

		/// The Owl notifications among `delivered` that count toward the badge.
		public static func count(_ delivered: [UNNotificationContent]) -> Int {
			delivered.count { content in
				IncomingNotification(content: content) != nil && content.userInfo[quietKey] as? Bool != true
			}
		}

		/// Sets the badge to the Owl notifications left in Notification Center. `removed` were just
		/// removed, which the center may still list for a moment.
		public static func update(removing removed: Set<String>) async {
			let remaining = await UNUserNotificationCenter.current().deliveredNotifications()
				.filter { !removed.contains($0.request.identifier) }
			await set(count(remaining.map(\.request.content)))
		}

		public static func set(_ count: Int) async {
			do { try await UNUserNotificationCenter.current().setBadgeCount(count) } catch {
				NSLog("Owl could not set the badge: %@", String(describing: error))
			}
		}
	}
#endif
