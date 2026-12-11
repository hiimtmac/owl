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

import Logging
import SystemPackage

/// An advisory file lock owned by the open descriptor, automatically released on process exit.
/// The file is never removed: replacing its inode would let two processes hold different locks.
struct SessionLock: Sendable {
	let file: URL
	var logger: Logger = .current

	func withLock<Value: Sendable>(
		until deadline: ContinuousClock.Instant,
		operation: () async throws(any Error) -> Value
	) async throws(any Error) -> Value {
		try await withLock(until: deadline, clock: ContinuousClock(), operation: operation)
	}

	func withLock<C: Clock<Duration>, Value: Sendable>(
		until deadline: C.Instant,
		clock: C,
		operation: () async throws(any Error) -> Value
	) async throws(any Error) -> Value {
		let handle = try FileDescriptor.open(
			FilePath(file.path),
			.readWrite,
			options: [.create, .closeOnExec],
			permissions: [.ownerRead, .ownerWrite]
		)
		defer {
			do { try handle.close() } catch {
				logger.info("Session lock close failed", metadata: ["error": "\(error)"])
			}
		}
		while true {
			try Task.checkCancellation()
			guard clock.now < deadline else { throw CLIFailure.busy }
			if flock(handle.rawValue, LOCK_EX | LOCK_NB) == 0 { break }
			let failure = errno
			guard failure == EWOULDBLOCK || failure == EAGAIN || failure == EINTR else {
				throw Errno(rawValue: failure)
			}
			try await clock.sleep(for: .milliseconds(100))
		}
		return try await operation()
	}
}
