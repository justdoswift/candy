import XCTest
@testable import CandyKit

final class InlineCodeHighlightTests: XCTestCase {
    private func tokens(_ s: String) -> [(String, InlineCodeKind)] {
        let ns = s as NSString
        return InlineCodeClassifier.autoSpans(in: s).map {
            (ns.substring(with: NSRange(location: $0.location, length: $0.length)), $0.kind)
        }
    }

    func testClassifierCategories() {
        XCTAssertEqual(InlineCodeClassifier.kind(of: "随便写点"), .plain)
        XCTAssertEqual(InlineCodeClassifier.kind(of: "MarkdownView.swift"), .path)
        XCTAssertEqual(InlineCodeClassifier.kind(of: "/Users/gepeng/x"), .path)
        XCTAssertEqual(InlineCodeClassifier.kind(of: "blood build kiwi.main -o build/kiwi"), .command)
        XCTAssertEqual(InlineCodeClassifier.kind(of: "0.0.264-local.1"), .version)
        XCTAssertEqual(InlineCodeClassifier.kind(of: "9df5d23"), .version)
        XCTAssertEqual(InlineCodeClassifier.kind(of: "https://example.com/x"), .link)
        XCTAssertEqual(InlineCodeClassifier.kind(of: "⌘K"), .command)
    }

    func testAutoSpansConservativeTokens() {
        XCTAssertEqual(tokens("看下 MarkdownView.swift 的改动").map(\.0), ["MarkdownView.swift"])
        XCTAssertEqual(tokens("路径 ~/Documents/coolweb/Candy 和 src/foo/bar").map(\.0),
                       ["~/Documents/coolweb/Candy", "src/foo/bar"])
        XCTAssertEqual(tokens("脚本 scripts/deploy-prod.sh 和 example.blood").map(\.0),
                       ["scripts/deploy-prod.sh", "example.blood"])
        XCTAssertEqual(tokens("版本 0.0.264-local.1 与提交 9df5d23").map(\.0),
                       ["0.0.264-local.1", "9df5d23"])
        XCTAssertEqual(tokens("链接 https://example.com/a.go 打开").map(\.0),
                       ["https://example.com/a.go"])
        XCTAssertEqual(tokens("快捷键 ⌘K 和 Cmd+Shift+P").map(\.0), ["⌘K", "Cmd+Shift+P"])
        XCTAssertEqual(tokens("跑 blood build kiwi.main -o build/kiwi").map(\.0),
                       ["blood build kiwi.main -o build/kiwi"])
        XCTAssertEqual(tokens("然后 go test ./... 验证").map(\.0), ["go test ./..."])
        XCTAssertEqual(tokens("先 git commit -m x 再继续").map(\.0), ["git commit -m x"])
        XCTAssertEqual(tokens("看 kiwi serve --stdio 日志").map(\.0), ["kiwi serve --stdio"])
    }

    func testAutoSpansLeavesPlainWordsAndNumbersAlone() {
        XCTAssertTrue(tokens("这段 plain English words 和 2026 年不用上色").isEmpty)
        XCTAssertTrue(tokens("go to the store 和 make sure 都是英文").isEmpty)
        XCTAssertTrue(tokens("日期 12/25 与 and/or 不识别").isEmpty)
        XCTAssertTrue(tokens("纯中文内容没有任何高亮").isEmpty)
        XCTAssertTrue(tokens("").isEmpty)
    }

    func testAutoSpansKinds() {
        let spans = InlineCodeClassifier.autoSpans(in: "改 MarkdownView.swift 跑 go test ./... 版本 1.2.3")
        XCTAssertEqual(spans.map(\.kind), [.path, .command, .version])
    }

    func testAutoSpansDoNotOverlap() {
        let s = "看 /Users/gepeng/Documents/coolweb/Candy/Sources/Candy/MarkdownView.swift 文件"
        let spans = InlineCodeClassifier.autoSpans(in: s)
        XCTAssertEqual(spans.count, 1)
        XCTAssertEqual((s as NSString).substring(with: NSRange(location: spans[0].location, length: spans[0].length)),
                       "/Users/gepeng/Documents/coolweb/Candy/Sources/Candy/MarkdownView.swift")
    }
}
