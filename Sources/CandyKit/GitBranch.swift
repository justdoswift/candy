import Foundation

/// Reads the current git branch for a working directory without spawning git.
public enum GitBranch {
    public static func current(cwd: String) -> String {
        guard !cwd.isEmpty else { return "" }
        let fm = FileManager.default
        let dotGit = (cwd as NSString).appendingPathComponent(".git")
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dotGit, isDirectory: &isDir) else { return "" }
        var headPath = (dotGit as NSString).appendingPathComponent("HEAD")
        if !isDir.boolValue {
            // Worktree or submodule: .git is a file pointing at the real gitdir.
            guard let content = try? String(contentsOfFile: dotGit, encoding: .utf8) else { return "" }
            let line = content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("gitdir:") else { return "" }
            let dir = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
            guard !dir.isEmpty else { return "" }
            let resolved = dir.hasPrefix("/") ? dir : (cwd as NSString).appendingPathComponent(dir)
            headPath = (resolved as NSString).appendingPathComponent("HEAD")
        }
        guard let head = try? String(contentsOfFile: headPath, encoding: .utf8) else { return "" }
        let text = head.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("ref:") {
            let ref = text.dropFirst(4).trimmingCharacters(in: .whitespaces)
            if ref.hasPrefix("refs/heads/") { return String(ref.dropFirst("refs/heads/".count)) }
            return ref
        }
        // Detached HEAD: short commit hash.
        return String(text.prefix(7))
    }
}
