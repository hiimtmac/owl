import SwiftUI

struct RootView: View {
	@Environment(\.scenePhase) private var scenePhase
	@Bindable var model: AppModel

	/// The connection runs until the scene is backgrounded, and restarts after sign-out or a server
	/// change. Brief inactivity (a Face ID prompt during sign-in) must not restart it: that would
	/// tear down the node mid-login and dismiss the login sheet.
	private struct ConnectionKey: Equatable {
		var active: Bool
		var generation: Int
	}

	var body: some View {
		TabView {
			Tab("Inbox", systemImage: "tray") {
				NavigationStack {
					InboxView(model: model)
				}
			}
			Tab("Account", systemImage: "person.crop.circle") {
				NavigationStack {
					AccountView(model: model)
				}
			}
		}
		.task(id: ConnectionKey(active: scenePhase != .background, generation: model.generation)) {
			guard scenePhase != .background else { return }
			await model.runConnection()
		}
		// History needs no connection: import and reload whenever the app becomes active.
		.task(id: scenePhase == .active) {
			guard scenePhase == .active else { return }
			await model.activate()
		}
		.sheet(item: $model.openedNotification) { opened in
			NavigationStack {
				NotificationDetailLoader(model: model, id: opened.id)
			}
		}
		.sheet(item: $model.login) { link in
			SafariView(url: link.url)
				.ignoresSafeArea()
		}
	}
}

/// Shows login, approval and connection problems wherever the app needs the tailnet.
struct ConnectionBanner: View {
	let model: AppModel

	var body: some View {
		switch model.connection {
		case .connected:
			EmptyView()
		case .starting:
			Label("Connecting to Owl…", systemImage: "network")
		case .offline:
			Label("Not connected to Owl. History is still available.", systemImage: "wifi.slash")
		case .noServer:
			Label("Set the Owl server in Account.", systemImage: "exclamationmark.triangle")
		case .awaitingApproval:
			Label("Signed in. A tailnet administrator must approve this device.", systemImage: "hourglass")
		case .failed(let message):
			Label(message, systemImage: "exclamationmark.triangle")
		case .loginRequired(let url):
			SignInPrompt(model: model, url: url)
		}
	}
}

/// Asks the user to sign in to the tailnet. The one connection state that needs their action.
struct SignInPrompt: View {
	let model: AppModel
	let url: URL

	var body: some View {
		VStack(alignment: .leading, spacing: 8) {
			Text("Sign in to the Owl tailnet as yourself. This is separate from the Tailscale app.")
			Button("Sign In") { model.login = LoginLink(url: url) }
				.buttonStyle(.borderedProminent)
		}
	}
}

/// A toolbar dot for the connection, so its changes do not move the list. Tap it for details.
struct ConnectionStatusButton: View {
	let model: AppModel
	@State private var showingDetails = false

	var body: some View {
		let connection = model.connection
		Button {
			showingDetails = true
		} label: {
			Image(systemName: connection.symbol)
				.foregroundStyle(connection.color)
				.symbolEffect(.rotate, isActive: connection == .starting)
				.contentTransition(.symbolEffect(.replace))
				.animation(.default, value: connection)
		}
		.accessibilityLabel(connection.summary)
		.popover(isPresented: $showingDetails) {
			Text(connection.summary)
				.font(.callout)
				.padding()
				.presentationCompactAdaptation(.popover)
		}
	}
}

extension AppModel.ConnectionState {
	var symbol: String {
		switch self {
		case .connected: "circle.fill"
		case .starting: "circle.dotted"
		case .offline: "circle"
		case .noServer, .loginRequired, .awaitingApproval, .failed: "exclamationmark.circle.fill"
		}
	}

	var color: Color {
		switch self {
		case .connected: .green
		case .starting, .offline: .secondary
		case .noServer, .loginRequired, .awaitingApproval: .orange
		case .failed: .red
		}
	}

	var summary: String {
		switch self {
		case .connected: "Connected to Owl."
		case .starting: "Connecting to Owl…"
		case .offline: "Not connected to Owl. History is still available."
		case .noServer: "Set the Owl server in Account."
		case .loginRequired: "Sign in to the Owl tailnet."
		case .awaitingApproval: "Signed in. A tailnet administrator must approve this device."
		case .failed(let message): message
		}
	}
}
