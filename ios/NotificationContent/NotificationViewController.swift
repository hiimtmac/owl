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
		host.rootView = NotificationContentView(
			notification: IncomingNotification(content: notification.request.content)
		)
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

	/// Only the height counts; the system sets the width.
	private func resize() {
		measuredWidth = view.bounds.width
		let fitting = host.sizeThatFits(in: CGSize(width: measuredWidth, height: .greatestFiniteMagnitude))
		preferredContentSize = CGSize(width: measuredWidth, height: fitting.height)
	}

	private static let location = (Bundle.main.object(forInfoDictionaryKey: "OwlAppGroup") as? String)
		.map(HistoryLocation.init(appGroup:))

	/// Opened once per extension process, like the service extension's.
	private static let store: HistoryStore? = location?.storeURL.flatMap { try? HistoryStore.open(url: $0) }
}

struct NotificationContentView: View {
	var notification: IncomingNotification?
	var copied = false

	var body: some View {
		VStack(alignment: .leading, spacing: 12) {
			if let notification {
				VStack(alignment: .leading, spacing: 4) {
					if let title = notification.title { Text(title).font(.headline) }
					if let subtitle = notification.subtitle { Text(subtitle).font(.subheadline) }
					if let body = notification.body { Text(body) }
				}
				if let origin = notification.owl.origin, !origin.isEmpty {
					Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
						row("Machine", origin.machine)
						row("Project", origin.project)
						row("Agent", origin.agent)
						row("Session", origin.session)
					}
					.font(.footnote)
				}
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
