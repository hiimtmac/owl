import ArgumentParser
#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import CLICore

/// Options every command shares.
struct CommonOptions: ParsableArguments {
	@Option(help: "Owl server base URL, such as https://owl.example.ts.net. Saved by login; OWL_SERVER overrides.")
	var server: String?

	@Option(help: "Directory for this machine's Owl node identity.")
	var stateDirectory: String?

	@Flag(help: "Log node diagnostics to standard error.")
	var verbose = false

	var paths: CLIPaths { CLIPaths(stateDirectory: stateDirectory) }

	func config() throws(any Error) -> CLIConfig {
		try CLIConfig.load(from: paths.configFile)
	}

	/// The server from the option, `OWL_SERVER` or the saved configuration, in that order.
	func serverURL() throws(any Error) -> URL {
		let saved = try config().server
		guard let text = server ?? ProcessInfo.processInfo.environment["OWL_SERVER"] ?? saved else {
			throw CLIFailure.noServer
		}
		guard let url = CLIConfig.normalizedServer(text) else { throw CLIFailure.invalidServer(text) }
		return url
	}

	/// Remembers the server's account for this machine, so notifications need no lookup.
	func saveAccount(_ account: String, server: URL) throws(any Error) {
		var config = try config()
		config.account = account
		config.accountServer = server.absoluteString
		try config.save(to: paths.configFile)
	}

	func session(authKey: String? = nil) throws(any Error) -> OwlSession {
		try OwlSession(paths: paths, controlURL: config().controlURL, authKey: authKey)
	}
}
