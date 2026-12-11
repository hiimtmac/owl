import ArgumentParser
#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import CLICore
import Tailscale

struct Logout: AsyncParsableCommand {
	static let configuration = CommandConfiguration(
		abstract: "Remove this machine from the tailnet and forget its identity."
	)

	@OptionGroup var options: CommonOptions

	func run() async throws(any Error) {
		Owl.bootstrapLogging(verbose: options.verbose)
		try await reporting { () async throws(any Error) in
			let paths = options.paths
			guard paths.isEnrolled else {
				try paths.removeIdentity()
				print("Not signed in.")
				return
			}
			do {
				// Expiring the key at control removes the device from the tailnet.
				try await options.session().run(deadline: .now + .seconds(30)) { node, _ throws(any Error) in
					try await node.logout()
				}
			} catch {
				StandardError.write(
					"owl: could not expire the key at control (\(error)); remove the device in the admin console.\n"
				)
			}
			try paths.removeIdentity()
			print("Signed out; this machine's Owl identity is deleted.")
		}
	}
}
