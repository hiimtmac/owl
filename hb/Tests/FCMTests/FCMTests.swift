import AsyncHTTPClient
import CryptoExtras
@testable import FCM
#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import NIOCore
import NIOHTTP1
import Synchronization
import Testing

@Suite struct FCMTests {
	@Test func sendsDataMessage() async throws {
		let client = try FCMClient(projectID: "owl-test", accessToken: { "access-token" }) { request in
			#expect(request.url == "https://fcm.googleapis.com/v1/projects/owl-test/messages:send")
			#expect(request.authorization == "Bearer access-token")
			#expect(request.contentType == "application/json")
			let message = try JSONDecoder().decode(MessageEnvelope.self, from: request.body).message
			#expect(message.token == "opaque-token")
			#expect(message.data == ["title": "Build finished"])
			#expect(message.notification == nil)
			#expect(message.android == ["priority": "HIGH", "ttl": "42s", "collapseKey": "build"])
			return response(#"{"name":"projects/owl-test/messages/1"}"#)
		}
		let receipt = try await client.send(
			.init(
				token: "opaque-token",
				data: ["title": "Build finished"],
				priority: .high,
				timeToLiveSeconds: 42,
				collapseKey: "build"
			)
		)
		#expect(receipt.name == "projects/owl-test/messages/1")
	}

	@Test func exposesProviderError() async throws {
		let client = try FCMClient(projectID: "owl-test", accessToken: { "access-token" }) { _ in
			HTTPClientResponse(
				status: .notFound,
				headers: ["Retry-After": "30"],
				body: .bytes(
					ByteBuffer(
						string: """
							{"error":{"status":"NOT_FOUND","details":[
							  {"@type":"type.googleapis.com/google.rpc.BadRequest","fieldViolations":[]},
							  {"@type":"type.googleapis.com/google.firebase.fcm.v1.FcmError","errorCode":"UNREGISTERED"}
							]}}
							"""
					)
				)
			)
		}
		do {
			_ = try await client.send(.init(token: "opaque-token", data: [:]))
			Issue.record("Expected an FCM rejection")
		} catch FCMClient.Failure.rejected(let code, let status, let fcmCode, let retryAfter) {
			#expect(code == 404)
			#expect(status == "NOT_FOUND")
			#expect(fcmCode == "UNREGISTERED")
			#expect(retryAfter == "30")
		}
	}

	@Test func signsAndCachesOAuthToken() async throws {
		let key = try _RSA.Signing.PrivateKey(keySize: .bits2048)
		let credentials = try credentialsJSON(for: key)
		let clock = Mutex(ContinuousClock.now)
		let exchanges = Mutex(0)
		let provider = try ServiceAccountTokenProvider(
			credentialsJSON: credentials,
			execute: { request in
				let exchange = exchanges.withLock {
					$0 += 1
					return $0
				}
				#expect(request.url == "https://oauth2.googleapis.com/token")
				#expect(request.contentType == "application/x-www-form-urlencoded")
				#expect(request.authorization == nil)
				let prefix = "grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Ajwt-bearer&assertion="
				let form = String(decoding: request.body, as: UTF8.self)
				try #require(form.hasPrefix(prefix))
				try verifyAssertion(String(form.dropFirst(prefix.count)), with: key.publicKey)
				return response(#"{"access_token":"token-\#(exchange)","expires_in":3600}"#)
			},
			now: { clock.withLock { $0 } }
		)

		async let first = provider.accessToken()
		async let second = provider.accessToken()
		let tokens = try await [first, second]
		#expect(tokens == ["token-1", "token-1"])
		clock.withLock { $0 = $0.advanced(by: .seconds(3539)) }
		#expect(try await provider.accessToken() == "token-1")
		clock.withLock { $0 = $0.advanced(by: .seconds(1)) }
		#expect(try await provider.accessToken() == "token-2")
		#expect(exchanges.withLock { $0 } == 2)
	}

	@Test func retriesRefreshAfterOAuthFailure() async throws {
		let key = try _RSA.Signing.PrivateKey(keySize: .bits2048)
		let exchanges = Mutex(0)
		let provider = try ServiceAccountTokenProvider(credentialsJSON: credentialsJSON(for: key)) { _ in
			let exchange = exchanges.withLock {
				$0 += 1
				return $0
			}
			if exchange == 1 {
				return response(#"{"error":"invalid_grant","error_description":"private detail"}"#, status: .badRequest)
			}
			return response(#"{"access_token":"recovered","expires_in":3600}"#)
		}
		do {
			_ = try await provider.accessToken()
			Issue.record("Expected an OAuth rejection")
		} catch ServiceAccountTokenProvider.Failure.exchangeRejected(let status, let code) {
			#expect(status == 400)
			#expect(code == "invalid_grant")
		}
		#expect(try await provider.accessToken() == "recovered")
	}
}

private func response(_ json: String, status: HTTPResponseStatus = .ok) -> HTTPClientResponse {
	HTTPClientResponse(status: status, body: .bytes(ByteBuffer(string: json)))
}

private func credentialsJSON(for key: _RSA.Signing.PrivateKey) throws -> Data {
	try JSONEncoder().encode([
		"client_email": "owl@example.iam.gserviceaccount.com",
		"private_key_id": "test-key",
		"private_key": key.pkcs8PEMRepresentation,
		"token_uri": "https://example.invalid/ignored",
	])
}

private func verifyAssertion(_ jwt: String, with key: _RSA.Signing.PublicKey) throws {
	let parts = jwt.split(separator: ".")
	try #require(parts.count == 3)
	let decoder = JSONDecoder()
	let header = try decoder.decode([String: String].self, from: decodeSegment(parts[0]))
	let claims = try decoder.decode(AssertionClaims.self, from: decodeSegment(parts[1]))
	#expect(header == ["alg": "RS256", "typ": "JWT", "kid": "test-key"])
	#expect(claims.iss == "owl@example.iam.gserviceaccount.com")
	#expect(claims.aud == "https://oauth2.googleapis.com/token")
	#expect(claims.scope == "https://www.googleapis.com/auth/firebase.messaging")
	#expect(claims.exp - claims.iat == 3600)
	let signed = Data(parts.prefix(2).joined(separator: ".").utf8)
	let signature = _RSA.Signing.RSASignature(rawRepresentation: try decodeSegment(parts[2]))
	#expect(key.isValidSignature(signature, for: signed, padding: .insecurePKCS1v1_5))
}

private func decodeSegment(_ segment: Substring) throws -> Data {
	let base64 = segment.replacing("-", with: "+").replacing("_", with: "/")
	let padding = String(repeating: "=", count: (4 - base64.utf8.count % 4) % 4)
	return try #require(Data(base64Encoded: base64 + padding))
}

private struct MessageEnvelope: Decodable {
	struct Message: Decodable {
		let token: String
		let data: [String: String]
		let notification: [String: String]?
		let android: [String: String]
	}

	let message: Message
}

private struct AssertionClaims: Decodable {
	let iss: String
	let aud: String
	let scope: String
	let iat: Int64
	let exp: Int64
}
