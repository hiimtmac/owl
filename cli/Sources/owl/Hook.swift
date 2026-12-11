import ArgumentParser

struct Hook: AsyncParsableCommand {
	static let configuration = CommandConfiguration(
		abstract: "Notify from an agent hook, reading the agent's JSON payload.",
		discussion: """
			claude: reads Claude Code's hook input from standard input (Notification and Stop events).
			codex: reads Codex's notify payload from the last argument.
			Failures are reported on standard error and exit 0 unless --strict, so a broken
			notification path never blocks the agent.
			""",
		subcommands: [ClaudeHook.self, CodexHook.self]
	)
}
