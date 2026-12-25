import Foundation
import UVMCore
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// `uvm backend-vmm run` for an image whose base starts by direct kernel boot (bundle/boot/): uvm-start runs the VM,
/// the guest's agent answers over vsock, and the control socket speaks for the instance.
final class DirectBootSession: @unchecked Sendable {
    /// Each VM's own writable disk, fresh at every start, at /Volumes/uvmwork in the guest. The image's layers are read-only.
    static let workDiskName = "uvmwork"
    static let workDiskSize = "8g"

    let bundle: VMBundle
    let config: VMConfig
    let control: String
    let shares: [Share]
    let ports: [PublishedPort]
    let vmDirectory: URL
    let pause: VMPause
    private let lock = NSLock()
    private var process: DirectBootProcess?
    private var stopRequested = false
    private var signalSources: [DispatchSourceSignal] = []

    init(bundle: VMBundle, control: String, shares: [String], ports: [String], graphics: Bool, recovery: Bool) throws {
        self.bundle = bundle
        self.control = control
        config = try bundle.config()
        guard Arch.normalize(config.arch) == Arch.amd64 else {
            throw UVMError("the vmm backend runs amd64 guests; this image is \(config.arch)")
        }
        #if arch(x86_64)
        if let refusal = DirectBoot.hostRefusal(hostMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion) {
            throw UVMError(refusal)
        }
        #endif
        self.shares = try shares.map { spec in
            guard let eq = spec.firstIndex(of: "=") else { throw UVMError.usage("bad share \(spec)") }
            let tag = String(spec[..<eq]), path = spec[spec.index(after: eq)...], readOnly = path.hasSuffix(":ro")
            guard !tag.isEmpty, tag.utf8.count <= 36, tag.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." }) else {
                throw UVMError.usage("a tag has up to 36 letters, digits, '-', '_' and '.' (\(tag)); name a folder in the guest instead, HOST_DIR:/GUEST_DIR")
            }
            return Share(hostPath: String(readOnly ? path.dropLast(3) : path), tag: tag, readOnly: readOnly)
        }
        guard shares.count <= 7 else { throw UVMError.usage("a VM takes up to seven shared folders") }
        self.ports = try ports.flatMap(PublishedPort.parse)
        if recovery { throw UVMError("--recovery: this image starts its kernel directly and has no recovery mode") }
        if graphics { FileHandle.standardError.write(Data("uvm-vmm: no window for direct-boot images yet\n".utf8)) }
        vmDirectory = Self.runDirectory(for: bundle.url)
        pause = VMPause(directory: vmDirectory)
    }

    /// Short, so that the VMM's vsock socket paths fit in sockaddr_un; private to this user.
    static func runDirectory(for instance: URL) -> URL {
        let parent = URL(fileURLWithPath: "/tmp/uvm-\(getuid())", isDirectory: true)
        try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        chmod(parent.path, 0o700)
        let id = Digest.sha256(Data(instance.standardizedFileURL.path.utf8)).dropFirst("sha256:".count).prefix(10)
        return parent.appendingPathComponent(String(id), isDirectory: true)
    }

    static func locateStart() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let env = ProcessInfo.processInfo.environment["UVM_START"] { candidates.append(URL(fileURLWithPath: env)) }
        if let core = VMM.locateCore() { candidates.append(core.deletingLastPathComponent().appendingPathComponent("uvm-start")) }
        let dir = Executable.url.deletingLastPathComponent()
        candidates += [dir.appendingPathComponent("../libexec/macos-uvm/uvm-start").standardizedFileURL,
                       URL(fileURLWithPath: "/usr/local/libexec/macos-uvm/uvm-start")]
        return candidates.first { fm.isExecutableFile(atPath: $0.path) }
    }

    /// The instance's own system id, made at its first start and kept with it.
    func systemID() throws -> String {
        let file = bundle.url.appendingPathComponent("system-id")
        if let text = try? String(contentsOf: file, encoding: .utf8) {
            let id = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if id.count == 32, id.allSatisfy(\.isHexDigit) { return id }
        }
        let id = DirectBoot.newSystemID()
        try Data((id + "\n").utf8).write(to: file)
        return id
    }

    static var workDiskTemplatePath: URL { UVMPaths().cache.appendingPathComponent("disks/\(workDiskName)-\(workDiskSize).img") }

    /// An empty HFS+ disk made once and kept in uvm's cache; build and pull make it, so a first run doesn't wait for it.
    @discardableResult
    static func workDiskTemplate() throws -> URL {
        let fm = FileManager.default
        let template = workDiskTemplatePath
        if !fm.fileExists(atPath: template.path) {
            #if os(macOS)
            try fm.createDirectory(at: template.deletingLastPathComponent(), withIntermediateDirectories: true)
            let out = template.deletingLastPathComponent().appendingPathComponent("making-\(getpid())")
            let empty = template.deletingLastPathComponent().appendingPathComponent("empty-\(getpid())", isDirectory: true)
            try? fm.removeItem(at: out.appendingPathExtension("cdr"))
            try? fm.removeItem(at: empty)
            try fm.createDirectory(at: empty, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: empty) }
            try HostTool.run(["/usr/bin/hdiutil", "create", "-fs", "JHFS+", "-volname", workDiskName, "-size", workDiskSize,
                              "-layout", "GPTSPUD", "-format", "UDTO", "-srcfolder", empty.path, out.path])
            try fm.moveItem(at: out.appendingPathExtension("cdr"), to: template)
            #else
            throw UVMError("making a disk needs macOS")
            #endif
        }
        return template
    }

    /// Makes the template on another thread, on a Mac whose bases boot directly; the result waits for it.
    static func workDiskTemplateInBackground() -> () -> Void {
        guard RecoveryBase.defaultLayout() == BaseImage.hfsKCBoot,
              !FileManager.default.fileExists(atPath: workDiskTemplatePath.path)
        else { return {} }
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            _ = try? workDiskTemplate()
            done.signal()
        }
        return { done.wait() }
    }

    /// A clone (APFS) in the VM's run folder, which goes with the VM.
    private func clone(_ source: URL, as name: String) throws -> String {
        guard FileManager.default.fileExists(atPath: source.path) else { throw UVMError("\(source.path) is missing") }
        let disk = vmDirectory.appendingPathComponent(name)
        try FileManager.default.copyItem(at: source, to: disk)
        return disk.path
    }

    private func serviceLayer() throws -> URL {
        guard let base = config.base, let names = config.services else { throw UVMError("this image names no services") }
        try ServiceLayers.validate(names: names)
        return try ServiceLayerMaker.ensure(base: base, baseDisk: ServiceLayerMaker.baseDisk(for: base, fallback: bundle.diskURL), names: names) {
            FileHandle.standardError.write(Data("uvm-vmm: \($0)\n".utf8))
        }
    }

    /// The run folder of an instance whose VM is gone, with the clones it was given.
    static func discardRunDirectory(for instance: URL) {
        let dir = runDirectory(for: instance)
        if let text = try? String(contentsOf: dir.appendingPathComponent("uvm-vmm.pid"), encoding: .utf8),
           let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 1, kill(pid, 0) == 0 {
            return
        }
        try? FileManager.default.removeItem(at: dir)
    }

    /// A clone of the template.
    func freshWorkDisk() throws -> String {
        let fm = FileManager.default
        let template = try Self.workDiskTemplate()
        let disk = vmDirectory.appendingPathComponent("\(Self.workDiskName).img")
        try fm.copyItem(at: template, to: disk)
        return disk.path
    }

    func spec(uvmStart: URL) throws -> DirectBoot.Spec {
        let fm = FileManager.default
        try? fm.removeItem(at: vmDirectory)
        try fm.createDirectory(at: vmDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let hasMarker = fm.fileExists(atPath: bundle.bootDirectory.appendingPathComponent(SecureBase.marker).path)
        let checks = try SecureBase.startEnvironment(wanted: config.base?.secure == true || SecureBase.requested(), hasMarker: hasMarker,
                                                     codeSigningChecks: config.codeSigningChecks == true)
        let cache = try DirectBoot.cacheEnvironment(imageJSON: DirectBoot.cacheHashes(imageJSON: bundle.bootDirectory.appendingPathComponent("image.json")),
                                                    recorded: config.base?.cacheHashes)
        for name in ["boot.kc", "boot-uuid", SecureBase.marker] {
            let dst = vmDirectory.appendingPathComponent(name)
            if name == SecureBase.marker, !hasMarker { continue }
            try fm.copyItem(at: bundle.bootDirectory.appendingPathComponent(name), to: dst)
            try fm.setAttributes([.modificationDate: Date()], ofItemAtPath: dst.path)
        }
        let plan = DirectBoot.startDisks(config: config, shares: shares.map(\.tag),
                                         workDisk: ProcessInfo.processInfo.environment["UVM_WORK_DISK"] != "0")
        for case let .image(name) in plan.map(\.source) where !fm.fileExists(atPath: bundle.diskURL(named: name).path) {
            throw UVMError("\(bundle.diskURL(named: name).path) is missing")
        }
        var disks: [DirectBoot.Disk] = []
        var nextShare = shares.makeIterator()
        for (i, disk) in plan.enumerated() {
            let path: String
            switch disk.source {
            case let .image(name):
                path = bundle.diskURL(named: name).path
            case let .clone(name):
                path = try clone(bundle.diskURL(named: name), as: "layer\(i)-\(name).img")
            case .services:
                path = try clone(try serviceLayer(), as: "\(ServiceLayers.volumeName).img")
            case .share:
                guard let share = nextShare.next() else { throw UVMError("a shared folder is missing") }
                path = try VMMShares.makeDisk(tag: share.tag, folder: share.hostPath, in: vmDirectory)
            case .work:
                path = try freshWorkDisk()
            }
            try DirectBoot.waitForDisk(path, readOnly: disk.readOnly)
            let link = vmDirectory.appendingPathComponent("disk\(i).img")
            try fm.createSymbolicLink(atPath: link.path, withDestinationPath: path)
            disks.append(DirectBoot.Disk(path: link.path, readOnly: disk.readOnly))
        }
        var more = DirectBoot.environment(config: config, disks: disks.count)
        more.merge(checks) { _, new in new }
        more.merge(cache) { _, new in new }
        more.merge(pause.environment) { _, ours in ours }
        return DirectBoot.Spec(uvmStart: uvmStart, base: bundle.diskURL, vmDirectory: vmDirectory, disks: disks,
                               ports: ports, cpus: config.cpuCount, memoryMB: Int(config.memorySize >> 20), systemID: try systemID(),
                               bootArguments: ProcessInfo.processInfo.environment["BOOT_ARGS"], environment: more)
    }

    /// VMs whose backend was killed: their run folder's backend.pid names a process that is gone.
    private func stopLeftovers() {
        let parent = vmDirectory.deletingLastPathComponent()
        for name in (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? [] {
            let dir = parent.appendingPathComponent(name)
            func pid(_ file: String) -> pid_t? {
                (try? String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8))
                    .flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            }
            guard let vmm = pid("uvm-vmm.pid"), vmm > 1, kill(vmm, 0) == 0 else { continue }
            if dir != vmDirectory, let owner = pid("backend.pid"), owner > 1, kill(owner, 0) == 0 { continue }
            FileHandle.standardError.write(Data("uvm-vmm: powering off a VM left running (\(dir.lastPathComponent))\n".utf8))
            kill(vmm, SIGQUIT)
            for _ in 0..<50 where kill(vmm, 0) == 0 { usleep(100_000) }
            if kill(vmm, 0) == 0 { kill(vmm, SIGKILL) }
        }
    }

    func run() throws -> Int32 {
        let t0 = Date()
        guard let uvmStart = Self.locateStart() else { throw UVMError("uvm-start is not installed (set UVM_START)") }
        stopLeftovers()
        let spec = try spec(uvmStart: uvmStart)
        try Data("\(getpid())\n".utf8).write(to: vmDirectory.appendingPathComponent("backend.pid"))
        defer { try? FileManager.default.removeItem(at: vmDirectory) }
        let deadline = Double(ProcessInfo.processInfo.environment["UVM_START_TIMEOUT"] ?? "") ?? 30
        let logs = bundle.url.appendingPathComponent("logs", isDirectory: true)
        let supervisor = DirectBootSupervisor(spec: spec, deadline: deadline, logs: logs) {
            FileHandle.standardError.write(Data(($0 + "\n").utf8))
        }
        signal(SIGPIPE, SIG_IGN)
        let prepared = Date().timeIntervalSince(t0)
        let started = try supervisor.start()
        let process = started.process
        lock.lock()
        self.process = process
        lock.unlock()
        FileHandle.standardError.write(Data(String(format: "uvm-vmm: uvm's own preparation %.2f s, uvm-start to the guest agent's answer %.2f s (try %d)\n",
                                                   prepared, started.seconds, started.attempt).utf8))
        if let log = try? String(contentsOf: vmDirectory.appendingPathComponent("uvm-start.log"), encoding: .utf8) {
            let drivers = DirectBoot.kextSummary(log: log)
            if !drivers.isEmpty { FileHandle.standardError.write(Data("uvm-vmm: kernel drivers: \(drivers)\n".utf8)) }
        }
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .global())
            source.setEventHandler { [self] in requestStop() }
            source.resume()
            signalSources.append(source)
        }
        let listener: Int32
        do { listener = try UnixSocket.listen(path: control) } catch {
            _ = process.stopForGood()
            throw error
        }
        Thread.detachNewThread { [self] in serve(listener) }
        let exit = process.wait() ?? .poweredOff
        close(listener)
        unlink(control)
        keepSerial(logs: logs)
        let requested = locked { stopRequested }
        switch exit {
        case .poweredOff: return 0
        case .signal where requested, .forcedOff where requested: return 0
        default:
            FileHandle.standardError.write(Data("uvm-vmm: \(exit)\n".utf8))
            return 1
        }
    }

    private func keepSerial(logs: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: logs, withIntermediateDirectories: true)
        for name in ["serial.log", "events.jsonl", "uvm-start.log"] {
            let src = vmDirectory.appendingPathComponent(name), dst = logs.appendingPathComponent("last-\(name)")
            try? fm.removeItem(at: dst)
            try? fm.copyItem(at: src, to: dst)
        }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private func requestStop() {
        let first: Bool = locked {
            defer { stopRequested = true }
            return !stopRequested
        }
        guard first, let process = locked({ self.process }) else { return }
        let vm = vmDirectory
        let synced = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            if let fd = try? VsockHost.connect(vmDirectory: vm, port: AgentProtocol.port) {
                var tv = timeval(tv_sec: 5, tv_usec: 0)
                setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
                _ = try? AgentClient.exec(FrameChannel(fd: fd), AgentProtocol.Request(op: .exec, argv: ["/bin/sync"], user: "root"),
                                          io: .init(stdin: nil, stdout: { _ in }, stderr: { _ in }), stdinData: Data())
            }
            synced.signal()
        }
        Thread.detachNewThread {
            _ = synced.wait(timeout: .now() + 5)
            process.powerOff()
        }
    }

    private var vmmPID: pid_t? {
        locked { process }?.currentEvents.first { $0.event == "started" }?.pid
    }

    private func serve(_ listener: Int32) {
        while locked({ process })?.isRunning == true {
            let client = accept(listener, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                return
            }
            Thread.detachNewThread { [self] in handle(client) }
        }
    }

    private func reply(_ fd: Int32, _ s: String) { try? FD.writeAll(fd, Data((s + "\n").utf8)) }

    private func handle(_ client: Int32) {
        guard let line = readLine(fd: client) else { close(client); return }
        let process = locked { self.process }
        switch line.trimmingCharacters(in: .whitespaces) {
        case "STATUS":
            reply(client, process?.isRunning == true ? "running" : "stopped"); close(client)
        case "STOP":
            reply(client, "OK"); close(client)
            requestStop()
        case "KILL":
            locked { stopRequested = true }
            reply(client, "OK"); close(client)
            process?.powerOff()
        case "PAUSE":
            reply(client, pause.pause(pid: vmmPID)); close(client)
        case "RESUME":
            reply(client, pause.resume(pid: vmmPID)); close(client)
        case "PORTS":
            let log = (try? String(contentsOf: vmDirectory.appendingPathComponent("vmm.err"), encoding: .utf8)) ?? ""
            reply(client, (["OK"] + DirectBoot.publishedPorts(log: log).map(\.description)).joined(separator: " ")); close(client)
        case "AGENT":
            guard let guest = try? VsockHost.connect(vmDirectory: vmDirectory, port: AgentProtocol.port) else {
                reply(client, "ERR guest vsock not reachable"); close(client); return
            }
            reply(client, "OK")
            SocketPair.bridge(client, guest)
        case let other:
            reply(client, "ERR unknown command \(other)"); close(client)
        }
    }
}

/// The byte pump between two sockets.
enum SocketPair {
    static func bridge(_ client: Int32, _ guest: Int32) {
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            FD.pump(from: client, to: guest)
            shutdown(guest, Int32(SHUT_WR))
            done.signal()
        }
        FD.pump(from: guest, to: client)
        shutdown(client, Int32(SHUT_WR))
        done.wait()
        close(guest)
        close(client)
    }
}

/// Read-only folders given to a direct-boot guest as disks made at start (volume name = tag, at /Volumes/TAG).
enum VMMShares {
    /// A disk made from the folder, readable only by this user, in `directory` (deleted with it).
    static func makeDisk(tag: String, folder: String, in directory: URL) throws -> String {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder, isDirectory: &isDir), isDir.boolValue else {
            throw UVMError.notFound("folder \(folder)")
        }
        #if os(macOS)
        let out = directory.appendingPathComponent("share-\(tag)")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        p.arguments = ["create", "-quiet", "-fs", "JHFS+", "-volname", tag, "-layout", "GPTSPUD", "-format", "UDTO",
                       "-srcfolder", folder, out.path]
        try p.run()
        p.waitUntilExit()
        let image = out.appendingPathExtension("cdr")
        guard p.terminationStatus == 0, FileManager.default.fileExists(atPath: image.path) else {
            throw UVMError("could not make a disk from \(folder)")
        }
        chmod(image.path, 0o600)
        return image.path
        #else
        throw UVMError("shared folders need macOS")
        #endif
    }
}
