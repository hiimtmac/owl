import ArgumentParser
#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif

/// The volume's layout: node identity, certificate cache and database each in their own
/// directory, so they can be inspected, backed up or reset independently.
struct StatePaths: Sendable {
	let identityFile: String
	let enrollmentMarker: String
	let certificateDirectory: String
	let databaseFile: String

	init(root: String) throws(any Error) {
		let root = URL(fileURLWithPath: root, isDirectory: true)
		let node = root.appending(path: "node", directoryHint: .isDirectory)
		let database = root.appending(path: "database", directoryHint: .isDirectory)
		let certificates = root.appending(path: "certificates", directoryHint: .isDirectory)
		for directory in [node, database] {
			try FileManager.default.createDirectory(
				at: directory,
				withIntermediateDirectories: true,
				attributes: [.posixPermissions: 0o700]
			)
		}
		identityFile = node.appending(path: "node-state.json").path
		enrollmentMarker = node.appending(path: "enrolled").path
		// ManagedCertificate creates this directory owner-only; its parent must exist.
		certificateDirectory = certificates.path
		databaseFile = database.appending(path: "owl.sqlite").path
	}

	var isEnrolled: Bool {
		FileManager.default.fileExists(atPath: enrollmentMarker) && FileManager.default.fileExists(atPath: identityFile)
	}

	/// Reads a mounted secret, trimming surrounding whitespace.
	static func secret(file: String) throws(any Error) -> String {
		let text = try String(contentsOfFile: file, encoding: .utf8)
		let trimmed = text.replacing(/^\s+|\s+$/, with: "")
		guard !trimmed.isEmpty else { throw ValidationError("\(file) is empty.") }
		return trimmed
	}
}
