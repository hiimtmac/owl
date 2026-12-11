import ArgumentParser
#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import CLICore
import OwlCore

/// Origin and SSH options for notifications.
struct ContextOptions: ParsableArguments {
	@Option(help: "Machine name shown with the notification. Defaults to this host's name.")
	var machine: String?

	@Option(help: "Project name, such as the repository.")
	var project: String?

	@Option(help: "Agent name, such as claude or codex.")
	var agent: String?

	@Option(help: "Agent session identifier.")
	var session: String?

	@Option(help: "SSH host the recipient can use to reach this machine. Defaults to OWL_SSH_HOST.")
	var sshHost: String?

	@Option(help: "SSH user. Defaults to OWL_SSH_USER, then USER.")
	var sshUser: String?

	@Option(help: "SSH port. Defaults to OWL_SSH_PORT, then 22.")
	var sshPort: Int?

	@Option(help: "tmux session to attach to. Defaults to OWL_TMUX_SESSION.")
	var tmuxSession: String?

	func ssh(environment: [String: String]) -> SSHContext? {
		var base = HookContext.ssh(from: environment)
		if let sshHost { base = base ?? SSHContext(host: sshHost, user: environment["USER"]) }
		guard var ssh = base else { return nil }
		if let sshHost { ssh.host = sshHost }
		if let sshUser { ssh.user = sshUser }
		if let sshPort { ssh.port = sshPort }
		if let tmuxSession { ssh.tmuxSession = tmuxSession }
		return ssh
	}

	func origin() -> NotificationOrigin {
		NotificationOrigin(
			machine: machine ?? String(ProcessInfo.processInfo.hostName.prefix { $0 != "." }),
			project: project,
			agent: agent,
			session: session
		)
	}
}
