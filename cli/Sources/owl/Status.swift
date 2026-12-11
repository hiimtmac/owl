import ArgumentParser
#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import CLICore
import OwlCore
import Tailscale

struct Status: AsyncParsableCommand {
	static let configuration = CommandConfiguration(
		abstract: "Show this machine's sign-in and the server's view of you."
	)

	@OptionGroup var options: CommonOptions

	@Option(help: "Seconds to wait for the tailnet and server.")
	var timeout = 30

	func run() async throws(any Error) {
		Owl.bootstrapLogging(verbose: options.verbose)
		try await reporting { () async throws(any Error) in
			guard options.paths.isEnrolled else { throw CLIFailure.notLoggedIn }
			print("Hooks:   \(try options.config().hooksMuted == true ? "muted" : "on")")
			let server = try options.serverURL()
			try await options.session().run(deadline: .now + .seconds(timeout)) { node, http throws(any Error) in
				let me = try await node.selfNode()
				try await print("Node:    \(me.fullyQualifiedName(trailingDot: false)) (\(node.ipv4Address()))")
				print("User:    \(me.user?.loginName ?? "unknown")")
				print("Server:  \(server.absoluteString)")
				let account = try await OwlClient(server: server, http: http).account()
				try options.saveAccount(account.id, server: server)
				print("Account: \(account.id)")
				print("Actions: \(account.actions.map(\.rawValue).joined(separator: ", "))")
				if account.installations.isEmpty {
					print("Phones:  none registered; open the Owl app and sign in.")
				}
				for installation in account.installations {
					print(
						"Phone:   \(installation.name ?? installation.id) (\(installation.environment?.rawValue ?? installation.provider.rawValue), …\(installation.tokenSuffix))"
					)
				}
			}
		}
	}
}
