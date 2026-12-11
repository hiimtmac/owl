import AsyncHTTPClient
#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import NIOCore
import NIOHTTP1
import OwlCore
import Synchronization
import Testing

@testable import CLICore

private final class AdvancingClock: Clock {
	typealias Instant = ContinuousClock.Instant
	private let instant = Mutex(ContinuousClock.now)
	var now: Instant { instant.withLock { $0 } }
	var minimumResolution: Duration { .nanoseconds(1) }

	func sleep(
		until deadline: Instant,
		tolerance: Duration?
	) async throws(any Error) {
		try Task.checkCancellation()
		instant.withLock { $0 = max($0, deadline) }
	}
}

private actor HTTPStub {
	private(set) var attempts = 0
	/// Bodies of `POST /notifications` requests, in order.
	private(set) var sent: [NotificationRequest] = []
	let throttle: Bool

	init(throttle: Bool) { self.throttle = throttle }

	func execute(_ request: HTTPClientRequest) async throws(any Error) -> HTTPClientResponse {
		attempts += 1
		if let body = request.body {
			var buffer = ByteBuffer()
			for try await var chunk in body { buffer.writeBuffer(&chunk) }
			try sent.append(OwlJSON.decoder().decode(NotificationRequest.self, from: Data(buffer.readableBytesView)))
		}
		if attempts == 1 {
			if throttle { return HTTPClientResponse(status: .tooManyRequests, headers: ["retry-after": "2"]) }
			throw HTTPClientError.remoteConnectionClosed
		}
		let accepted = NotificationAccepted(id: "accepted", acceptedAt: Date(), duplicate: false, installationCount: 1)
		return try HTTPClientResponse(body: .bytes(ByteBuffer(bytes: OwlJSON.encoder().encode(accepted))))
	}
}

/// Rejects payloads for any account but `current`, and answers `GET /me` with it.
private actor AccountStub {
	let current: String
	private(set) var accountLookups = 0
	private(set) var accounts: [String] = []

	init(current: String) { self.current = current }

	func execute(_ request: HTTPClientRequest) async throws(any Error) -> HTTPClientResponse {
		guard let body = request.body else {
			accountLookups += 1
			let account = Account(
				id: current,
				loginName: "t",
				displayName: "T",
				node: "n",
				actions: [.send],
				installations: []
			)
			return try HTTPClientResponse(body: .bytes(ByteBuffer(bytes: OwlJSON.encoder().encode(account))))
		}
		var buffer = ByteBuffer()
		for try await var chunk in body { buffer.writeBuffer(&chunk) }
		let sent = try OwlJSON.decoder().decode(NotificationRequest.self, from: Data(buffer.readableBytesView))
		accounts.append(sent.payload.owl.account)
		guard sent.payload.owl.account == current else {
			let error = APIError(error: "accountMismatch", message: "no")
			return try HTTPClientResponse(
				status: .forbidden,
				body: .bytes(ByteBuffer(bytes: OwlJSON.encoder().encode(error)))
			)
		}
		let accepted = NotificationAccepted(
			id: sent.payload.owl.id,
			acceptedAt: Date(),
			duplicate: false,
			installationCount: 1
		)
		return try HTTPClientResponse(body: .bytes(ByteBuffer(bytes: OwlJSON.encoder().encode(accepted))))
	}
}

@Suite("HTTP retry policy")
struct HTTPClientTests {
	static func draft(_ requestID: String) -> NotificationDraft {
		var draft = NotificationDraft(requestID: requestID)
		draft.body = "hello"
		return draft
	}

	@Test("Connection closures and throttling retry the identical request", arguments: [false, true])
	func retries(throttle: Bool) async throws(any Error) {
		let stub = HTTPStub(throttle: throttle)
		let clock = AdvancingClock()
		let started = clock.now
		let server = try #require(URL(string: "https://owl.example.ts.net"))
		let client = OwlClient(server: server) { try await stub.execute($0) }
		let result = try await client.notify(
			Self.draft("stable"),
			cachedAccount: "example.ts.net/1",
			deadline: started + .seconds(10),
			clock: clock
		)
		#expect(result.accepted.id == "accepted")
		#expect(result.account == "example.ts.net/1")
		#expect(await stub.attempts == 2)
		let sent = await stub.sent
		#expect(sent.count == 2)
		#expect(sent.first == sent.last, "retries reuse the request ID, notification ID and timestamp")
		#expect(sent.first?.requestID == "stable")
		#expect(sent.first?.payload.owl.server == "owl.example.ts.net")
		#expect(started.duration(to: clock.now) == (throttle ? .seconds(2) : .milliseconds(500)))
	}

	@Test("Without a cached account, the account is looked up first")
	func accountLookup() async throws(any Error) {
		let stub = AccountStub(current: "example.ts.net/1")
		let server = try #require(URL(string: "https://owl.example.ts.net"))
		let client = OwlClient(server: server) { try await stub.execute($0) }
		let clock = AdvancingClock()
		let result = try await client.notify(
			Self.draft("r"),
			cachedAccount: nil,
			deadline: clock.now + .seconds(10),
			clock: clock
		)
		#expect(result.account == "example.ts.net/1")
		#expect(await stub.accountLookups == 1)
	}

	@Test("A stale cached account is refreshed once, keeping the notification ID")
	func staleAccount() async throws(any Error) {
		let stub = AccountStub(current: "example.ts.net/2")
		let server = try #require(URL(string: "https://owl.example.ts.net"))
		let client = OwlClient(server: server) { try await stub.execute($0) }
		let clock = AdvancingClock()
		let result = try await client.notify(
			Self.draft("r"),
			cachedAccount: "example.ts.net/1",
			deadline: clock.now + .seconds(10),
			clock: clock
		)
		#expect(result.account == "example.ts.net/2")
		#expect(await stub.accounts == ["example.ts.net/1", "example.ts.net/2"])
		#expect(await stub.accountLookups == 1)
	}

	@Test("Permanent rejection does not retry")
	func rejection() async throws(any Error) {
		let server = try #require(URL(string: "https://owl.example.ts.net"))
		let client = OwlClient(server: server) { _ in HTTPClientResponse(status: .forbidden) }
		let clock = AdvancingClock()
		let started = clock.now
		await #expect(throws: CLIFailure.rejected(status: 403, nil)) {
			try await client.notify(
				Self.draft("r"),
				cachedAccount: "example.ts.net/1",
				deadline: started + .seconds(10),
				clock: clock
			)
		}
		#expect(clock.now == started)
	}
}
