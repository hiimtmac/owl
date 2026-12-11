@testable import ServerCore
import Testing

@Suite("HTTPS listener readiness")
struct ReadinessTests {
	@Test("A certificate or one bound address is insufficient for dual-stack readiness")
	func listeners() async {
		let readiness = Readiness()
		let listeners = ListenerReadiness(count: 2, readiness: readiness)
		#expect(readiness.problem != nil)
		await listeners.didBind()
		#expect(readiness.problem != nil)
		await listeners.didBind()
		#expect(readiness.problem == nil)
		readiness.serving(false, problem: "stopped")
		#expect(readiness.problem == "stopped")
	}
}
