#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import Hummingbird
import HummingbirdTesting
import Logging
import NIOCore
import OwlCore
import Testing

@testable import ServerCore

/// Identifies the caller from an `x-test-peer` header, standing in for the node's `whoIs`.
struct HeaderPeerResolver: PeerResolver {
	let peers: [String: PeerSnapshot]

	func peer(
		for request: Request,
		context: OwlRequestContext
	) async throws(any Error) -> PeerSnapshot? {
		request.headers[.init("x-test-peer")!].flatMap { peers[$0] }
	}
}

@Suite("HTTP API")
struct RouteTests {
	static let capability = AuthorizerTests.capability
	static let all = #"{"actions":["register","send"],"recipient":"self"}"#
	static let peers: [String: PeerSnapshot] = [
		"taylor-phone": AuthorizerTests.peer([all], user: 1),
		"taylor-cli": AuthorizerTests.peer([#"{"actions":["send"],"recipient":"self"}"#], user: 1),
		"morgan-phone": AuthorizerTests.peer([all], user: 2),
		"ci": AuthorizerTests.peer([all], tags: ["tag:ci"], user: 3),
	]

	func withApp(
		fcmEnabled: Bool = false,
		_ body: @Sendable (any TestClientProtocol) async throws(any Error) -> Void
	) async throws(any Error) {
		try await withStore { store throws(any Error) in
			let routes = OwlRoutes(
				store: store,
				queue: DeliveryQueue(),
				resolver: HeaderPeerResolver(peers: Self.peers),
				authorizer: Authorizer(capability: Self.capability, tailnet: "example.ts.net"),
				fcmEnabled: fcmEnabled
			)
			try await Application(router: routes.router()).test(.live, body)
		}
	}

	static func json(_ value: some Encodable) throws(any Error) -> ByteBuffer {
		try ByteBuffer(bytes: OwlJSON.encoder().encode(value))
	}

	static func decode<T: Decodable>(
		_ type: T.Type,
		_ response: TestResponse
	) throws(any Error) -> T {
		try OwlJSON.decoder().decode(T.self, from: Data(response.body.readableBytesView))
	}

	static func call(
		_ client: some TestClientProtocol,
		_ method: HTTPRequest.Method,
		_ uri: String,
		as peer: String?,
		body: ByteBuffer? = nil
	) async throws(any Error) -> TestResponse {
		var headers = HTTPFields()
		if let peer { headers[.init("x-test-peer")!] = peer }
		return try await client.execute(uri: uri, method: method, headers: headers, body: body)
	}

	@Test("Unknown and tagged callers are refused; health is open")
	func refusals() async throws(any Error) {
		try await withApp { client in
			#expect(try await Self.call(client, .get, "/health", as: nil).status == .ok)
			#expect(try await Self.call(client, .get, "/me", as: nil).status == .forbidden)
			let tagged = try await Self.call(client, .get, "/me", as: "ci")
			#expect(tagged.status == .forbidden)
			#expect(try Self.decode(APIError.self, tagged).error == "forbidden")
		}
	}

	static func register(
		_ client: some TestClientProtocol,
		_ phone: String,
		as peer: String
	) async throws(any Error) -> TestResponse {
		try await call(
			client,
			.put,
			"/installations/\(phone)",
			as: peer,
			body: json(
				InstallationRegistration(
					token: String(repeating: "ab", count: 32),
					provider: .apns,
					environment: .development
				)
			)
		)
	}

	static func send(
		_ client: some TestClientProtocol,
		_ request: NotificationRequest,
		as peer: String
	) async throws(any Error) -> TestResponse {
		try await call(client, .post, "/notifications", as: peer, body: json(request))
	}

	@Test("Register, notify and deduplicate as one user; history endpoints are gone")
	func flow() async throws(any Error) {
		try await withApp { client in
			let phone = UUID().uuidString
			let put = try await Self.register(client, phone, as: "taylor-phone")
			#expect(put.status == .ok)
			#expect(try Self.decode(Installation.self, put).id == phone.lowercased())

			let me = try await Self.decode(Account.self, Self.call(client, .get, "/me", as: "taylor-cli"))
			#expect(me.id == Fixtures.taylor)
			#expect(me.actions == [.send])

			// The CLI may send but not register.
			#expect(try await Self.register(client, phone, as: "taylor-cli").status == .forbidden)

			let request = Fixtures.request("req-1")
			let sent = try await Self.send(client, request, as: "taylor-cli")
			#expect(sent.status == .accepted)
			let accepted = try Self.decode(NotificationAccepted.self, sent)
			#expect(accepted.id == request.payload.owl.id)
			#expect(accepted.installationCount == 1)
			let retried = try await Self.send(client, request, as: "taylor-cli")
			#expect(retried.status == .ok)
			#expect(
				try Self.decode(NotificationAccepted.self, retried)
					== NotificationAccepted(
						id: accepted.id,
						acceptedAt: accepted.acceptedAt,
						duplicate: true,
						installationCount: 1
					)
			)
			for path in ["/notifications", "/notifications/\(accepted.id)"] {
				#expect(try await Self.call(client, .get, path, as: "taylor-phone").status == .notFound)
			}
		}
	}

	@Test("Registration requires an explicit provider and the matching fields")
	func providerValidation() async throws(any Error) {
		try await withApp { client in
			let path = "/installations/\(Fixtures.id())"
			for json in [
				#"{"token":"AbC:def"}"#,
				#"{"provider":"unknown","token":"AbC:def"}"#,
				#"{"provider":"apns","token":"0123456789abcdef0123456789abcdef"}"#,
				#"{"provider":"fcm","token":"AbC:def","environment":"development"}"#,
			] {
				let response = try await Self.call(
					client,
					.put,
					path,
					as: "taylor-phone",
					body: ByteBuffer(string: json)
				)
				#expect(response.status == .badRequest)
			}
			let response = try await Self.call(
				client,
				.put,
				path,
				as: "taylor-phone",
				body: ByteBuffer(string: #"{"provider":"fcm","token":"AbC:def"}"#)
			)
			#expect(response.status == .badRequest)
			#expect(try Self.decode(APIError.self, response).message == "FCM registration is disabled on this server.")
		}
	}

	@Test("One HTTP notification fans out to both providers")
	func mixedProviders() async throws(any Error) {
		try await withStore { store throws(any Error) in
			let queue = DeliveryQueue()
			let routes = OwlRoutes(
				store: store,
				queue: queue,
				resolver: HeaderPeerResolver(peers: Self.peers),
				authorizer: Authorizer(capability: Self.capability, tailnet: "example.ts.net"),
				fcmEnabled: true,
				now: { StoreTests.now }
			)
			try await Application(router: routes.router()).test(.live) { client in
				let apns = try await Self.register(client, Fixtures.id(), as: "taylor-phone")
				#expect(try Self.decode(Installation.self, apns).provider == .apns)
				// The same bytes can belong to different providers.
				let token = String(repeating: "ab", count: 32)
				let fcm = try await Self.call(
					client,
					.put,
					"/installations/\(Fixtures.id())",
					as: "taylor-phone",
					body: Self.json(InstallationRegistration(token: token, provider: .fcm))
				)
				let installation = try Self.decode(Installation.self, fcm)
				#expect(installation.provider == .fcm && installation.environment == nil)
				let result = try await Self.send(client, Fixtures.request("mixed"), as: "taylor-cli")
				#expect(try Self.decode(NotificationAccepted.self, result).installationCount == 2)

				let apple = ScriptedSender([])
				let google = ScriptedSender([.retry(reason: "UNAVAILABLE", minimumDelay: 120)])
				let service = DeliveryService(
					store: store,
					sender: ProviderPushSender(apns: apple, fcm: google),
					queue: queue,
					logger: Logger(label: "test"),
					now: { StoreTests.now }
				)
				try await service.drain()
				#expect(apple.sent.map(\.provider) == [.apns])
				#expect(google.sent.map(\.provider) == [.fcm])
				#expect(try await store.nextDeliveryTime() == StoreTests.now.addingTimeInterval(120))
			}
		}
	}

	@Test("installationIDs limits delivery to the named installations; omitting it broadcasts")
	func targeting() async throws(any Error) {
		try await withStore { store throws(any Error) in
			let queue = DeliveryQueue()
			let routes = OwlRoutes(
				store: store,
				queue: queue,
				resolver: HeaderPeerResolver(peers: Self.peers),
				authorizer: Authorizer(capability: Self.capability, tailnet: "example.ts.net"),
				now: { StoreTests.now }
			)
			try await Application(router: routes.router()).test(.live) { client in
				func register(_ token: String, as peer: String) async throws(any Error) -> String {
					let id = Fixtures.id()
					let response = try await Self.call(
						client,
						.put,
						"/installations/\(id)",
						as: peer,
						body: Self.json(
							InstallationRegistration(
								token: String(repeating: token, count: 32),
								provider: .apns,
								environment: .development
							)
						)
					)
					#expect(response.status == .ok)
					return id
				}
				let phone = try await register("aa", as: "taylor-phone")
				_ = try await register("bb", as: "taylor-phone")
				let morgans = try await register("cc", as: "morgan-phone")
				let sender = ScriptedSender([])
				let service = DeliveryService(
					store: store,
					sender: sender,
					queue: queue,
					logger: Logger(label: "test"),
					now: { StoreTests.now }
				)

				// One named installation, in any case, receives the only delivery.
				var targeted = Fixtures.request("one")
				targeted.installationIDs = [phone.uppercased()]
				let one = try await Self.send(client, targeted, as: "taylor-cli")
				#expect(one.status == .accepted)
				#expect(try Self.decode(NotificationAccepted.self, one).installationCount == 1)
				try await service.drain()
				#expect(sender.sent.map(\.token) == [String(repeating: "aa", count: 32)])

				// Without installationIDs, as the CLI sends, every installation of the caller receives it.
				let all = try await Self.send(client, Fixtures.request("all"), as: "taylor-cli")
				#expect(try Self.decode(NotificationAccepted.self, all).installationCount == 2)
				try await service.drain()
				#expect(sender.sent.count == 3)
				#expect(Set(sender.sent.dropFirst().map(\.token)).count == 2)
				#expect(try await store.counts().deliveries == 0)

				// Invalid targets are rejected before anything is queued.
				let before = try await store.counts()
				let cases: [(ids: [String], error: String)] = [
					([], "invalidRequest"),
					(["not-a-uuid"], "invalidRequest"),
					([phone, phone.uppercased()], "invalidRequest"),
					([Fixtures.id()], "unknownInstallation"),
					([morgans], "unknownInstallation"),
					([phone, morgans], "unknownInstallation"),
				]
				for (index, invalid) in cases.enumerated() {
					var request = Fixtures.request("bad-\(index)")
					request.installationIDs = invalid.ids
					let response = try await Self.send(client, request, as: "taylor-cli")
					#expect(response.status == .badRequest)
					#expect(try Self.decode(APIError.self, response).error == invalid.error)
				}
				#expect(try await store.counts() == before)
				// A rejected request ID was never accepted, so it can be sent again with valid targets.
				var retried = Fixtures.request("bad-4")
				retried.installationIDs = [phone]
				#expect(try await Self.send(client, retried, as: "taylor-cli").status == .accepted)
			}
		}
	}

	@Test("A payload must name the caller's own account and this server")
	func isolation() async throws(any Error) {
		try await withApp { client in
			let phone = UUID().uuidString
			#expect(try await Self.register(client, phone, as: "taylor-phone").status == .ok)
			// Morgan cannot address Taylor's phones by naming Taylor's account.
			let forged = try await Self.send(
				client,
				Fixtures.request("x", account: Fixtures.taylor),
				as: "morgan-phone"
			)
			#expect(forged.status == .forbidden)
			#expect(try Self.decode(APIError.self, forged).error == "accountMismatch")
			// Morgan's own notification fans out to Morgan's installations only: none.
			let own = try await Self.decode(
				NotificationAccepted.self,
				Self.send(client, Fixtures.request("x", account: Fixtures.morgan), as: "morgan-phone")
			)
			#expect(own.installationCount == 0)
			var otherServer = Fixtures.request("y")
			otherServer.payload.owl.server = "owl.other.ts.net"
			let mismatch = try await Self.send(client, otherServer, as: "taylor-cli")
			#expect(mismatch.status == .forbidden)
			#expect(try Self.decode(APIError.self, mismatch).error == "serverMismatch")
			#expect(
				try await Self.call(client, .delete, "/installations/\(phone)", as: "morgan-phone").status == .notFound
			)
			#expect(
				try await Self.call(client, .delete, "/installations/\(phone)", as: "taylor-phone").status == .noContent
			)
		}
	}

	@Test("Malformed requests are rejected with JSON errors that name the field")
	func validation() async throws(any Error) {
		try await withApp { client in
			let badID = try await Self.call(
				client,
				.put,
				"/installations/phone",
				as: "taylor-phone",
				body: Self.json(
					InstallationRegistration(
						token: String(repeating: "ab", count: 32),
						provider: .apns,
						environment: .development
					)
				)
			)
			#expect(badID.status == .badRequest)
			let notJSON = try await Self.call(
				client,
				.post,
				"/notifications",
				as: "taylor-phone",
				body: ByteBuffer(string: "hi")
			)
			#expect(notJSON.status == .badRequest)
			#expect(try Self.decode(APIError.self, notJSON).error == "invalidRequest")

			var badURL = Fixtures.request("u")
			badURL.payload.owl.url = "javascript:alert(1)"
			#expect(try await Self.send(client, badURL, as: "taylor-cli").status == .badRequest)

			var oversized = Fixtures.request("big")
			oversized.payload.custom["blob"] = .string(String(repeating: "x", count: 4_000))
			let big = try await Self.send(client, oversized, as: "taylor-cli")
			#expect(big.status == .badRequest)
			#expect(try Self.decode(APIError.self, big).message.contains("4096"))

			let owl = try String(decoding: OwlJSON.encoder().encode(Fixtures.payload().owl), as: UTF8.self)
			let unsupported = try await Self.call(
				client,
				.post,
				"/notifications",
				as: "taylor-cli",
				body: ByteBuffer(
					string: #"{"requestID":"z","payload":{"aps":{"alert":"hi","event":"update"},"owl":\#(owl)}}"#
				)
			)
			#expect(unsupported.status == .badRequest)
			let message = try Self.decode(APIError.self, unsupported).message
			#expect(message.contains("event"))
			#expect(!message.contains("hi"))
		}
	}

	@Test("Unknown routes and unsupported methods keep Hummingbird's 404 status")
	func unknownRoutes() async throws(any Error) {
		try await withApp { client in
			for (method, path) in [(HTTPRequest.Method.get, "/missing"), (.post, "/me")] {
				let response = try await Self.call(client, method, path, as: "taylor-phone")
				#expect(response.status == .notFound)
				#expect(try Self.decode(APIError.self, response).error == "notFound")
			}
		}
	}

	@Test("The context upload limit produces a JSON 413 response")
	func uploadLimit() async throws(any Error) {
		try await withApp { client in
			let response = try await Self.call(
				client,
				.post,
				"/notifications",
				as: "taylor-cli",
				body: ByteBuffer(string: String(repeating: "x", count: 65_537))
			)
			#expect(response.status == .contentTooLarge)
			#expect(try Self.decode(APIError.self, response).error == "payloadTooLarge")
		}
	}
}
