import Foundation
import OwlMarkdown
import Testing

@Suite("Markdown parsing")
struct MarkdownDocumentTests {
	static func styled(_ string: String, _ intent: InlinePresentationIntent) -> AttributedString {
		var text = AttributedString(string)
		text.inlinePresentationIntent = intent
		return text
	}

	@Test("Plain text is one paragraph, with soft breaks as spaces")
	func paragraph() {
		let document = MarkdownDocument(parsing: "Tests pass.\nReady for review.")
		#expect(document.blocks == [.paragraph(AttributedString("Tests pass. Ready for review."))])
	}

	@Test("Emphasis, strong, code and strikethrough become inline intents, nested ones combined")
	func inlineStyles() {
		let document = MarkdownDocument(parsing: "*a* **b `c`** ~~d~~")
		let expected =
			Self.styled("a", .emphasized) + AttributedString(" ") + Self.styled("b ", .stronglyEmphasized)
			+ Self.styled("c", [.stronglyEmphasized, .code]) + AttributedString(" ")
			+ Self.styled("d", .strikethrough)
		#expect(document.blocks == [.paragraph(expected)])
	}

	@Test("Absolute links keep their URL; relative ones keep only their text")
	func links() throws {
		let document = MarkdownDocument(parsing: "[PR](https://example.com/pr/1) [file](src/a.swift)")
		guard case .paragraph(let text) = try #require(document.blocks.first) else {
			Issue.record("Expected a paragraph")
			return
		}
		let links = text.runs.map(\.link)
		#expect(links == [URL(string: "https://example.com/pr/1"), nil])
		#expect(String(text.characters) == "PR file")
	}

	@Test("Headings, rules and fenced code keep their level, language and text")
	func blocks() {
		let document = MarkdownDocument(parsing: "## Summary\n\n---\n\n```swift\nlet x = 1\n```\n")
		#expect(
			document.blocks == [
				.heading(level: 2, AttributedString("Summary")),
				.rule,
				.code(language: "swift", "let x = 1"),
			]
		)
	}

	@Test("Ordered, bulleted and task lists keep their numbering and checkboxes")
	func lists() {
		let ordered = MarkdownDocument(parsing: "3. one\n4. two")
		#expect(
			ordered.blocks == [
				.list(
					MarkdownList(
						start: 3,
						items: [
							.init(blocks: [.paragraph(AttributedString("one"))]),
							.init(blocks: [.paragraph(AttributedString("two"))]),
						]
					)
				)
			]
		)
		let tasks = MarkdownDocument(parsing: "- [x] build\n- [ ] deploy\n- note")
		#expect(
			tasks.blocks == [
				.list(
					MarkdownList(items: [
						.init(checked: true, blocks: [.paragraph(AttributedString("build"))]),
						.init(checked: false, blocks: [.paragraph(AttributedString("deploy"))]),
						.init(blocks: [.paragraph(AttributedString("note"))]),
					])
				)
			]
		)
	}

	@Test("Tables keep their header, rows and column alignment")
	func table() {
		let document = MarkdownDocument(
			parsing: """
				| Test | Result | Time |
				| :--- | :----: | ---: |
				| api | **pass** | 1.2s |
				| web | fail | 3.4s |
				"""
		)
		#expect(
			document.blocks == [
				.table(
					MarkdownTable(
						alignments: [.leading, .center, .trailing],
						header: ["Test", "Result", "Time"].map { AttributedString($0) },
						rows: [
							[AttributedString("api"), Self.styled("pass", .stronglyEmphasized), AttributedString("1.2s")],
							["web", "fail", "3.4s"].map { AttributedString($0) },
						]
					)
				)
			]
		)
	}

	@Test("Quotes nest their blocks")
	func quote() {
		let document = MarkdownDocument(parsing: "> Needs approval")
		#expect(document.blocks == [.quote([.paragraph(AttributedString("Needs approval"))])])
	}

	@Test("Plain text drops syntax and joins everything onto one line")
	func plainText() {
		let document = MarkdownDocument(
			parsing: "## Done\n\n- **3** tests fixed\n- see [PR](https://example.com)\n\n| a | b |\n|---|---|\n| 1 | 2 |"
		)
		#expect(document.plainText == "Done 3 tests fixed see PR a b 1 2")
	}
}
