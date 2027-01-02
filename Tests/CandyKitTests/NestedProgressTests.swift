import XCTest
@testable import CandyKit

final class NestedProgressTests: XCTestCase {
    /// kiwi's tool bridge reports each tools.* call inside codemode live as
    /// tool.nested.start / tool.nested.end; the composer status must follow the
    /// innermost running tool instead of staying on "正在运行 codemode".
    @MainActor
    func testActivityFollowsNestedToolsInsideCodemode() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-nested-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let stub = dir.appendingPathComponent("stub-kiwi")
        let script = """
        #!/usr/bin/env python3
        import sys, time, json
        print(json.dumps({"type":"ready","version":"0.0.8"}), flush=True)
        for line in sys.stdin:
            req = json.loads(line)
            mid = req.get("id", 0)
            if req.get("method") == "session.send":
                def ev(d): print(json.dumps(d), flush=True)
                ev({"type":"turn.start","turn":1,"depth":0})
                ev({"type":"tool.start","turn":1,"depth":0,"id":"c1","name":"codemode","args":"{}"})
                time.sleep(0.3)
                ev({"type":"tool.nested.start","depth":0,"tool":"bash","args":"{}"})
                time.sleep(0.4)
                ev({"type":"tool.nested.end","depth":0,"tool":"bash","ms":400,"ok":True})
                time.sleep(0.3)
                ev({"type":"tool.nested.start","depth":0,"tool":"read","args":"{}"})
                time.sleep(0.4)
                ev({"type":"tool.nested.end","depth":0,"tool":"read","ms":400,"ok":True})
                time.sleep(0.3)
                ev({"type":"tool.end","turn":1,"depth":0,"id":"c1","name":"codemode","ok":True,"duration_ms":1400,"output":"","error":"","nested":[]})
                ev({"type":"turn.start","turn":2,"depth":0})
                ev({"type":"text.delta","text":"done"})
                ev({"type":"run.end","turns":2,"elapsed_ms":1500,"prompt_tokens":1,"completion_tokens":1,"tool_calls":1,"error":""})
                ev({"type":"response","id":mid,"ok":True,"result":{}})
            else:
                ev({"type":"response","id":mid,"ok":True,"result":[]})
        """
        try script.write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        let client = KiwiClient(binary: stub.path, env: ProcessInfo.processInfo.environment)
        let store = AppStore(client: client, env: ["CANDY_HOME": dir.path])
        store.state.current = "s1"
        store.state.model = "m"
        store.state.input = "hi"
        store.send()
        var seen: [String] = []
        for _ in 0..<160 {
            let a = store.state.activity
            if seen.last != a { seen.append(a) }
            if !store.state.running && seen.count > 1 { break }
            try await Task.sleep(nanoseconds: 40_000_000)
        }
        XCTAssertTrue(seen.contains("正在运行 codemode"), "seen=\(seen)")
        XCTAssertTrue(seen.contains("正在运行 bash"), "seen=\(seen)")
        XCTAssertTrue(seen.contains("正在运行 read"), "seen=\(seen)")
        let last = seen.last ?? ""
        XCTAssertNotEqual(last, "正在运行 read", "seen=\(seen)")
    }
}
