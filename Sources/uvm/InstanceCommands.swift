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
    @Option(name: .long, help: "Read environment variables from a file (KEY=VALUE lines, as docker's --env-file).") var envFile: [String] = []
    @Option(name: [.customShort("w"), .long], help: "Working directory in the guest.") var workdir: String?
    @Flag(name: [.customShort("t"), .long], help: "Allocate a terminal.") var tty = false
    @Flag(name: [.customShort("i"), .long], help: "Keep stdin open (always on; accepted for docker's -it).") var interactive = false
    @Flag(name: [.customShort("d"), .long], help: "Run the command in the background and return at once.") var detach = false
    @Argument(help: "Instance name.") var name: String
    @Argument(parsing: .captureForPassthrough, help: "Command and arguments (after --).") var command: [String] = []

    func run() async throws {
        let store = try openStore()
        let instance = try store.instance(name)
        guard instance.state == .running else { throw UVMError("instance \(name) is not running", tag: "not-running") }
        try requireAgent(instance)
        let argv = command.first == "--" ? Array(command.dropFirst()) : command
        guard !argv.isEmpty else { throw UVMError.usage("no command given") }
        if detach && ProcessInfo.processInfo.environment["UVM_IN_BACKGROUND"] == nil {
            if tty { throw UVMError.usage("--detach can't be combined with --tty") }
            try spawnInBackground()
            return
        }
        let config = try instance.bundle.config()
        let request = AgentProtocol.Request(op: .exec, argv: argv, env: try mergedEnv(env, files: envFile), user: user ?? config.defaultUser,
                                            cwd: workdir, tty: tty && isatty(0) != 0)
        let path = try ControlSocket.path(for: instance.bundle.url, name: name)
        let status = try await Task.detached {
            try AgentClient.exec(try ControlSocket.openAgent(path), request, io: .init(stdin: 0))
        }.value
        throw ExitCodeError(code: status)
    }
}

struct Copy: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "cp", abstract: "Copy files or folders into or out of a running instance.",
        discussion: """
        One side is INSTANCE:PATH. - stands for stdin or stdout (a single file; a folder copied out to - is written as a \
        tar archive). Folders follow docker cp: copied to a path that doesn't exist, the folder becomes that path; copied \
        to an existing folder, it goes inside it, unless the source ends in /. which copies only its contents.

        uvm cp ./tool vm1:/Volumes/uvmdata/bin/tool
        uvm cp ./site/. vm1:/Users/admin/site
        """)

    @Option(name: [.customShort("u"), .long], help: "Owner of what is copied in (default: the image's user).") var user: String?
    @Option(name: [.customShort("m"), .long], help: "Mode of a file copied in, in octal (default: the local file's, or 644).") var mode: String?
    @Argument(help: "Source: a local path, - or INSTANCE:PATH.") var source: String
    @Argument(help: "Destination: a local path, - or INSTANCE:PATH.") var destination: String

    static func split(_ arg: String) -> (instance: String, path: String)? {
        guard let colon = arg.firstIndex(of: ":"), colon != arg.startIndex, !arg.hasPrefix("/"), !arg.hasPrefix("./") else { return nil }
        let name = String(arg[..<colon])
        guard name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." }) else { return nil }
        return (name, String(arg[arg.index(after: colon)...]))
    }

    func run() async throws {
        let from = Self.split(source), to = Self.split(destination)
        guard (from == nil) != (to == nil) else { throw UVMError.usage("give exactly one side as INSTANCE:PATH") }
        let remote = from ?? to!
        guard remote.path.hasPrefix("/") else { throw UVMError.usage("the path in the instance must be absolute (\(remote.path))") }
        let store = try openStore()
        let instance = try store.instance(remote.instance)
        guard instance.state == .running else { throw UVMError("instance \(remote.instance) is not running", tag: "not-running") }
        try requireAgent(instance)
        let control = try ControlSocket.path(for: instance.bundle.url, name: remote.instance)
        signal(SIGPIPE, SIG_IGN)
        if to != nil {
            let owner = try user ?? instance.bundle.config().defaultUser
            try await copyIn(to: remote.path, control: control, owner: owner)
        } else {
            try await copyOut(from: remote.path, control: control)
        }
    }

    private func guestKind(_ control: String, _ path: String) async -> CopyRules.Kind? {
        try? await Task.detached { try TreeCopy.guestKind(try ControlSocket.openAgent(control), path) }.value
    }

    private func copyIn(to remotePath: String, control: String, owner: String) async throws {
        var target = remotePath
        if source != "-" {
            let kind = CopyRules.hostKind(source)
            guard kind != .missing else { throw UVMError.notFound(source) }
            if kind == .directory {
                guard mode == nil else { throw UVMError.usage("--mode is for a single file") }
                guard let destinationKind = await guestKind(control, remotePath) else {
                    throw UVMError("cannot check \(remotePath) in the guest")
                }
                let plan = try CopyRules.plan(source: source, sourceKind: .directory, destination: remotePath, destinationKind: destinationKind)
                guard case .directory(let tarSource, let directory, let create) = plan else { return }
                try await Task.detached {
                    if create { try TreeCopy.makeGuestDirectory(try ControlSocket.openAgent(control), directory, user: owner) }
                    try TreeCopy.send(tarSource, to: try ControlSocket.openAgent(control), into: directory, user: owner)
                }.value
                Console.info("copied \(source) to \(destination)")
                return
            }
            let destinationKind = await guestKind(control, remotePath) ?? .missing
            if case .file(let path) = try CopyRules.plan(source: source, sourceKind: .file, destination: remotePath,
                                                         destinationKind: destinationKind) {
                target = path
            }
        }
        var fileMode: UInt16 = 0o644
        let fd: Int32
        if source == "-" {
            fd = 0
        } else {
            fd = open(source, O_RDONLY)
            guard fd >= 0 else { throw UVMError.notFound(source) }
            var st = stat()
            if fstat(fd, &st) == 0 {
                guard (st.st_mode & S_IFMT) == S_IFREG else { close(fd); throw UVMError.usage("\(source) is not a regular file") }
                fileMode = UInt16(st.st_mode & 0o777)
            }
        }
        defer { if fd != 0 { close(fd) } }
        if let mode {
            guard let m = UInt16(mode, radix: 8), m <= 0o7777 else { throw UVMError.usage("bad mode \(mode)") }
            fileMode = m
        }
        let path = target
        let bytes = try await Task.detached {
            try AgentClient.put(try ControlSocket.openAgent(control), path: path, mode: fileMode, user: owner, from: fd)
        }.value
        Console.info("copied \(bytes) bytes to \(Self.split(destination)!.instance):\(path)")
    }

    private func copyOut(from remotePath: String, control: String) async throws {
        let kind = await guestKind(control, remotePath) ?? .file
        let remote = Self.split(source)!
        guard kind != .missing else { throw UVMError.notFound("\(remote.instance):\(remotePath)") }
        if kind == .directory {
            let destinationKind: CopyRules.Kind = destination == "-" ? .directory : CopyRules.hostKind(destination)
            let plan = try CopyRules.plan(source: remotePath, sourceKind: .directory, destination: destination, destinationKind: destinationKind)
            guard case .directory(let tarSource, let directory, let create) = plan else { return }
            if destination == "-" {
                try await Task.detached {
                    try TreeCopy.receive(tarSource, from: try ControlSocket.openAgent(control), user: nil) { try FD.writeAll(1, $0) }
                }.value
                return
            }
            if create {
                guard mkdir(directory, 0o755) == 0 else {
                    throw UVMError("cannot create \(directory): \(String(cString: strerror(errno)))")
                }
            }
            try await Task.detached {
                try TreeCopy.extract(tarSource, from: try ControlSocket.openAgent(control), user: nil, into: directory)
            }.value
            return
        }
        var target = destination
        if destination != "-", case .file(let path) = try CopyRules.plan(source: remotePath, sourceKind: .file, destination: destination,
                                                                          destinationKind: CopyRules.hostKind(destination)) {
            target = path
        }
        let out: Int32
        var temp: String?
        if target == "-" {
            out = 1
        } else {
            temp = target + ".uvm-\(getpid())"
            out = open(temp!, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
            guard out >= 0 else { throw UVMError("cannot write \(target): \(String(cString: strerror(errno)))") }
        }
        do {
            let info = try await Task.detached {
                try AgentClient.get(try ControlSocket.openAgent(control), path: remotePath) { try FD.writeAll(out, $0) }
            }.value
            if let temp {
                fchmod(out, mode_t(info.mode & 0o777))
                close(out)
                guard rename(temp, target) == 0 else {
                    throw UVMError("cannot write \(target): \(String(cString: strerror(errno)))")
                }
            }
        } catch {
            if let temp { close(out); unlink(temp) }
            throw error
        }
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
        let path = try ControlSocket.path(for: instance.bundle.url, name: name)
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
    let path = try ControlSocket.path(for: inst.bundle.url, name: inst.name)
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
    @Option(name: [.customShort("t"), .long, .customLong("time")], help: "Seconds to wait for a clean shutdown.") var timeout: Double = 60
    @Argument(help: "Instance names.") var names: [String]

    func run() async throws {
        let store = try openStore()
        for name in names {
            let inst = try store.instance(name)
            try await stopInstance(store, inst, force: force, timeout: timeout)
        }
    }
}

struct Kill: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Turn running instances off at once (uvm stop --force).")
    @Argument(help: "Instance names.") var names: [String]

    func run() async throws {
        let store = try openStore()
        for name in names { try await stopInstance(store, try store.instance(name), force: true, timeout: 0) }
    }
}

struct Wait: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Wait until instances stop, and print the exit status of the command each was started with.",
        discussion: "Prints - for an instance started without a command. An instance started with --rm is gone when it stops; then nothing is printed.")
    @Argument(help: "Instance names.") var names: [String]

    func run() async throws {
        let store = try openStore()
        for name in names {
            _ = try store.instance(name)
            while let inst = try? store.instance(name), inst.state == .running {
                try await Task.sleep(nanoseconds: 200_000_000)
            }
            if let inst = try? store.instance(name) { Console.output(inst.meta.exitCode.map(String.init) ?? "-") }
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
            DirectBootSession.discardRunDirectory(for: inst.bundle.url)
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
    var exit_code: Int32?
    var ports: [PublishedPort]
}

struct List: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "ls", abstract: "List instances.", aliases: ["ps"])

    @Flag(name: [.customShort("a"), .long], help: "Include stopped instances.") var all = false
    @Flag(name: [.customShort("q"), .long], help: "Only print names.") var quiet = false
    @Option(name: .long, help: "table or json.") var format: OutputFormat = .table

    func run() async throws {
        let store = try openStore()
        if quiet {
            for inst in store.instances() where all || inst.state == .running { Console.output(inst.name) }
            return
        }
        let rows = store.instances().filter { all || $0.state == .running }.map { inst -> InstanceRow in
            let config = try? inst.bundle.config()
            return InstanceRow(name: inst.name, image: inst.meta.image, state: inst.state.rawValue,
                               pid: inst.state == .running ? inst.meta.pid : nil, created: iso(inst.meta.created),
                               cpus: config?.cpuCount ?? 0, memory_bytes: config?.memorySize ?? 0,
                               ephemeral: inst.meta.ephemeral, boot_seconds: inst.meta.bootSeconds, exit_code: inst.meta.exitCode,
                               ports: inst.state == .running ? inst.meta.publishedPorts ?? [] : [])
        }
        switch format {
        case .json:
            Console.output(String(decoding: try JSON.encoder().encode(rows), as: UTF8.self))
        case .table:
            Table.print(["NAME", "IMAGE", "STATE", "BOOT", "CPUS", "MEMORY", "CREATED", "PORTS"], rows.map {
                [$0.name, $0.image, $0.state + ($0.state == "stopped" ? $0.exit_code.map { " (\($0))" } ?? "" : ""), $0.boot_seconds.map { String(format: "%.1fs", $0) } ?? "-",
                 String($0.cpus), ByteSize.format($0.memory_bytes), $0.created,
                 $0.ports.map { "\($0.hostAddress)->\($0.guestPort)/tcp" }.joined(separator: ", ")]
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

struct Port: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Print where a running instance's ports are published on this Mac.")

    @Argument(help: "Instance name.") var name: String
    @Argument(help: "Port in the guest, to print only its address on the host.") var port: String?

    func run() async throws {
        let inst = try openStore().instance(name)
        guard inst.state == .running else { throw UVMError("instance \(name) is not running", tag: "not-running") }
        let published = inst.meta.publishedPorts ?? []
        guard let port else {
            for p in published { Console.output("\(p.guestPort)/tcp -> \(p.hostAddress)") }
            return
        }
        let wanted = try PublishedPort.parse(port).map(\.guestPort)
        let found = published.filter { wanted.contains($0.guestPort) }
        guard !found.isEmpty else { throw UVMError.notFound("published port \(port) of \(name)") }
        for p in found { Console.output(p.hostAddress) }
    }
}

struct Logs: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Print the output of the command an instance was started with, its guest agent log, or its console.",
        discussion: """
        For `uvm run -d IMAGE -- COMMAND` it prints COMMAND's output, as docker logs does. Otherwise it prints the guest
        agent's log, or the console output where uvm can't reach the agent (for example on the vmm backend).
        """)

    @Flag(name: .long, help: "Print the VM's console (serial) output and the backend's messages.") var console = false
    @Flag(name: [.customShort("f"), .long], help: "Keep printing new output until the instance stops.") var follow = false
    @Option(name: [.customShort("n"), .long], help: "Only the last N lines (a number, or all).") var tail: String = "all"
    @Argument(help: "Instance name.") var name: String

    func run() async throws {
        let store = try openStore()
        let inst = try store.instance(name)
        let lines = try LogTail.parseCount(tail)
        let file: URL
        if !console, FileManager.default.fileExists(atPath: inst.outputURL.path) {
            file = inst.outputURL
        } else if console || inst.meta.agentReachable == false {
            file = inst.logURL
        } else {
            if follow { throw UVMError.usage("--follow works for a command's output and the console (--console)") }
            guard inst.state == .running else { throw UVMError("instance \(name) is not running", tag: "not-running") }
            let path = try ControlSocket.path(for: inst.bundle.url, name: name)
            let argv = lines.map { ["/usr/bin/tail", "-n", String($0), "/var/log/uvm-agent.log"] } ?? ["/bin/cat", "/var/log/uvm-agent.log"]
            let request = AgentProtocol.Request(op: .exec, argv: argv, user: "root")
            let status = try await Task.detached {
                try AgentClient.exec(try ControlSocket.openAgent(path), request, io: .init(stdin: nil), stdinData: Data())
            }.value
            throw ExitCodeError(code: status)
        }
        guard let handle = FileHandle(forReadingAtPath: file.path) else {
            throw UVMError.notFound(file == inst.logURL ? "console log of \(name)" : "output of \(name)")
        }
        defer { try? handle.close() }
        FileHandle.standardOutput.write(LogTail.last(handle.readDataToEndOfFile(), lines: lines))
        guard follow else { return }
        while true {
            let running = (try? store.instance(name))?.state == .running
            let more = handle.readDataToEndOfFile()
            if !more.isEmpty { FileHandle.standardOutput.write(more) }
            if !running && more.isEmpty { return }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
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
