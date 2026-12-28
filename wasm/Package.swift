// swift-tools-version: 6.4
// swift-format-ignore-file

import PackageDescription

let package = Package(
	name: "OwlWeb",
	dependencies: [
		.package(url: "https://github.com/hiimtmac/swift-tailscale.git", .upToNextMinor(from: "0.1.0")),
		.package(url: "https://github.com/hiimtmac/swift-tailscale-browser.git", branch: "main"),
		.package(name: "OwlKit", path: "../shared"),
		.package(url: "https://github.com/apple/swift-nio.git", from: "2.106.0"),
		.package(url: "https://github.com/hiimtmac/swift-nio-ssl.git", revision: "a2634efc91f6cf18f31a2c1360ed1534a9384994"),
		.package(url: "https://github.com/elementary-swift/elementary-ui", from: "0.10.0"),
		.package(url: "https://github.com/elementary-swift/elementary", from: "0.9.0"),
		.package(url: "https://github.com/swiftwasm/JavaScriptKit.git", from: "0.65.0"),
	],
	targets: [
		.executableTarget(
			name: "OwlWeb",
			dependencies: [
				.product(name: "TailscaleBrowser", package: "swift-tailscale-browser"),
				.product(name: "OwlCore", package: "OwlKit"),
				.product(name: "ElementaryUI", package: "elementary-ui"),
				.product(name: "JavaScriptEventLoop", package: "JavaScriptKit"),
				.product(name: "JavaScriptKit", package: "JavaScriptKit"),
			],
			swiftSettings: [
				.strictMemorySafety(),
				.enableExperimentalFeature("Lifetimes"),
				.enableUpcomingFeature("ExistentialAny"),
				.enableUpcomingFeature("InternalImportsByDefault"),
				.enableUpcomingFeature("MemberImportVisibility"),
				.enableUpcomingFeature("ImmutableWeakCaptures"),
				.enableUpcomingFeature("NonisolatedNonsendingByDefault"),
				.enableUpcomingFeature("InferIsolatedConformances"),
			]
		)
	],
	swiftLanguageModes: [.v6]
)
