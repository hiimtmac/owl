#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
#if canImport(Darwin)
	import Darwin
#elseif canImport(Glibc)
	import Glibc
#elseif canImport(Musl)
	import Musl
#endif

import Subprocess
// Subprocess's FilePath comes from the SDK's System on Apple platforms, swift-system elsewhere.
#if canImport(System)
	import System
#else
	import SystemPackage
#endif
import Logging

enum StandardInput {
	/// Everything on standard input, or an empty string when it is a terminal, so a forgotten
	/// message fails instead of waiting for typing.
	static func readAll() -> String {
		guard isatty(STDIN_FILENO) == 0 else { return "" }
		var input = ""
		while let line = readLine(strippingNewline: false) { input += line }
		return input
	}
}

enum Browser {
	/// Opens `url` with the desktop's browser where one is likely to exist. A remote shell has
	/// none, so the printed link is the primary path; failures here are silent.
	static func open(_ url: String) async {
		#if os(macOS)
			let tool = "/usr/bin/open"
		#else
			let environment = ProcessInfo.processInfo.environment
			guard environment["DISPLAY"] != nil || environment["WAYLAND_DISPLAY"] != nil else { return }
			let tool = "/usr/bin/xdg-open"
		#endif
		guard FileManager.default.isExecutableFile(atPath: tool) else { return }
		do {
			_ = try await Subprocess::run(
				.path(.init(tool)),
				arguments: [url],
				output: .discarded,
				error: .discarded
			)
		} catch {
			// The login link has already been printed; browser launch is best effort.
			Logger.current.debug("Could not open login browser", metadata: ["error": "\(error)"])
		}
	}
}

/// Preserve the original command failure if standard error itself is unavailable.
enum StandardError {
	static func write(_ message: String) {
		do { _ = try FileDescriptor.standardError.writeAll(message.utf8) } catch {
			// No diagnostic destination remains; the command still returns its original exit code.
		}
	}
}
