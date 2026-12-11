import ArgumentParser
#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import CLICore

struct ClaudeHook: AsyncParsableCommand {
	static let configuration = CommandConfiguration(
		commandName: "claude",
		abstract: "Claude Code Notification/Stop hook."
	)

	@OptionGroup var hook: HookOptions

	func run() async throws(any Error) {
		let input = Data(StandardInput.readAll().utf8)
		try await hook.send { context throws(any Error) in
			try HookInput.claude(input, context: context)
		}
	}
}
