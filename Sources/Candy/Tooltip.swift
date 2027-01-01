import SwiftUI
import AppKit
import CandyKit

@MainActor
final class TooltipModel: ObservableObject {
    @Published var text: String?
    @Published var rect: CGRect = .zero
    @Published var token: Int = 0
    private var work: DispatchWorkItem?

    func hover(_ text: String, rect: CGRect, inside: Bool) {
        work?.cancel()
        work = nil
        if inside {
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                // A fresh identity per show: the bubble fades in at its own
                // final position instead of sliding from the previous one.
                self.text = text
                self.rect = rect
                self.token &+= 1
            }
            work = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: item)
        } else if self.text == text {
            withAnimation(.easeOut(duration: 0.10)) { self.text = nil }
        }
    }
}

struct FastTooltipModifier: ViewModifier {
    let text: String
    @EnvironmentObject private var tooltip: TooltipModel
    @State private var frame: CGRect = .zero
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background(GeometryReader { geo in
                Color.clear
                    .onAppear { frame = geo.frame(in: .named("root")) }
                    .onChange(of: geo.frame(in: .named("root"))) { _, newValue in frame = newValue }
            })
            .onHover { inside in
                hovering = inside
                tooltip.hover(text, rect: frame, inside: inside)
            }
            // The label changes while hovered (e.g. 停止 → 发送 when a run
            // ends). SwiftUI does not re-fire onHover for that, so refresh
            // the bubble explicitly instead of leaving the stale text behind.
            .onChange(of: text) { oldValue, newValue in
                guard hovering else { return }
                tooltip.hover(oldValue, rect: frame, inside: false)
                tooltip.hover(newValue, rect: frame, inside: true)
            }
    }
}

extension View {
    func fastTooltip(_ text: String) -> some View {
        modifier(FastTooltipModifier(text: text))
    }
}

/// Draws the hovered tooltip above all content. Placement flips away from
/// the nearest window edge and is clamped inside the window.
struct TooltipOverlay: View {
    @EnvironmentObject private var tooltip: TooltipModel

    var body: some View {
        GeometryReader { geo in
            let debug = SnapshotContext.debugTooltip
            let origin = geo.frame(in: .named("root")).origin
            let rootSize = geo.frame(in: .named("root")).size
            if let text = debug?.text ?? tooltip.text {
                let r = debug?.rect ?? tooltip.rect
                let bubble = measure(text)
                let placed = TooltipPlacement.place(anchor: r, bubble: bubble, bounds: rootSize)
                Text(text)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(hex: 0x17171A, alpha: 0.92)))
                    .fixedSize()
                    .scaleEffect(1)
                    .position(x: placed.center.x - origin.x, y: placed.center.y - origin.y)
                    .id(debug == nil ? "tt-\(tooltip.token)" : "tt-debug")
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .center)))
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.12), value: tooltip.token)
        .allowsHitTesting(false)
    }

    private func measure(_ text: String) -> CGSize {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11)]
        let size = (text as NSString).size(withAttributes: attrs)
        return CGSize(width: ceil(size.width) + 16, height: ceil(size.height) + 8)
    }
}
