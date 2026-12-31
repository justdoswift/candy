import Foundation

/// Maps a model id to the bundled provider logo asset.
public enum ProviderLogo {
    public static func assetName(for modelID: String) -> String? {
        let lower = modelID.lowercased()
        let provider = lower.split(separator: "/").first.map(String.init) ?? lower
        if provider.hasPrefix("vercel") { return "provider-vercel" }
        if provider.hasPrefix("fireworks") { return "provider-fireworks" }
        if provider.hasPrefix("workbuddy") { return "provider-workbuddy" }
        if provider.hasPrefix("routerplus") { return "provider-routerplus" }
        if provider.hasPrefix("openkodo") { return "provider-openkodo" }
        if lower.contains("deepseek") { return "provider-deepseek" }
        return nil
    }

    /// Monochrome glyphs tinted with the current theme text color.
    public static func isTemplate(for modelID: String) -> Bool {
        let a = assetName(for: modelID) ?? ""
        return a == "provider-vercel" || a == "provider-fireworks"
    }

    public static func fallbackLetter(for modelID: String) -> String {
        let provider = modelID.split(separator: "/").first.map(String.init) ?? modelID
        return String(provider.prefix(1)).uppercased()
    }
}
