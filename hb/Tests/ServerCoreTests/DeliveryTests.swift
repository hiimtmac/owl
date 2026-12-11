#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import APNSCore
import Logging
import OwlCore
import ServiceLifecycle
import SQLiteNIO
import Synchronization
import Testing

@testable import ServerCore

/// Answers each push with the next scripted outcome and records what it was asked to send.
final class ScriptedSender: PushSender {
	private let state: Mutex<(outcomes: [PushOutcome], sent: [Push])>

	init(_ outcomes: [PushOutcome]) {
		state = Mutex((outcomes, []))
	}

	var sent: [Push] { state.withLock { $0.sent } }

	func send(_ push: Push) async -> PushOutcome {
		state.withLock { state in
			state.sent.append(push)
			return state.outcomes.isEmpty ? .accepted(messageID: nil) : state.outcomes.removeFirst()
		}
	}
}

@Suite("APNs delivery")
struct DeliveryTests {
	static let owner = "example.ts.net/1"

	func withPrepared(
		_ outcomes: [PushOutcome],
		_ body: (Store, ScriptedSender, DeliveryService, String) async throws(any Error) -> Void
	) async throws(any Error) {
		try await withStore { store throws(any Error) in
			try await prepare(store, outcomes, body)
		}
	}

	func prepare(
		_ store: Store,
		_ outcomes: [PushOutcome],
		_ body: (Store, ScriptedSender, DeliveryService, String) async throws(any Error) -> Void
	) async throws(any Error) {
		_ = try await store.register(
			installation: UUID().uuidString.lowercased(),
			.init(token: String(repeating: "a", count: 64), provider: .apns, environment: .production),
			owner: Self.owner,
			node: "iphone",
			now: StoreTests.now
		)
		let accepted = try await store.accept(Fixtures.submission("r"), owner: Self.owner, now: StoreTests.now)
		let sender = ScriptedSender(outcomes)
		let service = DeliveryService(
			store: store,
			sender: sender,
			queue: DeliveryQueue(),
			logger: Logger(label: "test"),
			now: { StoreTests.now }
		)
		try await body(store, sender, service, accepted.id)
	}

	@Test("An accepted push relays the stored payload unchanged and deletes the content")
	func accepted() async throws(any Error) {
		try await withPrepared([.accepted(messageID: "apns-1")]) { store, sender, service, id throws(any Error) in
			try await service.drain()
			let push = try #require(sender.sent.first)
			let payload = try JSONDecoder().decode(APNSPayload.self, from: Data(push.payload.utf8))
			#expect(payload.owl.id == id)
			#expect(payload.owl.url == "https://example.com/pr/1")
			#expect(payload.aps.mutableContent)
			#expect(push.notificationID == id)
			#expect(push.environment == .production)
			#expect(push.pushType == .alert && push.priority == .immediate)
			#expect(try await store.counts() == .init(notifications: 0, deliveries: 0, receipts: 1))
		}
	}

	@Test("Temporary failures back off; repeated failures give up and delete the content")
	func retries() async throws(any Error) {
		let outcomes = Array(repeating: PushOutcome.retry(reason: "ServiceUnavailable"), count: 20)
		try await withPrepared(outcomes) { store, _, service, _ throws(any Error) in
			try await service.drain()
			#expect(try await store.counts().deliveries == 1)
			// Not due yet: the first retry waits five seconds.
			#expect(try await store.claimDueDeliveries(now: StoreTests.now, limit: 10).isEmpty)
			let due = try #require(try await store.nextDeliveryTime())
			#expect(due == StoreTests.now.addingTimeInterval(5))

			for attempt in 2...8 {
				let jobs = try await store.claimDueDeliveries(now: StoreTests.now.addingTimeInterval(3_600), limit: 10)
				#expect(jobs.map(\.attempts) == [attempt])
				for job in jobs { try await service.submit(job) }
			}
			#expect(try await store.counts() == .init(notifications: 0, deliveries: 0, receipts: 1))
		}
	}

	@Test("An expired delivery fails without contacting APNs")
	func expiry() async throws(any Error) {
		try await withStore { store throws(any Error) in
			_ = try await store.register(
				installation: Fixtures.id(),
				.init(token: Fixtures.token("a"), provider: .apns, environment: .production),
				owner: Self.owner,
				node: "iphone",
				now: StoreTests.now
			)
			_ = try await store.accept(
				Fixtures.submission("short", expiresAt: StoreTests.now.addingTimeInterval(1)),
				owner: Self.owner,
				now: StoreTests.now
			)
			let sender = ScriptedSender([])
			let service = DeliveryService(
				store: store,
				sender: sender,
				queue: DeliveryQueue(),
				logger: Logger(label: "test"),
				now: { StoreTests.now.addingTimeInterval(2) }
			)
			try await service.drain()
			#expect(sender.sent.isEmpty)
			#expect(try await store.counts() == .init(notifications: 0, deliveries: 0, receipts: 1))
		}
	}

	@Test("An invalid token fails the delivery and deletes the installation")
	func unregistered() async throws(any Error) {
		try await withPrepared([.rejected(reason: "Unregistered", retireToken: true)]) {
			store,
			_,
			service,
			_ throws(any Error) in
			try await service.drain()
			#expect(try await store.installations(owner: Self.owner).isEmpty)
			#expect(try await store.counts() == .init(notifications: 0, deliveries: 0, receipts: 1))
			// Later notifications skip the deleted installation.
			let next = try await store.accept(Fixtures.submission("r2"), owner: Self.owner, now: StoreTests.now)
			#expect(next.installationCount == 0)
		}
	}

	@Test("Relayed requests carry the payload bytes and delivery headers")
	func relayRequest() throws(any Error) {
		let payload = try Fixtures.payload().encoded()
		let push = Push(
			token: "token",
			provider: .apns,
			environment: .production,
			notificationID: "n",
			payload: String(decoding: payload, as: UTF8.self),
			pushType: .background,
			priority: .normal,
			collapseID: "build",
			expiresAt: Date(timeIntervalSince1970: 1_800_000_000)
		)
		let request = try APNSPushSender.request(for: push, topic: "example.owl")
		#expect(try APNSPayload.encoder().encode(request.message) == payload)
		#expect(request.headers["apns-push-type"] == "background")
		#expect(request.headers["apns-priority"] == "5")
		#expect(request.headers["apns-collapse-id"] == "build")
		#expect(request.headers["apns-expiration"] == "1800000000")
		#expect(request.headers["apns-topic"] == "example.owl")
	}

	@Test("APNs reasons are classified")
	func classification() {
		#expect(
			APNSPushSender.outcome(status: 410, reason: "Unregistered")
				== .rejected(reason: "Unregistered", retireToken: true)
		)
		#expect(
			APNSPushSender.outcome(status: 400, reason: "BadDeviceToken")
				== .rejected(reason: "BadDeviceToken", retireToken: true)
		)
		#expect(APNSPushSender.outcome(status: 429, reason: "TooManyRequests") == .retry(reason: "TooManyRequests"))
		#expect(APNSPushSender.outcome(status: 503, reason: nil) == .retry(reason: "HTTP 503"))
		#expect(
			APNSPushSender.outcome(status: 413, reason: "PayloadTooLarge")
				== .rejected(reason: "PayloadTooLarge", retireToken: false)
		)
	}

	@Test("A database failure terminates the dispatcher so submissions can recover on restart")
	func recordingFailure() async throws(any Error) {
		try await withPrepared([]) { store, _, service, _ throws(any Error) in
			let connection = await store.connection
			_ = try await connection.query(
				"CREATE TRIGGER fail_record BEFORE DELETE ON deliveries BEGIN SELECT RAISE(ABORT, 'record failure'); END"
			)
			await #expect(throws: (any Error).self) { try await service.run() }
		}
	}

	@Test("Graceful shutdown ends the dispatcher without an error")
	func gracefulShutdown() async throws(any Error) {
		try await withPrepared([]) { _, sender, service, _ throws(any Error) in
			let group = ServiceGroup(services: [service], logger: Logger(label: "test"))
			try await withThrowingTaskGroup(of: Void.self) { tasks in
				tasks.addTask { try await group.run() }
				// Let the first pass submit the pending delivery, then shut down.
				while sender.sent.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
				await group.triggerGracefulShutdown()
				try await tasks.waitForAll()
			}
		}
	}
}
