import Hummingbird
import Logging
import OwlCore

/// Preserves Hummingbird's HTTP statuses while giving every API error Owl's JSON shape.
struct ErrorMiddleware: RouterMiddleware {
	typealias Context = OwlRequestContext

	@concurrent
	func handle(
		_ request: Request,
		context: OwlRequestContext,
		next: @concurrent (Request, OwlRequestContext) async throws(any Error) -> Response
	) async throws(any Error) -> Response {
		do {
			return try await next(request, context)
		} catch let error as OwlHTTPError {
			throw error
		} catch let error as any HTTPResponseError {
			var response = try error.response(from: request, context: context)
			let code: String
			switch error.status {
			case .badRequest: code = "invalidRequest"
			case .notFound: code = "notFound"
			case .contentTooLarge: code = "payloadTooLarge"
			default: code = "httpError"
			}
			let body = APIError(error: code, message: error.status.reasonPhrase)
			let encoded = try context.responseEncoder.encode(body, from: request, context: context)
			response.body = encoded.body
			response.headers[.contentType] = encoded.headers[.contentType]
			response.headers[.contentLength] = encoded.headers[.contentLength]
			return response
		} catch {
			if Task.isCancelled { throw error }
			context.logger.debug("Request failed", metadata: ["error": "\(error)"])
			throw OwlHTTPError(
				status: .serviceUnavailable,
				body: .init(error: "unavailable", message: "The server could not complete the request; retry later.")
			)
		}
	}
}
