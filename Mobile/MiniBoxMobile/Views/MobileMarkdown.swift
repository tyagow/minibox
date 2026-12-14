import SwiftUI

/// Foundation parses Markdown. Only native, selectable text is displayed, with no remote assets.
struct MobileMarkdown: View {
    enum Block {
        case heading(Int, AttributedString)
        case paragraph(String?, AttributedString)
        case code(String)
        case table([[AttributedString]])
    }

    let blocks: [Block]

    init(_ source: String) {
        var text = (try? AttributedString(markdown: source)) ?? AttributedString(source)
        text.link = nil
        var result: [Block] = []
        var tableID: Int?
        var rows: [[AttributedString]] = []
        for (intent, range) in text.runs[\.presentationIntent] {
            let parts = intent?.components ?? []
            var content = AttributedString(text[range])
            content.presentationIntent = nil
            if tableID != nil, parts.last?.identity != tableID {
                result.append(.table(rows))
                rows = []
                tableID = nil
            }
            switch parts.first?.kind {
            case .header(let level):
                result.append(.heading(level, content))
            case .codeBlock:
                result.append(.code(String(content.characters)))
            case .tableCell(let column):
                tableID = parts.last?.identity
                if column == 0 || rows.isEmpty { rows.append([]) }
                rows[rows.count - 1].append(content)
            default:
                var marker: String?
                for part in parts {
                    if case .listItem(let index) = part.kind { marker = "\(index)." }
                    if case .unorderedList = part.kind { marker = "•" }
                }
                result.append(.paragraph(marker, content))
            }
        }
        if !rows.isEmpty { result.append(.table(rows)) }
        blocks = result
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(blocks.indices, id: \.self) { index in
                switch blocks[index] {
                case .heading(let level, let title):
                    Text(title).font(level == 1 ? .title2.bold() : .headline)
                        .accessibilityAddTraits(.isHeader)
                case .paragraph(let marker, let text):
                    HStack(alignment: .firstTextBaseline) {
                        if let marker { Text(marker).foregroundStyle(Dusk.mint) }
                        Text(text)
                    }
                case .code(let code):
                    ScrollView(.horizontal) {
                        Text(verbatim: code).font(.callout.monospaced()).padding(12)
                    }
                    .mobileInsetSurface()
                case .table(let rows):
                    ScrollView(.horizontal) {
                        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 10) {
                            ForEach(rows.indices, id: \.self) { row in
                                GridRow {
                                    ForEach(rows[row].indices, id: \.self) { col in
                                        Text(rows[row][col]).font(row == 0 ? .headline : .callout)
                                    }
                                }
                                if row == 0 { Divider().gridCellUnsizedAxes(.horizontal) }
                            }
                        }.padding(12)
                    }
                    .mobileInsetSurface()
                }
            }
        }
        .textSelection(.enabled)
    }
}
