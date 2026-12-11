import ArgumentParser
#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import CLICore
import OwlCore

/// What both hook commands share.
struct HookOptions: ParsableArguments {
	@OptionGroup var options: CommonOptions

	@Option(help: "Seconds to try before giving up.")
	var timeout = 15

	@Flag(help: "Exit with the failure's status instead of 0.")
	var strict = false

	func context(environment: [String: String]) -> HookContext {
		HookContext(
			requestID: UUID().uuidString.lowercased(),
			machine: String(ProcessInfo.processInfo.hostName.prefix { $0 != "." }),
			workingDirectory: FileManager.default.currentDirectoryPath,
			ssh: HookContext.ssh(from: environment)
		)
	}

	/// A `nil` draft is an event not worth a push; it, and every event while muted, exits 0 quietly.
	func send(_ makeDraft: (HookContext) throws(any Error) -> NotificationDraft?) async throws(any Error) {
		Owl.bootstrapLogging(verbose: options.verbose)
		do {
			try await reporting { () async throws(any Error) in
				if try options.config().hooksMuted == true {
					if options.verbose { StandardError.write("owl: hooks are muted; nothing sent.\n") }
					return
				}
				guard let draft = try makeDraft(context(environment: ProcessInfo.processInfo.environment)) else {
					if options.verbose { StandardError.write("owl: this event does not notify; nothing sent.\n") }
					return
				}
				_ = try await Sender(options: options, timeout: timeout).send(draft)
			}
		} catch let exit as ExitCode where !strict {
			_ = exit
		} catch let error as DecodingError {
			StandardError.write("owl: the hook payload was not understood: \(error)\n")
			if strict { throw ExitCode(2) }
		}
	}
}
