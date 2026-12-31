import Foundation

public enum KiwiLocator {
    /// Resolves the kiwi binary shipped inside a macOS .app bundle from the executable path.
    public static func bundledPath(executable: String) -> String {
        if executable.isEmpty { return "kiwi" }
        guard let slash = executable.lastIndex(of: "/") else { return "kiwi" }
        let dir = String(executable[..<slash])
        if dir.hasSuffix("/Contents/MacOS") {
            let contents = String(dir.dropLast("/MacOS".count))
            return contents + "/Resources/bin/kiwi"
        }
        return dir + "/kiwi"
    }

    public static func resolve(env: [String: String] = ProcessInfo.processInfo.environment, executable: String = CommandLine.arguments.first ?? "") -> String {
        if let b = env["KIWI_BIN"], !b.isEmpty { return b }
        if !executable.isEmpty {
            let p = bundledPath(executable: executable)
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return "kiwi"
    }
}

/// Collects parsed lines and lets the reader hand each one to a callback as it
/// arrives, so the UI can render streaming events immediately.
private final class SendBox: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    private var buffer = Data()
    private var finished = false
    private let done = DispatchSemaphore(value: 0)
    private let onLine: (@Sendable (String) -> Void)?

    init(onLine: (@Sendable (String) -> Void)? = nil) {
        self.onLine = onLine
    }

    func drain() -> [String] { lock.lock(); defer { lock.unlock() }; return lines }

    /// Consumes a chunk, emits complete lines (to the collector and callback),
    /// and signals completion when a final response arrives or EOF occurs.
    func feed(_ chunk: Data?) {
        lock.lock()
        if finished { lock.unlock(); return }
        if let chunk {
            buffer.append(chunk)
        } else {
            finished = true
            lock.unlock()
            done.signal()
            return
        }
        var out: [String] = []
        while let nl = buffer.firstIndex(of: 10) {
            let lineData = buffer.subdata(in: 0..<nl)
            buffer.removeSubrange(0...nl)
            if let s = String(data: lineData, encoding: .utf8), !s.isEmpty { out.append(s) }
        }
        let isFinal = out.contains(where: { $0.contains("\"type\":\"response\"") })
        if isFinal { finished = true }
        lines.append(contentsOf: out)
        lock.unlock()
        if let onLine {
            for line in out { onLine(line) }
        }
        if isFinal { done.signal() }
    }

    func wait(timeout: TimeInterval) -> Bool {
        done.wait(timeout: .now() + timeout) == .success
    }
}

/// Owns the kiwi serve --stdio subprocess: one request at a time, JSONL responses.
public final class KiwiClient: @unchecked Sendable {
    public let binary: String
    public let env: [String: String]
    public let versionLabel: String
    public var cwd: String = ""
    private var nextRequestID: Int = 1
    private var process: Process?
    private var cancelFlag = false
    private let lock = NSLock()

    public init(binary: String, env: [String: String] = ProcessInfo.processInfo.environment, versionLabel: String = "kiwi 0.0.8") {
        self.binary = binary
        self.env = env
        self.versionLabel = versionLabel
    }

    public func nextID() -> Int {
        lock.lock(); defer { lock.unlock() }
        let id = nextRequestID
        nextRequestID += 1
        return id
    }

    public func cancel() {
        lock.lock()
        cancelFlag = true
        let p = process
        lock.unlock()
        guard let p, p.isRunning else { return }
        p.terminate()
        // A kiwi stuck inside a long codemode script can ignore SIGTERM;
        // escalate so stop always takes effect promptly.
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.2) {
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
        }
    }

    private func makeProcess(workdir: String) -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: binary)
        p.arguments = ["serve", "--stdio"]
        if !workdir.isEmpty { p.currentDirectoryURL = URL(fileURLWithPath: workdir) }
        var e = env
        e["PATH"] = env["PATH"] ?? "/usr/local/bin:/usr/bin:/bin:/opt/homebrew/bin"
        p.environment = e
        p.standardOutput = Pipe()
        p.standardInput = Pipe()
        p.standardError = Pipe()
        return p
    }

    /// Sends one request and collects event lines up to the final response line (or cancellation/exit).
    public func send(_ request: String, workdir: String? = nil, timeout: TimeInterval = 1800) async -> [String] {
        await sendStreaming(request, workdir: workdir, timeout: timeout, onLine: nil)
    }

    /// Same as send, but hands every event line to onLine as soon as it is read.
    public func sendStreaming(_ request: String, workdir: String? = nil, timeout: TimeInterval = 1800, onLine: (@Sendable (String) -> Void)?) async -> [String] {
        let dir = workdir ?? cwd
        return await withCheckedContinuation { (cont: CheckedContinuation<[String], Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let lines = self.runBlocking(request: request, workdir: dir, timeout: timeout, onLine: onLine)
                cont.resume(returning: lines)
            }
        }
    }

    /// Convenience blocking call used for one-shot bootstrap queries.
    public func call(_ request: String, workdir: String = "") async -> String {
        let lines = await send(request, workdir: workdir)
        return lines.last ?? ""
    }

    private func runBlocking(request: String, workdir: String, timeout: TimeInterval, onLine: (@Sendable (String) -> Void)?) -> [String] {
        lock.lock()
        cancelFlag = false
        lock.unlock()
        let p = makeProcess(workdir: workdir)
        lock.lock()
        process = p
        lock.unlock()
        guard let outPipe = p.standardOutput as? Pipe,
              let inPipe = p.standardInput as? Pipe else { return [] }
        let box = SendBox(onLine: onLine)
        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                box.feed(nil)
                return
            }
            box.feed(chunk)
        }
        do {
            try p.run()
        } catch {
            outPipe.fileHandleForReading.readabilityHandler = nil
            lock.lock(); process = nil; lock.unlock()
            return []
        }
        do {
            try inPipe.fileHandleForWriting.write(contentsOf: Data((request + "\n").utf8))
        } catch {
            p.terminate()
            outPipe.fileHandleForReading.readabilityHandler = nil
            lock.lock(); process = nil; lock.unlock()
            return []
        }
        let completed = box.wait(timeout: timeout)
        if !completed {
            lock.lock(); cancelFlag = true; lock.unlock()
        }
        outPipe.fileHandleForReading.readabilityHandler = nil
        if p.isRunning { p.terminate() }
        let deadline = Date().addingTimeInterval(1.5)
        while p.isRunning && Date() < deadline { usleep(50_000) }
        if p.isRunning { kill(p.processIdentifier, SIGKILL) }
        p.waitUntilExit()
        lock.lock()
        let wasCancelled = cancelFlag
        process = nil
        lock.unlock()
        var collected = box.drain()
        if wasCancelled {
            let line = "{\"type\":\"cancelled\"}"
            collected.append(line)
            // Streaming callers (AppStore) consume onLine only; make sure the
            // synthetic cancelled event reaches them as well.
            onLine?(line)
        }
        return collected
    }
}
