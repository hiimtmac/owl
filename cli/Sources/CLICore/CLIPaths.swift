#if canImport(FoundationEssentials)
	package import FoundationEssentials
#else
	package import Foundation
#endif

/// Where the CLI keeps its node identity and settings, following the XDG base directories.
package struct CLIPaths: Sendable {
	/// Holds `node-state.json` (private keys, owner-only) and the session lock.
	package let dataDirectory: URL
	package let configFile: URL

	package init(
		stateDirectory: String? = nil,
		environment: [String: String] = ProcessInfo.processInfo.environment
	) {
		let home = FileManager.default.homeDirectoryForCurrentUser
		if let stateDirectory {
			self.dataDirectory = URL(fileURLWithPath: Self.expandingHome(stateDirectory), isDirectory: true)
		} else {
			let base =
				environment["XDG_DATA_HOME"].map { URL(fileURLWithPath: $0) } ?? home.appending(path: ".local/share")
			self.dataDirectory = base.appending(path: "owl", directoryHint: .isDirectory)
		}
		let configBase =
			environment["XDG_CONFIG_HOME"].map { URL(fileURLWithPath: $0) } ?? home.appending(path: ".config")
		self.configFile = configBase.appending(path: "owl/config.json")
	}

	package var identityFile: URL { dataDirectory.appending(path: "node-state.json") }
	package var enrollmentMarker: URL { dataDirectory.appending(path: "enrolled") }
	var lockFile: URL { dataDirectory.appending(path: "session.lockfile") }

	package var isEnrolled: Bool {
		FileManager.default.fileExists(atPath: enrollmentMarker.path)
			&& FileManager.default.fileExists(atPath: identityFile.path)
	}

	package func prepare() throws(any Error) {
		try FileManager.default.createDirectory(
			at: dataDirectory,
			withIntermediateDirectories: true,
			attributes: [.posixPermissions: 0o700]
		)
	}

	package func markEnrolled() throws(any Error) {
		try Data("authorized\n".utf8).write(to: enrollmentMarker, options: .atomic)
	}

	/// Forgets this machine's identity after logout.
	package func removeIdentity() throws(any Error) {
		for file in [enrollmentMarker, identityFile] where FileManager.default.fileExists(atPath: file.path) {
			try FileManager.default.removeItem(at: file)
		}
	}

	static func expandingHome(_ path: String) -> String {
		guard path == "~" || path.hasPrefix("~/") else { return path }
		let home = FileManager.default.homeDirectoryForCurrentUser
		return path == "~" ? home.path : home.appending(path: String(path.dropFirst(2))).path
	}
}
