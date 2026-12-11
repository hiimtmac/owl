import Synchronization

/// What the Kubernetes readiness probe reports.
package final class Readiness: Sendable {
	private struct State {
		var serving = false
		var lastProblem: String? = "starting"
	}

	private let state = Mutex(State())

	package init() {}

	func serving(_ value: Bool, problem: String? = nil) {
		state.withLock {
			$0.serving = value
			$0.lastProblem = problem
		}
	}

	/// `nil` when the HTTPS API is serving, otherwise why not.
	package var problem: String? {
		state.withLock { $0.serving ? nil : ($0.lastProblem ?? "not serving") }
	}
}
