import ArgumentParser
#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import CLICore
import Logging
import Tailscale

@main
struct Owl: AsyncParsableCommand {
	static let configuration = CommandConfiguration(
		commandName: "owl",
		abstract: "Ask Owl to notify you on your phone, from any machine, over a private tailnet.",
		subcommands: [Login.self, Status.self, Logout.self, Notify.self, Hook.self, Mute.self]
	)

	static func bootstrapLogging(verbose: Bool) {
		// Library logs go to standard error so hooks and scripts can rely on standard output.
		LoggingSystem.bootstrap { label in
			var handler = StreamLogHandler.standardError(label: label)
			handler.logLevel = verbose ? .debug : .error
			return handler
		}
	}
}

/// Prints the failure and exits with its status, instead of ArgumentParser's generic one.
func reporting<Value>(_ body: () async throws(any Error) -> Value) async throws(any Error) -> Value {
	do {
		return try await body()
	} catch let failure as CLIFailure {
		StandardError.write("owl: \(failure)\n")
		throw ExitCode(failure.exitCode)
	} catch let error as NodeError {
		StandardError.write("owl: tailnet error: \(error)\n")
		throw ExitCode(4)
	}
}
