package import AsyncHTTPClient
#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import ServiceLifecycle
package import Tailscale
import TailscaleAsyncHTTPClient
import TailscaleServiceLifecycle
import UnixSignals

/// Runs this machine's persistent Owl node and a local proxy for one command, then shuts both
/// down. AsyncHTTPClient sends requests through the proxy, so TLS and hostname verification
/// stay in the HTTP client while the node carries the bytes over the tailnet.
package struct OwlSession: Sendable {
	package let paths: CLIPaths
	package let configuration: NodeConfiguration
	/// Used only for a first login on a headless machine; never saved.
	package let authKey: String?

	package init(
		paths: CLIPaths,
		controlURL: String?,
		authKey: String? = nil
	) {
		self.paths = paths
		var configuration = NodeConfiguration(hostname: Self.machineName(), ephemeral: false)
		configuration.clientName = "owl-cli"
		if let controlURL { configuration.controlURL = controlURL }
		self.configuration = configuration
		self.authKey = authKey
	}

	/// The node's tailnet hostname, which Owl shows as the sender: this machine's short name.
	static func machineName() -> String {
		let name = ProcessInfo.processInfo.hostName.prefix { $0 != "." }
		let cleaned = String(name.lowercased().map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "-" })
		return cleaned.isEmpty ? "owl-cli" : cleaned
	}

	/// How to handle a node that is not signed in.
	package enum LoginHandling: Sendable {
		/// Fail with ``CLIFailure/notLoggedIn``; hooks never wait for a person.
		case require
		/// Report what the person must do and wait for authorization until the deadline.
		case interactive(@Sendable (LoginPrompt) async -> Void)
	}

	package enum LoginPrompt: Sendable, Equatable {
		/// Open this URL to sign in.
		case visit(String)
		/// Signed in; a tailnet administrator must approve the device.
		case awaitingApproval
	}

	/// Starts the node, waits for authorization and runs `body` with an HTTP client routed over
	/// the tailnet. The deadline cancels work; shutdown is then joined before the identity lock is released.
	package func run<Value: Sendable>(
		deadline: ContinuousClock.Instant,
		login: LoginHandling = .require,
		_ body: @escaping @Sendable (TailscaleNode, HTTPClient) async throws(any Error) -> Value
	) async throws(any Error) -> Value {
		try paths.prepare()
		return try await SessionLock(file: paths.lockFile).withLock(until: deadline) {
			let identity = try await NodeIdentity(keyFile: paths.identityFile.path)
			let node = try TailscaleNode(configuration: configuration, identity: consume identity, authKey: authKey)
			let proxy = ProxyService(node: node)
			let command = CommandService {
				try await withDeadline(deadline) { () async throws(any Error) -> Value in
					try await authorize(node, login: login)
					_ = try await node.ipv4Address()
					var configuration = HTTPClient.Configuration()
					configuration.proxy = try await .tailscale(proxy.endpoint)
					return try await HTTPClient.withHTTPClient(configuration: configuration) { client in
						try await body(node, client)
					}
				}
			}
			try await ServiceGroup.runUntilComplete(
				services: [NodeService(node), proxy, command],
				gracefulShutdownSignals: [.sigint, .sigterm]
			)
			return try await command.result()
		}
	}

	private func authorize(
		_ node: TailscaleNode,
		login: LoginHandling
	) async throws(any Error) {
		switch try await node.authorization() {
		case .authorized:
			break
		case .machineApprovalRequired:
			guard case .interactive(let report) = login else { throw CLIFailure.machineApprovalRequired }
			await report(.awaitingApproval)
			try await waitForAuthorization(node)
		case .interactiveRequired(let url):
			guard case .interactive(let report) = login else { throw CLIFailure.notLoggedIn }
			await report(.visit(url))
			try await waitForAuthorization(node)
		case .keyExpired:
			// The next start registers a new key, which needs a fresh login.
			throw CLIFailure.keyExpired
		}
		if !paths.isEnrolled { try paths.markEnrolled() }
	}

	private func waitForAuthorization(_ node: TailscaleNode) async throws(any Error) {
		for try await state in await node.stateUpdates() {
			if state.authorization == .authorized { return }
			if let failure = state.failure { throw failure }
		}
		throw CLIFailure.loginTimedOut
	}
}
