import SwiftUI
import CandyKit

struct ComposerView: View {
    @ObservedObject var store: AppStore
    let narrow: Bool
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if store.state.infoOpen {
                InfoPopup(store: store)
                    .padding(.bottom, 8)
            }
            VStack(spacing: 4) {
                if SnapshotContext.isRendering {
                    Text(store.state.input.isEmpty ? "问 kiwi 关于这个代码库…" : store.state.input)
                        .font(.system(size: 14, weight: .light))
                        .foregroundStyle(store.state.input.isEmpty ? Theme.placeholder : Theme.ink)
                        .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                        .padding(.horizontal, 2)
                        .padding(.vertical, 2)
                } else {
                    TextField("问 kiwi 关于这个代码库…", text: $store.state.input, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14, weight: .light))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1...8)
                        .focused($focused)
                        .onSubmit { store.send() }
                        .padding(.horizontal, 2)
                        .padding(.vertical, 2)
                        .frame(minHeight: 26)
                }
                toolbar
            }
            .padding(.top, 14)
            .padding(.horizontal, 18)
            .padding(.bottom, 12)
            .modifier(GlassSurface(radius: 22))
        }
        .padding(.bottom, 14)
        .onAppear { focused = true }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            if store.state.running {
                Circle()
                    .fill(Theme.run)
                    .frame(width: 6, height: 6)
            }
            infoButton
            modelChip
            stats
            Spacer()
            sendButton
        }
    }

    private var infoButton: some View {
        Button { store.state.infoOpen.toggle(); store.state.modelMenu = false } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 14))
                .foregroundStyle(store.state.infoOpen ? Theme.ink : Theme.muted)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(store.state.infoOpen ? Color(hex: 0x17171A, alpha: 30/255) : .clear))
        }
        .buttonStyle(.plain)
        .help("版本与 Agent 信息")
    }

    private var modelChip: some View {
        Button {
            if !store.state.models.isEmpty { store.state.modelMenu.toggle() }
            store.state.infoOpen = false
            store.state.settingsOpen = false
        } label: {
            HStack(spacing: 5) {
                Text(store.state.model.isEmpty ? "选择模型" : TextUtil.shortModel(store.state.model))
                    .font(.system(size: narrow ? 11 : 11.5))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .modifier(GlassPill(radius: 13))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("选择模型")
        .popover(isPresented: $store.state.modelMenu, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(store.state.models) { m in
                    Button { store.selectModel(m.id) } label: {
                        HStack(spacing: 4) {
                            Text(m.id == store.state.model ? "✓" : " ")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.accent)
                                .frame(width: 14, alignment: .leading)
                            Text(m.id)
                                .font(.system(size: 11.5))
                                .foregroundStyle(m.id == store.state.model ? Theme.ink : Theme.ink2)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).fill(m.id == store.state.model ? Color(red: 112/255, green: 104/255, blue: 88/255, opacity: 44/255) : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(m.id)
                }
            }
            .padding(6)
            .frame(minWidth: 300, maxWidth: 420, alignment: .leading)
            .modifier(GlassSurface(radius: 12))
            .presentationBackground(.clear)
        }
    }

    private var stats: some View {
        HStack(spacing: 4) {
            let gaugeColor: Color = (store.state.ctxWindow > 0 && store.state.ctxTokens * 100 >= store.state.ctxWindow * 70)
                ? Theme.warn
                : (store.state.ctxTokens > 0 ? Theme.accent : Color(hex: 0x17171A, alpha: 36/255))
            Circle()
                .stroke(gaugeColor, lineWidth: 2)
                .frame(width: 16, height: 16)
                .help("上下文 \(store.state.ctxTokens) / \(store.state.ctxWindow)")
            Image(systemName: "gauge.with.dots.needle.33percent")
                .font(.system(size: 14))
                .foregroundStyle(store.state.speedTPS > 0 ? Theme.accent : Theme.muted)
                .frame(height: 24)
                .help("速度 \(store.state.speedTPS) tok/s")
        }
    }

    private var sendButton: some View {
        Button {
            if store.state.running { store.stop() } else { store.send() }
        } label: {
            ZStack {
                if store.state.running {
                    Image(systemName: "square.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.ink)
                } else {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(store.state.canSend ? Color.white : Color(red: 95/255, green: 95/255, blue: 102/255, opacity: 150/255))
                }
            }
            .frame(width: 32, height: 32)
            .modifier(GlassSendCircle(active: store.state.canSend, running: store.state.running))
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(store.state.running ? "停止" : "发送")
    }
}

/// Interactive Liquid Glass send/stop circle; tinted accent when ready to send.
struct GlassSendCircle: ViewModifier {
    let active: Bool
    let running: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !SnapshotContext.isRendering {
            if active && !running {
                content.glassEffect(.regular.tint(Theme.accent).interactive(), in: Circle())
            } else {
                content.glassEffect(.regular.interactive(), in: Circle())
            }
        } else {
            content.background(
                Circle().fill(
                    running ? Color(hex: 0x1F1E1C, alpha: 18/255)
                    : (active ? Theme.accent : Color(hex: 0x1F1E1C, alpha: 15/255))
                )
            )
        }
    }
}

/// Liquid Glass surface (macOS 26+), with the previous white card as fallback.
struct GlassSurface: ViewModifier {
    let radius: CGFloat

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !SnapshotContext.isRendering {
            content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius))
        } else {
            content.background(
                RoundedRectangle(cornerRadius: radius)
                    .fill(Color.white)
                    .overlay(RoundedRectangle(cornerRadius: radius).stroke(Color(hex: 0x17171A, alpha: 16/255), lineWidth: 1))
                    .shadow(color: Color(red: 17/255, green: 17/255, blue: 26/255, opacity: 0.12), radius: 1, x: 0, y: 1)
                    .shadow(color: Color(red: 17/255, green: 17/255, blue: 26/255, opacity: 0.14), radius: 6, x: 0, y: 3)
                    .shadow(color: Color(red: 17/255, green: 17/255, blue: 26/255, opacity: 0.22), radius: 24, x: 0, y: 12)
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
            content.background(RoundedRectangle(cornerRadius: radius).fill(Color(hex: 0x17171A, alpha: 10/255)))
        }
    }
}

struct InfoPopup: View {
    @ObservedObject var store: AppStore

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 7) {
                Text("Candy")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.ink)
                Rectangle().fill(Theme.hair).frame(height: 1)
                row("版本", CandyVersion.version)
                row("Agent", store.binaryLabel)
            }
            .padding(12)
            .frame(width: 196)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(hex: 0xFAF9F6, alpha: 0.96))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.9), lineWidth: 1))
                    .shadow(color: Color(red: 60/255, green: 56/255, blue: 48/255, opacity: 0.18), radius: 12, x: 0, y: 8)
            )
            Spacer()
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.system(size: 12)).foregroundStyle(Theme.muted)
            Spacer()
            Text(value).font(.system(size: 12)).foregroundStyle(Theme.ink)
        }
    }
}

enum CandyVersion {
    static let version = "0.0.4"
}
