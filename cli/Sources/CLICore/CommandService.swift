import ServiceLifecycle

/// A finite command participates in the same supervisor as its infrastructure.
actor CommandService<Value: Sendable>: Service {
	private let operation: @Sendable () async throws(any Error) -> Value
	private var value: Value?

	init(operation: @escaping @Sendable () async throws(any Error) -> Value) {
		self.operation = operation
	}

	func run() async throws(any Error) {
		value = try await cancelWhenGracefulShutdown(operation)
	}

	func result() throws(CLIFailure) -> Value {
		guard let value else { throw .sessionEnded }
		return value
	}
}
