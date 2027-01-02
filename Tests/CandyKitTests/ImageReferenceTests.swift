import XCTest
@testable import CandyKit

final class ImageReferenceTests: XCTestCase {
    func testLocalImagePathNormalization() {
        XCTAssertEqual(MarkdownImageRef.localImagePath("/tmp/a.png"), "/tmp/a.png")
        XCTAssertEqual(MarkdownImageRef.localImagePath("file:///tmp/a%20b.jpg"), "/tmp/a b.jpg")
        XCTAssertEqual(MarkdownImageRef.localImagePath("<file:///tmp/a.png>"), "/tmp/a.png")
        XCTAssertNil(MarkdownImageRef.localImagePath("https://example.com/a.png"))
        XCTAssertNil(MarkdownImageRef.localImagePath("/tmp/a.txt"))
        XCTAssertNil(MarkdownImageRef.localImagePath("relative/a.png"))
        XCTAssertNil(MarkdownImageRef.localImagePath("/tmp/a.png\n/tmp/b.png"))
    }

    func testSplitKiwiImageNote() {
        let pieces = MarkdownImageRef.split("结果如下：\n\n[Image: /tmp/a.png]\n\n完毕")
        XCTAssertEqual(pieces, [.text("结果如下：\n\n"), .image("/tmp/a.png"), .text("\n\n完毕")])
    }

    func testSplitMarkdownImage() {
        XCTAssertEqual(MarkdownImageRef.split("![截图](/tmp/a.png)"),
                       [.image("/tmp/a.png")])
        XCTAssertEqual(MarkdownImageRef.split("前 ![截图](/tmp/a.png) 后"),
                       [.text("前 "), .image("/tmp/a.png"), .text(" 后")])
    }

    func testSplitStandalonePathLines() {
        XCTAssertEqual(MarkdownImageRef.split("/tmp/a.png"),
                       [.image("/tmp/a.png")])
        XCTAssertEqual(MarkdownImageRef.split("/tmp/a.png\n/tmp/b.jpg"),
                       [.image("/tmp/a.png"), .image("/tmp/b.jpg")])
        XCTAssertEqual(MarkdownImageRef.split("看 /tmp/a.png 这个文件"),
                       [.text("看 /tmp/a.png 这个文件")])
    }

    func testRemoteAndNonImageStayText() {
        XCTAssertEqual(MarkdownImageRef.split("![x](https://example.com/a.png)"),
                       [.text("![x](https://example.com/a.png)")])
        XCTAssertEqual(MarkdownImageRef.split("普通段落 MarkdownView.swift"),
                       [.text("普通段落 MarkdownView.swift")])
        XCTAssertEqual(MarkdownImageRef.split(""), [])
    }
}
