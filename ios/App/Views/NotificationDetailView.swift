import OwlCore
import OwlHistory
import SwiftUI
import UIKit

/// Finds the entry in local history, for a list row or a push tap.
struct NotificationDetailLoader: View {
	let model: AppModel
	let id: String
	@State private var entry: HistoryEntry?
	@State private var loaded = false

	var body: some View {
		Group {
			if let entry {
				NotificationDetailView(entry: entry)
			} else if loaded {
				ContentUnavailableView(
					"Not in this phone's history",
					systemImage: "bell.slash",
					description: Text("It may have been deleted, or it was sent to a different sign-in.")
				)
			} else {
				ProgressView()
			}
		}
		.task(id: model.inbox.count) {
			entry = await model.entry(id: id)
			loaded = true
		}
	}
}

struct NotificationDetailView: View {
	let entry: HistoryEntry
	@Environment(\.openURL) private var openURL

	var body: some View {
		List {
			Section {
				if let subtitle = entry.subtitle { Text(subtitle).font(.headline) }
				if let body = entry.body { Text(body).textSelection(.enabled) }
				if let link = entry.url.flatMap(URL.init(string:)) {
					Button {
						openURL(link)
					} label: {
						Label(link.host ?? link.absoluteString, systemImage: "arrow.up.right.square")
					}
				}
			}
			if let origin = entry.origin, !origin.isEmpty {
				Section("Origin") {
					LabeledRow("Machine", origin.machine)
					LabeledRow("Project", origin.project)
					LabeledRow("Agent", origin.agent)
					LabeledRow("Session", origin.session)
				}
			}
			if let ssh = entry.ssh {
				Section {
					LabeledRow("Host", ssh.host)
					LabeledRow("User", ssh.user)
					LabeledRow("Port", String(ssh.port))
					LabeledRow("tmux", ssh.tmuxSession)
					Button {
						UIPasteboard.general.string = ssh.command
					} label: {
						Label(ssh.command, systemImage: "doc.on.doc").font(.footnote.monospaced())
					}
				} header: {
					Text("SSH")
				} footer: {
					Text("Copy the command into your SSH client. Owl does not connect for you.")
				}
			}
			Section {
				LabeledRow("Sent", entry.sentAt.formatted(date: .abbreviated, time: .standard))
				LabeledRow("Saved", entry.receivedAt.formatted(date: .abbreviated, time: .standard))
				LabeledRow("Saved by", entry.source.summary)
			} header: {
				Text("On this phone")
			} footer: {
				Text("The sent time is the sender's clock. Owl's server keeps no copy of this notification.")
			}
		}
		.navigationTitle(entry.title ?? "Notification")
		.navigationBarTitleDisplayMode(.inline)
	}
}

private struct LabeledRow: View {
	let label: String
	let value: String?

	init(_ label: String, _ value: String?) {
		self.label = label
		self.value = value
	}

	var body: some View {
		if let value {
			LabeledContent(label, value: value).textSelection(.enabled)
		}
	}
}

extension HistoryEntry.Source {
	var summary: String {
		switch self {
		case .serviceExtension: "Arrival"
		case .app: "Owl, while open"
		case .tap: "Opening the notification"
		case .notificationCenter: "Notification Center"
		case .action: "A notification action"
		}
	}
}
