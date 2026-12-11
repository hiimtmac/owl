#if canImport(FoundationEssentials)
	public import FoundationEssentials
#else
	public import Foundation
#endif

/// The server's answer to `POST /notifications`. Acceptance means the payload is stored until
/// each delivery is submitted to APNs; it says nothing about display on a phone.
public struct NotificationAccepted: Codable, Sendable, Equatable {
	/// The payload's ``OwlMetadata/id``.
	public var id: String
	public var acceptedAt: Date
	/// True when this request ID was already accepted; the fields describe the original
	/// acceptance, even after its content was deleted.
	public var duplicate: Bool
	/// Active installations the notification will be submitted to. Zero means nothing will arrive.
	public var installationCount: Int

	public init(id: String, acceptedAt: Date, duplicate: Bool, installationCount: Int) {
		self.id = id
		self.acceptedAt = acceptedAt
		self.duplicate = duplicate
		self.installationCount = installationCount
	}
}
