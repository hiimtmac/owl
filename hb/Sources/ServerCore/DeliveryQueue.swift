/// Coalesces delivery wakeups. One dispatcher waits; request handlers only signal it.
package actor DeliveryQueue {
	private var pending = false
	private var waiter: AsyncStream<Void>.Continuation?

	package init() {}

	package func wake() {
		if let waiter { waiter.yield(()) } else { pending = true }
	}

	func wait<C: Clock<Duration>>(
		until deadline: C.Instant,
		clock: C
	) async throws(any Error) {
		let (wakeups, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
		precondition(waiter == nil, "Only one dispatcher may wait")
		waiter = continuation
		if pending {
			pending = false
			continuation.yield(())
		}
		defer {
			waiter = nil
			continuation.finish()
		}
		try await withThrowingTaskGroup(of: Void.self) { tasks in
			tasks.addTask { for await _ in wakeups { return } }
			tasks.addTask { try await clock.sleep(until: deadline, tolerance: nil) }
			defer { tasks.cancelAll() }
			_ = try await tasks.next()
			try Task.checkCancellation()
		}
	}
}
