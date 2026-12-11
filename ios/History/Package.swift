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

/// The iOS app's local notification history: a SwiftData store in the App Group container,
/// shared by the app and its notification service extension. macOS is listed so the store's
/// tests run with `swift test`.
let package = Package(
	name: "OwlHistory",
	platforms: [
		.iOS(.v26), .macOS(.v26),
	],
	products: [
		.library(name: "OwlHistory", targets: ["OwlHistory"])
	],
	dependencies: [
		.package(name: "OwlKit", path: "../../shared")
	],
	targets: [
		.target(
			name: "OwlHistory",
			dependencies: [
				.product(name: "OwlCore", package: "OwlKit")
			],
			swiftSettings: languageSettings
		),
		.testTarget(
			name: "OwlHistoryTests",
			dependencies: [
				.target(name: "OwlHistory"),
				.product(name: "OwlCore", package: "OwlKit"),
			],
			swiftSettings: languageSettings
		),
	],
	swiftLanguageModes: [.v6]
)
