#if canImport(FoundationEssentials)
	package import FoundationEssentials
#else
	package import Foundation
#endif
package import Hummingbird
package import NIOCore
import OwlCore

/// Per-request transport identity and the caller authorized by identity middleware.
package struct OwlRequestContext: RequestContext, RemoteAddressRequestContext {
	package var coreContext: CoreRequestContextStorage
	package let remoteAddress: SocketAddress?
	package var caller: Caller?

	package init(source: ApplicationRequestContextSource) {
		coreContext = .init(source: source)
		remoteAddress = source.channel.remoteAddress
	}

	package var maxUploadSize: Int { 64 * 1024 }
	package var requestDecoder: JSONDecoder { OwlJSON.decoder() }
	package var responseEncoder: JSONEncoder { OwlJSON.encoder() }

	func authenticatedCaller() throws(OwlHTTPError) -> Caller {
		guard let caller else { throw .forbidden("The caller was not identified.") }
		return caller
	}

	func require(_ action: OwlAction) throws(OwlHTTPError) -> Caller {
		let caller = try authenticatedCaller()
		try caller.require(action)
		return caller
	}
}
