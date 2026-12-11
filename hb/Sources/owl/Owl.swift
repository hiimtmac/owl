import ArgumentParser
import AsyncHTTPClient
import FCM
#if canImport(FoundationEssentials)
	import FoundationEssentials
#else
	import Foundation
#endif
import Logging
import NIOCore
import NIOPosix
import ServerCore
import ServiceLifecycle
import Tailscale
import TailscaleServiceLifecycle
import UnixSignals

@main
struct Owl: AsyncParsableCommand {
	static let configuration = CommandConfiguration(
		commandName: "owl-server",
		abstract: "Serve the Owl notification API on an embedded tailnet node and deliver pushes through APNs and FCM."
	)

	@Option(help: "Volume directory holding node/, certificates/ and database/ subdirectories.")
	var stateDirectory = "/var/lib/owl"

	@Option(help: "Tailnet hostname to register.")
	var hostname = "owl"

	@Option(
		name: .customLong("tag"),
		help: "Tag to advertise; repeat for more. The auth key must be allowed to use it."
	)
	var tags: [String] = ["tag:owl-server"]

	@Option(help: "Control server URL, for example a Headscale instance.")
	var controlURL: String?

	@Option(help: "File containing the server's auth key. Used only until the first enrollment succeeds.")
	var authKeyFile: String?

	@Option(help: "Exact MagicDNS name for the certificate. Defaults to the node's first certificate domain.")
	var dnsName: String?

	@Option(help: "Application capability name the tailnet policy grants Owl actions under.")
	var capability = "owl.example.com/cap/notifications"

	@Option(help: "APNs .p8 signing key file.")
	var apnsKeyFile: String?

	@Option(help: "APNs key ID.")
	var apnsKeyID: String?

	@Option(help: "Apple developer team ID.")
	var apnsTeamID: String?

	@Option(help: "The iOS app's bundle ID (the APNs topic).")
	var apnsTopic: String?

	@Flag(help: "Record pushes as accepted without contacting APNs, for testing without Apple credentials.")
	var apnsDryRun = false

	@Option(name: .customLong("fcm-project-id"), help: "Firebase project ID for FCM delivery.")
	var fcmProjectID: String?

	@Option(help: "Google service-account JSON file for FCM delivery.")
	var fcmCredentialsFile: String?

	@Option(help: "Pod-network address for the /livez and /readyz probes.")
	var probeHost = "0.0.0.0"

	@Option(help: "Port for the /livez and /readyz probes; 0 disables them.")
	var probePort = 8081

	@Option(help: "Log level: trace, debug, info, notice, warning, error or critical.")
	var logLevel = "info"

	mutating func validate() throws(ValidationError) {
		if !apnsDryRun, apnsKeyFile == nil || apnsKeyID == nil || apnsTeamID == nil || apnsTopic == nil {
			throw ValidationError(
				"Pass --apns-key-file, --apns-key-id, --apns-team-id and --apns-topic, or --apns-dry-run."
			)
		}
		if (fcmProjectID == nil) != (fcmCredentialsFile == nil) {
			throw ValidationError("Pass --fcm-project-id and --fcm-credentials-file together.")
		}
		guard Logger.Level(rawValue: logLevel) != nil else { throw ValidationError("Unknown --log-level \(logLevel).") }
		if let dnsName, !dnsName.hasSuffix(".ts.net") || dnsName.contains("*") {
			throw ValidationError("--dns-name must be the node's full MagicDNS name, such as owl.example.ts.net.")
		}
	}

	func run() async throws(any Error) {
		let level = Logger.Level(rawValue: logLevel) ?? .info
		LoggingSystem.bootstrap { label in
			var handler = StreamLogHandler.standardError(label: label)
			handler.logLevel = level
			return handler
		}
		let logger = Logger(label: "owl")
		let paths = try StatePaths(root: stateDirectory)

		let authKey: String?
		if paths.isEnrolled {
			authKey = nil
		} else {
			guard let authKeyFile else { throw ServerFailure.authKeyRequired }
			authKey = try StatePaths.secret(file: authKeyFile)
		}
		var configuration = NodeConfiguration(hostname: hostname, ephemeral: false)
		configuration.clientName = "owl-server"
		configuration.tags = tags
		if let controlURL { configuration.controlURL = controlURL }
		let identity = try await NodeIdentity(keyFile: paths.identityFile)
		let node = try TailscaleNode(configuration: configuration, identity: consume identity, authKey: authKey)

		let store = try await Store.open(path: paths.databaseFile, logger: logger)
		var fcmHTTP: HTTPClient?
		do {
			let fcm: FCMPushSender?
			if let fcmProjectID, let fcmCredentialsFile {
				let http = HTTPClient(configuration: .init(redirectConfiguration: .disallow))
				fcmHTTP = http
				let credentials = try Data(contentsOf: URL(fileURLWithPath: fcmCredentialsFile))
				let tokens = try ServiceAccountTokenProvider(credentialsJSON: credentials, httpClient: http)
				let client = try FCMClient(projectID: fcmProjectID, httpClient: http) {
					try await tokens.accessToken()
				}
				fcm = FCMPushSender(client: client)
			} else {
				fcm = nil
			}
			let sender: any PushSender
			var services: [any Service] = [NodeService(node)]
			if apnsDryRun {
				logger.warning("APNs dry run: pushes are recorded as accepted and never sent")
				sender = DryRunPushSender(logger: logger)
			} else if let apnsKeyFile, let apnsKeyID, let apnsTeamID, let apnsTopic {
				let apns = try APNSPushSender(
					.init(
						privateKey: StatePaths.secret(file: apnsKeyFile),
						keyID: apnsKeyID,
						teamID: apnsTeamID,
						topic: apnsTopic
					)
				)
				services.append(apns.clients)
				sender = apns
			} else {
				throw ValidationError("APNs credentials are incomplete.")
			}

			let queue = DeliveryQueue()
			let readiness = Readiness()
			let loops = MultiThreadedEventLoopGroup(numberOfThreads: 2)
			let capability = capability
			let fcmEnabled = fcm != nil
			services.append(
				DeliveryService(
					store: store,
					sender: ProviderPushSender(apns: sender, fcm: fcm),
					queue: queue,
					logger: logger
				)
			)
			services.append(
				HTTPSService(
					node: node,
					routes: { tailnet in
						OwlRoutes(
							store: store,
							queue: queue,
							resolver: NodePeerResolver(node: node),
							authorizer: Authorizer(capability: capability, tailnet: tailnet),
							fcmEnabled: fcmEnabled
						).router()
					},
					dnsName: dnsName,
					certificateDirectory: paths.certificateDirectory,
					loops: loops,
					readiness: readiness,
					logger: logger
				)
			)
			if probePort > 0 {
				services.append(
					ProbeService(host: probeHost, port: probePort, readiness: readiness, store: store, logger: logger)
				)
			}

			var failure: any Error?
			do {
				// Every service runs until shutdown except the enrollment marker, which may finish early.
				var configurations = services.map { ServiceGroupConfiguration.ServiceConfiguration(service: $0) }
				configurations.append(
					.init(
						service: EnrollmentMarker(node: node, paths: paths, logger: logger),
						successTerminationBehavior: .ignore
					)
				)
				let group = ServiceGroup(
					configuration: .init(
						services: configurations,
						gracefulShutdownSignals: [.sigterm, .sigint],
						logger: logger
					)
				)
				try await group.run()
			} catch {
				failure = error
			}
			do { try await loops.shutdownGracefully() } catch {
				logger.info("Event-loop cleanup failed", metadata: ["error": "\(error)"])
				if failure == nil { failure = error }
			}
			if let http = fcmHTTP {
				fcmHTTP = nil
				do { try await http.shutdown() } catch {
					logger.info("FCM HTTP cleanup failed")
					if failure == nil { failure = error }
				}
			}
			if let failure { throw failure }
		} catch {
			if let fcmHTTP { try? await fcmHTTP.shutdown() }
			do { try await store.close() } catch {
				logger.info("Database cleanup failed", metadata: ["error": "\(error)"])
			}
			throw error
		}
		try await store.close()
	}
}

/// Records the first successful authorization, after which restarts no longer need the auth key.
private struct EnrollmentMarker: Service {
	let node: TailscaleNode
	let paths: StatePaths
	let logger: Logger

	func run() async throws(any Error) {
		guard !paths.isEnrolled else { return }
		try await cancelWhenGracefulShutdown { [self] () async throws(any Error) in
			try await node.waitUntilOnline(logger: logger)
			try Data("authorized\n".utf8).write(to: URL(fileURLWithPath: paths.enrollmentMarker), options: .atomic)
			let me = try await node.selfNode()
			logger.info("Enrolled as \(me.fullyQualifiedName(trailingDot: false)); the auth key is no longer needed")
		}
	}
}
