package import APNS
import APNSCore
import Crypto
#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import OwlCore

/// Relays payloads with APNSwift: one token-authenticated client per APNs environment, chosen by
/// each installation's registration.
package struct APNSPushSender: PushSender {
	package struct Credentials: Sendable {
		/// The `.p8` signing key's PEM text.
		package var privateKey: String
		package var keyID: String
		package var teamID: String
		/// The app's bundle ID, which APNs calls the topic.
		package var topic: String

		package init(
			privateKey: String,
			keyID: String,
			teamID: String,
			topic: String
		) {
			self.privateKey = privateKey
			self.keyID = keyID
			self.teamID = teamID
			self.topic = topic
		}
	}

	/// The clients are a `Service`; run them in the server's service group so they shut down
	/// with it.
	package let clients: APNSClients
	let topic: String

	package init(_ credentials: Credentials) throws(any Error) {
		let key = try P256.Signing.PrivateKey(pemRepresentation: credentials.privateKey)
		clients = APNSClients()
		let authentication = APNSClientConfiguration.AuthenticationMethod.jwt(
			privateKey: key,
			keyIdentifier: credentials.keyID,
			teamIdentifier: credentials.teamID
		)
		// The payload encoder's options, so the bytes Apple receives are the bytes validated.
		for (environment, id) in [
			(APNSCore.APNSEnvironment.production, APNSClients.ID.production), (.development, .development),
		] {
			clients.use(
				APNSClientConfiguration(authenticationMethod: authentication, environment: environment),
				requestEncoder: APNSPayload.encoder(),
				as: id
			)
		}
		topic = credentials.topic
	}

	package func send(_ push: Push) async -> PushOutcome {
		guard let environment = push.environment else {
			return .rejected(reason: "MissingAPNSEnvironment", retireToken: false)
		}
		let client = clients.client(environment == .production ? .production : .development)
		let request: APNSRequest<RelayedPayload>
		do {
			request = try Self.request(for: push, topic: topic)
		} catch {
			return .rejected(reason: "InvalidStoredPayload", retireToken: false)
		}
		do {
			let response = try await client.send(request)
			return .accepted(messageID: response.apnsID?.uuidString)
		} catch let error as APNSError {
			return Self.outcome(status: error.responseStatus, reason: error.reason?.reason)
		} catch {
			// The request may or may not have reached Apple; resubmitting is safer than losing it.
			return .retry(reason: "transport: \(error)")
		}
	}

	/// The payload as stored, with headers from the request's delivery options.
	static func request(
		for push: Push,
		topic: String
	) throws(any Error) -> APNSRequest<RelayedPayload> {
		let priority: APNSPriority =
			switch push.priority {
			case .immediate: .immediately
			case .normal: .consideringDevicePower
			case .low: .prioritizeDevicePower
			}
		return try APNSRequest(
			message: RelayedPayload(value: JSONDecoder().decode(JSONValue.self, from: Data(push.payload.utf8))),
			deviceToken: push.token,
			pushType: push.pushType == .background ? .background : .alert,
			expiration: .timeIntervalSince1970InSeconds(Int(push.expiresAt.timeIntervalSince1970)),
			priority: priority,
			apnsID: nil,
			topic: topic,
			collapseID: push.collapseID
		)
	}

	/// Classifies an APNs error response, following Apple's "Handling notification responses
	/// from APNs".
	static func outcome(
		status: Int,
		reason: String?
	) -> PushOutcome {
		let reason = reason ?? "HTTP \(status)"
		switch reason {
		case "BadDeviceToken", "Unregistered", "DeviceTokenNotForTopic", "ExpiredToken":
			return .rejected(reason: reason, retireToken: true)
		case "TooManyRequests", "InternalServerError", "ServiceUnavailable", "Shutdown", "IdleTimeout",
			"ExpiredProviderToken", "TooManyProviderTokenUpdates":
			return .retry(reason: reason)
		default:
			return status >= 500 || status == 429
				? .retry(reason: reason) : .rejected(reason: reason, retireToken: false)
		}
	}
}

/// A validated payload relayed without modification.
struct RelayedPayload: APNSMessage {
	let value: JSONValue

	func encode(to encoder: any Encoder) throws {
		try value.encode(to: encoder)
	}
}
