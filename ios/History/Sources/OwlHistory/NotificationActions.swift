public import Foundation
import OwlCore

extension IncomingNotification {
	/// The link the sender attached, if it parses as a URL.
	public var link: URL? { owl.url.flatMap(URL.init(string:)) }
}

#if canImport(UserNotifications)
	public import UserNotifications

	/// The actions on an Owl notification. The service extension gives each push the category
	/// whose actions fit what it carries, the app registers every category at launch, and the
	/// content extension's Info.plist lists them all.
	public enum NotificationActions {
		/// Removes the notification from Notification Center. It stays in history.
		public static let markRead = "owl.mark-read"
		public static let openLink = "owl.open-link"
		public static let copySSH = "owl.copy-ssh"

		/// `owl`, with `.link` and `.ssh` when the push carries them.
		public static func category(for incoming: IncomingNotification) -> String {
			category(link: incoming.link != nil, ssh: incoming.owl.ssh != nil)
		}

		private static func category(link: Bool, ssh: Bool) -> String {
			"owl" + (link ? ".link" : "") + (ssh ? ".ssh" : "")
		}

		public static var categories: Set<UNNotificationCategory> {
			let markRead = UNNotificationAction(
				identifier: markRead,
				title: "Mark as Read",
				icon: UNNotificationActionIcon(systemImageName: "checkmark")
			)
			let openLink = UNNotificationAction(
				identifier: openLink,
				title: "Open Link",
				options: .foreground,
				icon: UNNotificationActionIcon(systemImageName: "safari")
			)
			// The content extension copies in place; the app only handles it when the extension
			// did not load, so it needs the foreground to reach the pasteboard.
			let copySSH = UNNotificationAction(
				identifier: copySSH,
				title: "Copy SSH Command",
				options: .foreground,
				icon: UNNotificationActionIcon(systemImageName: "doc.on.doc")
			)
			return Set(
				[false, true].flatMap { link in
					[false, true].map { ssh in
						UNNotificationCategory(
							identifier: category(link: link, ssh: ssh),
							actions: [markRead] + (link ? [openLink] : []) + (ssh ? [copySSH] : []),
							intentIdentifiers: []
						)
					}
				}
			)
		}
	}

	/// Owl's notifications in Notification Center.
	public enum DeliveredNotifications {
		/// Marks every Owl notification read: saves each to history, removes the ones saved from
		/// Notification Center and recounts the badge. One that could not be saved stays, so it
		/// is not lost; the first such error is thrown after the rest are handled.
		public static func markAllRead(
			saving history: HistoryStore,
			scope: HistoryScope?,
			source: HistoryEntry.Source
		) async throws {
			let center = UNUserNotificationCenter.current()
			let delivered = await center.deliveredNotifications().compactMap { notification in
				IncomingNotification(content: notification.request.content).map {
					(notification.request.identifier, $0)
				}
			}
			var saved: [String] = []
			var failure: (any Error)?
			for (identifier, incoming) in delivered {
				do {
					switch try await history.save(incoming, scope: scope, source: source) {
					case .saved, .duplicate: saved.append(identifier)
					case .otherScope: break
					}
				} catch {
					failure = failure ?? error
				}
			}
			center.removeDeliveredNotifications(withIdentifiers: saved)
			await NotificationBadge.update(removing: Set(saved))
			if let failure { throw failure }
		}

		/// Marks one notification read from its action. The system removes it from Notification
		/// Center before the action runs, so it is saved from the response rather than looked up;
		/// any copy still listed is then removed and the badge recounted either way.
		public static func markRead(
			_ incoming: IncomingNotification,
			saving history: HistoryStore,
			scope: HistoryScope?,
			source: HistoryEntry.Source
		) async throws {
			let center = UNUserNotificationCenter.current()
			let removed: [String]
			do {
				switch try await history.save(incoming, scope: scope, source: source) {
				case .saved, .duplicate:
					removed = await center.deliveredNotifications()
						.filter { IncomingNotification(content: $0.request.content)?.owl.id == incoming.owl.id }
						.map(\.request.identifier)
				case .otherScope:
					removed = []
				}
			} catch {
				await NotificationBadge.update(removing: [])
				throw error
			}
			center.removeDeliveredNotifications(withIdentifiers: removed)
			await NotificationBadge.update(removing: Set(removed))
		}
	}
#endif
