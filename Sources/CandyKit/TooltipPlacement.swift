import Foundation
import CoreGraphics

/// Where a tooltip bubble sits relative to the hovered rect.
///
/// Rule: flip away from the nearest window edge — an anchor near the top
/// shows below, near the bottom shows above, near the left shows right, near
/// the right shows left. If that side has no room, try the remaining sides in
/// order of edge proximity, then clamp inside the window.
public enum TooltipPlacement {
    public struct Result: Equatable, Sendable {
        public let center: CGPoint
        public let side: Side
    }

    public enum Side: String, Sendable { case below, above, right, left, clamped }

    public static func place(anchor: CGRect, bubble: CGSize, bounds: CGSize, gap: CGFloat = 6, margin: CGFloat = 6) -> Result {
        let minX = margin
        let maxX = max(margin, bounds.width - margin - bubble.width)
        let minY = margin
        let maxY = max(margin, bounds.height - margin - bubble.height)
        func clampedX(_ x: CGFloat) -> CGFloat { min(max(x, minX), maxX) }
        func clampedY(_ y: CGFloat) -> CGFloat { min(max(y, minY), maxY) }

        // Distances from the anchor to each window edge.
        let dTop = anchor.minY
        let dBottom = bounds.height - anchor.maxY
        let dLeft = anchor.minX
        let dRight = bounds.width - anchor.maxX

        // Candidate sides ordered by the edge the anchor hugs: nearest edge first.
        let edges: [(dist: CGFloat, side: Side)] = [
            (dTop, .below),
            (dBottom, .above),
            (dLeft, .right),
            (dRight, .left),
        ].sorted { $0.dist < $1.dist }

        func fits(_ side: Side) -> Bool {
            switch side {
            case .below: return anchor.maxY + gap + bubble.height <= bounds.height - margin
            case .above: return anchor.minY - gap - bubble.height >= margin
            case .right: return anchor.maxX + gap + bubble.width <= bounds.width - margin
            case .left: return anchor.minX - gap - bubble.width >= margin
            case .clamped: return false
            }
        }

        func result(_ side: Side) -> Result {
            switch side {
            case .below:
                let x = clampedX(anchor.midX - bubble.width / 2)
                return Result(center: CGPoint(x: x + bubble.width / 2, y: anchor.maxY + gap + bubble.height / 2), side: .below)
            case .above:
                let x = clampedX(anchor.midX - bubble.width / 2)
                return Result(center: CGPoint(x: x + bubble.width / 2, y: anchor.minY - gap - bubble.height / 2), side: .above)
            case .right:
                let y = clampedY(anchor.midY - bubble.height / 2)
                return Result(center: CGPoint(x: anchor.maxX + gap + bubble.width / 2, y: y + bubble.height / 2), side: .right)
            case .left:
                let y = clampedY(anchor.midY - bubble.height / 2)
                return Result(center: CGPoint(x: anchor.minX - gap - bubble.width / 2, y: y + bubble.height / 2), side: .left)
            case .clamped:
                let x = clampedX(anchor.midX - bubble.width / 2)
                let y = clampedY(anchor.midY - bubble.height / 2)
                return Result(center: CGPoint(x: x + bubble.width / 2, y: y + bubble.height / 2), side: .clamped)
            }
        }

        for edge in edges where fits(edge.side) {
            return result(edge.side)
        }
        return result(.clamped)
    }
}
