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

/// The Owl HTTP API's request and response bodies, shared by the server, the CLI and the iOS app.
/// It has no dependencies so the app can link it without the server's packages.
let package = Package(
	name: "OwlKit",
	platforms: [
		.macOS(.v26), .iOS(.v26),
	],
	products: [
		.library(name: "OwlCore", targets: ["OwlCore"])
	],
	targets: [
		.target(
			name: "OwlCore",
			swiftSettings: languageSettings
		),
		.testTarget(
			name: "OwlCoreTests",
			dependencies: [
				.target(name: "OwlCore")
			],
			swiftSettings: languageSettings
		),
	],
	swiftLanguageModes: [.v6]
)
