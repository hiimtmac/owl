#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import FCM
import OwlCore
import Testing

@testable import ServerCore

struct FCMPushSenderTests {
	@Test func dataMessageAndSizeBoundary() throws {
		let now = StoreTests.now
		let payload = Fixtures.request("fcm").payload
		var push = Push(
			token: "CaseSensitive:Token",
			provider: .fcm,
			environment: nil,
			notificationID: payload.owl.id,
			payload: String(decoding: try payload.encoded(), as: UTF8.self),
			pushType: .alert,
			priority: .immediate,
			collapseID: "build",
			expiresAt: now.addingTimeInterval(42.9)
		)
		let message = try #require(try FCMPushSender.message(for: push, now: now))
		let encoded = try JSONEncoder().encode(message)
		let decoded = try JSONDecoder().decode(Message.self, from: encoded)
		#expect(decoded.token == push.token)
		#expect(decoded.data == ["payload": push.payload])
		#expect(decoded.android == ["ttl": "42s", "priority": "HIGH", "collapseKey": "build"])
		#expect(try FCMPushSender.message(for: push, now: push.expiresAt) == nil)

		var large = payload
		large.custom["padding"] = .string("")
		let size = try large.encoded().count
		large.custom["padding"] = .string(String(repeating: "a", count: APNSPayload.maximumSize - size))
		let bytes = try large.encoded()
		#expect(bytes.count == APNSPayload.maximumSize)
		push.payload = String(decoding: bytes, as: UTF8.self)
		#expect(try FCMPushSender.message(for: push, now: now) == nil)
	}

	@Test func providerOutcomes() throws {
		let now = try Date.ISO8601FormatStyle().parse("2015-10-21T07:27:00Z")
		#expect(
			FCMPushSender.outcome(
				status: 404,
				googleStatus: "NOT_FOUND",
				code: "UNREGISTERED",
				retryAfter: nil,
				now: now
			)
				== .rejected(reason: "UNREGISTERED", retireToken: true)
		)
		#expect(
			FCMPushSender.outcome(status: 404, googleStatus: "NOT_FOUND", code: nil, retryAfter: nil, now: now)
				== .rejected(reason: "NOT_FOUND", retireToken: false)
		)
		#expect(
			FCMPushSender.outcome(
				status: 503,
				googleStatus: "UNAVAILABLE",
				code: nil,
				retryAfter: "Wed, 21 Oct 2015 07:28:00 GMT",
				now: now
			) == .retry(reason: "UNAVAILABLE", minimumDelay: 60)
		)
		#expect(
			FCMPushSender.outcome(status: 429, googleStatus: nil, code: nil, retryAfter: "90", now: now)
				== .retry(reason: "HTTP 429", minimumDelay: 90)
		)
	}

	private struct Message: Decodable {
		let token: String
		let data: [String: String]
		let android: [String: String]
	}
}
