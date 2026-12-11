#if canImport(FoundationEssentials)
	package import FoundationEssentials
#else
	package import Foundation
#endif
package import OwlCore

/// What a command or hook wants to send, before the account is known. ``request(account:server:id:now:)``
/// turns it into the complete APNs payload and request envelope.
///
/// Without a template the draft is Owl's standard alert: default sound, time-sensitive,
/// `mutable-content` and grouped by project. With a template, only fields set on the draft
/// change it. Owl metadata always comes from the draft, never from the template.
package struct NotificationDraft: Sendable, Equatable {
	package enum Sound: Sendable, Equatable {
		case named(String)
		/// `none`: no sound key at all.
		case silent
	}

	package var requestID: String
	package var template: PayloadTemplate?
	package var title: String?
	package var subtitle: String?
	package var body: String?
	package var sound: Sound?
	package var criticalSound = false
	package var badge: Int?
	package var threadID: String?
	package var category: String?
	package var interruptionLevel: APS.InterruptionLevel?
	package var relevanceScore: Double?
	package var targetContentID: String?
	package var filterCriteria: String?
	/// `nil` keeps the default: on for alerts without a template.
	package var mutableContent: Bool?
	/// A background push: `content-available` without an alert.
	package var background = false
	package var custom: [String: JSONValue] = [:]
	package var url: String?
	package var origin: NotificationOrigin?
	package var ssh: SSHContext?
	package var priority: PushPriority?
	package var collapseID: String?
	package var timeToLive: Int?
	/// Shorten text to fit APNs' limit. For generated messages; explicit content is rejected instead.
	package var shortensToFit = false

	package init(requestID: String) {
		self.requestID = requestID
	}

	/// The complete request. Throws ``CLIFailure/invalidPayload(_:)`` for content that cannot be sent.
	package func request(
		account: String,
		server: String,
		id: String = UUID().uuidString.lowercased(),
		now: Date = .now
	) throws(CLIFailure) -> NotificationRequest {
		let owl = OwlMetadata(id: id, sentAt: now, account: account, server: server, url: url, origin: origin, ssh: ssh)
		var payload: APNSPayload
		if let template {
			payload = APNSPayload(aps: template.aps, owl: owl, custom: template.custom)
		} else if background {
			payload = APNSPayload(aps: APS(contentAvailable: true), owl: owl)
		} else {
			payload = .alert(title: nil, body: "", owl: owl)
			payload.aps.alert = nil
		}
		if background { payload.aps.contentAvailable = true }
		if title != nil || subtitle != nil || body != nil {
			var alert = payload.aps.alert ?? APS.Alert()
			if let title { alert.title = title }
			if let subtitle { alert.subtitle = subtitle }
			if let body { alert.body = body }
			payload.aps.alert = alert
		}
		switch sound {
		case .named(let name): payload.aps.sound = APS.Sound(name: name, critical: criticalSound)
		case .silent: payload.aps.sound = nil
		case nil: if criticalSound { payload.aps.sound = APS.Sound(critical: true) }
		}
		if let badge { payload.aps.badge = badge }
		if let threadID { payload.aps.threadID = threadID }
		if let category { payload.aps.category = category }
		if let interruptionLevel { payload.aps.interruptionLevel = interruptionLevel }
		if let relevanceScore { payload.aps.relevanceScore = relevanceScore }
		if let targetContentID { payload.aps.targetContentID = targetContentID }
		if let filterCriteria { payload.aps.filterCriteria = filterCriteria }
		if let mutableContent { payload.aps.mutableContent = mutableContent }
		for (key, value) in custom {
			guard key != "aps", key != OwlMetadata.key else {
				throw .invalidPayload("--custom cannot set \(key); use the dedicated options.")
			}
			payload.custom[key] = value
		}
		if shortensToFit {
			do { payload = try payload.fitted() } catch { throw .invalidPayload(error.description) }
		}
		let request = NotificationRequest(
			requestID: requestID,
			payload: payload,
			priority: priority,
			collapseID: collapseID,
			timeToLive: timeToLive
		)
		if let failure = request.validationFailure { throw .invalidPayload(failure) }
		return request
	}
}

/// A payload file's `aps` and custom keys. `owl` is reserved: its metadata comes from the
/// command's options and the signed-in account.
package struct PayloadTemplate: Sendable, Equatable {
	package var aps: APS
	package var custom: [String: JSONValue]

	package init(aps: APS, custom: [String: JSONValue] = [:]) {
		self.aps = aps
		self.custom = custom
	}

	package static func parse(_ data: Data) throws(CLIFailure) -> PayloadTemplate {
		let value: JSONValue
		do { value = try JSONDecoder().decode(JSONValue.self, from: data) } catch {
			throw .invalidPayload("The payload is not valid JSON.")
		}
		guard case .object(var object) = value else { throw .invalidPayload("The payload must be a JSON object.") }
		guard object.removeValue(forKey: OwlMetadata.key) == nil else {
			throw .invalidPayload(
				"The payload must not contain \"owl\"; set its metadata with --url, --machine, --ssh-host and the other options."
			)
		}
		let aps: APS
		do {
			let apsJSON = try JSONEncoder().encode(object.removeValue(forKey: "aps") ?? .object([:]))
			aps = try JSONDecoder().decode(APS.self, from: apsJSON)
		} catch let error as DecodingError {
			throw .invalidPayload(Self.describe(error))
		} catch {
			throw .invalidPayload("The aps dictionary could not be read.")
		}
		return PayloadTemplate(aps: aps, custom: object)
	}

	static func describe(_ error: DecodingError) -> String {
		switch error {
		case .dataCorrupted(let context), .typeMismatch(_, let context), .valueNotFound(_, let context):
			let path = (["aps"] + context.codingPath.map(\.stringValue)).joined(separator: ".")
			return "\(path): \(context.debugDescription)"
		case .keyNotFound(let key, _):
			return "aps.\(key.stringValue) is required."
		@unknown default:
			return "The aps dictionary is invalid."
		}
	}
}
