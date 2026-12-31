import XCTest
@testable import CandyKit

final class RexThemeTests: XCTestCase {
    func testDecodeAndHexParsing() throws {
        let json = """
        [{"id":"abyssal-trench","name":"Abyssal Trench","dark":true,
          "terminal":{"background":"#0a141d","foreground":"#b8cdd9","cursor":"#4fe3c1","cursorText":"#06101a","selection":"#143349","selectionText":"#dcebf3","palette":["#0e1c29"]},
          "chrome":{"background":"#06101a","sidebar":"#0d1720","raised":"#16202a","border":"#25323d","borderStrong":"#384652","hover":"#0f1923","selected":"#15202a","control":"#384652","text":"#b8cdd9","textSecondary":"#768894","accent":"#4fe3c1","success":"#52c79a","warning":"#d4b25e","danger":"#e26a6a"}}]
        """
        let themes = RexThemeCatalog.decode(Data(json.utf8))
        XCTAssertEqual(themes.count, 1)
        XCTAssertEqual(themes[0].name, "Abyssal Trench")
        XCTAssertTrue(themes[0].dark)
        XCTAssertEqual(themes[0].chrome.accent, "#4fe3c1")
        XCTAssertEqual(themes[0].chrome.success, "#52c79a")
        XCTAssertEqual(RexThemeCatalog.parseHex("#4fe3c1"), 0x4FE3C1)
        XCTAssertEqual(RexThemeCatalog.parseHex("4fe3c1"), 0x4FE3C1)
        XCTAssertNil(RexThemeCatalog.parseHex("nope"))
        XCTAssertEqual(RexThemeCatalog.decode(Data("not json".utf8)).count, 0)
    }
}
