import OwlCore
import Testing

@testable import ServerCore

@Suite("Capability authorization")
struct AuthorizerTests {
	static let capability = "owl.example.com/cap/notifications"
	let authorizer = Authorizer(capability: capability, tailnet: "example.ts.net")

	static func peer(
		_ values: [String],
		tags: [String] = [],
		user: Int64 = 7
	) -> PeerSnapshot {
		PeerSnapshot(
			userID: user,
			loginName: "taylor@example.com",
			displayName: "Taylor",
			hostname: "laptop",
			tags: tags,
			capabilities: [capability: values]
		)
	}

	@Test("A self grant yields its actions and a tailnet-scoped owner")
	func grantsActions() throws(any Error) {
		let caller = try authorizer.authorize(
			Self.peer([#"{"actions":["register","send"],"recipient":"self"}"#])
		)
		#expect(caller.actions == [.register, .send])
		#expect(caller.owner == "example.ts.net/7")
	}

	@Test("Unknown peers, tagged nodes and nodes without grants are rejected")
	func rejections() {
		#expect(throws: OwlHTTPError.self) { try authorizer.authorize(nil) }
		#expect(throws: OwlHTTPError.self) {
			try authorizer.authorize(Self.peer([#"{"actions":["send"],"recipient":"self"}"#], tags: ["tag:ci"]))
		}
		#expect(throws: OwlHTTPError.self) {
			try authorizer.authorize(
				PeerSnapshot(userID: 1, loginName: "a", displayName: "a", hostname: "h", capabilities: [:])
			)
		}
		#expect(throws: OwlHTTPError.self) {
			try authorizer.authorize(
				PeerSnapshot(
					userID: 1,
					loginName: "a",
					displayName: "a",
					hostname: "h",
					capabilities: ["other.example.com/cap": [#"{"actions":["send"],"recipient":"self"}"#]]
				)
			)
		}
	}

	@Test("Malformed values, other recipients and unknown actions confer nothing; valid values add up")
	func combination() throws(any Error) {
		let actions = Authorizer.actions(in: [
			"not json",
			#"{"actions":"send","recipient":"self"}"#,
			#"{"actions":["history"],"recipient":"everyone"}"#,
			#"{"actions":["history"]}"#,
			// The removed history action is an unknown action and confers nothing.
			#"{"actions":["history"],"recipient":"self"}"#,
			#"{"actions":["send","delete"],"recipient":"self"}"#,
			#"{"actions":["register"],"recipient":"self"}"#,
		])
		#expect(actions == [.send, .register])
		let caller = try authorizer.authorize(Self.peer([#"{"actions":["send"],"recipient":"self"}"#]))
		#expect(throws: OwlHTTPError.self) { try caller.require(.register) }
		try caller.require(.send)
	}
}
