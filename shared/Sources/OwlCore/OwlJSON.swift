#if canImport(FoundationEssentials)
	public import FoundationEssentials
#else
	public import Foundation
#endif

/// The API's JSON conventions: camel-case keys and RFC 3339 dates with millisecond precision.
public enum OwlJSON {
	public static func encoder() -> JSONEncoder {
		let encoder = JSONEncoder()
		encoder.dateEncodingStrategy = .custom { date, encoder in
			var container = encoder.singleValueContainer()
			try container.encode(date.formatted(dateStyle))
		}
		encoder.outputFormatting = [.sortedKeys]
		return encoder
	}

	public static func decoder() -> JSONDecoder {
		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .custom { decoder in
			let container = try decoder.singleValueContainer()
			let text = try container.decode(String.self)
			if let date = try? dateStyle.parse(text) { return date }
			if let date = try? Date.ISO8601FormatStyle().parse(text) { return date }
			throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected an RFC 3339 date.")
		}
		return decoder
	}

	private static let dateStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
}

/// The body of every error response.
public struct APIError: Codable, Sendable, Equatable, Error {
	/// A stable code such as `forbidden` or `invalidRequest`.
	public var error: String
	public var message: String

	public init(error: String, message: String) {
		self.error = error
		self.message = message
	}
}

/// The API's paths, relative to the server's base URL.
public enum OwlPath {
	public static let health = "/health"
	public static let me = "/me"
	public static let installations = "/installations"
	public static let notifications = "/notifications"

	public static func installation(_ id: String) -> String { "\(installations)/\(id)" }
}
