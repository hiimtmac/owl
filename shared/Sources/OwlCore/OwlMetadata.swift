#if canImport(FoundationEssentials)
	public import FoundationEssentials
#else
	public import Foundation
#endif

/// The versioned `owl` dictionary beside `aps` in every push. It carries everything the app needs
/// to save and show the notification, because the server keeps no history to fetch it from.
public struct OwlMetadata: Codable, Sendable, Equatable {
	/// The key under which the metadata appears in the payload and in `userInfo`.
	public static let key = "owl"
	public static let currentVersion = 1

	public var version: Int
	/// Stable for this notification, including across the sender's retries. The app deduplicates on it.
	public var id: String
	public var sentAt: Date
	/// The recipient's ownership key, `<tailnet>/<userID>`. The server checks it against the
	/// authenticated caller; the app saves only pushes for the account signed in on the phone.
	public var account: String
	/// The Owl server's host, such as `owl.example.ts.net`. The server checks it against the
	/// request's host.
	public var server: String
	/// An optional destination, such as a pull request or an agent's web session.
	public var url: String?
	public var origin: NotificationOrigin?
	public var ssh: SSHContext?

	public init(
		version: Int = Self.currentVersion,
		id: String,
		sentAt: Date,
		account: String,
		server: String,
		url: String? = nil,
		origin: NotificationOrigin? = nil,
		ssh: SSHContext? = nil
	) {
		self.version = version
		self.id = id
		self.sentAt = sentAt
		self.account = account
		self.server = server
		self.url = url
		self.origin = origin
		self.ssh = ssh
	}

	enum CodingKeys: String, CodingKey, CaseIterable {
		case version = "v"
		case id, sentAt, account, server, url, origin, ssh
	}

	public init(from decoder: any Decoder) throws {
		let keys = try decoder.container(keyedBy: AnyCodingKey.self)
		try keys.rejectUnknownKeys(Set(CodingKeys.allCases.map(\.rawValue)), in: "owl")
		let container = try decoder.container(keyedBy: CodingKeys.self)
		version = try container.decode(Int.self, forKey: .version)
		guard version == Self.currentVersion else {
			throw DecodingError.dataCorruptedError(
				forKey: .version,
				in: container,
				debugDescription: "owl.v \(version) is not supported; this build understands \(Self.currentVersion)."
			)
		}
		id = try container.decode(String.self, forKey: .id)
		// The date is text in the payload itself, so it never depends on an encoder's date strategy.
		let sent = try container.decode(String.self, forKey: .sentAt)
		guard let date = Self.parse(sent) else {
			throw DecodingError.dataCorruptedError(
				forKey: .sentAt,
				in: container,
				debugDescription: "owl.sentAt must be an RFC 3339 date."
			)
		}
		sentAt = date
		account = try container.decode(String.self, forKey: .account)
		server = try container.decode(String.self, forKey: .server)
		url = try container.decodeIfPresent(String.self, forKey: .url)
		origin = try container.decodeIfPresent(NotificationOrigin.self, forKey: .origin)
		ssh = try container.decodeIfPresent(SSHContext.self, forKey: .ssh)
	}

	public func encode(to encoder: any Encoder) throws {
		var container = encoder.container(keyedBy: CodingKeys.self)
		try container.encode(version, forKey: .version)
		try container.encode(id, forKey: .id)
		try container.encode(sentAt.formatted(Self.dateStyle), forKey: .sentAt)
		try container.encode(account, forKey: .account)
		try container.encode(server, forKey: .server)
		try container.encodeIfPresent(url, forKey: .url)
		try container.encodeIfPresent(origin.flatMap { $0.isEmpty ? nil : $0 }, forKey: .origin)
		try container.encodeIfPresent(ssh, forKey: .ssh)
	}

	private static let dateStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

	private static func parse(_ text: String) -> Date? {
		if let date = try? dateStyle.parse(text) { return date }
		return try? Date.ISO8601FormatStyle().parse(text)
	}

	public static let maximumURLLength = 2_000
	public static let maximumFieldLength = 200
	public static let maximumAccountLength = 300

	/// Why the metadata is unacceptable, or `nil`.
	public var validationFailure: String? {
		guard NotificationRequest.isValidRequestID(id) else {
			return "owl.id must be 1-128 letters, digits, '.', '_', ':' or '-'."
		}
		guard !account.isEmpty, account.count <= Self.maximumAccountLength else {
			return "owl.account is empty or longer than \(Self.maximumAccountLength) characters."
		}
		guard Self.isValidHost(server) else { return "owl.server must be a host name." }
		if let url {
			guard
				url.count <= Self.maximumURLLength,
				let parsed = URL(string: url),
				let scheme = parsed.scheme?.lowercased(),
				scheme == "https" || scheme == "http",
				parsed.host != nil
			else { return "owl.url must be an absolute http or https URL." }
		}
		let fields = [
			origin?.machine, origin?.project, origin?.agent, origin?.session, ssh?.host, ssh?.user, ssh?.tmuxSession,
		]
		if fields.contains(where: { ($0?.count ?? 0) > Self.maximumFieldLength }) {
			return "Origin and SSH fields are limited to \(Self.maximumFieldLength) characters."
		}
		if let ssh {
			if ssh.host.isEmpty || ssh.host.contains(where: \.isWhitespace) {
				return "owl.ssh.host is empty or contains spaces."
			}
			if !(1...65_535).contains(ssh.port) { return "owl.ssh.port must be between 1 and 65535." }
		}
		return nil
	}

	static func isValidHost(_ host: String) -> Bool {
		(1...253).contains(host.utf8.count)
			&& host.utf8.allSatisfy { byte in
				switch byte {
				case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
					UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "."), UInt8(ascii: "-"):
					true
				default: false
				}
			}
	}
}
