// swift-tools-version: 6.4

import PackageDescription

let languageSettings: [SwiftSetting] = [
	.strictMemorySafety(),
	.enableExperimentalFeature("Lifetimes"),
	.enableUpcomingFeature("ExistentialAny"),
	.enableUpcomingFeature("InternalImportsByDefault"),
	.enableUpcomingFeature("MemberImportVisibility"),
	.enableUpcomingFeature("ImmutableWeakCaptures"),
	.enableUpcomingFeature("NonisolatedNonsendingByDefault"),
	.enableUpcomingFeature("InferIsolatedConformances"),
]

/// The `owl` command: a persistent, user-owned tailnet node that asks the Owl server to notify
/// its owner. Agent hooks call it; it needs no Tailscale installation on the host.
let package = Package(
	name: "CLI",
	platforms: [
		.macOS(.v26)
	],
	products: [
		.executable(name: "owl", targets: ["owl"])
	],
	dependencies: [
		.package(url: "https://github.com/hiimtmac/swift-tailscale.git", .upToNextMinor(from: "0.1.0")),
		.package(url: "https://github.com/hiimtmac/swift-tailscale-async-http-client.git", .upToNextMinor(from: "0.1.0")),
		.package(url: "https://github.com/hiimtmac/swift-tailscale-service-lifecycle.git", .upToNextMinor(from: "0.1.0")),
		.package(name: "OwlKit", path: "../shared"),
		.package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.8.2"),
		.package(url: "https://github.com/swift-server/async-http-client.git", from: "1.37.0"),
		.package(url: "https://github.com/swift-server/swift-service-lifecycle.git", from: "2.13.0"),
		.package(url: "https://github.com/apple/swift-nio.git", from: "2.106.0"),
		.package(url: "https://github.com/apple/swift-log.git", from: "1.17.2"),
		.package(url: "https://github.com/apple/swift-system.git", from: "1.9.0"),
		.package(url: "https://github.com/swiftlang/swift-subprocess.git", from: "1.0.2", traits: []),
	],
	targets: [
		.target(
			name: "CLICore",
			dependencies: [
				.product(name: "Logging", package: "swift-log"),
				.product(name: "SystemPackage", package: "swift-system"),
				.product(name: "OwlCore", package: "OwlKit"),
				.product(name: "AsyncHTTPClient", package: "async-http-client"),
				.product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
				.product(name: "UnixSignals", package: "swift-service-lifecycle"),
				.product(name: "Tailscale", package: "swift-tailscale"),
				.product(name: "TailscaleAsyncHTTPClient", package: "swift-tailscale-async-http-client"),
				.product(name: "TailscaleServiceLifecycle", package: "swift-tailscale-service-lifecycle"),
				.product(name: "NIOCore", package: "swift-nio"),
				.product(name: "NIOHTTP1", package: "swift-nio"),
			],
			swiftSettings: languageSettings
		),
		.executableTarget(
			name: "owl",
			dependencies: [
				.product(name: "Subprocess", package: "swift-subprocess"),
				.target(name: "CLICore"),
				.product(name: "OwlCore", package: "OwlKit"),
				.product(name: "ArgumentParser", package: "swift-argument-parser"),
				.product(name: "Logging", package: "swift-log"),
				.product(name: "SystemPackage", package: "swift-system"),
				.product(name: "Tailscale", package: "swift-tailscale"),
			],
			swiftSettings: languageSettings
		),
		.testTarget(
			name: "CLICoreTests",
			dependencies: [
				"CLICore",
				.product(name: "OwlCore", package: "OwlKit"),
				.product(name: "AsyncHTTPClient", package: "async-http-client"),
				.product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
				.product(name: "TailscaleServiceLifecycle", package: "swift-tailscale-service-lifecycle"),
				.product(name: "NIOCore", package: "swift-nio"),
				.product(name: "NIOHTTP1", package: "swift-nio"),
			],
			swiftSettings: languageSettings
		),
	],
	swiftLanguageModes: [.v6]
)
