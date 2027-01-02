import XCTest
@testable import CandyKit

final class UpdateCheckerTests: XCTestCase {
    func testNormalizeStripsPrefixAndSuffix() {
        XCTAssertEqual(UpdateChecker.normalize("v0.0.50"), [0, 0, 50])
        XCTAssertEqual(UpdateChecker.normalize("V1.2.3-beta.1"), [1, 2, 3])
        XCTAssertEqual(UpdateChecker.normalize(" 0.0.50+local.2 "), [0, 0, 50])
        XCTAssertEqual(UpdateChecker.normalize("1.2"), [1, 2, 0])
        XCTAssertEqual(UpdateChecker.normalize("garbage"), [0, 0, 0])
        XCTAssertEqual(UpdateChecker.normalize(""), [0, 0, 0])
        XCTAssertEqual(UpdateChecker.normalize("v10.20.30.40"), [10, 20, 30])
    }

    func testIsNewer() {
        XCTAssertTrue(UpdateChecker.isNewer("0.0.50", than: "0.0.49"))
        XCTAssertFalse(UpdateChecker.isNewer("0.0.49", than: "0.0.49"))
        XCTAssertFalse(UpdateChecker.isNewer("0.0.48", than: "0.0.49"))
        XCTAssertTrue(UpdateChecker.isNewer("v0.1.0", than: "0.0.99"))
        XCTAssertFalse(UpdateChecker.isNewer("0.0.50-local.1", than: "0.0.50"))
    }

    func testParseGitHubReleasePrefersZipOverDmg() throws {
        let json = """
        {"tag_name":"v0.0.50","body":"notes here","assets":[
          {"name":"Candy-0.0.50.dmg","browser_download_url":"https://example.com/Candy-0.0.50.dmg"},
          {"name":"Candy-0.0.50.zip","browser_download_url":"https://example.com/Candy-0.0.50.zip"},
          {"name":"SHA256SUMS","browser_download_url":"https://example.com/SHA256SUMS"}
        ]}
        """
        let info = try UpdateChecker.parse(data: Data(json.utf8))
        XCTAssertEqual(info?.version, "0.0.50")
        XCTAssertEqual(info?.assetName, "Candy-0.0.50.zip")
        XCTAssertEqual(info?.downloadURL.absoluteString, "https://example.com/Candy-0.0.50.zip")
        XCTAssertEqual(info?.notes, "notes here")
    }

    func testParseGitHubReleaseFallsBackToDmg() throws {
        let json = """
        {"tag_name":"0.0.51","assets":[{"name":"Candy-0.0.51.dmg","browser_download_url":"https://example.com/Candy-0.0.51.dmg"}]}
        """
        let info = try UpdateChecker.parse(data: Data(json.utf8))
        XCTAssertEqual(info?.version, "0.0.51")
        XCTAssertEqual(info?.assetName, "Candy-0.0.51.dmg")
        XCTAssertEqual(info?.notes, "")
    }

    func testParseManifestForm() throws {
        let json = """
        {"version":"v0.1.0","url":"https://example.com/manifest.zip","notes":"manifest notes"}
        """
        let info = try UpdateChecker.parse(data: Data(json.utf8))
        XCTAssertEqual(info?.version, "0.1.0")
        XCTAssertEqual(info?.assetName, "manifest.zip")
        XCTAssertEqual(info?.notes, "manifest notes")
    }

    func testParseErrorsAreTypedNotCrashes() {
        XCTAssertThrowsError(try UpdateChecker.parse(data: Data("not json".utf8))) { error in
            guard case UpdateError.badPayload = error else { return XCTFail("got \(error)") }
        }
        // GitHub release with no usable asset.
        XCTAssertThrowsError(try UpdateChecker.parse(data: Data(#"{"tag_name":"v1.0.0","assets":[{"name":"notes.txt"}]}"#.utf8))) { error in
            guard case UpdateError.noAsset = error else { return XCTFail("got \(error)") }
        }
        // Empty object has neither shape.
        XCTAssertThrowsError(try UpdateChecker.parse(data: Data("{}".utf8))) { error in
            guard case UpdateError.badPayload = error else { return XCTFail("got \(error)") }
        }
        // Wrong JSON types.
        XCTAssertThrowsError(try UpdateChecker.parse(data: Data("[]".utf8)))
        XCTAssertThrowsError(try UpdateChecker.parse(data: Data(#"{"tag_name":123}"#.utf8)))
    }

    func testUpdateStatusEqualityAndReady() {
        let info = UpdateInfo(version: "1.0.0", downloadURL: URL(string: "https://example.com/a.zip")!, notes: "", assetName: "a.zip")
        XCTAssertEqual(UpdateStatus.upToDate, .upToDate)
        XCTAssertEqual(UpdateStatus.downloading(info), .downloading(info))
        XCTAssertNotEqual(UpdateStatus.checking, .idle)
        XCTAssertEqual(UpdateStatus.failed("x"), .failed("x"))
    }
}
