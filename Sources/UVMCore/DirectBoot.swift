import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Starting a VM from the recovery base by direct kernel boot, through uvm-start (vmm/tools/uvm-start.c),
/// which keeps the VMM's flags in one place. uvm adds the deadline, the retry and the logs.
public enum DirectBoot {
    public static let readyPort: UInt32 = 7071
    public static let guestCID: UInt32 = 3
    public static let hostCID: UInt32 = 2

    public struct Disk: Equatable, Sendable {
        public var path: String
        public var readOnly: Bool
        public init(path: String, readOnly: Bool) { self.path = path; self.readOnly = readOnly }
    }

    /// What one start needs. `base` is the HFS+ disk; boot.kc and boot-uuid lie beside it or in `vmDirectory`.
    public struct Spec: Sendable {
        public var uvmStart: URL
        public var base: URL
        public var vmDirectory: URL
        public var disks: [Disk]
        /// Folders of the host, each a virtio-fs device named by its tag.
        public var shares: [Share]
        public var ports: [PublishedPort]
        public var cpus: Int
        public var memoryMB: Int
        public var systemID: String
        public var network: Bool
        public var bootArguments: String?
        public var environment: [String: String]
        /// Where the guest's changes to `base` go (uvm-vmm's writes=); uvm-start's own default is VMDIR/disk.writes.
        public var writes: URL?

        public init(uvmStart: URL, base: URL, vmDirectory: URL, disks: [Disk] = [], shares: [Share] = [], ports: [PublishedPort] = [],
                    cpus: Int, memoryMB: Int, systemID: String, network: Bool = false, bootArguments: String? = nil, environment: [String: String] = [:],
                    writes: URL? = nil) {
            self.uvmStart = uvmStart
            self.base = base
            self.vmDirectory = vmDirectory
            self.disks = disks
            self.shares = shares
            self.ports = ports
            self.cpus = cpus
            self.memoryMB = memoryMB
            self.systemID = systemID
            self.network = network
            self.bootArguments = bootArguments
            self.environment = environment
            self.writes = writes
        }

        public var serial: URL { vmDirectory.appendingPathComponent("serial.log") }
        public var output: URL { vmDirectory.appendingPathComponent("uvm-start.log") }

        /// The environment uvm-start reads, on top of `environment`.
        public func startEnvironment(eventsFD: Int32) -> [String: String] {
            var env = environment
            env["CPUS"] = String(cpus)
            env["MEM"] = "\(memoryMB)M"
            env["SERIAL"] = serial.path
            env["EVENTS_FD"] = String(eventsFD)
            env["VSOCK"] = "1"
            if network { env["NET"] = "1" } else { env.removeValue(forKey: "NET") }
            if let bootArguments { env["BOOT_ARGS"] = bootArguments }
            if let writes { env["WRITES"] = writes.path } else { env.removeValue(forKey: "WRITES") }
            if !disks.isEmpty { env["DISKS"] = disks.map { $0.readOnly ? "\($0.path):ro" : $0.path }.joined(separator: ",") }
            // Always set, so that the caller's own environment shares nothing.
            env["SHARES"] = shares.map { share in
                "\(share.tag)=\(share.hostPath)\(share.readOnly ? ":ro" : share.hostPath.hasSuffix(":ro") ? "/" : "")"
            }.joined(separator: "\n")
            env["PORTS"] = ports.map(\.description).joined(separator: " ")
            return env
        }

        /// Whether the VMM adds amfi_get_out_of_my_way=1 for this start, by kcboot_init's rule (kcboot.c), given the
        /// environment uvm-start inherits.
        public func codeSigningChecksOff(inherited: [String: String]) -> Bool {
            var env = inherited
            for (k, v) in startEnvironment(eventsFD: 3) { env[k] = v }
            let amfi = Int(env["UVM_VMM_AMFI"].map { String($0.prefix { $0.isNumber }) } ?? "") ?? 0
            let cmdline = (env["BOOT_ARGS"] ?? "") + " " + (env["MORE_BOOT_ARGS"] ?? "")
            return env["UVM_VMM_SECURE"] != "1" && amfi == 0 && !cmdline.contains("amfi")
        }
    }

    /// A disk a start attaches, in the order the guest gets them.
    public struct StartDisk: Equatable, Sendable {
        public enum Source: Equatable, Sendable {
            /// The bundle's disk itself.
            case image(String)
            /// A fresh clone of the bundle's disk, thrown away with the VM.
            case clone(String)
            /// A clone of the layer of Apple's services this Mac made for the image.
            case services
            case share(String)
            /// The VM's own empty disk, /Volumes/uvmwork.
            case work
        }

        public var source: Source
        public var readOnly: Bool

        public init(_ source: Source, readOnly: Bool) {
            self.source = source
            self.readOnly = readOnly
        }
    }

    /// The image's layers keep their places; Apple's services come after them, then shared folders, then the work disk,
    /// which only VMs without a writable disk of their image get.
    public static func startDisks(config: VMConfig, shares: [String], workDisk: Bool) -> [StartDisk] {
        var disks = config.disks.map { disk in
            disk.ephemeral == true ? StartDisk(.clone(disk.name), readOnly: false) : StartDisk(.image(disk.name), readOnly: disk.readOnly)
        }
        if !(config.services ?? []).isEmpty { disks.append(StartDisk(.services, readOnly: true)) }
        disks += shares.map { StartDisk(.share($0), readOnly: true) }
        if workDisk, !config.disks.contains(where: { !$0.readOnly }) { disks.append(StartDisk(.work, readOnly: false)) }
        return disks
    }

    /// What uvm adds to uvm-start's environment for an image. The VMM turns macOS's code signing checks off
    /// (amfi_get_out_of_my_way=1) unless UVM_VMM_AMFI=1 or UVM_VMM_SECURE=1.
    public static func environment(config: VMConfig, disks: Int) -> [String: String] {
        let more = (config.bootArguments ?? []) + (disks == 0 ? [] : ["uvm.layers=\(disks)"])
        var env = more.isEmpty ? [:] : ["MORE_BOOT_ARGS": more.joined(separator: " ")]
        if config.base?.secure == true { env["UVM_VMM_SECURE"] = "1" }
        if config.codeSigningChecks == true { env["UVM_VMM_AMFI"] = "1" }
        return env
    }

    /// Boot arguments an image or a run may add: one word each, of printable ASCII without quotes, and none of uvm's own uvm.*.
    public static func validateBootArguments(_ args: [String]) throws {
        for arg in args {
            guard !arg.isEmpty, arg.unicodeScalars.allSatisfy({ $0.value > 0x20 && $0.value < 0x7f && !"\"'\\".unicodeScalars.contains($0) }) else {
                throw UVMError.usage("boot argument '\(arg)' must be one word of printable ASCII, without quotes")
            }
            if arg.hasPrefix("uvm.") { throw UVMError.usage("boot argument \(arg): uvm sets the uvm.* arguments itself") }
        }
        if args.joined(separator: " ").utf8.count > 512 { throw UVMError.usage("boot arguments are longer than 512 bytes") }
    }

    /// The VMM's lines about its ports: "uvm-vmm: port 127.0.0.1:49152 -> 80".
    public static func publishedPorts(log: String) -> [PublishedPort] {
        log.split(whereSeparator: \.isNewline).flatMap { line -> [PublishedPort] in
            let words = line.split(separator: " ")
            guard words.count == 5, words[0] == "uvm-vmm:", words[1] == "port", words[3] == "->" else { return [] }
            return (try? PublishedPort.parse("\(words[2]):\(words[4])")) ?? []
        }
    }

    /// Why a port couldn't be published: "uvm-vmm: cannot publish port 127.0.0.1:8080: Address already in use".
    public static func otherVMRefusal(log: String) -> String? {
        guard log.contains("another VM is still running") else { return nil }
        return "another VM is running on this Mac, and uvm starts one VM at a time on Intel Macs for now; `uvm ps` lists it, `uvm stop NAME` stops it"
    }

    static func portFailure(log: String) -> String? {
        log.split(whereSeparator: \.isNewline).last { $0.hasPrefix("uvm-vmm: cannot publish") }.map { String($0.dropFirst("uvm-vmm: ".count)) }
    }

    /// A 16-byte system id as uvm-vmm takes it (32 hex digits), new for each instance.
    /// The VMM's own account of the kernel driver list it used: "N left out" with a short list, "all" without one.
    public static func timingLines(log: String) -> [String] {
        log.split(separator: "\n").compactMap { line in
            for key in ["uvm-vmm: uvm's own preparation", "uvm-vmm: kernel drivers:"] {
                if let r = line.range(of: key) { return String(line[r.lowerBound...]) }
            }
            return nil
        }
    }

    public static func kextSummary(log: String) -> String {
        for line in log.split(separator: "\n").reversed() {
            if let r = line.range(of: "kcboot: ") {
                let rest = line[r.upperBound...]
                if rest.contains("kexts left out") { return rest.replacingOccurrences(of: "kexts left out", with: "left out") }
                if rest.hasPrefix("every kext stays") { return "all loaded (" + rest.dropFirst("every kext stays: ".count) + ")" }
            }
        }
        return ""
    }

    /// The VMM gives up at once on a disk it can't lock, and the Mac holds a disk image for a moment after hdiutil
    /// detaches it. Waits up to `timeout` for the lock the VMM will take, then names the disk.
    public static func waitForDisk(_ path: String, readOnly: Bool, timeout: TimeInterval = 10) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let fd = open(path, readOnly ? O_RDONLY : O_RDWR)
            if fd < 0 { throw UVMError("can't open \(path): \(String(cString: strerror(errno)))") }
            let locked = flock(fd, LOCK_NB | (readOnly ? LOCK_SH : LOCK_EX)) == 0
            close(fd)
            if locked { return }
            if Date() >= deadline {
                throw UVMError("\(path) is still in use on this Mac (another VM, or hdiutil hasn't let go of it); try again in a moment", tag: "disk-busy")
            }
            usleep(200_000)
        }
    }

    /// One signature for the library cache: the two-part form isn't safe yet in the first moments after a start.
    public static let cacheEnvironment = ["UVM_VMM_CACHE_LATER": "0"]

    /// A recovery base is made with one signature. hostbase.sh signs the host's files in two parts up to macOS 15 and in one on 26,
    /// and records which in image.json, which uvm-start follows.
    public static func cacheEnvironment(hostFiles: Bool) -> [String: String] {
        hostFiles ? [:] : cacheEnvironment
    }

    public static func newSystemID() -> String {
        (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }

    /// How uvm-start ended (exit codes documented at the top of uvm-start.c).
    public enum Exit: Equatable, Sendable, CustomStringConvertible {
        case poweredOff, badArguments, reset, tripleFault, vmmFailed, vmmNotRun, forcedOff, portTaken
        case signal(Int32)
        case other(Int32)

        public init(code: Int32) {
            switch code {
            case 0: self = .poweredOff
            case 2: self = .badArguments
            case 10: self = .reset
            case 11: self = .tripleFault
            case 12: self = .vmmFailed
            case 13: self = .vmmNotRun
            case 14: self = .forcedOff
            case 15: self = .portTaken
            case 129...191: self = .signal(code - 128)
            default: self = .other(code)
            }
        }

        public init(waitStatus status: Int32) {
            let sig = status & 0x7f
            self = sig == 0 ? Exit(code: (status >> 8) & 0xff) : .signal(sig)
        }

        public var description: String {
            switch self {
            case .poweredOff: return "the guest powered off"
            case .badArguments: return "uvm-start refused its arguments or files"
            case .reset: return "the guest reset"
            case .tripleFault: return "the guest crashed (triple fault)"
            case .vmmFailed: return "the VMM failed"
            case .vmmNotRun: return "the VMM could not be run"
            case .forcedOff: return "the VM was powered off by force"
            case .portTaken: return "a port of this Mac can't be published"
            case .signal(let s): return "uvm-start was killed by signal \(s)"
            case .other(let c): return "uvm-start exited with status \(c)"
            }
        }

        /// Worth a second start: the guest didn't come up, but uvm's inputs were fine.
        public var retryable: Bool {
            switch self {
            case .badArguments, .vmmNotRun, .portTaken: return false
            default: return true
            }
        }
    }

    public struct Event: Codable, Equatable, Sendable {
        public var event: String
        public var pid: Int32?
        public var code: Int32?
        public var signal: Int32?
        public var time: Double?
        public var systemID: String?

        enum CodingKeys: String, CodingKey {
            case event, pid, code, signal, time
            case systemID = "system_id"
        }
    }
}

/// One run of uvm-start, kept as its child so that its events arrive on a pipe.
public final class DirectBootProcess: @unchecked Sendable {
    public let pid: pid_t
    private let lock = NSLock()
    private var events: [DirectBoot.Event] = []
    private var exit: DirectBoot.Exit?
    private let exited = DispatchSemaphore(value: 0)
    private let eventsLog: URL

    public init(_ spec: DirectBoot.Spec) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: spec.vmDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Data((spec.systemID + "\n").utf8).write(to: spec.vmDirectory.appendingPathComponent("system-id"))
        eventsLog = spec.vmDirectory.appendingPathComponent("events.jsonl")
        try? fm.removeItem(at: eventsLog)

        var fds: [Int32] = [-1, -1]
        guard pipe(&fds) == 0 else { throw UVMError("pipe: \(String(cString: strerror(errno)))") }
        _ = fcntl(fds[0], F_SETFD, FD_CLOEXEC)
        _ = fcntl(fds[1], F_SETFD, FD_CLOEXEC)
        let eventsFD: Int32 = 3

        var env = ProcessInfo.processInfo.environment
        for (k, v) in spec.startEnvironment(eventsFD: eventsFD) { env[k] = v }
        let argv = [spec.uvmStart.path, spec.base.path, spec.vmDirectory.path]

        #if canImport(Darwin)
        var actions: posix_spawn_file_actions_t? = nil
        #else
        var actions = posix_spawn_file_actions_t()
        #endif
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, 1, spec.output.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        posix_spawn_file_actions_adddup2(&actions, 1, 2)
        posix_spawn_file_actions_adddup2(&actions, fds[1], eventsFD)

        #if canImport(Darwin)
        var attributes: posix_spawnattr_t? = nil
        #else
        var attributes = posix_spawnattr_t()
        #endif
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        var none = sigset_t(), all = sigset_t()
        sigemptyset(&none)
        sigfillset(&all)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setsigdefault(&attributes, &all)
        posix_spawnattr_setpgroup(&attributes, 0)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETPGROUP))

        var child: pid_t = 0
        let rc = withCStringArray(argv) { cargv in
            withCStringArray(env.map { "\($0.key)=\($0.value)" }) { cenv in
                posix_spawn(&child, spec.uvmStart.path, &actions, &attributes, cargv, cenv)
            }
        }
        close(fds[1])
        guard rc == 0 else {
            close(fds[0])
            throw UVMError("cannot run \(spec.uvmStart.path): \(String(cString: strerror(rc)))")
        }
        pid = child
        let readFD = fds[0]
        Thread.detachNewThread { [self] in readEvents(readFD) }
        Thread.detachNewThread { [self] in reap() }
    }

    private func readEvents(_ fd: Int32) {
        defer { close(fd) }
        var pending = Data()
        let log = FileHandle(forWritingAtPath: eventsLog.path) ?? {
            FileManager.default.createFile(atPath: eventsLog.path, contents: nil)
            return FileHandle(forWritingAtPath: eventsLog.path)
        }()
        while let chunk = try? FD.read(fd, max: 4096) {
            log?.write(chunk)
            pending.append(chunk)
            while let nl = pending.firstIndex(of: 0x0a) {
                let line = pending[pending.startIndex..<nl]
                pending.removeSubrange(pending.startIndex...nl)
                if let event = try? JSONDecoder().decode(DirectBoot.Event.self, from: Data(line)) {
                    lock.lock()
                    events.append(event)
                    lock.unlock()
                }
            }
        }
        try? log?.close()
    }

    private func reap() {
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
        lock.lock()
        exit = DirectBoot.Exit(waitStatus: status)
        lock.unlock()
        exited.signal()
    }

    public var currentEvents: [DirectBoot.Event] {
        lock.lock()
        defer { lock.unlock() }
        return events
    }

    public var exitStatus: DirectBoot.Exit? {
        lock.lock()
        defer { lock.unlock() }
        return exit
    }

    public var isRunning: Bool { exitStatus == nil }

    /// The guest's power button. macOS recovery ignores it: stop through the agent's shutdown, then power off.
    public func pressPowerButton() { _ = kill(pid, SIGTERM) }

    /// Powers the VM off at once.
    public func powerOff() { _ = kill(pid, SIGQUIT) }

    /// Waits for uvm-start to end; nil if it is still running after `timeout` seconds.
    @discardableResult
    public func wait(timeout: Double? = nil) -> DirectBoot.Exit? {
        if let timeout {
            guard exited.wait(timeout: .now() + timeout) == .success else { return nil }
        } else {
            exited.wait()
        }
        exited.signal()
        return exitStatus
    }

    /// The VMM's process while it runs, from uvm-start's events.
    public var runningVMM: pid_t? {
        lock.lock()
        defer { lock.unlock() }
        guard !events.contains(where: { $0.event == "exited" }), let vmm = events.first(where: { $0.event == "started" })?.pid, vmm > 1 else { return nil }
        return vmm
    }

    /// Ends uvm-start, the VMM and whatever else uvm-start started (its process group), even if they ignore the power-off.
    public func forceKill() {
        if let vmm = runningVMM { _ = kill(vmm, SIGKILL) }
        _ = killpg(pid, SIGKILL)
        _ = kill(pid, SIGKILL)
    }

    /// Seconds a VMM may ignore the power-off before it is killed; UVM_VMM_KILL_AFTER changes it, for tests.
    public static var killAfter: Double {
        ProcessInfo.processInfo.environment["UVM_VMM_KILL_AFTER"].flatMap(Double.init) ?? 30
    }

    /// Powers off and waits; kills only if the VMM ignores the power-off for `grace` seconds.
    public func stopForGood(grace: Double = DirectBootProcess.killAfter) -> DirectBoot.Exit {
        if let exit = exitStatus { return exit }
        powerOff()
        if let exit = wait(timeout: grace) { return exit }
        forceKill()
        return wait() ?? .signal(SIGKILL)
    }

    /// Powers off now, and kills after `grace` seconds if the VMM ignores it.
    public func powerOff(killAfter grace: Double) {
        powerOff()
        Thread.detachNewThread { [self] in
            if wait(timeout: grace) == nil { forceKill() }
        }
    }
}

/// The host side of uvm-vmm's virtio-sock, as files in VMDIR/vsock: connecting to VMDIR/vsock/connect and writing
/// "CID.PORT\n" reaches a guest port; the VMM connects to VMDIR/vsock/0000000H.PORT for each connection the guest
/// makes to host port PORT.
public enum VsockHost {
    public static func directory(_ vmDirectory: URL) -> URL { vmDirectory.appendingPathComponent("vsock") }

    public static func connect(vmDirectory: URL, port: UInt32, cid: UInt32 = DirectBoot.guestCID) throws -> Int32 {
        let fd = try UnixSocket.connect(path: directory(vmDirectory).appendingPathComponent("connect").path)
        do {
            try FD.writeAll(fd, Data(String(format: "%08x.%08x\n", cid, port).utf8))
        } catch {
            close(fd)
            throw error
        }
        return fd
    }

    public static func listenerPath(vmDirectory: URL, port: UInt32) -> String {
        directory(vmDirectory).appendingPathComponent(String(format: "%08x.%08x", DirectBoot.hostCID, port)).path
    }

    /// Accepts the guest agent's connection to the ready port and reads its one JSON line.
    public final class ReadyListener {
        public let path: String
        private let fd: Int32

        public init(vmDirectory: URL, port: UInt32 = DirectBoot.readyPort) throws {
            try FileManager.default.createDirectory(at: VsockHost.directory(vmDirectory), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            path = VsockHost.listenerPath(vmDirectory: vmDirectory, port: port)
            unlink(path)
            fd = try UnixSocket.listen(path: path)
        }

        deinit {
            close(fd)
            unlink(path)
        }

        /// The ready line, or nil when `until` returns false or `deadline` passes first.
        public func waitForReady(deadline: Date, while keepWaiting: () -> Bool) -> [String: Any]? {
            while Date() < deadline, keepWaiting() {
                var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                guard poll(&p, 1, 100) > 0 else { continue }
                let client = accept(fd, nil, nil)
                guard client >= 0 else { continue }
                defer { close(client) }
                var tv = timeval(tv_sec: 5, tv_usec: 0)
                setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
                var line = Data()
                while let chunk = try? FD.read(client, max: 4096) {
                    line.append(chunk)
                    if line.contains(0x0a) { break }
                }
                if let nl = line.firstIndex(of: 0x0a) { line = line[line.startIndex..<nl] }
                if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { return object }
            }
            return nil
        }
    }
}

/// Starts a VM with a deadline for the guest's agent and one more try, keeping each failed try's logs.
public struct DirectBootSupervisor {
    public var spec: DirectBoot.Spec
    public var deadline: Double
    public var attempts: Int
    public var logs: URL
    public var log: (String) -> Void

    public init(spec: DirectBoot.Spec, deadline: Double = 30, attempts: Int = 2, logs: URL, log: @escaping (String) -> Void = { _ in }) {
        self.spec = spec
        self.deadline = deadline
        self.attempts = attempts
        self.logs = logs
        self.log = log
    }

    public struct Started {
        public let process: DirectBootProcess
        public let ready: [String: Any]
        public let attempt: Int
        public let seconds: Double
    }

    public func start() throws -> Started {
        var reasons: [String] = []
        for attempt in 1...max(1, attempts) {
            let t0 = Date()
            let listener = try VsockHost.ReadyListener(vmDirectory: spec.vmDirectory)
            let process = try DirectBootProcess(spec)
            if let ready = listener.waitForReady(deadline: t0.addingTimeInterval(deadline), while: { process.isRunning }) {
                return Started(process: process, ready: ready, attempt: attempt, seconds: Date().timeIntervalSince(t0))
            }
            let reason: String
            let exit: DirectBoot.Exit
            if let early = process.exitStatus {
                exit = early
                reason = early.description
            } else {
                exit = process.stopForGood()
                reason = "no answer from the guest within \(Int(deadline)) s"
            }
            if let busy = DirectBoot.otherVMRefusal(log: (try? String(contentsOf: spec.output, encoding: .utf8)) ?? "") {
                throw UVMError(busy, tag: "vm-running")
            }
            if exit == .portTaken {
                let log = (try? String(contentsOf: spec.vmDirectory.appendingPathComponent("vmm.err"), encoding: .utf8)) ?? ""
                throw UVMError(DirectBoot.portFailure(log: log) ?? exit.description, tag: "port-taken")
            }
            let kept = keepLogs(attempt: attempt)
            reasons.append("try \(attempt): \(reason)")
            log("uvm: start \(attempt) failed: \(reason); logs in \(kept.path)")
            if !exit.retryable { break }
        }
        throw UVMError("the VM did not start (\(reasons.joined(separator: "; "))); logs in \(logs.path)", tag: "boot-failed")
    }

    private func keepLogs(attempt: Int) -> URL {
        let fm = FileManager.default
        let dir = logs.appendingPathComponent("attempt-\(attempt)")
        try? fm.removeItem(at: dir)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for name in ["serial.log", "uvm-start.log", "events.jsonl", "vmm.err", "uvm-vmm.log"] {
            let src = spec.vmDirectory.appendingPathComponent(name)
            if fm.fileExists(atPath: src.path) { try? fm.copyItem(at: src, to: dir.appendingPathComponent(name)) }
        }
        return dir
    }
}

private func withCStringArray<R>(_ strings: [String], _ body: (UnsafePointer<UnsafeMutablePointer<CChar>?>) -> R) -> R {
    var pointers: [UnsafeMutablePointer<CChar>?] = strings.map { strdup($0) }
    pointers.append(nil)
    defer { for p in pointers { free(p) } }
    return pointers.withUnsafeBufferPointer { body($0.baseAddress!) }
}
