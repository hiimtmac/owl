#if canImport(FoundationEssentials)
	public import FoundationEssentials
#else
	public import Foundation
#endif

/// An installation as the server reports it. The full token is never returned.
public struct Installation: Codable, Sendable, Equatable, Identifiable {
	public var id: String
	public var name: String?
	public var provider: PushProvider
	public var environment: APNSEnvironment?
	/// The last eight characters of the current token, to tell tokens apart.
	public var tokenSuffix: String
	public var registeredAt: Date
	public var updatedAt: Date

	public init(
		id: String,
		name: String?,
		provider: PushProvider,
		environment: APNSEnvironment?,
		tokenSuffix: String,
		registeredAt: Date,
		updatedAt: Date
	) {
		self.id = id
		self.name = name
		self.provider = provider
		self.environment = environment
		self.tokenSuffix = tokenSuffix
		self.registeredAt = registeredAt
		self.updatedAt = updatedAt
	}
}
