public import SwiftUI

/// Draws a `MarkdownDocument` as a stack of blocks. Wide tables and code scroll sideways rather
/// than wrap. Apply `.textSelection(.enabled)` to select its text.
public struct MarkdownView: View {
	let document: MarkdownDocument

	public init(_ document: MarkdownDocument) {
		self.document = document
	}

	public init(_ source: String) {
		self.init(MarkdownDocument(parsing: source))
	}

	public var body: some View {
		BlockStack(blocks: document.blocks, spacing: 10)
	}
}

private struct BlockStack: View {
	let blocks: [MarkdownBlock]
	let spacing: CGFloat

	var body: some View {
		VStack(alignment: .leading, spacing: spacing) {
			ForEach(blocks.indices, id: \.self) { index in
				BlockView(block: blocks[index])
			}
		}
	}
}

private struct BlockView: View {
	let block: MarkdownBlock

	var body: some View {
		switch block {
		case .paragraph(let text):
			Text(text)
		case .heading(let level, let text):
			Text(text).font(Self.font(level: level))
		case .list(let list):
			ListBlock(list: list)
		case .quote(let blocks):
			BlockStack(blocks: blocks, spacing: 8)
				.foregroundStyle(.secondary)
				.padding(.leading, 12)
				.overlay(alignment: .leading) {
					Capsule().fill(.tertiary).frame(width: 3)
				}
		case .code(_, let code):
			ScrollView(.horizontal) {
				Text(code)
					.font(.footnote.monospaced())
					.padding(10)
			}
			.scrollBounceBehavior(.basedOnSize, axes: .horizontal)
			.frame(maxWidth: .infinity, alignment: .leading)
			.background(.fill.tertiary, in: .rect(cornerRadius: 8))
		case .table(let table):
			TableBlock(table: table)
		case .rule:
			Divider()
		}
	}

	private static func font(level: Int) -> Font {
		switch level {
		case 1: .title2.bold()
		case 2: .title3.bold()
		case 3: .headline
		default: .subheadline.bold()
		}
	}
}

private struct ListBlock: View {
	let list: MarkdownList

	var body: some View {
		VStack(alignment: .leading, spacing: 6) {
			ForEach(list.items.indices, id: \.self) { index in
				let item = list.items[index]
				HStack(alignment: .firstTextBaseline, spacing: 6) {
					marker(item, number: list.start.map { $0 + index })
					BlockStack(blocks: item.blocks, spacing: 6)
				}
			}
		}
	}

	@ViewBuilder
	private func marker(_ item: MarkdownList.Item, number: Int?) -> some View {
		if let checked = item.checked {
			Image(systemName: checked ? "checkmark.square" : "square")
				.foregroundStyle(.secondary)
				.accessibilityLabel(checked ? "Done" : "Not done")
		} else if let number {
			Text("\(number).").monospacedDigit()
		} else {
			Text("•")
		}
	}
}

private struct TableBlock: View {
	let table: MarkdownTable

	var body: some View {
		ScrollView(.horizontal) {
			Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
				GridRow {
					ForEach(table.header.indices, id: \.self) { column in
						Text(table.header[column])
							.bold()
							.gridColumnAlignment(alignment(column))
					}
				}
				Divider()
				ForEach(table.rows.indices, id: \.self) { row in
					GridRow {
						ForEach(table.rows[row].indices, id: \.self) { column in
							Text(table.rows[row][column])
						}
					}
					if row < table.rows.count - 1 { Divider() }
				}
			}
			.padding(.vertical, 4)
		}
		.scrollBounceBehavior(.basedOnSize, axes: .horizontal)
		.font(.subheadline)
	}

	private func alignment(_ column: Int) -> HorizontalAlignment {
		switch table.alignments.indices.contains(column) ? table.alignments[column] : .leading {
		case .leading: .leading
		case .center: .center
		case .trailing: .trailing
		}
	}
}

#Preview("Agent summary") {
	ScrollView {
		MarkdownView(
			"""
			## Migration done

			Moved **3 services** to the new queue. See [the PR](https://example.com/pr/42) for details.

			| Service | Result | Time |
			| :------ | :----: | ---: |
			| api | ✅ pass | 1.2s |
			| billing-worker | ⚠️ retried | 14.8s |
			| web | ✅ pass | 3.4s |

			- [x] Run migrations
			- [x] Update `QUEUE_URL`
			- [ ] Remove the old consumer

			> Billing retried once on a lock timeout; worth a look.

			```sh
			kubectl rollout status deploy/billing-worker
			```

			1. Merge the PR
			2. Watch the dashboards for an hour
			"""
		)
		.padding()
	}
}

#Preview("Plain text") {
	MarkdownView("Claude needs your approval to run `make deploy`.")
		.padding()
}
