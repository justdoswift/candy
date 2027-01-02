import Foundation

/// Locates a kiwi binary for end-to-end tests without hardcoding one machine's
/// checkout: KIWI_TEST_BIN, then repo-relative build outputs, then installs/PATH.
enum KiwiTestBinary {
    static func find() -> String? {
        var candidates: [String] = []
        if let env = ProcessInfo.processInfo.environment["KIWI_TEST_BIN"], !env.isEmpty {
            candidates.append(env)
        }
        let here = URL(fileURLWithPath: #filePath)
        // Tests/CandyKitTests/TestSupport.swift -> repo root
        let root = here.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        candidates.append(root.appendingPathComponent("build/kiwi").path)
        candidates.append(root.deletingLastPathComponent().appendingPathComponent("kiwi/build/kiwi").path)
        candidates.append(root.appendingPathComponent(".build/kiwi").path)
        candidates.append(NSHomeDirectory() + "/.local/bin/kiwi")
        candidates.append("/Applications/Candy.app/Contents/Resources/bin/kiwi")
        if let path = ProcessInfo.processInfo.environment["PATH"] {
            for dir in path.split(separator: ":") {
                candidates.append(String(dir) + "/kiwi")
            }
        }
        for c in candidates where FileManager.default.isExecutableFile(atPath: c) { return c }
        return nil
    }
}
