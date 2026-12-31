import SwiftUI

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        let r = Double((hex >> 16) & 0xFF) / 255
        let g = Double((hex >> 8) & 0xFF) / 255
        let b = Double(hex & 0xFF) / 255
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

enum Theme {
    static let ink = Color(hex: 0x1F1E1C)
    static let ink2 = Color(hex: 0x56544F)
    static let muted = Color(hex: 0x73706A)
    static let placeholder = Color(hex: 0x6E6B64)
    static let hair = Color(red: 100/255, green: 96/255, blue: 88/255, opacity: 34/255)
    static let accent = Color(hex: 0x7A6A52)
    static let accentHover = Color(hex: 0x8C7B61)
    static let run = Color(hex: 0x46688A)
    static let warn = Color(hex: 0x7A6A52)
    static let err = Color(hex: 0xA24E3E)

    static let bg = Color(hex: 0xFAF9F6)
    static let panel = Color(hex: 0xF7F5F0)
    static let white = Color.white

    static let mono = Font.system(size: 13, design: .monospaced)
    static let sans = Font.system(size: 13)
}
