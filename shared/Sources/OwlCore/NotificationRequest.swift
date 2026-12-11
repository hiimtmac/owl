#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif

/// `POST /notifications`: a payload for the caller's own phones, with delivery options the
/// server turns into APNs headers.
public struct NotificationRequest: Codable, Sendable, Equatable {
	/// Chosen by the client and reused on retry, so a retried request is accepted once. It stays
	/// in this envelope: it deduplicates requests and never reaches APNs.
	public var requestID: String
	public var payload: APNSPayload
	/// Defaults to ``PushPriority/immediate`` for alerts and ``PushPriority/normal`` for background pushes.
	public var priority: PushPriority?
	/// `apns-collapse-id`: a newer push with the same ID replaces an older one on the phone.
	public var collapseID: String?
	/// Seconds APNs, and the server's retries, keep trying. Defaults to and is limited by the
	/// server's delivery lifetime.
	public var timeToLive: Int?
	/// The caller's installations to deliver to, as `GET /me` lists them. `nil`, the default,
	/// delivers to all of them. A list must be non-empty and name only the caller's own
	/// installations; otherwise the server rejects the request and queues nothing.
	public var installationIDs: [String]?

	public init(
		requestID: String,
		payload: APNSPayload,
		priority: PushPriority? = nil,
		collapseID: String? = nil,
		timeToLive: Int? = nil,
		installationIDs: [String]? = nil
	) {
		self.requestID = requestID
		self.payload = payload
		self.priority = priority
		self.collapseID = collapseID
		self.timeToLive = timeToLive
		self.installationIDs = installationIDs
	}

	public static let maximumTimeToLive = 24 * 60 * 60
	public static let maximumCollapseIDLength = 64
	public static let maximumInstallationIDs = 64

	/// The priority to submit with.
	public var effectivePriority: PushPriority {
		priority ?? (payload.pushType == .background ? .normal : .immediate)
	}

	/// Why the server would reject this request, or `nil` if it is acceptable.
	public var validationFailure: String? {
		guard Self.isValidRequestID(requestID) else {
			return "requestID must be 1-128 letters, digits, '.', '_', ':' or '-'."
		}
		if let failure = payload.validationFailure { return failure }
		if payload.pushType == .background, effectivePriority == .immediate {
			return "Background pushes cannot use immediate priority."
		}
		if let collapseID, collapseID.isEmpty || collapseID.utf8.count > Self.maximumCollapseIDLength {
			return "collapseID must be 1-\(Self.maximumCollapseIDLength) bytes."
		}
		if let timeToLive, !(1...Self.maximumTimeToLive).contains(timeToLive) {
			return "timeToLive must be 1-\(Self.maximumTimeToLive) seconds."
		}
		if let installationIDs {
			guard (1...Self.maximumInstallationIDs).contains(installationIDs.count) else {
				return
					"installationIDs must list 1-\(Self.maximumInstallationIDs) installations; omit it to send to all."
			}
			guard installationIDs.allSatisfy(InstallationRegistration.isValidID) else {
				return "installationIDs must be UUIDs."
			}
			guard Set(installationIDs.map { $0.lowercased() }).count == installationIDs.count else {
				return "installationIDs must not repeat an installation."
			}
		}
		return nil
	}

	public static func isValidRequestID(_ id: String) -> Bool {
		(1...128).contains(id.utf8.count)
			&& id.utf8.allSatisfy { byte in
				switch byte {
				case UInt8(ascii: "a")...UInt8(ascii: "z"),
					UInt8(ascii: "A")...UInt8(ascii: "Z"),
					UInt8(ascii: "0")...UInt8(ascii: "9"),
					UInt8(ascii: "."),
					UInt8(ascii: "_"),
					UInt8(ascii: ":"),
					UInt8(ascii: "-"):
					true
				default: false
				}
			}
	}
}
