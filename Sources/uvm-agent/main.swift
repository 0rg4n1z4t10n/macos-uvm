// uvm-agent: runs inside the guest as a root LaunchDaemon and executes
// commands for the host over virtio-vsock (port 7070).
import CUVMShims
import Foundation
import UVMCore
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

let agentStartTime = Date().timeIntervalSince1970
setvbuf(stdout, nil, _IOLBF, 0)
signal(SIGPIPE, SIG_IGN)

func log(_ message: String) {
    let line = "\(ISO8601DateFormatter().string(from: Date())) uvm-agent: \(message)\n"
    FileHandle.standardError.write(Data(line.utf8))
}

var arguments = Array(CommandLine.arguments.dropFirst())
var port = AgentProtocol.port
var unixPath: String?
var tcpOnly = false
while !arguments.isEmpty {
    let arg = arguments.removeFirst()
    switch arg {
    case "--port":
        guard let v = arguments.first.flatMap(UInt32.init) else { log("--port needs a number"); exit(2) }
        port = v; arguments.removeFirst()
    case "--tcp":
        tcpOnly = true
    case "--unix":
        guard let v = arguments.first else { log("--unix needs a path"); exit(2) }
        unixPath = v; arguments.removeFirst()
    case "--version":
        print("uvm-agent protocol \(AgentProtocol.version)")
        exit(0)
    default:
        log("unknown argument \(arg)")
        exit(2)
    }
}

let listener: Int32
if let unixPath {
    do { listener = try UnixSocket.listen(path: unixPath) } catch { log("\(error)"); exit(1) }
    log("listening on \(unixPath)")
} else {
    // virtio-vsock on Virtualization.framework. Hypervisors without it (QEMU on
    // Intel, VMware, VirtualBox) reach the agent through a host-only TCP forward
    // instead, so fall back to TCP when the guest has no vsock.
    var fd: Int32 = -1
    if !tcpOnly {
        for attempt in 0..<20 {
            fd = uvm_vsock_listen(port, 16)
            if fd >= 0 { break }
            if errno == EAFNOSUPPORT || errno == EPROTONOSUPPORT { break }
            if attempt == 0 { log("vsock listen failed (\(String(cString: strerror(errno)))), retrying") }
            sleep(1)
        }
    }
    if fd >= 0 {
        log("listening on vsock port \(port)")
    } else {
        fd = uvm_tcp_listen(UInt16(port), 16)
        guard fd >= 0 else { log("cannot listen on vsock or TCP port \(port)"); exit(1) }
        log("no vsock; listening on TCP port \(port)")
    }
    listener = fd
}

struct Account {
    var uid: uid_t
    var gid: gid_t
    var name: String
    var home: String
    var shell: String
}

func lookupAccount(_ name: String) -> Account? {
    guard let pw = getpwnam(name) else { return nil }
    let shell = String(cString: pw.pointee.pw_shell)
    return Account(uid: pw.pointee.pw_uid, gid: pw.pointee.pw_gid, name: String(cString: pw.pointee.pw_name),
                   home: String(cString: pw.pointee.pw_dir), shell: shell.isEmpty ? "/bin/sh" : shell)
}

func resolveExecutable(_ name: String, path: String) -> String? {
    if name.contains("/") { return name }
    for dir in path.split(separator: ":") {
        let candidate = "\(dir)/\(name)"
        if access(candidate, X_OK) == 0 { return candidate }
    }
    return nil
}

func kernelBootTime() -> Double? {
    #if os(macOS)
    var tv = timeval()
    var size = MemoryLayout<timeval>.size
    guard sysctlbyname("kern.boottime", &tv, &size, nil, 0) == 0 else { return nil }
    return Double(tv.tv_sec) + Double(tv.tv_usec) / 1e6
    #else
    return nil
    #endif
}

func osVersion() -> String {
    #if os(macOS)
    let v = ProcessInfo.processInfo.operatingSystemVersion
    return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    #else
    return ProcessInfo.processInfo.operatingSystemVersionString
    #endif
}

func withCStrings<R>(_ strings: [String], _ body: ([UnsafeMutablePointer<CChar>?]) -> R) -> R {
    var pointers: [UnsafeMutablePointer<CChar>?] = strings.map { strdup($0) }
    pointers.append(nil)
    defer { for p in pointers { free(p) } }
    return body(pointers)
}

final class Session: @unchecked Sendable {
    let channel: FrameChannel

    init(fd: Int32) { channel = FrameChannel(fd: fd) }

    func fail(_ message: String) {
        try? channel.send(Frame(.error, Data(message.utf8)))
    }

    func run() {
        guard let first = try? channel.receive(), first.type == .request,
              let request = try? first.decode(AgentProtocol.Request.self)
        else { fail("expected a request frame"); return }
        switch request.op {
        case .ping:
            let info = AgentProtocol.Info(version: AgentProtocol.version, osVersion: osVersion(),
                                          hostname: ProcessInfo.processInfo.hostName,
                                          kernelBootTime: kernelBootTime(), agentStartTime: agentStartTime,
                                          features: ["connect"])
            if let frame = try? Frame.json(.response, info) { try? channel.send(frame) }
        case .shutdown:
            try? channel.send(Frame(.response, Data("{}".utf8)))
            log("shutdown requested by host")
            #if os(macOS)
            _ = withCStrings(["/sbin/shutdown", "-h", "now"]) { argv in
                var i: Int32 = 0, o: Int32 = 0, e: Int32 = 0
                return uvm_spawn("/sbin/shutdown", argv, environ, nil, uid_t.max, gid_t.max, nil, 0, 0, 0, &i, &o, &e)
            }
            #endif
        case .exec:
            exec(request)
        case .put:
            put(request)
        case .get:
            get(request)
        case .connect:
            connect(request)
        }
    }

    func put(_ request: AgentProtocol.Request) {
        guard let path = request.path, !path.isEmpty else { fail("put needs a path"); return }
        var account: Account?
        if let user = request.user {
            guard let found = lookupAccount(user) else { fail("no such user in guest: \(user)"); return }
            account = found
        }
        var temp = Array("\(path).uvm-XXXXXX".utf8CString)
        let fd = temp.withUnsafeMutableBufferPointer { mkstemp($0.baseAddress!) }
        guard fd >= 0 else { fail("cannot write \(path): \(String(cString: strerror(errno)))"); return }
        let tempPath = String(cString: temp)
        var failure: String?
        if fchmod(fd, mode_t(request.mode ?? 0o644)) != 0 { failure = String(cString: strerror(errno)) }
        if failure == nil, let account, fchown(fd, account.uid, account.gid) != 0 { failure = String(cString: strerror(errno)) }
        var total: UInt64 = 0
        var complete = false
        while failure == nil, let frame = try? channel.receive() {
            if frame.type == .stdin {
                do { try FD.writeAll(fd, frame.payload) } catch { failure = "\(error)"; break }
                total += UInt64(frame.payload.count)
            } else if frame.type == .stdinClose {
                complete = true
                break
            }
        }
        if close(fd) != 0, failure == nil { failure = String(cString: strerror(errno)) }
        if failure == nil, !complete { failure = "the host closed the connection" }
        if failure == nil, rename(tempPath, path) != 0 { failure = String(cString: strerror(errno)) }
        if let failure {
            unlink(tempPath)
            fail("cannot write \(path): \(failure)")
            return
        }
        if let frame = try? Frame.json(.response, AgentProtocol.PutResult(bytes: total)) { try? channel.send(frame) }
    }

    func get(_ request: AgentProtocol.Request) {
        guard let path = request.path, !path.isEmpty else { fail("get needs a path"); return }
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NOCTTY)
        var st = stat()
        guard fd >= 0, fstat(fd, &st) == 0 else { fail("cannot read \(path): \(String(cString: strerror(errno)))"); return }
        defer { close(fd) }
        guard (st.st_mode & S_IFMT) == S_IFREG else { fail("not a regular file: \(path)"); return }
        let info = AgentProtocol.FileInfo(size: UInt64(st.st_size), mode: UInt16(st.st_mode & 0o7777))
        guard let header = try? Frame.json(.response, info), (try? channel.send(header)) != nil else { return }
        do {
            while let data = try FD.read(fd, max: 1024 * 1024) { try channel.send(Frame(.stdout, data)) }
            try channel.send(Frame.json(.exit, AgentProtocol.Exit(status: 0)))
        } catch {
            fail("cannot read \(path): \(error)")
        }
    }

    /// The connection becomes that of a TCP port of this machine (docs/spec/agent-protocol.md).
    func connect(_ request: AgentProtocol.Request) {
        guard let port = request.port, port > 0 else { fail("connect needs a port from 1 to 65535"); return }
        let host = request.host ?? PublishedPort.localhost
        var fd = uvm_tcp_open(host, port, 0)
        if fd < 0, errno == ECONNREFUSED, request.host == nil {
            fd = uvm_tcp_open("::1", port, 0)
            if fd < 0 { errno = ECONNREFUSED }
        }
        guard fd >= 0 else {
            let why = errno
            fail(why == ECONNREFUSED ? "refused: nothing listens on port \(port)" + (request.host.map { " of \($0)" } ?? "")
                : "failed: \(host) port \(port): \(String(cString: strerror(why)))")
            return
        }
        guard (try? channel.send(Frame(.response, Data(#"{"connected":true}"#.utf8)))) != nil else { uvm_tcp_reset(fd); return }
        let first = channel.takeBuffered(), tunnel = fcntl(channel.fd, F_DUPFD_CLOEXEC, 0)
        guard tunnel >= 0 else { uvm_tcp_reset(fd); return }
        _ = first.withUnsafeBytes { uvm_relay(fd, tunnel, $0.baseAddress, first.count, 500) }
    }

    func exec(_ request: AgentProtocol.Request) {
        let userName = request.user ?? "root"
        guard let account = lookupAccount(userName) else { fail("no such user in guest: \(userName)"); return }
        let defaultPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        var env: [String: String] = [
            "HOME": account.home, "USER": account.name, "LOGNAME": account.name, "SHELL": account.shell,
            "PATH": defaultPath, "LANG": "en_US.UTF-8",
        ]
        if request.tty { env["TERM"] = "xterm-256color" }
        for (k, v) in request.env { env[k] = v }

        var argv = request.argv
        let path: String
        if argv.isEmpty {
            path = account.shell
            argv = ["-" + (account.shell as NSString).lastPathComponent]
        } else {
            guard let resolved = resolveExecutable(argv[0], path: env["PATH"] ?? defaultPath) else {
                fail("command not found: \(argv[0])")
                try? channel.send(Frame.json(.exit, AgentProtocol.Exit(status: 127)))
                return
            }
            path = resolved
        }
        let cwd = request.cwd ?? account.home
        let switchUser = getuid() == 0 && account.uid != 0
        var fdIn: Int32 = -1, fdOut: Int32 = -1, fdErr: Int32 = -1
        let envList = env.map { "\($0.key)=\($0.value)" }
        let pid: pid_t = withCStrings(argv) { cargv in
            withCStrings(envList) { cenv in
                cargv.withUnsafeBufferPointer { a in
                    cenv.withUnsafeBufferPointer { e in
                        uvm_spawn(path, a.baseAddress, e.baseAddress, cwd,
                                  switchUser ? account.uid : uid_t.max, switchUser ? account.gid : gid_t.max,
                                  switchUser ? account.name : nil,
                                  request.tty ? 1 : 0, request.rows, request.cols, &fdIn, &fdOut, &fdErr)
                    }
                }
            }
        }
        guard pid > 0 else {
            fail("cannot start \(path): \(String(cString: strerror(errno)))")
            try? channel.send(Frame.json(.exit, AgentProtocol.Exit(status: 126)))
            return
        }

        let outputDone = DispatchGroup()
        func pump(_ fd: Int32, _ type: AgentProtocol.FrameType) {
            outputDone.enter()
            Thread.detachNewThread { [channel] in
                while true {
                    guard let data = try? FD.read(fd, max: 64 * 1024) else { break }
                    if (try? channel.send(Frame(type, data))) == nil { break }
                }
                outputDone.leave()
            }
        }
        pump(fdOut, .stdout)
        if fdErr >= 0 { pump(fdErr, .stderr) }

        let stdinFD = fdIn
        let tty = request.tty
        Thread.detachNewThread { [channel] in
            var stdinOpen = true
            while true {
                guard let frame = try? channel.receive() else { break }
                switch frame.type {
                case .stdin:
                    if stdinOpen { try? FD.writeAll(stdinFD, frame.payload) }
                case .stdinClose:
                    if tty {
                        // Send EOF (^D) to the terminal instead of closing it.
                        try? FD.writeAll(stdinFD, Data([4]))
                    } else if stdinOpen {
                        close(stdinFD)
                        stdinOpen = false
                    }
                case .resize:
                    if tty, let r = try? frame.decode(AgentProtocol.Resize.self) {
                        _ = uvm_set_winsize(stdinFD, r.rows, r.cols)
                        kill(-pid, SIGWINCH)
                    }
                case .signal:
                    if let s = try? frame.decode(AgentProtocol.SignalMessage.self) {
                        // The child leads its own session; signal the whole group.
                        if kill(-pid, s.signal) != 0 { kill(pid, s.signal) }
                    }
                default:
                    break
                }
            }
            // Host went away: stop the command.
            kill(-pid, SIGHUP)
        }

        let status = uvm_wait_exit(pid)
        // Give the output a moment to drain; background children may hold the pipes open.
        _ = outputDone.wait(timeout: .now() + 5)
        try? channel.send(Frame.json(.exit, AgentProtocol.Exit(status: status)))
        channel.shutdownWrite()
        if !tty { close(fdOut); if fdErr >= 0 { close(fdErr) } } else { close(fdOut) }
    }
}

while true {
    let client = accept(listener, nil, nil)
    if client < 0 {
        if errno == EINTR { continue }
        log("accept failed: \(String(cString: strerror(errno)))")
        sleep(1)
        continue
    }
    _ = fcntl(client, F_SETFD, FD_CLOEXEC)
    Thread.detachNewThread {
        Session(fd: client).run()
    }
}
