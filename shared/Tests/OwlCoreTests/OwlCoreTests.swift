#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import OwlCore
import Testing

@Suite("Owl API bodies")
struct OwlAPITests {
	static let metadata = OwlMetadata(
		id: "n-1",
		sentAt: Date(timeIntervalSince1970: 1_800_000_000.125),
		account: "example.ts.net/123",
		server: "owl.example.ts.net",
		url: "https://github.com/example/repo/pull/1",
		origin: NotificationOrigin(machine: "build", project: "repo", agent: "claude"),
		ssh: SSHContext(host: "build.example.ts.net", user: "taylor", tmuxSession: "agent")
	)

	@Test("Dates round-trip with millisecond precision")
	func dates() throws(any Error) {
		let accepted = NotificationAccepted(
			id: "n",
			acceptedAt: Date(timeIntervalSince1970: 1_800_000_000.125),
			duplicate: false,
			installationCount: 2
		)
		let data = try OwlJSON.encoder().encode(accepted)
		let text = String(decoding: data, as: UTF8.self)
		#expect(text.contains("\"acceptedAt\":\"2027-01-15T08:00:00.125Z\""))
		let decoded = try OwlJSON.decoder().decode(NotificationAccepted.self, from: data)
		#expect(abs(decoded.acceptedAt.timeIntervalSince(accepted.acceptedAt)) < 0.001)
	}

	@Test("SSH context defaults to port 22 and renders an attach command")
	func sshContext() throws(any Error) {
		let ssh = try OwlJSON.decoder().decode(SSHContext.self, from: Data(#"{"host":"build"}"#.utf8))
		#expect(ssh.port == 22)
		#expect(ssh.command == "ssh build")
		let full = SSHContext(host: "build.example.ts.net", user: "taylor", port: 2222, tmuxSession: "agent")
		#expect(full.command == "ssh -p 2222 -t taylor@build.example.ts.net tmux new-session -A -s agent")
	}

	@Test("Owl's alert encodes APNs keys, metadata and the extension flag")
	func alertEncoding() throws(any Error) {
		var payload = APNSPayload.alert(title: "Claude needs you", body: "Review https://x/y", owl: Self.metadata)
		payload.custom["com.example"] = .object(["n": .integer(3), "ok": .bool(true)])
		let text = try String(decoding: payload.encoded(), as: UTF8.self)
		#expect(text.contains(#""mutable-content":1"#))
		#expect(text.contains(#""interruption-level":"time-sensitive""#))
		#expect(text.contains(#""sound":"default""#))
		#expect(text.contains(#""thread-id":"repo""#))
		#expect(text.contains(#""sentAt":"2027-01-15T08:00:00.125Z""#))
		#expect(text.contains(#""v":1"#))
		#expect(text.contains("https://x/y"), "slashes are not escaped, so measured size equals sent size")
		#expect(text.contains(#""com.example":{"n":3,"ok":true}"#))
		#expect(!text.contains("requestID"))
		let decoded = try JSONDecoder().decode(APNSPayload.self, from: Data(text.utf8))
		#expect(decoded == payload)
		#expect(decoded.pushType == .alert)
		#expect(payload.validationFailure == nil)
	}

	@Test("Decoding rejects unsupported aps and owl fields instead of dropping them")
	func strictDecoding() {
		let owl =
			#""owl":{"v":1,"id":"a","sentAt":"2027-01-15T08:00:00Z","account":"t/1","server":"owl.example.ts.net"}"#
		let accepted = #"{"aps":{"alert":"hi","content-available":1},\#(owl),"extra":[1,2.5,null]}"#
		#expect(throws: Never.self) { try JSONDecoder().decode(APNSPayload.self, from: Data(accepted.utf8)) }
		for bad in [
			#"{"aps":{"alert":"hi","content-state":{}},\#(owl)}"#,
			#"{"aps":{"alert":{"tittle":"x"}},\#(owl)}"#,
			#"{"aps":{"alert":"hi","mutable-content":2},\#(owl)}"#,
			#"{"aps":{"alert":"hi"}}"#,
			#"{"aps":{"alert":"hi"},"owl":{"v":2,"id":"a","sentAt":"2027-01-15T08:00:00Z","account":"t/1","server":"s"}}"#,
			#"{"aps":{"alert":"hi"},"owl":{"v":1,"id":"a","sentAt":"2027-01-15T08:00:00Z","account":"t/1","server":"s","x":1}}"#,
		] {
			#expect(throws: DecodingError.self, "\(bad)") {
				try JSONDecoder().decode(APNSPayload.self, from: Data(bad.utf8))
			}
		}
	}

	@Test("Custom integers and strings survive a round trip unchanged")
	func customRoundTrip() throws(any Error) {
		let text = #"{"a":[1,-2,3.25,"x",null,{"b":false}]}"#
		let value = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
		#expect(try String(decoding: APNSPayload.encoder().encode(value), as: UTF8.self) == text)
	}

	@Test("Validation enforces the 4,096-byte limit on the whole payload, custom keys included")
	func sizeLimit() throws(any Error) {
		var payload = APNSPayload.alert(title: "t", body: "short", owl: Self.metadata)
		payload.custom["blob"] = .string(String(repeating: "x", count: 4_000))
		#expect(payload.validationFailure?.contains("4096") == true)
		payload.custom = [:]
		payload.aps.alert?.body = String(repeating: "é", count: 3_000)
		#expect(payload.validationFailure != nil)
		let fitted = try payload.fitted()
		#expect(try fitted.encoded().count <= APNSPayload.maximumSize)
		#expect(fitted.aps.alert?.body?.hasSuffix("…") == true)
		#expect(fitted.owl == payload.owl, "shortening keeps the actionable metadata")
		#expect(fitted.validationFailure == nil)
		payload.custom["blob"] = .string(String(repeating: "x", count: 5_000))
		#expect(throws: PayloadTooLarge.self) { try payload.fitted() }
	}

	@Test("Push type and priority follow the aps content")
	func pushType() {
		var request = NotificationRequest(
			requestID: "r-1",
			payload: APNSPayload(aps: APS(contentAvailable: true), owl: Self.metadata)
		)
		#expect(request.payload.pushType == .background)
		#expect(request.effectivePriority == .normal)
		#expect(request.validationFailure == nil)
		request.priority = .immediate
		#expect(request.validationFailure != nil)
		request.payload.aps = APS()
		#expect(request.validationFailure != nil)
	}

	@Test("Request validation rejects malformed fields")
	func validation() {
		var request = NotificationRequest(
			requestID: "r-1",
			payload: .alert(title: nil, body: "Review the migration", owl: Self.metadata)
		)
		#expect(request.validationFailure == nil)
		for bad in ["javascript:alert(1)", "/relative", "ftp://example.com/file"] {
			request.payload.owl.url = bad
			#expect(request.validationFailure != nil, "\(bad)")
		}
		request.payload.owl.url = nil
		request.payload.aps.alert?.body = ""
		#expect(request.validationFailure != nil)
		request.payload.aps.alert?.body = "ok"
		request.requestID = "has space"
		#expect(request.validationFailure != nil)
		request.requestID = String(repeating: "a", count: 129)
		#expect(request.validationFailure != nil)
		request.requestID = "ok"
		request.payload.owl.ssh = SSHContext(host: "build", port: 0)
		#expect(request.validationFailure != nil)
		request.payload.owl.ssh = nil
		request.payload.owl.server = "owl example"
		#expect(request.validationFailure != nil)
		request.payload.owl.server = "owl.example.ts.net"
		request.timeToLive = 0
		#expect(request.validationFailure != nil)
		request.timeToLive = 60
		request.collapseID = String(repeating: "c", count: 65)
		#expect(request.validationFailure != nil)
	}

	@Test("installationIDs is omitted when nil and must list distinct UUIDs when present")
	func installationTargets() throws(any Error) {
		var request = NotificationRequest(
			requestID: "r-1",
			payload: .alert(title: nil, body: "Review the migration", owl: Self.metadata)
		)
		// CLI requests keep their existing wire format.
		let broadcast = String(decoding: try OwlJSON.encoder().encode(request), as: UTF8.self)
		#expect(!broadcast.contains("installationIDs"))
		let phone = "6F9619FF-8B86-D011-B42D-00C04FC964FF"
		request.installationIDs = [phone]
		#expect(request.validationFailure == nil)
		let decoded = try OwlJSON.decoder().decode(
			NotificationRequest.self,
			from: OwlJSON.encoder().encode(request)
		)
		#expect(decoded.installationIDs == [phone])
		for bad in [[], ["phone"], [phone, phone.lowercased()]] {
			request.installationIDs = bad
			#expect(request.validationFailure != nil, "\(bad)")
		}
		request.installationIDs = (0...NotificationRequest.maximumInstallationIDs).map { _ in
			UUID().uuidString
		}
		#expect(request.validationFailure != nil)
	}

	@Test("Installation registration requires a hexadecimal token and a UUID")
	func registration() {
		#expect(
			InstallationRegistration(
				token: String(repeating: "ab", count: 32),
				provider: .apns,
				environment: .development
			).isValid
		)
		#expect(!InstallationRegistration(token: "xyz", provider: .apns, environment: .production).isValid)
		#expect(InstallationRegistration.isValidID("6F9619FF-8B86-D011-B42D-00C04FC964FF"))
		#expect(!InstallationRegistration.isValidID("phone"))
	}
}
