package import AsyncHTTPClient
import CryptoExtras
#if canImport(FoundationEssentials)
	package import FoundationEssentials
#else
	package import Foundation
#endif
import NIOCore
import NIOHTTP1

/// Exchanges a service-account assertion for a short-lived Google OAuth access token.
package actor ServiceAccountTokenProvider {
	package enum Failure: Error, Sendable {
		case invalidCredentials
		case exchangeRejected(httpStatus: Int, code: String?)
		case invalidTokenResponse
	}

	private struct Token: Sendable {
		let value: String
		let refreshAt: ContinuousClock.Instant
	}

	private struct TokenResponse: Decodable {
		let accessToken: String
		let expiresIn: Int

		enum CodingKeys: String, CodingKey {
			case accessToken = "access_token"
			case expiresIn = "expires_in"
		}
	}

	private struct ErrorResponse: Decodable {
		let error: String
	}

	private let assertion: ServiceAccountAssertion
	private let execute: HTTPExecutor
	private let now: @Sendable () -> ContinuousClock.Instant
	private var cached: Token?
	private var refresh: Task<Token, any Error>?

	/// Uses the email and private key in a Google service-account JSON credential.
	/// Pass a caller-owned HTTP client configured to disallow redirects.
	package init(credentialsJSON: Data, httpClient: HTTPClient) throws {
		try self.init(credentialsJSON: credentialsJSON, execute: executor(for: httpClient))
	}

	init(
		credentialsJSON: Data,
		execute: @escaping HTTPExecutor,
		now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }
	) throws {
		self.assertion = try ServiceAccountAssertion(credentialsJSON: credentialsJSON)
		self.execute = execute
		self.now = now
	}

	package func accessToken() async throws -> String {
		try Task.checkCancellation()
		if let cached, now() < cached.refreshAt {
			return cached.value
		}

		let pending: Task<Token, any Error>
		if let refresh {
			pending = refresh
		} else {
			pending = Task { [assertion, execute, now] in
				try await Self.exchange(assertion: assertion, execute: execute, now: now)
			}
			refresh = pending
		}

		// The task is shared. Its completion updates the cache even if a waiter was cancelled.
		let result = await pending.result
		if refresh == pending {
			refresh = nil
			cached = try? result.get()
		}
		try Task.checkCancellation()
		return try result.get().value
	}

	private static func exchange(
		assertion: ServiceAccountAssertion,
		execute: HTTPExecutor,
		now: @Sendable () -> ContinuousClock.Instant
	) async throws -> Token {
		let started = now()
		let jwt = try assertion.sign(at: Date())
		// The compact JWT alphabet contains only form-safe characters.
		let form = "grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Ajwt-bearer&assertion=\(jwt)"
		let request = HTTPRequest(
			url: ServiceAccountAssertion.endpoint,
			contentType: "application/x-www-form-urlencoded",
			body: Data(form.utf8),
			authorization: nil
		)

		let response = try await execute(request)
		let body = Data(try await response.body.collect(upTo: 64 * 1024).readableBytesView)
		let status = Int(response.status.code)
		guard (200..<300).contains(status) else {
			let code = (try? JSONDecoder().decode(ErrorResponse.self, from: body))?.error
			throw Failure.exchangeRejected(httpStatus: status, code: code)
		}
		let token = try JSONDecoder().decode(TokenResponse.self, from: body)
		let lifetime = min(token.expiresIn, 3600)
		guard !token.accessToken.isEmpty, lifetime > 0,
			now() < started.advanced(by: .seconds(lifetime))
		else {
			throw Failure.invalidTokenResponse
		}
		let refreshLead = min(60, lifetime / 10)
		return Token(value: token.accessToken, refreshAt: started.advanced(by: .seconds(lifetime - refreshLead)))
	}
}

private struct ServiceAccountAssertion: Sendable {
	static let endpoint = "https://oauth2.googleapis.com/token"
	static let scope = "https://www.googleapis.com/auth/firebase.messaging"

	private struct Credentials: Decodable {
		let clientEmail: String
		let privateKey: String
		let privateKeyID: String?

		enum CodingKeys: String, CodingKey {
			case clientEmail = "client_email"
			case privateKey = "private_key"
			case privateKeyID = "private_key_id"
		}
	}

	private struct Header: Encodable {
		let alg = "RS256"
		let typ = "JWT"
		let kid: String?
	}

	private struct Claims: Encodable {
		let iss: String
		let aud: String
		let scope: String
		let iat: Int64
		let exp: Int64
	}

	private let email: String
	private let keyID: String?
	private let key: _RSA.Signing.PrivateKey

	init(credentialsJSON: Data) throws {
		guard let credentials = try? JSONDecoder().decode(Credentials.self, from: credentialsJSON),
			!credentials.clientEmail.isEmpty,
			let key = try? _RSA.Signing.PrivateKey(pemRepresentation: credentials.privateKey)
		else {
			throw ServiceAccountTokenProvider.Failure.invalidCredentials
		}
		self.email = credentials.clientEmail
		self.keyID = credentials.privateKeyID
		self.key = key
	}

	func sign(at date: Date) throws -> String {
		let seconds = Int64(date.timeIntervalSince1970)
		let encoder = JSONEncoder()
		let header = try encoder.encode(Header(kid: keyID))
		let claims = try encoder.encode(
			Claims(iss: email, aud: Self.endpoint, scope: Self.scope, iat: seconds, exp: seconds + 3600)
		)
		let input = "\(Self.base64URL(header)).\(Self.base64URL(claims))"
		// RS256 mandates PKCS#1 v1.5 with SHA-256, the data overload's digest.
		let signature = try key.signature(for: Data(input.utf8), padding: .insecurePKCS1v1_5)
		return "\(input).\(Self.base64URL(signature.rawRepresentation))"
	}

	private static func base64URL(_ bytes: Data) -> String {
		bytes.base64EncodedString()
			.replacing("+", with: "-")
			.replacing("/", with: "_")
			.replacing("=", with: "")
	}
}
