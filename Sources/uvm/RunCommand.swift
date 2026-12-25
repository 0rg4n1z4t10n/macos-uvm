import ArgumentParser
import Foundation
import UVMCore
#if os(macOS) && arch(arm64)
import UVMVirtualization
import Virtualization
#endif

struct Run: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Create an instance from an image and start it.",
        discussion: """
        The image is cloned (APFS copy-on-write, instant) and cold booted. With a
        command after --, uvm waits for the guest agent, runs the command and exits
        with its status. --timing prints how long cloning and booting took.

        An image built on this Mac with ports: or volumes: in its uvm.yaml gets them too; -p for the same guest port
        and -v for the same guest folder go first.
        """)

    @Option(name: .long, help: "Instance name (default: random).") var name: String?
    @Flag(name: .long, help: "Delete the instance when it stops.") var rm = false
    @Flag(name: [.customShort("d"), .long], help: "Run in the background and print the instance name.") var detach = false
    @Option(name: .long, help: "Number of virtual CPUs.") var cpus: Int?
    @Option(name: .long, help: "Memory size, for example 8G.") var memory: String?
    @Option(name: [.customShort("v"), .customLong("volume")], help: "Share a folder of this Mac, live, both ways: HOST_DIR:GUEST_DIR[:ro]. With HOST_DIR[:TAG][:ro] the guest sees /Volumes/My Shared Files/TAG (/Volumes/TAG on the macOS recovery base). GUEST_DIR may be any folder of the guest; uvm makes it if it is missing.")
    var volumes: [String] = []
    @Option(name: [.customShort("p"), .long], help: "Publish a TCP port of the guest: [IP:][HOST_PORT:]GUEST_PORT. On 127.0.0.1 unless an IP is given; without HOST_PORT on any free port (see uvm port).")
    var publish: [String] = []
    @Flag(name: .long, help: "Run without a window (default).") var headless = false
    @Flag(name: .long, help: "Show the VM's display in a window.") var graphics = false
    @Flag(name: .long, help: "Boot into macOS Recovery.") var recovery = false
    @Option(name: .long, help: "VM backend (see `uvm backends`; default: the first that runs the image here).") var backend: String?
    @Flag(name: .long, help: "Print how long each start phase took.") var timing = false
    @Flag(name: .long, help: "Intel recovery images: the kernel checks programs' code signatures as on a Mac (off by default for speed).") var codeSigningChecks = false
    @Flag(name: .long, help: ArgumentHelp("Intel recovery images built with `secure: true`: start with the stock kernel's security checks on (those images always do).",
                                          discussion: "On: AMFI, SIP but for system files, all hashes of the library cache, libnetwork as Apple made it, Apple's limit on locked memory, the kernel's start code freed, no boot arguments that turn checks off, amfid, trustd and dirhelper under Apple's launchd. Still off: SIP for system files, the system disk's seal, Apple's signature on the kernel at start (checked once, when the base is made), the kernel's random address, uvm's network entitlement, uvm's signature on the library cache in place of Apple's, tccd and securityd. An image whose base isn't made for it is refused, never started with fewer checks.")) var secure = false
    @Option(name: .long, help: "Seconds to wait for a clean shutdown before forcing the VM off.") var stopTimeout: Double = 30
    @Option(name: .long, help: "Seconds to wait for the guest agent.") var agentTimeout: Double = 600
    @Option(name: [.customShort("u"), .long], help: "Guest user for the command (default: the image's user).") var user: String?
    @Option(name: [.customShort("e"), .customLong("env")], help: "Environment variable for the command, KEY=VALUE.") var env: [String] = []
    @Option(name: .long, help: "Read environment variables from a file (KEY=VALUE lines, as docker's --env-file).") var envFile: [String] = []
    @Option(name: [.customShort("w"), .long], help: "Working directory for the command in the guest.") var workdir: String?
    @Flag(name: [.customShort("t"), .long], help: "Allocate a terminal for the command.") var tty = false
    @Flag(name: [.customShort("i"), .long], help: "Keep stdin open (always on; accepted for docker's -it).") var interactive = false
    @Flag(name: .long, help: "Don't pull the image if it is missing.") var noPull = false
    @Argument(help: "Image reference.") var image: String
    @Argument(parsing: .postTerminator, help: "Command to run in the guest.") var command: [String] = []

    func validate() throws {
        if detach && tty { throw ValidationError("--detach can't be combined with --tty") }
        if detach && graphics { throw ValidationError("--detach can't be combined with --graphics") }
        if let name { try Store.validateInstanceName(name) }
    }

    func run() async throws {
        let timing = Timing(enabled: self.timing)
        if codeSigningChecks { setenv("UVM_VMM_AMFI", "1", 1) }
        if secure { setenv(SecureBase.runEnvironment, "1", 1) }
        let store = try openStore()
        let ref = try ImageReference(parsing: image)
        let shares = try volumes.map { try Share.parse($0) }
        let ports = try publish.flatMap(PublishedPort.parse)
        let memoryBytes = try memory.map(ByteSize.parse)

        var localImage: LocalImage
        if store.hasImage(ref) {
            localImage = try store.image(ref)
        } else if ref.isRemote && !noPull {
            Console.info("pulling \(ref)")
            localImage = try await ImageOps.pull(store: store, ref: ref, quiet: false)
        } else {
            throw UVMError.notFound("image \(ref)")
        }
        timing.mark("image")
        if secure, let refusal = SecureBase.refusal(config: localImage.config) {
            throw UVMError(refusal, code: .usage, tag: "no-secure-base")
        }
        let options = (localImage.meta.run ?? RunDefaults()).merged(ports: ports, shares: shares)
        let fromImage = options.ports.filter { !ports.contains($0) }.map { "-p \($0)" } + options.shares.filter { !shares.contains($0) }.map { "-v \($0.argument)" }
        if !fromImage.isEmpty, ProcessInfo.processInfo.environment["UVM_DETACHED"] == nil {
            Console.info("uvm: from the uvm.yaml \(ref) was built from: \(fromImage.joined(separator: " "))")
        }

        if store.runningCount() >= 2 {
            throw UVMError.vmLimit("two VMs are already running on this Mac (macOS allows two at a time)")
        }
        let instanceName = name ?? store.uniqueInstanceName()
        _ = try await VMSession.selectBackend(backend, for: localImage.config, shares: options.shares, ports: options.ports,
                                              graphics: graphics, recovery: recovery, command: command)
        try await RecoveryBase.remakeIfStale(store: store, bundle: localImage.bundle, shares: options.shares) { Console.info($0) }

        if detach && ProcessInfo.processInfo.environment["UVM_DETACHED"] == nil {
            var args = Array(CommandLine.arguments.dropFirst())
            let end = args.firstIndex(of: "--") ?? args.count
            args = args[..<end].filter { $0 != "-d" && $0 != "--detach" } + args[end...]
            if self.name == nil { args.insert(contentsOf: ["--name", instanceName], at: 1) }
            try await spawnDetached(store: store, name: instanceName, arguments: args, timeout: agentTimeout + 120)
            return
        }

        let status = try await VMSession.run(
            store: store, image: localImage, name: instanceName, ephemeral: rm, shares: options.shares, ports: options.ports,
            cpus: cpus, memory: memoryBytes, graphics: graphics, recovery: recovery,
            stopTimeout: stopTimeout, agentTimeout: agentTimeout, command: command, user: user, workdir: workdir,
            env: try mergedEnv(env, files: envFile), tty: tty, timing: timing, backendName: backend)
        throw ExitCodeError(code: status)
    }
}

struct StartOptions: ParsableArguments {
    @Option(name: .long, help: "VM backend (default: the one the instance ran on).") var backend: String?
    @Flag(name: .long, help: "Intel recovery images: the kernel checks programs' code signatures as on a Mac (off by default for speed).") var codeSigningChecks = false
    @Option(name: .long, help: "Seconds to wait for a clean shutdown before forcing the VM off.") var stopTimeout: Double = 30
    @Option(name: .long, help: "Seconds to wait for the guest agent.") var agentTimeout: Double = 600

    /// Starts a stopped instance in the background and prints its name once it is up.
    func start(_ store: Store, _ name: String) async throws {
        if codeSigningChecks { setenv("UVM_VMM_AMFI", "1", 1) }
        let inst = try store.instance(name)
        if ProcessInfo.processInfo.environment["UVM_DETACHED"] != nil {
            let status = try await VMSession.start(store: store, instance: inst, stopTimeout: stopTimeout,
                                                   agentTimeout: agentTimeout, backendName: backend)
            throw ExitCodeError(code: status)
        }
        if inst.state == .running {
            Console.output(name)
            return
        }
        let config = try inst.bundle.config()
        _ = try await VMSession.selectBackend(backend ?? inst.meta.backend, for: config, shares: inst.meta.shares, ports: inst.meta.ports ?? [],
                                              graphics: false, recovery: false, command: inst.meta.command ?? [])
        try await RecoveryBase.remakeIfStale(store: store, bundle: inst.bundle, shares: inst.meta.shares) { Console.info($0) }
        if store.runningCount() >= 2 {
            throw UVMError.vmLimit("two VMs are already running on this Mac (macOS allows two at a time)")
        }
        var args = ["start", "--stop-timeout", String(stopTimeout), "--agent-timeout", String(agentTimeout)]
        if let backend { args += ["--backend", backend] }
        try await spawnDetached(store: store, name: name, arguments: args + [name], timeout: agentTimeout + 120)
    }
}

struct Start: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Start stopped instances in the background and print their names.",
        discussion: """
        The instance boots from its own disk, so what was written to it is kept (except on images on the macOS \
        recovery base, whose /Volumes/uvmwork disk starts empty at every start), with the CPUs, memory and shared \
        folders it was created with, and without a window. An instance created with a command (uvm run IMAGE -- COMMAND) \
        runs that command again with the same user, environment and working directory; its output is added to \
        `uvm logs` and the VM stops when it ends. Instances created with --rm are deleted when they stop.
        """)

    @OptionGroup var options: StartOptions
    @Argument(help: "Instance names.") var names: [String]

    func run() async throws {
        let store = try openStore()
        for name in names { try await options.start(store, name) }
    }
}

struct Restart: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Stop instances (if running) and start them again in the background.",
        discussion: "See `uvm start`. Instances created with --rm are deleted when they stop, so they can't be restarted.")

    @Option(name: [.customShort("t"), .long, .customLong("time")], help: "Seconds to wait for a clean shutdown.") var timeout: Double = 60
    @OptionGroup var options: StartOptions
    @Argument(help: "Instance names.") var names: [String]

    func run() async throws {
        let store = try openStore()
        for name in names {
            try await stopInstance(store, try store.instance(name), force: false, timeout: timeout)
            try await options.start(store, name)
        }
    }
}

/// Runs uvm with `arguments` in a new session with output to the instance's start log,
/// and returns once the instance is ready.
func spawnDetached(store: Store, name: String, arguments args: [String], timeout: Double) async throws {
    try? FileManager.default.removeItem(at: store.instanceURL(name).appendingPathComponent(VMSessionFiles.ready))
    let exe = Executable.url
    let logURL = store.paths.tmp.appendingPathComponent("\(name).start.log")
    FileManager.default.createFile(atPath: logURL.path, contents: nil)
    let logHandle = try FileHandle(forWritingTo: logURL)
    let p = Process()
    p.executableURL = exe
    p.arguments = args
    var environment = ProcessInfo.processInfo.environment
    environment["UVM_DETACHED"] = "1"
    p.environment = environment
    p.standardInput = FileHandle.nullDevice
    p.standardOutput = logHandle
    p.standardError = logHandle
    try p.run()
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if FileManager.default.fileExists(atPath: store.instanceURL(name).appendingPathComponent(VMSessionFiles.ready).path) {
            Console.output(name)
            return
        }
        if !p.isRunning {
            let log = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
            FileHandle.standardError.write(Data(log.utf8))
            throw ExitCodeError(code: p.terminationStatus == 0 ? ExitCode.failure.rawValue : p.terminationStatus)
        }
        try await Task.sleep(nanoseconds: 100_000_000)
    }
    throw UVMError("instance \(name) did not become ready in time; see \(logURL.path)")
}

enum VMSessionFiles {
    /// Created in the instance directory once the VM is up (and its agent answered).
    static let ready = "ready"
}

/// --env-file files first, then -e, so that -e wins, as with docker.
func mergedEnv(_ items: [String], files: [String]) throws -> [String: String] {
    var env: [String: String] = [:]
    for file in files { for (k, v) in try EnvFile.load(file) { env[k] = v } }
    for (k, v) in try parseEnv(items) { env[k] = v }
    return env
}

/// Runs this same command again with UVM_IN_BACKGROUND=1 and no terminal, and returns.
func spawnInBackground() throws {
    let p = Process()
    p.executableURL = Executable.url
    p.arguments = Array(CommandLine.arguments.dropFirst())
    var environment = ProcessInfo.processInfo.environment
    environment["UVM_IN_BACKGROUND"] = "1"
    p.environment = environment
    p.standardInput = FileHandle.nullDevice
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    try p.run()
}

func parseEnv(_ items: [String]) throws -> [String: String] {
    var env: [String: String] = [:]
    for item in items {
        guard let eq = item.firstIndex(of: "="), eq != item.startIndex else {
            throw UVMError.usage("environment variables must look like KEY=VALUE, got \(item)")
        }
        env[String(item[..<eq])] = String(item[item.index(after: eq)...])
    }
    return env
}

/// Runs one VM in this process from creation (or start) to cleanup.
@MainActor
enum VMSession {
    static func run(store: Store, image: LocalImage, name: String, ephemeral: Bool, shares: [Share], ports: [PublishedPort], cpus: Int?,
                    memory: UInt64?, graphics: Bool, recovery: Bool, stopTimeout: Double,
                    agentTimeout: Double, command: [String], user: String?, workdir: String? = nil, env: [String: String], tty: Bool,
                    timing: Timing, backendName: String?) async throws -> Int32 {
        let backend = try selectBackend(backendName, for: image.config, shares: shares, ports: ports, graphics: graphics,
                                        recovery: recovery, command: command)
        let instance = try store.createInstance(name: name, from: image, ephemeral: ephemeral, shares: shares, ports: ports,
                                                cpus: cpus, memory: memory)
        timing.mark("clone")
        return try await boot(store: store, instance: instance, imageConfig: image.config, title: "\(name) (\(image.reference))",
                              backend: backend, ephemeral: ephemeral, shares: shares, ports: ports, graphics: graphics, recovery: recovery,
                              stopTimeout: stopTimeout, agentTimeout: agentTimeout, command: command, user: user,
                              workdir: workdir, env: env, tty: tty, timing: timing)
    }

    /// Boots an existing, stopped instance headless with the settings it was created with, running its command again.
    static func start(store: Store, instance: Instance, stopTimeout: Double, agentTimeout: Double,
                      backendName: String?) async throws -> Int32 {
        let meta = instance.meta
        let config = try instance.bundle.config()
        let command = meta.command ?? []
        let backend = try selectBackend(backendName ?? meta.backend, for: config, shares: meta.shares, ports: meta.ports ?? [], graphics: false,
                                        recovery: false, command: command)
        return try await boot(store: store, instance: instance, imageConfig: config, title: "\(meta.name) (\(meta.image))",
                              backend: backend, ephemeral: meta.ephemeral, shares: meta.shares, ports: meta.ports ?? [], graphics: false, recovery: false,
                              stopTimeout: stopTimeout, agentTimeout: agentTimeout, command: command, user: meta.commandUser,
                              workdir: meta.commandWorkdir, env: meta.commandEnv ?? [:], tty: false, timing: Timing(enabled: false))
    }

    static func selectBackend(_ name: String?, for config: VMConfig, shares: [Share], ports: [PublishedPort], graphics: Bool, recovery: Bool,
                              command: [String]) throws -> VMBackend {
        let backend = try Backends.select(name, for: config)
        if !shares.isEmpty { try backend.require(.shares, for: config) }
        try Share.requireDistinct(shares)
        for share in shares {
            try share.requireFolder()
            if share.guestPath != nil, backend.mountPoint(for: share, config: config) == nil {
                throw UVMError.usage("the \(backend.name) backend shares a folder of this image only at /Volumes/TAG: -v \(share.hostPath):TAG")
            }
        }
        if !ports.isEmpty { try backend.require(.ports, for: config) }
        if graphics { try backend.require(.graphics, for: config) }
        if recovery { try backend.require(.recovery, for: config) }
        if !command.isEmpty { try backend.require(.agent, for: config) }
        return backend
    }

    private static func mount(_ shares: [Share], through runner: VMHandle, config: VMConfig) async throws {
        for (group, argv) in Share.mountCommands(shares, recoveryBase: config.base?.layout == BaseImage.hfsKCBoot) {
            let channel = try await runner.connectAgent()
            let (status, output) = try await Task.detached {
                var output = Data()
                let status = try AgentClient.exec(channel, AgentProtocol.Request(op: .exec, argv: argv, user: "root"),
                                                  io: .init(stdin: nil, stdout: { output.append($0) }, stderr: { output.append($0) }),
                                                  stdinData: Data())
                return (status, String(decoding: output, as: UTF8.self))
            }.value
            guard status == 0 else { throw UVMError(Share.mountFailure(group, output: output), tag: "mount-failed") }
        }
    }

    private static func boot(store: Store, instance: Instance, imageConfig: VMConfig, title: String, backend: VMBackend,
                             ephemeral: Bool, shares: [Share], ports: [PublishedPort], graphics: Bool, recovery: Bool, stopTimeout: Double,
                             agentTimeout: Double, command: [String], user: String?, workdir: String?, env: [String: String],
                             tty: Bool, timing: Timing) async throws -> Int32 {
        let name = instance.name
        let agentReachable = imageConfig.agent && backend.features(for: imageConfig).contains(.agent)
        let detached = ProcessInfo.processInfo.environment["UVM_DETACHED"] != nil
        if detached { _ = setsid() }
        var lock: InstanceLock? = try InstanceLock(url: instance.lockURL)
        var cleanedUp = false
        func cleanup() {
            guard !cleanedUp else { return }
            cleanedUp = true
            lock = nil
            if ephemeral {
                DirectBootSession.discardRunDirectory(for: instance.bundle.url)
                try? store.deleteInstanceFiles(name)
            }
        }
        defer { cleanup() }
        try store.updateInstanceMeta(name) {
            $0.pid = getpid()
            $0.backend = backend.name
            $0.agentReachable = agentReachable
            $0.command = command.isEmpty ? nil : command
            $0.commandUser = command.isEmpty ? nil : user
            $0.commandWorkdir = command.isEmpty ? nil : workdir
            $0.commandEnv = command.isEmpty || env.isEmpty ? nil : env
            $0.exitCode = nil
            $0.publishedPorts = nil
        }
        if imageConfig.agent && !agentReachable && !detached {
            Console.info("uvm: the \(backend.name) backend \(BackendFeature.agent.missingMessage); `uvm logs --console \(name)` shows the console, `uvm stop \(name)` presses the power button")
        }

        var options = LaunchOptions(controlPath: try ControlSocket.path(for: instance.bundle.url, name: name))
        let shares = shares.map { share in
            var share = share
            share.guestPath = backend.mountPoint(for: share, config: imageConfig)
            return share
        }
        options.shares = shares
        options.ports = ports
        options.graphics = graphics
        options.recovery = recovery
        options.logPath = instance.logURL.path
        let config = try instance.bundle.config()
        let bootStart = Date()
        let runner = try await backend.launch(bundle: instance.bundle, config: config, options: options)
        timing.mark("start (\(backend.name))")
        if !ports.isEmpty {
            let published = (try? ControlSocket.publishedPorts(options.controlPath)) ?? []
            let missing = PublishedPort.unpublished(ports, in: published)
            guard missing.isEmpty else {
                await runner.stop(timeout: 0, force: true)
                throw UVMError("the \(backend.name) backend didn't publish \(missing.map(\.description).joined(separator: ", ")) (an older VMM?)",
                               tag: "port-not-published")
            }
            try? store.updateInstanceMeta(name) { $0.publishedPorts = published }
            if !detached {
                for p in published where ports.contains(where: { $0.hostPort == 0 && $0.guestPort == p.guestPort }) {
                    Console.info("uvm: port \(p.guestPort) of the VM is at \(p.hostAddress)")
                }
            }
        }

        // The boot time is until the agent answers. Wait for it when something
        // needs the guest; otherwise record it in the background for `uvm ls`.
        let waitNow = agentReachable && !recovery && (!command.isEmpty || detached || timing.enabled)
        if waitNow {
            do {
                let info = try await runner.waitForAgent(timeout: agentTimeout)
                let seconds = Date().timeIntervalSince(bootStart)
                timing.mark("boot")
                timing.guest(start: bootStart, info: info)
                try? store.updateInstanceMeta(name) { $0.bootSeconds = seconds }
                try await mount(shares, through: runner, config: imageConfig)
                if shares.contains(where: { $0.guestPath != nil }) { timing.mark("mount") }
            } catch {
                if !command.isEmpty || (error as? UVMError)?.tag == "mount-failed" { await runner.stop(timeout: 0, force: true); throw error }
                Console.info("uvm: \(error)")
            }
        } else if agentReachable && !recovery {
            Task { @MainActor in
                if (try? await runner.waitForAgent(timeout: agentTimeout)) != nil {
                    let seconds = Date().timeIntervalSince(bootStart)
                    try? store.updateInstanceMeta(name) { $0.bootSeconds = seconds }
                    do { try await mount(shares, through: runner, config: imageConfig) } catch { Console.info("uvm: \(error)") }
                }
            }
        }
        FileManager.default.createFile(atPath: instance.bundle.url.appendingPathComponent(VMSessionFiles.ready).path, contents: nil)

        // Stop on SIGINT/SIGTERM (a second signal forces it off).
        var interruptedBy: Int32 = 0
        var signalSources: [DispatchSourceSignal] = []
        if command.isEmpty || !tty {
            for sig in [SIGINT, SIGTERM, SIGHUP] {
                signal(sig, SIG_IGN)
                let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
                src.setEventHandler {
                    Task { @MainActor in
                        let force = interruptedBy != 0
                        interruptedBy = sig
                        await runner.stop(timeout: force || ephemeral ? 0 : stopTimeout, force: force || ephemeral)
                    }
                }
                src.resume()
                signalSources.append(src)
            }
        }

        var exitStatus: Int32 = 0
        if !command.isEmpty {
            let request = AgentProtocol.Request(op: .exec, argv: command, env: env, user: user ?? config.defaultUser,
                                                cwd: workdir, tty: tty && isatty(0) != 0)
            let channel = try await runner.connectAgent()
            var io = AgentClient.IO(stdin: 0)
            if detached {
                if !FileManager.default.fileExists(atPath: instance.outputURL.path) {
                    FileManager.default.createFile(atPath: instance.outputURL.path, contents: nil)
                }
                let out = try FileHandle(forWritingTo: instance.outputURL)
                out.seekToEndOfFile()
                io = AgentClient.IO(stdin: nil, stdout: { out.write($0) }, stderr: { out.write($0) })
            }
            let streams = io
            let status: Int32 = try await Task.detached {
                try AgentClient.exec(channel, request, io: streams)
            }.value
            timing.mark("command")
            exitStatus = status
            try? store.updateInstanceMeta(name) { $0.exitCode = status }
            // An ephemeral disk is thrown away, so there is nothing to shut down cleanly.
            await runner.stop(timeout: ephemeral ? 0 : stopTimeout, force: ephemeral)
            timing.mark("stop")
        }

        if timing.enabled, let log = try? String(contentsOf: instance.logURL, encoding: .utf8) {
            timing.backendLines = DirectBoot.timingLines(log: log)
        }
        timing.report()
        #if os(macOS) && arch(arm64)
        if graphics, !runner.stopped, let vz = runner as? VMRunner {
            let window = VMWindow(vm: vz.vm, title: title, config: config) {
                Task { @MainActor in await vz.stop(timeout: stopTimeout, force: false) }
            }
            vz.onStop = { error in
                _ = window
                cleanup()
                exit(error == nil ? (interruptedBy != 0 ? 128 + interruptedBy : 0) : ExitCode.failure.rawValue)
            }
            VMWindow.runEventLoop()
        }
        #endif

        await runner.waitUntilStopped()
        for s in signalSources { s.cancel() }
        if let error = runner.stopError {
            if let e = error as? UVMError, e.code == .vmLimitReached { throw e }
            Console.info("uvm: the VM stopped with an error: \(error.localizedDescription)")
            return ExitCode.failure.rawValue
        }
        if !command.isEmpty { return exitStatus }
        if interruptedBy != 0 { return 128 + interruptedBy }
        return 0
    }
}
