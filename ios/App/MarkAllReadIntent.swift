import AppIntents
import OwlHistory

/// Clears Owl's notifications and badge from Siri, Spotlight, Shortcuts or the Action button
/// without opening the app. Each is saved to history first, as when the app opens.
struct MarkAllReadIntent: AppIntent {
	static let title: LocalizedStringResource = "Mark All as Read"
	static let supportedModes: IntentModes = .background
	static var description: IntentDescription {
		IntentDescription("Clears Owl's notifications and badge. They stay in Owl's inbox.")
	}

	@Dependency private var model: AppModel

	@MainActor
	func perform() async throws -> some IntentResult {
		guard await model.markRead(source: .notificationCenter) else { throw MarkReadFailed() }
		return .result()
	}
}

private struct MarkReadFailed: Error, CustomLocalizedStringResourceConvertible {
	var localizedStringResource: LocalizedStringResource {
		"Some notifications could not be saved to Owl's history, so they were left in Notification Center."
	}
}

struct OwlShortcuts: AppShortcutsProvider {
	static var appShortcuts: [AppShortcut] {
		AppShortcut(
			intent: MarkAllReadIntent(),
			phrases: [
				"Mark all \(.applicationName) notifications as read",
				"Clear \(.applicationName) notifications",
			],
			shortTitle: "Mark All as Read",
			systemImageName: "checkmark.circle"
		)
	}
}
