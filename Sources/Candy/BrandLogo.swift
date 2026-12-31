import SwiftUI
import AppKit
import CandyKit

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
    nonisolated(unsafe) private static var providerCache: [String: NSImage] = [:]
    static func providerImage(_ name: String) -> NSImage? {
        if let img = providerCache[name] { return img }
        guard let url = FontRegistrar.bundledResourceURL(name, "png"), let img = NSImage(contentsOf: url) else { return nil }
        providerCache[name] = img
        return img
    }
}

/// Provider/model logo shown in front of model rows (falls back to a letter badge).
struct ProviderLogoView: View {
    let modelID: String
    var size: CGFloat = 16

    var body: some View {
        if let name = ProviderLogo.assetName(for: modelID), let img = BrandLogo.providerImage(name) {
            if ProviderLogo.isTemplate(for: modelID) {
                Image(nsImage: img)
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size - 2, height: size - 2)
                    .foregroundStyle(Theme.ink2)
                    .frame(width: size, height: size)
            } else {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.hair, lineWidth: 0.5))
            }
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 4).fill(Theme.ink.opacity(0.10))
                Text(ProviderLogo.fallbackLetter(for: modelID))
                    .font(.system(size: size * 0.55, weight: .semibold))
                    .foregroundStyle(Theme.ink2)
            }
            .frame(width: size, height: size)
        }
    }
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
