#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
package import FCM
import OwlCore

package struct FCMPushSender: PushSender {
	let client: FCMClient

	package init(client: FCMClient) {
		self.client = client
	}

	package func send(_ push: Push) async -> PushOutcome {
		let message: FCMClient.Message
		do {
			guard let prepared = try Self.message(for: push, now: Date()) else {
				return .rejected(reason: "ExpiredOrOversizedFCMPayload", retireToken: false)
			}
			message = prepared
		} catch {
			return .rejected(reason: "InvalidStoredPayload", retireToken: false)
		}
		do {
			let receipt = try await client.send(message)
			return .accepted(messageID: receipt.name)
		} catch FCMClient.Failure.rejected(let status, let googleStatus, let code, let retryAfter) {
			return Self.outcome(
				status: status,
				googleStatus: googleStatus,
				code: code,
				retryAfter: retryAfter,
				now: Date()
			)
		} catch ServiceAccountTokenProvider.Failure.exchangeRejected(let status, _) {
			return Self.outcome(status: status, googleStatus: nil, code: nil, retryAfter: nil, now: Date())
		} catch {
			return .retry(reason: "FCM transport or authentication failure")
		}
	}

	static func message(for push: Push, now: Date) throws -> FCMClient.Message? {
		let remaining = push.expiresAt.timeIntervalSince(now)
		guard remaining > 0 else { return nil }
		// The Android receiver can decode the same Owl metadata and read the original alert.
		let data = ["payload": push.payload]
		let encoder = APNSPayload.encoder()
		guard try encoder.encode(data).count <= 4096 else { return nil }
		return FCMClient.Message(
			token: push.token,
			data: data,
			priority: push.priority == .immediate ? .high : .normal,
			timeToLiveSeconds: UInt32(min(remaining, Double(NotificationRequest.maximumTimeToLive))),
			collapseKey: push.collapseID
		)
	}

	static func outcome(
		status: Int,
		googleStatus: String?,
		code: String?,
		retryAfter: String?,
		now: Date
	) -> PushOutcome {
		let reason = code ?? googleStatus ?? "HTTP \(status)"
		if status == 404 && code == "UNREGISTERED" {
			return .rejected(reason: reason, retireToken: true)
		}
		if status == 429 || (500..<600).contains(status) {
			let minimum = status == 429 ? 60.0 : 0
			return .retry(reason: reason, minimumDelay: max(minimum, retryDelay(retryAfter, now: now) ?? 0))
		}
		return .rejected(reason: reason, retireToken: false)
	}

	private static func retryDelay(_ header: String?, now: Date) -> Double? {
		guard let header else { return nil }
		if let seconds = UInt64(header) { return Double(seconds) }
		// IMF-fixdate, for example "Wed, 21 Oct 2015 07:28:00 GMT".
		let fields = header.split(separator: " ")
		let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
		guard fields.count == 6, fields[5] == "GMT", fields[1].count == 2, fields[3].count == 4,
			let month = months.firstIndex(of: String(fields[2]))
		else { return nil }
		let number = month + 1
		let monthText = number < 10 ? "0\(number)" : "\(number)"
		let timestamp = "\(fields[3])-\(monthText)-\(fields[1])T\(fields[4])Z"
		guard let date = try? Date.ISO8601FormatStyle().parse(timestamp) else { return nil }
		return max(0, date.timeIntervalSince(now))
	}
}
