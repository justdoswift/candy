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
    /// Request id this box is waiting for; responses with other ids (steer
    /// acknowledgements) must not finish it.
    private let expectedID: Int?

    init(expectedID: Int? = nil, onLine: (@Sendable (String) -> Void)? = nil) {
        self.expectedID = expectedID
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
        // Real kiwi emits compact JSON, but tolerate whitespace too.
        let isFinal = out.contains(where: { line in
            let isResponse = line.contains("\"type\":\"response\"") || line.range(of: #"\"type\"\s*:\s*\"response\""#, options: .regularExpression) != nil
            guard isResponse else { return false }
            guard let expectedID else { return true }
            guard let obj = Wire.parse(line) else { return false }
            return Wire.int(obj["id"]) == expectedID
        })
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

/// Owns the kiwi serve --stdio subprocess. The process stays alive across
/// requests (one request at a time) so startup and session switches do not pay
/// for a fresh spawn each time; it is restarted after a cancel or a crash.
public final class KiwiClient: @unchecked Sendable {
    public let binary: String
    public let env: [String: String]
    public let versionLabel: String
    public var cwd: String = ""
    // Request ids must be unique across ALL clients: a control request can be
    // sent on a reused session process, and duplicate ids made one response
    // satisfy two pending boxes (e.g. a list response completing session.load).
    nonisolated(unsafe) private static var nextRequestID: Int = 1
    private static let idLock = NSLock()
    private var process: Process?
    private var processCwd: String?
    private var inPipe: Pipe?
    private var outPipe: Pipe?
    private var readerBuffer = Data()
    private var currentBox: SendBox?
    private var readerClosed = false
    private var pendingOut: [Data] = []
    private var cancelFlag = false
    /// Ids of in-flight session.steer requests; their response lines are
    /// consumed here instead of reaching the running send's box.
    private var steerIDs: Set<Int> = []
    private let lock = NSLock()
    private let requestLock = NSLock()
    private let writeLock = NSLock()

    public init(binary: String, env: [String: String] = ProcessInfo.processInfo.environment, versionLabel: String? = nil) {
        self.binary = binary
        self.env = env
        self.versionLabel = versionLabel ?? KiwiClient.bundledVersion(binary: binary)
    }

    /// Reads the version stamped next to the binary at build time
    /// (.kiwi-version), falling back to a plain label for dev binaries.
    public static func bundledVersion(binary: String) -> String {
        let dir = (binary as NSString).deletingLastPathComponent
        if !dir.isEmpty {
            let file = (dir as NSString).appendingPathComponent(".kiwi-version")
            if let text = try? String(contentsOfFile: file, encoding: .utf8) {
                let v = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if v.lowercased().hasPrefix("kiwi") { return v }
                if !v.isEmpty { return "kiwi \(v)" }
            }
        }
        return "kiwi 0.0.9"
    }

    /// Terminates the process (used for short-lived control-plane clients).
    public func shutdown() {
        terminateProcess()
    }

    /// PID of the live kiwi process, if any.
    public var pid: Int32? {
        lock.lock(); defer { lock.unlock() }
        guard let p = process, p.isRunning else { return nil }
        return p.processIdentifier
    }

    deinit {
        if let p = process, p.isRunning { p.terminate() }
    }

    public func nextID() -> Int {
        KiwiClient.idLock.lock(); defer { KiwiClient.idLock.unlock() }
        let id = KiwiClient.nextRequestID
        KiwiClient.nextRequestID += 1
        return id
    }

    /// Writes one request line to the running process without waiting for the
    /// request lock, so a session.steer can be sent while session.send streams.
    public func steer(_ request: String) -> Bool {
        guard let obj = Wire.parse(request) else { return false }
        let id = Wire.int(obj["id"])
        guard id > 0 else { return false }
        lock.lock()
        guard let inP = inPipe, let p = process, p.isRunning else { lock.unlock(); return false }
        steerIDs.insert(id)
        lock.unlock()
        writeLock.lock()
        defer { writeLock.unlock() }
        do {
            try inP.fileHandleForWriting.write(contentsOf: Data((request + "\n").utf8))
        } catch {
            lock.lock(); steerIDs.remove(id); lock.unlock()
            return false
        }
        return true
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
        p.standardError = FileHandle.nullDevice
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
        let lines = await send(request, workdir: workdir.isEmpty ? nil : workdir)
        return lines.last ?? ""
    }

    /// Returns a running process for workdir, spawning one if needed.
    private func ensureProcess(workdir: String) -> Pipe? {
        lock.lock()
        if let p = process, p.isRunning, processCwd == workdir, let inP = inPipe {
            lock.unlock()
            return inP
        }
        let old = process
        process = nil
        inPipe = nil
        outPipe = nil
        processCwd = nil
        readerBuffer = Data()
        lock.unlock()
        if let old, old.isRunning {
            old.terminate()
            old.waitUntilExit()
        }
        let p = makeProcess(workdir: workdir)
        guard let outP = p.standardOutput as? Pipe,
              let inP = p.standardInput as? Pipe else { return nil }
        outP.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                self?.readerEOF()
                return
            }
            self?.readerData(chunk)
        }
        do {
            try p.run()
        } catch {
            outP.fileHandleForReading.readabilityHandler = nil
            return nil
        }
        lock.lock()
        process = p
        processCwd = workdir
        inPipe = inP
        outPipe = outP
        readerBuffer = Data()
        readerClosed = false
        pendingOut.removeAll()
        steerIDs.removeAll()
        lock.unlock()
        return inP
    }

    private func readerData(_ chunk: Data) {
        var out: [Data] = []
        lock.lock()
        readerBuffer.append(chunk)
        while let nl = readerBuffer.firstIndex(of: 10) {
            let line = readerBuffer.subdata(in: 0..<nl)
            readerBuffer.removeSubrange(0...nl)
            if !line.isEmpty { out.append(line) }
        }
        lock.unlock()
        for line in out {
            // Steer acknowledgements are routed here, never into the active send.
            if let text = String(data: line, encoding: .utf8),
               text.contains("\"type\":\"response\""), let obj = Wire.parse(text) {
                let rid = Wire.int(obj["id"])
                lock.lock()
                let isSteer = steerIDs.remove(rid) != nil
                let box = currentBox
                if !isSteer && box == nil {
                    var d = line; d.append(10); pendingOut.append(d); lock.unlock(); continue
                }
                lock.unlock()
                if isSteer { continue }
                guard let box else { continue }
                var d = line; d.append(10)
                box.feed(d)
                continue
            }
            lock.lock()
            let box = currentBox
            if box == nil {
                var d = line; d.append(10); pendingOut.append(d); lock.unlock(); continue
            }
            lock.unlock()
            guard let box else { continue }
            var d = line; d.append(10)
            box.feed(d)
        }
    }

    private func readerEOF() {
        lock.lock()
        let box = currentBox
        currentBox = nil
        process = nil
        inPipe = nil
        outPipe = nil
        processCwd = nil
        readerClosed = true
        steerIDs.removeAll()
        lock.unlock()
        box?.feed(nil)
    }

    private func terminateProcess() {
        lock.lock()
        let p = process
        process = nil
        inPipe = nil
        outPipe = nil
        processCwd = nil
        readerBuffer = Data()
        lock.unlock()
        guard let p else { return }
        let pid = p.processIdentifier
        if p.isRunning { p.terminate() }
        let deadline = Date().addingTimeInterval(1.5)
        while p.isRunning && Date() < deadline { usleep(50_000) }
        if p.isRunning {
            kill(pid, SIGKILL)
            let hard = Date().addingTimeInterval(1.0)
            while p.isRunning && Date() < hard { usleep(20_000) }
        }
        // Do not call waitUntilExit() here: it runs a nested run loop and can
        // block forever if the termination notification was already consumed
        // (observed hanging the test runner). Foundation reaps exited
        // processes on its own monitor queue.
    }

    private func runBlocking(request: String, workdir: String, timeout: TimeInterval, onLine: (@Sendable (String) -> Void)?) -> [String] {
        // One request at a time on the shared process.
        requestLock.lock()
        defer { requestLock.unlock() }
        lock.lock()
        cancelFlag = false
        lock.unlock()
        let rid = Wire.parse(request).map { Wire.int($0["id"]) }
        let box = SendBox(expectedID: rid, onLine: onLine)
        guard let inP = ensureProcess(workdir: workdir) else {
            return []
        }
        lock.lock()
        let alreadyClosed = readerClosed
        if !alreadyClosed { currentBox = box }
        let pending = pendingOut
        pendingOut.removeAll()
        lock.unlock()
        for d in pending { box.feed(d) }
        if alreadyClosed {
            // Process died before the request was sent; fail this request fast.
            terminateProcess()
            box.feed(nil)
            return box.drain()
        }
        do {
            try inP.fileHandleForWriting.write(contentsOf: Data((request + "\n").utf8))
        } catch {
            lock.lock()
            if currentBox === box { currentBox = nil }
            lock.unlock()
            terminateProcess()
            box.feed(nil)
            return box.drain()
        }
        let completed = box.wait(timeout: timeout)
        if !completed {
            lock.lock(); cancelFlag = true; lock.unlock()
        }
        lock.lock()
        if currentBox === box { currentBox = nil }
        let wasCancelled = cancelFlag
        let stillRunning = process?.isRunning ?? false
        lock.unlock()
        if wasCancelled || !stillRunning {
            terminateProcess()
        }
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
