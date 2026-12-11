package import OwlCore

/// Facts about the machine a hook runs on, from the environment.
package struct HookContext: Sendable {
	package var requestID: String
	package var machine: String?
	package var workingDirectory: String?
	package var ssh: SSHContext?

	package init(
		requestID: String,
		machine: String?,
		workingDirectory: String?,
		ssh: SSHContext?
	) {
		self.requestID = requestID
		self.machine = machine
		self.workingDirectory = workingDirectory
		self.ssh = ssh
	}

	/// Reads `OWL_SSH_HOST`, `OWL_SSH_USER`, `OWL_SSH_PORT` and `OWL_TMUX_SESSION`. Without
	/// `OWL_SSH_HOST` no SSH context is sent, because this machine's reachable name is unknown.
	package static func ssh(from environment: [String: String]) -> SSHContext? {
		guard
			let host = environment["OWL_SSH_HOST"],
			!host.isEmpty
		else { return nil }
		return SSHContext(
			host: host,
			user: environment["OWL_SSH_USER"] ?? environment["USER"],
			port: environment["OWL_SSH_PORT"].flatMap(Int.init) ?? 22,
			tmuxSession: environment["OWL_TMUX_SESSION"].flatMap { $0.isEmpty ? nil : $0 }
		)
	}
}
