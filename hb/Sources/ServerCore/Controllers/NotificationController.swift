#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import Hummingbird
import OwlCore

/// `POST /notifications`: validates a sender-authored payload and queues it for the caller's
/// installations, or only those in `installationIDs`. The server keeps no history; content lives
/// only until delivery finishes.
struct NotificationController: Sendable {
	let store: Store
	let queue: DeliveryQueue
	let policy: DeliveryService.Policy
	let now: @Sendable () -> Date

	func addRoutes(to router: some RouterMethods<OwlRequestContext>) {
		router.post(use: create)
	}

	func create(
		_ request: Request,
		context: OwlRequestContext
	) async throws(any Error) -> Response {
		let caller = try context.require(.send)
		let body = try await request.body.collect(upTo: context.maxUploadSize)
		let notification: NotificationRequest
		do {
			notification = try context.requestDecoder.decode(
				NotificationRequest.self,
				from: Data(body.readableBytesView)
			)
		} catch let error as DecodingError {
			// The description names the field, never its value.
			throw OwlHTTPError.invalid(Self.describe(error))
		}
		if let failure = notification.validationFailure { throw OwlHTTPError.invalid(failure) }
		let owl = notification.payload.owl
		guard owl.account == caller.owner else {
			throw OwlHTTPError(
				status: .forbidden,
				body: .init(
					error: "accountMismatch",
					message: "owl.account does not match the caller; Owl only notifies your own phones."
				)
			)
		}
		if let host = Self.host(of: request), owl.server.lowercased() != host {
			throw OwlHTTPError(
				status: .forbidden,
				body: .init(error: "serverMismatch", message: "owl.server does not name this server (\(host)).")
			)
		}
		guard let pushType = notification.payload.pushType else { throw OwlHTTPError.invalid("Unknown push type.") }
		let time = now()
		let lifetime = min(Double(notification.timeToLive ?? Int(policy.lifetime)), policy.lifetime)
		let accepted: NotificationAccepted
		do {
			accepted = try await store.accept(
				Store.Submission(
					requestID: notification.requestID,
					notificationID: owl.id,
					payload: String(decoding: notification.payload.encoded(), as: UTF8.self),
					pushType: pushType,
					priority: notification.effectivePriority,
					collapseID: notification.collapseID,
					expiresAt: time.addingTimeInterval(lifetime),
					installationIDs: notification.installationIDs?.map { $0.lowercased() }
				),
				owner: caller.owner,
				now: time,
				receipts: policy.receipts
			)
		} catch StoreError.unknownInstallations {
			throw OwlHTTPError(
				status: .badRequest,
				body: .init(
					error: "unknownInstallation",
					message: "installationIDs names an installation you do not have. Check GET /me."
				)
			)
		}
		await queue.wake()
		var response = try context.responseEncoder.encode(accepted, from: request, context: context)
		response.status = accepted.duplicate ? .ok : .accepted
		return response
	}

	/// The request's host without a port, from the HTTP/1 `Host` header or HTTP/2 authority.
	static func host(of request: Request) -> String? {
		guard let authority = request.head.authority, !authority.isEmpty else { return nil }
		if authority.hasPrefix("[") {
			return authority.split(separator: "]").first.map { String($0.dropFirst()).lowercased() }
		}
		return authority.split(separator: ":").first.map { $0.lowercased() }
	}

	static func describe(_ error: DecodingError) -> String {
		switch error {
		case .dataCorrupted(let context), .typeMismatch(_, let context), .valueNotFound(_, let context):
			let path = context.codingPath.map(\.stringValue).joined(separator: ".")
			return path.isEmpty ? context.debugDescription : "\(path): \(context.debugDescription)"
		case .keyNotFound(let key, let context):
			let path = (context.codingPath + [key]).map(\.stringValue).joined(separator: ".")
			return "\(path) is required."
		@unknown default:
			return "The request body is not a valid notification."
		}
	}
}
