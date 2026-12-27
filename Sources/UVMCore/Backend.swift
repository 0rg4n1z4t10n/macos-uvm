import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Options for starting a VM, whatever runs it.
public struct LaunchOptions: Sendable {
    public var shares: [Share] = []
    public var ports: [PublishedPort] = []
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

/// What a backend can do besides booting the disk and stopping it.
public enum BackendFeature: String, CaseIterable, Sendable {
    /// A connection to uvm-agent in the guest (run COMMAND, exec, shell, build steps, clean shutdown).
    case agent
    /// Host folders shared into the guest (--volume).
    case shares
    /// TCP ports of the guest published on the host (--publish).
    case ports
    /// A window with the VM's display (--graphics).
    case graphics
    /// Booting into macOS Recovery (--recovery).
    case recovery

    public var missingMessage: String {
        switch self {
        case .agent: return "can't reach the guest agent yet, so it can't run commands in the guest (run COMMAND, exec, shell, logs, build)"
        case .shares: return "can't share host folders with the guest yet (--volume)"
        case .ports: return "can't publish the guest's ports yet (--publish)"
        case .graphics: return "can't show the VM's display yet (--graphics)"
        case .recovery: return "can't boot into Recovery yet (--recovery)"
        }
    }
}

@MainActor
public protocol VMBackend {
    /// "vz", "qemu", "vmware", "virtualbox", "parallels", "vmm".
    var name: String { get }
    /// Guest architectures it runs on this host.
    var architectures: [String] { get }
    var features: Set<BackendFeature> { get }
    /// What it can do for one image (defaults to `features`).
    func features(for config: VMConfig) -> Set<BackendFeature>
    /// nil when usable here, else why not.
    func unavailableReason() -> String?
    /// Where uvm mounts a shared folder in the guest once its agent answers; nil when the backend or the guest does it.
    func mountPoint(for share: Share, config: VMConfig) -> String?
    func launch(bundle: VMBundle, config: VMConfig, options: LaunchOptions) async throws -> VMHandle
    /// Whether it starts this image's base directly (uvm-start); such images go only to a backend that does.
    func startsDirectly(_ config: VMConfig) -> Bool
}

extension VMBackend {
    public func startsDirectly(_ config: VMConfig) -> Bool { false }
    public func features(for config: VMConfig) -> Set<BackendFeature> { features }
    public func mountPoint(for share: Share, config: VMConfig) -> String? { share.guestPath }

    public func require(_ feature: BackendFeature, for config: VMConfig) throws {
        guard features(for: config).contains(feature) else {
            throw UVMError.usage("the \(name) backend \(feature.missingMessage)\(config.base == nil && name == "vmm" ? " for images without a recovery base" : "")")
        }
    }
}

/// A backend that is a separate program. Contract (also what uvm-vmm implements):
///
///     <program> run --bundle DIR --control SOCKET [--share TAG=PATH[:ro]]...
///         [--publish IP:HOSTPORT:GUESTPORT]... [--graphics] [--recovery]
///
/// - DIR holds config.json, disk.img, nvram.bin and any backend files (firmware/).
/// - The program boots the VM, then listens on SOCKET and serves one command
///   line per connection: STATUS -> "running"; STOP -> "OK", clean shutdown;
///   PORTS -> "OK" and the published ports as IP:HOSTPORT:GUESTPORT, with the host ports taken for 0;
///   KILL -> "OK", power off; PAUSE / RESUME -> "OK" or "ERR msg";
///   AGENT -> "OK" then the connection is a byte pipe to uvm-agent in the guest.
/// - Each --share is a virtio-fs device named TAG; uvm mounts it through the agent (mountPoint).
/// - It exits when the VM stops: 0 after a clean stop, 75 when the host's VM
///   limit is reached, anything else on error (message on stderr).
/// - Optionally, `<program> features` prints the BackendFeature names it
///   supports, separated by spaces, and exits 0.
public final class ExternalBackend: VMBackend {
    public let name: String
    public let program: URL
    public let architectures: [String]
    public let extraArguments: [String]
    /// Overrides the default check (that the program exists).
    public var availability: (() -> String?)?
    private let defaultFeatures: Set<BackendFeature>
    private var probedFeatures: Set<BackendFeature>?
    /// Narrows `features` for one image.
    public var imageFeatures: ((VMConfig, Set<BackendFeature>) -> Set<BackendFeature>)?
    public var imageMountPoint: ((VMConfig, Share) -> String?)?
    public var direct: ((VMConfig) -> Bool)?

    public func startsDirectly(_ config: VMConfig) -> Bool { direct?(config) ?? false }

    public func mountPoint(for share: Share, config: VMConfig) -> String? {
        imageMountPoint.map { $0(config, share) } ?? share.guestPath
    }

    public func features(for config: VMConfig) -> Set<BackendFeature> {
        imageFeatures.map { $0(config, features) } ?? features
    }

    public init(name: String, program: URL, architectures: [String], extraArguments: [String] = [],
                features: Set<BackendFeature> = Set(BackendFeature.allCases).subtracting([.ports])) {
        self.name = name
        self.program = program
        self.architectures = architectures
        self.extraArguments = extraArguments
        self.defaultFeatures = features
    }

    /// What `<program> features` reports, or the default given at init when it doesn't answer.
    public var features: Set<BackendFeature> {
        if let probedFeatures { return probedFeatures }
        var found = defaultFeatures
        if extraArguments.isEmpty, FileManager.default.isExecutableFile(atPath: program.path) {
            let p = Process()
            p.executableURL = program
            p.arguments = ["features"]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            p.standardInput = FileHandle.nullDevice
            if (try? p.run()) != nil {
                let data = out.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                if p.terminationStatus == 0 {
                    found = Set(String(decoding: data, as: UTF8.self).split(whereSeparator: { $0 == " " || $0 == "\n" })
                        .compactMap { BackendFeature(rawValue: String($0)) })
                }
            }
        }
        probedFeatures = found
        return found
    }

    public func unavailableReason() -> String? {
        if let availability { return availability() }
        return FileManager.default.isExecutableFile(atPath: program.path) ? nil : "\(program.path) is not installed"
    }

    public func launch(bundle: VMBundle, config: VMConfig, options: LaunchOptions) async throws -> VMHandle {
        var args = extraArguments + ["run", "--bundle", bundle.url.path, "--control", options.controlPath]
        for s in options.shares { args += ["--share", "\(s.tag)=\(s.hostPath)\(s.readOnly ? ":ro" : "")"] }
        for p in options.ports { args += ["--publish", p.description] }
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

    /// A refused connection to the VMM's own sockets doesn't get better by waiting.
    public nonisolated static func agentOutOfReach(_ error: Error) -> Bool {
        let text = "\(error)"
        return text.contains("guest vsock not reachable") && text.contains(String(cString: strerror(EACCES)))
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
                if Self.agentOutOfReach(error) {
                    throw UVMError("uvm can't reach the VM's agent: the VMM's sockets belong to another user (NET=1 runs the VMM as root; NET=user needs no root) (\(error))", tag: "agent-unreachable")
                }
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
        let paused = try? ControlSocket.command(controlPath, "PAUSE")
        defer { if paused != nil { _ = try? ControlSocket.command(controlPath, "RESUME") } }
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
        let exe = Executable.url.deletingLastPathComponent()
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
                let program = dir.appendingPathComponent(file)
                if name == "vmm" {
                    // uvm-vmm runs Intel guests on Hypervisor.framework, so only on Intel Macs.
                    let vmm = ExternalBackend(name: name, program: program, architectures: [Arch.amd64], features: [])
                    vmm.availability = {
                        if Arch.host != Arch.amd64 { return "runs on Intel Macs only" }
                        return FileManager.default.isExecutableFile(atPath: program.path) ? nil : "\(program.path) is not installed"
                    }
                    found.append(vmm)
                } else {
                    found.append(ExternalBackend(name: name, program: program, architectures: [Arch.arm64, Arch.amd64]))
                }
            }
        }
        return found
    }

    /// Registered backends, then the ones found on disk; uvm-vmm comes right after vz
    /// because it is the fastest way to run Intel guests.
    public static func all() -> [VMBackend] {
        var list = registry
        for b in discoverExternal() where !list.contains(where: { $0.name == b.name }) {
            if b.name == "vmm" {
                list.insert(b, at: list.firstIndex(where: { $0.name == "vz" }).map { $0 + 1 } ?? 0)
            } else {
                list.append(b)
            }
        }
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
        if config.base?.layout == BaseImage.arm64Direct {
            guard let b = candidates.first(where: { $0.startsDirectly(config) && $0.architectures.contains(arch) }) else {
                throw UVMError("this image starts on Apple silicon with uvm's own VMM, which isn't here")
            }
            if let why = b.unavailableReason() { throw UVMError("this image starts with the \(b.name) backend, which can't run here: \(why)") }
            return b
        }
        guard let b = candidates.first(where: { $0.architectures.contains(arch) && $0.unavailableReason() == nil }) else {
            throw UVMError("no VM backend on this Mac can run \(arch) images")
        }
        return b
    }
}
