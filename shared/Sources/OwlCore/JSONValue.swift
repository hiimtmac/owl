/// Any JSON value, for the custom keys an APNs payload carries beside `aps` and `owl`. Integers
/// stay integers, so a value decodes and encodes again without changing.
public enum JSONValue: Codable, Sendable, Equatable {
	case null
	case bool(Bool)
	case integer(Int64)
	case number(Double)
	case string(String)
	case array([JSONValue])
	case object([String: JSONValue])

	public init(from decoder: any Decoder) throws {
		let container = try decoder.singleValueContainer()
		if container.decodeNil() {
			self = .null
		} else if let value = try? container.decode(Bool.self) {
			self = .bool(value)
		} else if let value = try? container.decode(Int64.self) {
			self = .integer(value)
		} else if let value = try? container.decode(Double.self) {
			self = .number(value)
		} else if let value = try? container.decode(String.self) {
			self = .string(value)
		} else if let value = try? container.decode([JSONValue].self) {
			self = .array(value)
		} else {
			self = try .object(container.decode([String: JSONValue].self))
		}
	}

	public func encode(to encoder: any Encoder) throws {
		var container = encoder.singleValueContainer()
		switch self {
		case .null: try container.encodeNil()
		case .bool(let value): try container.encode(value)
		case .integer(let value): try container.encode(value)
		case .number(let value): try container.encode(value)
		case .string(let value): try container.encode(value)
		case .array(let value): try container.encode(value)
		case .object(let value): try container.encode(value)
		}
	}
}

/// A coding key for any string, to read and write keys that are not known in advance.
struct AnyCodingKey: CodingKey, Hashable {
	var stringValue: String
	var intValue: Int? { nil }

	init(_ string: String) {
		stringValue = string
	}

	init?(stringValue: String) {
		self.stringValue = stringValue
	}

	init?(intValue: Int) {
		nil
	}
}

extension KeyedDecodingContainer where Key == AnyCodingKey {
	/// Rejects keys outside `known`, so a payload never silently loses a field.
	func rejectUnknownKeys(
		_ known: Set<String>,
		in object: String
	) throws {
		let unknown = allKeys.map(\.stringValue).filter { !known.contains($0) }.sorted()
		guard unknown.isEmpty else {
			throw DecodingError.dataCorrupted(
				.init(
					codingPath: codingPath,
					debugDescription: "Unsupported \(object) field(s): \(unknown.joined(separator: ", "))."
				)
			)
		}
	}
}
