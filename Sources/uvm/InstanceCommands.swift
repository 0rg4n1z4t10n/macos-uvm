import ArgumentParser
import Foundation
import UVMCore
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

struct Exec: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Run a command in a running instance (stdin is passed through).")

    @Option(name: [.customShort("u"), .long], help: "Guest user (default: the image's user).") var user: String?
    @Option(name: [.customShort("e"), .customLong("env")], help: "Environment variable, KEY=VALUE.") var env: [String] = []
    @Option(name: [.customShort("w"), .long], help: "Working directory in the guest.") var workdir: String?
    @Flag(name: [.customShort("t"), .long], help: "Allocate a terminal.") var tty = false
    @Argument(help: "Instance name.") var name: String
    @Argument(parsing: .captureForPassthrough, help: "Command and arguments (after --).") var command: [String] = []

    func run() async throws {
        let store = try openStore()
        let instance = try store.instance(name)
        guard instance.state == .running else { throw UVMError("instance \(name) is not running", tag: "not-running") }
        try requireAgent(instance)
        let argv = command.first == "--" ? Array(command.dropFirst()) : command
        guard !argv.isEmpty else { throw UVMError.usage("no command given") }
        let config = try instance.bundle.config()
        let request = AgentProtocol.Request(op: .exec, argv: argv, env: try parseEnv(env), user: user ?? config.defaultUser,
                                            cwd: workdir, tty: tty && isatty(0) != 0)
        let path = ControlSocket.path(for: instance.bundle.url, name: name)
        let status = try await Task.detached {
            try AgentClient.exec(try ControlSocket.openAgent(path), request, io: .init(stdin: 0))
        }.value
        throw ExitCodeError(code: status)
    }
}

struct Shell: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Open an interactive login shell in a running instance.")

    @Option(name: [.customShort("u"), .long], help: "Guest user (default: the image's user).") var user: String?
    @Argument(help: "Instance name.") var name: String

    func run() async throws {
        let store = try openStore()
        let instance = try store.instance(name)
        guard instance.state == .running else { throw UVMError("instance \(name) is not running", tag: "not-running") }
        try requireAgent(instance)
        let config = try instance.bundle.config()
        let request = AgentProtocol.Request(op: .exec, argv: [], user: user ?? config.defaultUser, tty: isatty(0) != 0)
        let path = ControlSocket.path(for: instance.bundle.url, name: name)
        let status = try await Task.detached {
            try AgentClient.exec(try ControlSocket.openAgent(path), request, io: .init(stdin: 0))
        }.value
        throw ExitCodeError(code: status)
    }
}

/// Fails with a clear message when the instance's backend has no agent connection.
func requireAgent(_ instance: Instance) throws {
    guard instance.meta.agentReachable == false else { return }
    let backend = instance.meta.backend ?? "VM"
    throw UVMError.usage("instance \(instance.name) runs on the \(backend) backend, which \(BackendFeature.agent.missingMessage)")
}

/// Waits for an instance's owning process to release it.
func waitUntilStopped(_ store: Store, _ name: String, timeout: TimeInterval) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        guard let inst = try? store.instance(name) else { return true }
        if inst.state != .running { return true }
        try? await Task.sleep(nanoseconds: 200_000_000)
    }
    return false
}

func stopInstance(_ store: Store, _ inst: Instance, force: Bool, timeout: Double) async throws {
    guard inst.state == .running else { return }
    let path = ControlSocket.path(for: inst.bundle.url, name: inst.name)
    if (try? ControlSocket.command(path, force ? "KILL" : "STOP")) == nil, let pid = inst.meta.pid, pid > 0 {
        // Control socket gone: signal the owning process instead.
        kill(pid, force ? SIGKILL : SIGTERM)
    }
    if await waitUntilStopped(store, inst.name, timeout: force ? 15 : timeout + 15) { return }
    if !force, let pid = inst.meta.pid, pid > 0 {
        _ = try? ControlSocket.command(path, "KILL")
        if await waitUntilStopped(store, inst.name, timeout: 15) { return }
        kill(pid, SIGKILL)
        if await waitUntilStopped(store, inst.name, timeout: 10) { return }
    }
    throw UVMError("instance \(inst.name) did not stop")
}

struct Stop: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Stop running instances (clean shutdown, forced after a timeout).")

    @Flag(name: [.customShort("f"), .long], help: "Turn the VM off immediately.") var force = false
    @Option(name: .long, help: "Seconds to wait for a clean shutdown.") var timeout: Double = 60
    @Argument(help: "Instance names.") var names: [String]

    func run() async throws {
        let store = try openStore()
        for name in names {
            let inst = try store.instance(name)
            try await stopInstance(store, inst, force: force, timeout: timeout)
        }
    }
}

struct Remove: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "rm", abstract: "Delete instances.")

    @Flag(name: [.customShort("f"), .long], help: "Stop running instances first, and ignore missing ones.") var force = false
    @Argument(help: "Instance names.") var names: [String]

    func run() async throws {
        let store = try openStore()
        for name in names {
            let inst: Instance
            do {
                inst = try store.instance(name)
            } catch let e as UVMError where e.code == .notFound && force {
                continue
            }
            if inst.state == .running {
                guard force else { throw UVMError("instance \(name) is running; stop it first or use rm -f", tag: "running") }
                try await stopInstance(store, inst, force: true, timeout: 0)
            }
            try store.deleteInstanceFiles(name)
        }
    }
}

struct InstanceRow: Codable {
    var name: String
    var image: String
    var state: String
    var pid: Int32?
    var created: String
    var cpus: Int
    var memory_bytes: UInt64
    var ephemeral: Bool
    var boot_seconds: Double?
}

struct List: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "ls", abstract: "List instances.", aliases: ["ps"])

    @Flag(name: [.customShort("a"), .long], help: "Include stopped instances.") var all = false
    @Option(name: .long, help: "table or json.") var format: OutputFormat = .table

    func run() async throws {
        let store = try openStore()
        let rows = store.instances().filter { all || $0.state == .running }.map { inst -> InstanceRow in
            let config = try? inst.bundle.config()
            return InstanceRow(name: inst.name, image: inst.meta.image, state: inst.state.rawValue,
                               pid: inst.state == .running ? inst.meta.pid : nil, created: iso(inst.meta.created),
                               cpus: config?.cpuCount ?? 0, memory_bytes: config?.memorySize ?? 0,
                               ephemeral: inst.meta.ephemeral, boot_seconds: inst.meta.bootSeconds)
        }
        switch format {
        case .json:
            Console.output(String(decoding: try JSON.encoder().encode(rows), as: UTF8.self))
        case .table:
            Table.print(["NAME", "IMAGE", "STATE", "BOOT", "CPUS", "MEMORY", "CREATED"], rows.map {
                [$0.name, $0.image, $0.state, $0.boot_seconds.map { String(format: "%.1fs", $0) } ?? "-",
                 String($0.cpus), ByteSize.format($0.memory_bytes), $0.created]
            })
        }
    }
}

struct IP: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Print the IP address of a running instance (for SSH).")

    @Option(name: .long, help: "Seconds to wait for a DHCP lease.") var wait: Double = 60
    @Argument(help: "Instance name.") var name: String

    func run() async throws {
        let store = try openStore()
        let inst = try store.instance(name)
        guard let mac = try inst.bundle.config().macAddress else { throw UVMError("instance has no MAC address") }
        let deadline = Date().addingTimeInterval(wait)
        repeat {
            if let ip = DHCPLeases.ip(forMAC: mac) {
                Console.output(ip)
                return
            }
            try await Task.sleep(nanoseconds: 500_000_000)
        } while Date() < deadline
        throw UVMError.notFound("IP address for \(name)")
    }
}

struct Logs: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Print the guest agent log of a running instance, or its console output.",
        discussion: "Without an agent connection (for example on the vmm backend) it prints the console output.")

    @Flag(name: .long, help: "Print the VM's console (serial) output and the backend's messages.") var console = false
    @Argument(help: "Instance name.") var name: String

    func run() async throws {
        let store = try openStore()
        let inst = try store.instance(name)
        if console || inst.meta.agentReachable == false {
            guard let data = FileManager.default.contents(atPath: inst.logURL.path) else {
                throw UVMError.notFound("console log of \(name)")
            }
            FileHandle.standardOutput.write(data)
            return
        }
        guard inst.state == .running else { throw UVMError("instance \(name) is not running", tag: "not-running") }
        let path = ControlSocket.path(for: inst.bundle.url, name: name)
        let request = AgentProtocol.Request(op: .exec, argv: ["/bin/cat", "/var/log/uvm-agent.log"], user: "root")
        let status = try await Task.detached {
            try AgentClient.exec(try ControlSocket.openAgent(path), request, io: .init(stdin: nil), stdinData: Data())
        }.value
        throw ExitCodeError(code: status)
    }
}

enum Table {
    static func print(_ header: [String], _ rows: [[String]]) {
        let all = [header] + rows
        var widths = header.map(\.count)
        for row in all { for (i, cell) in row.enumerated() { widths[i] = max(widths[i], cell.count) } }
        for row in all {
            let line = row.enumerated().map { i, cell in
                i == row.count - 1 ? cell : cell.padding(toLength: widths[i] + 2, withPad: " ", startingAt: 0)
            }.joined()
            Console.output(line)
        }
    }
}

struct BackendsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "backends", abstract: "List the VM backends on this Mac.")

    func run() async throws {
        let rows: [[String]] = await MainActor.run {
            Backends.all().map { b in
                let missing = BackendFeature.allCases.filter { !b.features.contains($0) }.map(\.rawValue)
                return [b.name, b.architectures.joined(separator: ","), b.unavailableReason() ?? "yes",
                        missing.isEmpty ? "-" : missing.joined(separator: ",")]
            }
        }
        Table.print(["BACKEND", "GUESTS", "USABLE", "NOT YET"], rows)
    }
}
