import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Options for starting a VM, whatever runs it.
public struct LaunchOptions: Sendable {
    public var shares: [Share] = []
    public var graphics = false
    public var recovery = false
    /// Unix socket the backend serves (see ControlSocket for the protocol).
    public var controlPath: String
    /// Where the backend's own output goes.
    public var logPath: String?

    public init(controlPath: String) { self.controlPath = controlPath }
}

/// A running VM. uvm talks to every backend through this; the in-process
/// Virtualization.framework backend and external backends (QEMU, VMware,
/// VirtualBox, uvm-vmm) all provide it.
@MainActor
public protocol VMHandle: AnyObject {
    var controlPath: String { get }
    var stopped: Bool { get }
    var stopError: Error? { get }
    func waitUntilStopped() async
    /// Clean shutdown (agent, then the virtual power button), forced off after `timeout`.
    func stop(timeout: TimeInterval, force: Bool) async
    func waitForAgent(timeout: TimeInterval) async throws -> AgentProtocol.Info
    func connectAgent() async throws -> FrameChannel
    /// Copies the disk while the guest is synced and paused (no memory state).
    func snapshotDisk(to directory: URL) async throws
}

@MainActor
public protocol VMBackend {
    /// "vz", "qemu", "vmware", "virtualbox", "parallels", "vmm".
    var name: String { get }
    /// Guest architectures it runs on this host.
    var architectures: [String] { get }
    /// nil when usable here, else why not.
    func unavailableReason() -> String?
    func launch(bundle: VMBundle, config: VMConfig, options: LaunchOptions) async throws -> VMHandle
}

/// A backend that is a separate program. Contract (also what uvm-vmm implements):
///
///     <program> run --bundle DIR --control SOCKET [--share TAG=PATH[:ro]]... [--graphics] [--recovery]
///
/// - DIR holds config.json, disk.img, nvram.bin and any backend files (firmware/).
/// - The program boots the VM, then listens on SOCKET and serves one command
///   line per connection: STATUS -> "running"; STOP -> "OK", clean shutdown;
///   KILL -> "OK", power off; PAUSE / RESUME -> "OK" or "ERR msg";
///   AGENT -> "OK" then the connection is a byte pipe to uvm-agent in the guest.
/// - It exits when the VM stops: 0 after a clean stop, 75 when the host's VM
///   limit is reached, anything else on error (message on stderr).
public final class ExternalBackend: VMBackend {
    public let name: String
    public let program: URL
    public let architectures: [String]
    public let extraArguments: [String]
    /// Overrides the default check (that the program exists).
    public var availability: (() -> String?)?

    public init(name: String, program: URL, architectures: [String], extraArguments: [String] = []) {
        self.name = name
        self.program = program
        self.architectures = architectures
        self.extraArguments = extraArguments
    }

    public func unavailableReason() -> String? {
        if let availability { return availability() }
        return FileManager.default.isExecutableFile(atPath: program.path) ? nil : "\(program.path) is not installed"
    }

    public func launch(bundle: VMBundle, config: VMConfig, options: LaunchOptions) async throws -> VMHandle {
        var args = extraArguments + ["run", "--bundle", bundle.url.path, "--control", options.controlPath]
        for s in options.shares { args += ["--share", "\(s.tag)=\(s.hostPath)\(s.readOnly ? ":ro" : "")"] }
        if options.graphics { args.append("--graphics") }
        if options.recovery { args.append("--recovery") }
        let p = Process()
        p.executableURL = program
        p.arguments = args
        if let log = options.logPath {
            FileManager.default.createFile(atPath: log, contents: nil)
            let h = try FileHandle(forWritingTo: URL(fileURLWithPath: log))
            h.seekToEndOfFile()
            p.standardOutput = h
            p.standardError = h
        }
        let handle = ExternalHandle(process: p, controlPath: options.controlPath, logPath: options.logPath)
        p.terminationHandler = { proc in
            let status = proc.terminationStatus
            Task { @MainActor in handle.exited(status) }
        }
        try p.run()
        // Wait for the control socket (the VM is up once it answers).
        let deadline = Date().addingTimeInterval(120)
        while Date() < deadline {
            if handle.stopped {
                throw handle.stopError ?? UVMError("\(name) backend exited before the VM started")
            }
            if (try? ControlSocket.command(options.controlPath, "STATUS")) == "running" { return handle }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        p.terminate()
        throw UVMError("\(name) backend did not start the VM")
    }
}

@MainActor
public final class ExternalHandle: VMHandle {
    let process: Process
    public let controlPath: String
    let logPath: String?
    public private(set) var stopped = false
    public private(set) var stopError: Error?
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(process: Process, controlPath: String, logPath: String?) {
        self.process = process
        self.controlPath = controlPath
        self.logPath = logPath
    }

    func exited(_ status: Int32) {
        guard !stopped else { return }
        stopped = true
        switch status {
        case 0: stopError = nil
        case ExitCode.vmLimitReached.rawValue: stopError = UVMError.vmLimit("this Mac is already running the maximum number of macOS VMs")
        default:
            var detail = ""
            if let logPath, let text = try? String(contentsOfFile: logPath, encoding: .utf8) {
                detail = ": " + (text.split(separator: "\n").last.map(String.init) ?? "")
            }
            stopError = UVMError("VM backend exited with status \(status)\(detail)")
        }
        let w = waiters
        waiters.removeAll()
        for c in w { c.resume() }
    }

    public func waitUntilStopped() async {
        if stopped { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    public func stop(timeout: TimeInterval, force: Bool) async {
        if stopped { return }
        _ = try? ControlSocket.command(controlPath, force ? "KILL" : "STOP")
        let deadline = Date().addingTimeInterval(force ? 15 : timeout)
        while !stopped, Date() < deadline { try? await Task.sleep(nanoseconds: 200_000_000) }
        if !stopped {
            _ = try? ControlSocket.command(controlPath, "KILL")
            let hard = Date().addingTimeInterval(10)
            while !stopped, Date() < hard { try? await Task.sleep(nanoseconds: 200_000_000) }
        }
        if !stopped { kill(process.processIdentifier, SIGKILL) }
    }

    public func connectAgent() async throws -> FrameChannel {
        let path = controlPath
        return try await Task.detached { try ControlSocket.openAgent(path) }.value
    }

    public func waitForAgent(timeout: TimeInterval) async throws -> AgentProtocol.Info {
        let deadline = Date().addingTimeInterval(timeout)
        var last: Error = UVMError("timed out")
        while Date() < deadline {
            if stopped { throw stopError ?? UVMError("the VM stopped before its agent came up") }
            do {
                let channel = try await connectAgent()
                return try await Task.detached { try AgentClient.ping(channel) }.value
            } catch {
                last = error
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        throw UVMError("guest agent did not answer within \(Int(timeout)) s (\(last))", tag: "agent-timeout")
    }

    public func snapshotDisk(to directory: URL) async throws {
        if let channel = try? await connectAgent() {
            let request = AgentProtocol.Request(op: .exec, argv: ["/bin/sync"], user: "root")
            _ = await Task.detached {
                try? AgentClient.exec(channel, request, io: .init(stdin: nil, stdout: { _ in }, stderr: { _ in }), stdinData: Data())
            }.value
        }
        let paused = (try? ControlSocket.command(controlPath, "PAUSE")) == "OK"
        defer { if paused { _ = try? ControlSocket.command(controlPath, "RESUME") } }
        guard let bundle = bundleDirectory else { throw UVMError("unknown bundle") }
        try VMBundle.copyFiles(from: bundle, to: directory)
    }

    var bundleDirectory: URL? {
        guard let args = process.arguments, let i = args.firstIndex(of: "--bundle"), i + 1 < args.count else { return nil }
        return URL(fileURLWithPath: args[i + 1])
    }
}

/// Picks a backend by name (or the default for this host and image).
@MainActor
public enum Backends {
    public static var registry: [VMBackend] = []

    /// External backends found on disk: uvm-backend-<name> next to uvm or in
    /// libexec/macos-uvm, plus uvm-vmm.
    public static func discoverExternal() -> [VMBackend] {
        let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
        let dirs = [exe, exe.deletingLastPathComponent().appendingPathComponent("libexec/macos-uvm"),
                    URL(fileURLWithPath: "/usr/local/libexec/macos-uvm")]
        var found: [VMBackend] = []
        var seen = Set<String>()
        for dir in dirs {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            for file in names.sorted() {
                let name: String
                if file == "uvm-vmm" { name = "vmm" }
                else if file.hasPrefix("uvm-backend-") { name = String(file.dropFirst("uvm-backend-".count)) }
                else { continue }
                guard !seen.contains(name) else { continue }
                seen.insert(name)
                found.append(ExternalBackend(name: name, program: dir.appendingPathComponent(file),
                                             architectures: [Arch.arm64, Arch.amd64]))
            }
        }
        return found
    }

    public static func all() -> [VMBackend] {
        var list = registry
        for b in discoverExternal() where !list.contains(where: { $0.name == b.name }) { list.append(b) }
        return list
    }

    /// `requested` (or $UVM_BACKEND, or the image's config label) wins; otherwise the first usable
    /// backend for the image's architecture, in registration order.
    public static func select(_ requested: String?, for config: VMConfig) throws -> VMBackend {
        let want = requested ?? ProcessInfo.processInfo.environment["UVM_BACKEND"] ?? config.labels["dev.uvm.backend"]
        let candidates = all()
        if let want {
            guard let b = candidates.first(where: { $0.name == want }) else {
                throw UVMError.notFound("backend \(want) (have: \(candidates.map(\.name).joined(separator: ", ")))")
            }
            if let why = b.unavailableReason() { throw UVMError("backend \(want) can't run here: \(why)") }
            return b
        }
        let arch = Arch.normalize(config.arch)
        guard let b = candidates.first(where: { $0.architectures.contains(arch) && $0.unavailableReason() == nil }) else {
            throw UVMError("no VM backend on this Mac can run \(arch) images")
        }
        return b
    }
}
