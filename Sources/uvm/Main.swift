import ArgumentParser
import Foundation
import UVMCore
#if os(macOS) && arch(arm64)
import UVMVirtualization
#endif

@main
struct UVM: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "uvm",
        abstract: "Isolated, reproducible macOS VMs: build from a manifest, push and pull from OCI registries, run like containers.",
        version: uvmVersion,
        subcommands: [
            Run.self, Start.self, Restart.self, Exec.self, Copy.self, Shell.self, Stop.self, Kill.self, Wait.self, Remove.self, List.self, IP.self, Port.self, Logs.self,
            Build.self, Pull.self, Push.self, Images.self, Tag.self, RemoveImage.self, Inspect.self, Import.self, RecoveryCommand.self,
            Login.self, Logout.self, Prune.self, Bench.self, BackendsCommand.self, QEMUBackendCommand.self, VMMBackendCommand.self,
        ]
    )

    static func main() async {
        await MainActor.run { registerBackends() }
        do {
            var command = try parseAsRoot()
            if var async = command as? AsyncParsableCommand {
                try await async.run()
            } else {
                try command.run()
            }
            Foundation.exit(0)
        } catch let error as UVMError {
            fail(error)
        } catch let error as ExitCodeError {
            Foundation.exit(error.code)
        } catch {
            let code = exitCode(for: error)
            if code == .success {
                self.exit(withError: error)
            }
            if code == .validationFailure {
                FileHandle.standardError.write(Data((fullMessage(for: error) + "\n").utf8))
                Foundation.exit(ExitCode.usage.rawValue)
            }
            if error is CleanExit || error is ArgumentParser.ExitCode {
                self.exit(withError: error)
            }
            FileHandle.standardError.write(Data("uvm: error: \(error.localizedDescription)\n".utf8))
            Foundation.exit(ExitCode.failure.rawValue)
        }
    }

    static func fail(_ error: UVMError) -> Never {
        FileHandle.standardError.write(Data("uvm: error: \(error.description)\n".utf8))
        Foundation.exit(error.code.rawValue)
    }
}

typealias ExitCode = UVMCore.ExitCode

/// Thrown to exit with a specific status (for example a guest command's).
struct ExitCodeError: Error {
    var code: Int32
}

enum Console {
    static func info(_ message: String) {
        FileHandle.standardError.write(Data("\(message)\n".utf8))
    }

    static func output(_ message: String) {
        FileHandle.standardOutput.write(Data("\(message)\n".utf8))
    }

    static func progress(_ label: String) -> ProgressHandler {
        let state = ProgressState()
        return { p in
            guard state.shouldPrint(p) else { return }
            let percent = p.totalBytes > 0 ? Int(Double(p.completedBytes) / Double(p.totalBytes) * 100) : 100
            info("\(label) \(percent)% (\(ByteSize.format(p.completedBytes)) of \(ByteSize.format(p.totalBytes)), \(ByteSize.format(p.transferredBytes)) transferred)")
        }
    }
}

final class ProgressState: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date.distantPast
    func shouldPrint(_ p: TransferProgress) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        if p.completedBytes >= p.totalBytes || now.timeIntervalSince(last) > 3 {
            last = now
            return true
        }
        return false
    }
}

enum OutputFormat: String, ExpressibleByArgument, CaseIterable {
    case table, json
}

/// Measures phases for --timing.
final class Timing {
    private let start = Date()
    private var last = Date()
    private var phases: [(String, TimeInterval)] = []
    let enabled: Bool

    init(enabled: Bool) { self.enabled = enabled }

    func mark(_ phase: String) {
        let now = Date()
        phases.append((phase, now.timeIntervalSince(last)))
        last = now
    }

    private var guestLine: String?
    var backendLines: [String] = []

    /// Splits the boot into host start -> guest kernel -> agent started -> agent answered,
    /// from the times the agent reports (the guest clock starts from the host's).
    func guest(start: Date, info: AgentProtocol.Info) {
        guard let kernel = info.kernelBootTime, let agent = info.agentStartTime else { return }
        let s = start.timeIntervalSince1970
        let now = Date().timeIntervalSince1970
        func f(_ v: Double) -> String { String(format: "%.2f", v) }
        guestLine = "boot timeline: kernel at +\(f(kernel - s))s, agent started +\(f(agent - s))s, agent answered +\(f(now - s))s (macOS \(info.osVersion))"
    }

    func report() {
        guard enabled else { return }
        let parts = phases.map { "\($0.0) \(String(format: "%.2f", $0.1))s" }
        Console.info("timing: " + parts.joined(separator: ", ") + ", total \(String(format: "%.2f", Date().timeIntervalSince(start)))s")
        if let guestLine { Console.info(guestLine) }
        for line in backendLines { Console.info(line) }
    }
}

func openStore() throws -> Store { try Store() }

@MainActor
func registerBackends() {
    var list: [VMBackend] = []
    #if os(macOS) && arch(arm64)
    list.append(VZBackend())
    #endif
    let me = Executable.url
    let vmm = ExternalBackend(name: "vmm", program: me, architectures: [VMM.guestArch],
                              extraArguments: ["backend-vmm"], features: [.agent])
    vmm.direct = { config in
        Arch.normalize(config.arch) == VMM.guestArch && [BaseImage.hfsKCBoot, BaseImage.arm64Direct].contains(config.base?.layout ?? "")
    }
    vmm.availability = { VMM.unavailableReason() }
    vmm.imageFeatures = { config, features in
        guard let base = config.base else { return features.subtracting([.agent]) }
        if base.layout == BaseImage.arm64Direct { return features }
        return features.union(base.layout == BaseImage.hfsKCBoot ? [.ports, .shares] : [.shares])
    }
    vmm.imageMountPoint = { config, share in
        config.base?.layout == BaseImage.hfsKCBoot ? share.recoveryBaseMountPoint : nil
    }
    list.append(vmm)
    // QEMU runs as `uvm backend-qemu run ...` (the external backend contract).
    let qemu = ExternalBackend(name: "qemu", program: me, architectures: [Arch.amd64, Arch.arm64],
                              extraArguments: ["backend-qemu"], features: [.agent, .graphics])
    qemu.availability = { (try? QEMU.locate(arch: Arch.host)) == nil ? "QEMU is not installed" : nil }
    list.append(qemu)
    Backends.registry = list
}

func requireMacOS() throws {
    #if !(os(macOS) && arch(arm64))
    throw UVMError("this command needs macOS on Apple silicon")
    #endif
}

func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
