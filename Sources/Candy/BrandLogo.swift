import SwiftUI
import AppKit

/// The Sweet brand mark (Gexi's icons/sweet.png) bundled with Candy.
enum BrandLogo {
    static let image: NSImage? = {
        guard let url = FontRegistrar.bundledResourceURL("sweet", "png") else { return nil }
        return NSImage(contentsOf: url)
    }()
    static let kiwiImage: NSImage? = {
        guard let url = FontRegistrar.bundledResourceURL("kiwi", "png") else { return nil }
        return NSImage(contentsOf: url)
    }()
}

/// The kiwi brand mark: a green kiwi cross-section (docs/kiwi-icon).
struct KiwiLogo: View {
    var size: CGFloat = 14

    var body: some View {
        if let img = BrandLogo.kiwiImage {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
        } else {
            SweetLogo(size: size)
        }
    }
}

struct SweetLogo: View {
    var size: CGFloat = 14

    var body: some View {
        if let img = BrandLogo.image {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.24).fill(Theme.ink)
                Image(systemName: "terminal.fill")
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(Theme.panel)
            }
            .frame(width: size, height: size)
        }
    }
}
