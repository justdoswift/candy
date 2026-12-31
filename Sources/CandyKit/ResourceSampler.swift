import Foundation

public struct ResourceRow: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let role: String
    public let pid: Int32
    public let memoryBytes: Int64
    public let cpuPercent: Double
    /// Human label for this process (session title, or 控制 for the control plane).
    public let label: String

    public init(id: String, name: String, role: String, pid: Int32, memoryBytes: Int64, cpuPercent: Double, label: String = "") {
        self.id = id
        self.name = name
        self.role = role
        self.pid = pid
        self.memoryBytes = memoryBytes
        self.cpuPercent = cpuPercent
        self.label = label
    }
}

public struct ResourceSnapshot: Sendable, Equatable {
    public let totalMemoryBytes: Int64
    public let totalCPUPercent: Double
    public let rows: [ResourceRow]

    public init(totalMemoryBytes: Int64, totalCPUPercent: Double, rows: [ResourceRow]) {
        self.totalMemoryBytes = totalMemoryBytes
        self.totalCPUPercent = totalCPUPercent
        self.rows = rows
    }

    public static let empty = ResourceSnapshot(totalMemoryBytes: 0, totalCPUPercent: 0, rows: [])
}

/// Samples Candy's own process plus its descendants (kiwi serve) from `ps`.
public enum ResourceSampler {
    public static func sample(labels: [Int32: String] = [:]) async -> ResourceSnapshot {
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let output = await runPS()
        return parse(psOutput: output, selfPID: selfPID, labels: labels)
    }

    private static func runPS() async -> String {
        await withCheckedContinuation { (cont: CheckedContinuation<String, Never>) in
            DispatchQueue.global(qos: .utility).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/bin/ps")
                p.arguments = ["-axo", "pid=,ppid=,rss=,pcpu=,comm="]
                let pipe = Pipe()
                p.standardOutput = pipe
                p.standardError = Pipe()
                do { try p.run() } catch {
                    cont.resume(returning: "")
                    return
                }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                cont.resume(returning: String(data: data, encoding: .utf8) ?? "")
            }
        }
    }

    struct Proc {
        let pid: Int32
        let ppid: Int32
        let rssKB: Int64
        let cpu: Double
        let comm: String
    }

    static func parseProcs(_ output: String) -> [Proc] {
        var out: [Proc] = []
        for line in output.split(separator: "\n") {
            let parts = line.split(maxSplits: 4, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 5,
                  let pid = Int32(parts[0]),
                  let ppid = Int32(parts[1]),
                  let rss = Int64(parts[2]),
                  let cpu = Double(parts[3]) else { continue }
            let comm = String(parts[4])
            out.append(Proc(pid: pid, ppid: ppid, rssKB: rss, cpu: cpu, comm: comm))
        }
        return out
    }

    public static func parse(psOutput: String, selfPID: Int32, labels: [Int32: String] = [:]) -> ResourceSnapshot {
        let procs = parseProcs(psOutput)
        guard !procs.isEmpty else { return .empty }
        let byPID = Dictionary(uniqueKeysWithValues: procs.map { ($0.pid, $0) })
        var children: [Int32: [Int32]] = [:]
        for p in procs { children[p.ppid, default: []].append(p.pid) }
        guard let me = byPID[selfPID] else { return .empty }

        var visited: Set<Int32> = [selfPID]
        var queue: [Int32] = [selfPID]
        while !queue.isEmpty {
            let pid = queue.removeFirst()
            for child in children[pid] ?? [] where !visited.contains(child) {
                visited.insert(child)
                queue.append(child)
            }
        }

        let app = ResourceRow(
            id: "app-\(me.pid)",
            name: "Candy",
            role: "APP",
            pid: me.pid,
            memoryBytes: me.rssKB * 1024,
            cpuPercent: me.cpu
        )
        // Group descendants by their top-level ancestor (a direct child of Candy),
        // so kiwi's own helpers are summed into the kiwi row.
        var parent: [Int32: Int32] = [:]
        for p in procs { parent[p.pid] = p.ppid }
        func topChild(_ pid: Int32) -> Int32 {
            var cur = pid
            var guardCount = 0
            while let pp = parent[cur], pp != selfPID, pp != cur, guardCount < 64 {
                cur = pp
                guardCount += 1
            }
            return cur
        }
        var groups: [Int32: (name: String, pid: Int32, mem: Int64, cpu: Double)] = [:]
        for pid in visited where pid != selfPID {
            guard let p = byPID[pid] else { continue }
            let top = topChild(pid)
            guard let topProc = byPID[top] else { continue }
            let name = (topProc.comm as NSString).lastPathComponent
            var g = groups[top] ?? (name, top, 0, 0)
            g.mem += p.rssKB * 1024
            g.cpu += p.cpu
            groups[top] = g
        }
        // Only Candy itself and its kiwi runtime are accounted for; the
        // sampler's own `ps` probe and any other helpers are ignored.
        let childRows = groups.keys.sorted().compactMap { key -> ResourceRow? in
            guard let g = groups[key], g.name.lowercased() == "kiwi" else { return nil }
            return ResourceRow(
                id: "child-\(key)",
                name: g.name,
                role: "CLI",
                pid: g.pid,
                memoryBytes: g.mem,
                cpuPercent: g.cpu,
                label: labels[g.pid] ?? ""
            )
        }
        let rows = [app] + childRows
        return ResourceSnapshot(
            totalMemoryBytes: rows.reduce(0) { $0 + $1.memoryBytes },
            totalCPUPercent: rows.reduce(0) { $0 + $1.cpuPercent },
            rows: rows
        )
    }

    public static func formatBytes(_ bytes: Int64) -> String {
        let mb = Double(bytes) / (1024 * 1024)
        if mb >= 1024 {
            return String(format: "%.2f GB", mb / 1024)
        }
        if mb >= 100 {
            return String(format: "%.0f MB", mb)
        }
        if mb >= 1 {
            return String(format: "%.1f MB", mb)
        }
        let kb = Double(bytes) / 1024
        if kb >= 1 { return String(format: "%.0f KB", kb) }
        return "\(bytes) B"
    }

    public static func formatCPU(_ percent: Double) -> String {
        String(format: "%.1f%%", max(0, percent))
    }
}
