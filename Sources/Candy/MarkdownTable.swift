import SwiftUI
import CandyKit

/// Lays out a markdown table as a grid: columns take their natural content
/// width, and shrink (widest first, down to a minimum) when the table would
/// exceed the available width so cells wrap instead of overflowing. Mirrors
/// Sweet TUI's table layout, drawn with real SwiftUI borders.
struct MarkdownTableLayout: Layout {
    let columns: Int
    let rows: Int
    let hGap: CGFloat = 0
    let vGap: CGFloat = 0
    let minColumnWidth: CGFloat = 44

    struct Cache {
        var widths: [CGFloat] = []
        var rowHeights: [CGFloat] = []
        var size: CGSize = .zero
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let count = subviews.count
        guard count > 0, columns > 0, rows > 0, count == columns * rows else { return .zero }
        var widths = [CGFloat](repeating: 0, count: columns)
        for i in 0..<count {
            let c = i % columns
            let w = subviews[i].sizeThatFits(.unspecified).width
            widths[c] = max(widths[c], w)
        }
        for c in 0..<columns { widths[c] = max(widths[c], minColumnWidth) }
        let available = proposal.width ?? .infinity
        func totalWidth() -> CGFloat { widths.reduce(0, +) + CGFloat(columns - 1) * hGap }
        while totalWidth() > available {
            var widest = -1
            for c in 0..<columns where widths[c] > minColumnWidth {
                if widest < 0 || widths[c] > widths[widest] { widest = c }
            }
            if widest < 0 { break }
            widths[widest] -= 1
        }
        var rowHeights = [CGFloat](repeating: 0, count: rows)
        for i in 0..<count {
            let r = i / columns
            let c = i % columns
            let h = subviews[i].sizeThatFits(ProposedViewSize(width: widths[c], height: nil)).height
            rowHeights[r] = max(rowHeights[r], h)
        }
        let size = CGSize(width: totalWidth(), height: rowHeights.reduce(0, +) + CGFloat(rows - 1) * vGap)
        cache.widths = widths
        cache.rowHeights = rowHeights
        cache.size = size
        return size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        guard cache.widths.count == columns, cache.rowHeights.count == rows else { return }
        var y = bounds.minY
        for r in 0..<rows {
            var x = bounds.minX
            for c in 0..<columns {
                let i = r * columns + c
                if i < subviews.count {
                    let w = cache.widths[c]
                    let h = cache.rowHeights[r]
                    subviews[i].place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: w, height: h))
                }
                x += cache.widths[c] + hGap
            }
            y += cache.rowHeights[r] + vGap
        }
    }
}

/// A markdown table rendered as a bordered grid with a header row, matching
/// Sweet TUI's box-drawn tables.
struct MarkdownTableView: View {
    let headers: [String]
    let rows: [[String]]

    private var codeSize: CGFloat { Theme.readingSize * 0.9 }

    var body: some View {
        let cols = max(headers.count, rows.map(\.count).max() ?? 0)
        let allRows = [headers] + rows
        let rowCount = allRows.count
        MarkdownTableLayout(columns: cols, rows: rowCount) {
            ForEach(0..<rowCount, id: \.self) { r in
                ForEach(0..<cols, id: \.self) { c in
                    let cells = allRows[r]
                    MarkdownTableCell(
                        text: c < cells.count ? cells[c] : "",
                        header: r == 0,
                        row: r,
                        col: c,
                        lastRow: rowCount - 1,
                        lastCol: cols - 1,
                        fontSize: codeSize
                    )
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.hair, lineWidth: 1))
    }
}

private struct MarkdownTableCell: View {
    let text: String
    let header: Bool
    let row: Int
    let col: Int
    let lastRow: Int
    let lastCol: Int
    let fontSize: CGFloat

    var body: some View {
        Text(MarkdownRenderer.inline(text.isEmpty ? " " : text, size: fontSize, weight: header ? .semibold : .regular, color: header ? Theme.ink : Theme.ink2))
            .lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(header ? Theme.hair.opacity(0.45) : Color.clear)
            .overlay(alignment: .trailing) {
                if col < lastCol {
                    Rectangle().fill(Theme.hair).frame(width: 1)
                }
            }
            .overlay(alignment: .bottom) {
                if row < lastRow {
                    Rectangle().fill(Theme.hair).frame(height: 1)
                }
            }
    }
}
