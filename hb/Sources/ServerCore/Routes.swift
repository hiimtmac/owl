#if canImport(FoundationEssentials)
	package import FoundationEssentials
#else
	package import Foundation
#endif
package import Hummingbird
import Logging

/// Composes middleware and controllers; endpoint behavior belongs to each controller.
package struct OwlRoutes: Sendable {
	let store: Store
	let queue: DeliveryQueue
	let resolver: any PeerResolver
	let authorizer: Authorizer
	let fcmEnabled: Bool
	let policy: DeliveryService.Policy
	let now: @Sendable () -> Date

	package init(
		store: Store,
		queue: DeliveryQueue,
		resolver: any PeerResolver,
		authorizer: Authorizer,
		fcmEnabled: Bool = false,
		policy: DeliveryService.Policy = DeliveryService.Policy(),
		now: @escaping @Sendable () -> Date = { Date() }
	) {
		self.store = store
		self.queue = queue
		self.resolver = resolver
		self.authorizer = authorizer
		self.fcmEnabled = fcmEnabled
		self.policy = policy
		self.now = now
	}

	package func router() -> Router<OwlRequestContext> {
		let router = Router(context: OwlRequestContext.self)
		// Method and path only: headers and bodies can carry tokens and message text.
		router.add(middleware: LogRequestsMiddleware(.info))
		router.add(middleware: ErrorMiddleware())
		router.get("/health") { _, _ in "ok\n" }
		let api = router.group()
		api.add(middleware: IdentityMiddleware(resolver: resolver, authorizer: authorizer))
		AccountController(store: store).addRoutes(to: api)
		InstallationController(store: store, fcmEnabled: fcmEnabled, now: now).addRoutes(
			to: api.group("/installations")
		)
		NotificationController(store: store, queue: queue, policy: policy, now: now).addRoutes(
			to: api.group("/notifications")
		)
		return router
	}
}
