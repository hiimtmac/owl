import Foundation
import OwlCore
import OwlHistory
import SwiftUI
import UIKit
import UserNotifications
import UserNotificationsUI

/// Shows an Owl notification's full text and origin when it is expanded, and handles the actions
/// that need no app: Mark as Read saves it to history and removes it, and Copy SSH Command
/// copies in place. Open Link, and anything it cannot handle, goes to the app.
final class NotificationViewController: UIViewController, UNNotificationContentExtension {
	private let host = UIHostingController(rootView: NotificationContentView())
	/// The width the preferred height was measured at.
	private var measuredWidth: CGFloat = 0

	override func viewDidLoad() {
		super.viewDidLoad()
		addChild(host)
		host.view.backgroundColor = .clear
		host.view.translatesAutoresizingMaskIntoConstraints = false
		view.addSubview(host.view)
		NSLayoutConstraint.activate([
			host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
			host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
			host.view.topAnchor.constraint(equalTo: view.topAnchor),
			host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
		])
		host.didMove(toParent: self)
	}

	override func viewDidLayoutSubviews() {
		super.viewDidLayoutSubviews()
		if view.bounds.width != measuredWidth { resize() }
	}

	/// Called again if another notification in the same thread arrives while this one is shown.
	func didReceive(_ notification: UNNotification) {
		host.rootView = NotificationContentView(content: notification.request.content)
		resize()
	}

	func didReceive(_ response: UNNotificationResponse) async -> UNNotificationContentExtensionResponseOption {
		guard let incoming = IncomingNotification(content: response.notification.request.content) else {
			return .dismissAndForwardAction
		}
		switch response.actionIdentifier {
		case NotificationActions.markRead:
			guard let location = Self.location, let store = Self.store else { return .dismissAndForwardAction }
			do {
				try await DeliveredNotifications.markRead(
					incoming,
					saving: store,
					scope: location.scopes.current,
					source: .action
				)
			} catch {
				NSLog("Owl could not save a notification to history: %@", String(describing: error))
			}
			return .dismiss
		case NotificationActions.copySSH:
			guard let ssh = incoming.owl.ssh else { return .doNotDismiss }
			UIPasteboard.general.string = ssh.command
			host.rootView.copied = true
			resize()
			return .doNotDismiss
		default:
			return .dismissAndForwardAction
		}
	}

	/// Only the height counts; the system sets the width. Before the first layout the width can
	/// be zero, and a height measured at zero width is meaningless: wait for layout instead.
	private func resize() {
		guard view.bounds.width > 0 else { return }
		measuredWidth = view.bounds.width
		let fitting = host.sizeThatFits(in: CGSize(width: measuredWidth, height: .greatestFiniteMagnitude))
		preferredContentSize = CGSize(width: measuredWidth, height: fitting.height)
	}

	private static let location = (Bundle.main.object(forInfoDictionaryKey: "OwlAppGroup") as? String)
		.map(HistoryLocation.init(appGroup:))

	/// Opened once per extension process, like the service extension's.
	private static let store: HistoryStore? = location?.storeURL.flatMap { try? HistoryStore.open(url: $0) }
}

/// The Info.plist hides the system's own title and body, so this view always shows them. They
/// come from the content itself, not Owl's metadata: a push in an Owl category whose metadata
/// does not parse (a sender's own `--category`, or a newer version) must not show an empty view.
struct NotificationContentView: View {
	var title: String?
	var subtitle: String?
	var message: String?
	var origin: NotificationOrigin?
	var copied = false

	init() {}

	init(content: UNNotificationContent) {
		title = content.title.isEmpty ? nil : content.title
		subtitle = content.subtitle.isEmpty ? nil : content.subtitle
		message = content.body.isEmpty ? nil : content.body
		if let incoming = IncomingNotification(content: content) {
			origin = incoming.owl.origin
		} else {
			NSLog("Owl's content extension got a notification without valid Owl metadata")
		}
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			if title != nil || subtitle != nil || message != nil {
				VStack(alignment: .leading, spacing: 4) {
					if let title { Text(title).font(.headline) }
					if let subtitle { Text(subtitle).font(.subheadline) }
					if let message { Text(message) }
				}
			}
			if let origin, !origin.isEmpty {
				Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
					row("Machine", origin.machine)
					row("Project", origin.project)
					row("Agent", origin.agent)
					row("Session", origin.session)
				}
				.font(.footnote)
			}
			if copied {
				Label("SSH command copied", systemImage: "checkmark")
					.font(.footnote)
					.foregroundStyle(.secondary)
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.padding()
	}

	@ViewBuilder
	private func row(_ label: String, _ value: String?) -> some View {
		if let value {
			GridRow {
				Text(label).foregroundStyle(.secondary)
				Text(value)
			}
		}
	}
}

#Preview("Without Owl metadata") {
	let content = UNMutableNotificationContent()
	content.title = "Build finished"
	content.body = "Sent with a custom --category and no owl dictionary."
	return NotificationContentView(content: content)
}
