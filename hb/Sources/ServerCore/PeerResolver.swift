package import Hummingbird
package import Tailscale
import TailscaleNIO

/// Finds who is calling. Production asks the tailnet node; tests substitute their own.
package protocol PeerResolver: Sendable {
	func peer(for request: Request, context: OwlRequestContext) async throws(any Error) -> PeerSnapshot?
}

// Asks the node who owns the accepted connection's address. The answer comes from the
/// authenticated network map, never from request headers.
package struct NodePeerResolver: PeerResolver {
	let node: TailscaleNode

	package init(node: TailscaleNode) {
		self.node = node
	}

	package func peer(
		for request: Request,
		context: OwlRequestContext
	) async throws(any Error) -> PeerSnapshot? {
		guard
			let address = context.remoteAddress,
			let identity = try await node.whoIs(address)
		else { return nil }
		return PeerSnapshot(
			userID: identity.user.id,
			loginName: identity.user.loginName,
			displayName: identity.user.displayName,
			hostname: identity.node.hostname,
			tags: identity.node.tags,
			capabilities: identity.capabilities
		)
	}
}
