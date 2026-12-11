import Hummingbird
package import Logging
package import ServiceLifecycle

/// Plain HTTP on the pod network for Kubernetes probes: `/livez` answers while the process
/// runs; `/readyz` answers 200 once the tailnet HTTPS API serves. Outages of Apple or control
/// only affect readiness, so they never trigger liveness restarts.
package struct ProbeService: Service {
	let application: Application<RouterResponder<BasicRequestContext>>

	package init(host: String, port: Int, readiness: Readiness, store: Store, logger: Logger) {
		let router = Router()
		router.get("/livez") { _, _ in "ok\n" }
		router.get("/readyz") { _, _ in
			var problem = readiness.problem
			if problem == nil {
				do {
					try await store.ping()
				} catch {
					problem = "database: \(error)"
				}
			}
			guard let problem else {
				return Response(status: .ok, body: .init(byteBuffer: ByteBuffer(string: "ready\n")))
			}
			return Response(status: .serviceUnavailable, body: .init(byteBuffer: ByteBuffer(string: "\(problem)\n")))
		}
		application = Application(
			router: router,
			configuration: .init(address: .hostname(host, port: port), serverName: nil),
			logger: logger
		)
	}

	package func run() async throws(any Error) {
		try await application.run()
	}
}
