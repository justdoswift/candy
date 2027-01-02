import XCTest
@testable import CandyKit

final class AttachmentTests: XCTestCase {
    func testAttachmentKindClassification() {
        XCTAssertEqual(Attachment.make(path: "/tmp/a.PNG").kind, .image)
        XCTAssertEqual(Attachment.make(path: "/tmp/a.jpeg").kind, .image)
        XCTAssertEqual(Attachment.make(path: "/tmp/notes.md").kind, .file)
        XCTAssertEqual(Attachment.make(path: "/tmp/a.png").name, "a.png")
    }

    func testExistingPastedImagePath() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-paste-path-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let img = dir.appendingPathComponent("企业微信截图 1.PNG")
        try Data([1, 2, 3]).write(to: img)
        let txt = dir.appendingPathComponent("notes.md")
        try "hi".write(to: txt, atomically: true, encoding: .utf8)

        XCTAssertEqual(Attachment.existingPastedImagePath("  \(img.path)\n"), img.path)
        XCTAssertEqual(Attachment.existingPastedImagePath(img.absoluteString), img.path)
        XCTAssertNil(Attachment.existingPastedImagePath(txt.path))
        XCTAssertNil(Attachment.existingPastedImagePath(dir.appendingPathComponent("missing.png").path))
        XCTAssertNil(Attachment.existingPastedImagePath("看这张图 \(img.path)"))
        XCTAssertNil(Attachment.existingPastedImagePath("\(img.path)\n\(img.path)"))
        XCTAssertNil(Attachment.existingPastedImagePath("/tmp/shot.png"))
        XCTAssertNil(Attachment.existingPastedImagePath(""))
    }

    func testBuilderAppendsFilesAndCollectsImages() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-attach-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let notes = dir.appendingPathComponent("notes.md")
        try "hello file".write(to: notes, atomically: true, encoding: .utf8)
        let img = Attachment.make(path: dir.appendingPathComponent("shot.png").path)
        let file = Attachment.make(path: notes.path)
        let payload = AttachmentBuilder.build(prompt: "看一下", attachments: [img, file])
        XCTAssertEqual(payload.display, "看一下 [图片 1: shot.png] [文件 1: notes.md]")
        XCTAssertEqual(payload.images, [img.path])
        XCTAssertTrue(payload.prompt.hasPrefix("看一下"))
        XCTAssertTrue(payload.prompt.contains("[文件：\(notes.path)]"))
        XCTAssertTrue(payload.prompt.contains("hello file"))
    }

    func testBuilderFallbackPromptForImageOnly() {
        let img = Attachment.make(path: "/tmp/shot.png")
        let payload = AttachmentBuilder.build(prompt: "   ", attachments: [img])
        XCTAssertEqual(payload.prompt, "请查看附件。")
        XCTAssertEqual(payload.display, "[图片 1: shot.png]")
    }

    func testClipMiddleKeepsHeadAndTail() {
        let s = String(repeating: "a", count: 50) + String(repeating: "b", count: 50)
        let clipped = AttachmentBuilder.clipMiddle(s, max: 20)
        XCTAssertTrue(clipped.hasPrefix(String(repeating: "a", count: 10)))
        XCTAssertTrue(clipped.hasSuffix(String(repeating: "b", count: 10)))
        XCTAssertEqual(AttachmentBuilder.clipMiddle("short", max: 20), "short")
    }

    func testRequestSendIncludesImagesOnlyWhenPresent() {
        let plain = Wire.requestSend(id: 1, session: "s", prompt: "hi", maxTurns: 12, model: "m")
        XCTAssertFalse(plain.contains("\"images\""))
        let withImg = Wire.requestSend(id: 1, session: "s", prompt: "hi", maxTurns: 12, model: "m", images: ["/tmp/a.png", "/tmp/b.png"])
        let obj = Wire.parse(withImg)
        XCTAssertEqual(obj?["images"] as? String, "/tmp/a.png\n/tmp/b.png")
    }

    func testUserMessageDisplaySplitsImages() {
        // kiwi's stored note: marker followed by a model-facing description.
        let stored = "看一下这张\n\n[Image: /tmp/a.png]\n\n描述文字 A\n\n[Image: /tmp/b.png]\n\n描述文字 B"
        let p1 = UserMessageDisplay.split(stored)
        XCTAssertEqual(p1.body, "看一下这张")
        XCTAssertEqual(p1.images, ["/tmp/a.png", "/tmp/b.png"])

        // Candy's local send display tokens; paths come from the attachments.
        let local = "看一下 [图片 1: shot.png] [文件 1: notes.md]"
        let p2 = UserMessageDisplay.split(local, images: ["/tmp/shot.png"])
        XCTAssertEqual(p2.body, "看一下 [文件 1: notes.md]")
        XCTAssertEqual(p2.images, ["/tmp/shot.png"])

        // Image-only message: empty body, image kept.
        let p3 = UserMessageDisplay.split("[图片 1: shot.png]", images: ["/tmp/shot.png"])
        XCTAssertEqual(p3.body, "")
        XCTAssertEqual(p3.images, ["/tmp/shot.png"])

        // Plain text stays unchanged.
        let p4 = UserMessageDisplay.split("普通消息")
        XCTAssertEqual(p4.body, "普通消息")
        XCTAssertTrue(p4.images.isEmpty)

        // History lines built from kiwi's stored content carry the images.
        let lines = Wire.messages(fromArray: [["role": "user", "content": stored]])
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0].text, "看一下这张")
        XCTAssertEqual(lines[0].images, ["/tmp/a.png", "/tmp/b.png"])
    }

    func testChecklistToolEndUpdatesTodos() {
        var s = AppState()
        let nested = "[{\"tool\":\"checklist\",\"ms\":1,\"ok\":true,\"out_len\":20,\"args\":\"{\\\"todos\\\":[{\\\"text\\\":\\\"读取代码\\\",\\\"status\\\":\\\"completed\\\"},{\\\"text\\\":\\\"写测试\\\",\\\"status\\\":\\\"in_progress\\\"}]}\"}]"
        let line = "{\"type\":\"tool.end\",\"turn\":1,\"id\":\"c1\",\"name\":\"codemode\",\"ok\":true,\"duration_ms\":5,\"output\":\"\",\"error\":\"\",\"nested\":\(nested)}"
        guard let obj = Wire.parse(line) else { XCTFail("bad json"); return }
        EventReducer.applyEvent(&s, obj)
        XCTAssertEqual(s.todos.count, 2)
        XCTAssertEqual(s.todos[0], TodoItem(text: "读取代码", status: "completed"))
        XCTAssertEqual(s.todos[1], TodoItem(text: "写测试", status: "in_progress"))
    }
}
