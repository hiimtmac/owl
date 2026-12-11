/// Cancels application work at its deadline and joins it before returning.
/// Cooperative cancellation cannot place a hard upper bound on resource cleanup.
func withDeadline<Value: Sendable>(
	_ deadline: ContinuousClock.Instant,
	_ operation: @escaping @Sendable () async throws(any Error) -> Value
) async throws(any Error) -> Value {
	try await withDeadline(deadline, clock: ContinuousClock(), operation)
}

func withDeadline<C: Clock<Duration>, Value: Sendable>(
	_ deadline: C.Instant,
	clock: C,
	_ operation: @escaping @Sendable () async throws(any Error) -> Value
) async throws(any Error) -> Value {
	try await withThrowingTaskGroup(of: Value.self) { tasks in
		tasks.addTask { try await operation() }
		tasks.addTask {
			try await clock.sleep(until: deadline, tolerance: nil)
			throw CLIFailure.timedOut
		}
		defer { tasks.cancelAll() }
		guard let value = try await tasks.next() else { throw CLIFailure.timedOut }
		return value
	}
}
