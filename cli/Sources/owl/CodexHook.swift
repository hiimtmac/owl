import ArgumentParser
#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import CLICore

struct CodexHook: AsyncParsableCommand {
	static let configuration = CommandConfiguration(
		commandName: "codex",
		abstract: "Codex notify program."
	)

	@OptionGroup var hook: HookOptions

	@Argument(help: "The JSON payload Codex appends.")
	var payload: String

	func run() async throws(any Error) {
		let input = Data(payload.utf8)
		try await hook.send { context throws(any Error) in
			try HookInput.codex(input, context: context)
		}
	}
}
