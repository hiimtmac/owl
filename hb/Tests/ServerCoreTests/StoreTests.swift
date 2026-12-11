#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import OwlCore
import SQLiteNIO
import Testing

@testable import ServerCore

@Suite("SQLite store")
struct StoreTests {
	static let taylor = Fixtures.taylor
	static let morgan = Fixtures.morgan
	static let now = Fixtures.now

	static func token(_ byte: String) -> String { Fixtures.token(byte) }
	static func id() -> String { Fixtures.id() }

	static func register(
		_ store: Store,
		_ id: String = Self.id(),
		token byte: String,
		owner: String = Self.taylor
	) async throws(any Error) -> String {
		_ = try await store.register(
			installation: id,
			.init(token: token(byte), provider: .apns, environment: .development),
			owner: owner,
			node: "iphone",
			now: now
		)
		return id
	}

	@Test("Registration upserts, follows account switches and keeps a token on one installation")
	func registration() async throws(any Error) {
		try await withStore { store throws(any Error) in
			let phone = Self.id()
			let first = try await store.register(
				installation: phone,
				.init(token: Self.token("a"), provider: .apns, environment: .development, name: "Phone"),
				owner: Self.taylor,
				node: "iphone",
				now: Self.now
			)
			#expect(first.tokenSuffix == "aaaaaaaa")
			let updated = try await store.register(
				installation: phone,
				.init(token: Self.token("b"), provider: .apns, environment: .production),
				owner: Self.taylor,
				node: "iphone",
				now: Self.now.addingTimeInterval(60)
			)
			#expect(updated.registeredAt == first.registeredAt)
			#expect(updated.environment == .production)
			#expect(try await store.installations(owner: Self.taylor).count == 1)

			// The app signed in as Morgan: the installation moves and Taylor no longer has it.
			_ = try await store.register(
				installation: phone,
				.init(token: Self.token("b"), provider: .apns, environment: .production),
				owner: Self.morgan,
				node: "iphone",
				now: Self.now.addingTimeInterval(120)
			)
			#expect(try await store.installations(owner: Self.taylor).isEmpty)
			#expect(try await store.installations(owner: Self.morgan).map(\.id) == [phone])

			// A reinstall registers the same token under a new installation ID; the old one goes.
			let reinstall = Self.id()
			_ = try await store.register(
				installation: reinstall,
				.init(token: Self.token("b"), provider: .apns, environment: .production),
				owner: Self.morgan,
				node: "iphone",
				now: Self.now.addingTimeInterval(180)
			)
			#expect(try await store.installations(owner: Self.morgan).map(\.id) == [reinstall])
		}
	}

	@Test("Only the owner can unregister an installation")
	func unregister() async throws(any Error) {
		try await withStore { store throws(any Error) in
			let phone = try await Self.register(store, token: "c")
			#expect(try await store.unregister(installation: phone, owner: Self.morgan) == false)
			#expect(try await store.unregister(installation: phone, owner: Self.taylor))
			#expect(try await store.unregister(installation: phone, owner: Self.taylor) == false)
		}
	}

	@Test("A retried request ID is accepted once and fans out to the owner's installations")
	func acceptance() async throws(any Error) {
		try await withStore { store throws(any Error) in
			for byte in ["d", "e"] { _ = try await Self.register(store, token: byte) }
			let submission = try Fixtures.submission("hook-1")
			let first = try await store.accept(submission, owner: Self.taylor, now: Self.now)
			#expect(!first.duplicate)
			#expect(first.id == submission.notificationID)
			#expect(first.installationCount == 2)
			// A retry carries the same request ID, possibly with different content.
			let retry = try await store.accept(
				Fixtures.submission("hook-1", body: "changed"),
				owner: Self.taylor,
				now: Self.now.addingTimeInterval(5)
			)
			#expect(
				retry == NotificationAccepted(id: first.id, acceptedAt: Self.now, duplicate: true, installationCount: 2)
			)
			#expect(try await store.counts() == .init(notifications: 1, deliveries: 2, receipts: 1))
			// The same request ID from another user is a different notification.
			let other = try await store.accept(Fixtures.submission("hook-1"), owner: Self.morgan, now: Self.now)
			#expect(!other.duplicate)
			#expect(other.installationCount == 0)
		}
	}

	@Test("With no installations only a content-free receipt is kept")
	func noInstallations() async throws(any Error) {
		try await withStore { store throws(any Error) in
			let accepted = try await store.accept(Fixtures.submission("r"), owner: Self.taylor, now: Self.now)
			#expect(accepted.installationCount == 0)
			#expect(try await store.counts() == .init(notifications: 0, deliveries: 0, receipts: 1))
			#expect(try await store.accept(Fixtures.submission("r"), owner: Self.taylor, now: Self.now).duplicate)
		}
	}

	@Test("Retries are deduplicated after the content is deleted, until the receipt expires")
	func receiptsOutliveContent() async throws(any Error) {
		try await withStore { store throws(any Error) in
			_ = try await Self.register(store, token: "a")
			let first = try await store.accept(Fixtures.submission("r"), owner: Self.taylor, now: Self.now)
			for job in try await store.claimDueDeliveries(now: Self.now, limit: 10) {
				try await store.record(delivery: job.deliveryID, .accepted, now: Self.now)
			}
			#expect(try await store.counts() == .init(notifications: 0, deliveries: 0, receipts: 1))
			let retry = try await store.accept(
				Fixtures.submission("r"),
				owner: Self.taylor,
				now: Self.now.addingTimeInterval(60)
			)
			#expect(retry.duplicate && retry.id == first.id)
			#expect(try await store.counts().notifications == 0, "a duplicate stores no content")

			// After the window, the receipt is swept and the same ID is a new request.
			let later = Self.now.addingTimeInterval(Store.ReceiptPolicy().lifetime + 1)
			try await store.sweep(now: later)
			#expect(try await store.counts().receipts == 0)
			let fresh = try await store.accept(Fixtures.submission("r"), owner: Self.taylor, now: later)
			#expect(!fresh.duplicate)
		}
	}

	@Test("An expired but unswept receipt does not deduplicate")
	func expiredReceipt() async throws(any Error) {
		try await withStore { store throws(any Error) in
			var policy = Store.ReceiptPolicy()
			policy.lifetime = 10
			_ = try await store.accept(
				Fixtures.submission("r"),
				owner: Self.taylor,
				now: Self.now,
				receipts: policy
			)
			let again = try await store.accept(
				Fixtures.submission("r"),
				owner: Self.taylor,
				now: Self.now.addingTimeInterval(11),
				receipts: policy
			)
			#expect(!again.duplicate)
			#expect(try await store.counts().receipts == 1)
		}
	}

	@Test("Receipts per owner are bounded, oldest first")
	func receiptBound() async throws(any Error) {
		try await withStore { store throws(any Error) in
			var policy = Store.ReceiptPolicy()
			policy.maximumPerOwner = 3
			for index in 0..<5 {
				_ = try await store.accept(
					Fixtures.submission("r\(index)"),
					owner: Self.taylor,
					now: Self.now.addingTimeInterval(Double(index)),
					receipts: policy
				)
			}
			_ = try await store.accept(
				Fixtures.submission("m"),
				owner: Self.morgan,
				now: Self.now,
				receipts: policy
			)
			#expect(try await store.counts().receipts == 4)
			let oldest = try await store.accept(
				Fixtures.submission("r0"),
				owner: Self.taylor,
				now: Self.now.addingTimeInterval(10),
				receipts: policy
			)
			#expect(!oldest.duplicate)
			let newest = try await store.accept(
				Fixtures.submission("r4"),
				owner: Self.taylor,
				now: Self.now.addingTimeInterval(10),
				receipts: policy
			)
			#expect(newest.duplicate)
		}
	}

	@Test("Content is deleted when the last delivery finishes, whatever the outcome")
	func contentCleanup() async throws(any Error) {
		try await withStore { store throws(any Error) in
			_ = try await Self.register(store, token: "a")
			_ = try await Self.register(store, token: "b")
			_ = try await store.accept(Fixtures.submission("r"), owner: Self.taylor, now: Self.now)
			let jobs = try await store.claimDueDeliveries(now: Self.now, limit: 10)
			#expect(jobs.count == 2)
			#expect(jobs.allSatisfy { $0.payload.contains("Review") && $0.pushType == .alert })
			try await store.record(delivery: jobs[0].deliveryID, .accepted, now: Self.now)
			#expect(try await store.counts() == .init(notifications: 1, deliveries: 1, receipts: 1))
			try await store.record(
				delivery: jobs[1].deliveryID,
				.retry(reason: "ServiceUnavailable", at: Self.now),
				now: Self.now
			)
			#expect(try await store.counts().notifications == 1, "a retry still needs the content")
			let retry = try await store.claimDueDeliveries(now: Self.now, limit: 10)
			try await store.record(delivery: #require(retry.first).deliveryID, .failed, now: Self.now)
			#expect(try await store.counts() == .init(notifications: 0, deliveries: 0, receipts: 1))
		}
	}

	@Test("Claims drop reassigned installations and interrupted submissions resume")
	func claims() async throws(any Error) {
		try await withStore { store throws(any Error) in
			let phone = try await Self.register(store, token: "f")
			let tablet = try await Self.register(store, token: "0")
			_ = try await store.accept(Fixtures.submission("r"), owner: Self.taylor, now: Self.now)
			// Before submission, the tablet signs in as Morgan; its queued delivery is dropped.
			_ = try await Self.register(store, tablet, token: "0", owner: Self.morgan)
			#expect(try await store.counts().deliveries == 1)
			let jobs = try await store.claimDueDeliveries(now: Self.now, limit: 10)
			#expect(jobs.map(\.installationID) == [phone])
			#expect(try await store.claimDueDeliveries(now: Self.now, limit: 10).isEmpty)
			#expect(try await store.resumeInterruptedSubmissions(now: Self.now) == 1)
			let again = try await store.claimDueDeliveries(now: Self.now, limit: 10)
			#expect(again.map(\.attempts) == [2])
		}
	}

	@Test("FCM tokens retain their case and stale rejections cannot retire a replacement")
	func fcmTokenRotation() async throws(any Error) {
		try await withStore { store throws(any Error) in
			let id = Fixtures.id()
			let token = "MixedCase:Token"
			let installation = try await store.register(
				installation: id,
				.init(token: token, provider: .fcm),
				owner: Self.taylor,
				node: "android",
				now: Self.now
			)
			#expect(installation.tokenSuffix == String(token.suffix(8)))
			_ = try await store.accept(Fixtures.submission("fcm-refresh"), owner: Self.taylor, now: Self.now)
			let job = try #require(try await store.claimDueDeliveries(now: Self.now, limit: 1).first)
			#expect(job.token == token)
			let replacement = "mixedcase:token"
			_ = try await store.register(
				installation: id,
				.init(token: replacement, provider: .fcm),
				owner: Self.taylor,
				node: "android",
				now: Self.now
			)
			try await store.retire(installation: id, token: job.token, provider: job.provider)
			try await store.retire(installation: id, token: replacement, provider: .apns)
			#expect(try await store.installations(owner: Self.taylor).map(\.id) == [id])
			try await store.retire(installation: id, token: replacement, provider: .fcm)
			#expect(try await store.installations(owner: Self.taylor).isEmpty)
		}
	}

	@Test("Retiring a token deletes the installation, but not a newer registration")
	func retire() async throws(any Error) {
		try await withStore { store throws(any Error) in
			let phone = try await Self.register(store, token: "1")
			_ = try await Self.register(store, phone, token: "2")
			try await store.retire(installation: phone, token: Self.token("1"), provider: .apns)
			#expect(try await store.installations(owner: Self.taylor).map(\.id) == [phone])
			try await store.retire(installation: phone, token: Self.token("2"), provider: .apns)
			#expect(try await store.installations(owner: Self.taylor).isEmpty)
			// The app's next registration recreates it.
			_ = try await Self.register(store, phone, token: "3")
			#expect(
				try await store.installations(owner: Self.taylor).map(\.tokenSuffix) == [
					String(repeating: "3", count: 8)
				]
			)
		}
	}

	@Test("Unregistering or retiring drops queued deliveries and their content")
	func removalCleansUp() async throws(any Error) {
		try await withStore { store throws(any Error) in
			let phone = try await Self.register(store, token: "a")
			_ = try await store.accept(Fixtures.submission("r1"), owner: Self.taylor, now: Self.now)
			#expect(try await store.unregister(installation: phone, owner: Self.taylor))
			#expect(try await store.counts() == .init(notifications: 0, deliveries: 0, receipts: 1))

			let tablet = try await Self.register(store, token: "b")
			_ = try await store.accept(Fixtures.submission("r2"), owner: Self.taylor, now: Self.now)
			try await store.retire(installation: tablet, token: Self.token("b"), provider: .apns)
			#expect(try await store.counts() == .init(notifications: 0, deliveries: 0, receipts: 2))
			#expect(try await store.claimDueDeliveries(now: Self.now, limit: 16).isEmpty)
		}
	}

	@Test("Concurrent registrations keep one installation per token without uniqueness errors")
	func concurrentRegistration() async throws(any Error) {
		try await withStore { store throws(any Error) in
			try await withThrowingTaskGroup(of: Void.self) { tasks in
				for _ in 0..<32 {
					tasks.addTask { _ = try await Self.register(store, token: "a") }
				}
				try await tasks.waitForAll()
			}
			#expect(try await store.installations(owner: Self.taylor).count == 1)
		}
	}

	@Test("Concurrent retries accept and claim each notification only once")
	func concurrentAcceptance() async throws(any Error) {
		try await withStore { store throws(any Error) in
			_ = try await Self.register(store, token: "a")
			let accepted = try await withThrowingTaskGroup(of: NotificationAccepted.self) { tasks in
				for _ in 0..<32 {
					tasks.addTask {
						try await store.accept(Fixtures.submission("concurrent"), owner: Self.taylor, now: Self.now)
					}
				}
				var results: [NotificationAccepted] = []
				for try await result in tasks { results.append(result) }
				return results
			}
			#expect(accepted.filter { !$0.duplicate }.count == 1)
			#expect(Set(accepted.map(\.id)).count == 1)
			let claimed = try await withThrowingTaskGroup(of: Int.self) { tasks in
				for _ in 0..<8 {
					tasks.addTask { try await store.claimDueDeliveries(now: Self.now, limit: 16).count }
				}
				var count = 0
				for try await result in tasks { count += result }
				return count
			}
			#expect(claimed == 1)
		}
	}

	@Test("Failed token transfer rolls back removal of the previous installation")
	func registrationRollback() async throws(any Error) {
		try await withStore { store throws(any Error) in
			let phone = try await Self.register(store, token: "a")
			let connection = await store.connection
			_ = try await connection.query(
				"CREATE TRIGGER reject_registration BEFORE INSERT ON installations BEGIN SELECT RAISE(ABORT, 'registration failed'); END"
			)
			await #expect(throws: (any Error).self) { _ = try await Self.register(store, token: "a") }
			#expect(try await store.installations(owner: Self.taylor).map(\.id) == [phone])
		}
	}

	@Test("The database overwrites deleted content")
	func secureDelete() async throws(any Error) {
		try await withStore { store throws(any Error) in
			let connection = await store.connection
			let mode = try await connection.query("PRAGMA secure_delete").first?.column("secure_delete")?.integer
			#expect(mode == 1)
		}
	}

	@Test("An invalid database is closed before migration failure is returned")
	func migrationFailure() async throws(any Error) {
		let file = FileManager.default.temporaryDirectory.appending(path: "owl-invalid-\(UUID().uuidString).sqlite")
		defer { try? FileManager.default.removeItem(at: file) }
		try Data("invalid SQLite".utf8).write(to: file)
		await #expect(throws: (any Error).self) { try await Store.open(path: file.path) }
	}
}
