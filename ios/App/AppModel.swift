#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import Observation
import OwlCore
import OwlHistory
import Tailscale
import UIKit
import UserNotifications

/// The app's state: connection and sign-in, notification permission, token synchronization
/// and the local inbox. Each is a separate state so the UI can say exactly what is missing.
///
/// History lives only on this device, in the App Group's SwiftData store. It belongs to the
/// current sign-in (server and account): signing out or changing servers deletes it, and a push
/// for any other sign-in is never saved.
@MainActor
@Observable
final class AppModel {
	enum ConnectionState: Equatable {
		case noServer
		case starting
		case loginRequired(URL)
		case awaitingApproval
		case connected
		case offline
		case failed(String)
	}

	enum PermissionState: Equatable {
		case unknown
		case notRequested
		case denied
		case allowed
	}

	enum TokenSync: Equatable {
		case waitingForToken
		case pending
		case synced(Date)
		case failed(String)
	}

	private(set) var connection = ConnectionState.starting {
		// The browser cannot tell the app the login finished; close it once control does,
		// including when it moves on to device approval.
		didSet { if case .loginRequired = connection {} else { login = nil } }
	}
	private(set) var account: Account?
	private(set) var permission = PermissionState.unknown
	private(set) var tokenSync = TokenSync.waitingForToken
	private(set) var inbox: [HistoryEntry] = []
	private(set) var inboxStatus: String?
	private(set) var accountStatus: String?
	private(set) var testStatus: String?
	/// The sign-in whose history is shown; `nil` until the account is known.
	private(set) var scope: HistoryScope?
	/// Bumped to restart the connection after sign-out or a server change.
	private(set) var generation = 0
	/// The notification a push tap asked to show.
	var openedNotification: OpenedNotification?
	/// The login page the user opened; shown by the root view so it outlives the banner.
	var login: LoginLink?
	/// Quiet: pushes are saved and listed without sound, banner or badge. Shared with the extension.
	var quiet = false {
		didSet { preferences?.quiet = quiet }
	}

	@ObservationIgnored private var activeConnection: UUID?
	@ObservationIgnored private var api: OwlAPIClient?
	@ObservationIgnored private var node: TailscaleNode?
	@ObservationIgnored private let settings = AppSettings()
	@ObservationIgnored private let keychain = KeychainStore()
	@ObservationIgnored private let history: HistoryStore?
	@ObservationIgnored private let scopes: HistoryScopeStore?
	@ObservationIgnored private let preferences: DeliveryPreferences?

	init() {
		let location = AppSettings.appGroup.map(HistoryLocation.init(appGroup:))
		scopes = location?.scopes
		scope = location?.scopes.current
		preferences = location?.preferences
		quiet = location?.preferences.quiet ?? false
		do {
			guard let url = location?.storeURL else { throw HistoryUnavailable() }
			history = try HistoryStore.open(url: url)
		} catch {
			history = nil
			inboxStatus = "Local history is unavailable: the App Group is not configured or could not be opened."
		}
	}

	var server: URL? { settings.server }
	var serverOverride: URL? { settings.serverOverride }
	var defaultServer: URL? { AppSettings.defaultServer }

	// MARK: Connection

	/// Runs while the scene is active. APNs delivery does not depend on it.
	func runConnection() async {
		guard let server = settings.server else {
			connection = .noServer
			return
		}
		let generation = generation
		let connectionID = UUID()
		api = nil
		node = nil
		activeConnection = connectionID
		defer {
			if activeConnection == connectionID {
				activeConnection = nil
				api = nil
				node = nil
				if connection == .connected { connection = .offline }
			}
		}
		do {
			try await OwlConnection(server: server, keychain: keychain).run { [weak self] event in
				guard let self, self.generation == generation, self.activeConnection == connectionID else { return }
				await self.handle(event)
			}
		} catch {
			guard self.generation == generation, activeConnection == connectionID, !Task.isCancelled else { return }
			connection = .failed("\(error)")
		}
	}

	private func handle(_ event: OwlConnection.Event) async {
		switch event {
		case .starting:
			connection = .starting
		case .loginRequired(let url):
			connection = .loginRequired(url)
		case .awaitingApproval:
			connection = .awaitingApproval
		case .connected(let api, let node):
			self.api = api
			self.node = node
			connection = .connected
			await refreshPermission()
			guard isCurrent(api) else { return }
			// The account comes first: it sets the history scope before pushes can arrive.
			await refreshAccount()
			guard isCurrent(api) else { return }
			await syncToken()
		case .stopped:
			api = nil
			node = nil
			if connection == .connected { connection = .offline }
		}
	}

	/// Network replies may resume after sign-out or a foreground connection was replaced.
	private func isCurrent(_ client: OwlAPIClient) -> Bool {
		!Task.isCancelled && api?.session === client.session && settings.server == client.server
	}

	func refreshAccount() async {
		guard let api else { return }
		do {
			let account = try await api.account()
			guard isCurrent(api), let host = api.server.host else { return }
			self.account = account
			accountStatus = nil
			await adopt(HistoryScope(server: host, account: account.id))
		} catch {
			guard isCurrent(api) else { return }
			accountStatus = "\(error)"
		}
	}

	// MARK: Notifications and token

	func refreshPermission() async {
		let current = await UNUserNotificationCenter.current().notificationSettings()
		switch current.authorizationStatus {
		case .notDetermined: permission = .notRequested
		case .denied: permission = .denied
		default:
			permission = .allowed
			UIApplication.shared.registerForRemoteNotifications()
		}
	}

	/// Asks for alert permission, then registers with APNs. Registration's result arrives
	/// through the app delegate.
	func requestPermission() async {
		do {
			let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [
				.alert, .sound, .badge,
			])
			permission = granted ? .allowed : .denied
			if granted { UIApplication.shared.registerForRemoteNotifications() }
		} catch {
			permission = .denied
		}
	}

	func received(deviceToken: String) {
		settings.deviceToken = deviceToken
		Task { await syncToken() }
	}

	func registrationFailed(_ error: any Error) {
		tokenSync = .failed("APNs registration failed: \(error.localizedDescription)")
	}

	/// The registration the server should hold: token, installation and server together.
	private var desiredRegistration: String? {
		guard let token = settings.deviceToken, let server = settings.server else { return nil }
		return "\(server.absoluteString)|\(settings.installationID)|\(token)|\(AppSettings.apnsEnvironment.rawValue)"
	}

	/// Sends the latest token when it changed or was never acknowledged. Called on connect and
	/// whenever APNs issues a token; registration needs a foreground tailnet connection.
	func syncToken() async {
		guard let token = settings.deviceToken, let desired = desiredRegistration else {
			tokenSync = .waitingForToken
			return
		}
		guard settings.syncedRegistration != desired else {
			if case .synced = tokenSync {} else { tokenSync = .synced(.now) }
			return
		}
		guard let api else {
			tokenSync = .pending
			return
		}
		tokenSync = .pending
		do {
			_ = try await api.register(
				installation: settings.installationID,
				InstallationRegistration(
					token: token,
					provider: .apns,
					environment: AppSettings.apnsEnvironment,
					name: UIDevice.current.name
				)
			)
			guard isCurrent(api), desiredRegistration == desired else { return }
			settings.syncedRegistration = desired
			tokenSync = .synced(.now)
			await refreshAccount()
		} catch {
			guard isCurrent(api), desiredRegistration == desired else { return }
			tokenSync = .failed("\(error)")
		}
	}

	/// Sends a notification to yourself through the whole path: tailnet, server, APNs, phone,
	/// and the extension that saves it to history.
	func sendTestNotification() async {
		guard let api, let account, let host = api.server.host else { return }
		testStatus = "Sending…"
		let id = UUID().uuidString.lowercased()
		do {
			let accepted = try await api.notify(
				NotificationRequest(
					requestID: id,
					payload: .alert(
						title: "Owl test",
						body: "If you can read this, notifications reach this phone.",
						owl: OwlMetadata(
							id: id,
							sentAt: .now,
							account: account.id,
							server: host,
							origin: NotificationOrigin(machine: UIDevice.current.name, agent: "owl-ios")
						)
					)
				)
			)
			guard isCurrent(api) else { return }
			testStatus =
				accepted.installationCount == 0
				? "Accepted, but the server has no installation for you yet."
				: "Accepted for \(accepted.installationCount) installation(s). It should arrive shortly."
		} catch {
			guard isCurrent(api) else { return }
			testStatus = "\(error)"
		}
	}

	// MARK: Local history

	/// Makes `scope` current. A different sign-in than the saved one starts with empty history.
	private func adopt(_ scope: HistoryScope) async {
		guard self.scope != scope || scopes?.current != scope else { return }
		scopes?.current = scope
		self.scope = scope
		await perform { try await $0.deleteAll(except: scope) }
		await reloadInbox()
	}

	/// Forgets the sign-in and deletes all history. Pushes arriving later are not saved.
	private func clearScope() async {
		scopes?.current = nil
		scope = nil
		inbox = []
		await perform { try await $0.deleteAll(except: nil) }
	}

	func reloadInbox() async {
		guard let history else { return }
		guard let scope else {
			inbox = []
			return
		}
		do {
			let entries = try await history.entries(scope: scope)
			guard self.scope == scope else { return }
			inbox = entries
		} catch {
			inboxStatus = "Could not read history: \(error.localizedDescription)"
		}
	}

	/// Saves a notification the app saw: in the foreground, on a tap or in Notification Center.
	/// The extension usually saved it already; a duplicate is ignored.
	func record(_ incoming: IncomingNotification, source: HistoryEntry.Source) async {
		await perform { [scope] in _ = try await $0.save(incoming, scope: scope, source: source) }
		await reloadInbox()
	}

	/// Runs when the app becomes active: imports what Notification Center still holds (the
	/// extension may not have run), applies retention, removes any late save for a previous
	/// sign-in and reloads. Needs no connection.
	///
	/// Notifications now in history are removed from Notification Center, so opening the app
	/// clears them. One that could not be saved stays, so it is not lost.
	func activate() async {
		let scope = scope
		await perform { history in
			try await DeliveredNotifications.markAllRead(saving: history, scope: scope, source: .notificationCenter)
			try await history.deleteAll(except: scope)
			if let scope { try await history.prune(scope: scope) }
		}
		await reloadInbox()
	}

	/// Marks notifications read without opening the app, from a notification's action or the
	/// Mark All as Read shortcut: saves them to history and removes them from Notification
	/// Center. `nil` marks all. Returns `false` if some could not be saved.
	@discardableResult
	func markRead(_ incoming: IncomingNotification? = nil, source: HistoryEntry.Source) async -> Bool {
		guard let history else { return false }
		var marked = true
		do {
			if let incoming {
				try await DeliveredNotifications.markRead(incoming, saving: history, scope: scope, source: source)
			} else {
				try await DeliveredNotifications.markAllRead(saving: history, scope: scope, source: source)
			}
		} catch {
			inboxStatus = "History could not be updated: \(error.localizedDescription)"
			marked = false
		}
		await reloadInbox()
		return marked
	}

	func entry(id: String) async -> HistoryEntry? {
		if let entry = inbox.first(where: { $0.id == id }) { return entry }
		guard let history, let scope else { return nil }
		return try? await history.entry(id: id, scope: scope)
	}

	/// Deletes an entry, and its notification from Notification Center so activation does not
	/// import it again.
	func delete(_ entry: HistoryEntry) async {
		guard let scope else { return }
		let center = UNUserNotificationCenter.current()
		let delivered = await center.deliveredNotifications().filter {
			IncomingNotification(content: $0.request.content)?.owl.id == entry.id
		}
		let removed = delivered.map(\.request.identifier)
		center.removeDeliveredNotifications(withIdentifiers: removed)
		await NotificationBadge.update(removing: Set(removed))
		await perform { try await $0.delete(id: entry.id, scope: scope) }
		await reloadInbox()
	}

	/// Deletes this device's history and Owl's notifications in Notification Center, which
	/// activation would otherwise import again. Other sign-ins' history was already removed.
	func clearHistory() async {
		let center = UNUserNotificationCenter.current()
		center.removeAllDeliveredNotifications()
		await NotificationBadge.set(0)
		await perform { try await $0.deleteAll(except: nil) }
		await reloadInbox()
	}

	private func perform(_ operation: (HistoryStore) async throws -> Void) async {
		guard let history else { return }
		do { try await operation(history) } catch {
			inboxStatus = "History could not be updated: \(error.localizedDescription)"
		}
	}

	func open(notification id: String) {
		openedNotification = OpenedNotification(id: id)
	}

	// MARK: Settings and sign-out

	/// Uses `text` as the server, or the build's default when empty. Reconnects and
	/// re-registers the token with the new server. History belongs to the previous server's
	/// sign-in, so it is deleted.
	func setServer(_ text: String) async -> Bool {
		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmed.isEmpty {
			settings.serverOverride = nil
		} else {
			guard let url = AppSettings.server(from: trimmed) else { return false }
			settings.serverOverride = url
		}
		if let api {
			// Stop the previous server pushing to this phone; best effort while connected.
			do { try await api.unregister(installation: settings.installationID) } catch {
				NSLog("Owl installation cleanup failed: %@", String(describing: error))
			}
		}
		api = nil
		node = nil
		account = nil
		settings.syncedRegistration = nil
		await clearScope()
		self.generation += 1
		return true
	}

	/// Unregisters only this installation, logs the node out of the tailnet and discards its
	/// identity, so the next sign-in, possibly as someone else, starts clean.
	func signOut() async {
		let generation = generation
		if let api {
			do { try await api.unregister(installation: settings.installationID) } catch {
				// Remote cleanup cannot prevent a local sign-out while the server is offline.
				NSLog("Owl installation cleanup failed: %@", String(describing: error))
			}
		}
		guard self.generation == generation else { return }
		if let node {
			do { try await node.logout() } catch {
				// Local identity removal must still proceed when control is unreachable.
				NSLog("Owl node logout failed: %@", String(describing: error))
			}
		}
		guard self.generation == generation else { return }
		do { try keychain.delete() } catch {
			connection = .failed("Could not remove the saved identity: \(error)")
			return
		}
		api = nil
		node = nil
		settings.rotateInstallationID()
		settings.syncedRegistration = nil
		await clearScope()
		account = nil
		testStatus = nil
		tokenSync = settings.deviceToken == nil ? .waitingForToken : .pending
		self.generation += 1
	}
}

private struct HistoryUnavailable: Error {}

struct OpenedNotification: Identifiable, Equatable {
	let id: String
}

struct LoginLink: Identifiable, Equatable {
	let url: URL
	var id: String { url.absoluteString }
}
