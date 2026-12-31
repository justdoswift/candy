import SwiftUI
import AppKit
import CandyKit

/// Reports the composer's laid-out height so the transcript can reserve room
/// for it. Uses onGeometryChange (not a PreferenceKey: preferences from an
/// overlay background were not delivered reliably at runtime).
struct ComposerHeightReader: ViewModifier {
    let onChange: (CGFloat) -> Void

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                if h > 0 { onChange(h) }
            }
        } else {
            content.background(
                GeometryReader { g in
                    Color.clear
                        .onAppear { if g.size.height > 0 { onChange(g.size.height) } }
                        .onChange(of: g.size.height) { _, h in if h > 0 { onChange(h) } }
                }
            )
        }
    }
}

struct MainPanel: View {
    @ObservedObject var store: AppStore
    @State private var confirmingPublish = false
    @State private var publishMessage: String?
    @State private var publishing = false
    @State private var hoverPublish = false
    @State private var composerHeight: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let narrow = geo.size.width < 620
            VStack(spacing: 0) {
                header(narrow: narrow, collapsed: store.state.sideCollapsed)
                    .padding(.top, 2)
                    .padding(.leading, store.state.sideCollapsed ? 134 : (narrow ? 17 : 21))
                    .padding(.trailing, narrow ? 17 : 21)
                // Transcript fills the whole panel height; the composer floats
                // above it (centered, 840 wide) so scrolled content passes behind
                // the card and stays visible on both sides of it.
                TranscriptView(store: store, bottomInset: SnapshotContext.isRendering ? 96 : composerHeight)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, narrow ? 16 : 24)
                    .simultaneousGesture(TapGesture().onEnded {
                        if store.state.modelMenu { store.state.modelMenu = false }
                    })
                    .overlay(alignment: .bottom) {
                        ComposerView(store: store, narrow: narrow)
                            .frame(maxWidth: 840)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, narrow ? 16 : 24)
                            .modifier(ComposerHeightReader { composerHeight = $0 })
                    }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.raised.opacity(0.45), lineWidth: 1))
        .shadow(color: Color.black.opacity(Theme.isDark ? 0.30 : 0.16), radius: 9, x: 0, y: 3)
        .alert("发布到远程？", isPresented: $confirmingPublish) {
            Button("取消", role: .cancel) {}
            Button("发布") { runPublish() }
        } message: {
            let dir = store.state.cwd.isEmpty ? store.state.activeProject : store.state.cwd
            Text("将提交并推送 \(TextUtil.abbreviatePath(dir)) 的改动")
        }
    }

    private func header(narrow: Bool, collapsed: Bool) -> some View {
        HStack(spacing: 4) {
            // Title strip: icon + session name (Gexi header chip: 22 high, pad 6, gap 4)
            HStack(spacing: 4) {
                KiwiLogo(size: 14)
                Text(store.state.panelTitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 6)
            .frame(height: 22)
            .layoutPriority(0)

            if !store.state.branch.isEmpty || !store.state.repo.isEmpty {
                let branch = store.state.branch
                let label = branch.isEmpty ? store.state.repo : branch
                HStack(spacing: 5) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 10, weight: .regular))
                    Text(label)
                        .font(.system(size: 11))
                        .lineLimit(1)
                }
                .foregroundStyle(Theme.muted)
                .padding(.horizontal, 7)
                .frame(height: 22)
                .fixedSize()
                .fastTooltip(branch.isEmpty ? "git 仓库：\(store.state.repo)" : "git 分支：\(branch)")
            }
            if !store.state.cwd.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "folder")
                        .font(.system(size: 10, weight: .regular))
                    Text(TextUtil.abbreviatePath(store.state.cwd))
                        .font(.system(size: 11))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .foregroundStyle(Theme.muted)
                .padding(.horizontal, 7)
                .frame(height: 22)
                .layoutPriority(1)
                .fastTooltip(store.state.cwd)
            }

            Spacer(minLength: 8)

            if let publishMessage {
                Text(publishMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            }
            Button {
                confirmingPublish = true
            } label: {
                Image(systemName: publishing ? "ellipsis" : "paperplane")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Theme.ink)
                    .modifier(HoverGlassCircle(hovered: hoverPublish, diameter: 22))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { hoverPublish = $0 }
            .disabled(publishing)
            .fastTooltip("发布")
        }
        .frame(height: 22)
        .contentShape(Rectangle())
        .background(SnapshotContext.isRendering ? AnyView(Color.clear) : AnyView(WindowDragHandle()))
        .onTapGesture(count: 2) { zoomWindow() }
    }

    private func zoomWindow() {
        let w = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first
        w?.performZoom(nil)
    }

    private func runPublish() {
        publishing = true
        publishMessage = nil
        Task {
            let result = await store.publish()
            await MainActor.run {
                publishing = false
                publishMessage = result.message
            }
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            await MainActor.run {
                if publishMessage == result.message { publishMessage = nil }
            }
        }
    }
}
