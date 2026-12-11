#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
public import Hummingbird
import OwlCore

struct InstallationController: Sendable {
	let store: Store
	let fcmEnabled: Bool
	let now: @Sendable () -> Date

	func addRoutes(to router: some RouterMethods<OwlRequestContext>) {
		router.put(":id", use: register)
		router.delete(":id", use: unregister)
	}

	func register(
		_ request: Request,
		context: OwlRequestContext
	) async throws(any Error) -> Installation {
		let caller = try context.require(.register)
		let id = try context.parameters.require("id").lowercased()
		guard InstallationRegistration.isValidID(id) else {
			throw OwlHTTPError.invalid("The installation ID must be a UUID.")
		}
		let registration = try await request.decode(as: InstallationRegistration.self, context: context)
		guard registration.isValid else {
			throw OwlHTTPError.invalid("Invalid token, environment, or name for the specified push provider.")
		}
		guard registration.provider != .fcm || fcmEnabled else {
			throw OwlHTTPError.invalid("FCM registration is disabled on this server.")
		}
		return try await store.register(
			installation: id,
			registration,
			owner: caller.owner,
			node: caller.hostname,
			now: now()
		)
	}

	func unregister(
		_ request: Request,
		context: OwlRequestContext
	) async throws(any Error) -> Response {
		let caller = try context.require(.register)
		let id = try context.parameters.require("id").lowercased()
		guard try await store.unregister(installation: id, owner: caller.owner) else {
			throw OwlHTTPError.notFound("You have no installation with this ID.")
		}
		return Response(status: .noContent)
	}
}

extension Installation: @retroactive ResponseEncodable {}
