import SwiftUI
import AppKit
import CandyKit

/// Reference box so the AppKit event monitor reads the live focus state
/// instead of a stale copy of the SwiftUI view struct.
private final class FocusBox {
    var isFocused = false
}

struct ComposerView: View {
    @ObservedObject var store: AppStore
    let narrow: Bool
    @FocusState private var focused: Bool
    @State private var hoverModel = false
    @State private var hoverAttach = false
    @State private var hoveredModelRow: String?
    @State private var keyMonitor: Any?
    @State private var mouseMonitor: Any?
    @State private var commandMenuOpen = false
    /// Frames (in RootView's "root" space) used by the mouse monitor to tell
    /// whether a click landed inside the open command menu or on its chip.
    /// A plain .onHover on the menu overlay swallowed clicks on the chip
    /// (the overlay's un-offset layout frame sat on top of it), so the chip
    /// could not toggle the menu closed again.
    @State private var commandMenuFrame: CGRect = .zero
    @State private var commandChipFrame: CGRect = .zero
    @State private var hoveredOption: String?
    @State private var focusBox = FocusBox()
    @StateObject private var activityLine = ActivityLineModel()

    var body: some View {
        VStack(spacing: 0) {
            if store.state.infoOpen {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    InfoPopup(store: store)
                }
                .padding(.bottom, 8)
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottomTrailing)))
            }
            if !store.state.autoScroll && !store.state.lines.isEmpty {
                // Centered floating disc pinned above the composer while the
                // transcript is scrolled away from the bottom.
                HStack {
                    Spacer(minLength: 0)
                    Button {
                        store.state.autoScroll = true
                        store.state.scrollTick += 1
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                            .frame(width: 28, height: 28)
                            .modifier(GlassPill(radius: 14))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .fastTooltip("回到底部并恢复自动滚动")
                    Spacer(minLength: 0)
                }
                .padding(.bottom, 8)
                .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .bottom)))
            }
            if !store.state.todos.isEmpty {
                TodoPanel(todos: store.state.todos)
                    .padding(.bottom, 8)
                    .transition(panelTransition)
            }
            if !store.state.subagents.isEmpty {
                SubagentPanel(runs: store.state.subagents)
                    .padding(.bottom, 8)
                    .transition(panelTransition)
            }
            if !store.state.backgroundJobs.isEmpty {
                BackgroundPanel(jobs: store.state.backgroundJobs)
                    .padding(.bottom, 8)
                    .transition(panelTransition)
            }
            VStack(spacing: 8) {
                if !slashMatches.isEmpty {
                    slashPalette
                }
                if store.state.running {
                    runningStatusLine
                }
                if !store.state.attachments.isEmpty {
                    attachmentStrip
                }
                if !store.state.pendingSteers.isEmpty {
                    pendingSteerStrip
                }
                input
                toolbar
            }
            .padding(.top, 12)
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
            .background(
                // Clicking anywhere on the card (padding, empty toolbar space)
                // focuses the text field; buttons and menus keep their own hits.
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        store.state.modelMenu = false
                        focused = true
                    }
            )
            .modifier(GlassSurface(radius: 20))
            .modifier(FileDropModifier { urls in
                for u in urls where u.isFileURL { store.addAttachment(path: u.path) }
            })
        }
        .padding(.bottom, 14)
        .animation(.easeOut(duration: 0.18), value: store.state.infoOpen)
        .animation(.easeOut(duration: 0.16), value: store.state.autoScroll)
        // Panels that pop in above the composer (todo / subagents / background
        // jobs) slide-and-fade in and out instead of snapping the layout.
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: store.state.todos)
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: store.state.subagents)
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: store.state.backgroundJobs)
        .onAppear {
            focused = true
            installKeyMonitor()
        }
        .onDisappear {
            if let m = keyMonitor { NSEvent.removeMonitor(m) }
            keyMonitor = nil
            if let m = mouseMonitor { NSEvent.removeMonitor(m) }
            mouseMonitor = nil
        }
        .onChange(of: focused, initial: true) { _, v in focusBox.isFocused = v }
        .onChange(of: store.state.activity, initial: true) { _, new in activityLine.update(new) }
        .onChange(of: store.state.attachRequest) { _, _ in pickFiles() }
    }

    /// ⌘V: when the clipboard holds files or an image, attach them instead of
    /// pasting text. Plain text falls through to the focused TextField.
    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            // Only hijack ⌘V while the composer itself is focused: pasting an
            // image into a settings field must stay a normal text paste.
            if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "v",
               focusBox.isFocused, !store.state.settingsOpen, !store.state.updateDialogOpen {
                if pasteClipboardAttachments() { return nil }
            }
            return event
        }
        // Any click outside the open command menu closes it.
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            if commandMenuOpen {
                let winH = event.window?.contentView?.bounds.height ?? 0
                let pt = CGPoint(x: event.locationInWindow.x, y: winH - event.locationInWindow.y)
                // The chip owns its toggle and the menu owns its rows: neither
                // should be closed here before SwiftUI delivers the click.
                if !commandMenuFrame.contains(pt) && !commandChipFrame.contains(pt) {
                    commandMenuOpen = false
                }
            }
            return event
        }
    }

    private func pasteClipboardAttachments() -> Bool {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            for u in urls where u.isFileURL { store.addAttachment(path: u.path) }
            return true
        }
        if let data = pngDataFromPasteboard(pb) {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-paste", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            prunePasteDirectory(dir)
            let url = dir.appendingPathComponent("clipboard-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(4)).png")
            if (try? data.write(to: url)) != nil {
                store.addAttachment(path: url.path)
                return true
            }
        }
        // Some apps (e.g. WeWork) expose a copied screenshot as a plain-text
        // path first and only later provide the image data. Attach it when
        // the path points to an existing local image.
        if let text = pb.string(forType: .string), let path = Attachment.existingPastedImagePath(text) {
            store.addAttachment(path: path)
            return true
        }
        return false
    }

    /// Pasted clipboard images are written under tmp/candy-paste and never
    /// deleted by the system promptly; drop anything older than a day so the
    /// directory cannot grow without bound.
    private func prunePasteDirectory(_ dir: URL) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let cutoff = Date().addingTimeInterval(-24 * 3600)
        for u in items {
            let date = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            if date < cutoff { try? fm.removeItem(at: u) }
        }
    }

    private func pngDataFromPasteboard(_ pb: NSPasteboard) -> Data? {
        if let png = pb.data(forType: .png) { return png }
        if let tiff = pb.data(forType: .tiff), let rep = NSBitmapImageRep(data: tiff) {
            return rep.representation(using: .png, properties: [:])
        }
        if let img = NSImage(pasteboard: pb), let tiff = img.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff) {
            return rep.representation(using: .png, properties: [:])
        }
        return nil
    }

    /// Commands mirrored from kiwi's TUI (plus /skills and /skill:<name>).
    private static let slashCommands: [(name: String, hint: String, desc: String)] = [
        ("help", "", "列出可用命令"),
        ("model", "[provider/model]", "查看或切换模型"),
        ("thinking", "[level]", "设置思考强度（none/low/medium/high/max）"),
        ("image", "<路径>", "附加图片"),
        ("file", "<路径>", "附加文件"),
        ("new", "", "开始新会话"),
        ("resume", "[ID]", "恢复历史会话"),
        ("compact", "[说明]", "压缩对话上下文为摘要"),
        ("autocompact", "[1-99|off]", "上下文达到阈值时自动压缩"),
        ("tree", "[序号]", "查看会话树或切回历史消息"),
        ("fork", "[序号]", "从历史用户消息创建分支"),
        ("name", "<名称>", "设置会话名称"),
        ("skills", "", "列出可用 skill"),
        ("skill:", "<名称> [要求]", "调用 skill（读取 SKILL.md 作为指令）"),
        ("clear", "", "清空当前对话"),
        ("stats", "", "显示会话统计"),
        ("quit", "", "退出"),
    ]

    /// Insert/remove transition for the panels above the composer: they pop
    /// up from the bottom edge with a fade instead of snapping the layout.
    private var panelTransition: AnyTransition {
        .asymmetric(
            insertion: .move(edge: .bottom).combined(with: .opacity),
            removal: .move(edge: .bottom).combined(with: .opacity)
        )
    }

    private var slashMatches: [(name: String, hint: String, desc: String)] {
        let text = store.state.input
        guard text.hasPrefix("/"), !text.contains(" "), !text.contains("\n") else { return [] }
        if SlashCommands.parse(text) != nil { return [] }
        let q = String(text.dropFirst()).lowercased()
        var out = Self.slashCommands.filter { $0.name.hasPrefix(q) }
        // Skills appear as /skill:<name> entries; typing "/" alone keeps the
        // palette compact, any prefix (e.g. /bo or /skill:bo) lists matches.
        if !q.isEmpty {
            let sq = q.hasPrefix("skill:") ? String(q.dropFirst(6)) : q
            let matched = store.state.skills.filter { sk in
                let n = sk.name.lowercased()
                if sq.isEmpty { return q.hasPrefix("skill:") }
                return n.hasPrefix(sq) || n.contains(sq)
            }.sorted { a, b in
                let ap = a.name.lowercased().hasPrefix(sq)
                let bp = b.name.lowercased().hasPrefix(sq)
                if ap != bp { return ap }
                return a.name < b.name
            }.prefix(8)
            for sk in matched {
                out.append((name: "skill:\(sk.name)", hint: "", desc: TextUtil.clipPreview(sk.description, max: 70)))
            }
        }
        return out
    }

    private var slashPalette: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(slashMatches.enumerated()), id: \.offset) { _, c in
                Button {
                    if c.name == "skill:" { store.state.input = "/skill:" }
                    else if c.name.hasPrefix("skill:") { store.state.input = "/" + c.name + " " }
                    else { store.state.input = "/" + c.name + (c.hint.isEmpty ? "" : " ") }
                    focused = true
                } label: {
                    HStack(spacing: 8) {
                        Text("/" + c.name)
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(Theme.ink)
                        if !c.hint.isEmpty {
                            Text(c.hint)
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 8)
                        Text(c.desc)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.muted)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Theme.raised.opacity(0.7))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.hair, lineWidth: 1))
        )
    }

    private var argBinding: Binding<String> {
        Binding(
            get: { SlashCommands.parse(store.state.input)?.arg ?? "" },
            set: { v in
                guard let ac = SlashCommands.parse(store.state.input) else { return }
                if ac.cmd == "skill:" { store.state.input = "/skill:" + v }
                else { store.state.input = "/" + ac.cmd + (v.isEmpty ? "" : " " + v) }
            }
        )
    }

    /// Frozen status line pinned above the input box while a run is in flight:
    /// 12px, left-aligned, never inside the placeholder. The label is paced by
    /// `activityLine` (each step stays at least ~0.9s) and cross-fades on switch.
    private var runningStatusLine: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            ZStack(alignment: .leading) {
                Text(RunningStatusText.format(
                    activity: activityLine.shown,
                    startedAt: store.state.runStartedAt,
                    thinkingTokens: store.state.thinkingTokens,
                    now: context.date
                ))
                .font(.system(size: 12))
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .truncationMode(.tail)
                .id(activityLine.shown)
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .offset(y: 3)),
                    removal: .opacity.combined(with: .offset(y: -3))
                ))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 2)
            .animation(.easeInOut(duration: 0.22), value: activityLine.shown)
        }
    }

    @ViewBuilder private var input: some View {
        let prompt = Text("问 kiwi 关于这个代码库…")
            .foregroundStyle(Theme.placeholder)
        if let ac = SlashCommands.parse(store.state.input) {
            commandInput(ac)
        } else if SnapshotContext.isRendering {
            Text(store.state.input.isEmpty ? "问 kiwi 关于这个代码库…" : store.state.input)
                .font(.system(size: 14))
                .foregroundStyle(store.state.input.isEmpty ? Theme.placeholder : Theme.ink)
                .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                .padding(.horizontal, 2)
        } else {
            ZStack(alignment: .leading) {
                TextField("", text: $store.state.input, prompt: prompt, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1...8)
                    .focused($focused)
                    .onSubmit { if store.state.running { store.steer() } else { store.send() } }
                    .padding(.horizontal, 2)
                    .frame(minHeight: 24)
            }
        }
    }

    @ViewBuilder private func commandInput(_ ac: (cmd: String, arg: String)) -> some View {
        let opts = SlashCommands.options(cmd: ac.cmd, state: store.state)
        let hasMenu = !opts.isEmpty
        let prompt = SlashCommands.bareCommands.contains(ac.cmd) ? "" : SlashCommands.argPrompt(ac.cmd)
        HStack(alignment: .center, spacing: 6) {
            commandChip(ac.cmd, hasMenu: hasMenu, optionCount: opts.count)
            if SnapshotContext.isRendering {
                Text(ac.arg.isEmpty ? prompt : ac.arg)
                    .font(.system(size: 14))
                    .foregroundStyle(ac.arg.isEmpty ? Theme.placeholder : Theme.ink)
                    .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
            } else {
                TextField("", text: argBinding, prompt: Text(prompt).foregroundStyle(Theme.placeholder), axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1...8)
                    .focused($focused)
                    .onSubmit { if store.state.running { store.steer() } else { store.send() } }
                    .frame(minHeight: 24)
            }
        }
        .padding(.horizontal, 2)
        .onChange(of: ac.cmd) { _, _ in
            if !SnapshotContext.isRendering { focused = true }
        }
    }

    @ViewBuilder private func commandChip(_ cmd: String, hasMenu: Bool, optionCount: Int) -> some View {
        HStack(spacing: 4) {
            Button {
                if hasMenu { commandMenuOpen.toggle() } else { focused = true }
            } label: {
                HStack(spacing: 4) {
                    Text("/" + cmd)
                        .font(.system(size: 14, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.accent)
                    if hasMenu {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(Theme.muted)
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(Theme.accent.opacity(commandMenuOpen ? 0.22 : 0.14))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(Theme.accent.opacity(commandMenuOpen ? 0.45 : 0.25), lineWidth: 1)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(GeometryReader { geo in
                Color.clear
                    .onAppear { commandChipFrame = geo.frame(in: .named("root")) }
                    .onChange(of: geo.frame(in: .named("root"))) { _, n in commandChipFrame = n }
            })
            .overlay(alignment: .topLeading) {
                if commandMenuOpen && hasMenu && !SnapshotContext.isRendering {
                    commandMenu(cmd: cmd, options: SlashCommands.options(cmd: cmd, state: store.state))
                        .fixedSize(horizontal: false, vertical: true)
                        .offset(x: -8, y: -(ComposerView.menuHeight(rows: min(8, optionCount)) + 8))
                        .background(GeometryReader { geo in
                            // `.offset` is a render transform, so the geometry
                            // here is the un-offset layout box: shift it by the
                            // same offset to get the on-screen menu rect.
                            let shift = -(ComposerView.menuHeight(rows: min(8, optionCount)) + 8)
                            let f = geo.frame(in: .named("root"))
                            Color.clear
                                .onAppear { commandMenuFrame = f.offsetBy(dx: -8, dy: shift) }
                                .onChange(of: geo.frame(in: .named("root"))) { _, n in
                                    commandMenuFrame = n.offsetBy(dx: -8, dy: shift)
                                }
                        })
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottomLeading)))
                        .zIndex(6)
                }
            }
            Button {
                store.state.input = ""
                commandMenuOpen = false
                focused = true
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 16, height: 16)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .fastTooltip("移除命令")
        }
    }

    private func commandMenu(cmd: String, options: [SlashCommands.Option]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(options) { opt in
                Button {
                    let picked = SlashCommands.pick(cmd: cmd, value: opt.value)
                    store.state.input = picked.text
                    commandMenuOpen = false
                    if picked.execute {
                        store.send()
                    } else {
                        focused = true
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(opt.label)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if !opt.detail.isEmpty {
                            Text(opt.detail)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.muted)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .modifier(ModelRowSurface(selected: false, hovered: hoveredOption == opt.value))
                    .contentShape(Rectangle())
                    .animation(.easeOut(duration: 0.12), value: hoveredOption)
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside { hoveredOption = opt.value }
                    else if hoveredOption == opt.value { hoveredOption = nil }
                }
            }
        }
        .padding(6)
        .frame(minWidth: 220, maxWidth: 380, alignment: .leading)
        .modifier(GlassSurface(radius: 14))
    }

    /// Steer messages sent mid-stream: shown here as pending until kiwi
    /// injects them at the next turn boundary (they then join the transcript).
    private var pendingSteerStrip: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(store.state.pendingSteers) { st in
                HStack(spacing: 6) {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.accent)
                    Text(st.display)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.ink2)
                        .lineLimit(2)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    Text("待发送")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.muted)
                        .fixedSize()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(GlassPill(radius: 10))
            }
        }
    }

    private var attachmentStrip: some View {
        Group {
            if SnapshotContext.isRendering {
                attachmentChips
            } else {
                ScrollView(.horizontal, showsIndicators: false) { attachmentChips }
            }
        }
        .frame(height: 26)
    }

    private var attachmentChips: some View {
        HStack(spacing: 6) {
            ForEach(store.state.attachments) { a in
                HStack(spacing: 5) {
                    Image(systemName: a.kind == .image ? "photo" : "doc.text")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.muted)
                    Text(a.name)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.ink2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button {
                        store.removeAttachment(a.id)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(Theme.muted)
                            .frame(width: 14, height: 14)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .fastTooltip("移除")
                }
                .padding(.horizontal, 8)
                .frame(height: 26)
                .frame(maxWidth: 220)
                .modifier(GlassPill(radius: 13))
            }
        }
    }

    private var attachButton: some View {
        Button {
            pickFiles()
        } label: {
            Image(systemName: "paperclip")
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(Theme.muted)
                .modifier(HoverGlassCircle(hovered: hoverAttach, diameter: 28))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hoverAttach = $0 }
        .fastTooltip("添加图片或文件")
    }

    private func pickFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.prompt = "添加"
        if panel.runModal() == .OK {
            for url in panel.urls { store.addAttachment(path: url.path) }
        }
        focused = true
    }

    /// Exact menu height for n rows (row 26, spacing 2, outer padding 6).
    static func menuHeight(rows: Int) -> CGFloat {
        let n = CGFloat(max(1, rows))
        return 12 + n * 26 + (n - 1) * 2
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            modelChip
                .overlay(alignment: .topLeading) {
                    if store.state.modelMenu {
                        // Anchored directly above the chip; height is deterministic.
                        ComposerView.modelMenu(store, hoveredModelRow: $hoveredModelRow)
                            .fixedSize(horizontal: false, vertical: true)
                            .offset(x: -6, y: -(ComposerView.menuHeight(rows: store.state.models.count) + 8))
                            .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottomLeading)))
                            .zIndex(5)
                    }
                }
            statusCluster
            Spacer(minLength: 8)
            attachButton
            sendButton
        }
        .frame(height: 28)
    }

    private var modelChip: some View {
        Button {
            if !store.state.models.isEmpty { store.state.modelMenu.toggle() }
            store.state.infoOpen = false
            store.state.settingsOpen = false
        } label: {
            HStack(spacing: 4) {
                if !store.state.model.isEmpty {
                    ProviderLogoView(modelID: store.state.model, size: 13)
                }
                Text(store.state.model.isEmpty ? "选择模型" : TextUtil.shortModel(store.state.model))
                    .font(.system(size: narrow ? 11 : 11.5, weight: .medium))
                    .foregroundStyle(hoverModel ? Theme.ink : Theme.ink2)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 7.5, weight: .semibold))
                    .foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 9)
            .frame(height: 24)
            .modifier(GlassPill(radius: 12))
            .contentShape(Capsule())
            .animation(.easeOut(duration: 0.15), value: hoverModel)
        }
        .buttonStyle(.plain)
        .onHover { hoverModel = $0 }
    }

    /// In-window model menu (no system popover material), anchored above the
    /// model chip in RootView's overlay.
    static func modelMenu(_ store: AppStore, hoveredModelRow: Binding<String?>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(store.state.models) { m in
                Button { store.selectModel(m.id) } label: {
                    HStack(spacing: 6) {
                        ProviderLogoView(modelID: m.id, size: 16)
                        Text(m.id)
                            .font(.system(size: 11.5))
                            .foregroundStyle(m.id == store.state.model ? Theme.ink : Theme.ink2)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 0)
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(m.id == store.state.model ? Theme.accent : .clear)
                            .frame(width: 12, alignment: .trailing)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .modifier(ModelRowSurface(selected: m.id == store.state.model, hovered: hoveredModelRow.wrappedValue == m.id))
                    .contentShape(Rectangle())
                    .animation(.easeOut(duration: 0.12), value: hoveredModelRow.wrappedValue)
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside { hoveredModelRow.wrappedValue = m.id }
                    else if hoveredModelRow.wrappedValue == m.id { hoveredModelRow.wrappedValue = nil }
                }
            }
        }
        .padding(6)
        .frame(minWidth: 300, maxWidth: 420, alignment: .leading)
        .modifier(GlassSurface(radius: 16))
    }

    /// Context usage + reply speed as two quiet icons; the detailed values
    /// live in their tooltips.
    private var statusCluster: some View {
        HStack(spacing: 4) {
            contextRing
            speedBadge
        }
        .frame(height: 24)
    }

    private var contextRing: some View {
        let ratio: Double = {
            guard store.state.ctxWindow > 0 else { return 0 }
            return min(1, max(0, Double(store.state.ctxTokens) / Double(store.state.ctxWindow)))
        }()
        let pct = TextUtil.contextPct(tokens: store.state.ctxTokens, window: store.state.ctxWindow)
        let known = store.state.ctxWindow > 0 && store.state.ctxTokens > 0
        let ac = store.state.autocompactPct
        let warnAt = ac > 0 ? ac : 50
        let over = known && pct >= warnAt
        let arc: Color = over ? Theme.warn : Theme.accent
        return ZStack {
            Circle()
                .stroke(Theme.ink.opacity(known ? 0.12 : 0.08), lineWidth: 1.8)
            // Autocompact threshold: a small dot riding on the track
            // instead of a radial tick (a tick reads as a clock hand).
            if known && !over && ac > 0 && ac < 100 {
                Circle()
                    .fill(Theme.warn)
                    .frame(width: 2.6, height: 2.6)
                    .offset(y: -6.2)
                    .rotationEffect(.degrees(Double(ac) / 100 * 360))
            }
            if ratio > 0 {
                Circle()
                    .trim(from: 0, to: ratio)
                    .stroke(arc, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .frame(width: 16, height: 16)
        .frame(width: 24, height: 24)
        .contentShape(Rectangle())
        .fastTooltip(TextUtil.contextTooltip(tokens: store.state.ctxTokens, window: store.state.ctxWindow, autocompactPct: ac))
    }

    private var speedBadge: some View {
        let rate = store.state.speedRate10
        return Image(systemName: "flame.fill")
            .font(.system(size: 15, weight: .regular))
            .foregroundStyle(rate > 0 ? Theme.accent : Theme.muted)
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
            .fastTooltip(rate > 0 ? "速度 \(TextUtil.fmtSpeed(rate))" : "速度 —")
    }

    private var sendButton: some View {
        let running = store.state.running
        let canSend = store.state.canSend
        let steering = running && canSend
        let stopping = running && !canSend
        return Button {
            if steering { store.steer() }
            else if running { store.stop() }
            else { store.send() }
        } label: {
            Image(systemName: stopping ? "square.fill" : "arrow.up")
                .font(.system(size: stopping ? 9 : 12.5, weight: stopping ? .regular : .semibold))
                .foregroundStyle(stopping ? Theme.ink : (canSend ? Theme.ink : Theme.muted))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 28, height: 28)
                .modifier(GlassSendCircle(active: canSend, running: stopping))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!running && !canSend)
        .fastTooltip(running ? (canSend ? "插队发送（Enter）" : "停止") : "发送")
        .animation(.easeOut(duration: 0.2), value: running)
        .animation(.easeOut(duration: 0.2), value: canSend)
    }
}

/// Model menu row: regular glass when selected, light (clear) glass on hover.
struct ModelRowSurface: ViewModifier {
    let selected: Bool
    let hovered: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !SnapshotContext.isRendering {
            if selected {
                content.glassEffect(.regular.tint(Theme.accent.opacity(0.06)).interactive(), in: RoundedRectangle(cornerRadius: 7))
            } else {
                content.background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(hovered ? Theme.ink.opacity(0.05) : .clear)
                )
            }
        } else {
            content.background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(
                        selected ? Theme.accent.opacity(0.07)
                        : (hovered ? Theme.ink.opacity(0.05) : .clear)
                    )
            )
        }
    }
}

/// Interactive Liquid Glass send/stop circle; tinted accent when ready to send.
struct GlassSendCircle: ViewModifier {
    let active: Bool
    let running: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !SnapshotContext.isRendering {
            if active || running {
                // Liquid Glass, untinted: the active send button is glass,
                // not a solid accent-colored dot.
                content.glassEffect(.regular.interactive(), in: Circle())
            } else {
                content.background(Circle().fill(Theme.ink.opacity(0.05)))
            }
        } else {
            content.background(
                Circle().fill(
                    running ? Theme.ink.opacity(0.07)
                    : (active ? Theme.ink.opacity(0.10) : Theme.ink.opacity(0.05))
                )
            )
        }
    }
}

/// Liquid Glass surface (macOS 26+), with a quiet white card as fallback.
struct GlassSurface: ViewModifier {
    let radius: CGFloat

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !SnapshotContext.isRendering {
            content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius))
        } else {
            content.background(
                RoundedRectangle(cornerRadius: radius)
                    .fill(Theme.raised)
                    .overlay(RoundedRectangle(cornerRadius: radius).stroke(Theme.hair, lineWidth: 1))
                    .shadow(color: Color.black.opacity(Theme.isDark ? 0.30 : 0.10), radius: 14, x: 0, y: 6)
            )
        }
    }
}

/// Interactive Liquid Glass pill for the model selector chip.
struct GlassPill: ViewModifier {
    let radius: CGFloat

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !SnapshotContext.isRendering {
            content.glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: radius))
        } else {
            content.background(
                RoundedRectangle(cornerRadius: radius)
                    .fill(Theme.ink.opacity(0.05))
            )
        }
    }
}

struct InfoPopup: View {
    @ObservedObject var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Candy")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Theme.ink)
            Rectangle().fill(Theme.hair).frame(height: 1)
            row("版本", CandyVersion.version)
            row("Agent", store.binaryLabel)
        }
        .padding(12)
        .frame(width: 196)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Theme.panel.opacity(0.96))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.raised.opacity(0.6), lineWidth: 1))
                .shadow(color: Color.black.opacity(0.18), radius: 12, x: 0, y: 8)
        )
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.system(size: 12)).foregroundStyle(Theme.muted)
            Spacer()
            Text(value).font(.system(size: 12)).foregroundStyle(Theme.ink)
        }
    }
}

/// Bridges `ActivityPacer` into SwiftUI: publishes the paced label and
/// re-checks it when the dwell deadline passes.
@MainActor
final class ActivityLineModel: ObservableObject {
    @Published private(set) var shown: String = ""
    private var pacer = ActivityPacer()
    private var pending: Task<Void, Never>?

    func update(_ target: String) {
        if let delay = pacer.update(target, now: Date()) {
            pending?.cancel()
            let ns = UInt64(max(0, delay) * 1_000_000_000)
            pending = Task { [weak self] in
                try? await Task.sleep(nanoseconds: ns)
                guard !Task.isCancelled else { return }
                self?.update(target)
            }
            return
        }
        pending?.cancel()
        pending = nil
        if shown != pacer.shown {
            // Defer the publish: update() is also called from
            // .onChange(initial: true) while SwiftUI is still evaluating the
            // view, and publishing there triggers "Publishing changes from
            // within view updates is not allowed".
            let next = pacer.shown
            DispatchQueue.main.async { [weak self] in
                guard let self, self.shown != next else { return }
                self.shown = next
            }
        }
    }
}

/// Formats the frozen running status line above the input box (12px, left-aligned):
/// 正在等待模型响应 · 3秒 / 正在思考 · 12秒 · 1,234 词元 / 正在运行 codemode · 1秒.
enum RunningStatusText {
    static func format(activity: String, startedAt: Date?, thinkingTokens: Int, now: Date) -> String {
        let name = activity.isEmpty ? "正在思考" : activity
        let secs = startedAt.map { max(0, Int(now.timeIntervalSince($0))) } ?? 0
        let time = secs >= 60
            ? "\(secs / 60)分" + String(format: "%02d", secs % 60) + "秒"
            : "\(secs)秒"
        var out = "\(name) · \(time)"
        if (name == "正在思考" || name == "正在回答") && thinkingTokens > 0 {
            out += " · \(TextUtil.fmtThousands(thinkingTokens)) 词元"
        }
        return out
    }
}

/// Accepts files dragged onto the composer; skipped in offscreen snapshots
/// where ImageRenderer draws a stray drop-target outline.
struct FileDropModifier: ViewModifier {
    let onURLs: ([URL]) -> Void

    func body(content: Content) -> some View {
        if SnapshotContext.isRendering {
            content
        } else {
            content.dropDestination(for: URL.self) { urls, _ in
                onURLs(urls)
                return !urls.isEmpty
            }
        }
    }
}

/// Sweet-style checklist panel shown above the composer while the agent's
/// codemode checklist tool has todos.
struct TodoPanel: View {
    let todos: [TodoItem]
    /// Starts minimized to just "待办 1/3" so it stops taking space above the
    /// composer; click the header to expand.
    @State private var collapsed = !SnapshotContext.todoExpanded

    private var done: Int { todos.filter { $0.status == "completed" }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "checklist")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.muted)
                Text("待办")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.ink2)
                Text("\(done)/\(todos.count)")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.muted)
                    .rotationEffect(.degrees(collapsed ? -90 : 0))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeOut(duration: 0.16)) { collapsed.toggle() }
            }
            .fastTooltip(collapsed ? "展开待办" : "最小化待办")
            if !collapsed {
                ForEach(Array(todos.enumerated()), id: \.offset) { _, t in
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Image(systemName: icon(t.status))
                            .font(.system(size: 11))
                            .foregroundStyle(t.status == "pending" ? Theme.muted : Theme.accent)
                            .frame(width: 14, alignment: .leading)
                        Text(t.text)
                            .font(.system(size: 12.5))
                            .foregroundStyle(t.status == "completed" ? Theme.muted : (t.status == "in_progress" ? Theme.ink : Theme.ink2))
                            .strikethrough(t.status == "completed", color: Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(GlassSurface(radius: 16))
    }

    private func icon(_ status: String) -> String {
        switch status {
        case "completed": return "checkmark.circle.fill"
        case "in_progress": return "circle.lefthalf.filled"
        default: return "circle"
        }
    }
}

/// Subagents the agent delegated to (kiwi subagent.start / subagent.end),
/// shown above the composer like the background jobs.
struct SubagentPanel: View {
    let runs: [SubagentRun]
    /// Same collapse affordance as the todo panel; starts minimized so the
    /// panel is one line above the composer until the user expands it.
    @State private var collapsed = !SnapshotContext.subagentExpanded

    var body: some View {
        let shown = runs
        let running = shown.filter { $0.state == "running" }.count
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "person.2")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.muted)
                Text("子代理")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.ink2)
                Text(running > 0 ? "\(running) 运行中 · \(shown.count)" : "\(shown.count)")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.muted)
                    .rotationEffect(.degrees(collapsed ? -90 : 0))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeOut(duration: 0.16)) { collapsed.toggle() }
            }
            .fastTooltip(collapsed ? "展开子代理" : "最小化子代理")
            if !collapsed {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, r in
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: icon(r.state))
                        .font(.system(size: 11))
                        .foregroundStyle(stateColor(r.state))
                        .frame(width: 14, alignment: .leading)
                    Text(r.agent)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(r.state == "running" ? Theme.ink : Theme.ink2)
                    Text(r.prompt)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.ink2)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    if let ms = r.durationMs, r.state != "running" {
                        Text(durationLabel(ms))
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.muted)
                    }
                }
            }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(GlassSurface(radius: 16))
    }

    private func icon(_ state: String) -> String {
        switch state {
        case "done": return "checkmark.circle.fill"
        case "failed": return "xmark.circle.fill"
        default: return "circle.dotted"
        }
    }

    private func stateColor(_ state: String) -> Color {
        if state == "running" { return Theme.accent }
        if state == "failed" { return Theme.err }
        return Theme.muted
    }

    private func durationLabel(_ ms: Int) -> String {
        if ms >= 1000 { return String(format: "%.1fs", Double(ms) / 1000.0) }
        return "\(ms)ms"
    }
}

/// Background bash jobs started by the agent (tools.bash background:true),
/// shown above the composer like the todo list.
struct BackgroundPanel: View {
    let jobs: [BackgroundJob]
    /// Same collapse affordance as the todo panel; starts minimized so the
    /// panel is one line above the composer until the user expands it.
    @State private var collapsed = !SnapshotContext.backgroundExpanded

    var body: some View {
        // AppStore polls the jobs' status files every 0.5s (so a job that
        // finished while no event arrived still flips to done/failed) and
        // drops finished jobs after a short grace period, which closes this
        // panel on its own once nothing is running.
        let shown = jobs
        let running = shown.filter { $0.state == "running" }.count
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "gearshape.2")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.muted)
                Text("后台任务")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.ink2)
                Text(running > 0 ? "\(running) 运行中 · \(shown.count)" : "\(shown.count)")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.muted)
                    .rotationEffect(.degrees(collapsed ? -90 : 0))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeOut(duration: 0.16)) { collapsed.toggle() }
            }
            .fastTooltip(collapsed ? "展开后台任务" : "最小化后台任务")
            if !collapsed {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, j in
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: icon(j.state))
                        .font(.system(size: 11))
                        .foregroundStyle(stateColor(j.state))
                        .frame(width: 14, alignment: .leading)
                    Text(label(j))
                        .font(.system(size: 12.5))
                        .foregroundStyle(j.state == "running" ? Theme.ink : Theme.ink2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    if let code = j.exitCode, j.state != "running" {
                        Text(code == 0 ? "完成" : "退出 \(code)")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.muted)
                    }
                }
            }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(GlassSurface(radius: 16))
    }

    private func icon(_ state: String) -> String {
        switch state {
        case "done": return "checkmark.circle.fill"
        case "failed": return "xmark.circle.fill"
        default: return "circle.dotted"
        }
    }

    private func stateColor(_ state: String) -> Color {
        if state == "running" { return Theme.accent }
        if state == "failed" { return Theme.err }
        return Theme.muted
    }

    private func label(_ j: BackgroundJob) -> String {
        if j.command.isEmpty { return "pid \(j.pid)" }
        return j.command
    }
}

