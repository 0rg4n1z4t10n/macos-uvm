import ArgumentParser
import Foundation
import UVMCore
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// The QEMU backend (Intel Macs: QEMU with Hypervisor.framework acceleration).
/// It follows the external backend contract in Backend.swift, so `uvm` runs
/// itself as the backend program: `uvm backend-qemu run --bundle DIR --control SOCKET`.
///
/// The bundle's firmware/ directory holds what the guest needs to boot (for
/// macOS on x86: OVMF_CODE.fd, OVMF_VARS.fd, OpenCore.img), and an optional
/// firmware/qemu.json {"args": [...]} adds or overrides QEMU arguments. The
/// guest agent is reached over a host-only TCP forward to guest port 7070.
struct QEMUBackendCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "backend-qemu", abstract: "QEMU VM backend (used by uvm itself).", shouldDisplay: false,
        subcommands: [RunQEMU.self])
}

struct RunQEMU: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "run")

    @Option var bundle: String
    @Option var control: String
    @Option var share: [String] = []
    @Flag var graphics = false
    @Flag var recovery = false

    func run() async throws {
        let dir = URL(fileURLWithPath: bundle)
        let vm = VMBundle(url: dir)
        let config = try vm.config()
        guard share.isEmpty else { throw UVMError("the qemu backend doesn't support shared folders yet") }
        let qemu = try QEMU.locate(arch: Arch.normalize(config.arch))
        let agentPort = try QEMU.freePort()
        let qmpPath = try ControlSocket.path(for: dir, name: "qmp-\(getpid())") + ".qmp"
        unlink(qmpPath)
        var args = QEMU.arguments(config: config, bundle: vm, agentPort: agentPort, qmp: qmpPath, graphics: graphics)
        args += QEMU.extraArguments(bundle: vm)

        let p = Process()
        p.executableURL = qemu
        p.arguments = args
        p.standardInput = FileHandle.nullDevice
        try p.run()
        let server = QEMUControl(process: p, qmpPath: qmpPath, agentPort: agentPort)
        // Wait for QMP, then serve the control socket until QEMU exits.
        let deadline = Date().addingTimeInterval(30)
        while !server.connectQMP(), Date() < deadline, p.isRunning { usleep(50_000) }
        guard p.isRunning else { throw UVMError("qemu exited at start (status \(p.terminationStatus))") }
        try server.serve(control: control)
        p.waitUntilExit()
        unlink(control)
        unlink(qmpPath)
        throw ExitCodeError(code: p.terminationStatus == 0 || server.stoppedCleanly ? 0 : ExitCode.failure.rawValue)
    }
}

enum QEMU {
    static func locate(arch: String) throws -> URL {
        let name = arch == Arch.amd64 ? "qemu-system-x86_64" : "qemu-system-aarch64"
        let exe = Executable.url.deletingLastPathComponent()
        var dirs = [exe.deletingLastPathComponent().appendingPathComponent("libexec/macos-uvm/qemu/bin").path,
                    "/usr/local/libexec/macos-uvm/qemu/bin"]
        if let env = ProcessInfo.processInfo.environment["UVM_QEMU_DIR"] { dirs.insert(env, at: 0) }
        dirs += (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        for d in dirs {
            let path = "\(d)/\(name)"
            if FileManager.default.isExecutableFile(atPath: path) { return URL(fileURLWithPath: path) }
        }
        throw UVMError.notFound("\(name) (set UVM_QEMU_DIR)")
    }

    static var accelerator: String {
        #if os(macOS)
        return "hvf"
        #else
        return FileManager.default.fileExists(atPath: "/dev/kvm") ? "kvm" : "tcg"
        #endif
    }

    static func freePort() throws -> UInt16 {
        #if canImport(Darwin)
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        #else
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        guard fd >= 0 else { throw UVMError("socket() failed") }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, len) == 0 && getsockname(fd, $0, &len) == 0 }
        }
        guard ok else { throw UVMError("cannot pick a free port") }
        return UInt16(bigEndian: addr.sin_port)
    }

    /// Default arguments. For x86 macOS guests these follow what OSX-KVM uses
    /// (q35, Penryn-compatible CPU flags, AHCI disk, vmxnet3 network, Apple SMC).
    static func arguments(config: VMConfig, bundle: VMBundle, agentPort: UInt16, qmp: String, graphics: Bool) -> [String] {
        let fw = bundle.url.appendingPathComponent("firmware")
        let mem = max(1, config.memorySize / (1024 * 1024))
        var a: [String] = ["-name", "uvm", "-accel", accelerator, "-m", "\(mem)M", "-smp", "\(config.cpuCount)",
                           "-qmp", "unix:\(qmp),server=on,wait=off", "-no-user-config", "-nodefaults"]
        let mac = config.macAddress ?? VMConfig.randomMACAddress()
        let net = "user,id=net0,restrict=off,hostfwd=tcp:127.0.0.1:\(agentPort)-:\(AgentProtocol.port)"
        if Arch.normalize(config.arch) == Arch.amd64 {
            a += ["-machine", "q35", "-cpu", accelerator == "tcg" ? "Penryn" : "host,vendor=GenuineIntel,+invtsc,vmware-cpuid-freq=on",
                  "-device", "isa-applesmc,osk=\(AppleSMC.osk() ?? "")",
                  "-smbios", "type=2", "-device", "ich9-ahci,id=sata",
                  "-usb", "-device", "usb-ehci,id=ehci", "-device", "usb-kbd,bus=ehci.0", "-device", "usb-tablet,bus=ehci.0",
                  "-netdev", net, "-device", "vmxnet3,netdev=net0,mac=\(mac)"]
            let code = fw.appendingPathComponent("OVMF_CODE.fd").path
            let vars = fw.appendingPathComponent("OVMF_VARS.fd").path
            if FileManager.default.fileExists(atPath: code) {
                a += ["-drive", "if=pflash,format=raw,readonly=on,file=\(code)", "-drive", "if=pflash,format=raw,file=\(vars)"]
            }
            let opencore = fw.appendingPathComponent("OpenCore.img").path
            if FileManager.default.fileExists(atPath: opencore) {
                a += ["-drive", "id=OpenCore,if=none,format=raw,file=\(opencore)", "-device", "ide-hd,bus=sata.2,drive=OpenCore"]
            }
            a += ["-drive", "id=Disk,if=none,format=raw,cache=unsafe,discard=unmap,file=\(bundle.diskURL.path)",
                  "-device", "ide-hd,bus=sata.4,drive=Disk"]
        } else {
            a += ["-machine", "virt", "-cpu", accelerator == "tcg" ? "max" : "host",
                  "-netdev", net, "-device", "virtio-net-pci,netdev=net0,mac=\(mac)",
                  "-drive", "if=virtio,format=raw,file=\(bundle.diskURL.path)"]
        }
        a += graphics ? ["-device", "VGA,vgamem_mb=128", "-display", "cocoa"] : ["-device", "VGA,vgamem_mb=128", "-display", "none"]
        a += ["-serial", "file:\(bundle.url.appendingPathComponent("serial.log").path)"]
        return a
    }

    static func extraArguments(bundle: VMBundle) -> [String] {
        let url = bundle.url.appendingPathComponent("firmware/qemu.json")
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let args = obj["args"] as? [String] else { return [] }
        return args.map { $0.replacingOccurrences(of: "$BUNDLE", with: bundle.url.path) }
    }
}

/// Reads Apple's SMC "OSK0"/"OSK1" keys on a real Mac (macOS on Intel guests
/// checks them). Only on Apple hardware, which is also what macOS's licence allows.
enum AppleSMC {
    static func osk() -> String? {
        if let env = ProcessInfo.processInfo.environment["UVM_APPLE_SMC_OSK"], !env.isEmpty { return env }
        let helper = "/usr/local/libexec/macos-uvm/smc-osk"
        guard FileManager.default.isExecutableFile(atPath: helper) else { return nil }
        // smc-osk writes the 64 key bytes to a file (mode 600) and prints only a checksum.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-osk-\(getpid())")
        defer { try? FileManager.default.removeItem(at: file) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: helper)
        p.arguments = [file.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        p.waitUntilExit()
        guard p.terminationStatus == 0, let data = FileManager.default.contents(atPath: file.path), data.count == 64 else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

/// Serves the control socket for a QEMU process, translating to QMP and the agent's TCP forward.
final class QEMUControl: @unchecked Sendable {
    let process: Process
    let qmpPath: String
    let agentPort: UInt16
    private var qmpFD: Int32 = -1
    private let lock = NSLock()
    private(set) var stoppedCleanly = false

    init(process: Process, qmpPath: String, agentPort: UInt16) {
        self.process = process
        self.qmpPath = qmpPath
        self.agentPort = agentPort
    }

    func connectQMP() -> Bool {
        guard let fd = try? UnixSocket.connect(path: qmpPath) else { return false }
        _ = readLine(fd: fd, limit: 65536) // greeting
        qmpFD = fd
        return (try? qmp("qmp_capabilities")) != nil
    }

    @discardableResult
    func qmp(_ command: String) throws -> String {
        lock.lock(); defer { lock.unlock() }
        guard qmpFD >= 0 else { throw UVMError("QMP not connected") }
        try FD.writeAll(qmpFD, Data("{\"execute\":\"\(command)\"}\n".utf8))
        while let line = readLine(fd: qmpFD, limit: 1 << 20) {
            if line.contains("\"return\"") { return line }
            if line.contains("\"error\"") { throw UVMError("QMP \(command): \(line)") }
        }
        throw UVMError("QMP closed")
    }

    func serve(control: String) throws {
        let listener = try UnixSocket.listen(path: control)
        Thread.detachNewThread { [self] in
            while process.isRunning {
                let client = accept(listener, nil, nil)
                if client < 0 { continue }
                Thread.detachNewThread { self.handle(client) }
            }
        }
    }

    private func reply(_ fd: Int32, _ s: String) { try? FD.writeAll(fd, Data((s + "\n").utf8)) }

    private func handle(_ client: Int32) {
        guard let line = readLine(fd: client) else { close(client); return }
        switch line.trimmingCharacters(in: .whitespaces) {
        case "STATUS":
            reply(client, process.isRunning ? "running" : "stopped"); close(client)
        case "PAUSE":
            reply(client, (try? qmp("stop")) != nil ? "OK" : "ERR pause failed"); close(client)
        case "RESUME":
            reply(client, (try? qmp("cont")) != nil ? "OK" : "ERR resume failed"); close(client)
        case "KILL":
            reply(client, "OK"); close(client)
            _ = try? qmp("quit")
            process.terminate()
        case "STOP":
            reply(client, "OK"); close(client)
            stoppedCleanly = true
            if let fd = try? connectAgent() { AgentClient.sync(FrameChannel(fd: fd)) }
            if let fd = try? connectAgent() {
                let channel = FrameChannel(fd: fd)
                try? AgentClient.shutdown(channel)
            } else {
                _ = try? qmp("system_powerdown")
            }
        case "AGENT":
            do {
                let guest = try connectAgent()
                reply(client, "OK")
                let group = DispatchGroup()
                group.enter()
                Thread.detachNewThread {
                    FD.pump(from: client, to: guest)
                    shutdown(guest, Int32(SHUT_WR))
                    group.leave()
                }
                FD.pump(from: guest, to: client)
                shutdown(client, Int32(SHUT_WR))
                group.wait()
                close(guest)
                close(client)
            } catch {
                reply(client, "ERR guest agent unavailable: \(error)"); close(client)
            }
        default:
            reply(client, "ERR unknown command"); close(client)
        }
    }

    func connectAgent() throws -> Int32 {
        #if canImport(Darwin)
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        #else
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        guard fd >= 0 else { throw UVMError("socket() failed") }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = agentPort.bigEndian
        let r = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Glue_connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard r == 0 else { close(fd); throw UVMError("agent port not reachable") }
        // QEMU's user network accepts the connection even when nothing listens in the
        // guest; a ping tells the difference, so callers retry on failure.
        return fd
    }
}

@inline(__always) func Glue_connect(_ fd: Int32, _ a: UnsafePointer<sockaddr>, _ l: socklen_t) -> Int32 {
    #if canImport(Darwin)
    return Darwin.connect(fd, a, l)
    #else
    return Glibc.connect(fd, a, l)
    #endif
}
