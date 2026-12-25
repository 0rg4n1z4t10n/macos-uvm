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
        """)

    @Option(name: .long, help: "Instance name (default: random).") var name: String?
    @Flag(name: .long, help: "Delete the instance when it stops.") var rm = false
    @Flag(name: [.customShort("d"), .long], help: "Run in the background and print the instance name.") var detach = false
    @Option(name: .long, help: "Number of virtual CPUs.") var cpus: Int?
    @Option(name: .long, help: "Memory size, for example 8G.") var memory: String?
    @Option(name: [.customShort("v"), .customLong("volume")], help: "Share a host directory: HOST_DIR[:TAG][:ro]. The guest sees /Volumes/My Shared Files/TAG.")
    var volumes: [String] = []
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
    @Flag(name: [.customShort("t"), .long], help: "Allocate a terminal for the command.") var tty = false
    @Flag(name: .long, help: "Don't pull the image if it is missing.") var noPull = false
    @Argument(help: "Image reference.") var image: String
    @Argument(parsing: .postTerminator, help: "Command to run in the guest.") var command: [String] = []

    func validate() throws {
        if detach && !command.isEmpty { throw ValidationError("--detach can't be combined with a command") }
        if detach && graphics { throw ValidationError("--detach can't be combined with --graphics") }
        if let name { try Store.validateInstanceName(name) }
    }

    func run() async throws {
        let timing = Timing(enabled: self.timing)
        if codeSigningChecks { setenv("UVM_VMM_AMFI", "1", 1) }
        if secure { setenv(SecureBase.runEnvironment, "1", 1) }
        let store = try openStore()
        let ref = try ImageReference(parsing: image)
        let shares = try volumes.map(Share.parse)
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

        if store.runningCount() >= 2 {
            throw UVMError.vmLimit("two VMs are already running on this Mac (macOS allows two at a time)")
        }
        let instanceName = name ?? store.uniqueInstanceName()

        if detach && ProcessInfo.processInfo.environment["UVM_DETACHED"] == nil {
            try await spawnDetached(store: store, name: instanceName)
            return
        }

        let status = try await VMSession.run(
            store: store, image: localImage, name: instanceName, ephemeral: rm, shares: shares,
            cpus: cpus, memory: memoryBytes, graphics: graphics, recovery: recovery,
            stopTimeout: stopTimeout, agentTimeout: agentTimeout, command: command, user: user,
            env: try parseEnv(env), tty: tty, timing: timing, backendName: backend)
        throw ExitCodeError(code: status)
    }

    /// Re-runs this command in a new session with output to the instance log,
    /// and returns once the instance is ready.
    private func spawnDetached(store: Store, name: String) async throws {
        var args = Array(CommandLine.arguments.dropFirst())
        args.removeAll { $0 == "-d" || $0 == "--detach" }
        if self.name == nil { args.insert(contentsOf: ["--name", name], at: 1) }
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
        let deadline = Date().addingTimeInterval(agentTimeout + 120)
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
}

enum VMSessionFiles {
    /// Created in the instance directory once the VM is up (and its agent answered).
    static let ready = "ready"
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

/// Runs one VM in this process from creation to cleanup.
@MainActor
enum VMSession {
    static func run(store: Store, image: LocalImage, name: String, ephemeral: Bool, shares: [Share], cpus: Int?,
                    memory: UInt64?, graphics: Bool, recovery: Bool, stopTimeout: Double,
                    agentTimeout: Double, command: [String], user: String?, env: [String: String], tty: Bool,
                    timing: Timing, backendName: String?) async throws -> Int32 {
        let backend = try Backends.select(backendName, for: image.config)
        if !shares.isEmpty { try backend.require(.shares, for: image.config) }
        if graphics { try backend.require(.graphics, for: image.config) }
        if recovery { try backend.require(.recovery, for: image.config) }
        if !command.isEmpty { try backend.require(.agent, for: image.config) }
        let agentReachable = image.config.agent && backend.features(for: image.config).contains(.agent)
        let detached = ProcessInfo.processInfo.environment["UVM_DETACHED"] != nil
        if detached { _ = setsid() }
        let instance = try store.createInstance(name: name, from: image, ephemeral: ephemeral, shares: shares,
                                                cpus: cpus, memory: memory)
        timing.mark("clone")
        var lock: InstanceLock? = try InstanceLock(url: instance.lockURL)
        var cleanedUp = false
        func cleanup() {
            guard !cleanedUp else { return }
            cleanedUp = true
            lock = nil
            if ephemeral { try? store.deleteInstanceFiles(name) }
        }
        defer { cleanup() }
        try store.updateInstanceMeta(name) {
            $0.pid = getpid()
            $0.backend = backend.name
            $0.agentReachable = agentReachable
        }
        if image.config.agent && !agentReachable && !detached {
            Console.info("uvm: the \(backend.name) backend \(BackendFeature.agent.missingMessage); `uvm logs --console \(name)` shows the console, `uvm stop \(name)` presses the power button")
        }

        var options = LaunchOptions(controlPath: ControlSocket.path(for: instance.bundle.url, name: name))
        options.shares = shares
        options.graphics = graphics
        options.recovery = recovery
        options.logPath = instance.logURL.path
        let config = try instance.bundle.config()
        let bootStart = Date()
        let runner = try await backend.launch(bundle: instance.bundle, config: config, options: options)
        timing.mark("start (\(backend.name))")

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
            } catch {
                if !command.isEmpty { await runner.stop(timeout: 0, force: true); throw error }
                Console.info("uvm: \(error)")
            }
        } else if agentReachable && !recovery {
            Task { @MainActor in
                if (try? await runner.waitForAgent(timeout: agentTimeout)) != nil {
                    let seconds = Date().timeIntervalSince(bootStart)
                    try? store.updateInstanceMeta(name) { $0.bootSeconds = seconds }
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
                                                tty: tty && isatty(0) != 0)
            let channel = try await runner.connectAgent()
            let status: Int32 = try await Task.detached {
                try AgentClient.exec(channel, request, io: .init(stdin: 0))
            }.value
            timing.mark("command")
            exitStatus = status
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
            let window = VMWindow(vm: vz.vm, title: "\(name) (\(image.reference))", config: config) {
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
