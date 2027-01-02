import XCTest
@testable import CandyKit

final class SteerTests: XCTestCase {
    private func makeStub(_ dir: URL, body: String) throws -> String {
        let stub = dir.appendingPathComponent("stub-kiwi")
        try ("#!/usr/bin/env python3\n" + body).write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        return stub.path
    }

    func testRequestSteerEncoding() {
        let req = Wire.requestSteer(id: 9, session: "s-1", prompt: "插队", images: ["/tmp/a.png"])
        let obj = Wire.parse(req)!
        XCTAssertEqual(Wire.int(obj["id"]), 9)
        XCTAssertEqual(Wire.string(obj["method"]), "session.steer")
        XCTAssertEqual(Wire.string(obj["session"]), "s-1")
        XCTAssertEqual(Wire.string(obj["prompt"]), "插队")
        XCTAssertEqual(Wire.string(obj["images"]), "/tmp/a.png")
    }

    func testSteerAckDoesNotFinishRunningSend() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-steer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let seen = dir.appendingPathComponent("seen.txt").path
        let py = [
            "import sys, json, time, threading, os",
            "print(json.dumps({\"type\":\"ready\",\"version\":\"0.0.12\"}), flush=True)",
            "lock = threading.Lock()",
            "def emit(o):",
            "    with lock:",
            "        print(json.dumps(o, ensure_ascii=False), flush=True)",
            "def reader():",
            "    for line in sys.stdin:",
            "        req = json.loads(line)",
            "        mid = req.get(\"id\", 0)",
            "        if req.get(\"method\") == \"session.steer\":",
            "            open(\"SEEN\", \"a\").write(req.get(\"prompt\", \"\") + \"\\n\")",
            "            emit({\"type\":\"response\",\"id\":mid,\"ok\":True,\"result\":{\"queued\":True}})",
            "        elif req.get(\"method\") == \"session.send\":",
            "            def run(mid=mid, sid=req.get(\"session\",\"\")):",
            "                emit({\"type\":\"turn.start\",\"turn\":1,\"depth\":0})",
            "                emit({\"type\":\"text.delta\",\"text\":\"处理中\"})",
            "                time.sleep(0.8)",
            "                emit({\"type\":\"response\",\"id\":mid,\"ok\":True,\"result\":{\"session\":sid,\"text\":\"完成\"}})",
            "                os._exit(0)",
            "            threading.Thread(target=run, daemon=True).start()",
            "threading.Thread(target=reader, daemon=True).start()",
            "while True: time.sleep(1)",
        ].joined(separator: "\n").replacingOccurrences(of: "SEEN", with: seen)
        let stub = try makeStub(dir, body: py)
        let client = KiwiClient(binary: stub, env: ProcessInfo.processInfo.environment)
        let store = await MainActor.run { AppStore(client: client, env: ["CANDY_HOME": dir.path]) }
        await MainActor.run {
            store.state.current = "s1"
            store.state.model = "m"
            store.state.input = "开始"
            store.send()
        }
        for _ in 0..<100 {
            let running = await MainActor.run { store.state.running && store.state.lines.contains { $0.text.contains("处理中") } }
            if running { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        await MainActor.run {
            XCTAssertTrue(store.state.running)
            store.state.input = "插队消息"
            store.steer()
            XCTAssertTrue(store.state.running, "steer ack must not finish the running send")
            XCTAssertEqual(store.state.input, "")
            XCTAssertTrue(store.state.lines.contains { $0.kind == .user && $0.text == "插队消息" })
        }
        for _ in 0..<100 {
            let done = await MainActor.run { !store.state.running }
            if done { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let stillRunning = await MainActor.run { store.state.running }
        XCTAssertFalse(stillRunning)
        let seenText = (try? String(contentsOfFile: seen, encoding: .utf8)) ?? ""
        XCTAssertTrue(seenText.contains("插队消息"), "seen=\(seenText)")
        let assistant = await MainActor.run { store.state.lines.filter { $0.kind == .assistant }.map(\.text).joined() }
        XCTAssertTrue(assistant.contains("处理中"), assistant)
        client.cancel()
    }

    func testSendAndSteerJumpToBottom() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-scroll-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let stub = dir.appendingPathComponent("stub-kiwi-scroll")
        let py = [
            "import sys, json, time, threading",
            "print(json.dumps({'type':'ready','version':'0.0.29'}), flush=True)",
            "lock = threading.Lock()",
            "def emit(o):",
            "    with lock: print(json.dumps(o, ensure_ascii=False), flush=True)",
            "def reader():",
            "    for line in sys.stdin:",
            "        req = json.loads(line)",
            "        mid = req.get('id', 0)",
            "        if req.get('method') == 'session.steer':",
            "            emit({'type':'response','id':mid,'ok':True,'result':{'queued':True}})",
            "        elif req.get('method') == 'session.send':",
            "            def run(mid=mid, sid=req.get('session','')):",
            "                emit({'type':'turn.start','turn':1,'depth':0})",
            "                emit({'type':'text.delta','text':'处理中'})",
            "                time.sleep(0.8)",
            "                emit({'type':'response','id':mid,'ok':True,'result':{'session':sid,'text':'完成'}})",
            "            threading.Thread(target=run, daemon=True).start()",
            "threading.Thread(target=reader, daemon=True).start()",
            "while True: time.sleep(1)",
        ].joined(separator: "\n")
        try ("#!/usr/bin/env python3\n" + py).write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        let client = KiwiClient(binary: stub.path, env: ProcessInfo.processInfo.environment)
        let store = await MainActor.run { AppStore(client: client, env: ["CANDY_HOME": dir.path]) }
        await MainActor.run {
            store.state.current = "s1"
            store.state.model = "m"
            store.state.autoScroll = false
            let tick = store.state.scrollTick
            store.state.input = "开始"
            store.send()
            XCTAssertTrue(store.state.autoScroll, "sending must jump back to the bottom")
            XCTAssertGreaterThan(store.state.scrollTick, tick)
        }
        for _ in 0..<100 {
            let running = await MainActor.run { store.state.running && store.state.lines.contains { $0.text.contains("处理中") } }
            if running { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        await MainActor.run {
            XCTAssertTrue(store.state.running)
            store.state.autoScroll = false
            let tick = store.state.scrollTick
            store.state.input = "插队"
            store.steer()
            XCTAssertTrue(store.state.autoScroll, "steering must jump back to the bottom")
            XCTAssertGreaterThan(store.state.scrollTick, tick)
        }
        for _ in 0..<100 {
            let done = await MainActor.run { !store.state.running }
            if done { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        client.cancel()
    }
}
