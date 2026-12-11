/// Submits pushes. ``APNSPushSender`` uses APNSwift; tests and `--apns-dry-run` use others.
package import Logging
import OwlCore

package protocol PushSender: Sendable {
	func send(_ push: Push) async -> PushOutcome
}

/// Accepts every push without contacting Apple, for running the server without APNs keys.
package struct DryRunPushSender: PushSender {
	let logger: Logger

	package init(logger: Logger) {
		self.logger = logger
	}

	package func send(_ push: Push) async -> PushOutcome {
		logger.info(
			"Dry run: not submitting push",
			metadata: ["notification": "\(push.notificationID)", "token": "\(push.token.suffix(8))"]
		)
		return .accepted(messageID: nil)
	}
}

/// Routes a queued submission to its installation's configured provider.
package struct ProviderPushSender: PushSender {
	let apns: any PushSender
	let fcm: (any PushSender)?

	package init(apns: any PushSender, fcm: (any PushSender)? = nil) {
		self.apns = apns
		self.fcm = fcm
	}

	package func send(_ push: Push) async -> PushOutcome {
		switch push.provider {
		case .apns:
			return await apns.send(push)
		case .fcm:
			guard let fcm else { return .rejected(reason: "FCMDisabled", retireToken: false) }
			return await fcm.send(push)
		}
	}
}
