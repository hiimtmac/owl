import Foundation
import OwlCore

/// The Owl API over a `URLSession` that routes the server's host through the embedded node.
struct OwlAPIClient: Sendable {
	let server: URL
	let session: URLSession

	func account() async throws(any Error) -> Account {
		try await call("GET", OwlPath.me)
	}

	func register(
		installation id: String,
		_ registration: InstallationRegistration
	) async throws(any Error) -> Installation {
		try await call("PUT", OwlPath.installation(id), body: registration)
	}

	func unregister(installation id: String) async throws(any Error) {
		_ = try await data("DELETE", OwlPath.installation(id), body: nil)
	}

	func notify(_ request: NotificationRequest) async throws(any Error) -> NotificationAccepted {
		try await call("POST", OwlPath.notifications, body: request)
	}

	private func call<Response: Decodable>(_ method: String, _ path: String) async throws(any Error) -> Response {
		try await OwlJSON.decoder().decode(Response.self, from: data(method, path, body: nil))
	}

	private func call<Response: Decodable>(
		_ method: String,
		_ path: String,
		body: some Encodable
	) async throws(any Error) -> Response {
		let bytes = try await data(method, path, body: OwlJSON.encoder().encode(body))
		return try OwlJSON.decoder().decode(Response.self, from: bytes)
	}

	private func data(_ method: String, _ path: String, body: Data?) async throws(any Error) -> Data {
		guard let url = URL(string: server.absoluteString + path) else { throw APIClientError.invalidURL }
		var request = URLRequest(url: url)
		request.httpMethod = method
		request.setValue("application/json", forHTTPHeaderField: "Accept")
		if let body {
			request.httpBody = body
			request.setValue("application/json", forHTTPHeaderField: "Content-Type")
		}
		let (data, response) = try await session.data(for: request)
		let status = (response as? HTTPURLResponse)?.statusCode ?? 0
		guard (200..<300).contains(status) else {
			throw APIClientError.status(status, try? OwlJSON.decoder().decode(APIError.self, from: data))
		}
		return data
	}
}

enum APIClientError: Error, CustomStringConvertible {
	case invalidURL
	case status(Int, APIError?)

	var description: String {
		switch self {
		case .invalidURL: "The server URL is invalid."
		case .status(let status, let error): error?.message ?? "The server returned HTTP \(status)."
		}
	}
}
