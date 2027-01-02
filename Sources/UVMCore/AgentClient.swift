import CUVMShims
import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// The control socket of a running instance. The process that owns the VM
/// listens on it; each connection starts with one command line:
///   AGENT\n  -> "OK\n", then the connection is bridged to uvm-agent over vsock
///   STOP\n   -> graceful stop;  KILL\n -> force stop;  STATUS\n -> "running\n"
public enum ControlSocket {
    public static func path(for instanceDirectory: URL, name: String) throws -> String {
        let preferred = instanceDirectory.appendingPathComponent(BundleFile.control).path
        // sockaddr_un.sun_path is 104 bytes on macOS.
        if preferred.utf8.count < 100 { return preferred }
        return try RunFolder.ensure().appendingPathComponent("\(name).sock").path
    }

    public static func command(_ path: String, _ command: String) throws -> String {
        let fd = try UnixSocket.connect(path: path)
        defer { close(fd) }
        try FD.writeAll(fd, Data((command + "\n").utf8))
        return readLine(fd: fd) ?? ""
    }

    /// The VM's published ports, with the host ports that were chosen for 0.
    public static func publishedPorts(_ path: String) throws -> [PublishedPort] {
        let line = try command(path, "PORTS")
        guard line == "OK" || line.hasPrefix("OK ") else { throw UVMError("the backend doesn't say which ports it published: \(line)") }
        return try line.dropFirst(2).split(separator: " ").flatMap { try PublishedPort.parse(String($0)) }
    }

    /// Opens an agent connection through the control socket.
    public static func openAgent(_ path: String) throws -> FrameChannel {
        let fd = try UnixSocket.connect(path: path)
        do {
            try FD.writeAll(fd, Data("AGENT\n".utf8))
            guard let line = readLine(fd: fd) else { throw UVMError("instance closed the control connection") }
            guard line == "OK" else {
                throw UVMError(line.hasPrefix("ERR ") ? String(line.dropFirst(4)) : "agent unavailable: \(line)", tag: "agent-unavailable")
            }
        } catch {
            close(fd)
            throw error
        }
        return FrameChannel(fd: fd)
    }

    // MARK: The serving side, the same for every backend. Each one decides what its commands do.

    /// Takes connections while `alive` says so and hands each one's command line to `handle`, on a thread of its own. `handle` closes the connection.
    public static func serve(_ listener: Int32, while alive: @escaping () -> Bool = { true }, handle: @escaping (String, Int32) -> Void) {
        while alive() {
            let client = accept(listener, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                return
            }
            Thread.detachNewThread {
                guard let line = readLine(fd: client) else { close(client); return }
                handle(line.trimmingCharacters(in: .whitespaces), client)
            }
        }
    }

    public static func reply(_ fd: Int32, _ text: String) { try? FD.writeAll(fd, Data((text + "\n").utf8)) }

    /// A reply that ends the connection.
    public static func answer(_ fd: Int32, _ text: String) {
        reply(fd, text)
        close(fd)
    }

    /// Pumps bytes both ways between a client and the guest until both directions end. Closes the client; the guest's descriptor stays the caller's.
    public static func pump(_ client: Int32, _ guest: Int32) {
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            FD.pump(from: client, to: guest)
            shutdown(guest, Int32(SHUT_WR))
            done.signal()
        }
        FD.pump(from: guest, to: client)
        shutdown(client, Int32(SHUT_WR))
        done.wait()
        close(client)
    }
}

public enum AgentClient {
    /// Sends a ping and returns the guest's info.
    public static func ping(_ channel: FrameChannel) throws -> AgentProtocol.Info {
        try channel.send(Frame.json(.request, AgentProtocol.Request(op: .ping)))
        guard let reply = try channel.receive() else { throw UVMError("agent closed the connection") }
        if reply.type == .error { throw UVMError(String(decoding: reply.payload, as: UTF8.self)) }
        guard reply.type == .response else { throw UVMError("unexpected agent reply") }
        return try reply.decode(AgentProtocol.Info.self)
    }

    public static func shutdown(_ channel: FrameChannel) throws {
        try channel.send(Frame.json(.request, AgentProtocol.Request(op: .shutdown)))
        _ = try? channel.receive()
    }

    /// Runs sync(8) in the guest, so that a VM turned off afterwards keeps what it wrote; false without an answer within `seconds`.
    @discardableResult
    public static func sync(_ channel: FrameChannel, seconds: Int = 5) -> Bool {
        var tv = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(channel.fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        return (try? exec(channel, AgentProtocol.Request(op: .exec, argv: ["/bin/sync"], user: "root"),
                          io: .init(stdin: nil, stdout: { _ in }, stderr: { _ in }), stdinData: Data())) == 0
    }

    /// Writes a file in the guest from `source` (read until end of file). The file appears only once complete.
    @discardableResult
    public static func put(_ channel: FrameChannel, path: String, mode: UInt16 = 0o644, user: String? = nil,
                           from source: Int32) throws -> UInt64 {
        do {
            try channel.send(Frame.json(.request, AgentProtocol.Request(op: .put, user: user, path: path, mode: mode)))
            while let data = try FD.read(source, max: 1024 * 1024) {
                try channel.send(Frame(.stdin, data))
            }
            try channel.send(Frame(.stdinClose))
        } catch {
            if let reply = try? channel.receive(), reply.type == .error {
                throw UVMError(String(decoding: reply.payload, as: UTF8.self), tag: "agent")
            }
            throw error
        }
        guard let reply = try channel.receive() else { throw UVMError("agent closed the connection", tag: "agent") }
        if reply.type == .error { throw UVMError(String(decoding: reply.payload, as: UTF8.self), tag: "agent") }
        guard reply.type == .response else { throw UVMError("unexpected agent reply to put", tag: "agent") }
        return try reply.decode(AgentProtocol.PutResult.self).bytes
    }

    /// Reads a file from the guest, handing its contents to `sink` in order.
    @discardableResult
    public static func get(_ channel: FrameChannel, path: String, to sink: (Data) throws -> Void) throws -> AgentProtocol.FileInfo {
        try channel.send(Frame.json(.request, AgentProtocol.Request(op: .get, path: path)))
        guard let first = try channel.receive() else { throw UVMError("agent closed the connection", tag: "agent") }
        if first.type == .error { throw UVMError(String(decoding: first.payload, as: UTF8.self), tag: "agent") }
        guard first.type == .response else { throw UVMError("unexpected agent reply to get", tag: "agent") }
        let info = try first.decode(AgentProtocol.FileInfo.self)
        var received: UInt64 = 0
        while let frame = try channel.receive() {
            switch frame.type {
            case .stdout:
                received += UInt64(frame.payload.count)
                try sink(frame.payload)
            case .exit:
                guard received == info.size else {
                    throw UVMError("\(path) changed while it was read (\(received) of \(info.size) bytes)", tag: "agent")
                }
                return info
            case .error: throw UVMError(String(decoding: frame.payload, as: UTF8.self), tag: "agent")
            default: break
            }
        }
        throw UVMError("agent connection closed before \(path) was read", tag: "agent")
    }

    public struct IO {
        /// Where stdin comes from (nil = no stdin, closed immediately).
        public var stdin: Int32?
        /// Called with output chunks. Default writes to this process's stdout/stderr.
        public var stdout: (Data) -> Void
        public var stderr: (Data) -> Void

        public init(stdin: Int32? = nil,
                    stdout: @escaping (Data) -> Void = { try? FD.writeAll(1, $0) },
                    stderr: @escaping (Data) -> Void = { try? FD.writeAll(2, $0) }) {
            self.stdin = stdin
            self.stdout = stdout
            self.stderr = stderr
        }
    }

    /// Runs a command and returns its exit status. With `request.tty` and a
    /// terminal on stdin, the terminal is put in raw mode and resizes are forwarded.
    public static func exec(_ channel: FrameChannel, _ request: AgentProtocol.Request, io: IO = IO(),
                            stdinData: Data? = nil) throws -> Int32 {
        var request = request
        let interactiveTTY = request.tty && io.stdin != nil && isatty(io.stdin!) != 0
        if interactiveTTY {
            var rows: UInt16 = 24, cols: UInt16 = 80
            if uvm_get_winsize(io.stdin!, &rows, &cols) == 0, rows > 0 { request.rows = rows; request.cols = cols }
        }
        try channel.send(Frame.json(.request, request))

        var savedTerm = termios()
        var restoreTerm = false
        var signalSources: [DispatchSourceSignal] = []
        if interactiveTTY, tcgetattr(io.stdin!, &savedTerm) == 0 {
            var raw = savedTerm
            cfmakeraw(&raw)
            tcsetattr(io.stdin!, TCSANOW, &raw)
            restoreTerm = true
            signal(SIGWINCH, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: SIGWINCH, queue: .global())
            let fd = io.stdin!
            src.setEventHandler {
                var r: UInt16 = 0, c: UInt16 = 0
                if uvm_get_winsize(fd, &r, &c) == 0, let f = try? Frame.json(.resize, AgentProtocol.Resize(rows: r, cols: c)) {
                    try? channel.send(f)
                }
            }
            src.resume()
            signalSources.append(src)
        } else {
            // Forward Ctrl-C and termination to the guest command.
            for sig in [SIGINT, SIGTERM, SIGHUP] {
                signal(sig, SIG_IGN)
                let src = DispatchSource.makeSignalSource(signal: sig, queue: .global())
                src.setEventHandler {
                    if let f = try? Frame.json(.signal, AgentProtocol.SignalMessage(signal: sig)) { try? channel.send(f) }
                }
                src.resume()
                signalSources.append(src)
            }
        }
        defer {
            if restoreTerm { tcsetattr(io.stdin!, TCSANOW, &savedTerm) }
            for s in signalSources { s.cancel() }
            for sig in [SIGINT, SIGTERM, SIGHUP, SIGWINCH] { signal(sig, SIG_DFL) }
        }

        if let stdinData {
            var offset = 0
            while offset < stdinData.count {
                let end = min(offset + 1024 * 1024, stdinData.count)
                try channel.send(Frame(.stdin, stdinData.subdata(in: offset..<end)))
                offset = end
            }
            try channel.send(Frame(.stdinClose))
        } else if let input = io.stdin {
            Thread.detachNewThread {
                while let data = try? FD.read(input, max: 64 * 1024) {
                    if (try? channel.send(Frame(.stdin, data))) == nil { return }
                }
                try? channel.send(Frame(.stdinClose))
            }
        } else {
            try channel.send(Frame(.stdinClose))
        }

        while let frame = try channel.receive() {
            switch frame.type {
            case .stdout: io.stdout(frame.payload)
            case .stderr: io.stderr(frame.payload)
            case .exit: return try frame.decode(AgentProtocol.Exit.self).status
            case .error: throw UVMError(String(decoding: frame.payload, as: UTF8.self), tag: "agent")
            default: break
            }
        }
        throw UVMError("agent connection closed before the command finished", tag: "agent")
    }
}
