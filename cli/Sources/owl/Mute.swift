import ArgumentParser
import CLICore

struct Mute: ParsableCommand {
	static let configuration = CommandConfiguration(
		abstract: "Mute or unmute agent hook notifications on this machine.",
		discussion: """
			Without an argument, toggles. While muted, `owl hook claude` and `owl hook codex` exit 0 \
			without sending; `owl notify` still sends. Prints the state after the change.
			"""
	)

	enum State: String, ExpressibleByArgument, CaseIterable {
		case on, off
	}

	@OptionGroup var options: CommonOptions

	@Argument(help: "on mutes, off unmutes. Omit to toggle.")
	var state: State?

	func run() throws(any Error) {
		var config = try options.config()
		let muted = state.map { $0 == .on } ?? (config.hooksMuted != true)
		config.hooksMuted = muted ? true : nil
		try config.save(to: options.paths.configFile)
		print(muted ? "Hook notifications are muted." : "Hook notifications are on.")
	}
}
