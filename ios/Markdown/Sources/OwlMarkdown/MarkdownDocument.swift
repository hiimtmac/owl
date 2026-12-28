public import Foundation
import Markdown

/// A notification body parsed as GitHub-flavored Markdown, reduced to the blocks the detail view
/// draws. Inline styling is in each `AttributedString` as `inlinePresentationIntent` and `link`,
/// which SwiftUI's `Text` renders as is.
public struct MarkdownDocument: Sendable, Equatable {
	public var blocks: [MarkdownBlock]

	public init(blocks: [MarkdownBlock]) {
		self.blocks = blocks
	}

	public init(parsing source: String) {
		blocks = Self.blocks(in: Document(parsing: source))
	}

	/// The text without Markdown syntax, on one line, for a list row's preview.
	public var plainText: String {
		blocks.map(\.plainText)
			.joined(separator: " ")
			.split(whereSeparator: \.isNewline)
			.joined(separator: " ")
	}
}

public indirect enum MarkdownBlock: Sendable, Equatable {
	case paragraph(AttributedString)
	case heading(level: Int, AttributedString)
	case list(MarkdownList)
	case quote([MarkdownBlock])
	case code(language: String?, String)
	case table(MarkdownTable)
	case rule

	var plainText: String {
		switch self {
		case .paragraph(let text), .heading(_, let text): String(text.characters)
		case .list(let list): list.items.flatMap(\.blocks).map(\.plainText).joined(separator: " ")
		case .quote(let blocks): blocks.map(\.plainText).joined(separator: " ")
		case .code(_, let code): code
		case .table(let table):
			([table.header] + table.rows).flatMap { $0 }.map { String($0.characters) }.joined(separator: " ")
		case .rule: ""
		}
	}
}

public struct MarkdownList: Sendable, Equatable {
	public struct Item: Sendable, Equatable {
		/// `true` checked, `false` unchecked, `nil` for an item that is not a task.
		public var checked: Bool?
		public var blocks: [MarkdownBlock]

		public init(checked: Bool? = nil, blocks: [MarkdownBlock]) {
			self.checked = checked
			self.blocks = blocks
		}
	}

	/// The first item's number, or `nil` for a bulleted list.
	public var start: Int?
	public var items: [Item]

	public init(start: Int? = nil, items: [Item]) {
		self.start = start
		self.items = items
	}
}

public struct MarkdownTable: Sendable, Equatable {
	public enum Alignment: Sendable, Equatable {
		case leading, center, trailing
	}

	/// One per column, the same count as `header` and every row.
	public var alignments: [Alignment]
	public var header: [AttributedString]
	public var rows: [[AttributedString]]

	public init(alignments: [Alignment], header: [AttributedString], rows: [[AttributedString]]) {
		self.alignments = alignments
		self.header = header
		self.rows = rows
	}
}

// MARK: Conversion

extension MarkdownDocument {
	private static func blocks(in container: some Markup) -> [MarkdownBlock] {
		container.children.compactMap(block)
	}

	private static func block(_ markup: any Markup) -> MarkdownBlock? {
		switch markup {
		case let paragraph as Paragraph:
			.paragraph(inlines(in: paragraph))
		case let heading as Heading:
			.heading(level: heading.level, inlines(in: heading))
		case let quote as BlockQuote:
			.quote(blocks(in: quote))
		case let code as CodeBlock:
			.code(language: code.language.flatMap { $0.isEmpty ? nil : $0 }, trimmingTrailingNewlines(code.code))
		case let html as HTMLBlock:
			.paragraph(AttributedString(trimmingTrailingNewlines(html.rawHTML)))
		case is ThematicBreak:
			.rule
		case let list as UnorderedList:
			.list(MarkdownList(items: list.listItems.map(item)))
		case let list as OrderedList:
			.list(MarkdownList(start: Int(list.startIndex), items: list.listItems.map(item)))
		case let table as Table:
			.table(
				MarkdownTable(
					alignments: table.columnAlignments.map {
						switch $0 {
						case .center: .center
						case .right: .trailing
						case .left, nil: .leading
						}
					},
					header: table.head.cells.map { inlines(in: $0) },
					rows: table.body.rows.map { $0.cells.map { inlines(in: $0) } }
				)
			)
		default:
			nil
		}
	}

	private static func item(_ item: ListItem) -> MarkdownList.Item {
		MarkdownList.Item(
			checked: item.checkbox.map { $0 == .checked },
			blocks: blocks(in: item)
		)
	}

	private static func inlines(
		in container: some Markup,
		intent: InlinePresentationIntent = [],
		link: URL? = nil
	) -> AttributedString {
		var result = AttributedString()
		for child in container.children {
			result += inline(child, intent: intent, link: link)
		}
		return result
	}

	private static func inline(_ markup: any Markup, intent: InlinePresentationIntent, link: URL?) -> AttributedString {
		func styled(_ string: String, adding added: InlinePresentationIntent = []) -> AttributedString {
			var text = AttributedString(string)
			let combined = intent.union(added)
			if !combined.isEmpty { text.inlinePresentationIntent = combined }
			if let link { text.link = link }
			return text
		}
		switch markup {
		case let text as Markdown.Text:
			return styled(text.string)
		case is SoftBreak:
			return styled(" ")
		case is LineBreak:
			return styled("\n")
		case let code as InlineCode:
			return styled(code.code, adding: .code)
		case let html as InlineHTML:
			return styled(html.rawHTML)
		case let symbol as SymbolLink:
			return styled(symbol.destination ?? "", adding: .code)
		case is Emphasis:
			return inlines(in: markup, intent: intent.union(.emphasized), link: link)
		case is Strong:
			return inlines(in: markup, intent: intent.union(.stronglyEmphasized), link: link)
		case is Strikethrough:
			return inlines(in: markup, intent: intent.union(.strikethrough), link: link)
		case let anchor as Markdown.Link:
			// Relative links have nowhere to go from a notification; keep their text only.
			let url = anchor.destination.flatMap(URL.init(string:)).flatMap { $0.scheme == nil ? nil : $0 }
			return inlines(in: anchor, intent: intent, link: url ?? link)
		case let image as Markdown.Image:
			// Images are not loaded: show the alt text, or the source if there is none.
			let alt = inlines(in: image, intent: intent, link: link)
			return alt.characters.isEmpty ? styled(image.source ?? "") : alt
		default:
			return inlines(in: markup, intent: intent, link: link)
		}
	}

	private static func trimmingTrailingNewlines(_ string: String) -> String {
		var string = string
		while string.last?.isNewline == true { string.removeLast() }
		return string
	}
}
