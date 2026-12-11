/// What the tailnet's network map says about a caller, reduced to the fields Owl uses. The
/// production resolver builds it from `TailscaleNode.whoIs`; tests build it directly.
package struct PeerSnapshot: Sendable, Equatable {
	package var userID: Int64
	package var loginName: String
	package var displayName: String
	package var hostname: String
	package var tags: [String]
	/// Capability name to raw JSON values, as `PeerIdentity.capabilities` reports them.
	package var capabilities: [String: [String]]

	package init(
		userID: Int64,
		loginName: String,
		displayName: String,
		hostname: String,
		tags: [String] = [],
		capabilities: [String: [String]]
	) {
		self.userID = userID
		self.loginName = loginName
		self.displayName = displayName
		self.hostname = hostname
		self.tags = tags
		self.capabilities = capabilities
	}
}
