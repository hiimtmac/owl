#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import OwlCore
import Testing

@testable import CLICore

@Suite("CLI")
struct CLICoreTests {
	let context = HookContext(
		requestID: "fallback-id",
		machine: "build",
		workingDirectory: "/home/taylor/elsewhere",
		ssh: SSHContext(host: "build.example.ts.net", user: "taylor")
	)

	@Test("Claude Notification and Stop events become notifications")
	func claude() throws(any Error) {
		let notification = try #require(
			try HookInput.claude(
				Data(
					#"{"session_id":"s1","cwd":"/home/taylor/api","hook_event_name":"Notification","message":"Claude needs your permission to use Bash"}"#
						.utf8
				),
				context: context
			)
		)
		#expect(notification.title == "Claude needs you - api")
		#expect(notification.subtitle == "build")
		#expect(notification.body == "Claude needs your permission to use Bash")
		#expect(
			notification.origin == NotificationOrigin(machine: "build", project: "api", agent: "claude", session: "s1")
		)
		#expect(notification.ssh?.host == "build.example.ts.net")
		#expect(notification.requestID == "fallback-id")
		let request = try notification.request(account: "example.ts.net/1", server: "owl.example.ts.net")
		#expect(request.validationFailure == nil)
		#expect(request.payload.aps.mutableContent)
		#expect(request.payload.aps.threadID == "api")
		#expect(request.payload.owl.ssh?.host == "build.example.ts.net")

		let stop = try #require(
			try HookInput.claude(
				Data(#"{"hook_event_name":"Stop","stop_hook_active":false}"#.utf8),
				context: context
			)
		)
		#expect(stop.title == "Claude finished - elsewhere")
		#expect(stop.subtitle == "build")
		#expect(stop.body == "Claude is waiting for your next instruction.")

		let reply = try HookInput.claude(
			Data(#"{"hook_event_name":"Stop","last_assistant_message":"  It's 6:44.  "}"#.utf8),
			context: context
		)
		#expect(reply?.body == "It's 6:44.")
	}

	@Test("Claude's idle reminder does not notify; other notification types do")
	func claudeIdle() throws(any Error) {
		let idle = try HookInput.claude(
			Data(
				#"{"hook_event_name":"Notification","notification_type":"idle_prompt","message":"Claude is waiting for your input"}"#
					.utf8
			),
			context: context
		)
		#expect(idle == nil)
		for type in ["permission_prompt", "elicitation_dialog", "something_new"] {
			let event = try HookInput.claude(
				Data(#"{"hook_event_name":"Notification","notification_type":"\#(type)","message":"m"}"#.utf8),
				context: context
			)
			#expect(event?.body == "m")
		}
	}

	@Test("Codex payloads use the turn ID for deduplication")
	func codex() throws(any Error) {
		let notification = try #require(
			try HookInput.codex(
				Data(
					#"{"type":"agent-turn-complete","turn-id":"12345","cwd":"/src/web","input-messages":["fix it"],"last-assistant-message":"  Done: tests pass.  "}"#
						.utf8
				),
				context: context
			)
		)
		#expect(notification.requestID == "codex-12345")
		#expect(notification.title == "Codex finished - web")
		#expect(notification.subtitle == "build")
		#expect(notification.body == "Done: tests pass.")
		#expect(notification.origin?.project == "web")
		#expect(notification.origin?.agent == "codex")
		let bare = try #require(try HookInput.codex(Data(#"{"type":"agent-turn-complete"}"#.utf8), context: context))
		#expect(bare.requestID == "fallback-id")
		#expect(bare.body == "Codex is waiting for your next instruction.")
		#expect(throws: (any Error).self) { try HookInput.codex(Data("not json".utf8), context: context) }
	}

	@Test("Codex thread titles and other event types do not notify")
	func codexSkipped() throws(any Error) {
		let title = try HookInput.codex(
			Data(
				#"{"type":"agent-turn-complete","turn-id":"t","last-assistant-message":"{\"title\": \"Check the time\"}"}"#
					.utf8
			),
			context: context
		)
		#expect(title == nil)
		let other = try HookInput.codex(Data(#"{"type":"something-else"}"#.utf8), context: context)
		#expect(other == nil)
		let json = try HookInput.codex(
			Data(#"{"type":"agent-turn-complete","last-assistant-message":"{\"title\": \"x\", \"body\": 1}"}"#.utf8),
			context: context
		)
		#expect(json != nil)
	}

	@Test("Long hook messages are shortened to fit, keeping the metadata")
	func hookShortening() throws(any Error) {
		let message = String(repeating: "Done: 👩🏽‍💻 ", count: 2_000)
		let json = try JSONEncoder().encode(["type": "agent-turn-complete", "last-assistant-message": message])
		var draft = try #require(try HookInput.codex(json, context: context))
		draft.url = "https://example.com/" + String(repeating: "p", count: 1_500)
		let request = try draft.request(account: "example.ts.net/1", server: "owl.example.ts.net")
		#expect(try request.payload.encoded().count <= APNSPayload.maximumSize)
		#expect(request.payload.aps.alert?.body?.hasSuffix("…") == true)
		#expect(request.payload.owl.url == draft.url)
		#expect(request.payload.owl.ssh == context.ssh)
	}

	@Test("Explicit oversized content is rejected rather than shortened")
	func explicitLimit() {
		var draft = NotificationDraft(requestID: "r")
		draft.body = String(repeating: "x", count: 5_000)
		#expect(throws: CLIFailure.self) { try draft.request(account: "a/1", server: "owl.example.ts.net") }
	}

	@Test("Flags override a payload template; owl metadata is reserved")
	func template() throws(any Error) {
		let file =
			#"{"aps":{"alert":{"title":"From file","body":"b"},"sound":{"name":"ping.caf","critical":1,"volume":0.5},"category":"REVIEW"},"com.example.build":{"id":7}}"#
		var draft = NotificationDraft(requestID: "r")
		draft.template = try PayloadTemplate.parse(Data(file.utf8))
		draft.title = "From flag"
		draft.badge = 3
		draft.url = "https://example.com"
		let payload = try draft.request(account: "a/1", server: "owl.example.ts.net").payload
		#expect(payload.aps.alert?.title == "From flag")
		#expect(payload.aps.alert?.body == "b")
		#expect(payload.aps.sound == APS.Sound(name: "ping.caf", critical: true, volume: 0.5))
		#expect(payload.aps.category == "REVIEW")
		#expect(payload.aps.badge == 3)
		#expect(!payload.aps.mutableContent, "a template keeps its own flags")
		#expect(payload.custom["com.example.build"] == .object(["id": .integer(7)]))
		#expect(payload.owl.url == "https://example.com")

		#expect(throws: CLIFailure.self) { try PayloadTemplate.parse(Data(#"{"aps":{},"owl":{}}"#.utf8)) }
		#expect(throws: CLIFailure.self) {
			try PayloadTemplate.parse(Data(#"{"aps":{"alert":"x","stale-date":1}}"#.utf8))
		}
		#expect(throws: CLIFailure.self) { try PayloadTemplate.parse(Data("[1]".utf8)) }
	}

	@Test("A background draft has no alert, sound or extension flag")
	func background() throws(any Error) {
		var draft = NotificationDraft(requestID: "r")
		draft.background = true
		draft.custom["refresh"] = .bool(true)
		let request = try draft.request(account: "a/1", server: "owl.example.ts.net")
		#expect(request.payload.pushType == .background)
		#expect(request.effectivePriority == .normal)
		#expect(
			request.payload.aps.sound == nil && request.payload.aps.alert == nil && !request.payload.aps.mutableContent
		)
		draft.priority = .immediate
		#expect(throws: CLIFailure.self) { try draft.request(account: "a/1", server: "owl.example.ts.net") }
	}

	@Test("SSH context comes from the environment only when a host is set")
	func sshEnvironment() {
		#expect(HookContext.ssh(from: ["USER": "taylor"]) == nil)
		#expect(
			HookContext.ssh(from: [
				"OWL_SSH_HOST": "box", "USER": "taylor", "OWL_SSH_PORT": "2222", "OWL_TMUX_SESSION": "agent",
			])
				== SSHContext(host: "box", user: "taylor", port: 2222, tmuxSession: "agent")
		)
	}

	@Test("Server URLs are normalized to an HTTPS origin")
	func serverURLs() {
		#expect(CLIConfig.normalizedServer("owl.example.ts.net")?.absoluteString == "https://owl.example.ts.net")
		#expect(
			CLIConfig.normalizedServer("https://owl.example.ts.net/")?.absoluteString == "https://owl.example.ts.net"
		)
		#expect(CLIConfig.normalizedServer("http://owl.example.ts.net") == nil)
		#expect(CLIConfig.normalizedServer("https://owl.example.ts.net/api") == nil)
	}

	@Test("Configuration round-trips and XDG directories are honored")
	func configuration() throws(any Error) {
		let root = FileManager.default.temporaryDirectory.appending(path: "owl-cli-\(UUID().uuidString)")
		defer { try? FileManager.default.removeItem(at: root) }
		let paths = CLIPaths(environment: ["XDG_DATA_HOME": root.path, "XDG_CONFIG_HOME": root.path])
		#expect(paths.dataDirectory.path == root.appending(path: "owl").path)
		#expect(try CLIConfig.load(from: paths.configFile) == CLIConfig())
		let config = CLIConfig(server: "https://owl.example.ts.net", controlURL: "https://headscale.example.com")
		try config.save(to: paths.configFile)
		#expect(try CLIConfig.load(from: paths.configFile) == config)
		try paths.prepare()
		#expect(!paths.isEnrolled)
	}

	@Test("A held file lock excludes a second descriptor and is released on scope exit")
	func lock() async throws(any Error) {
		let file = FileManager.default.temporaryDirectory.appending(path: "owl-lock-\(UUID().uuidString)")
		defer { try? FileManager.default.removeItem(at: file) }
		let lock = SessionLock(file: file)
		try await lock.withLock(until: .now + .seconds(2)) { () async throws(any Error) in
			await #expect(throws: CLIFailure.busy) {
				try await SessionLock(file: file).withLock(until: .now + .milliseconds(200)) {}
			}
		}
		try await lock.withLock(until: .now + .seconds(1)) {}
	}

	@Test("Retry-After accepts seconds and HTTP dates without accepting invalid delays")
	func retryAfter() {
		#expect(OwlClient.retryDelay("5") == .seconds(5))
		#expect(OwlClient.retryDelay("-1") == nil)
		#expect(OwlClient.retryDelay("nan") == nil)
		#expect(OwlClient.retryDelay("1.5") == nil)
		#expect(OwlClient.retryDelay("Wed, 31 Feb 2015 07:28:00 GMT") == nil)
		#expect(OwlClient.retryDelay("Wed, 21 Oct 2015 07:28:x:00 GMT") == nil)
		#expect(
			OwlClient.retryDelay("Wed, 21 Oct 2015 07:28:00 GMT", now: Date(timeIntervalSince1970: 1_445_412_475))
				== .seconds(5)
		)
	}

	@Test("Failures map to distinct exit codes")
	func exitCodes() {
		#expect(CLIFailure.notLoggedIn.exitCode == 2)
		#expect(CLIFailure.rejected(status: 403, nil).exitCode == 3)
		#expect(CLIFailure.timedOut.exitCode == 4)
	}
}
