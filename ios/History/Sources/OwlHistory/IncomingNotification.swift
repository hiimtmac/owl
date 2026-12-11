public import Foundation
public import OwlCore

/// A received push reduced to what history keeps: the displayed text and Owl's metadata.
public struct IncomingNotification: Sendable, Equatable {
	public var title: String?
	public var subtitle: String?
	public var body: String?
	public var owl: OwlMetadata

	public init(
		title: String?,
		subtitle: String?,
		body: String?,
		owl: OwlMetadata
	) {
		self.title = title.flatMap { $0.isEmpty ? nil : $0 }
		self.subtitle = subtitle.flatMap { $0.isEmpty ? nil : $0 }
		self.body = body.flatMap { $0.isEmpty ? nil : $0 }
		self.owl = owl
	}

	/// Reads the `owl` dictionary from a push's `userInfo` as JSON. Returns `nil` for pushes
	/// without valid Owl metadata, such as another sender's or a newer, unknown version.
	public init?(
		title: String?,
		subtitle: String?,
		body: String?,
		userInfo json: Data
	) {
		guard
			let object = try? JSONDecoder().decode(JSONValue.self, from: json),
			case .object(let keys) = object,
			let owl = keys[OwlMetadata.key],
			let data = try? JSONEncoder().encode(owl),
			let metadata = try? JSONDecoder().decode(OwlMetadata.self, from: data)
		else { return nil }
		self.init(title: title, subtitle: subtitle, body: body, owl: metadata)
	}

	/// `userInfo` as JSON, so it can cross into concurrent code. `nil` if it is not JSON-shaped.
	public static func json(userInfo: [AnyHashable: Any]) -> Data? {
		var object: [String: Any] = [:]
		for (key, value) in userInfo {
			guard let key = key as? String else { continue }
			object[key] = value
		}
		guard JSONSerialization.isValidJSONObject(object) else { return nil }
		return try? JSONSerialization.data(withJSONObject: object)
	}
}

#if canImport(UserNotifications)
	public import UserNotifications

	extension IncomingNotification {
		/// The displayed text and Owl metadata of a delivered or arriving notification.
		public init?(content: UNNotificationContent) {
			guard let json = Self.json(userInfo: content.userInfo) else { return nil }
			self.init(title: content.title, subtitle: content.subtitle, body: content.body, userInfo: json)
		}
	}
#endif
