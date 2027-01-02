import XCTest
@testable import CandyKit

/// Inputs that come from disk / subprocess stdout / pasted text must never
/// trap: malformed JSON, wrong types, huge strings, unicode boundaries and
/// truncated payloads.
final class RobustnessTests: XCTestCase {
    func testWireParseRejectsGarbageWithoutCrashing() {
        for s in ["", " ", "null", "[]", "123", "\"str\"", "{", "{\"a\":}", String(repeating: "{", count: 500)] {
            XCTAssertNil(Wire.parse(s), "should be nil: \(s.prefix(20))")
        }
        XCTAssertNotNil(Wire.parse("{}"))
        XCTAssertNotNil(Wire.parse(#"{"a":1}"#))
    }

    func testWireTypeCoercionsAreTotal() {
        XCTAssertEqual(Wire.string(nil), "")
        XCTAssertEqual(Wire.string(NSNull()), "")
        XCTAssertEqual(Wire.string(42), "42")
        XCTAssertEqual(Wire.string(["a"]), "")
        XCTAssertEqual(Wire.int(nil), 0)
        XCTAssertEqual(Wire.int("12"), 12)
        XCTAssertEqual(Wire.int("x"), 0)
        XCTAssertEqual(Wire.int(NSNull()), 0)
        XCTAssertEqual(Wire.bool(nil, fallback: true), true)
        XCTAssertEqual(Wire.bool("true", fallback: false), false)
        XCTAssertEqual(Wire.bool(NSNumber(value: 0), fallback: true), false)
        // encode never traps on non-JSON objects.
        XCTAssertEqual(Wire.encode(["bad": Date()]), "{}")
        XCTAssertEqual(Wire.encode([:]), "{}")
    }

    func testSessionModelSkillParsingIgnoresMalformedRows() {
        let obj: [String: Any] = ["result": [
            ["id": "a", "name": "A", "messages": 3],
            ["id": "", "name": "empty id"],
            ["name": "no id"],
            ["id": 7, "title": "numeric id"],
        ]]
        let rows = Wire.sessions(fromResponse: obj)
        XCTAssertEqual(rows.map(\.id), ["a", "7"])
        XCTAssertEqual(rows[0].title, "A")
        XCTAssertEqual(rows[1].title, "numeric id")
        XCTAssertEqual(Wire.sessions(fromResponse: ["result": "nope"]), [])
        XCTAssertEqual(Wire.sessions(fromResponse: [:]), [])
        let models = Wire.models(fromResponse: ["result": ["models": [["id": "m", "context": "1000"], ["id": ""]]]])
        XCTAssertEqual(models.map(\.id), ["m"])
        XCTAssertEqual(models[0].context, 1000)
        XCTAssertEqual(Wire.models(fromResponse: [:]), [])
        let skills = Wire.skills(fromResponse: ["result": [["name": "s", "description": "d"], ["name": ""]]])
        XCTAssertEqual(skills.map(\.name), ["s"])
        XCTAssertEqual(Wire.skills(fromResponse: [:]), [])
    }

    func testMessagesSkipEmptyContentAndUnknownRoles() {
        let arr: [[String: Any]] = [
            ["role": "user", "content": "hi"],
            ["role": "assistant", "content": ""],
            ["role": "assistant", "content": "yo"],
            ["role": "tool", "content": "ignored"],
            ["role": "hint", "content": "note"],
            ["content": "no role"],
        ]
        let lines = Wire.messages(fromArray: arr)
        XCTAssertEqual(lines.map(\.kind), [.user, .assistant, .gap, .hint])
        XCTAssertEqual(lines[0].text, "hi")
        XCTAssertTrue(lines[3].dividerBefore)
        XCTAssertEqual(Wire.messages(fromResponse: [:]), [])
        XCTAssertEqual(Wire.nestedLines(from: [:]), [])
    }

    func testTextUtilBoundaries() {
        XCTAssertEqual(TextUtil.firstLine("a\nb"), "a")
        XCTAssertEqual(TextUtil.firstLine(""), "")
        XCTAssertEqual(TextUtil.clipUTF8("abc", max: 3), "abc")
        XCTAssertEqual(TextUtil.clipUTF8("abcd", max: 3), "abc…")
        // Multi-byte scalars are never split in half.
        XCTAssertEqual(TextUtil.clipUTF8("你好", max: 4), "你…")
        XCTAssertEqual(TextUtil.clipUTF8("你好", max: 5), "你…")
        XCTAssertEqual(TextUtil.clipUTF8("你好", max: 6), "你好")
        XCTAssertEqual(TextUtil.clipUTF8("😀😀", max: 3), "…")
        XCTAssertEqual(TextUtil.clipUTF8("", max: 0), "")
        XCTAssertEqual(TextUtil.clipUTF8("a", max: 0), "…")
        XCTAssertEqual(TextUtil.fmtThousands(0), "0")
        XCTAssertEqual(TextUtil.fmtThousands(999), "999")
        XCTAssertEqual(TextUtil.fmtThousands(1000), "1,000")
        XCTAssertEqual(TextUtil.fmtThousands(1234567), "1,234,567")
        XCTAssertEqual(TextUtil.fmtThousands(-1234), "-1,234")
        XCTAssertEqual(TextUtil.contextPct(tokens: 100, window: 0), 0)
        XCTAssertEqual(TextUtil.contextPct(tokens: -5, window: 100), 0)
        XCTAssertEqual(TextUtil.fmtSpeed(0), "--")
        XCTAssertEqual(TextUtil.fmtSpeed(-1), "--")
        XCTAssertEqual(TextUtil.fmtSpeed(9), "1词元/秒")
        XCTAssertEqual(TextUtil.fmtSpeed(9995), "1.0K词元/秒")
        XCTAssertEqual(TextUtil.fmtSpeed(999500), "100K词元/秒")
        XCTAssertEqual(TextUtil.trimSlash("/"), "/")
        XCTAssertEqual(TextUtil.trimSlash("///"), "/")
        XCTAssertEqual(TextUtil.trimSlash("/a/b/"), "/a/b")
        XCTAssertEqual(TextUtil.pathBase("/a/b/"), "b")
        XCTAssertEqual(TextUtil.pathBase(""), "")
        XCTAssertEqual(TextUtil.pathBase("abc"), "abc")
        XCTAssertEqual(TextUtil.shortModel("a/b/c"), "c")
        XCTAssertEqual(TextUtil.shortModel("c"), "c")
        XCTAssertEqual(TextUtil.abbreviatePath("/Users/x/proj", home: "/Users/x"), "~/proj")
        XCTAssertEqual(TextUtil.abbreviatePath("/Users/x", home: "/Users/x"), "~")
        XCTAssertEqual(TextUtil.abbreviatePath("/Users/xy", home: "/Users/x"), "/Users/xy")
        XCTAssertEqual(TextUtil.abbreviatePath("", home: "/Users/x"), "")
    }

    func testSplitDurationAndSplitCallEdges() {
        XCTAssertEqual(TextUtil.splitDuration("bash  412ms ✓").0, "bash")
        XCTAssertEqual(TextUtil.splitDuration("bash  412ms ✓").1, "412ms ✓")
        XCTAssertEqual(TextUtil.splitDuration("bash  412ms ✗").1, "412ms ✗")
        XCTAssertEqual(TextUtil.splitDuration("no duration").1, "")
        XCTAssertEqual(TextUtil.splitDuration("x  ✓").1, "")
        XCTAssertEqual(TextUtil.splitDuration("x  12345678901234567 ✓").1, "")
        XCTAssertEqual(TextUtil.splitCall("bash(ls)").0, "bash")
        XCTAssertEqual(TextUtil.splitCall("bash(ls)").1, "(ls)")
        XCTAssertEqual(TextUtil.splitCall("plain").1, "")
        XCTAssertEqual(TextUtil.splitCall("(only)").0, "")
    }

    func testMarkdownParserEdgeCasesDoNotCrash() {
        let cases = [
            "", "\n\n\n", "#", "####### seven", "# ", ">", "> > >", "```", "```swift", "|", "|---|", "| a | b |\n|---|\n| 1 |",
            "- ", "1. ", "---", "***", "___", "---a", String(repeating: "#", count: 10000),
            String(repeating: "|", count: 2000), String(repeating: ">", count: 2000),
            "```\n" + String(repeating: "x", count: 50000),
        ]
        for c in cases {
            _ = MarkdownParser.parse(c)
        }
        XCTAssertTrue(MarkdownParser.parse("\n\n\n").isEmpty)
        XCTAssertEqual(MarkdownParser.parse("# Title").first, .heading(level: 1, text: "Title"))
        XCTAssertEqual(MarkdownParser.parse("> quote").first, .quote("quote"))
        // An unclosed fence still flushes its code block at EOF.
        let unclosed = MarkdownParser.parse("```swift\nlet x = 1")
        XCTAssertEqual(unclosed.count, 1)
        if case .code(let lang, let code) = unclosed.first {
            XCTAssertEqual(lang, "swift")
            XCTAssertEqual(code, "let x = 1")
        } else {
            XCTFail("unclosed fence should produce a code block")
        }
        // Unbalanced table row does not crash and keeps header cells.
        let t = MarkdownParser.parse("| a | b |\n|---|---|\n| 1 |")
        XCTAssertTrue(t.contains { if case .table = $0 { return true }; return false })
    }

    func testResourceSamplerParseHandlesGarbage() {
        let garbage = "not a ps line\n\n1 2\nfoo bar baz qux quux\n  12 1 100 0.5 /usr/bin/kiwi\n-1 1 100 0.5 x\n"
        let snap = ResourceSampler.parse(psOutput: garbage, selfPID: 12)
        XCTAssertEqual(snap.rows.count, 1, "garbage lines must be skipped; only the self row remains")
        XCTAssertEqual(snap.rows.first?.role, "APP")
        XCTAssertEqual(snap.totalMemoryBytes, 100 * 1024)
        XCTAssertEqual(snap.totalCPUPercent, 0.5, accuracy: 0.0001)
        let empty = ResourceSampler.parse(psOutput: "", selfPID: 1)
        XCTAssertEqual(empty.totalMemoryBytes, 0)
    }

    func testSessionFilesDeleteRejectsPathTraversal() {
        let dir = NSTemporaryDirectory() + "candy-files-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let env = ["KIWI_SESSION_DIR": dir]
        for bad in ["../evil", "a/b", "a\\b", "", "..", "id with space", "id.jsonl"] {
            SessionFiles.delete(id: bad, env: env)
        }
        // Nothing was created or removed outside.
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: dir))?.count ?? 0, 0)
        let good = dir + "/ok-1.jsonl"
        FileManager.default.createFile(atPath: good, contents: Data("x".utf8))
        SessionFiles.delete(id: "ok-1", env: env)
        XCTAssertFalse(FileManager.default.fileExists(atPath: good))
    }

    func testSessionMetaStoreToleratesCorruptFiles() {
        let dir = NSTemporaryDirectory() + "candy-meta-bad-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let file = dir + "/sessions.json"
        for junk in ["not json", "[]", "null", "{\"a\":{\"place\":\"bogus\"}}", "{"] {
            try? junk.write(toFile: file, atomically: true, encoding: .utf8)
            XCTAssertTrue(SessionMetaStore.load(file: file).isEmpty, junk)
        }
        XCTAssertTrue(SessionMetaStore.load(file: "").isEmpty)
        SessionMetaStore.save(["a": SessionMeta(project: "/p", place: .idle)], file: dir + "/deep/dir/sessions.json")
        XCTAssertEqual(SessionMetaStore.load(file: dir + "/deep/dir/sessions.json")["a"]?.place, .idle)
    }

    func testProjectStoreToleratesWeirdLines() {
        let dir = NSTemporaryDirectory() + "candy-proj-bad-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let file = dir + "/projects.txt"
        try? "\n\n /tmp/a/ \n   \n/tmp/b\n".write(toFile: file, atomically: true, encoding: .utf8)
        let rows = ProjectStore.load(file: file)
        XCTAssertEqual(rows.map(\.path), ["/tmp/a", "/tmp/b"])
        XCTAssertEqual(rows.map(\.name), ["a", "b"])
        XCTAssertTrue(ProjectStore.load(file: dir + "/missing").isEmpty)
        XCTAssertTrue(ProjectStore.load(file: "").isEmpty)
    }

    func testAttachmentBuilderEdgeCases() {
        let empty = AttachmentBuilder.build(prompt: "  hi  ", attachments: [])
        XCTAssertEqual(empty.prompt, "  hi  ")
        XCTAssertEqual(empty.display, "  hi  ")
        XCTAssertTrue(empty.images.isEmpty)
        let missing = Attachment(kind: .file, path: "/nonexistent/x.txt", name: "x.txt")
        let built = AttachmentBuilder.build(prompt: "", attachments: [missing])
        XCTAssertTrue(built.prompt.contains("x.txt"))
        XCTAssertTrue(built.images.isEmpty)
    }
}
