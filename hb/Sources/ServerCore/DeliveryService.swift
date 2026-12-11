#if canImport(FoundationEssentials)
	package import FoundationEssentials
#else
	package import Foundation
#endif
package import Logging
import OwlCore
package import ServiceLifecycle

/// Submits pending deliveries to their providers and records each outcome, until graceful shutdown.
///
/// At startup it resumes submissions whose outcome is unknown. Temporary failures back off
/// exponentially; a delivery that keeps failing, or outlives the push expiry, fails
/// permanently. A finished delivery is deleted, and the content with the last one. Each pass
/// also removes expired request receipts.
package struct DeliveryService: Service {
	package struct Policy: Sendable {
		package var batchSize = 16
		/// The longest the dispatcher waits before checking the database without a wakeup.
		package var pollInterval = 30.0
		package var maximumAttempts = 8
		package var firstRetryDelay = 5.0
		package var maximumRetryDelay = 15.0 * 60
		/// The longest Owl and the provider keep trying an undelivered push. A request's
		/// `timeToLive` can shorten it.
		package var lifetime = Double(NotificationRequest.maximumTimeToLive)
		/// How long a request ID deduplicates retries after acceptance.
		package var receipts = Store.ReceiptPolicy()

		package init() {}
	}

	let store: Store
	let sender: any PushSender
	let queue: DeliveryQueue
	let policy: Policy
	let logger: Logger
	let now: @Sendable () -> Date

	package init(
		store: Store,
		sender: any PushSender,
		queue: DeliveryQueue,
		policy: Policy = Policy(),
		logger: Logger,
		now: @escaping @Sendable () -> Date = { Date() }
	) {
		self.store = store
		self.sender = sender
		self.queue = queue
		self.policy = policy
		self.logger = logger
		self.now = now
	}

	package func run() async throws(any Error) {
		try await run(clock: ContinuousClock())
	}

	func run<C: Clock<Duration>>(clock: C) async throws(any Error) {
		let resumed = try await store.resumeInterruptedSubmissions(now: now())
		if resumed > 0 { logger.debug("Resubmitting \(resumed) deliveries with unknown outcome after restart") }
		do {
			try await cancelWhenGracefulShutdown { [self] () async throws(any Error) in
				while true {
					try Task.checkCancellation()
					// A database error must reach the service owner: claimed rows are recovered
					// on restart, rather than silently remaining submitting in a live process.
					try await drain()
					try await store.sweep(now: now())
					let due = try await store.nextDeliveryTime()
					let delay = min(policy.pollInterval, max(0, due?.timeIntervalSince(now()) ?? policy.pollInterval))
					try await queue.wait(until: clock.now.advanced(by: .seconds(delay)), clock: clock)
				}
			}
		} catch  where Task.isShuttingDownGracefully || Task.isCancelled {
			// Graceful shutdown stopped the dispatcher; pending work resumes at the next start.
		}
	}

	/// Submits every due delivery, one batch at a time.
	func drain() async throws(any Error) {
		while !Task.isCancelled {
			let jobs = try await store.claimDueDeliveries(now: now(), limit: policy.batchSize)
			if jobs.isEmpty { return }
			try await withThrowingTaskGroup(of: Void.self) { tasks in
				for job in jobs {
					tasks.addTask { try await submit(job) }
				}
				try await tasks.waitForAll()
			}
		}
	}

	func submit(_ job: Store.DeliveryJob) async throws(any Error) {
		guard now() < job.expiresAt, job.attempts <= policy.maximumAttempts else {
			try await store.record(delivery: job.deliveryID, .failed, now: now())
			return
		}
		let push = Push(
			token: job.token,
			provider: job.provider,
			environment: job.environment,
			notificationID: job.notificationID,
			payload: job.payload,
			pushType: job.pushType,
			priority: job.priority,
			collapseID: job.collapseID,
			expiresAt: job.expiresAt
		)
		let outcome = await sender.send(push)
		let time = now()
		let update: Store.DeliveryUpdate
		switch outcome {
		case .accepted:
			update = .accepted
		case .rejected(let reason, let retireToken):
			if retireToken {
				logger.info(
					"\(job.provider.rawValue) rejected a token; deleting installation \(job.installationID)",
					metadata: ["reason": "\(reason)"]
				)
				// Deleting the installation also deletes this and its other deliveries.
				try await store.retire(installation: job.installationID, token: job.token, provider: job.provider)
			} else {
				logger.info(
					"\(job.provider.rawValue) rejected notification \(job.notificationID)",
					metadata: ["reason": "\(reason)", "installation": "\(job.installationID)"]
				)
			}
			update = .failed
		case .retry(let reason, let retryAfter):
			let delay = min(
				policy.maximumRetryDelay,
				policy.firstRetryDelay * Double(1 << min(max(job.attempts - 1, 0), 20))
			)
			let at = time.addingTimeInterval(max(delay, retryAfter ?? 0))
			update =
				job.attempts >= policy.maximumAttempts || at >= job.expiresAt ? .failed : .retry(reason: reason, at: at)
		}
		try await store.record(delivery: job.deliveryID, update, now: time)
	}
}
