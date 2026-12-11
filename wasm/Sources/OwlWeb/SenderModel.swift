import FoundationEssentials
import OwlCore
import Reactivity
import TailscaleBrowser

/// The page's single lifecycle. `run()` owns the browser node: buttons only enqueue commands,
/// and every HB request happens inside `BrowserClient.withNode`, over the embedded node.
@Reactive @MainActor
final class SenderModel {
	enum Phase: Equatable {
		case signedOut
		case connecting
		/// Control wants an interactive sign-in. The identity stays in memory meanwhile.
		case needsLogin(url: String)
		case loadingAccount
		case ready
	}

	struct Outcome: Equatable {
		var message: String
		var isError: Bool
	}

	var server: String
	var phase = Phase.signedOut
	var status = "Sign in with your Owl tailnet account to send a notification."
	var account: Account?
	/// The default: deliver to every registered installation, as the CLI does.
	var allDevices = true
	var selected: Set<String> = []
	var title = ""
	var message = ""
	var sending = false
	var outcome: Outcome?

	private enum Command: Sendable {
		case signIn
		case refresh
		case send(NotificationRequest)
		case signOut
	}
	private let commands: AsyncStream<Command>
	private let signal: AsyncStream<Command>.Continuation
	@ReactiveIgnored private let config: WebConfig
	/// Page memory only: a reload loses it, so every page load enrolls a new node.
	@ReactiveIgnored private let identityStorage = MemoryBrowserIdentityStorage()
	@ReactiveIgnored private var node: BrowserNode?
	@ReactiveIgnored private var lifecycleRunning = false
	@ReactiveIgnored private var signingOut = false
	/// A send whose outcome is unknown keeps its IDs, so trying the same content again is
	/// deduplicated by HB instead of notifying twice.
	@ReactiveIgnored private var unresolved: (draft: Draft, request: NotificationRequest)?

	private struct Draft: Equatable {
		var title: String
		var message: String
		var targets: [String]?
	}

	init(config: WebConfig = .load()) {
		self.config = config
		server = config.server
		(commands, signal) = AsyncStream<Command>.makeStream(bufferingPolicy: .bufferingOldest(8))
	}

	var busy: Bool {
		switch phase {
		case .connecting, .loadingAccount: true
		case .signedOut, .needsLogin, .ready: sending
		}
	}

	/// Selected installation IDs in `/me` order, or `nil` for all devices.
	var targets: [String]? {
		guard !allDevices else { return nil }
		return (account?.installations ?? []).map(\.id).filter(selected.contains)
	}

	var canSend: Bool {
		guard phase == .ready, !sending, let account, !account.installations.isEmpty else { return false }
		return !message.isEmpty && targets?.isEmpty != true
	}

	// MARK: Commands

	func signIn() {
		switch phase {
		case .signedOut, .needsLogin: break
		default: return
		}
		guard Self.looksLikeHost(server) else {
			status = "Enter HB's MagicDNS name, for example owl.example.ts.net."
			return
		}
		phase = .connecting
		outcome = nil
		status = "Joining the tailnet…"
		signal.yield(.signIn)
	}

	/// Ends the node, or abandons a pending sign-in, and forgets its keys.
	func signOut() {
		signingOut = true
		node?.close()
		signal.yield(.signOut)
	}

	func refresh() {
		guard phase == .ready, !sending else { return }
		phase = .loadingAccount
		signal.yield(.refresh)
	}

	func setAllDevices(_ on: Bool) {
		allDevices = on
		if on { selected = [] }
	}

	func setDevice(_ id: String, selected on: Bool) {
		if on {
			selected.insert(id)
			allDevices = false
		} else {
			selected.remove(id)
		}
	}

	func send() {
		guard canSend, let account else { return }
		let draft = Draft(title: title, message: message, targets: targets)
		let request: NotificationRequest
		if let unresolved, unresolved.draft == draft {
			request = unresolved.request
		} else {
			let id = UUID().uuidString.lowercased()
			let owl = OwlMetadata(
				id: id,
				sentAt: .now,
				account: account.id,
				server: server,
				origin: NotificationOrigin(machine: account.node, agent: "owl-web")
			)
			request = NotificationRequest(
				requestID: id,
				payload: .alert(title: title.isEmpty ? nil : title, body: message, owl: owl),
				installationIDs: draft.targets
			)
		}
		if let failure = request.validationFailure {
			outcome = Outcome(message: failure, isError: true)
			return
		}
		unresolved = (draft, request)
		sending = true
		outcome = nil
		signal.yield(.send(request))
	}

	// MARK: Lifecycle

	func run() async {
		guard !lifecycleRunning else { return }
		lifecycleRunning = true
		defer {
			node?.close()
			node = nil
			lifecycleRunning = false
		}
		for await command in commands {
			guard !Task.isCancelled else { return }
			switch command {
			case .signIn: await connect()
			case .signOut: await finishSignOut()
			case .refresh, .send: break
			}
		}
	}

	private func connect() async {
		signingOut = false
		do {
			try await BrowserClient.withNode(configuration: config.browser, identityStorage: identityStorage) { node in
				self.node = node
				await self.runConnected(node)
			}
		} catch {
			node = nil
			if !signingOut, case .needsLogin(let url) = error as? BrowserClientError {
				// Keep the in-memory identity: Continue retries with the node control is waiting for.
				phase = .needsLogin(url: url)
				status = "Sign in on the Tailscale page, then come back and choose Continue."
				return
			}
			if !signingOut { status = Self.connectionMessage(for: error, server: server) }
		}
		node = nil
		account = nil
		sending = false
		phase = .signedOut
		if signingOut { status = "Signed out. Signing in again enrolls a new browser node." }
		await forgetIdentity()
	}

	private func finishSignOut() async {
		guard node == nil else { return }
		phase = .signedOut
		status = "Signed out. Signing in again enrolls a new browser node."
		await forgetIdentity()
	}

	/// Drops the keys, so the next sign-in is a fresh enrollment.
	private func forgetIdentity() async {
		do {
			try await BrowserClient.forgetIdentity(configuration: config.browser, identityStorage: identityStorage)
		} catch {
			// Fails only while a node runs, and none does here.
		}
	}

	private func runConnected(_ node: BrowserNode) async {
		await loadAccount(node)
		for await command in commands {
			guard !Task.isCancelled, !signingOut else { return }
			switch command {
			case .refresh: await loadAccount(node)
			case .send(let request): await deliver(request, node: node)
			case .signOut: return
			case .signIn: break
			}
		}
	}

	private func loadAccount(_ node: BrowserNode) async {
		phase = .loadingAccount
		status = "Asking HB who you are…"
		do {
			let response = try await node.request(
				to: server,
				method: .get,
				path: OwlPath.me,
				headers: [BrowserHTTPHeader(name: "accept", value: "application/json")]
			)
			guard response.status == 200 else {
				status = Self.apiMessage(response)
				phase = .ready
				return
			}
			let account = try OwlJSON.decoder().decode(Account.self, from: Data(response.body))
			self.account = account
			let known = Set(account.installations.map(\.id))
			selected.formIntersection(known)
			if !allDevices, selected.isEmpty { allDevices = true }
			status =
				account.actions.contains(.send)
				? "Signed in through browser node \(node.nodeID)."
				: "Signed in, but your tailnet grant does not include the send action."
		} catch {
			status = Self.requestMessage(for: error, server: server)
		}
		phase = .ready
	}

	private func deliver(_ request: NotificationRequest, node: BrowserNode) async {
		defer { sending = false }
		do {
			let body = try OwlJSON.encoder().encode(request)
			let response = try await node.request(
				to: server,
				method: .post,
				path: OwlPath.notifications,
				headers: [
					BrowserHTTPHeader(name: "accept", value: "application/json"),
					BrowserHTTPHeader(name: "content-type", value: "application/json"),
				],
				body: Array(body)
			)
			// Any HTTP answer resolves the request: accepted, or rejected without queueing.
			unresolved = nil
			guard response.status == 200 || response.status == 202 else {
				outcome = Outcome(message: Self.apiMessage(response), isError: true)
				return
			}
			let accepted = try OwlJSON.decoder().decode(NotificationAccepted.self, from: Data(response.body))
			let devices = accepted.installationCount == 1 ? "1 device" : "\(accepted.installationCount) devices"
			outcome = Outcome(
				message: accepted.duplicate
					? "HB had already accepted this notification for \(devices)."
					: "HB accepted the notification for \(devices).",
				isError: accepted.installationCount == 0
			)
		} catch {
			outcome = Outcome(
				message: Self.requestMessage(for: error, server: server)
					+ " It may still have been accepted; sending the same text again will not notify twice.",
				isError: true
			)
		}
	}

	// MARK: Messages

	/// A MagicDNS name such as `owl.example.ts.net`: HB checks `owl.server` exactly.
	private static func looksLikeHost(_ text: String) -> Bool {
		text.contains(".") && !text.hasPrefix(".") && !text.hasSuffix(".")
			&& text.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }
	}

	private static func apiMessage(_ response: BrowserHTTPResponse) -> String {
		if let error = try? OwlJSON.decoder().decode(APIError.self, from: Data(response.body)) {
			return "HB returned \(response.status) \(error.error): \(error.message)"
		}
		return "HB returned HTTP \(response.status)."
	}

	private static func connectionMessage(for error: any Error, server: String) -> String {
		switch error as? BrowserClientError {
		case .identityInUse: "This page is already running a browser node."
		case .invalidConfiguration: "The control server URL in config.js is invalid. It must be an https:// address."
		case .peerUnavailable: "Joined the tailnet, but \(server) is not a reachable peer. Check the name and policy."
		case .authenticationRejected: "Control rejected this browser node. Sign in again."
		case .controlUnreachable: "Could not reach the control server. Check your network."
		default: "Could not join the tailnet. Try signing in again."
		}
	}

	private static func requestMessage(for error: any Error, server: String) -> String {
		switch error as? BrowserClientError {
		case .timedOut: "\(server) did not answer in time."
		case .peerUnavailable: "\(server) is not reachable from this tailnet. Check the name and the tailnet policy."
		case .responseTooLarge: "HB's response was too large."
		case nil where error is DecodingError: "HB's response could not be read."
		default: "The request to \(server) failed."
		}
	}
}
