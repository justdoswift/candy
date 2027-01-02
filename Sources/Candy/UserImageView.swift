import SwiftUI
import AppKit
import ImageIO

/// Downsampled image cache for transcript thumbnails and previews. Decoding
/// happens at the requested pixel size so a 4K screenshot never lands in the
/// transcript at full resolution.
enum UserImageCache {
    nonisolated(unsafe) private static let cache = NSCache<NSString, NSImage>()

    static func image(path: String, maxPixel: CGFloat) -> NSImage? {
        let key = "\(path)|\(Int(maxPixel))" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let resolved = path.hasPrefix("~/") ? (path as NSString).expandingTildeInPath : path
        guard FileManager.default.fileExists(atPath: resolved),
              let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: resolved) as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        cache.setObject(img, forKey: key)
        return img
    }
}

/// One attached image under a user message: a small thumbnail that opens a
/// larger preview when clicked. Missing files (pasted images pruned long ago)
/// fall back to a compact file chip.
struct UserImageThumbnail: View {
    let path: String
    @State private var preview = false

    private static let maxW: CGFloat = 220
    private static let maxH: CGFloat = 140

    var body: some View {
        if let img = UserImageCache.image(path: path, maxPixel: 480) {
            let size = fitSize(img.size)
            Button { preview = true } label: {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size.width, height: size.height)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Theme.hair, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .help("点击预览")
            .popover(isPresented: $preview, arrowEdge: .bottom) {
                UserImagePreview(path: path)
            }
        } else {
            HStack(spacing: 4) {
                Image(systemName: "photo")
                Text((path as NSString).lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .font(.system(size: 12))
            .foregroundStyle(Theme.muted)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 5).fill(Theme.hair.opacity(0.35)))
        }
    }

    private func fitSize(_ s: NSSize) -> NSSize {
        guard s.width > 0, s.height > 0 else { return NSSize(width: 120, height: 80) }
        let scale = min(Self.maxW / s.width, Self.maxH / s.height, 1)
        return NSSize(width: max(24, (s.width * scale).rounded()), height: max(24, (s.height * scale).rounded()))
    }
}

/// Popover preview of one attached image, scaled to fit the window.
struct UserImagePreview: View {
    let path: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let full = UserImageCache.image(path: path, maxPixel: 1600) {
                Image(nsImage: full)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 720, maxHeight: 520)
            } else {
                Text("图片文件已不存在")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
                    .padding(20)
            }
            Text((path as NSString).lastPathComponent)
                .font(.system(size: 11))
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(10)
        .background(Theme.bg)
    }
}
