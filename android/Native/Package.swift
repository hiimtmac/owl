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

// One graph for the embedded node and its JNI bridge. swift-java 0.7.0 needs
// SwiftSyntax 603 and swift-new-codable accepts 603.0.2..<605, so both resolve
// together. The bridge's jextract plugin generates the Java API and JNI thunks.
let package = Package(
	name: "OwlNative",
	platforms: [.macOS(.v26)],
	products: [.library(name: "OwlJNI", type: .dynamic, targets: ["OwlJNI"])],
	dependencies: [
		.package(url: "https://github.com/hiimtmac/swift-tailscale.git", .upToNextMinor(from: "0.1.0")),
		// The Java half (SwiftKitCore) is built from this same checkout, so both halves match.
		.package(url: "https://github.com/swiftlang/swift-java.git", from: "0.7.0"),
	],
	targets: [
		.target(
			name: "OwlNative",
			dependencies: [
				.product(name: "Tailscale", package: "swift-tailscale"),
				.product(name: "TailscaleProxy", package: "swift-tailscale"),
			],
			swiftSettings: languageSettings
		),
		.target(
			name: "OwlJNI",
			dependencies: [
				"OwlNative",
				.product(name: "SwiftJava", package: "swift-java"),
			],
			exclude: ["swift-java.config"],
			swiftSettings: languageSettings,
			plugins: [.plugin(name: "JExtractSwiftPlugin", package: "swift-java")]
		),
	],
	swiftLanguageModes: [.v6]
)
