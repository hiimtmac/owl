/// How the recipient can reach the agent's machine. Owl only displays and copies these values;
/// it never carries credentials or runs commands.
public struct SSHContext: Codable, Sendable, Equatable {
	/// Hostname or IP address.
	public var host: String
	public var user: String?
	public var port: Int
	/// A named `tmux` session to attach to.
	public var tmuxSession: String?

	public init(
		host: String,
		user: String? = nil,
		port: Int = 22,
		tmuxSession: String? = nil
	) {
		self.host = host
		self.user = user
		self.port = port
		self.tmuxSession = tmuxSession
	}

	enum CodingKeys: String, CodingKey, CaseIterable {
		case host, user, port, tmuxSession
	}

	public init(from decoder: any Decoder) throws {
		let keys = try decoder.container(keyedBy: AnyCodingKey.self)
		try keys.rejectUnknownKeys(Set(CodingKeys.allCases.map(\.rawValue)), in: "owl.ssh")
		let container = try decoder.container(keyedBy: CodingKeys.self)
		host = try container.decode(String.self, forKey: .host)
		user = try container.decodeIfPresent(String.self, forKey: .user)
		port = try container.decodeIfPresent(Int.self, forKey: .port) ?? 22
		tmuxSession = try container.decodeIfPresent(String.self, forKey: .tmuxSession)
	}

	/// `ssh -p 2222 taylor@build.example.ts.net`, with a `tmux` attach when a session is named.
	public var command: String {
		var parts = ["ssh"]
		if port != 22 {
			parts += ["-p", String(port)]
		}
		if tmuxSession != nil {
			parts.append("-t")
		}
		parts.append(user.map { "\($0)@\(host)" } ?? host)
		if let tmuxSession {
			parts += ["tmux", "new-session", "-A", "-s", tmuxSession]
		}
		return parts.joined(separator: " ")
	}
}
