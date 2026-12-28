public import Foundation
public import OwlCore
public import SwiftData

/// One saved notification, as stored. Origin and SSH fields are flat columns so the schema has
/// no composite attributes.
@Model
final class StoredNotification {
	#Unique<StoredNotification>([\.key])
	#Index<StoredNotification>([\.scope, \.sentAt])

	/// Scope and notification ID together: the deduplication key.
	var key: String
	var scope: String
	var notificationID: String
	var title: String?
	var subtitle: String?
	var body: String?
	var url: String?
	var originMachine: String?
	var originProject: String?
	var originAgent: String?
	var originSession: String?
	var sshHost: String?
	var sshUser: String?
	var sshPort: Int?
	var sshTmuxSession: String?
	var sentAt: Date
	var receivedAt: Date
	var source: String

	init(_ incoming: IncomingNotification, scope: HistoryScope, source: HistoryEntry.Source, receivedAt: Date) {
		key = Self.key(scope: scope, id: incoming.owl.id)
		self.scope = scope.key
		notificationID = incoming.owl.id
		title = incoming.title
		subtitle = incoming.subtitle
		body = incoming.body
		url = incoming.owl.url
		originMachine = incoming.owl.origin?.machine
		originProject = incoming.owl.origin?.project
		originAgent = incoming.owl.origin?.agent
		originSession = incoming.owl.origin?.session
		sshHost = incoming.owl.ssh?.host
		sshUser = incoming.owl.ssh?.user
		sshPort = incoming.owl.ssh?.port
		sshTmuxSession = incoming.owl.ssh?.tmuxSession
		sentAt = incoming.owl.sentAt
		self.receivedAt = receivedAt
		self.source = source.rawValue
	}

	static func key(scope: HistoryScope, id: String) -> String { "\(scope.key) \(id)" }

	var entry: HistoryEntry {
		let origin = NotificationOrigin(
			machine: originMachine,
			project: originProject,
			agent: originAgent,
			session: originSession
		)
		return HistoryEntry(
			id: notificationID,
			title: title,
			subtitle: subtitle,
			body: body,
			url: url,
			origin: origin.isEmpty ? nil : origin,
			ssh: sshHost.map { SSHContext(host: $0, user: sshUser, port: sshPort ?? 22, tmuxSession: sshTmuxSession) },
			sentAt: sentAt,
			receivedAt: receivedAt,
			source: HistoryEntry.Source(rawValue: source) ?? .app
		)
	}
}

/// A saved notification for display.
public struct HistoryEntry: Sendable, Equatable, Identifiable {
	/// How the device learned of the notification.
	public enum Source: String, Sendable {
		/// The notification service extension, before display.
		case serviceExtension
		/// The app, while it was open.
		case app
		/// A tap on the notification.
		case tap
		/// Notification Center, imported when the app became active.
		case notificationCenter
		/// A notification's action, such as Mark as Read.
		case action
	}

	public var id: String
	public var title: String?
	public var subtitle: String?
	public var body: String?
	public var url: String?
	public var origin: NotificationOrigin?
	public var ssh: SSHContext?
	/// When the sender created it, by the sender's clock.
	public var sentAt: Date
	/// When this device saved it.
	public var receivedAt: Date
	public var source: Source

	/// For previews and tests; the store makes entries from what it saved.
	public init(
		id: String,
		title: String? = nil,
		subtitle: String? = nil,
		body: String? = nil,
		url: String? = nil,
		origin: NotificationOrigin? = nil,
		ssh: SSHContext? = nil,
		sentAt: Date,
		receivedAt: Date,
		source: Source
	) {
		self.id = id
		self.title = title
		self.subtitle = subtitle
		self.body = body
		self.url = url
		self.origin = origin
		self.ssh = ssh
		self.sentAt = sentAt
		self.receivedAt = receivedAt
		self.source = source
	}
}

/// How much history a device keeps.
public struct RetentionPolicy: Sendable, Equatable {
	public var maximumCount = 500
	public var maximumAge: TimeInterval = 30 * 24 * 60 * 60

	public init() {}
}

/// The local history store. The app and the extension each open their own container on the
/// same file; SQLite serializes writes between the processes, and the unique key makes a push
/// saved by both appear once.
@ModelActor
public actor HistoryStore {
	public enum SaveResult: Sendable, Equatable {
		case saved
		/// Already saved, by this process or the other.
		case duplicate
		/// The push names another server or account than the current sign-in, or there is none.
		case otherScope
	}

	/// A container for the store at `url`, never synchronized with CloudKit.
	public static func container(url: URL) throws -> ModelContainer {
		try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
		let configuration = ModelConfiguration(
			"History",
			schema: Schema([StoredNotification.self]),
			url: url,
			cloudKitDatabase: .none
		)
		return try ModelContainer(for: StoredNotification.self, configurations: configuration)
	}

	public static func open(url: URL) throws -> HistoryStore {
		try HistoryStore(modelContainer: container(url: url))
	}

	/// Saves `incoming` if it belongs to `scope`. The first save wins.
	public func save(
		_ incoming: IncomingNotification,
		scope: HistoryScope?,
		source: HistoryEntry.Source,
		now: Date = .now
	) throws -> SaveResult {
		guard let scope, scope.contains(incoming) else { return .otherScope }
		let key = StoredNotification.key(scope: scope, id: incoming.owl.id)
		var existing = FetchDescriptor<StoredNotification>(predicate: #Predicate { $0.key == key })
		existing.fetchLimit = 1
		if try modelContext.fetchCount(existing) > 0 { return .duplicate }
		modelContext.insert(StoredNotification(incoming, scope: scope, source: source, receivedAt: now))
		try modelContext.save()
		return .saved
	}

	/// The scope's history, newest first.
	public func entries(scope: HistoryScope, limit: Int? = nil) throws -> [HistoryEntry] {
		let key = scope.key
		var descriptor = FetchDescriptor<StoredNotification>(
			predicate: #Predicate { $0.scope == key },
			sortBy: [SortDescriptor(\.sentAt, order: .reverse), SortDescriptor(\.receivedAt, order: .reverse)]
		)
		descriptor.fetchLimit = limit
		return try modelContext.fetch(descriptor).map(\.entry)
	}

	public func entry(id: String, scope: HistoryScope) throws -> HistoryEntry? {
		let key = StoredNotification.key(scope: scope, id: id)
		var descriptor = FetchDescriptor<StoredNotification>(predicate: #Predicate { $0.key == key })
		descriptor.fetchLimit = 1
		return try modelContext.fetch(descriptor).first?.entry
	}

	public func delete(id: String, scope: HistoryScope) throws {
		let key = StoredNotification.key(scope: scope, id: id)
		try modelContext.delete(model: StoredNotification.self, where: #Predicate { $0.key == key })
		try modelContext.save()
	}

	/// Deletes everything outside `scope`; with `nil`, everything. Removes the previous sign-in's
	/// history, including a late save by the extension that raced a sign-out.
	public func deleteAll(except scope: HistoryScope?) throws {
		if let key = scope?.key {
			try modelContext.delete(model: StoredNotification.self, where: #Predicate { $0.scope != key })
		} else {
			try modelContext.delete(model: StoredNotification.self)
		}
		try modelContext.save()
	}

	/// Applies the retention policy to `scope`: entries older than the maximum age, then the
	/// oldest beyond the maximum count.
	public func prune(scope: HistoryScope, policy: RetentionPolicy = RetentionPolicy(), now: Date = .now) throws {
		let key = scope.key
		let cutoff = now.addingTimeInterval(-policy.maximumAge)
		try modelContext.delete(
			model: StoredNotification.self,
			where: #Predicate { $0.scope == key && $0.receivedAt < cutoff }
		)
		var overflow = FetchDescriptor<StoredNotification>(
			predicate: #Predicate { $0.scope == key },
			sortBy: [SortDescriptor(\.sentAt, order: .reverse), SortDescriptor(\.receivedAt, order: .reverse)]
		)
		overflow.fetchOffset = policy.maximumCount
		for stored in try modelContext.fetch(overflow) { modelContext.delete(stored) }
		try modelContext.save()
	}
}
