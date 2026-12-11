#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import OwlCore

/// Turns a peer's tailnet identity and application capabilities into an Owl caller.
///
/// Grants use the configured capability name; each value is a JSON object such as
/// `{"actions": ["register", "send"], "recipient": "self"}`. Values combine
/// additively. A value that is malformed, names another recipient, or lists unknown actions
/// contributes nothing for those parts; missing or invalid grants confer no access.
package struct Authorizer: Sendable {
	package let capability: String
	/// The tailnet whose user IDs ownership is scoped to, such as `example.ts.net`.
	package let tailnet: String

	package init(capability: String, tailnet: String) {
		self.capability = capability
		self.tailnet = tailnet
	}

	package func authorize(_ peer: PeerSnapshot?) throws(OwlHTTPError) -> Caller {
		guard let peer else { throw .forbidden("This address does not belong to a known tailnet node.") }
		// Tagged nodes are services without a personal owner; the initial model is self-directed.
		guard peer.tags.isEmpty else { throw .forbidden("Tagged nodes cannot use Owl; sign in as a user.") }
		let actions = Self.actions(in: peer.capabilities[capability] ?? [])
		guard !actions.isEmpty else { throw .forbidden("The tailnet policy grants this node no Owl actions.") }
		return Caller(
			owner: "\(tailnet)/\(peer.userID)",
			loginName: peer.loginName,
			displayName: peer.displayName,
			hostname: peer.hostname,
			actions: actions
		)
	}

	static func actions(in values: [String]) -> Set<OwlAction> {
		var actions = Set<OwlAction>()
		let decoder = JSONDecoder()
		for value in values {
			guard let grant = try? decoder.decode(Grant.self, from: Data(value.utf8)), grant.recipient == "self" else {
				continue
			}
			actions.formUnion(grant.actions.compactMap(OwlAction.init(rawValue:)))
		}
		return actions
	}

	private struct Grant: Decodable {
		var actions: [String]
		var recipient: String
	}
}
