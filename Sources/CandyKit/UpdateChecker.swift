import Foundation

public struct UpdateInfo: Sendable, Equatable {
    public let version: String
    public let downloadURL: URL
    public let notes: String
    public let assetName: String

    public init(version: String, downloadURL: URL, notes: String = "", assetName: String = "") {
        self.version = version
        self.downloadURL = downloadURL
        self.notes = notes
        self.assetName = assetName
    }
}

public enum UpdateStatus: Equatable, Sendable {
    case idle
    case checking
    case upToDate
    case downloading(UpdateInfo)
    case ready(UpdateInfo, URL)
    case failed(String)
}

public enum UpdateError: LocalizedError {
    case badResponse(Int)
    case badPayload
    case noAsset
    case noAppInArchive
    case commandFailed(String)

    public var errorDescription: String? {
        switch self {
        case .badResponse(let code): return "更新源返回 HTTP \(code)"
        case .badPayload: return "更新源返回格式无法解析"
        case .noAsset: return "发布中没有可下载的安装包"
        case .noAppInArchive: return "下载的压缩包中找不到 Candy.app"
        case .commandFailed(let msg): return msg
        }
    }
}

public enum UpdateChecker {
    /// Default feed: the latest GitHub release of justdoswift/candy.
    /// Override with CANDY_UPDATE_FEED pointing at a manifest or release JSON.
    public static let defaultFeed = "https://api.github.com/repos/justdoswift/candy/releases/latest"

    public static func normalize(_ v: String) -> [Int] {
        var s = v.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        s = s.components(separatedBy: CharacterSet(charactersIn: "-+")).first ?? s
        let parts = s.split(separator: ".").map { Int($0) ?? 0 }
        var out = Array(parts.prefix(3))
        while out.count < 3 { out.append(0) }
        return out
    }

    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = normalize(candidate), b = normalize(current)
        for i in 0..<3 {
            if a[i] != b[i] { return a[i] > b[i] }
        }
        return false
    }

    /// Parses either a GitHub release object (tag_name + assets) or a simple
    /// manifest ({ version, url, notes }).
    public static func parse(data: Data) throws -> UpdateInfo? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw UpdateError.badPayload
        }
        if let tag = obj["tag_name"] as? String {
            var version = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            if version.hasPrefix("v") || version.hasPrefix("V") { version.removeFirst() }
            let assets = (obj["assets"] as? [[String: Any]]) ?? []
            let notes = (obj["body"] as? String) ?? ""
            // Prefer a zip (ditto archive of Candy.app); fall back to dmg.
            let picked = assets.first { (($0["name"] as? String) ?? "").lowercased().hasSuffix(".zip") }
                ?? assets.first { (($0["name"] as? String) ?? "").lowercased().hasSuffix(".dmg") }
            guard let asset = picked,
                  let urlStr = asset["browser_download_url"] as? String,
                  let url = URL(string: urlStr) else { throw UpdateError.noAsset }
            let name = (asset["name"] as? String) ?? url.lastPathComponent
            return UpdateInfo(version: version, downloadURL: url, notes: notes, assetName: name)
        }
        if let version = obj["version"] as? String,
           let urlStr = obj["url"] as? String,
           let url = URL(string: urlStr) {
            let rawVersion = version.hasPrefix("v") || version.hasPrefix("V") ? String(version.dropFirst()) : version
            return UpdateInfo(version: rawVersion, downloadURL: url, notes: (obj["notes"] as? String) ?? "", assetName: url.lastPathComponent)
        }
        throw UpdateError.badPayload
    }

    /// Returns an UpdateInfo only when the feed's version is newer than current.
    public static func check(currentVersion: String, feed: URL? = nil,
                             env: [String: String] = ProcessInfo.processInfo.environment) async throws -> UpdateInfo? {
        let url = feed ?? env["CANDY_UPDATE_FEED"].flatMap { URL(string: $0) } ?? URL(string: defaultFeed)!
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("Candy/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw UpdateError.badResponse(code) }
        guard let info = try parse(data: data) else { return nil }
        return isNewer(info.version, than: currentVersion) ? info : nil
    }

    public static func download(_ info: UpdateInfo) async throws -> URL {
        let (tmp, resp) = try await URLSession.shared.download(from: info.downloadURL)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw UpdateError.badResponse(code) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("candy-update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let name = safeAssetName(info.assetName) else { throw UpdateError.badPayload }
        let dest = dir.appendingPathComponent(name)
        try FileManager.default.moveItem(at: tmp, to: dest)
        return dest
    }

    /// assetName comes from the remote feed: reduce it to a plain file name so
    /// it can never escape the per-update temp directory (../ or an absolute
    /// path). Returns nil for names that are empty or only dots.
    public static func safeAssetName(_ raw: String) -> String? {
        let base = ((raw.isEmpty ? "update.zip" : raw) as NSString).lastPathComponent
        guard !base.isEmpty, base != ".", base != "..", !base.contains("/") else { return nil }
        return base
    }

    /// Extracts a downloaded zip with ditto and returns the Candy.app inside.
    public static func extractApp(from archive: URL) async throws -> URL {
        let dir = archive.deletingLastPathComponent().appendingPathComponent("extracted", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try await runProcess("/usr/bin/ditto", ["-x", "-k", archive.path, dir.path])
        if let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            if let app = items.first(where: { $0.pathExtension == "app" }) { return app }
        }
        throw UpdateError.noAppInArchive
    }

    /// Single-quotes a value for POSIX sh so paths containing quotes, `$`,
    /// backticks or spaces cannot break or inject into the replacement script.
    public static func shellSingleQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Writes a helper script that waits for this process to exit, swaps the
    /// app bundle at target with newApp, and reopens it.
    ///
    /// The new bundle is fully copied to a staging path first; the old bundle
    /// is only moved aside once that succeeded, so a failed copy (disk full,
    /// permission denied) leaves the installed app untouched and reopened.
    public static func replacementScript(newApp: URL, target: URL) -> String {
        let src = shellSingleQuote(newApp.path)
        let dst = shellSingleQuote(target.path)
        return """
        #!/bin/sh
        trap 'rm -f "$0"' EXIT
        PID=\(ProcessInfo.processInfo.processIdentifier)
        while kill -0 "$PID" 2>/dev/null; do sleep 0.2; done
        SRC=\(src)
        DST=\(dst)
        STAGE="$DST.candy-update.$$"
        BACKUP="$DST.candy-update-old.$$"
        rm -rf "$STAGE" "$BACKUP"
        if ! /usr/bin/ditto "$SRC" "$STAGE"; then
          rm -rf "$STAGE"
          /usr/bin/open "$DST"
          exit 1
        fi
        /usr/bin/xattr -cr "$STAGE" 2>/dev/null || true
        if [ -e "$DST" ]; then
          if ! mv "$DST" "$BACKUP"; then
            rm -rf "$STAGE"
            /usr/bin/open "$DST"
            exit 1
          fi
        fi
        if mv "$STAGE" "$DST"; then
          rm -rf "$BACKUP"
          /usr/bin/open "$DST"
        else
          if [ -e "$BACKUP" ]; then mv "$BACKUP" "$DST"; fi
          rm -rf "$STAGE"
          /usr/bin/open "$DST"
          exit 1
        fi
        """
    }

    public static func installAndRelaunch(newApp: URL, target: URL) throws {
        let script = replacementScript(newApp: newApp, target: target)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("candy-update-\(UUID().uuidString).sh")
        try script.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = [file.path]
        try p.run()
    }

    private static func runProcess(_ path: String, _ args: [String]) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: path)
                p.arguments = args
                let err = Pipe()
                p.standardError = err
                // Discard stdout: an unread pipe blocks the child once it fills
                // the 64KB kernel buffer, and ditto can emit a lot of progress.
                p.standardOutput = FileHandle.nullDevice
                do { try p.run() } catch {
                    cont.resume(throwing: error)
                    return
                }
                // Read stderr to EOF before waiting for exit: reading it only
                // after waitUntilExit deadlocks when the child fills the pipe.
                let data = err.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                if p.terminationStatus != 0 {
                    let msg = String(data: data, encoding: .utf8) ?? ""
                    cont.resume(throwing: UpdateError.commandFailed(msg.isEmpty ? "\(path) failed" : msg))
                } else {
                    cont.resume()
                }
            }
        }
    }
}
