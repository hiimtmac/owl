#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif

/// The service that delivers pushes to an installation.
public enum PushProvider: String, Codable, Sendable {
	case apns, fcm
}

/// `PUT /installations/{id}`: registers or updates the caller's installation and push token.
/// The installation ID is a UUID the app generates once per sign-in.
public struct InstallationRegistration: Codable, Sendable, Equatable {
	/// Hexadecimal for APNs or an opaque, case-sensitive string for FCM.
	public var token: String
	public var provider: PushProvider
	/// Required for APNs and omitted for FCM.
	public var environment: APNSEnvironment?
	/// A friendly name such as "Taylor's iPhone", shown in status.
	public var name: String?

	public init(
		token: String,
		provider: PushProvider,
		environment: APNSEnvironment? = nil,
		name: String? = nil
	) {
		self.token = token
		self.provider = provider
		self.environment = environment
		self.name = name
	}

	/// The APNs token and installation name limits the server enforces.
	public static let maximumTokenLength = 200
	public static let maximumNameLength = 100

	public var isValid: Bool {
		guard (name?.count ?? 0) <= Self.maximumNameLength else { return false }
		switch provider {
		case .apns:
			return environment != nil && (32...Self.maximumTokenLength).contains(token.utf8.count)
				&& token.utf8.allSatisfy { (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }
		case .fcm:
			return environment == nil && (1...4096).contains(token.utf8.count)
				&& token.utf8.allSatisfy { (33...126).contains($0) }
		}
	}

	public static func isValidID(_ id: String) -> Bool {
		UUID(uuidString: id) != nil
	}
}
