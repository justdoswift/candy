import SwiftUI
import CandyKit

struct RootView: View {
    @ObservedObject var store: AppStore
    @State private var hoverProject: String = ""

    var body: some View {
        ZStack(alignment: .topLeading) {
            Theme.bg.ignoresSafeArea()
            HStack(spacing: 8) {
                if !store.state.sideCollapsed {
                    SidebarView(store: store, hoverProject: $hoverProject)
                        .frame(width: 216)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
                MainPanel(store: store)
            }
            .padding(.top, 8)
            .padding(.trailing, 8)
            .padding(.bottom, 8)
            .padding(.leading, store.state.sideCollapsed ? 8 : 0)

            TopChrome(store: store)
                .padding(.leading, 78)
                .padding(.top, 4)

        }
        .overlay {
            if store.state.settingsOpen {
                SettingsOverlay(store: store)
            }
        }
        .animation(.easeOut(duration: 0.2), value: store.state.sideCollapsed)
        .onKeyPress(.escape) { store.stop(); return .handled }
    }
}

struct TopChrome: View {
    @ObservedObject var store: AppStore
    var body: some View {
        HStack(spacing: 4) {
            IconButton(symbol: "sidebar.left", help: "侧栏") {
                store.state.sideCollapsed.toggle()
            }
            IconButton(symbol: "plus", help: "添加项目") {
                Task { await store.addProject() }
            }
        }
    }
}

struct IconButton: View {
    let symbol: String
    var help: String = ""
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(Theme.ink2)
                .frame(width: 26, height: 26)
                .background(Circle().fill(hover ? Color(hex: 0x17171A, alpha: 0.12) : .clear))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
    }
}
