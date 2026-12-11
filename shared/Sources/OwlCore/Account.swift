/// `GET /me`: who the server thinks the caller is and what they may do.
public struct Account: Codable, Sendable, Equatable {
	/// The caller's ownership key, `<tailnet>/<userID>`. Senders put it in ``OwlMetadata/account``.
	public var id: String
	public var loginName: String
	public var displayName: String
	/// The calling node's hostname.
	public var node: String
	public var actions: [OwlAction]
	public var installations: [Installation]

	public init(
		id: String,
		loginName: String,
		displayName: String,
		node: String,
		actions: [OwlAction],
		installations: [Installation]
	) {
		self.id = id
		self.loginName = loginName
		self.displayName = displayName
		self.node = node
		self.actions = actions
		self.installations = installations
	}
}
