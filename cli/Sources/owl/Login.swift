import ArgumentParser
#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import CLICore
import OwlCore
import Tailscale

struct Login: AsyncParsableCommand {
	static let configuration = CommandConfiguration(
		abstract: "Sign this machine in to the Owl tailnet as you, and save the server URL."
	)

	@OptionGroup var options: CommonOptions

	@Option(help: "Control server URL, for a tailnet not hosted by Tailscale. Saved.")
	var controlURL: String?

	@Option(help: "File containing a personal (untagged) auth key, for machines where a browser login is awkward.")
	var authKeyFile: String?

	@Flag(help: "Print the login link without trying to open a browser.")
	var noBrowser = false

	@Option(help: "Seconds to wait for the login to be completed.")
	var timeout = 600

	func run() async throws(any Error) {
		Owl.bootstrapLogging(verbose: options.verbose)
		try await reporting { () async throws(any Error) in
			let server = try options.serverURL()
			var config = try options.config()
			config.server = server.absoluteString
			if let controlURL { config.controlURL = controlURL }
			try config.save(to: options.paths.configFile)
			let authKey = try authKeyFile.map { file throws(any Error) in
				try String(contentsOfFile: file, encoding: .utf8).replacing(/^\s+|\s+$/, with: "")
			}
			let session = try options.session(authKey: authKey)
			let openBrowser = !noBrowser
			let account = try await session.run(
				deadline: .now + .seconds(timeout),
				login: .interactive { prompt in
					switch prompt {
					case .visit(let url):
						print("To sign in, open:\n\n    \(url)\n")
						if openBrowser { await Browser.open(url) }
						print("Waiting for the login to finish…")
					case .awaitingApproval:
						print("Signed in. Waiting for a tailnet administrator to approve this device…")
					}
				}
			) { node, http throws(any Error) in
				let me = try await node.selfNode()
				print("Signed in to the tailnet as \(me.user?.loginName ?? "unknown") on \(me.hostname).")
				return try await OwlClient(server: server, http: http).account()
			}
			try options.saveAccount(account.id, server: server)
			print(
				"Owl at \(server.host ?? "") accepts \(account.loginName) for: \(account.actions.map(\.rawValue).joined(separator: ", "))."
			)
			if !account.actions.contains(.send) {
				print("Warning: the tailnet policy does not grant this machine the send action.")
			}
		}
	}
}
