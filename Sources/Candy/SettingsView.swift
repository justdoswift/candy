import SwiftUI
import CandyKit

struct SettingsOverlay: View {
    @ObservedObject var store: AppStore

    var body: some View {
        ZStack {
            Color(hex: 0x17171A, alpha: 60/255).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("设置").font(.system(size: 15)).foregroundStyle(Theme.ink)
                    Spacer()
                    MiniButton(symbol: "xmark") { store.state.settingsOpen = false }
                }
                Rectangle().fill(Theme.hair).frame(height: 1)
                Text("模型").font(.system(size: 11.5)).foregroundStyle(Theme.muted)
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
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(sel ? Color(hex: 0x17171A, alpha: 12/255) : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Rectangle().fill(Theme.hair).frame(height: 1)
                HStack {
                    Text("版本").font(.system(size: 12)).foregroundStyle(Theme.muted)
                    Spacer()
                    Text(CandyVersion.version).font(.system(size: 12)).foregroundStyle(Theme.ink)
                }
                HStack {
                    Text("Agent").font(.system(size: 12)).foregroundStyle(Theme.muted)
                    Spacer()
                    Text(store.binaryLabel).font(.system(size: 12)).foregroundStyle(Theme.ink)
                }
            }
            .padding(20)
            .frame(width: 420)
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(Color.white)
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color(hex: 0x17171A, alpha: 16/255), lineWidth: 1))
                    .shadow(color: Color(red: 17/255, green: 17/255, blue: 26/255, opacity: 0.22), radius: 24, x: 0, y: 12)
            )
        }
    }
}
