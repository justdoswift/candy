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

/// Samples Candy's own process plus its descendants (kiwi serve).
///
/// The process tree comes from ps, but the numbers use the same kernel
/// counters Activity Monitor shows: memory is phys_footprint from
/// proc_pid_rusage (not RSS, which also counts shared/clean pages and reads
/// noticeably higher), and CPU is the delta of process CPU time over the
/// sampling interval (not ps lifetime average).
public enum ResourceSampler {
    public struct Usage: Sendable, Equatable {
        public let footprintBytes: Int64
        public let cpuTimeNs: UInt64
        public init(footprintBytes: Int64, cpuTimeNs: UInt64) {
            self.footprintBytes = footprintBytes
            self.cpuTimeNs = cpuTimeNs
        }
    }

    private struct PrevSample {
        let at: UInt64
        let cpuNs: [Int32: UInt64]
    }

    private static let stateLock = NSLock()
    nonisolated(unsafe) private static var prev: PrevSample?

    /// phys_footprint + cumulative CPU time for one pid, via libproc.
    public static func usage(of pid: Int32) -> Usage? {
        var info = rusage_info_v2()
        let rc = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        guard rc == 0 else { return nil }
        let ns = UInt64(info.ri_user_time) &+ UInt64(info.ri_system_time)
        return Usage(footprintBytes: Int64(info.ri_phys_footprint), cpuTimeNs: ns)
    }

    public static func sample(labels: [Int32: String] = [:]) async -> ResourceSnapshot {
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let output = await runPS()
        let procs = parseProcs(output)
        guard !procs.isEmpty else { return .empty }
        let now = DispatchTime.now().uptimeNanoseconds
        var usageMap: [Int32: Usage] = [:]
        for p in procs where p.pid == selfPID || isDescendant(p.pid, of: selfPID, in: procs) {
            if let u = usage(of: p.pid) { usageMap[p.pid] = u }
        }
        let cpuDelta = recordAndDelta(usage: usageMap, now: now)
        return build(procs: procs, selfPID: selfPID, usage: usageMap, cpuDelta: cpuDelta, labels: labels)
    }

    /// Stores this sample's cumulative CPU times and returns per-pid %CPU over
    /// the interval since the previous call.
    private static func recordAndDelta(usage: [Int32: Usage], now: UInt64) -> [Int32: Double] {
        stateLock.lock()
        let previous = prev
        var cpuNs: [Int32: UInt64] = [:]
        for (pid, u) in usage { cpuNs[pid] = u.cpuTimeNs }
        prev = PrevSample(at: now, cpuNs: cpuNs)
        stateLock.unlock()
        var out: [Int32: Double] = [:]
        if let previous, now > previous.at {
            let dt = Double(now - previous.at) / 1_000_000_000
            for (pid, u) in usage {
                guard let old = previous.cpuNs[pid], u.cpuTimeNs >= old else { continue }
                out[pid] = Double(u.cpuTimeNs - old) / 1_000_000_000 / dt * 100
            }
        }
        return out
    }

    private static func isDescendant(_ pid: Int32, of root: Int32, in procs: [Proc]) -> Bool {
        var parent: [Int32: Int32] = [:]
        for p in procs { parent[p.pid] = p.ppid }
        var cur = pid
        var n = 0
        while let pp = parent[cur], pp != cur, n < 64 {
            if pp == root { return true }
            cur = pp
            n += 1
        }
        return false
    }

    /// Builds the snapshot from the process table. usage switches memory to
    /// phys_footprint (Activity Monitor's memory column); without it RSS is
    /// used (kept for the pure parser test).
    static func build(procs: [Proc], selfPID: Int32, usage: [Int32: Usage], cpuDelta: [Int32: Double], labels: [Int32: String]) -> ResourceSnapshot {
        // uniquingKeysWith: a duplicated pid line (a pid recycled mid-sample, or
        // malformed ps output) must not trap.
        let byPID = Dictionary(procs.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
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
        func mem(_ p: Proc) -> Int64 {
            if let u = usage[p.pid] { return u.footprintBytes }
            return p.rssKB * 1024
        }
        func cpu(_ p: Proc) -> Double {
            if let c = cpuDelta[p.pid] { return c }
            return usage.isEmpty ? p.cpu : 0
        }
        let app = ResourceRow(
            id: "app-\(me.pid)",
            name: "Candy",
            role: "APP",
            pid: me.pid,
            memoryBytes: mem(me),
            cpuPercent: cpu(me)
        )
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
            g.mem += mem(p)
            g.cpu += cpu(p)
            groups[top] = g
        }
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

    private static func runPS() async -> String {
        await withCheckedContinuation { (cont: CheckedContinuation<String, Never>) in
            DispatchQueue.global(qos: .utility).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/bin/ps")
                p.arguments = ["-axo", "pid=,ppid=,rss=,pcpu=,comm="]
                let pipe = Pipe()
                p.standardOutput = pipe
                // ps writes errors to stderr; nobody reads it, so discard it
                // instead of risking a full-pipe block.
                p.standardError = FileHandle.nullDevice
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
        let byPID = Dictionary(procs.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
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
