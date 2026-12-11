package import Hummingbird
package import OwlCore

enum HTTPSFailure: Error {
	case certificateServiceEnded
	case listenersEnded
}

package enum ServerFailure: Error, CustomStringConvertible, Sendable {
	case interactiveAuthorizationRequired
	case authKeyRequired
	case missingTailnet

	package var description: String {
		switch self {
		case .interactiveAuthorizationRequired:
			"Control requested interactive login. Enroll the server with a tagged auth key (--auth-key-file)."
		case .authKeyRequired: "No saved enrollment; pass --auth-key-file for the first start."
		case .missingTailnet: "The network map did not name this node's tailnet."
		}
	}
}

/// An API failure with its status and JSON error body.
package struct OwlHTTPError: HTTPResponseError, Sendable, Equatable {
	package var status: HTTPResponse.Status
	package var body: APIError

	package func response(
		from request: Request,
		context: some RequestContext
	) throws(any Error) -> Response {
		var response = try context.responseEncoder.encode(body, from: request, context: context)
		response.status = status
		return response
	}

	package static func forbidden(_ message: String) -> Self {
		Self(status: .forbidden, body: .init(error: "forbidden", message: message))
	}

	package static func invalid(_ message: String) -> Self {
		Self(status: .badRequest, body: .init(error: "invalidRequest", message: message))
	}

	package static func notFound(_ message: String) -> Self {
		Self(status: .notFound, body: .init(error: "notFound", message: message))
	}
}
