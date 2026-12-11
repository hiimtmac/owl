#if canImport(FoundationEssentials)
	package import FoundationEssentials
#else
	package import Foundation
#endif
import OwlCore

/// Turns an agent's hook payload into a notification draft, so hook configurations pass JSON
/// through untouched instead of quoting it into shell arguments. Generated text is shortened
/// to fit APNs' limit; the metadata is kept. Events that are not worth a push return `nil`, so
/// hook configurations need no matchers and both agents behave the same.
package enum HookInput {
	/// Claude Code's hook input on standard input. `Notification` events carry a message such as
	/// "Claude needs your permission to use Bash"; `Stop` events end a turn.
	struct Claude: Decodable {
		var session_id: String?
		var cwd: String?
		var hook_event_name: String?
		var notification_type: String?
		var message: String?
		var title: String?
		var last_assistant_message: String?
	}

	/// Codex's `notify` program argument, for example
	/// `{"type": "agent-turn-complete", "turn-id": "…", "last-assistant-message": "…"}`.
	struct Codex: Decodable {
		var type: String?
		var turnID: String?
		var threadID: String?
		var cwd: String?
		var lastAssistantMessage: String?

		enum CodingKeys: String, CodingKey {
			case type
			case turnID = "turn-id"
			case threadID = "thread-id"
			case cwd
			case lastAssistantMessage = "last-assistant-message"
		}
	}

	package static func claude(_ json: Data, context: HookContext) throws(any Error) -> NotificationDraft? {
		let input = try JSONDecoder().decode(Claude.self, from: json)
		// Claude sends `idle_prompt` about a minute after a turn ends, repeating the Stop event's
		// notification. Permission prompts, questions and unknown types still notify.
		if input.hook_event_name == "Notification", input.notification_type == "idle_prompt" { return nil }
		let project = (input.cwd ?? context.workingDirectory).map(Self.lastComponent)
		let title: String
		let body: String
		switch input.hook_event_name {
		case "Stop", "SubagentStop":
			title = "Claude finished"
			body = input.last_assistant_message.flatMap(Self.trimmed) ?? "Claude is waiting for your next instruction."
		default:
			title = input.title ?? "Claude needs you"
			body = input.message ?? "Claude is waiting for your input."
		}
		// Every hook event is a new attention request; the ID only deduplicates retries.
		var draft = NotificationDraft(requestID: context.requestID)
		draft.title = Self.title(title, project: project)
		draft.subtitle = context.machine
		draft.body = body
		draft.origin = NotificationOrigin(
			machine: context.machine,
			project: project,
			agent: "claude",
			session: input.session_id
		)
		draft.ssh = context.ssh
		draft.shortensToFit = true
		return draft
	}

	package static func codex(_ json: Data, context: HookContext) throws(any Error) -> NotificationDraft? {
		let input = try JSONDecoder().decode(Codex.self, from: json)
		if let type = input.type, type != "agent-turn-complete" { return nil }
		let message = input.lastAssistantMessage.flatMap(Self.trimmed)
		if let message, Self.isTitleReply(message) { return nil }
		let project = (input.cwd ?? context.workingDirectory).map(Self.lastComponent)
		// A turn ID is unique per turn, so it also deduplicates Codex re-running the notifier.
		var draft = NotificationDraft(
			requestID: input.turnID
				.map { "codex-\($0)" }
				.flatMap { NotificationRequest.isValidRequestID($0) ? $0 : nil }
				?? context.requestID
		)
		draft.title = Self.title("Codex finished", project: project)
		draft.subtitle = context.machine
		draft.body = message ?? "Codex is waiting for your next instruction."
		draft.origin = NotificationOrigin(
			machine: context.machine,
			project: project,
			agent: "codex",
			session: input.threadID
		)
		draft.ssh = context.ssh
		draft.shortensToFit = true
		return draft
	}

	static func lastComponent(_ path: String) -> String {
		URL(fileURLWithPath: path).lastPathComponent
	}

	/// `Claude finished - api`; the machine goes in the subtitle.
	static func title(_ title: String, project: String?) -> String {
		project.map { "\(title) - \($0)" } ?? title
	}

	static func trimmed(_ text: String) -> String? {
		let text = text.replacing(/^\s+|\s+$/, with: "")
		return text.isEmpty ? nil : text
	}

	/// Codex names a thread with a model request whose reply is `{"title": "…"}`, and runs the
	/// notifier for it like any other turn.
	static func isTitleReply(_ message: String) -> Bool {
		guard
			message.hasPrefix("{"),
			let object = try? JSONDecoder().decode([String: JSONValue].self, from: Data(message.utf8))
		else { return false }
		return Array(object.keys) == ["title"]
	}
}
