package import Hummingbird
package import Logging
package import NIOCore
import ServiceLifecycle
package import Tailscale
import TailscaleHTTPS
import TailscaleHummingbird

/// Serves the API over HTTPS on the node's addresses with a managed certificate, until
/// graceful shutdown.
///
/// Certificate management can end on a transient control-plane error during its periodic name
/// recheck, which withdraws the certificate. A `ManagedCertificate` runs once, so each failure
/// starts a new generation: a fresh certificate service (reusing the persisted certificate and
/// key from storage) and fresh listeners, after a growing delay. Node failures still end the
/// service group.
package struct HTTPSService: Service {
	let node: TailscaleNode
	let makeResponder: @Sendable (_ tailnet: String) -> RouterResponder<OwlRequestContext>
	let dnsName: String?
	let certificateDirectory: String
	let loops: any EventLoopGroup
	let readiness: Readiness
	let logger: Logger

	package init(
		node: TailscaleNode,
		routes: @escaping @Sendable (_ tailnet: String) -> Router<OwlRequestContext>,
		dnsName: String?,
		certificateDirectory: String,
		loops: any EventLoopGroup,
		readiness: Readiness,
		logger: Logger
	) {
		self.node = node
		self.makeResponder = { routes($0).buildResponder() }
		self.dnsName = dnsName
		self.certificateDirectory = certificateDirectory
		self.loops = loops
		self.readiness = readiness
		self.logger = logger
	}

	package func run() async throws(any Error) {
		try await run(clock: ContinuousClock())
	}

	func run<C: Clock<Duration>>(clock: C) async throws(any Error) {
		do {
			try await cancelWhenGracefulShutdown { [self] () async throws(any Error) in
				try await node.waitUntilOnline(logger: logger)
				// Ownership is scoped to the tailnet this server belongs to.
				guard let tailnet = try await node.selfNode().tailnet else { throw ServerFailure.missingTailnet }
				let responder = makeResponder(tailnet)
				var delay = Duration.seconds(5)
				while true {
					let started = clock.now
					do {
						try await serveOneGeneration(responder)
					} catch  where !Task.isCancelled {
						readiness.serving(false, problem: "HTTPS stopped: \(error)")
						logger.info(
							"HTTPS service stopped; restarting",
							metadata: ["error": "\(error)", "delay": "\(delay)"]
						)
					}
					// A generation that ran for a while resets the backoff.
					if started.duration(to: clock.now) > .seconds(600) { delay = .seconds(5) }
					try await clock.sleep(for: delay)
					delay = min(delay * 2, .seconds(300))
				}
			}
		} catch  where Task.isShuttingDownGracefully || Task.isCancelled {
			// Graceful shutdown stopped the listeners and certificate service.
			readiness.serving(false, problem: "shutting down")
		}
	}

	private func serveOneGeneration(_ responder: RouterResponder<OwlRequestContext>) async throws(any Error) {
		let certificate: ManagedCertificate
		if let dnsName {
			certificate = try ManagedCertificate(node: node, hostname: dnsName, storageDirectory: certificateDirectory)
		} else {
			certificate = try await ManagedCertificate(node: node, storageDirectory: certificateDirectory)
		}
		let me = try await node.selfNode()
		let addressCount = [me.ipv4Address, me.ipv6Address].compactMap(\.self).count
		guard addressCount > 0 else { throw HTTPSFailure.listenersEnded }
		let listeners = ListenerReadiness(count: addressCount, readiness: readiness)
		// The tailnet server listens on each of the node's addresses and waits for the
		// certificate's first issue before binding.
		let app = Application(
			responder: responder,
			server: try .tailscale(
				node: node,
				port: 443,
				transportSecurity: .managed(certificate),
				onListening: { _ in await listeners.didBind() }
			),
			eventLoopGroupProvider: .shared(loops),
			logger: logger
		)
		defer { readiness.serving(false, problem: "HTTPS stopped") }
		try await withThrowingTaskGroup(of: Void.self) { tasks in
			defer { tasks.cancelAll() }
			tasks.addTask {
				try await certificate.run()
				throw HTTPSFailure.certificateServiceEnded
			}
			tasks.addTask {
				try await app.run()
				throw HTTPSFailure.listenersEnded
			}
			// Either long-running child ending terminates this generation.
			while try await tasks.next() != nil {}
			throw HTTPSFailure.listenersEnded
		}
	}
}
