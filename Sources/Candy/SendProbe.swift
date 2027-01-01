import SwiftUI
import AppKit
import CandyKit

@MainActor
enum SendProbe {
    static func run() {
        setbuf(stdout, nil)
        SnapshotContext.isRendering = false
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-send-" + UUID().uuidString)
        let sdir = dir.appendingPathComponent("sessions")
        try? FileManager.default.createDirectory(at: sdir, withIntermediateDirectories: true)
        let stub = dir.appendingPathComponent("stub-kiwi")
        let py = [
            "import sys, json",
            "print(json.dumps({'type':'ready','version':'0.0.28'}), flush=True)",
            "def handle(req):",
            "    mid = req.get('id', 0); m = req.get('method', '')",
            "    if m == 'session.new':",
            "        print(json.dumps({'type':'response','id':mid,'ok':True,'result':'s-new'}), flush=True)",
            "    elif m == 'session.send':",
            "        print(json.dumps({'type':'response','id':mid,'ok':True,'result':''}), flush=True)",
            "    elif m == 'session.list':",
            "        print(json.dumps({'type':'response','id':mid,'ok':True,'result':[]}), flush=True)",
            "    else:",
            "        print(json.dumps({'type':'response','id':mid,'ok':True,'result':''}), flush=True)",
            "for line in sys.stdin:",
            "    line = line.strip()",
            "    if not line: continue",
            "    handle(json.loads(line))",
        ].joined(separator: "\n")
        try? ("#!/usr/bin/env python3\n" + py).write(to: stub, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        let env = ["CANDY_HOME": dir.path, "KIWI_SESSION_DIR": sdir.path, "HOME": dir.path]
        let client = KiwiClient(binary: stub.path, env: env)
        client.cwd = dir.path
        let store = AppStore(client: client, env: ["CANDY_HOME": dir.path])
        var state = AppState()
        state.bootstrapped = true
        state.current = ""
        state.cwd = dir.path
        state.repo = "P"
        state.model = "m"
        store.state = state
        let themes = ThemeController(env: ["CANDY_HOME": dir.path], overrideID: ThemeController.candyThemeID)
        let root = RootView(store: store, themes: themes)
        NSApplication.shared.setActivationPolicy(.prohibited)
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(x: 0, y: 0, width: 1080, height: 720)
        let win = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 1080, height: 720),
                           styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        func hasObs(_ v: NSView) -> Bool {
            if String(describing: type(of: v)).contains("ObserverView") { return true }
            for c in v.subviews { if hasObs(c) { return true } }
            return false
        }
        func findScroll(_ v: NSView) -> NSScrollView? {
            if let sv = v as? NSScrollView, let d = sv.documentView, hasObs(d) { return sv }
            for c in v.subviews { if let r = findScroll(c) { return r } }
            return nil
        }
        // New session then send, exactly like the UI.
        store.newSession()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        print("SENDPROBE after new: current=" + store.state.current + " lines=" + String(store.state.lines.count) + " pending=" + String(describing: store.state.pending))
        store.state.input = "hello world"
        store.send()
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))
        print("SENDPROBE after send: current=" + store.state.current + " lines=" + String(store.state.lines.count) + " running=" + String(store.state.running) + " pending=" + String(describing: store.state.pending) + " reveal=" + String(store.state.revealCount))
        if let sv = findScroll(host) {
            let d = sv.documentView!
            print(String(format: "SENDPROBE scroll: origin=%.1f doc=%.1f docFrame=%@ bounds=%@ clipH=%.1f", sv.contentView.bounds.origin.y, d.frame.height, NSStringFromRect(d.frame), NSStringFromRect(sv.contentView.bounds), sv.contentView.bounds.height))
            func dump(_ v: NSView, _ depth: Int) {
                if depth > 6 { return }
                print(String(repeating: "  ", count: depth) + String(describing: type(of: v)) + " " + NSStringFromRect(v.frame))
                for c in v.subviews { dump(c, depth + 1) }
            }
            dump(d, 0)
        } else { print("SENDPROBE no scroll") }
        try? FileManager.default.removeItem(at: dir)
    }
}
