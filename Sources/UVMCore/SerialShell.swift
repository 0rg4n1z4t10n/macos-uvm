import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Host side of vmm/recovery/shell.sh on a VM's serial console.
public final class SerialShell: @unchecked Sendable {
    public static let chunkSize = 760

    private let send: @Sendable (String) -> Void
    private let state = NSCondition()
    private var inbox: [String] = []
    private var listening = false
    private var ready = false
    private let operation = NSLock()
    private let idPrefix = String((0..<6).map { _ in "abcdefghijklmnopqrstuvwxyz".randomElement()! })
    private var counter = 0

    private static let replies = ["UVM-K ", "UVM-O ", "UVM-END ", "UVM-PONG ", "UVM-BEGIN "]

    /// `write` sends one line to the guest console (the caller adds nothing; you append "\n").
    public init(write: @escaping @Sendable (String) -> Void) {
        send = write
    }

    /// The owner calls this for every line read from the console, from any thread.
    public func feed(_ line: String) {
        guard line.contains("UVM-") else { return }
        state.lock()
        if line.contains("UVM-SHELL ready") || Self.replies.contains(where: { line.contains($0) }) {
            ready = true
        } else if line.contains("UVM-SHELL console closed") {
            ready = false
        }
        if listening { inbox.append(line) }
        state.broadcast()
        state.unlock()
    }

    public var isReady: Bool {
        state.lock()
        defer { state.unlock() }
        return ready
    }

    public func waitReady(timeout: TimeInterval) throws {
        let deadline = Date(timeIntervalSinceNow: timeout)
        try exclusive {
            var probe = Date(timeIntervalSinceNow: 3)
            while !isReady {
                let now = Date()
                guard now < deadline else {
                    throw UVMError("the VM's serial shell did not start within \(Int(timeout)) s (no \"UVM-SHELL ready\" on the console)",
                                   tag: "serial-shell")
                }
                if now >= probe {
                    send("UVMPING \(newID())")
                    probe = now.addingTimeInterval(3)
                }
                state.lock()
                if !ready { _ = state.wait(until: min(deadline, probe)) }
                state.unlock()
            }
        }
    }

    public func ping(timeout: TimeInterval) throws {
        let deadline = Date(timeIntervalSinceNow: timeout)
        try exclusive {
            let id = newID()
            var resend = Date()
            while true {
                if Date() >= resend {
                    send("UVMPING \(id)")
                    resend = Date(timeIntervalSinceNow: 3)
                }
                if let line = next(until: min(deadline, resend)) {
                    if Self.has(line, "UVM-PONG \(id)") { return }
                } else if Date() >= deadline {
                    throw UVMError("the VM's serial shell did not answer a ping within \(Int(timeout)) s", tag: "serial-shell")
                }
            }
        }
    }

    /// Runs a bash script in the guest; streams each output line (stdout and stderr are merged by shell.sh); returns the exit code (124 on timeout).
    public func run(_ script: Data, timeout: Int, output: (String) -> Void) throws -> Int32 {
        try run(script, timeout: timeout, grace: 30, output: output)
    }

    func run(_ script: Data, timeout: Int, grace: TimeInterval, output: (String) -> Void) throws -> Int32 {
        let timeout = max(1, timeout)
        return try exclusive {
            let id = newID()
            try upload(script, id: id)
            let started = Date()
            send("UVMRUN \(id) \(timeout)")
            let deadline = started.addingTimeInterval(Double(timeout) + grace)
            let marker = "UVM-O \(id)"
            while let line = next(until: deadline) {
                if let text = Self.after(line, marker + " ") {
                    output(text.hasSuffix("\r") ? String(text.dropLast()) : String(text))
                    continue
                }
                if line.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix(marker) {
                    output("")
                    continue
                }
                if let (rc, _) = Self.status(line, id) {
                    // shell.sh reports the signal status of a command it killed at the timeout, not 124.
                    if rc == 143 || rc == 137, Date().timeIntervalSince(started) >= Double(timeout) { return 124 }
                    return rc
                }
            }
            throw UVMError("the VM's serial shell stopped answering while running a command (no result within \(Int(Double(timeout) + grace)) s)",
                           tag: "serial-shell")
        }
    }

    public func put(_ data: Data, to guestPath: String) throws {
        let command = { (id: String) in "UVMPUT \(id) \(Data(guestPath.utf8).base64EncodedString())" }
        guard command("x").utf8.count + 24 < 1024 else { throw UVMError("guest path too long for the serial shell: \(guestPath)") }
        try exclusive {
            let id = newID()
            try upload(data, id: id)
            send(command(id))
            while let line = next(until: Date(timeIntervalSinceNow: 60)) {
                guard let (rc, rest) = Self.status(line, id) else { continue }
                guard rc == 0 else { throw UVMError("the VM's serial shell could not write \(guestPath) (rc=\(rc))") }
                if let written = rest.split(separator: " ").first.flatMap({ Int($0) }), written != data.count {
                    throw UVMError("the VM's serial shell wrote \(written) of \(data.count) bytes to \(guestPath)")
                }
                return
            }
            throw UVMError("the VM's serial shell did not confirm writing \(guestPath)", tag: "serial-shell")
        }
    }

    private func upload(_ data: Data, id: String) throws {
        let b64 = Array(data.base64EncodedString().utf8)
        var offset = 0
        var seq = 0
        repeat {
            let chunk = String(decoding: b64[offset ..< min(offset + Self.chunkSize, b64.count)], as: UTF8.self)
            try sendChunk("UVMX \(id) \(seq) \(chunk)", ack: "UVM-K \(id) \(seq)")
            offset += Self.chunkSize
            seq += 1
        } while offset < b64.count
    }

    private func sendChunk(_ line: String, ack: String) throws {
        for _ in 0..<3 {
            send(line)
            let deadline = Date(timeIntervalSinceNow: 10)
            while let reply = next(until: deadline) {
                if Self.has(reply, ack) { return }
            }
        }
        throw UVMError("no answer from the VM's serial shell (\"\(ack)\" missing after 3 tries)", tag: "serial-shell")
    }

    private func exclusive<T>(_ body: () throws -> T) rethrows -> T {
        operation.lock()
        state.lock()
        inbox.removeAll()
        listening = true
        state.unlock()
        defer {
            state.lock()
            listening = false
            inbox.removeAll()
            state.unlock()
            operation.unlock()
        }
        return try body()
    }

    private func newID() -> String {
        counter += 1
        return "\(idPrefix)\(counter)"
    }

    private func next(until deadline: Date) -> String? {
        state.lock()
        defer { state.unlock() }
        while inbox.isEmpty {
            if !state.wait(until: deadline), inbox.isEmpty { return nil }
        }
        return inbox.removeFirst()
    }

    static func has(_ line: String, _ token: String) -> Bool {
        var from = line.startIndex
        while let r = line.range(of: token, range: from ..< line.endIndex) {
            if r.upperBound == line.endIndex { return true }
            let c = line[r.upperBound]
            if !(c.isLetter || c.isNumber || c == "_") { return true }
            from = r.upperBound
        }
        return false
    }

    static func after(_ line: String, _ token: String) -> Substring? {
        line.range(of: token).map { line[$0.upperBound...] }
    }

    static func status(_ line: String, _ id: String) -> (Int32, Substring)? {
        guard let rest = after(line, "UVM-END \(id) rc=") else { return nil }
        let digits = rest.prefix(while: { $0.isASCII && $0.isNumber })
        guard let rc = Int32(digits) else { return nil }
        return (rc, rest[digits.endIndex...].drop(while: { $0 == " " }))
    }
}

public enum AgentBridge {
    static let commandTimeout = 7 * 24 * 3600

    /// Serves one agent connection (the uvm agent frame protocol) on `channel`, translated to shell.sh commands.
    public static func serve(_ channel: FrameChannel, shell: SerialShell, info: AgentProtocol.Info) {
        defer { _ = shutdown(channel.fd, Int32(SHUT_RDWR)) }
        guard let first = try? channel.receive(), first.type == .request,
              let request = try? first.decode(AgentProtocol.Request.self)
        else {
            fail(channel, "expected a request frame")
            return
        }
        do {
            switch request.op {
            case .ping:
                try shell.ping(timeout: 10)
                try channel.send(Frame.json(.response, info))
            case .shutdown:
                try channel.send(Frame(.response, Data("{}".utf8)))
                _ = try? shell.run(Data("sync; (halt -q || shutdown -h now) >/dev/null 2>&1 &\n".utf8),
                                   timeout: 10, grace: 5) { _ in }
            case .exec:
                let session = BridgeSession(channel: channel, shell: shell, request: request)
                if request.tty || request.argv.isEmpty {
                    try session.interactive()
                } else {
                    try session.command()
                }
            case .put, .get, .connect:
                fail(channel, "copying files needs the vsock agent; this VM was started through the serial shell")
            }
        } catch {
            fail(channel, (error as? UVMError)?.message ?? "\(error)")
        }
    }

    static func fail(_ channel: FrameChannel, _ message: String) {
        try? channel.send(Frame(.error, Data(message.utf8)))
    }

    static func quote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

private final class FrameQueue: @unchecked Sendable {
    enum Next { case frame(Frame), end, timeout }

    private let cond = NSCondition()
    private var frames: [Frame] = []
    private var ended = false

    init(_ channel: FrameChannel) {
        Thread.detachNewThread { [self] in
            while let frame = try? channel.receive() {
                cond.lock()
                frames.append(frame)
                cond.signal()
                cond.unlock()
            }
            cond.lock()
            ended = true
            cond.signal()
            cond.unlock()
        }
    }

    func next(until deadline: Date?) -> Next {
        cond.lock()
        defer { cond.unlock() }
        while frames.isEmpty {
            if ended { return .end }
            if let deadline {
                if !cond.wait(until: deadline), frames.isEmpty, !ended { return .timeout }
            } else {
                cond.wait()
            }
        }
        return .frame(frames.removeFirst())
    }
}

private final class BridgeSession {
    let channel: FrameChannel
    let shell: SerialShell
    let request: AgentProtocol.Request
    let frames: FrameQueue
    let mark = "uvm-mark-" + UUID().uuidString.lowercased()
    var cwd: String?

    init(channel: FrameChannel, shell: SerialShell, request: AgentProtocol.Request) {
        self.channel = channel
        self.shell = shell
        self.request = request
        frames = FrameQueue(channel)
        cwd = request.cwd
    }

    func command() throws {
        var stdin = Data()
        let deadline = Date(timeIntervalSinceNow: 0.25)
        collect: while true {
            switch frames.next(until: stdin.isEmpty ? deadline : nil) {
            case .frame(let f) where f.type == .stdin: stdin.append(f.payload)
            case .frame(let f) where f.type == .stdinClose: break collect
            case .frame: continue
            case .timeout: break collect
            case .end: return
            }
        }
        var stdinPath: String?
        if !stdin.isEmpty {
            let path = "/tmp/uvm-stdin-\(UUID().uuidString)"
            try shell.put(stdin, to: path)
            stdinPath = path
        }
        let status = try execute(request.argv.map(AgentBridge.quote).joined(separator: " "), stdinPath: stdinPath, ending: "\n")
        try channel.send(Frame.json(.exit, AgentProtocol.Exit(status: status)))
    }

    func interactive() throws {
        let tty = request.tty
        let ending = tty ? "\r\n" : "\n"
        var status: Int32 = 0
        var line: [UInt8] = []
        var echo: [UInt8] = []
        var lastCR = false
        var escape = 0

        func out(_ s: String) { out(Array(s.utf8)) }
        func out(_ bytes: [UInt8]) {
            guard !bytes.isEmpty else { return }
            try? channel.send(Frame(.stdout, Data(bytes)))
        }
        func flush() {
            out(echo)
            echo.removeAll()
        }
        func prompt() { if tty { out("# ") } }
        func finish() throws {
            flush()
            try channel.send(Frame.json(.exit, AgentProtocol.Exit(status: status)))
        }
        func submit() throws -> Bool {
            flush()
            var text = String(decoding: line, as: UTF8.self)
            line.removeAll()
            if text.hasSuffix("\r") { text.removeLast() }
            let words = text.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if words.first == "exit", words.count <= 2 {
                if words.count == 2, let code = Int32(words[1]) { status = code & 0xFF }
                return false
            }
            if !words.isEmpty { status = try execute(text, stdinPath: nil, ending: ending) }
            prompt()
            return true
        }

        prompt()
        while true {
            guard case .frame(let frame) = frames.next(until: nil) else { return }
            switch frame.type {
            case .stdinClose:
                if !line.isEmpty { _ = try submit() }
                return try finish()
            case .stdin: break
            default: continue
            }
            for byte in frame.payload {
                guard tty else {
                    if byte == 0x0A {
                        if try !submit() { return try finish() }
                    } else {
                        line.append(byte)
                    }
                    continue
                }
                if escape == 1 {
                    escape = byte == 0x5B || byte == 0x4F ? 2 : 0
                    continue
                }
                if escape == 2 {
                    if (0x40...0x7E).contains(byte) { escape = 0 }
                    continue
                }
                let afterCR = lastCR
                lastCR = byte == 0x0D
                switch byte {
                case 0x0A where afterCR:
                    continue
                case 0x0D, 0x0A:
                    echo += Array("\r\n".utf8)
                    if try !submit() { return try finish() }
                case 0x04 where line.isEmpty:
                    return try finish()
                case 0x03:
                    line.removeAll()
                    echo += Array("^C\r\n".utf8)
                    flush()
                    prompt()
                case 0x7F, 0x08:
                    guard !line.isEmpty else { continue }
                    while let last = line.popLast(), last & 0xC0 == 0x80 {}
                    echo += [0x08, 0x20, 0x08]
                case 0x15:
                    let count = String(decoding: line, as: UTF8.self).count
                    line.removeAll()
                    for _ in 0..<count { echo += [0x08, 0x20, 0x08] }
                case 0x1B:
                    escape = 1
                case 0x09, 0x20...:
                    line.append(byte)
                    echo.append(byte)
                default:
                    continue
                }
            }
            flush()
        }
    }

    private func execute(_ body: String, stdinPath: String?, ending: String) throws -> Int32 {
        var script = ""
        if let cwd { script += "cd -- \(AgentBridge.quote(cwd)) || exit 1\n" }
        for (key, value) in request.env.sorted(by: { $0.key < $1.key }) {
            script += "export \(AgentBridge.quote(key + "=" + value))\n"
        }
        if let stdinPath { script += "exec < \(AgentBridge.quote(stdinPath)) && rm -f \(AgentBridge.quote(stdinPath))\n" }
        script += body + "\n__uvm_rc=$?\nprintf '\\n%s %s\\n' \(AgentBridge.quote(mark)) \"$PWD\"\nexit $__uvm_rc\n"

        var heldEmpty = false
        let emit = { (text: String) in try? self.channel.send(Frame(.stdout, Data((text + ending).utf8))) }
        let status = try shell.run(Data(script.utf8), timeout: AgentBridge.commandTimeout) { text in
            if text.hasPrefix(mark + " ") {
                heldEmpty = false
                let dir = text.dropFirst(mark.count + 1)
                if !dir.isEmpty { cwd = String(dir) }
                return
            }
            if heldEmpty {
                emit("")
                heldEmpty = false
            }
            if text.isEmpty { heldEmpty = true } else { emit(text) }
        }
        if heldEmpty { emit("") }
        return status
    }
}
