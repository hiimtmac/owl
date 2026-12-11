import Logging
@testable import ServerCore

/// Runs `body` with a fresh in-memory database and closes it, as SQLiteNIO requires.
func withStore<Value>(_ body: (Store) async throws(any Error) -> Value) async throws(any Error) -> Value {
	let store = try await Store.inMemory()
	do {
		let value = try await body(store)
		try await store.close()
		return value
	} catch {
		do { try await store.close() } catch {
			Logger.current.info("Test database cleanup failed", metadata: ["error": "\(error)"])
		}
		throw error
	}
}

#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import OwlCore

enum Fixtures {
	static let taylor = "example.ts.net/1"
	static let morgan = "example.ts.net/2"
	static let server = "localhost"
	static let now = Date(timeIntervalSince1970: 1_800_000_000)

	static func token(_ byte: String) -> String { String(repeating: byte, count: 64) }
	static func id() -> String { UUID().uuidString.lowercased() }

	static func payload(
		id: String = Fixtures.id(),
		account: String = taylor,
		body: String = "Review the migration"
	) -> APNSPayload {
		.alert(
			title: "Claude needs you",
			body: body,
			owl: OwlMetadata(
				id: id,
				sentAt: now,
				account: account,
				server: server,
				url: "https://example.com/pr/1",
				origin: .init(machine: "build", project: "api")
			)
		)
	}

	static func request(_ requestID: String, account: String = taylor, body: String = "Review") -> NotificationRequest {
		NotificationRequest(requestID: requestID, payload: payload(account: account, body: body))
	}

	static func submission(
		_ requestID: String,
		id: String = Fixtures.id(),
		body: String = "Review",
		expiresAt: Date = now.addingTimeInterval(86_400)
	) throws(any Error) -> Store.Submission {
		try Store.Submission(
			requestID: requestID,
			notificationID: id,
			payload: String(decoding: payload(id: id, body: body).encoded(), as: UTF8.self),
			pushType: .alert,
			priority: .immediate,
			collapseID: nil,
			expiresAt: expiresAt
		)
	}
}
