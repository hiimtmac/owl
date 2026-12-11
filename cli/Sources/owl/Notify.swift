import ArgumentParser
#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import CLICore
import OwlCore

struct Notify: AsyncParsableCommand {
	static let configuration = CommandConfiguration(
		abstract: "Notify your phones. The message comes from the arguments, or standard input when there are none.",
		discussion: """
			Builds a complete APNs payload. Without --payload it is Owl's standard alert: default sound, \
			time-sensitive, mutable-content (so the Owl app saves it to its history) and grouped by project. \
			With --payload FILE (or - for standard input), the file's aps dictionary and custom top-level keys \
			are the starting point and only the options you pass change it; "owl" is reserved for the metadata \
			options below.

			The complete payload, aps and custom keys included, must fit APNs' 4,096-byte limit. Prints the \
			notification ID. Acceptance means the server queued it for your phones, not that a phone displayed it.
			"""
	)

	@OptionGroup var options: CommonOptions

	@OptionGroup(title: "Alert") var alert: AlertOptions

	@OptionGroup(title: "Payload") var payload: PayloadOptions

	@OptionGroup(title: "Delivery") var delivery: DeliveryOptions

	@OptionGroup(title: "Owl metadata") var context: ContextOptions

	@Option(help: "Destination link, such as a pull request or CI run. Saved with the notification.")
	var url: String?

	@Option(help: "Request ID reused on retry so the server accepts the notification once. Defaults to a new UUID.")
	var requestID: String?

	@Option(help: "Seconds to try, including starting the node and retries.")
	var timeout = 20

	@Flag(help: "Print the payload instead of sending it. Uses the account saved by login, if any.")
	var printPayload = false

	@Argument(help: "Message text: the alert body.")
	var message: [String] = []

	mutating func validate() throws(ValidationError) {
		if let requestID, !NotificationRequest.isValidRequestID(requestID) {
			throw ValidationError("--request-id must be 1-128 letters, digits, '.', '_', ':' or '-'.")
		}
		guard (1...300).contains(timeout) else { throw ValidationError("--timeout must be 1-300 seconds.") }
		if payload.silent, alert.title != nil || alert.subtitle != nil || !message.isEmpty || alert.sound != nil {
			throw ValidationError("--silent sends a background push without an alert; drop the alert options.")
		}
	}

	func run() async throws(any Error) {
		Owl.bootstrapLogging(verbose: options.verbose)
		try await reporting { () async throws(any Error) in
			var draft = NotificationDraft(requestID: requestID ?? UUID().uuidString.lowercased())
			if let file = payload.payload {
				draft.template = try PayloadTemplate.parse(Self.read(file))
			}
			var body = message.joined(separator: " ")
			// Standard input is the message only when it is not the payload.
			if body.isEmpty, payload.payload != "-", !payload.silent { body = StandardInput.readAll() }
			body = body.replacing(/^\s+|\s+$/, with: "")
			if !body.isEmpty { draft.body = body }
			guard draft.body != nil || draft.template != nil || payload.silent else { throw CLIFailure.emptyMessage }
			alert.apply(to: &draft)
			try payload.apply(to: &draft)
			delivery.apply(to: &draft)
			draft.url = url
			draft.origin = context.origin()
			draft.ssh = context.ssh(environment: ProcessInfo.processInfo.environment)
			if draft.template?.aps.mutableContent == false, draft.mutableContent == nil, !payload.silent {
				StandardError.write("owl: note: without mutable-content the Owl app cannot save this to its history.\n")
			}
			let sender = Sender(options: options, timeout: timeout)
			if printPayload {
				let request = try sender.preview(draft)
				try print(String(decoding: request.payload.encoded(), as: UTF8.self))
				return
			}
			let accepted = try await sender.send(draft)
			print(accepted.id)
			if accepted.installationCount == 0 {
				StandardError.write("owl: accepted, but you have no registered phones.\n")
			}
		}
	}

	static func read(_ file: String) throws(any Error) -> Data {
		if file == "-" { return Data(StandardInput.readAll().utf8) }
		do { return try Data(contentsOf: URL(fileURLWithPath: file)) } catch {
			throw CLIFailure.invalidPayload("Could not read \(file).")
		}
	}
}

struct AlertOptions: ParsableArguments {
	@Option(help: "Alert title.")
	var title: String?

	@Option(help: "Alert subtitle.")
	var subtitle: String?

	@Option(help: "Sound: default, a sound file in the app bundle, or none. Defaults to default.")
	var sound: String?

	@Flag(help: "Play the sound as a critical alert (needs Apple's entitlement and the user's permission).")
	var criticalSound = false

	enum InterruptionLevel: String, ExpressibleByArgument, CaseIterable {
		case passive, active, timeSensitive = "time-sensitive", critical
	}

	@Option(help: "Interruption level. Defaults to time-sensitive.")
	var interruptionLevel: InterruptionLevel?

	@Option(help: "Badge number for the app icon; 0 clears it.")
	var badge: Int?

	@Option(help: "Groups notifications in Notification Center. Defaults to the project or machine.")
	var threadID: String?

	@Option(help: "Notification category, for actions the app defines.")
	var category: String?

	@Option(help: "Relevance score from 0 to 1, for notification summaries.")
	var relevanceScore: Double?

	@Option(help: "The app window or scene to bring forward.")
	var targetContentID: String?

	@Option(help: "Focus filter criteria the app defines.")
	var filterCriteria: String?

	func apply(to draft: inout NotificationDraft) {
		draft.title = title
		draft.subtitle = subtitle
		if let sound { draft.sound = sound == "none" ? .silent : .named(sound) }
		draft.criticalSound = criticalSound
		draft.interruptionLevel = interruptionLevel.flatMap { APS.InterruptionLevel(rawValue: $0.rawValue) }
		draft.badge = badge
		draft.threadID = threadID
		draft.category = category
		draft.relevanceScore = relevanceScore
		draft.targetContentID = targetContentID
		draft.filterCriteria = filterCriteria
	}
}

struct PayloadOptions: ParsableArguments {
	@Option(help: "A JSON payload file, or - for standard input, with aps and custom keys to start from.")
	var payload: String?

	@Option(
		name: .customLong("custom"),
		help: ArgumentHelp(
			"A custom top-level key, as KEY=JSON. Text that is not JSON is sent as a string. Repeatable.",
			valueName: "key=json"
		)
	)
	var custom: [String] = []

	@Flag(help: "Send a background push (content-available) with no alert. The Owl app does not save these.")
	var silent = false

	@Flag(
		inversion: .prefixedNo,
		help: "Set mutable-content so a notification service extension runs. On by default for alerts."
	)
	var mutableContent: Bool?

	func apply(to draft: inout NotificationDraft) throws(CLIFailure) {
		draft.background = silent
		draft.mutableContent = mutableContent
		for entry in custom {
			guard let separator = entry.firstIndex(of: "="), separator != entry.startIndex else {
				throw .invalidPayload("--custom expects KEY=JSON, got \(entry).")
			}
			let key = String(entry[..<separator])
			let text = String(entry[entry.index(after: separator)...])
			draft.custom[key] = (try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))) ?? .string(text)
		}
	}
}

struct DeliveryOptions: ParsableArguments {
	enum Priority: String, ExpressibleByArgument, CaseIterable {
		case immediate, normal, low
	}

	@Option(help: "APNs priority. Defaults to immediate for alerts and normal for background pushes.")
	var priority: Priority?

	@Option(help: "A newer push with the same collapse ID replaces an older one on the phone (at most 64 bytes).")
	var collapseID: String?

	@Option(help: "Seconds APNs and the server keep trying an undelivered push, at most 86400 (the default).")
	var ttl: Int?

	func apply(to draft: inout NotificationDraft) {
		draft.priority = priority.map {
			switch $0 {
			case .immediate: .immediate
			case .normal: .normal
			case .low: .low
			}
		}
		draft.collapseID = collapseID
		draft.timeToLive = ttl
	}
}
