import SwiftUI
import AppKit
import CandyKit

/// Offscreen repro for history paging jump: `Candy --scrollprobe [pairs]`.
@MainActor
enum ScrollProbe {
    static func run() {
        setbuf(stdout, nil)
        let args = CommandLine.arguments
        let pairs = args.firstIndex(of: "--pairs").flatMap { $0 + 1 < args.count ? Int(args[$0 + 1]) : nil } ?? 300
        SnapshotContext.isRendering = false
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-scrollprobe-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stub = dir.appendingPathComponent("stub-kiwi")
        let py = [
            "import sys, json",
            "print(json.dumps({'type':'ready','version':'0.0.28'}), flush=True)",
            "N = \(pairs)",
            "def handle(req):",
            "    mid = req.get('id', 0); m = req.get('method', '')",
            "    if m == 'session.page':",
            "        off = int(req.get('offset', 0)); lim = int(req.get('limit', 40))",
            "        total = N * 2",
            "        end = max(0, total - off); start = max(0, end - lim)",
            "        page = []",
            "        for i in range(start, end):",
            "            if i % 2 == 0:",
            "                page.append({'role':'user','content':'问题 %d：帮我看一下这个仓库里相关的实现，并解释为什么会出现这个问题，怎么改。' % (i // 2)})",
            "            else:",
            "                page.append({'role':'assistant','content':'回答 %d：先看代码。\\n\\n- 列表是 LazyVStack\\n- 每行带 textSelection\\n\\n总结：主要是测量开销，这里是第 %d 条回答的结尾。' % (i // 2, i // 2)})",
            "        print(json.dumps({'type':'response','id':mid,'ok':True,'result':{'lines':page,'count':len(page),'total':total,'offset':off}}), flush=True)",
            "    else:",
            "        print(json.dumps({'type':'response','id':mid,'ok':True,'result':''}), flush=True)",
            "for line in sys.stdin:",
            "    line = line.strip()",
            "    if not line: continue",
            "    handle(json.loads(line))",
        ].joined(separator: "\n")
        try? ("#!/usr/bin/env python3\n" + py).write(to: stub, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        let env = ["CANDY_HOME": dir.path, "HOME": dir.path]
        let client = KiwiClient(binary: stub.path, env: env)
        client.cwd = dir.path
        let store = AppStore(client: client, env: ["CANDY_HOME": dir.path])
        var state = AppState()
        state.bootstrapped = true
        state.current = "s0"
        state.cwd = dir.path
        state.repo = "P"
        state.model = "m"
        state.projects = [ProjectRow(name: "P", path: dir.path)]
        state.activeProject = dir.path
        state.sessions = [SessionRow(id: "s1", title: "P", messages: pairs * 2)]
        state.sessionMeta = ["s1": SessionMeta(project: dir.path, place: .active)]
        store.state = state
        let themes = ThemeController(env: ["CANDY_HOME": dir.path], overrideID: ThemeController.candyThemeID)
        let root = TranscriptView(store: store)
            .environmentObject(themes)
            .frame(width: 900, height: 700)
            .background(Color.white)
        NSApplication.shared.setActivationPolicy(.prohibited)
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        let win = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 900, height: 700),
                           styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))

        func findScroll(_ v: NSView) -> NSScrollView? {
            if let sv = v as? NSScrollView, sv.documentView != nil { return sv }
            for c in v.subviews { if let r = findScroll(c) { return r } }
            return nil
        }
        func spin(_ t: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(t)) }
        store.open("s1")
        spin(1.2)
        guard let sv = findScroll(host) else { print("PROBE no scrollview"); return }
        let doc = sv.documentView!
        let clip = sv.contentView
        print(String(format: "PROBE open: lines=%d origin=%.1f docH=%.1f viewH=%.1f hasMore=%@ pending=%@",
                     store.state.lines.count, clip.bounds.origin.y, doc.frame.height, clip.bounds.height,
                     String(store.state.historyHasMore), String(describing: store.state.pending)))
        // Wait until layout is stable.
        var stableFor = 0.0
        var lastStableH = doc.frame.height
        while stableFor < 0.5 {
            spin(0.02)
            let h = doc.frame.height
            if abs(h - lastStableH) < 0.5 { stableFor += 0.02 } else { stableFor = 0; lastStableH = h }
        }
        print(String(format: "PROBE settled: origin=%.1f docH=%.1f lines=%d", clip.bounds.origin.y, doc.frame.height, store.state.lines.count))
        // Scroll up step by step like a user reading older messages.
        store.state.autoScroll = false
        var prevH = doc.frame.height
        var prevY = clip.bounds.origin.y
        var step = 0
        var loadTriggered = false
        while step < 200 && prevY > 0 {
            step += 1
            let target = max(0, prevY - 40)
            clip.scroll(to: NSPoint(x: 0, y: target))
            sv.reflectScrolledClipView(clip)
            spin(0.016)
            let h = doc.frame.height
            let y = clip.bounds.origin.y
            let dH = h - prevH
            let dY = y - prevY
            if abs(dH) > 0.5 || abs(dY + (prevY - target)) > 1.5 {
                print(String(format: "PROBE up#%d origin=%.1f dY=%.1f docH=%.1f dH=%.1f lines=%d", step, y, dY, h, dH, store.state.lines.count))
            }
            prevH = h
            prevY = y
            if !loadTriggered, y <= 40, store.state.historyHasMore {
                loadTriggered = true
                print(String(format: "PROBE trigger older page at origin=%.1f docH=%.1f lines=%d", y, h, store.state.lines.count))
                store.loadOlderHistory()
            }
        }
        // Keep spinning so the async page lands, logging every change.
        let t0 = Date()
        var lastH = doc.frame.height
        var lastY = clip.bounds.origin.y
        while Date().timeIntervalSince(t0) < 1.2 {
            spin(0.016)
            let h = doc.frame.height
            let y = clip.bounds.origin.y
            if abs(h - lastH) > 0.5 || abs(y - lastY) > 0.5 {
                print(String(format: "PROBE post t=%.3f origin=%.1f dY=%.1f docH=%.1f dH=%.1f lines=%d loading=%@", Date().timeIntervalSince(t0), y, y - lastY, h, h - lastH, store.state.lines.count, String(store.state.historyLoading)))
                lastH = h; lastY = y
            }
        }
        print(String(format: "PROBE end origin=%.1f docH=%.1f lines=%d hasMore=%@", clip.bounds.origin.y, doc.frame.height, store.state.lines.count, String(store.state.historyHasMore)))
        // Keep scrolling up through the freshly loaded page and load two more
        // pages the same way; every prepend must preserve the reading position.
        for round in 2...3 {
            var pH = doc.frame.height
            var pY = clip.bounds.origin.y
            var s = 0
            while s < 400 && pY > 0 {
                s += 1
                let target = max(0, pY - 60)
                clip.scroll(to: NSPoint(x: 0, y: target))
                sv.reflectScrolledClipView(clip)
                spin(0.016)
                let h = doc.frame.height
                let y = clip.bounds.origin.y
                if abs(h - pH) > 0.5 {
                    print(String(format: "PROBE round%d up#%d ANOMALY origin=%.1f docH=%.1f dH=%.1f lines=%d", round, s, y, h, h - pH, store.state.lines.count))
                }
                pH = h
                pY = y
            }
            let yBefore = clip.bounds.origin.y
            let hBefore = doc.frame.height
            let linesBefore = store.state.lines.count
            print(String(format: "PROBE round%d at top: origin=%.1f docH=%.1f lines=%d", round, yBefore, hBefore, linesBefore))
            store.loadOlderHistory()
            let t1 = Date()
            var landed = false
            while Date().timeIntervalSince(t1) < 1.5 {
                spin(0.016)
                if store.state.lines.count > linesBefore && !store.state.historyLoading { landed = true; break }
            }
            spin(0.1)
            let yAfter = clip.bounds.origin.y
            let hAfter = doc.frame.height
            print(String(format: "PROBE round%d prepend landed=%@ origin=%.1f docH=%.1f drift=%.1f lines=%d", round, landed ? "yes" : "no", yAfter, hAfter, yAfter - (yBefore + (hAfter - hBefore)), store.state.lines.count))
        }
        try? FileManager.default.removeItem(at: dir)
    }
}
