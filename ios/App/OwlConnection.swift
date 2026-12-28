import Foundation
import Tailscale
import TailscaleProxy
import TailscaleURLSession

/// Runs the app's embedded Owl node and local proxy for as long as the caller's task lives.
/// The app starts it in the foreground and cancels it in the background: a suspended app
/// cannot keep an embedded node running, and APNs delivery does not need it.
///
/// The identity lives in the Keychain. It is saved when first created, before the node
/// registers, and whenever the node replaces its keys (expiry or logout), so a login that
/// completes in the browser is never lost.
struct OwlConnection: Sendable {
	enum Event: Sendable {
		case starting
		/// Sign in at this URL. The node keeps following the login after it is shown.
		case loginRequired(URL)
		case awaitingApproval
		case connected(OwlAPIClient, TailscaleNode)
		case stopped
	}

	let server: URL
	let keychain: KeychainStore

	func run(_ events: @escaping @MainActor @Sendable (Event) async -> Void) async throws(any Error) {
		guard let host = server.host else { throw ConnectionFailure.invalidServer }
		await events(.starting)
		let identity: NodeIdentity
		if let saved = try keychain.load() {
			identity = try NodeIdentity(serialized: saved.span)
		} else {
			let fresh = NodeIdentity()
			try keychain.save(fresh.export())
			identity = fresh
		}
		let keychain = keychain
		let node = try TailscaleNode(
			configuration: .init(hostname: "owl-ios", ephemeral: false),
			identity: consume identity,
			authKey: nil,
			onIdentityChange: { identity in
				do {
					try keychain.save(identity.export())
				} catch {
					// The next launch would need a new login; nothing else can be done here.
				}
			}
		)
		let proxy = LocalProxy(protocol: .httpConnect)

		do {
			try await withThrowingTaskGroup(of: Void.self) { tasks in
				tasks.addTask { try await node.run() }
				tasks.addTask { try await proxy.run(node: node) }
				tasks.addTask { try await runSession(node: node, proxy: proxy, host: host, events: events) }
				defer { tasks.cancelAll() }
				// Observe failures during startup and while connected, rather than sleeping
				// in the group body without consuming infrastructure results.
				_ = try await tasks.next()
				try Task.checkCancellation()
				throw ConnectionFailure.sessionEnded
			}
		} catch {
			await events(.stopped)
			if !Task.isCancelled { throw error }
		}
	}

	private func runSession(
		node: TailscaleNode,
		proxy: LocalProxy,
		host: String,
		events: @MainActor @Sendable (Event) async -> Void
	) async throws(any Error) {
		try await waitForAuthorization(node, events)
		_ = try await node.ipv4Address()
		let configuration = URLSessionConfiguration.ephemeral
		configuration.timeoutIntervalForRequest = 20
		try await configuration.useTailscaleProxy(proxy.endpoint, matchingDomains: [host])
		let session = URLSession(configuration: configuration)
		defer { session.invalidateAndCancel() }
		await events(.connected(OwlAPIClient(server: server, session: session), node))
		let (lifetime, completion) = AsyncStream<Void>.makeStream()
		defer { completion.finish() }
		for await _ in lifetime {}
		try Task.checkCancellation()
	}

	/// Reports each login state until control authorizes the node.
	private func waitForAuthorization(
		_ node: TailscaleNode,
		_ events: @MainActor @Sendable (Event) async -> Void
	) async throws(any Error) {
		for try await state in await node.stateUpdates() {
			if let failure = state.failure { throw failure }
			switch state.authorization {
			case .authorized: return
			case .interactiveRequired(let url):
				guard let url = URL(string: url) else { throw ConnectionFailure.invalidLoginURL }
				await events(.loginRequired(url))
			case .machineApprovalRequired: await events(.awaitingApproval)
			// A restarted node registers a new key, so fail and let the next start sign in again.
			case .keyExpired: throw ConnectionFailure.keyExpired
			case nil: continue
			}
		}
		throw CancellationError()
	}
}

enum ConnectionFailure: Error, CustomStringConvertible {
	case invalidServer
	case sessionEnded
	case invalidLoginURL
	case keyExpired

	var description: String {
		switch self {
		case .sessionEnded: "The Owl connection stopped unexpectedly."
		case .invalidServer: "The server URL has no host."
		case .invalidLoginURL: "Control sent an invalid login URL."
		case .keyExpired: "This device's tailnet key expired. Reopen Owl to sign in again."
		}
	}
}
