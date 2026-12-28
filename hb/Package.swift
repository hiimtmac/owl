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

/// The Owl notification server: a Hummingbird API on an embedded tailnet node, SQLite storage
/// and APNs delivery. `ServerCore` holds everything testable without a tailnet or APNs.
let package = Package(
	name: "Server",
	platforms: [
		.macOS(.v26)
	],
	products: [
		.executable(name: "owl", targets: ["owl"])
	],
	dependencies: [
		.package(url: "https://github.com/hiimtmac/swift-tailscale.git", .upToNextMinor(from: "0.1.0")),
		.package(url: "https://github.com/hiimtmac/swift-tailscale-hummingbird.git", .upToNextMinor(from: "0.1.0")),
		.package(url: "https://github.com/hiimtmac/swift-tailscale-service-lifecycle.git", .upToNextMinor(from: "0.1.0")),
		.package(name: "OwlKit", path: "../shared"),
		.package(url: "https://github.com/swift-server/async-http-client.git", from: "1.37.0"),
		.package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.8.2"),
		.package(url: "https://github.com/hummingbird-project/hummingbird.git", from: "2.29.0", traits: []),
		.package(url: "https://github.com/swift-server-community/APNSwift.git", from: "8.0.0"),
		.package(url: "https://github.com/vapor/sqlite-nio.git", from: "1.13.2"),
		.package(url: "https://github.com/apple/swift-crypto.git", from: "5.1.2"),
		.package(url: "https://github.com/apple/swift-log.git", from: "1.17.2"),
		.package(url: "https://github.com/apple/swift-nio.git", from: "2.106.0"),
		.package(url: "https://github.com/swift-server/swift-service-lifecycle.git", from: "2.13.0"),
	],
	targets: [
		.target(
			name: "FCM",
			dependencies: [
				.product(name: "NIOCore", package: "swift-nio"),
				.product(name: "AsyncHTTPClient", package: "async-http-client"),
				.product(name: "CryptoExtras", package: "swift-crypto"),
				.product(name: "NIOHTTP1", package: "swift-nio"),
			],
			swiftSettings: languageSettings
		),
		.testTarget(
			name: "FCMTests",
			dependencies: [
				.target(name: "FCM"),
				.product(name: "AsyncHTTPClient", package: "async-http-client"),
				.product(name: "CryptoExtras", package: "swift-crypto"),
				.product(name: "NIOHTTP1", package: "swift-nio"),
				.product(name: "NIOCore", package: "swift-nio"),
			],
			swiftSettings: languageSettings
		),
		.target(
			name: "ServerCore",
			dependencies: [
				.target(name: "FCM"),
				.product(name: "OwlCore", package: "OwlKit"),
				.product(name: "APNS", package: "APNSwift"),
				.product(name: "APNSCore", package: "APNSwift"),
				.product(name: "Crypto", package: "swift-crypto"),
				.product(name: "Hummingbird", package: "hummingbird"),
				.product(name: "Logging", package: "swift-log"),
				.product(name: "NIOCore", package: "swift-nio"),
				.product(name: "NIOPosix", package: "swift-nio"),
				.product(name: "SQLiteNIO", package: "sqlite-nio"),
				.product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
				.product(name: "Tailscale", package: "swift-tailscale"),
				.product(name: "TailscaleHTTPS", package: "swift-tailscale"),
				.product(name: "TailscaleNIO", package: "swift-tailscale"),
				.product(name: "TailscaleHummingbird", package: "swift-tailscale-hummingbird"),
			],
			swiftSettings: languageSettings
		),
		.executableTarget(
			name: "owl",
			dependencies: [
				.target(name: "FCM"),
				.product(name: "AsyncHTTPClient", package: "async-http-client"),
				.target(name: "ServerCore"),
				.product(name: "ArgumentParser", package: "swift-argument-parser"),
				.product(name: "Logging", package: "swift-log"),
				.product(name: "NIOCore", package: "swift-nio"),
				.product(name: "NIOPosix", package: "swift-nio"),
				.product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
				.product(name: "UnixSignals", package: "swift-service-lifecycle"),
				.product(name: "Tailscale", package: "swift-tailscale"),
				.product(name: "TailscaleServiceLifecycle", package: "swift-tailscale-service-lifecycle"),
			],
			swiftSettings: languageSettings
		),
		.testTarget(
			name: "ServerCoreTests",
			dependencies: [
				.target(name: "FCM"),
				.target(name: "ServerCore"),
				.product(name: "SQLiteNIO", package: "sqlite-nio"),
				.product(name: "APNSCore", package: "APNSwift"),
				.product(name: "OwlCore", package: "OwlKit"),
				.product(name: "Hummingbird", package: "hummingbird"),
				.product(name: "HummingbirdTesting", package: "hummingbird"),
				.product(name: "Logging", package: "swift-log"),
				.product(name: "NIOCore", package: "swift-nio"),
				.product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
			],
			swiftSettings: languageSettings
		),
	],
	swiftLanguageModes: [.v6]
)
