import OwlCore
import OwlHistory
import OwlMarkdown
import SwiftUI

/// This device's history, read from local storage. It needs no connection to Owl.
struct InboxView: View {
	let model: AppModel
	@State private var confirmingClear = false

	var body: some View {
		List {
			// Other connection states are in the toolbar dot; only sign-in needs room in the list.
			if case .loginRequired(let url) = model.connection {
				SignInPrompt(model: model, url: url)
			}
			if let status = model.inboxStatus {
				Label(status, systemImage: "exclamationmark.circle").foregroundStyle(.secondary)
			}
			if model.inbox.isEmpty {
				ContentUnavailableView(
					"No notifications",
					systemImage: "bell.slash",
					description: Text(
						model.scope == nil
							? "Sign in to start saving notifications on this phone."
							: "Run `owl notify` on a machine, or send a test from Account."
					)
				)
			}
			Section {
				ForEach(model.inbox) { entry in
					NavigationLink(value: entry.id) {
						NotificationRow(entry: entry)
					}
				}
				.onDelete { offsets in
					let entries = offsets.map { model.inbox[$0] }
					Task { for entry in entries { await model.delete(entry) } }
				}
			} footer: {
				if !model.inbox.isEmpty {
					Text(
						"Saved only on this phone, for up to \(RetentionPolicy().maximumCount) notifications or \(Int(RetentionPolicy().maximumAge / 86_400)) days. Notifications this phone did not receive are missing."
					)
				}
			}
		}
		.navigationTitle("Owl")
		.navigationDestination(for: String.self) { id in
			NotificationDetailLoader(model: model, id: id)
		}
		.toolbar {
			ToolbarItem(placement: .topBarLeading) {
				ConnectionStatusButton(model: model)
			}
			if !model.inbox.isEmpty {
				ToolbarItem(placement: .topBarTrailing) {
					Button("Clear", role: .destructive) { confirmingClear = true }
				}
			}
		}
		.confirmationDialog("Delete this phone's notification history?", isPresented: $confirmingClear) {
			Button("Clear History", role: .destructive) { Task { await model.clearHistory() } }
		}
		.refreshable { await model.activate() }
	}
}

struct NotificationRow: View {
	let entry: HistoryEntry

	var body: some View {
		VStack(alignment: .leading, spacing: 4) {
			HStack {
				Text(entry.title ?? "Notification").font(.headline)
				Spacer()
				Text(entry.receivedAt, format: .dateTime.month(.abbreviated).day().hour().minute())
					.font(.caption)
					.foregroundStyle(.secondary)
			}
			if let subtitle = entry.subtitle { Text(subtitle).font(.subheadline) }
			if let body = entry.body { Text(MarkdownDocument(parsing: body).plainText).lineLimit(2) }
			Text(
				[entry.origin?.agent, entry.origin?.project, entry.origin?.machine]
					.compactMap(\.self).joined(separator: " · ")
			)
			.font(.caption)
			.foregroundStyle(.secondary)
		}
	}
}
