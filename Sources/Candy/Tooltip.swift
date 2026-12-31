import SwiftUI
import AppKit
import CandyKit

@MainActor
final class TooltipModel: ObservableObject {
    @Published var text: String?
    @Published var rect: CGRect = .zero
    private var work: DispatchWorkItem?

    func hover(_ text: String, rect: CGRect, inside: Bool) {
        work?.cancel()
        work = nil
        if inside {
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                withAnimation(.easeOut(duration: 0.1)) {
                    self.text = text
                    self.rect = rect
                }
            }
            work = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: item)
        } else if self.text == text {
            withAnimation(.easeOut(duration: 0.08)) { self.text = nil }
        }
    }
}

struct FastTooltipModifier: ViewModifier {
    let text: String
    @EnvironmentObject private var tooltip: TooltipModel
    @State private var frame: CGRect = .zero

    func body(content: Content) -> some View {
        content
            .background(GeometryReader { geo in
                Color.clear
                    .onAppear { frame = geo.frame(in: .named("root")) }
                    .onChange(of: geo.frame(in: .named("root"))) { _, newValue in frame = newValue }
            })
            .onHover { inside in
                tooltip.hover(text, rect: frame, inside: inside)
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
                    .position(x: placed.center.x - origin.x, y: placed.center.y - origin.y)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    .allowsHitTesting(false)
            }
        }
        .allowsHitTesting(false)
    }

    private func measure(_ text: String) -> CGSize {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11)]
        let size = (text as NSString).size(withAttributes: attrs)
        return CGSize(width: ceil(size.width) + 16, height: ceil(size.height) + 8)
    }
}
