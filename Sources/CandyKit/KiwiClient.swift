import Foundation
import Darwin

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
    let expectedID: Int?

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

    /// timeout <= 0 means "wait until a response or EOF" (no deadline).
    func wait(timeout: TimeInterval) -> Bool {
        if timeout <= 0 {
            done.wait()
            return true
        }
        return done.wait(timeout: .now() + timeout) == .success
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
    private var cancelFlag = false
    /// Ids of in-flight session.steer requests; their response lines are
    /// consumed here instead of reaching the running send's box.
    private var steerIDs: Set<Int> = []
    private let lock = NSLock()
    private let requestLock = NSLock()
    private let writeLock = NSLock()
    /// Persistent lifecycle trace. Always on: an unexpected interruption must
    /// leave evidence on disk (see KiwiTrace).
    public let trace: KiwiTrace
    /// Last protocol event type seen from kiwi, used to describe a stall.
    private var lastEventType = ""
    private var lastEventAt = Date()
    private var stderrTail = ""
    private var stderrPipe: Pipe?

    public init(binary: String, env: [String: String] = ProcessInfo.processInfo.environment, versionLabel: String? = nil) {
        self.binary = binary
        self.env = env
        self.versionLabel = versionLabel ?? KiwiClient.bundledVersion(binary: binary)
        self.trace = KiwiTrace(dir: KiwiTrace.defaultDir(env: env))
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
    /// The actual wait/kill runs off the calling thread: callers include the
    /// main actor, and a stuck kiwi must not freeze the UI for up to 2.5s.
    public func shutdown() {
        lock.lock()
        let p = process
        let box = currentBox
        let pendingID = box?.expectedID ?? -1
        currentBox = nil
        process = nil
        inPipe = nil
        outPipe = nil
        processCwd = nil
        readerBuffer = Data()
        lock.unlock()
        // Wake any in-flight request: its reader EOF is ignored now that the
        // pipe was detached, so it would otherwise wait for the full timeout.
        box?.feed(nil)
        guard let p else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.stopProcess(p, reason: "shutdown", pendingID: pendingID)
        }
    }

    /// PID of the live kiwi process, if any.
    /// Test hook: the stdin write fd of the running child, or -1.
    var stdinWriteFD: Int32 {
        lock.lock(); defer { lock.unlock() }
        return inPipe?.fileHandleForWriting.fileDescriptor ?? -1
    }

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
        let pendingID = currentBox?.expectedID ?? -1
        lock.unlock()
        guard let p, p.isRunning else { return }
        trace.emit("cancel_requested", ["kiwi_pid": Int(p.processIdentifier), "pending_id": pendingID])
        p.terminate()
        // A kiwi stuck inside a long codemode script can ignore SIGTERM;
        // escalate so stop always takes effect promptly. Only kill the exact
        // process we cancelled, and only while it is still the current one:
        // killing a stale PID after the process was reaped can hit an unrelated
        // process that reused the number.
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let stillCurrent = self.process === p && p.isRunning
            self.lock.unlock()
            guard stillCurrent else { return }
            self.trace.emit("terminate", ["kiwi_pid": Int(p.processIdentifier), "reason": "user_cancel_sigkill"])
            kill(p.processIdentifier, SIGKILL)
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
        // Never let a write to a dead child's stdin raise SIGPIPE: its default
        // action kills the whole app. With NOSIGPIPE the write throws EPIPE,
        // which steer()/runBlocking() already handle.
        if let inP = p.standardInput as? Pipe {
            _ = fcntl(inP.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        }
        // stderr used to go to /dev/null, which threw away panic/abort output
        // from a dying kiwi. Keep it and mirror it into the trace.
        let errP = Pipe()
        p.standardError = errP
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
            // Never waitUntilExit() here: it runs a nested run loop and can hang
            // forever (see terminateProcess). Poll + escalate instead.
            stopProcess(old, reason: "respawn_new_cwd")
        }
        let p = makeProcess(workdir: workdir)
        guard let outP = p.standardOutput as? Pipe,
              let inP = p.standardInput as? Pipe else { return nil }
        outP.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                self?.readerEOF(handle: handle)
                return
            }
            self?.readerData(chunk, from: handle)
        }
        do {
            try p.run()
        } catch {
            outP.fileHandleForReading.readabilityHandler = nil
            trace.emit("spawn_failed", ["binary": binary, "cwd": workdir, "error": String(describing: error)])
            return nil
        }
        if let errP = p.standardError as? Pipe {
            lock.lock()
            stderrPipe = errP
            stderrTail = ""
            lock.unlock()
            errP.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let chunk = handle.availableData
                if chunk.isEmpty { handle.readabilityHandler = nil; return }
                guard let self else { return }
                let text = String(decoding: chunk, as: UTF8.self)
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty { return }
                self.lock.lock()
                self.stderrTail = String((self.stderrTail + "\n" + trimmed).suffix(4000))
                self.lock.unlock()
                self.trace.emit("kiwi_stderr", ["text": String(trimmed.suffix(2000))])
            }
        }
        lock.lock()
        process = p
        processCwd = workdir
        inPipe = inP
        outPipe = outP
        readerBuffer = Data()
        readerClosed = false
        steerIDs.removeAll()
        lastEventType = ""
        lastEventAt = Date()
        lock.unlock()
        trace.emit("spawn", ["kiwi_pid": Int(p.processIdentifier), "binary": binary, "cwd": workdir, "version": versionLabel])
        return inP
    }

    private func readerData(_ chunk: Data, from handle: FileHandle) {
        var out: [Data] = []
        lock.lock()
        // A replaced process's pipe can still deliver a final chunk after the
        // new process is installed; never mix its bytes into the new buffer.
        guard outPipe?.fileHandleForReading === handle else { lock.unlock(); return }
        readerBuffer.append(chunk)
        while let nl = readerBuffer.firstIndex(of: 10) {
            let line = readerBuffer.subdata(in: 0..<nl)
            readerBuffer.removeSubrange(0...nl)
            if !line.isEmpty { out.append(line) }
        }
        lock.unlock()
        for line in out {
            if let text = String(data: line, encoding: .utf8), let obj = Wire.parse(text) {
                let ty = Wire.string(obj["type"])
                if !ty.isEmpty {
                    lock.lock()
                    lastEventType = ty
                    lastEventAt = Date()
                    lock.unlock()
                }
            }
            // Steer acknowledgements are routed here, never into the active send.
            if let text = String(data: line, encoding: .utf8),
               text.contains("\"type\":\"response\""), let obj = Wire.parse(text) {
                let rid = Wire.int(obj["id"])
                lock.lock()
                let isSteer = steerIDs.remove(rid) != nil
                let box = currentBox
                lock.unlock()
                if isSteer { continue }
                guard let box else { continue }
                var d = line; d.append(10)
                box.feed(d)
                continue
            }
            // Lines that arrive with no active request belong to no consumer:
            // buffering them would attribute a previous request's trailing
            // events to the next session. Drop them.
            lock.lock()
            let box = currentBox
            lock.unlock()
            guard let box else { continue }
            var d = line; d.append(10)
            box.feed(d)
        }
    }

    private func readerEOF(handle: FileHandle) {
        lock.lock()
        // EOF from a process that has already been replaced (respawn) must not
        // clear the new process's state or fail its in-flight request.
        guard outPipe?.fileHandleForReading === handle else { lock.unlock(); return }
        let box = currentBox
        let pendingID = box?.expectedID ?? -1
        let lastTy = lastEventType
        let tail = stderrTail
        let exitedPid = process?.processIdentifier ?? -1
        currentBox = nil
        process = nil
        inPipe = nil
        outPipe = nil
        processCwd = nil
        readerClosed = true
        steerIDs.removeAll()
        lock.unlock()
        trace.emit("eof", ["kiwi_pid": Int(exitedPid), "pending_id": pendingID, "last_event": lastTy, "stderr_tail": String(tail.suffix(2000))])
        box?.feed(nil)
    }

    private func terminateProcess(reason: String = "unspecified") {
        lock.lock()
        let p = process
        let pendingID = currentBox?.expectedID ?? -1
        process = nil
        inPipe = nil
        outPipe = nil
        processCwd = nil
        readerBuffer = Data()
        lock.unlock()
        guard let p else { return }
        stopProcess(p, reason: reason, pendingID: pendingID)
    }

    /// Terminate one process, escalating to SIGKILL if it ignores SIGTERM.
    /// Never calls waitUntilExit(): it runs a nested run loop and can block
    /// forever if the termination notification was already consumed (observed
    /// hanging the test runner). Foundation reaps exited processes on its own
    /// monitor queue. Holding `p` keeps its PID from being recycled while we
    /// poll isRunning, so the SIGKILL cannot hit an unrelated process.
    private func stopProcess(_ p: Process, reason: String, pendingID: Int = -1) {
        let pid = p.processIdentifier
        let wasRunning = p.isRunning
        if p.isRunning { p.terminate() }
        let deadline = Date().addingTimeInterval(1.5)
        while p.isRunning && Date() < deadline { usleep(50_000) }
        var escalated = false
        if p.isRunning {
            escalated = true
            kill(pid, SIGKILL)
            let hard = Date().addingTimeInterval(1.0)
            while p.isRunning && Date() < hard { usleep(20_000) }
        }
        trace.emit("terminate", ["kiwi_pid": Int(pid), "reason": reason, "pending_id": pendingID,
                                 "was_running": wasRunning, "sigkill": escalated])
    }

    private func runBlocking(request: String, workdir: String, timeout: TimeInterval, onLine: (@Sendable (String) -> Void)?) -> [String] {
        // One request at a time on the shared process.
        requestLock.lock()
        defer { requestLock.unlock() }
        let startedAt = Date()
        let reqObj = Wire.parse(request)
        let rid = reqObj.map { Wire.int($0["id"]) }
        let method = reqObj.flatMap { $0["method"] as? String } ?? ""
        // A cancel() that arrived after this request was dispatched but before
        // we got the lock must not be lost: honour it immediately instead of
        // resetting the flag and spawning a fresh process to run the request.
        lock.lock()
        let cancelledBeforeStart = cancelFlag
        cancelFlag = false
        lock.unlock()
        if cancelledBeforeStart {
            let line = "{\"type\":\"cancelled\"}"
            onLine?(line)
            trace.emit("request_end", ["id": rid ?? 0, "method": method, "outcome": "cancelled",
                                       "elapsed_s": 0, "lines": 1])
            return [line]
        }
        let box = SendBox(expectedID: rid, onLine: onLine)
        guard let inP = ensureProcess(workdir: workdir) else {
            trace.emit("request_no_process", ["id": rid ?? 0, "method": method, "timeout_s": timeout])
            return []
        }
        lock.lock()
        let alreadyClosed = readerClosed
        if !alreadyClosed { currentBox = box }
        lock.unlock()
        if alreadyClosed {
            // Process died before the request was sent; fail this request fast.
            terminateProcess()
            box.feed(nil)
            return box.drain()
        }
        // Same write lock as steer(): two concurrent writes to the pipe can
        // interleave and corrupt a JSONL protocol line.
        writeLock.lock()
        do {
            try inP.fileHandleForWriting.write(contentsOf: Data((request + "\n").utf8))
            writeLock.unlock()
        } catch {
            writeLock.unlock()
            lock.lock()
            if currentBox === box { currentBox = nil }
            lock.unlock()
            trace.emit("request_write_failed", ["id": rid ?? 0, "method": method, "error": String(describing: error)])
            terminateProcess(reason: "write_failed")
            box.feed(nil)
            return box.drain()
        }
        trace.emit("request_begin", ["id": rid ?? 0, "method": method, "timeout_s": timeout,
                                     "chars": request.count, "workdir": workdir])
        let completed = box.wait(timeout: timeout)
        lock.lock()
        if currentBox === box { currentBox = nil }
        let userCancelled = cancelFlag
        cancelFlag = false
        let stillRunning = process?.isRunning ?? false
        let lastTy = lastEventType
        let lastAt = lastEventAt
        lock.unlock()
        let elapsed = Date().timeIntervalSince(startedAt)
        let stalledFor = Date().timeIntervalSince(lastAt)
        var collected = box.drain()
        if !completed {
            // A deadline fired. This is NOT a user cancel: log it, say so to
            // the caller with an explicit event, and never let it look like a
            // normal stop.
            trace.emit("request_timeout", ["id": rid ?? 0, "method": method, "timeout_s": timeout,
                                           "elapsed_s": elapsed, "last_event": lastTy,
                                           "since_last_event_s": stalledFor, "lines": collected.count])
            terminateProcess(reason: "timeout")
            let line = Wire.encode(["type": "timeout", "id": rid ?? 0, "seconds": Int(timeout), "last_event": lastTy])
            collected.append(line)
            onLine?(line)
            trace.emit("request_end", ["id": rid ?? 0, "method": method, "outcome": "timeout",
                                       "elapsed_s": elapsed, "lines": collected.count])
            return collected
        }
        if userCancelled || !stillRunning {
            terminateProcess(reason: userCancelled ? "user_cancel" : "process_gone")
        }
        if userCancelled {
            let line = "{\"type\":\"cancelled\"}"
            collected.append(line)
            // Streaming callers (AppStore) consume onLine only; make sure the
            // synthetic cancelled event reaches them as well.
            onLine?(line)
            trace.emit("request_end", ["id": rid ?? 0, "method": method, "outcome": "cancelled",
                                       "elapsed_s": elapsed, "lines": collected.count])
        } else {
            trace.emit("request_end", ["id": rid ?? 0, "method": method,
                                       "outcome": stillRunning ? "response" : "eof",
                                       "elapsed_s": elapsed, "lines": collected.count])
        }
        return collected
    }
}
