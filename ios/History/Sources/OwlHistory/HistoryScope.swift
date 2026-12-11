public import Foundation
import OwlCore

/// The sign-in a history entry belongs to: one Owl server and one account on it. History is
/// shown, saved and deleted per scope, so a push meant for a previous sign-in never appears in
/// the current inbox.
public struct HistoryScope: Sendable, Hashable, Codable {
	/// The server's host, such as `owl.example.ts.net`.
	public var server: String
	/// The account's ownership key, `<tailnet>/<userID>`.
	public var account: String

	public init(server: String, account: String) {
		self.server = server.lowercased()
		self.account = account
	}

	/// The stored form, unique per server and account.
	public var key: String { "\(server) \(account)" }

	/// Whether a push's metadata names this sign-in.
	public func contains(_ incoming: IncomingNotification) -> Bool {
		incoming.owl.server.lowercased() == server && incoming.owl.account == account
	}
}

/// The current scope in the App Group's shared defaults. The app writes it after it learns the
/// account and clears it on sign-out or a server change; the extension only reads it.
public struct HistoryScopeStore: Sendable {
	/// The App Group's defaults suite. `UserDefaults` itself is not `Sendable`, so each access
	/// opens the suite, which the system caches.
	private let suiteName: String
	private static let key = "historyScope"

	public init(suiteName: String) {
		self.suiteName = suiteName
	}

	private var defaults: UserDefaults { UserDefaults(suiteName: suiteName) ?? .standard }

	public var current: HistoryScope? {
		get {
			defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(HistoryScope.self, from: $0) }
		}
		nonmutating set {
			if let newValue, let data = try? JSONEncoder().encode(newValue) {
				defaults.set(data, forKey: Self.key)
			} else {
				defaults.removeObject(forKey: Self.key)
			}
		}
	}
}

/// Where the app and its extension find shared state.
public struct HistoryLocation: Sendable {
	public let appGroup: String

	public init(appGroup: String) {
		self.appGroup = appGroup
	}

	/// The SwiftData store in the App Group container, or `nil` when the group is not provisioned.
	public var storeURL: URL? {
		FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
			.appending(path: "Library/Application Support/History.store")
	}

	public var scopes: HistoryScopeStore { HistoryScopeStore(suiteName: appGroup) }
}
