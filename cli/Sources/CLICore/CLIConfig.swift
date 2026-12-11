#if canImport(FoundationEssentials)
	package import FoundationEssentials
#else
	package import Foundation
#endif

/// Saved settings. Command-line options and `OWL_SERVER` override them.
package struct CLIConfig: Codable, Sendable, Equatable {
	/// The Owl API's base URL, such as `https://owl.example.ts.net`.
	package var server: String?
	/// A control server other than Tailscale's, such as Headscale.
	package var controlURL: String?
	/// The server's ownership key for this machine's user, from `GET /me`, and the server it
	/// came from. Senders put it in each payload; it is refreshed when the server disagrees.
	package var account: String?
	package var accountServer: String?
	/// Set by `owl mute`: agent hooks exit without sending. `owl notify` is unaffected.
	package var hooksMuted: Bool?

	package init(
		server: String? = nil,
		controlURL: String? = nil,
		account: String? = nil,
		accountServer: String? = nil,
		hooksMuted: Bool? = nil
	) {
		self.server = server
		self.controlURL = controlURL
		self.account = account
		self.accountServer = accountServer
		self.hooksMuted = hooksMuted
	}

	/// The cached account, if it was looked up from `server`.
	package func account(for server: URL) -> String? {
		accountServer == server.absoluteString ? account : nil
	}

	package static func load(from file: URL) throws(any Error) -> CLIConfig {
		guard FileManager.default.fileExists(atPath: file.path) else { return CLIConfig() }
		return try JSONDecoder().decode(CLIConfig.self, from: Data(contentsOf: file))
	}

	package func save(to file: URL) throws(any Error) {
		try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
		let encoder = JSONEncoder()
		encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
		try encoder.encode(self).write(to: file, options: .atomic)
	}

	/// Validates and normalizes a server base URL: HTTPS, a host, no path, query or fragment.
	package static func normalizedServer(_ text: String) -> URL? {
		var text = text
		if !text.contains("://") {
			text = "https://\(text)"
		}
		while text.hasSuffix("/") { text.removeLast() }
		guard
			let url = URL(string: text),
			url.scheme == "https",
			let host = url.host,
			!host.isEmpty,
			url.path.isEmpty,
			url.query == nil,
			url.fragment == nil
		else { return nil }
		return url
	}
}
