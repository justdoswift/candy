import SwiftUI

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
                    .onAppear { frame = geo.frame(in: .global) }
                    .onChange(of: geo.frame(in: .global)) { _, newValue in frame = newValue }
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

/// Draws the hovered tooltip above all content, clamped inside the window.
struct TooltipOverlay: View {
    @EnvironmentObject private var tooltip: TooltipModel

    var body: some View {
        GeometryReader { geo in
            if let text = tooltip.text {
                let r = tooltip.rect
                let below = r.maxY + 22
                let y = below > geo.size.height - 16 ? r.minY - 18 : below
                let x = min(max(r.midX, 60), geo.size.width - 60)
                Text(text)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(hex: 0x17171A, alpha: 0.92)))
                    .fixedSize()
                    .position(x: x, y: y)
                    .allowsHitTesting(false)
            }
        }
        .allowsHitTesting(false)
    }
}
