import SwiftUI
import CandyKit

struct SettingsOverlay: View {
    @ObservedObject var store: AppStore

    var body: some View {
        ZStack {
            Color(hex: 0x17171A, alpha: 60/255).ignoresSafeArea()
            HStack(spacing: 0) {
                tabColumn
                Rectangle().fill(Theme.hair).frame(width: 1)
                contentColumn
            }
            .frame(width: 640, height: 440)
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(Color.white)
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color(hex: 0x17171A, alpha: 16/255), lineWidth: 1))
                    .shadow(color: Color(red: 17/255, green: 17/255, blue: 26/255, opacity: 0.22), radius: 24, x: 0, y: 12)
            )
            .clipShape(RoundedRectangle(cornerRadius: 16))
        }
    }

    private var tabColumn: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("设置")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.ink)
                Spacer()
                MiniButton(symbol: "xmark", help: "关闭") { store.state.settingsOpen = false }
            }
            .padding(.horizontal, 12)
            .padding(.top, 14)
            .padding(.bottom, 10)

            ForEach(SettingsTab.allCases, id: \.self) { tab in
                let sel = store.state.settingsTab == tab
                Button { store.state.settingsTab = tab } label: {
                    HStack(spacing: 8) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(sel ? Theme.ink : Theme.muted)
                            .frame(width: 16)
                        Text(tab.title)
                            .font(.system(size: 12.5))
                            .foregroundStyle(sel ? Theme.ink : Theme.ink2)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 8).fill(sel ? Color(hex: 0x17171A, alpha: 12/255) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 8)
                .fastTooltip(tab.title)
            }
            Spacer()
        }
        .frame(width: 150)
        .background(Color(hex: 0xFAF9F6))
    }

    @ViewBuilder private var contentColumn: some View {
        switch store.state.settingsTab {
        case .models: modelsPage
        case .archive: archivePage
        case .about: aboutPage
        }
    }

    private var modelsPage: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("模型")
                .font(.system(size: 13))
                .foregroundStyle(Theme.ink)
            if store.state.models.isEmpty {
                Text("暂无可用模型")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                let list = VStack(alignment: .leading, spacing: 2) {
                        ForEach(store.state.models) { m in
                            let sel = m.id == store.state.model
                            Button { store.selectModel(m.id) } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(sel ? Theme.accent : .clear)
                                        .frame(width: 12)
                                    Text(m.id)
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(sel ? Theme.ink : Theme.ink2)
                                    Spacer()
                                    if m.context > 0 {
                                        Text("\(m.context / 1000)k")
                                            .font(.system(size: 11))
                                            .foregroundStyle(Theme.muted)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 8).fill(sel ? Color(hex: 0x17171A, alpha: 12/255) : .clear))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .fastTooltip(m.id)
                        }
                }
                if SnapshotContext.isRendering { list } else { ScrollView { list } }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var archivePage: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("已归档会话")
                .font(.system(size: 13))
                .foregroundStyle(Theme.ink)
            if store.state.archivedSessions.isEmpty {
                Text("暂无归档会话")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                let list = VStack(alignment: .leading, spacing: 6) {
                        ForEach(store.state.archivedSessions) { row in
                            HStack(spacing: 8) {
                                Image(systemName: "archivebox")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.muted)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.title.isEmpty ? "新会话" : row.title)
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(Theme.ink)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                    Text(row.id)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(Theme.muted)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Button("恢复") { store.restoreSession(row.id) }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.accent)
                                    .fastTooltip("恢复会话")
                                Button("删除") { store.deleteArchivedSession(row.id) }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.err)
                                    .fastTooltip("删除会话")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: 0x17171A, alpha: 8/255)))
                        }
                }
                if SnapshotContext.isRendering { list } else { ScrollView { list } }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var aboutPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("关于")
                .font(.system(size: 13))
                .foregroundStyle(Theme.ink)
            aboutRow("版本", CandyVersion.version)
            aboutRow("Agent", store.binaryLabel)
            aboutRow("模型", store.state.model.isEmpty ? "—" : store.state.model)
            aboutRow("工作目录", store.state.repo.isEmpty ? "—" : store.state.repo)
            aboutRow("配置", "KIWI_BASE_URL / KIWI_API_KEY / KIWI_MODEL")
            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func aboutRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(Theme.muted)
                .frame(width: 64, alignment: .leading)
            Text(value)
                .font(.system(size: 12))
                .foregroundStyle(Theme.ink)
                .textSelection(.enabled)
            Spacer()
        }
    }
}
