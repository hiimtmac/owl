import Foundation
import OwlCore

/// Non-secret app state in `UserDefaults`: the server override, this installation's ID and the
/// latest APNs token with whether the server has it.
struct AppSettings {
	private let defaults: UserDefaults

	init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
	}

	/// `https://<OwlServerHost>` from the build's xcconfig.
	static var defaultServer: URL? {
		guard let host = Bundle.main.object(forInfoDictionaryKey: "OwlServerHost") as? String, !host.isEmpty,
			!host.contains("$(")
		else { return nil }
		return URL(string: "https://\(host)")
	}

	/// The App Group shared with the notification service extension, from the build's xcconfig.
	static var appGroup: String? {
		guard let group = Bundle.main.object(forInfoDictionaryKey: "OwlAppGroup") as? String, !group.isEmpty,
			!group.contains("$(")
		else { return nil }
		return group
	}

	static var apnsEnvironment: APNSEnvironment {
		(Bundle.main.object(forInfoDictionaryKey: "OwlAPNSEnvironment") as? String).flatMap(
			APNSEnvironment.init(rawValue:)
		)
			?? .production
	}

	var serverOverride: URL? {
		get { defaults.string(forKey: "serverOverride").flatMap(URL.init(string:)) }
		nonmutating set { defaults.set(newValue?.absoluteString, forKey: "serverOverride") }
	}

	var server: URL? { serverOverride ?? Self.defaultServer }

	/// A UUID generated per sign-in; a new one after sign-out keeps the next account separate.
	var installationID: String {
		if let id = defaults.string(forKey: "installationID") { return id }
		let id = UUID().uuidString.lowercased()
		defaults.set(id, forKey: "installationID")
		return id
	}

	func rotateInstallationID() {
		defaults.removeObject(forKey: "installationID")
	}

	var deviceToken: String? {
		get { defaults.string(forKey: "deviceToken") }
		nonmutating set { defaults.set(newValue, forKey: "deviceToken") }
	}

	/// The token, installation and server last registered successfully, to know when to resend.
	var syncedRegistration: String? {
		get { defaults.string(forKey: "syncedRegistration") }
		nonmutating set { defaults.set(newValue, forKey: "syncedRegistration") }
	}

	/// Validates a typed server: HTTPS and a host only.
	static func server(from text: String) -> URL? {
		var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
		if !text.contains("://") { text = "https://\(text)" }
		while text.hasSuffix("/") { text.removeLast() }
		guard let url = URL(string: text), url.scheme == "https", url.host != nil, url.path.isEmpty, url.query == nil
		else { return nil }
		return url
	}
}
