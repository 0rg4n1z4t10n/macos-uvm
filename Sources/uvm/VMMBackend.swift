import ArgumentParser
import Foundation
import UVMCore
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// The Intel backend: uvm-vmm-core (hyperkit on Hypervisor.framework) with bhyve UEFI and OpenCore,
/// run as `uvm backend-vmm run --bundle DIR --control SOCKET` (the external backend contract).
/// Plain images reach uvm-agent over guest vsock 7070; recovery-based images (config.base) are
/// driven through the serial shell on com1 (vmm/recovery/shell.sh).
struct VMMBackendCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "backend-vmm", abstract: "Intel VMM backend (used by uvm itself).", shouldDisplay: false,
        subcommands: [RunVMM.self, VMMFeatures.self])
}

struct VMMFeatures: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "features")

    func run() throws {
        print(BackendFeature.agent.rawValue)
    }
}

struct RunVMM: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "run")

    @Option var bundle: String
    @Option var control: String
    @Option var share: [String] = []
    @Option var publish: [String] = []
    @Flag var graphics = false
    @Flag var recovery = false

    func run() async throws {
        let instance = VMBundle(url: URL(fileURLWithPath: bundle))
        if instance.hasDirectBoot {
            let session = try DirectBootSession(bundle: instance, control: control, shares: share, ports: publish, graphics: graphics,
                                                recovery: recovery)
            throw ExitCodeError(code: try session.run())
        }
        guard publish.isEmpty else { throw UVMError.usage("this image's base is too old to publish ports: build the image again") }
        #if os(macOS)
        let session = try VMMSession(bundle: VMBundle(url: URL(fileURLWithPath: bundle)), control: control,
                                     shares: share, graphics: graphics, recovery: recovery)
        throw ExitCodeError(code: try session.run())
        #else
        throw UVMError("the vmm backend runs on Intel Macs only")
        #endif
    }
}

enum VMM {
    static let coreName = "uvm-vmm-core"

    static func locateCore() -> URL? {
        let fm = FileManager.default
        if let env = ProcessInfo.processInfo.environment["UVM_VMM_CORE"], !env.isEmpty {
            return fm.isExecutableFile(atPath: env) ? URL(fileURLWithPath: env) : nil
        }
        let exe = Executable.url.deletingLastPathComponent()
        let dirs = [exe, exe.deletingLastPathComponent().appendingPathComponent("libexec/macos-uvm"),
                    URL(fileURLWithPath: "/usr/local/libexec/macos-uvm")]
        return dirs.map { $0.appendingPathComponent(coreName) }.first { fm.isExecutableFile(atPath: $0.path) }
    }

    /// The guests it runs: those of this Mac's processor. UVM_VMM_ARCH sets it for tests with a stand-in uvm-start.
    static var guestArch: String {
        ProcessInfo.processInfo.environment["UVM_VMM_ARCH"].map(Arch.normalize) ?? Arch.host
    }

    static func unavailableReason() -> String? {
        #if os(macOS)
        if Arch.host == Arch.arm64 {
            return DirectBootSession.locateStart() == nil ? "uvm-start for Apple silicon is not installed (set UVM_START)" : nil
        }
        return locateCore() == nil ? "\(coreName) is not installed (set UVM_VMM_CORE)" : nil
        #else
        return ProcessInfo.processInfo.environment["UVM_START"] == nil ? "runs on Intel Macs only" : nil
        #endif
    }

    struct Disk: Equatable {
        var path: String
        var readOnly: Bool
    }

    static func coreArguments(cpus: Int, memoryMB: Int, openCore: String, disk: String, extraDisks: [Disk],
                              firmware: String, framebuffer: (width: Int, height: Int)?, vsockDirectory: String?) throws -> [String] {
        var a = ["-A", "-H", "-P", "-u", "-w", "-c", String(cpus), "-m", "\(memoryMB)M",
                 "-s", "0:0,hostbridge", "-s", "2,ahci-hd,\(openCore)", "-s", "3,ahci-hd,\(disk)"]
        if let fb = framebuffer { a += ["-s", "4,fbuf,w=\(fb.width),h=\(fb.height)"] }
        var slot = 5
        for d in extraDisks {
            guard slot < 31 else { throw UVMError("too many disks for the vmm backend") }
            a += ["-s", "\(slot),ahci-hd,\(d.path)\(d.readOnly ? ",ro" : "")"]
            slot += 1
        }
        if let vsockDirectory {
            guard slot < 31 else { throw UVMError("too many disks for the vmm backend") }
            a += ["-s", "\(slot),virtio-sock,guest_cid=3,path=\(vsockDirectory)"]
        }
        a += ["-s", "31,lpc", "-l", "com1,stdio", "-f", "bootrom,\(firmware)"]
        return a
    }

    /// The installed opencore.img carries placeholder memory sizes (mkopencore.py --memory-template);
    /// they are written over in place, padded with spaces so the FAT file keeps its length.
    static func patchOpenCoreMemory(_ image: URL, memoryMB: Int) throws {
        guard let fh = FileHandle(forUpdatingAtPath: image.path) else { throw UVMError("cannot open \(image.path)") }
        defer { fh.closeFile() }
        let data = fh.readDataToEndOfFile()
        for (placeholder, value) in [("999999", memoryMB), ("99999999999999", memoryMB << 20)] {
            let find = Data("<integer>\(placeholder)</integer>".utf8)
            let repl = "<integer>\(value)</integer>"
            guard let r = data.range(of: find), repl.utf8.count <= find.count else {
                throw UVMError("\(image.path) has no memory placeholder \(placeholder)")
            }
            fh.seek(toFileOffset: UInt64(r.lowerBound - data.startIndex))
            fh.write(Data((repl + String(repeating: " ", count: find.count - repl.utf8.count)).utf8))
        }
    }
}

final class VMMSession: @unchecked Sendable {
    let bundle: VMBundle
    let config: VMConfig
    let control: String
    let isRecoveryImage: Bool
    /// Read-only folders, each given to the guest as a disk made at start (volume name = tag),
    /// readable only by this user and deleted with the run directory.
    let shares: [(tag: String, path: String)]
    let runDirectory: URL
    let pause: VMPause
    let shell: SerialShell?
    private let process = Process()
    private let stdinPipe = Pipe()
    private let stdoutPipe = Pipe()
    private let lock = NSLock()
    private let writeLock = NSLock()
    private var stopRequested = false
    private var haltSent = false
    private var kernelSeenAt: Date?
    private var shellReadyAt: Date?
    private var dataReady = false
    private var dataWaitStarted = false
    private var vsockDirectory: String?
    private var signalSources: [DispatchSourceSignal] = []

    init(bundle: VMBundle, control: String, shares: [String], graphics: Bool, recovery: Bool) throws {
        self.bundle = bundle
        self.control = control
        config = try bundle.config()
        guard Arch.normalize(config.arch) == Arch.amd64 else {
            throw UVMError("the vmm backend runs amd64 guests; this image is \(config.arch)")
        }
        isRecoveryImage = config.base != nil
        guard shares.isEmpty || isRecoveryImage else { throw UVMError("the vmm backend shares folders only with recovery-based images") }
        self.shares = try shares.map { spec in
            guard let eq = spec.firstIndex(of: "=") else { throw UVMError.usage("bad share \(spec)") }
            var path = String(spec[spec.index(after: eq)...])
            guard path.hasSuffix(":ro") else {
                throw UVMError.usage("this image's base is too old to share folders to write to: build the image again, or add :ro (\(spec))")
            }
            path.removeLast(3)
            let tag = String(spec[..<eq])
            guard !tag.isEmpty, tag.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." }) else {
                throw UVMError.usage("share tags for the vmm backend use letters, digits, '-', '_' and '.' (\(tag))")
            }
            return (tag, path)
        }
        if recovery, !isRecoveryImage { throw UVMError("--recovery is not supported by the vmm backend yet") }
        if graphics { FileHandle.standardError.write(Data("uvm-vmm: no window yet; the framebuffer is headless\n".utf8)) }
        runDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-vmm-\(getpid())")
        pause = VMPause(directory: runDirectory)
        var shell: SerialShell?
        if isRecoveryImage {
            let pipe = stdinPipe
            let writeLock = writeLock
            shell = SerialShell(write: { line in
                VMMSession.write(line.hasSuffix("\n") ? line : line + "\n", to: pipe, lock: writeLock)
            })
        }
        self.shell = shell
    }

    func run() throws -> Int32 {
        let fm = FileManager.default
        guard let core = VMM.locateCore() else { throw UVMError("\(VMM.coreName) is not installed (set UVM_VMM_CORE)") }
        let coreDir = core.deletingLastPathComponent()
        func pick(_ inBundle: String, _ installed: String) -> String {
            let b = bundle.url.appendingPathComponent(inBundle).path
            return fm.fileExists(atPath: b) ? b : coreDir.appendingPathComponent(installed).path
        }
        let firmware = pick("firmware/fw.fd", "firmware/BHYVE.fd")
        let disk = bundle.diskURL.path
        let extraDisks = config.disks.map { VMM.Disk(path: bundle.diskURL(named: $0.name).path, readOnly: $0.readOnly) }
        for f in [firmware, disk] + extraDisks.map(\.path) where !fm.fileExists(atPath: f) {
            throw UVMError("\(f) is missing")
        }
        try? fm.removeItem(at: runDirectory)
        try fm.createDirectory(at: runDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: runDirectory) }
        var shareDisks: [VMM.Disk] = []
        for share in shares {
            shareDisks.append(VMM.Disk(path: try makeShareDisk(tag: share.tag, folder: share.path), readOnly: true))
        }
        let memoryMB = Int(config.memorySize >> 20)
        let openCore = try openCoreImage(coreDir: coreDir, memoryMB: memoryMB)
        if !isRecoveryImage {
            let dir = runDirectory.appendingPathComponent("vsock")
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            vsockDirectory = dir.path
        }
        let args = try VMM.coreArguments(
            cpus: config.cpuCount, memoryMB: memoryMB, openCore: openCore, disk: disk, extraDisks: extraDisks + shareDisks,
            firmware: firmware, framebuffer: isRecoveryImage ? nil : (config.display.width, config.display.height),
            vsockDirectory: vsockDirectory)

        process.executableURL = core
        process.arguments = args
        process.environment = ProcessInfo.processInfo.environment.merging(pause.environment) { _, ours in ours }
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        do { try process.run() } catch { throw UVMError("cannot start \(core.path): \(error)") }
        signal(SIGPIPE, SIG_IGN)
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .global())
            source.setEventHandler { [self] in requestStop() }
            source.resume()
            signalSources.append(source)
        }

        let consoleDone = DispatchSemaphore(value: 0)
        Thread.detachNewThread { [self] in
            readConsole()
            consoleDone.signal()
        }
        for after in [45.0, 90.0] {
            DispatchQueue.global().asyncAfter(deadline: .now() + after) { [self] in
                guard process.isRunning, !kernelSeen else { return }
                FileHandle.standardError.write(Data("uvm-vmm: no kernel after \(Int(after)) s: Enter at OpenCore's menu\n".utf8))
                VMMSession.write("\r", to: stdinPipe, lock: writeLock)
            }
        }

        let listener: Int32
        do { listener = try UnixSocket.listen(path: control) } catch {
            process.terminate()
            process.waitUntilExit()
            throw error
        }
        Thread.detachNewThread { [self] in serve(listener) }

        process.waitUntilExit()
        close(listener)
        unlink(control)
        _ = consoleDone.wait(timeout: .now() + 2)
        let status = process.terminationStatus
        let clean = locked { stopRequested }
        if !clean, status > 2 {
            FileHandle.standardError.write(Data("uvm-vmm: \(VMM.coreName) exited with status \(status)\n".utf8))
            return status
        }
        return 0
    }

    private func openCoreImage(coreDir: URL, memoryMB: Int) throws -> String {
        let fm = FileManager.default
        let own = bundle.url.appendingPathComponent("firmware/opencore.img")
        if fm.fileExists(atPath: own.path) { return own.path }
        var names = ["opencore.img"]
        if isRecoveryImage { names.insert("opencore-recovery.img", at: 0) }
        guard let template = names.map({ coreDir.appendingPathComponent($0) }).first(where: { fm.fileExists(atPath: $0.path) }) else {
            throw UVMError("\(coreDir.appendingPathComponent("opencore.img").path) is missing")
        }
        let img = runDirectory.appendingPathComponent("opencore.img")
        try? fm.removeItem(at: img)
        do { try fm.copyItem(at: template, to: img) } catch { throw UVMError("cannot copy \(template.path): \(error)") }
        try VMM.patchOpenCoreMemory(img, memoryMB: memoryMB)
        return img.path
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private var kernelSeen: Bool { locked { kernelSeenAt != nil } }

    static func write(_ text: String, to pipe: Pipe, lock: NSLock) {
        lock.lock()
        defer { lock.unlock() }
        try? FD.writeAll(pipe.fileHandleForWriting.fileDescriptor, Data(text.utf8))
    }

    private func readConsole() {
        let fd = stdoutPipe.fileHandleForReading.fileDescriptor
        var pending = Data()
        while let chunk = try? FD.read(fd, max: 65536) {
            try? FD.writeAll(STDOUT_FILENO, chunk)
            pending.append(chunk)
            while let nl = pending.firstIndex(of: 10) {
                var line = String(decoding: pending[pending.startIndex..<nl], as: UTF8.self)
                pending.removeSubrange(pending.startIndex...nl)
                if line.hasSuffix("\r") { line.removeLast() }
                consoleLine(line)
            }
        }
        if !pending.isEmpty { consoleLine(String(decoding: pending, as: UTF8.self)) }
    }

    private func consoleLine(_ line: String) {
        if line.contains("Darwin Kernel") || line.contains("UVM-INIT") {
            locked { if kernelSeenAt == nil { kernelSeenAt = Date() } }
        }
        shell?.feed(line)
        if line.contains("UVM-SHELL ready") {
            let start: Bool = locked {
                if shellReadyAt == nil { shellReadyAt = Date() }
                defer { dataWaitStarted = true }
                return !dataWaitStarted
            }
            if start { Thread.detachNewThread { [self] in waitForDataDisks() } }
        }
    }

    private func makeShareDisk(tag: String, folder: String) throws -> String {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder, isDirectory: &isDir), isDir.boolValue else {
            throw UVMError.notFound("folder \(folder)")
        }
        let out = runDirectory.appendingPathComponent("share-\(tag)")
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
    }

    /// The guest mounts the data disks a little after its shell starts; commands
    /// wait for them so nothing is written to the throwaway root by mistake.
    private func waitForDataDisks() {
        guard let shell else { return }
        if !config.disks.isEmpty || !shares.isEmpty {
            var checks = config.disks.isEmpty ? [] : ["ls /Volumes/*/uvm-session >/dev/null 2>&1"]
            checks += shares.map { "[ -d '/Volumes/\($0.tag)' ]" }
            let script = "for i in $(seq 1200); do \(checks.joined(separator: " && ")) && exit 0; sleep 0.25; done; exit 1\n"
            let status = (try? shell.run(Data(script.utf8), timeout: 330) { _ in }) ?? 1
            if status != 0 { FileHandle.standardError.write(Data("uvm-vmm: the guest did not mount its disks in time\n".utf8)) }
        }
        locked {
            dataReady = true
            shellReadyAt = Date()
        }
    }

    private func requestStop() {
        let sendHalt: Bool = locked {
            stopRequested = true
            let first = !haltSent
            haltSent = true
            return first
        }
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        guard let shell else {
            kill(pid, SIGTERM)
            return
        }
        guard sendHalt else { return }
        Thread.detachNewThread {
            _ = try? shell.run(Data("sync; (halt -q || shutdown -h now) >/dev/null 2>&1 &\n".utf8), timeout: 10, output: { _ in })
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) { [self] in
            if process.isRunning { kill(pid, SIGTERM) }
        }
    }

    private func serve(_ listener: Int32) {
        while process.isRunning {
            let client = accept(listener, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                return
            }
            Thread.detachNewThread { [self] in handle(client) }
        }
    }

    private func reply(_ fd: Int32, _ s: String) { try? FD.writeAll(fd, Data((s + "\n").utf8)) }

    private func signalCore(_ sig: Int32) -> String {
        kill(process.processIdentifier, sig) == 0 ? "OK" : "ERR \(String(cString: strerror(errno)))"
    }

    private func handle(_ client: Int32) {
        guard let line = readLine(fd: client) else { close(client); return }
        switch line.trimmingCharacters(in: .whitespaces) {
        case "STATUS":
            reply(client, process.isRunning ? "running" : "stopped"); close(client)
        case "STOP":
            reply(client, "OK"); close(client)
            requestStop()
        case "KILL":
            locked { stopRequested = true }
            reply(client, "OK"); close(client)
            _ = signalCore(SIGQUIT)
        case "PAUSE":
            reply(client, pause.pause(pid: process.isRunning ? process.processIdentifier : nil)); close(client)
        case "RESUME":
            reply(client, pause.resume(pid: process.isRunning ? process.processIdentifier : nil)); close(client)
        case "AGENT":
            if let shell {
                guard shell.isReady, locked({ dataReady }) else { reply(client, "ERR guest shell not ready yet"); close(client); return }
                reply(client, "OK")
                AgentBridge.serve(FrameChannel(fd: client), shell: shell, info: agentInfo())
            } else {
                guard let guest = connectGuestVsock() else { reply(client, "ERR guest vsock not reachable"); close(client); return }
                reply(client, "OK")
                bridge(client, guest)
            }
        case let other:
            reply(client, "ERR unknown command \(other)"); close(client)
        }
    }

    private func agentInfo() -> AgentProtocol.Info {
        let (kernel, ready) = locked { (kernelSeenAt, shellReadyAt) }
        return AgentProtocol.Info(version: AgentProtocol.version,
                                  osVersion: config.osVersion ?? config.base?.osVersion ?? "",
                                  hostname: "uvm-recovery",
                                  kernelBootTime: kernel?.timeIntervalSince1970,
                                  agentStartTime: ready?.timeIntervalSince1970)
    }

    private func connectGuestVsock() -> Int32? {
        guard let dir = vsockDirectory, let fd = try? UnixSocket.connect(path: dir + "/connect") else { return nil }
        let hello = String(format: "%08x.%08x\n", UInt32(3), AgentProtocol.port)
        guard (try? FD.writeAll(fd, Data(hello.utf8))) != nil else { close(fd); return nil }
        return fd
    }

    private func bridge(_ client: Int32, _ guest: Int32) {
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
