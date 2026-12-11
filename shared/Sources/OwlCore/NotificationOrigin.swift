/// Where an attention request came from.
public struct NotificationOrigin: Codable, Sendable, Equatable {
	public var machine: String?
	public var project: String?
	/// The agent, such as `claude` or `codex`.
	public var agent: String?
	public var session: String?

	public init(
		machine: String? = nil,
		project: String? = nil,
		agent: String? = nil,
		session: String? = nil
	) {
		self.machine = machine
		self.project = project
		self.agent = agent
		self.session = session
	}

	enum CodingKeys: String, CodingKey, CaseIterable {
		case machine, project, agent, session
	}

	public init(from decoder: any Decoder) throws {
		let keys = try decoder.container(keyedBy: AnyCodingKey.self)
		try keys.rejectUnknownKeys(Set(CodingKeys.allCases.map(\.rawValue)), in: "owl.origin")
		let container = try decoder.container(keyedBy: CodingKeys.self)
		machine = try container.decodeIfPresent(String.self, forKey: .machine)
		project = try container.decodeIfPresent(String.self, forKey: .project)
		agent = try container.decodeIfPresent(String.self, forKey: .agent)
		session = try container.decodeIfPresent(String.self, forKey: .session)
	}

	public var isEmpty: Bool {
		machine == nil && project == nil && agent == nil && session == nil
	}
}
