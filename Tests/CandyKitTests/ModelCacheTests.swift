import XCTest
@testable import CandyKit

@MainActor
final class ModelCacheTests: XCTestCase {
    private func makeTempEnv() -> (env: [String: String], root: String) {
        let root = NSTemporaryDirectory() + "candy-modelcache-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        return (["CANDY_HOME": root + "/home", "HOME": root, "KIWI_SESSION_DIR": root + "/sessions"], root)
    }

    func testCachedModelSeedsStateOnInit() {
        let (env, root) = makeTempEnv()
        defer { try? FileManager.default.removeItem(atPath: root) }
        XCTAssertNil(AppStore.cachedModel(env: env))
        AppStore.cacheModel("openkodo/deepseek-v4.1-flash-1214", env: env)
        XCTAssertEqual(AppStore.cachedModel(env: env), "openkodo/deepseek-v4.1-flash-1214")

        let store = AppStore(client: KiwiClient(binary: "/usr/bin/false", env: env), env: env)
        XCTAssertEqual(store.state.model, "openkodo/deepseek-v4.1-flash-1214")
    }

    func testCachePreservesOtherSettingsKeys() {
        let (env, root) = makeTempEnv()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let file = AppStore.settingsPath(env: env)
        try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? "{\"theme\":\"abyssal-trench\"}".write(toFile: file, atomically: true, encoding: .utf8)
        AppStore.cacheModel("m-1", env: env)
        let data = try! Data(contentsOf: URL(fileURLWithPath: file))
        let obj = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertEqual(obj["theme"] as? String, "abyssal-trench")
        XCTAssertEqual(obj["model"] as? String, "m-1")
    }
}
