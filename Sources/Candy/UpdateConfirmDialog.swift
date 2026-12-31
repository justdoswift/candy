import SwiftUI
import CandyKit

/// Confirmation dialog shown when the downloaded update is ready to install.
struct UpdateConfirmDialog: View {
    @ObservedObject var store: AppStore
    let info: UpdateInfo

    var body: some View {
        ZStack {
            Color.black.opacity(Theme.isDark ? 0.45 : 0.18)
                .ignoresSafeArea()
                .onTapGesture { dismiss() }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 9) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7).fill(Theme.ink)
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.panel)
                    }
                    .frame(width: 26, height: 26)
                    Text("更新到 \(info.version)？")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                    Spacer()
                }
                Text("新版本已下载完成。更新会替换当前应用并重启 Candy。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                if !info.notes.isEmpty {
                    Text(info.notes)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(3)
                }
                HStack(spacing: 8) {
                    Spacer()
                    Button("稍后") { dismiss() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.ink2)
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .modifier(GlassPill(radius: 14))
                        .contentShape(Capsule())
                    Button("更新并重启") { store.installReadyUpdate() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.accentInk)
                        .padding(.horizontal, 14)
                        .frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.accent))
                        .contentShape(Capsule())
                }
                .padding(.top, 4)
            }
            .padding(18)
            .frame(width: 360)
            .modifier(GlassSurface(radius: 16))
        }
    }

    private func dismiss() {
        withAnimation(.easeOut(duration: 0.16)) { store.state.updateDialogOpen = false }
    }
}
