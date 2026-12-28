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

/// Renders the Markdown agents put in a notification's body, in the app's detail view. Parsing
/// is swift-markdown's GFM (tables, task lists, strikethrough); the views are SwiftUI. macOS is
/// listed so the parser's tests run with `swift test`.
let package = Package(
	name: "OwlMarkdown",
	platforms: [
		.iOS(.v26), .macOS(.v26),
	],
	products: [
		.library(name: "OwlMarkdown", targets: ["OwlMarkdown"])
	],
	dependencies: [
		.package(url: "https://github.com/swiftlang/swift-markdown.git", from: "0.9.0")
	],
	targets: [
		.target(
			name: "OwlMarkdown",
			dependencies: [
				.product(name: "Markdown", package: "swift-markdown")
			],
			swiftSettings: languageSettings
		),
		.testTarget(
			name: "OwlMarkdownTests",
			dependencies: [
				.target(name: "OwlMarkdown")
			],
			swiftSettings: languageSettings
		),
	],
	swiftLanguageModes: [.v6]
)
