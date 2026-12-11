package import AsyncHTTPClient
#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import NIOCore
import NIOHTTP1

/// Submits data messages using an OAuth access token.
/// Pass a caller-owned HTTP client configured to disallow redirects.
package struct FCMClient: Sendable {
	package enum Priority: String, Encodable, Sendable {
		case normal = "NORMAL"
		case high = "HIGH"
	}

	package struct Message: Encodable, Sendable {
		let token: String
		let data: [String: String]
		let android: Android

		struct Android: Encodable, Sendable {
			let priority: Priority
			let ttl: String?
			let collapseKey: String?
		}

		package init(
			token: String,
			data: [String: String],
			priority: Priority = .normal,
			timeToLiveSeconds: UInt32? = nil,
			collapseKey: String? = nil
		) {
			self.token = token
			self.data = data
			self.android = Android(
				priority: priority,
				ttl: timeToLiveSeconds.map { "\($0)s" },
				collapseKey: collapseKey
			)
		}
	}

	package struct Receipt: Decodable, Sendable {
		/// The resource name returned when FCM accepts the message.
		package let name: String
	}

	package enum Failure: Error, Sendable {
		case invalidProjectID
		/// Canonical Google status, FCM-specific error code, and the raw Retry-After header if present.
		case rejected(httpStatus: Int, status: String?, fcmCode: String?, retryAfter: String?)
	}

	private struct Request: Encodable {
		let message: Message
	}

	private struct ErrorResponse: Decodable {
		struct Status: Decodable {
			struct Detail: Decodable {
				let type: String?
				let errorCode: String?

				enum CodingKeys: String, CodingKey {
					case type = "@type"
					case errorCode
				}
			}
			let status: String?
			let details: [Detail]?
		}
		let error: Status
	}

	private let endpoint: String
	private let accessToken: @Sendable () async throws -> String
	private let execute: HTTPExecutor

	package init(
		projectID: String,
		httpClient: HTTPClient,
		accessToken: @escaping @Sendable () async throws -> String
	) throws {
		try self.init(projectID: projectID, accessToken: accessToken, execute: executor(for: httpClient))
	}

	init(
		projectID: String,
		accessToken: @escaping @Sendable () async throws -> String,
		execute: @escaping HTTPExecutor
	) throws {
		guard !projectID.isEmpty,
			projectID.utf8.allSatisfy({
				(97...122).contains($0) || (48...57).contains($0) || $0 == 45
			})
		else {
			throw Failure.invalidProjectID
		}
		self.endpoint = "https://fcm.googleapis.com/v1/projects/\(projectID)/messages:send"
		self.accessToken = accessToken
		self.execute = execute
	}

	package func send(_ message: Message) async throws -> Receipt {
		let encoder = JSONEncoder()
		encoder.outputFormatting = .withoutEscapingSlashes
		let request = HTTPRequest(
			url: endpoint,
			contentType: "application/json",
			body: try encoder.encode(Request(message: message)),
			authorization: "Bearer \(try await accessToken())"
		)
		let response = try await execute(request)
		let body = Data(try await response.body.collect(upTo: 64 * 1024).readableBytesView)
		let status = Int(response.status.code)
		guard (200..<300).contains(status) else {
			let parsed = try? JSONDecoder().decode(ErrorResponse.self, from: body)
			let fcmDetail = parsed?.error.details?.first {
				$0.type == "type.googleapis.com/google.firebase.fcm.v1.FcmError"
			}
			throw Failure.rejected(
				httpStatus: status,
				status: parsed?.error.status,
				fcmCode: fcmDetail?.errorCode,
				retryAfter: response.headers.first(name: "Retry-After")
			)
		}
		return try JSONDecoder().decode(Receipt.self, from: body)
	}
}

struct HTTPRequest: Sendable {
	let url: String
	let contentType: String
	let body: Data
	let authorization: String?
}

typealias HTTPExecutor = @Sendable (HTTPRequest) async throws -> HTTPClientResponse

func executor(for client: HTTPClient) -> HTTPExecutor {
	{ request in
		var post = HTTPClientRequest(url: request.url)
		post.method = .POST
		post.headers.add(name: "Content-Type", value: request.contentType)
		if let authorization = request.authorization {
			post.headers.add(name: "Authorization", value: authorization)
		}
		post.body = .bytes(request.body)
		return try await client.execute(post, timeout: .seconds(30))
	}
}
