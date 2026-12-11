import ServiceLifecycle
import TailscaleServiceLifecycle
import Testing

@testable import CLICore

private enum Failure: Error, Equatable { case infrastructure }

private struct FailingService: Service {
	let started: AsyncStream<Void>

	func run() async throws(any Error) {
		for await _ in started { break }
		throw Failure.infrastructure
	}
}

@Suite("Command supervision", .timeLimit(.minutes(1)))
struct LifecycleTests {
	@Test("Infrastructure failure cancels and joins an active command")
	func infrastructureFailure() async {
		let (started, start) = AsyncStream<Void>.makeStream()
		let (stopped, stop) = AsyncStream<Void>.makeStream()
		let command = CommandService<Void> {
			defer { stop.yield(()); stop.finish() }
			start.yield(())
			let (lifetime, finish) = AsyncStream<Void>.makeStream()
			defer { finish.finish() }
			for await _ in lifetime {}
			try Task.checkCancellation()
		}
		await #expect(throws: Failure.infrastructure) {
			try await ServiceGroup.runUntilComplete(services: [FailingService(started: started), command])
		}
		var iterator = stopped.makeAsyncIterator()
		#expect(await iterator.next() != nil)
	}

	@Test("A completed command makes its result available after shutdown")
	func completed() async throws(any Error) {
		let command = CommandService { 42 }
		try await ServiceGroup.runUntilComplete(services: [command])
		#expect(try await command.result() == 42)
	}
}
