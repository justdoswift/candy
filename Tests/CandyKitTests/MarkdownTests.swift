import XCTest
@testable import CandyKit

final class MarkdownTests: XCTestCase {
    func testHeadingsParagraphsAndRules() {
        let blocks = MarkdownParser.parse("""
        # Title
        ## Sub

        Hello **world**,
        second line.

        ---
        """)
        XCTAssertEqual(blocks.count, 4)
        XCTAssertEqual(blocks[0], .heading(level: 1, text: "Title"))
        XCTAssertEqual(blocks[1], .heading(level: 2, text: "Sub"))
        XCTAssertEqual(blocks[2], .paragraph("Hello **world**,\nsecond line."))
        XCTAssertEqual(blocks[3], .rule)
    }

    func testListsQuotesAndCodeFences() {
        let blocks = MarkdownParser.parse("""
        - one
          - nested
        1. first
        2. second

        > quoted
        > line

        ```swift
        let x = 1
        ```
        """)
        XCTAssertEqual(blocks.count, 6)
        XCTAssertEqual(blocks[0], .bullet(indent: 0, text: "one"))
        XCTAssertEqual(blocks[1], .bullet(indent: 2, text: "nested"))
        XCTAssertEqual(blocks[2], .numbered(indent: 0, number: "1", text: "first"))
        XCTAssertEqual(blocks[3], .numbered(indent: 0, number: "2", text: "second"))
        XCTAssertEqual(blocks[4], .quote("quoted\nline"))
        XCTAssertEqual(blocks[5], .code(language: "swift", text: "let x = 1"))
        XCTAssertEqual(blocks.count, 6)
    }

    func testUnclosedFenceStillRendersAsCode() {
        let blocks = MarkdownParser.parse("before\n```\nlet a = 2")
        XCTAssertEqual(blocks.count, 2)
        XCTAssertEqual(blocks[0], .paragraph("before"))
        XCTAssertEqual(blocks[1], .code(language: "", text: "let a = 2"))
    }

    func testPlainTextFallsBackToParagraph() {
        let blocks = MarkdownParser.parse("just text")
        XCTAssertEqual(blocks, [.paragraph("just text")])
    }
}
