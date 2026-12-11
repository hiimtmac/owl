import Foundation
import OwlCore
import OwlHistory
import Testing
import UserNotifications

@Suite("Local history")
struct HistoryStoreTests {
	static let scope = HistoryScope(server: "owl.example.ts.net", account: "example.ts.net/1")
	static let now = Date(timeIntervalSince1970: 1_800_000_000)

	static func incoming(
		_ id: String,
		account: String = "example.ts.net/1",
		server: String = "OWL.example.ts.net",
		sentAt: Date = now
	) -> IncomingNotification {
		IncomingNotification(
			title: "Claude needs you",
			subtitle: "",
			body: "Review",
			owl: OwlMetadata(
				id: id,
				sentAt: sentAt,
				account: account,
				server: server,
				url: "https://example.com/pr/1",
				origin: NotificationOrigin(machine: "build", project: "api", agent: "claude"),
				ssh: SSHContext(host: "build.example.ts.net", user: "taylor", port: 2222, tmuxSession: "agent")
			)
		)
	}

	func withStoreFile(_ body: (URL) async throws -> Void) async throws {
		let directory = FileManager.default.temporaryDirectory.appending(path: "owl-history-\(UUID().uuidString)")
		defer { try? FileManager.default.removeItem(at: directory) }
		try await body(directory.appending(path: "History.store"))
	}

	@Test("Payload userInfo parses into an entry with its URL, origin and SSH context")
	func ingestion() async throws {
		try await withStoreFile { url in
			let payload = APNSPayload.alert(title: "t", body: "b", owl: Self.incoming("n-1").owl)
			let object = try JSONSerialization.jsonObject(with: payload.encoded()) as? [String: Any] ?? [:]
			let userInfo = Dictionary(uniqueKeysWithValues: object.map { (AnyHashable($0.key), $0.value) })
			let json = try #require(IncomingNotification.json(userInfo: userInfo))
			let incoming = try #require(IncomingNotification(title: "t", subtitle: nil, body: "b", userInfo: json))
			let store = try HistoryStore.open(url: url)
			#expect(
				try await store.save(incoming, scope: Self.scope, source: .serviceExtension, now: Self.now) == .saved
			)
			let entry = try #require(try await store.entry(id: "n-1", scope: Self.scope))
			#expect(entry.url == "https://example.com/pr/1")
			#expect(entry.origin?.project == "api")
			#expect(
				entry.ssh == SSHContext(host: "build.example.ts.net", user: "taylor", port: 2222, tmuxSession: "agent")
			)
			#expect(entry.source == .serviceExtension)
			#expect(entry.subtitle == nil)
			#expect(
				IncomingNotification(title: nil, subtitle: nil, body: nil, userInfo: Data(#"{"aps":{}}"#.utf8)) == nil
			)
		}
	}

	@Test("A notification saved twice, or by two processes, is stored once")
	func deduplication() async throws {
		try await withStoreFile { url in
			// Two containers on one file stand in for the app and its extension.
			let app = try HistoryStore.open(url: url)
			let serviceExtension = try HistoryStore.open(url: url)
			#expect(
				try await serviceExtension.save(Self.incoming("n"), scope: Self.scope, source: .serviceExtension)
					== .saved
			)
			#expect(try await app.save(Self.incoming("n"), scope: Self.scope, source: .app) == .duplicate)
			async let first = app.save(Self.incoming("m"), scope: Self.scope, source: .tap)
			async let second = serviceExtension.save(Self.incoming("m"), scope: Self.scope, source: .serviceExtension)
			_ = try await (first, second)
			#expect(try await app.entries(scope: Self.scope).map(\.id).sorted() == ["m", "n"])
			#expect(try await app.entry(id: "n", scope: Self.scope)?.source == .serviceExtension, "the first save wins")
		}
	}

	@Test("Pushes for another account or server, or with no sign-in, are not saved")
	func isolation() async throws {
		try await withStoreFile { url in
			let store = try HistoryStore.open(url: url)
			#expect(
				try await store.save(Self.incoming("a", account: "example.ts.net/2"), scope: Self.scope, source: .app)
					== .otherScope
			)
			#expect(
				try await store.save(Self.incoming("b", server: "owl.other.ts.net"), scope: Self.scope, source: .app)
					== .otherScope
			)
			#expect(try await store.save(Self.incoming("c"), scope: nil, source: .app) == .otherScope)
			#expect(try await store.entries(scope: Self.scope).isEmpty)
		}
	}

	@Test("Sign-out removes the previous scope, including a late save")
	func signOut() async throws {
		try await withStoreFile { url in
			let store = try HistoryStore.open(url: url)
			let next = HistoryScope(server: "owl.example.ts.net", account: "example.ts.net/2")
			_ = try await store.save(Self.incoming("old"), scope: Self.scope, source: .app)
			_ = try await store.save(Self.incoming("new", account: next.account), scope: next, source: .app)
			try await store.deleteAll(except: next)
			#expect(try await store.entries(scope: Self.scope).isEmpty)
			#expect(try await store.entries(scope: next).map(\.id) == ["new"])
			try await store.deleteAll(except: nil)
			#expect(try await store.entries(scope: next).isEmpty)
		}
	}

	@Test("Entries are newest first; deletion and retention bound the history")
	func retention() async throws {
		try await withStoreFile { url in
			let store = try HistoryStore.open(url: url)
			for index in 0..<6 {
				_ = try await store.save(
					Self.incoming("n\(index)", sentAt: Self.now.addingTimeInterval(Double(index))),
					scope: Self.scope,
					source: .app,
					now: Self.now.addingTimeInterval(Double(index) * 86_400)
				)
			}
			#expect(try await store.entries(scope: Self.scope).map(\.id) == ["n5", "n4", "n3", "n2", "n1", "n0"])
			try await store.delete(id: "n3", scope: Self.scope)
			var policy = RetentionPolicy()
			policy.maximumCount = 3
			policy.maximumAge = 4.5 * 86_400
			try await store.prune(scope: Self.scope, policy: policy, now: Self.now.addingTimeInterval(5 * 86_400))
			// n0 is older than the maximum age; of the rest, the three newest remain.
			#expect(try await store.entries(scope: Self.scope).map(\.id) == ["n5", "n4", "n2"])
		}
	}

	@Test("The current scope persists in shared defaults")
	func scopeStore() throws {
		let suite = "owl-history-tests-\(UUID().uuidString)"
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let scopes = HistoryScopeStore(suiteName: suite)
		#expect(scopes.current == nil)
		scopes.current = Self.scope
		#expect(HistoryScopeStore(suiteName: suite).current == Self.scope)
		scopes.current = nil
		#expect(scopes.current == nil)
	}

	@Test("Quiet persists in shared defaults")
	func quietPreference() throws {
		let suite = "owl-history-tests-\(UUID().uuidString)"
		let defaults = try #require(UserDefaults(suiteName: suite))
		defer { defaults.removePersistentDomain(forName: suite) }
		let preferences = DeliveryPreferences(suiteName: suite)
		#expect(!preferences.quiet)
		preferences.quiet = true
		#expect(DeliveryPreferences(suiteName: suite).quiet)
	}

	@Test("The badge counts Owl notifications that were not made quiet")
	func badgeCount() throws {
		func content(_ id: String?) throws -> UNMutableNotificationContent {
			let content = UNMutableNotificationContent()
			guard let id else { return content }
			let payload = APNSPayload.alert(title: "t", body: "b", owl: Self.incoming(id).owl)
			let object = try JSONSerialization.jsonObject(with: payload.encoded()) as? [String: Any] ?? [:]
			content.userInfo = object
			return content
		}
		let quiet = try content("n-2")
		NotificationBadge.quiet(quiet)
		#expect(quiet.sound == nil && quiet.interruptionLevel == .passive)
		#expect(NotificationBadge.count([try content("n-1"), quiet, try content(nil), try content("n-3")]) == 2)
	}
}
