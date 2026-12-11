public import Hummingbird
import OwlCore

struct AccountController: Sendable {
	let store: Store

	func addRoutes(to router: some RouterMethods<OwlRequestContext>) {
		router.get("/me", use: get)
	}

	func get(
		_ request: Request,
		context: OwlRequestContext
	) async throws(any Error) -> Account {
		let caller = try context.authenticatedCaller()
		return try await Account(
			id: caller.owner,
			loginName: caller.loginName,
			displayName: caller.displayName,
			node: caller.hostname,
			actions: caller.actions.sorted(),
			installations: store.installations(owner: caller.owner)
		)
	}
}

extension Account: @retroactive ResponseEncodable {}
