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
        var naturalWidths: [CGFloat] = []
        var measuredWidth: CGFloat = -1
        var widths: [CGFloat] = []
        var rowHeights: [CGFloat] = []
        var size: CGSize = .zero
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        // Subview content changed: drop the measured widths/heights.
        cache = Cache()
    }

    private func naturalWidths(_ subviews: Subviews) -> [CGFloat] {
        guard columns > 0, rows > 0 else { return [] }
        var widths = [CGFloat](repeating: 0, count: columns)
        for i in 0..<subviews.count {
            let c = i % columns
            let w = subviews[i].sizeThatFits(.unspecified).width
            widths[c] = max(widths[c], w)
        }
        for c in 0..<columns { widths[c] = max(widths[c], minColumnWidth) }
        return widths
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let count = subviews.count
        guard count > 0, columns > 0, rows > 0, count == columns * rows else { return .zero }
        if cache.naturalWidths.count != columns {
            cache.naturalWidths = naturalWidths(subviews)
            cache.measuredWidth = -1
        }
        let available = proposal.width ?? .infinity
        if cache.measuredWidth == available, cache.widths.count == columns, cache.rowHeights.count == rows {
            return cache.size
        }
        var widths = cache.naturalWidths
        let gaps = CGFloat(columns - 1) * hGap
        let target = available - gaps
        // Shrink the widest columns first by capping them at a common width
        // (binary search instead of decrementing a point at a time).
        let total = widths.reduce(0, +)
        if total > target {
            var lo = minColumnWidth
            var hi = widths.max() ?? minColumnWidth
            if target <= CGFloat(columns) * minColumnWidth {
                for c in 0..<columns { widths[c] = minColumnWidth }
            } else {
                for _ in 0..<24 {
                    let mid = (lo + hi) / 2
                    let sum = widths.reduce(0) { $0 + min($1, max(mid, minColumnWidth)) }
                    if sum > target { hi = mid } else { lo = mid }
                }
                widths = widths.map { min($0, max(lo, minColumnWidth)) }
            }
        }
        var rowHeights = [CGFloat](repeating: 0, count: rows)
        for i in 0..<count {
            let r = i / columns
            let c = i % columns
            let h = subviews[i].sizeThatFits(ProposedViewSize(width: widths[c], height: nil)).height
            rowHeights[r] = max(rowHeights[r], h)
        }
        let size = CGSize(width: widths.reduce(0, +) + gaps, height: rowHeights.reduce(0, +) + CGFloat(rows - 1) * vGap)
        cache.widths = widths
        cache.rowHeights = rowHeights
        cache.measuredWidth = available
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
    /// Theme identity: cells bake theme colours, so a theme switch must
    /// re-evaluate this view instead of reusing the previous theme's ink.
    var themeID: String = ""

    private var codeSize: CGFloat { Theme.readingSize * 0.9 }

    var body: some View {
        let cols = max(headers.count, rows.map(\.count).max() ?? 0)
        let allRows = [headers] + rows
        let rowCount = allRows.count
        let size = codeSize
        MarkdownTableLayout(columns: cols, rows: rowCount) {
            ForEach(0..<rowCount, id: \.self) { r in
                ForEach(0..<cols, id: \.self) { c in
                    let cells = allRows[r]
                    let raw = c < cells.count ? cells[c] : ""
                    MarkdownTableCell(
                        text: MarkdownRenderer.inlineCached(
                            raw.isEmpty ? " " : raw,
                            size: size,
                            weight: r == 0 ? .semibold : .regular,
                            color: r == 0 ? Theme.ink : Theme.ink2,
                            colorKey: r == 0 ? "ink" : "ink2"
                        ),
                        header: r == 0,
                        row: r,
                        col: c,
                        lastRow: rowCount - 1,
                        lastCol: cols - 1
                    )
                }
            }
        }
        // No clipShape: clipping a tall table forces an offscreen layer per
        // table (tens of MB in long histories). The header background rounds
        // its own top corners and the border strokes the outer rounded rect.
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.hair, lineWidth: 1))
    }
}

private struct MarkdownTableCell: View {
    let text: AttributedString
    let header: Bool
    let row: Int
    let col: Int
    let lastRow: Int
    let lastCol: Int

    var body: some View {
        Text(text)
            .lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                if header {
                    UnevenRoundedRectangle(topLeadingRadius: 7, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 7)
                        .fill(Theme.hair.opacity(0.45))
                }
            }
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
