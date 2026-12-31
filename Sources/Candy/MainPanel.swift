import SwiftUI
import AppKit
import CandyKit

struct MainPanel: View {
    @ObservedObject var store: AppStore
    @State private var confirmingPublish = false
    @State private var publishMessage: String?
    @State private var publishing = false
    @State private var hoverPublish = false

    var body: some View {
        GeometryReader { geo in
            let narrow = geo.size.width < 620
            VStack(spacing: 0) {
                header(narrow: narrow, collapsed: store.state.sideCollapsed)
                    .padding(.top, 5)
                    .padding(.leading, store.state.sideCollapsed ? 134 : (narrow ? 17 : 21))
                    .padding(.trailing, narrow ? 17 : 21)
                VStack(spacing: 0) {
                    TranscriptView(store: store)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    ComposerView(store: store, narrow: narrow)
                        .frame(maxWidth: 840)
                        .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, narrow ? 16 : 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color(red: 1, green: 252/255, blue: 244/255, opacity: 0.75), lineWidth: 1))
        .shadow(color: Color(red: 60/255, green: 56/255, blue: 48/255, opacity: 40/255), radius: 9, x: 0, y: 3)
        .alert("发布到远程？", isPresented: $confirmingPublish) {
            Button("取消", role: .cancel) {}
            Button("发布") { runPublish() }
        } message: {
            let dir = store.state.cwd.isEmpty ? store.state.activeProject : store.state.cwd
            Text("将提交并推送 \(TextUtil.abbreviatePath(dir)) 的改动")
        }
    }

    private func header(narrow: Bool, collapsed: Bool) -> some View {
        HStack(spacing: 8) {
            // App icon + session name
            ZStack {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Theme.ink)
                Image(systemName: "terminal.fill")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(Color.white)
            }
            .frame(width: 16, height: 16)
            Text(store.state.panelTitle)
                .font(.system(size: 12))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(0)
                .help(store.state.panelTitle)

            if !store.state.repo.isEmpty {
                HStack(spacing: 3) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 10, weight: .regular))
                    Text(store.state.repo)
                        .font(.system(size: 11.5))
                        .lineLimit(1)
                }
                .foregroundStyle(Theme.muted)
                .fixedSize()
                .help("git 仓库：\(store.state.repo)")
            }
            if !store.state.cwd.isEmpty {
                HStack(spacing: 3) {
                    Image(systemName: "folder")
                        .font(.system(size: 10, weight: .regular))
                    Text(TextUtil.abbreviatePath(store.state.cwd))
                        .font(.system(size: 11.5))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .foregroundStyle(Theme.muted)
                .layoutPriority(1)
                .help(store.state.cwd)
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
                    .frame(width: 22)
                    .modifier(HoverGlassRect(hovered: hoverPublish, radius: 5, height: 16))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hoverPublish = $0 }
            .disabled(publishing)
            .help("发布")
        }
        .frame(height: 16)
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
