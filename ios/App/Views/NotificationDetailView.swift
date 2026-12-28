import OwlCore
import OwlHistory
import OwlMarkdown
import SwiftUI
import UIKit

/// Finds the entry in local history, for a list row or a push tap. The toolbar's arrows move to
/// the newer or older entry in the inbox's order in place, like Mail, so the list is not lost.
struct NotificationDetailLoader: View {
	let model: AppModel
	@State private var id: String
	@State private var entry: HistoryEntry?
	@State private var loaded = false

	init(model: AppModel, id: String) {
		self.model = model
		_id = State(initialValue: id)
	}

	private struct LoadKey: Equatable {
		var id: String
		var count: Int
	}

	var body: some View {
		Group {
			if let entry {
				// A new identity per entry, so moving to another starts at the top.
				NotificationDetailView(entry: entry).id(entry.id)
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
		.toolbar {
			let index = model.inbox.firstIndex { $0.id == id }
			ToolbarItemGroup(placement: .topBarTrailing) {
				Button("Newer", systemImage: "chevron.up") {
					if let index { show(model.inbox[index - 1]) }
				}
				.disabled(index.map { $0 == 0 } ?? true)
				Button("Older", systemImage: "chevron.down") {
					if let index { show(model.inbox[index + 1]) }
				}
				.disabled(index.map { $0 == model.inbox.count - 1 } ?? true)
			}
		}
		.task(id: LoadKey(id: id, count: model.inbox.count)) {
			entry = await model.entry(id: id)
			loaded = true
		}
	}

	private func show(_ neighbor: HistoryEntry) {
		id = neighbor.id
		entry = neighbor
	}
}

struct NotificationDetailView: View {
	let entry: HistoryEntry
	@Environment(\.openURL) private var openURL

	var body: some View {
		List {
			Section {
				if let subtitle = entry.subtitle { Text(subtitle).font(.headline) }
				if let body = entry.body { MarkdownView(body).textSelection(.enabled) }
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

#Preview("Markdown body") {
	NavigationStack {
		NotificationDetailView(
			entry: HistoryEntry(
				id: "preview",
				title: "Claude finished",
				subtitle: "api · migration",
				body: """
					## Migration done

					Moved **3 services** to the new queue.

					| Service | Result |
					| :------ | :----: |
					| api | ✅ pass |
					| billing-worker | ⚠️ retried |

					- [x] Run migrations
					- [ ] Remove the old consumer
					""",
				url: "https://example.com/pr/42",
				origin: NotificationOrigin(machine: "build", project: "api", agent: "claude", session: "a1b2"),
				ssh: SSHContext(host: "build.example.ts.net", user: "taylor", port: 2222, tmuxSession: "agent"),
				sentAt: .now.addingTimeInterval(-90),
				receivedAt: .now.addingTimeInterval(-88),
				source: .serviceExtension
			)
		)
	}
}
