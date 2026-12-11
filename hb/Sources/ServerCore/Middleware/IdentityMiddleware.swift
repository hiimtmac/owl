import Hummingbird

/// Resolves the caller on every request, so a policy change takes effect on the next request
/// even over a pooled connection, then rejects anyone the authorizer does not accept.
struct IdentityMiddleware: RouterMiddleware {
	typealias Context = OwlRequestContext

	let resolver: any PeerResolver
	let authorizer: Authorizer

	init(
		resolver: any PeerResolver,
		authorizer: Authorizer
	) {
		self.resolver = resolver
		self.authorizer = authorizer
	}

	@concurrent
	func handle(
		_ request: Request,
		context: OwlRequestContext,
		next: @concurrent (Request, OwlRequestContext) async throws(any Error) -> Response
	) async throws(any Error) -> Response {
		var context = context
		context.caller = try await authorizer.authorize(resolver.peer(for: request, context: context))
		return try await next(request, context)
	}
}
