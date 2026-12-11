#if canImport(FoundationEssentials)
	package import FoundationEssentials
#else
	package import Foundation
#endif
package import Logging
import NIOCore
import NIOPosix
package import OwlCore
import SQLiteNIO

/// Owl's SQLite database: installations, notification content awaiting delivery, per-installation
/// deliveries and content-free request receipts.
///
/// An actor owns the connection. The operation gate stays held across suspension points:
/// actor isolation alone would allow another query to enter a multi-statement transaction.
package actor Store {
	let connection: SQLiteConnection
	private let threadPool: NIOThreadPool
	private let logger: Logger
	private var busy = false
	private var waiters: [CheckedContinuation<Void, Never>] = []
	private var closed = false

	private init(
		connection: SQLiteConnection,
		threadPool: NIOThreadPool,
		logger: Logger = .current
	) {
		self.connection = connection
		self.threadPool = threadPool
		self.logger = logger
	}

	/// Opens (creating if needed) the database file and applies migrations.
	package static func open(
		path: String,
		logger: Logger = .current
	) async throws(any Error) -> Store {
		try await open(storage: .file(path: path), logger: logger)
	}

	/// An in-memory database for tests.
	package static func inMemory(logger: Logger = .current) async throws(any Error) -> Store {
		try await open(storage: .memory, logger: logger)
	}

	private static func open(storage: SQLiteConnection.Storage, logger: Logger) async throws(any Error) -> Store {
		// Own the blocking worker so closing the database also joins its work.
		let threadPool = NIOThreadPool(numberOfThreads: 1)
		threadPool.start()
		let connection: SQLiteConnection
		do {
			connection = try await SQLiteConnection.open(
				storage: storage,
				threadPool: threadPool,
				logger: logger,
				on: MultiThreadedEventLoopGroup.singleton.any()
			)
		} catch {
			do { try await threadPool.shutdownGracefully() } catch {
				logger.info("Database worker cleanup failed", metadata: ["error": "\(error)"])
			}
			throw error
		}
		let store = Store(connection: connection, threadPool: threadPool, logger: logger)
		do {
			try await store.migrate()
			return store
		} catch {
			do { try await store.close() } catch {
				logger.info("Database cleanup failed", metadata: ["error": "\(error)"])
			}
			throw error
		}
	}

	package func close() async throws(any Error) {
		await acquire()
		defer { release() }
		guard !closed else { return }
		closed = true
		do {
			try await connection.close()
		} catch {
			do { try await threadPool.shutdownGracefully() } catch {
				logger.info("Database worker cleanup failed", metadata: ["error": "\(error)"])
			}
			throw error
		}
		try await threadPool.shutdownGracefully()
	}

	private func acquire() async {
		if !busy {
			busy = true
			return
		}
		await withCheckedContinuation { waiters.append($0) }
	}

	private func release() {
		if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() }
	}

	private func transaction<Value: Sendable>(
		_ operation: () async throws(any Error) -> Value
	) async throws(any Error) -> Value {
		_ = try await connection.query("BEGIN IMMEDIATE")
		do {
			let value = try await operation()
			_ = try await connection.query("COMMIT")
			return value
		} catch {
			do { _ = try await connection.query("ROLLBACK") } catch {
				logger.info("Database rollback failed", metadata: ["error": "\(error)"])
			}
			throw error
		}
	}

	// MARK: Schema

	/// Owl has not been deployed with an earlier schema, so there is one version. Later changes
	/// append migrations here.
	static let migrations: [[String]] = [
		[
			"""
			CREATE TABLE installations (
				id TEXT PRIMARY KEY,
				owner TEXT NOT NULL,
				name TEXT,
				token TEXT NOT NULL,
				provider TEXT NOT NULL,
				environment TEXT CHECK (
					(provider = 'apns' AND environment IS NOT NULL AND environment IN ('development', 'production'))
					OR (provider = 'fcm' AND environment IS NULL)
				),
				node TEXT NOT NULL,
				registered_at REAL NOT NULL,
				updated_at REAL NOT NULL
			)
			""",
			"CREATE INDEX installations_owner ON installations (owner)",
			"CREATE UNIQUE INDEX installations_token ON installations (provider, token)",
			// Content kept only while a delivery still needs it.
			"""
			CREATE TABLE notifications (
				seq INTEGER PRIMARY KEY AUTOINCREMENT,
				id TEXT NOT NULL,
				owner TEXT NOT NULL,
				payload TEXT NOT NULL,
				push_type TEXT NOT NULL,
				priority INTEGER NOT NULL,
				collapse_id TEXT,
				accepted_at REAL NOT NULL,
				expires_at REAL NOT NULL
			)
			""",
			"""
			CREATE TABLE deliveries (
				id INTEGER PRIMARY KEY AUTOINCREMENT,
				notification_seq INTEGER NOT NULL REFERENCES notifications (seq),
				installation_id TEXT NOT NULL,
				state TEXT NOT NULL,
				attempts INTEGER NOT NULL DEFAULT 0,
				next_attempt_at REAL NOT NULL,
				reason TEXT,
				updated_at REAL NOT NULL,
				UNIQUE (notification_seq, installation_id)
			)
			""",
			"CREATE INDEX deliveries_due ON deliveries (state, next_attempt_at)",
			"CREATE INDEX deliveries_installation ON deliveries (installation_id)",
			// Content-free acceptance records that deduplicate retried request IDs.
			"""
			CREATE TABLE receipts (
				owner TEXT NOT NULL,
				request_id TEXT NOT NULL,
				notification_id TEXT NOT NULL,
				accepted_at REAL NOT NULL,
				installation_count INTEGER NOT NULL,
				expires_at REAL NOT NULL,
				PRIMARY KEY (owner, request_id)
			)
			""",
			"CREATE INDEX receipts_expiry ON receipts (expires_at)",
			"CREATE INDEX receipts_owner_accepted ON receipts (owner, accepted_at)",
		]
	]

	func migrate() async throws(any Error) {
		// WAL lets reads proceed during writes; FULL sync makes an acknowledged notification
		// survive power loss, which acceptance promises. Secure delete overwrites removed
		// content instead of leaving it in free pages.
		_ = try await connection.query("PRAGMA journal_mode = WAL")
		_ = try await connection.query("PRAGMA synchronous = FULL")
		_ = try await connection.query("PRAGMA secure_delete = ON")
		let version = try await connection.query("PRAGMA user_version").first?.column("user_version")?.integer ?? 0
		for (index, statements) in Self.migrations.enumerated() where index >= version {
			_ = try await connection.query("BEGIN IMMEDIATE")
			do {
				for statement in statements { _ = try await connection.query(statement) }
				_ = try await connection.query("PRAGMA user_version = \(index + 1)")
				_ = try await connection.query("COMMIT")
			} catch {
				do { _ = try await connection.query("ROLLBACK") } catch {
					logger.info("Migration rollback failed", metadata: ["error": "\(error)"])
				}
				throw error
			}
		}
	}

	// MARK: Installations

	/// Registers or updates an installation for `owner`. The installation moves to `owner` if
	/// another user registered it before (the app signed in to another account), and any other
	/// installation holding the same token is removed, so a device never stays associated with
	/// a previous user. Deliveries queued for a device that changed hands are dropped.
	package func register(
		installation id: String,
		_ registration: InstallationRegistration,
		owner: String,
		node: String,
		now: Date
	) async throws(any Error) -> Installation {
		await acquire()
		defer { release() }
		guard !closed else { throw StoreError.closed }
		try Task.checkCancellation()
		return try await transaction {
			let provider = SQLiteData.text(registration.provider.rawValue)
			let token = registration.provider == .apns ? registration.token.lowercased() : registration.token
			_ = try await connection.query(
				"""
				DELETE FROM deliveries WHERE installation_id IN (
					SELECT id FROM installations WHERE (token = ?1 AND id <> ?2 AND provider = ?4)
						OR (id = ?2 AND (owner <> ?3 OR provider <> ?4))
				)
				""",
				[.text(token), .text(id), .text(owner), provider]
			)
			_ = try await connection.query(
				"DELETE FROM installations WHERE token = ? AND id <> ? AND provider = ?",
				[.text(token), .text(id), provider]
			)
			let rows = try await connection.query(
				"""
				INSERT INTO installations (id, owner, name, token, provider, environment, node, registered_at, updated_at)
				VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?8)
				ON CONFLICT (id) DO UPDATE SET
					owner = excluded.owner, name = excluded.name, token = excluded.token,
					provider = excluded.provider, environment = excluded.environment, node = excluded.node,
					registered_at = CASE WHEN installations.owner = excluded.owner
						THEN installations.registered_at ELSE excluded.registered_at END,
					updated_at = excluded.updated_at
				RETURNING id, name, token, provider, environment, registered_at, updated_at
				""",
				[
					.text(id), .text(owner), registration.name.map(SQLiteData.text) ?? .null, .text(token),
					provider, registration.environment.map { .text($0.rawValue) } ?? .null,
					.text(node), .float(now.timeIntervalSince1970),
				]
			)
			guard let row = rows.first, let installation = Self.installation(row) else { throw StoreError.missingRow }
			try await deleteFinishedNotifications()
			return installation
		}
	}

	/// Removes the caller's installation and its queued deliveries. Returns false when no
	/// installation with this ID belongs to `owner`, including one owned by someone else.
	package func unregister(
		installation id: String,
		owner: String
	) async throws(any Error) -> Bool {
		await acquire()
		defer { release() }
		guard !closed else { throw StoreError.closed }
		try Task.checkCancellation()
		return try await transaction {
			let rows = try await connection.query(
				"DELETE FROM installations WHERE id = ? AND owner = ? RETURNING id",
				[.text(id), .text(owner)]
			)
			guard !rows.isEmpty else { return false }
			try await deleteDeliveries(installation: id)
			return true
		}
	}

	package func installations(owner: String) async throws(any Error) -> [Installation] {
		await acquire()
		defer { release() }
		guard !closed else { throw StoreError.closed }
		try Task.checkCancellation()
		return try await connection.query(
			"""
			SELECT id, name, token, provider, environment, registered_at, updated_at
			FROM installations WHERE owner = ? ORDER BY registered_at
			""",
			[.text(owner)]
		).compactMap(Self.installation)
	}

	/// Deletes an installation after its provider rejected the token, so the token is never tried
	/// again, unless the app has since registered a different token. The app registers again,
	/// with a fresh token, the next time it connects.
	package func retire(
		installation id: String,
		token: String,
		provider: PushProvider
	) async throws(any Error) {
		await acquire()
		defer { release() }
		guard !closed else { throw StoreError.closed }
		try Task.checkCancellation()
		try await transaction {
			let rows = try await connection.query(
				"DELETE FROM installations WHERE id = ? AND token = ? AND provider = ? RETURNING id",
				[.text(id), .text(token), .text(provider.rawValue)]
			)
			if !rows.isEmpty { try await deleteDeliveries(installation: id) }
		}
	}

	private func deleteDeliveries(installation id: String) async throws(any Error) {
		_ = try await connection.query("DELETE FROM deliveries WHERE installation_id = ?", [.text(id)])
		try await deleteFinishedNotifications()
	}

	private static func installation(_ row: SQLiteRow) -> Installation? {
		guard let id = row.column("id")?.string, let token = row.column("token")?.string,
			let provider = row.column("provider")?.string.flatMap(PushProvider.init(rawValue:)),
			let registered = row.column("registered_at")?.double, let updated = row.column("updated_at")?.double
		else { return nil }
		return Installation(
			id: id,
			name: row.column("name")?.string,
			provider: provider,
			environment: row.column("environment")?.string.flatMap(APNSEnvironment.init(rawValue:)),
			tokenSuffix: String(token.suffix(8)),
			registeredAt: Date(timeIntervalSince1970: registered),
			updatedAt: Date(timeIntervalSince1970: updated)
		)
	}

	// MARK: Notifications

	/// A validated payload ready to store: its canonical JSON and APNs headers.
	package struct Submission: Sendable, Equatable {
		package var requestID: String
		package var notificationID: String
		package var payload: String
		package var pushType: PushType
		package var priority: PushPriority
		package var collapseID: String?
		/// When APNs and Owl's retries stop trying.
		package var expiresAt: Date
		/// Lowercased installation IDs to deliver to; `nil` delivers to all of the owner's.
		package var installationIDs: [String]?

		package init(
			requestID: String,
			notificationID: String,
			payload: String,
			pushType: PushType,
			priority: PushPriority,
			collapseID: String?,
			expiresAt: Date,
			installationIDs: [String]? = nil
		) {
			self.requestID = requestID
			self.notificationID = notificationID
			self.payload = payload
			self.pushType = pushType
			self.priority = priority
			self.collapseID = collapseID
			self.expiresAt = expiresAt
			self.installationIDs = installationIDs
		}
	}

	/// How long a request ID deduplicates retries, and how many receipts one owner keeps.
	package struct ReceiptPolicy: Sendable, Equatable {
		package var lifetime: TimeInterval = 24 * 60 * 60
		package var maximumPerOwner = 10_000

		package init() {}
	}

	/// Durably stores a payload with one delivery per installation the owner holds, and a
	/// content-free receipt for the request ID. A request ID that still has a receipt returns
	/// the original acceptance instead, even after its content was deleted. With no
	/// installations nothing is stored but the receipt.
	package func accept(
		_ submission: Submission,
		owner: String,
		now: Date,
		receipts policy: ReceiptPolicy = ReceiptPolicy()
	) async throws(any Error) -> NotificationAccepted {
		await acquire()
		defer { release() }
		guard !closed else { throw StoreError.closed }
		try Task.checkCancellation()
		return try await transaction {
			let time = SQLiteData.float(now.timeIntervalSince1970)
			if let receipt = try await connection.query(
				"""
				SELECT notification_id, accepted_at, installation_count FROM receipts
				WHERE owner = ? AND request_id = ? AND expires_at > ?
				""",
				[.text(owner), .text(submission.requestID), time]
			).first {
				guard let id = receipt.column("notification_id")?.string,
					let accepted = receipt.column("accepted_at")?.double
				else { throw StoreError.missingRow }
				return NotificationAccepted(
					id: id,
					acceptedAt: Date(timeIntervalSince1970: accepted),
					duplicate: true,
					installationCount: receipt.column("installation_count")?.integer ?? 0
				)
			}
			// Targets are checked in the same transaction as the fan-out, so an installation removed
			// meanwhile cannot leave a partial delivery. Unknown and other owners' IDs look the same.
			var targetFilter = ""
			var targetBindings: [SQLiteData] = []
			if let targets = submission.installationIDs {
				guard !targets.isEmpty else { throw StoreError.unknownInstallations }
				let placeholders = targets.indices.map { "?\($0 + 2)" }.joined(separator: ", ")
				targetBindings = targets.map(SQLiteData.text)
				let found = try await connection.query(
					"SELECT count(*) AS n FROM installations WHERE owner = ?1 AND id IN (\(placeholders))",
					[.text(owner)] + targetBindings
				).first?.column("n")?.integer
				guard found == Set(targets).count, found == targets.count else {
					throw StoreError.unknownInstallations
				}
				targetFilter = " AND id IN (\(targets.indices.map { "?\($0 + 4)" }.joined(separator: ", ")))"
			}
			guard
				let seq = try await connection.query(
					"""
					INSERT INTO notifications (id, owner, payload, push_type, priority, collapse_id, accepted_at, expires_at)
					VALUES (?, ?, ?, ?, ?, ?, ?, ?) RETURNING seq
					""",
					[
						.text(submission.notificationID), .text(owner), .text(submission.payload),
						.text(submission.pushType.rawValue), .integer(submission.priority.rawValue),
						submission.collapseID.map(SQLiteData.text) ?? .null, time,
						.float(submission.expiresAt.timeIntervalSince1970),
					]
				).first?.column("seq")?.integer
			else { throw StoreError.missingRow }
			let count =
				try await connection.query(
					"""
					INSERT INTO deliveries (notification_seq, installation_id, state, next_attempt_at, updated_at)
					SELECT ?1, id, 'pending', ?2, ?2 FROM installations WHERE owner = ?3\(targetFilter)
					RETURNING id
					""",
					[.integer(seq), time, .text(owner)] + targetBindings
				).count
			if count == 0 {
				_ = try await connection.query("DELETE FROM notifications WHERE seq = ?", [.integer(seq)])
			}
			// An expired receipt for the same request ID is replaced: the retry window has passed.
			_ = try await connection.query(
				"""
				INSERT OR REPLACE INTO receipts
					(owner, request_id, notification_id, accepted_at, installation_count, expires_at)
				VALUES (?, ?, ?, ?, ?, ?)
				""",
				[
					.text(owner), .text(submission.requestID), .text(submission.notificationID), time,
					.integer(count), .float(now.addingTimeInterval(policy.lifetime).timeIntervalSince1970),
				]
			)
			_ = try await connection.query(
				"""
				DELETE FROM receipts WHERE owner = ?1 AND rowid NOT IN (
					SELECT rowid FROM receipts WHERE owner = ?1 ORDER BY accepted_at DESC LIMIT ?2
				)
				""",
				[.text(owner), .integer(policy.maximumPerOwner)]
			)
			return NotificationAccepted(
				id: submission.notificationID,
				acceptedAt: now,
				duplicate: false,
				installationCount: count
			)
		}
	}

	/// Deletes content no delivery needs any more.
	private func deleteFinishedNotifications() async throws(any Error) {
		_ = try await connection.query(
			"DELETE FROM notifications WHERE NOT EXISTS (SELECT 1 FROM deliveries d WHERE d.notification_seq = notifications.seq)"
		)
	}

	/// Removes expired receipts and any content without remaining deliveries.
	package func sweep(now: Date) async throws(any Error) {
		await acquire()
		defer { release() }
		guard !closed else { throw StoreError.closed }
		try Task.checkCancellation()
		try await transaction {
			_ = try await connection.query(
				"DELETE FROM receipts WHERE expires_at <= ?",
				[.float(now.timeIntervalSince1970)]
			)
			try await deleteFinishedNotifications()
		}
	}

	/// Row counts, for tests and diagnostics. Never includes content.
	package struct Counts: Sendable, Equatable {
		package var notifications: Int
		package var deliveries: Int
		package var receipts: Int
	}

	package func counts() async throws(any Error) -> Counts {
		await acquire()
		defer { release() }
		guard !closed else { throw StoreError.closed }
		func count(_ table: String) async throws(any Error) -> Int {
			try await connection.query("SELECT count(*) AS count FROM \(table)").first?.column("count")?.integer ?? 0
		}
		return try await Counts(
			notifications: count("notifications"),
			deliveries: count("deliveries"),
			receipts: count("receipts")
		)
	}

	// MARK: Deliveries

	/// One submission to make: the delivery, its installation's current token and the payload.
	package struct DeliveryJob: Sendable, Equatable {
		package var deliveryID: Int
		package var notificationID: String
		package var installationID: String
		package var token: String
		package var provider: PushProvider
		package var environment: APNSEnvironment?
		package var payload: String
		package var pushType: PushType
		package var priority: PushPriority
		package var collapseID: String?
		package var attempts: Int
		package var expiresAt: Date
	}

	/// Claims up to `limit` due deliveries by marking them `submitting`. A delivery whose
	/// installation was removed or reassigned to another user is dropped instead, so a
	/// notification never reaches a device its owner no longer holds.
	package func claimDueDeliveries(
		now: Date,
		limit: Int
	) async throws(any Error) -> [DeliveryJob] {
		await acquire()
		defer { release() }
		guard !closed else { throw StoreError.closed }
		try Task.checkCancellation()
		return try await transaction {
			let time = SQLiteData.float(now.timeIntervalSince1970)
			let dropped = try await connection.query(
				"""
				DELETE FROM deliveries
				WHERE state = 'pending' AND next_attempt_at <= ?1 AND NOT EXISTS (
					SELECT 1 FROM installations i JOIN notifications n ON n.seq = deliveries.notification_seq
					WHERE i.id = deliveries.installation_id AND i.owner = n.owner
				)
				RETURNING id
				""",
				[time]
			)
			if !dropped.isEmpty { try await deleteFinishedNotifications() }
			let claimed = try await connection.query(
				"""
				UPDATE deliveries SET state = 'submitting', attempts = attempts + 1, updated_at = ?1
				WHERE id IN (
					SELECT id FROM deliveries WHERE state = 'pending' AND next_attempt_at <= ?1
					ORDER BY next_attempt_at LIMIT ?2
				)
				RETURNING id
				""",
				[time, .integer(limit)]
			).compactMap { $0.column("id")?.integer }
			guard !claimed.isEmpty else { return [] }
			let placeholders = Array(repeating: "?", count: claimed.count).joined(separator: ", ")
			return try await connection.query(
				"""
				SELECT d.id AS delivery_id, d.installation_id, d.attempts, i.token, i.provider, i.environment,
					n.id AS notification_id, n.payload, n.push_type, n.priority, n.collapse_id, n.expires_at
				FROM deliveries d
				JOIN notifications n ON n.seq = d.notification_seq
				JOIN installations i ON i.id = d.installation_id AND i.owner = n.owner
				WHERE d.id IN (\(placeholders))
				ORDER BY d.id
				""",
				claimed.map(SQLiteData.integer)
			).compactMap { row in
				guard let deliveryID = row.column("delivery_id")?.integer,
					let notificationID = row.column("notification_id")?.string,
					let installationID = row.column("installation_id")?.string,
					let token = row.column("token")?.string,
					let provider = row.column("provider")?.string.flatMap(PushProvider.init(rawValue:)),
					let payload = row.column("payload")?.string,
					let pushType = row.column("push_type")?.string.flatMap(PushType.init(rawValue:)),
					let priority = row.column("priority")?.integer.flatMap(PushPriority.init(rawValue:)),
					let expires = row.column("expires_at")?.double
				else { return nil }
				return DeliveryJob(
					deliveryID: deliveryID,
					notificationID: notificationID,
					installationID: installationID,
					token: token,
					provider: provider,
					environment: row.column("environment")?.string.flatMap(APNSEnvironment.init(rawValue:)),
					payload: payload,
					pushType: pushType,
					priority: priority,
					collapseID: row.column("collapse_id")?.string,
					attempts: row.column("attempts")?.integer ?? 1,
					expiresAt: Date(timeIntervalSince1970: expires)
				)
			}
		}
	}

	package enum DeliveryUpdate: Sendable, Equatable {
		/// The provider accepted the push; the delivery is finished.
		case accepted
		case retry(reason: String, at: Date)
		/// A permanent failure or expiry; the delivery is finished.
		case failed
	}

	/// Records an outcome. A finished delivery is deleted, and with it the content once no
	/// other delivery of the notification remains.
	package func record(
		delivery id: Int,
		_ update: DeliveryUpdate,
		now: Date
	) async throws(any Error) {
		await acquire()
		defer { release() }
		guard !closed else { throw StoreError.closed }
		try Task.checkCancellation()
		switch update {
		case .accepted, .failed:
			try await transaction {
				let rows = try await connection.query(
					"DELETE FROM deliveries WHERE id = ? RETURNING notification_seq",
					[.integer(id)]
				)
				guard let seq = rows.first?.column("notification_seq")?.integer else { return }
				_ = try await connection.query(
					"""
					DELETE FROM notifications WHERE seq = ?1
						AND NOT EXISTS (SELECT 1 FROM deliveries WHERE notification_seq = ?1)
					""",
					[.integer(seq)]
				)
			}
		case .retry(let reason, let at):
			_ = try await connection.query(
				"UPDATE deliveries SET state = 'pending', reason = ?, next_attempt_at = ?, updated_at = ? WHERE id = ?",
				[.text(reason), .float(at.timeIntervalSince1970), .float(now.timeIntervalSince1970), .integer(id)]
			)
		}
	}

	/// Returns deliveries left `submitting` by a previous process to `pending`. Their APNs
	/// outcome is unknown: Apple may or may not have accepted them, so resubmitting can show a
	/// notification twice, which is preferred to silently losing an attention request.
	@discardableResult
	package func resumeInterruptedSubmissions(now: Date) async throws(any Error) -> Int {
		await acquire()
		defer { release() }
		guard !closed else { throw StoreError.closed }
		try Task.checkCancellation()
		return try await connection.query(
			"""
			UPDATE deliveries SET state = 'pending', reason = 'interruptedSubmission', next_attempt_at = ?1,
				updated_at = ?1
			WHERE state = 'submitting' RETURNING id
			""",
			[.float(now.timeIntervalSince1970)]
		).count
	}

	/// The time of the earliest pending delivery, so the dispatcher can sleep until then.
	package func nextDeliveryTime() async throws(any Error) -> Date? {
		await acquire()
		defer { release() }
		guard !closed else { throw StoreError.closed }
		try Task.checkCancellation()
		return try await connection.query("SELECT min(next_attempt_at) AS next FROM deliveries WHERE state = 'pending'")
			.first?.column("next")?.double.map(Date.init(timeIntervalSince1970:))
	}

	/// A cheap query for readiness checks.
	package func ping() async throws(any Error) {
		await acquire()
		defer { release() }
		guard !closed else { throw StoreError.closed }
		try Task.checkCancellation()
		_ = try await connection.query("SELECT 1")
	}
}

package enum StoreError: Error, Sendable {
	case missingRow
	case closed
	/// A targeted submission named an installation the owner does not have.
	case unknownInstallations
}
