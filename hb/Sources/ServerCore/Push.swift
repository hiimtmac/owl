#if canImport(FoundationEssentials)
	package import FoundationEssentials
#else
	package import Foundation
#endif
package import OwlCore

/// One payload to submit to a single installation’s push provider.
package struct Push: Sendable, Equatable {
	package var token: String
	package var provider: PushProvider
	package var environment: APNSEnvironment?
	/// The notification's ``OwlMetadata/id``, for diagnostics without content.
	package var notificationID: String
	/// The payload's canonical JSON, exactly as the sender authored it after validation.
	package var payload: String
	package var pushType: PushType
	package var priority: PushPriority
	package var collapseID: String?
	/// APNs stores an undeliverable push until this time, then discards it.
	package var expiresAt: Date
}
