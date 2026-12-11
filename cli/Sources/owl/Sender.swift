import ArgumentParser
#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import CLICore
import OwlCore

/// Sends one notification within a time budget, caching the account the server reports.
struct Sender {
	let options: CommonOptions
	let timeout: Int

	func send(_ draft: NotificationDraft) async throws(any Error) -> NotificationAccepted {
		guard options.paths.isEnrolled else { throw CLIFailure.notLoggedIn }
		let server = try options.serverURL()
		let cached = try options.config().account(for: server)
		// Reject content that cannot be sent before starting the node.
		_ = try draft.request(account: cached ?? "unknown/0", server: server.host ?? "")
		let deadline = ContinuousClock.now + .seconds(timeout)
		let result = try await options.session().run(deadline: deadline) { _, http throws(any Error) in
			try await OwlClient(server: server, http: http).notify(draft, cachedAccount: cached, deadline: deadline)
		}
		if result.account != cached { try options.saveAccount(result.account, server: server) }
		return result.accepted
	}

	/// The request as it would be sent, without starting the node.
	func preview(_ draft: NotificationDraft) throws(any Error) -> NotificationRequest {
		let server = try options.serverURL()
		return try draft.request(
			account: options.config().account(for: server) ?? "unknown/0",
			server: server.host ?? ""
		)
	}
}
