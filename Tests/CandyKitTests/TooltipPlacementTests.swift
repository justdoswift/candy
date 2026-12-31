import XCTest
import CoreGraphics
@testable import CandyKit

final class TooltipPlacementTests: XCTestCase {
    let window = CGSize(width: 1080, height: 720)

    func testTopAnchorShowsBelow() {
        let r = TooltipPlacement.place(anchor: CGRect(x: 300, y: 20, width: 80, height: 24), bubble: CGSize(width: 60, height: 22), bounds: window)
        XCTAssertEqual(r.side, .below)
        XCTAssertEqual(r.center.y, 20 + 24 + 6 + 11, accuracy: 0.001)
        XCTAssertEqual(r.center.x, 340, accuracy: 0.001)
    }

    func testBottomAnchorShowsAbove() {
        let r = TooltipPlacement.place(anchor: CGRect(x: 300, y: 690, width: 26, height: 26), bubble: CGSize(width: 60, height: 22), bounds: window)
        XCTAssertEqual(r.side, .above)
        XCTAssertEqual(r.center.y, 690 - 6 - 11, accuracy: 0.001)
    }

    func testLeftEdgeShowsRight() {
        let anchor = CGRect(x: 10, y: 300, width: 26, height: 26)
        let r = TooltipPlacement.place(anchor: anchor, bubble: CGSize(width: 60, height: 22), bounds: window)
        XCTAssertEqual(r.side, .right)
        XCTAssertEqual(r.center.x, 10 + 26 + 6 + 30, accuracy: 0.001)
        XCTAssertEqual(r.center.y, 313, accuracy: 0.001)
    }

    func testRightEdgeShowsLeft() {
        let anchor = CGRect(x: 1040, y: 300, width: 26, height: 26)
        let r = TooltipPlacement.place(anchor: anchor, bubble: CGSize(width: 60, height: 22), bounds: window)
        XCTAssertEqual(r.side, .left)
        XCTAssertEqual(r.center.x, 1040 - 6 - 30, accuracy: 0.001)
    }

    func testBottomLeftCornerFallsBackWhenSideHasNoRoom() {
        // Corner anchor: nearest edge is bottom, above fits there.
        let anchor = CGRect(x: 12, y: 690, width: 26, height: 26)
        let r = TooltipPlacement.place(anchor: anchor, bubble: CGSize(width: 60, height: 22), bounds: window)
        XCTAssertEqual(r.side, .above)
        // With no room above either, it falls to the next-nearest side (right).
        let tight = TooltipPlacement.place(anchor: CGRect(x: 12, y: 690, width: 26, height: 26), bubble: CGSize(width: 60, height: 22), bounds: CGSize(width: 1080, height: 716))
        XCTAssertNotEqual(tight.side, .below)
    }

    func testBubbleNeverLeavesWindow() {
        let cases: [CGRect] = [
            CGRect(x: 0, y: 0, width: 20, height: 20),
            CGRect(x: 1060, y: 0, width: 20, height: 20),
            CGRect(x: 0, y: 700, width: 20, height: 20),
            CGRect(x: 1060, y: 700, width: 20, height: 20),
            CGRect(x: 1070, y: 350, width: 10, height: 20),
            CGRect(x: 500, y: 350, width: 20, height: 20),
        ]
        for anchor in cases {
            let bubble = CGSize(width: 80, height: 22)
            let r = TooltipPlacement.place(anchor: anchor, bubble: bubble, bounds: window)
            let minX = r.center.x - bubble.width / 2
            let maxX = r.center.x + bubble.width / 2
            let minY = r.center.y - bubble.height / 2
            let maxY = r.center.y + bubble.height / 2
            XCTAssertGreaterThanOrEqual(minX, 5.999, "anchor \(anchor)")
            XCTAssertLessThanOrEqual(maxX, window.width - 5.999, "anchor \(anchor)")
            XCTAssertGreaterThanOrEqual(minY, 5.999, "anchor \(anchor)")
            XCTAssertLessThanOrEqual(maxY, window.height - 5.999, "anchor \(anchor)")
        }
    }

    func testTooltipDoesNotCoverAnchor() {
        let anchors = [
            CGRect(x: 264, y: 662, width: 176, height: 24),
            CGRect(x: 12, y: 690, width: 26, height: 26),
            CGRect(x: 1040, y: 690, width: 26, height: 26),
            CGRect(x: 500, y: 20, width: 40, height: 22),
            CGRect(x: 10, y: 300, width: 26, height: 26),
        ]
        let bubble = CGSize(width: 70, height: 22)
        for a in anchors {
            let r = TooltipPlacement.place(anchor: a, bubble: bubble, bounds: window)
            let b = CGRect(x: r.center.x - bubble.width / 2, y: r.center.y - bubble.height / 2, width: bubble.width, height: bubble.height)
            XCTAssertFalse(b.intersects(a), "bubble \(b) overlaps anchor \(a)")
        }
    }
}
