#if canImport(FoundationEssentials)
	public import FoundationEssentials
#else
	public import Foundation
#endif

/// A complete APNs payload: Apple's `aps` dictionary, Owl's metadata and any custom top-level
/// keys. The sender authors it; the server validates and relays it unchanged.
///
/// Decoding is strict: unsupported `aps` or `owl` fields are errors rather than being dropped.
public struct APNSPayload: Codable, Sendable, Equatable {
	public var aps: APS
	public var owl: OwlMetadata
	/// Other top-level keys, relayed as they are. An app reads them from `userInfo`.
	public var custom: [String: JSONValue]

	public init(
		aps: APS,
		owl: OwlMetadata,
		custom: [String: JSONValue] = [:]
	) {
		self.aps = aps
		self.owl = owl
		self.custom = custom
	}

	/// APNs rejects a payload larger than this, measured on the complete JSON body.
	public static let maximumSize = 4_096

	public init(from decoder: any Decoder) throws {
		let container = try decoder.container(keyedBy: AnyCodingKey.self)
		aps = try container.decode(APS.self, forKey: AnyCodingKey("aps"))
		owl = try container.decode(OwlMetadata.self, forKey: AnyCodingKey(OwlMetadata.key))
		var custom: [String: JSONValue] = [:]
		for key in container.allKeys where key.stringValue != "aps" && key.stringValue != OwlMetadata.key {
			custom[key.stringValue] = try container.decode(JSONValue.self, forKey: key)
		}
		self.custom = custom
	}

	public func encode(to encoder: any Encoder) throws {
		var container = encoder.container(keyedBy: AnyCodingKey.self)
		try container.encode(aps, forKey: AnyCodingKey("aps"))
		try container.encode(owl, forKey: AnyCodingKey(OwlMetadata.key))
		for (key, value) in custom where key != "aps" && key != OwlMetadata.key {
			try container.encode(value, forKey: AnyCodingKey(key))
		}
	}

	/// Owl's standard attention alert: the default sound, time-sensitive so it can break through
	/// Focus when allowed, `mutable-content` so the app's extension saves it, and grouped by
	/// project or machine in Notification Center.
	public static func alert(
		title: String?,
		subtitle: String? = nil,
		body: String,
		owl: OwlMetadata
	) -> APNSPayload {
		APNSPayload(
			aps: APS(
				alert: APS.Alert(title: title, subtitle: subtitle, body: body),
				sound: .default,
				threadID: owl.origin?.project ?? owl.origin?.machine,
				mutableContent: true,
				interruptionLevel: .timeSensitive
			),
			owl: owl
		)
	}

	/// The encoder for the exact bytes submitted to APNs. The server's APNs clients use the same
	/// options, so a size measured here is the size Apple receives.
	public static func encoder() -> JSONEncoder {
		let encoder = JSONEncoder()
		encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
		return encoder
	}

	public func encoded() throws -> Data {
		try Self.encoder().encode(self)
	}

	/// What APNs calls the push type, which follows from the `aps` content.
	public var pushType: PushType? {
		if aps.alert != nil || aps.badge != nil || aps.sound != nil { return .alert }
		if aps.contentAvailable { return .background }
		return nil
	}

	/// Why the payload is unacceptable, or `nil`. Includes the encoded size.
	public var validationFailure: String? {
		guard pushType != nil else {
			return "aps needs an alert, badge or sound, or content-available for a background push."
		}
		if let failure = aps.validationFailure ?? owl.validationFailure { return failure }
		if custom.keys.contains(where: \.isEmpty) { return "Custom payload keys must not be empty." }
		guard let size = try? encoded().count else { return "The payload could not be encoded as JSON." }
		guard size <= Self.maximumSize else {
			return "The payload is \(size) bytes; APNs allows at most \(Self.maximumSize)."
		}
		return nil
	}

	/// Shortens the alert's body, then subtitle, then title, on whole characters, until the
	/// encoded payload fits. Metadata and custom keys are kept intact. For generated messages
	/// only; an explicit payload that is too large is an error instead.
	public func fitted(maximumSize: Int = Self.maximumSize) throws(PayloadTooLarge) -> APNSPayload {
		func size(_ payload: APNSPayload) -> Int { (try? payload.encoded().count) ?? .max }
		var payload = self
		if size(payload) <= maximumSize { return payload }
		for field in [\APS.Alert.body, \APS.Alert.subtitle, \APS.Alert.title] {
			guard let text = payload.aps.alert?[keyPath: field], !text.isEmpty else { continue }
			let characters = Array(text)
			var lower = 0
			var upper = characters.count
			while lower < upper {
				let count = (lower + upper + 1) / 2
				payload.aps.alert?[keyPath: field] = String(characters.prefix(count)) + "…"
				if size(payload) <= maximumSize { lower = count } else { upper = count - 1 }
			}
			payload.aps.alert?[keyPath: field] = String(characters.prefix(lower)) + "…"
			if size(payload) <= maximumSize { return payload }
		}
		throw PayloadTooLarge(size: size(payload), maximumSize: maximumSize)
	}
}

public struct PayloadTooLarge: Error, Sendable, Equatable, CustomStringConvertible {
	public var size: Int
	public var maximumSize: Int

	public var description: String {
		"The payload is \(size) bytes even after shortening its text; APNs allows at most \(maximumSize)."
	}
}

/// The `apns-push-type` header. Owl supports visible alerts and background pushes.
public enum PushType: String, Codable, Sendable {
	case alert
	case background
}

/// The `apns-priority` header.
public enum PushPriority: Int, Codable, Sendable, CaseIterable {
	/// 10: deliver now. Not allowed for background pushes.
	case immediate = 10
	/// 5: APNs may group deliveries to save power.
	case normal = 5
	/// 1: deliver when convenient.
	case low = 1
}

/// Apple's `aps` dictionary, with the keys documented for alert and background pushes.
public struct APS: Codable, Sendable, Equatable {
	public var alert: Alert?
	public var badge: Int?
	public var sound: Sound?
	public var threadID: String?
	public var category: String?
	/// `content-available: 1`: wake the app in the background.
	public var contentAvailable: Bool
	/// `mutable-content: 1`: let a notification service extension run before display.
	public var mutableContent: Bool
	public var targetContentID: String?
	public var interruptionLevel: InterruptionLevel?
	public var relevanceScore: Double?
	public var filterCriteria: String?

	public init(
		alert: Alert? = nil,
		badge: Int? = nil,
		sound: Sound? = nil,
		threadID: String? = nil,
		category: String? = nil,
		contentAvailable: Bool = false,
		mutableContent: Bool = false,
		targetContentID: String? = nil,
		interruptionLevel: InterruptionLevel? = nil,
		relevanceScore: Double? = nil,
		filterCriteria: String? = nil
	) {
		self.alert = alert
		self.badge = badge
		self.sound = sound
		self.threadID = threadID
		self.category = category
		self.contentAvailable = contentAvailable
		self.mutableContent = mutableContent
		self.targetContentID = targetContentID
		self.interruptionLevel = interruptionLevel
		self.relevanceScore = relevanceScore
		self.filterCriteria = filterCriteria
	}

	enum CodingKeys: String, CodingKey, CaseIterable {
		case alert, badge, sound, category
		case threadID = "thread-id"
		case contentAvailable = "content-available"
		case mutableContent = "mutable-content"
		case targetContentID = "target-content-id"
		case interruptionLevel = "interruption-level"
		case relevanceScore = "relevance-score"
		case filterCriteria = "filter-criteria"
	}

	public init(from decoder: any Decoder) throws {
		let keys = try decoder.container(keyedBy: AnyCodingKey.self)
		try keys.rejectUnknownKeys(Set(CodingKeys.allCases.map(\.rawValue)), in: "aps")
		let container = try decoder.container(keyedBy: CodingKeys.self)
		alert = try container.decodeIfPresent(Alert.self, forKey: .alert)
		badge = try container.decodeIfPresent(Int.self, forKey: .badge)
		sound = try container.decodeIfPresent(Sound.self, forKey: .sound)
		threadID = try container.decodeIfPresent(String.self, forKey: .threadID)
		category = try container.decodeIfPresent(String.self, forKey: .category)
		contentAvailable = try Self.flag(container, .contentAvailable)
		mutableContent = try Self.flag(container, .mutableContent)
		targetContentID = try container.decodeIfPresent(String.self, forKey: .targetContentID)
		interruptionLevel = try container.decodeIfPresent(InterruptionLevel.self, forKey: .interruptionLevel)
		relevanceScore = try container.decodeIfPresent(Double.self, forKey: .relevanceScore)
		filterCriteria = try container.decodeIfPresent(String.self, forKey: .filterCriteria)
	}

	/// APNs flags are the number 1; 0 is the same as leaving the key out.
	private static func flag(_ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) throws -> Bool {
		guard let value = try container.decodeIfPresent(Int.self, forKey: key) else { return false }
		guard value == 0 || value == 1 else {
			throw DecodingError.dataCorruptedError(forKey: key, in: container, debugDescription: "Must be 0 or 1.")
		}
		return value == 1
	}

	public func encode(to encoder: any Encoder) throws {
		var container = encoder.container(keyedBy: CodingKeys.self)
		try container.encodeIfPresent(alert, forKey: .alert)
		try container.encodeIfPresent(badge, forKey: .badge)
		try container.encodeIfPresent(sound, forKey: .sound)
		try container.encodeIfPresent(threadID, forKey: .threadID)
		try container.encodeIfPresent(category, forKey: .category)
		if contentAvailable { try container.encode(1, forKey: .contentAvailable) }
		if mutableContent { try container.encode(1, forKey: .mutableContent) }
		try container.encodeIfPresent(targetContentID, forKey: .targetContentID)
		try container.encodeIfPresent(interruptionLevel, forKey: .interruptionLevel)
		try container.encodeIfPresent(relevanceScore, forKey: .relevanceScore)
		try container.encodeIfPresent(filterCriteria, forKey: .filterCriteria)
	}

	var validationFailure: String? {
		if let badge, badge < 0 { return "aps.badge must not be negative." }
		if let relevanceScore, !(0...1).contains(relevanceScore) { return "aps.relevance-score must be 0-1." }
		if let volume = sound?.volume, !(0...1).contains(volume) { return "aps.sound.volume must be 0-1." }
		if sound?.name.isEmpty == true { return "aps.sound.name must not be empty." }
		if let alert, alert.isEmpty { return "aps.alert has no text." }
		return nil
	}

	/// The `alert` dictionary. A plain string alert decodes as its body.
	public struct Alert: Codable, Sendable, Equatable {
		public var title: String?
		public var subtitle: String?
		public var body: String?
		public var launchImage: String?
		public var titleLocKey: String?
		public var titleLocArgs: [String]?
		public var subtitleLocKey: String?
		public var subtitleLocArgs: [String]?
		public var locKey: String?
		public var locArgs: [String]?

		public init(
			title: String? = nil,
			subtitle: String? = nil,
			body: String? = nil,
			launchImage: String? = nil,
			titleLocKey: String? = nil,
			titleLocArgs: [String]? = nil,
			subtitleLocKey: String? = nil,
			subtitleLocArgs: [String]? = nil,
			locKey: String? = nil,
			locArgs: [String]? = nil
		) {
			self.title = title
			self.subtitle = subtitle
			self.body = body
			self.launchImage = launchImage
			self.titleLocKey = titleLocKey
			self.titleLocArgs = titleLocArgs
			self.subtitleLocKey = subtitleLocKey
			self.subtitleLocArgs = subtitleLocArgs
			self.locKey = locKey
			self.locArgs = locArgs
		}

		enum CodingKeys: String, CodingKey, CaseIterable {
			case title, subtitle, body
			case launchImage = "launch-image"
			case titleLocKey = "title-loc-key"
			case titleLocArgs = "title-loc-args"
			case subtitleLocKey = "subtitle-loc-key"
			case subtitleLocArgs = "subtitle-loc-args"
			case locKey = "loc-key"
			case locArgs = "loc-args"
		}

		public init(from decoder: any Decoder) throws {
			if let body = try? decoder.singleValueContainer().decode(String.self) {
				self.init(body: body)
				return
			}
			let keys = try decoder.container(keyedBy: AnyCodingKey.self)
			try keys.rejectUnknownKeys(Set(CodingKeys.allCases.map(\.rawValue)), in: "aps.alert")
			let container = try decoder.container(keyedBy: CodingKeys.self)
			try self.init(
				title: container.decodeIfPresent(String.self, forKey: .title),
				subtitle: container.decodeIfPresent(String.self, forKey: .subtitle),
				body: container.decodeIfPresent(String.self, forKey: .body),
				launchImage: container.decodeIfPresent(String.self, forKey: .launchImage),
				titleLocKey: container.decodeIfPresent(String.self, forKey: .titleLocKey),
				titleLocArgs: container.decodeIfPresent([String].self, forKey: .titleLocArgs),
				subtitleLocKey: container.decodeIfPresent(String.self, forKey: .subtitleLocKey),
				subtitleLocArgs: container.decodeIfPresent([String].self, forKey: .subtitleLocArgs),
				locKey: container.decodeIfPresent(String.self, forKey: .locKey),
				locArgs: container.decodeIfPresent([String].self, forKey: .locArgs)
			)
		}

		var isEmpty: Bool {
			[title, subtitle, body, titleLocKey, subtitleLocKey, locKey].allSatisfy { $0?.isEmpty ?? true }
		}
	}

	/// A sound name, or Apple's dictionary form for critical alerts.
	public struct Sound: Codable, Sendable, Equatable {
		/// `default` for the system sound, or a sound file in the app bundle.
		public var name: String
		/// Critical alerts need Apple's entitlement and the user's permission.
		public var critical: Bool
		public var volume: Double?

		public init(
			name: String = "default",
			critical: Bool = false,
			volume: Double? = nil
		) {
			self.name = name
			self.critical = critical
			self.volume = volume
		}

		public static let `default` = Sound()

		enum CodingKeys: String, CodingKey, CaseIterable {
			case name, critical, volume
		}

		public init(from decoder: any Decoder) throws {
			if let name = try? decoder.singleValueContainer().decode(String.self) {
				self.init(name: name)
				return
			}
			let keys = try decoder.container(keyedBy: AnyCodingKey.self)
			try keys.rejectUnknownKeys(Set(CodingKeys.allCases.map(\.rawValue)), in: "aps.sound")
			let container = try decoder.container(keyedBy: CodingKeys.self)
			let critical = try container.decodeIfPresent(Int.self, forKey: .critical) ?? 0
			guard critical == 0 || critical == 1 else {
				throw DecodingError.dataCorruptedError(
					forKey: .critical,
					in: container,
					debugDescription: "Must be 0 or 1."
				)
			}
			try self.init(
				name: container.decode(String.self, forKey: .name),
				critical: critical == 1,
				volume: container.decodeIfPresent(Double.self, forKey: .volume)
			)
		}

		public func encode(to encoder: any Encoder) throws {
			guard critical || volume != nil else {
				var container = encoder.singleValueContainer()
				try container.encode(name)
				return
			}
			var container = encoder.container(keyedBy: CodingKeys.self)
			try container.encode(name, forKey: .name)
			if critical { try container.encode(1, forKey: .critical) }
			try container.encodeIfPresent(volume, forKey: .volume)
		}
	}

	public enum InterruptionLevel: String, Codable, Sendable, CaseIterable {
		case passive
		case active
		case timeSensitive = "time-sensitive"
		case critical
	}
}
