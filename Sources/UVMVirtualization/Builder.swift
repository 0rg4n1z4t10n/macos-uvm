#if os(macOS) && arch(arm64)
import Foundation
import UVMCore
import Virtualization

/// Builds an image from a manifest.
///
/// After each step the guest's disk is snapshotted into the build cache
/// (the guest syncs, the VM pauses for an APFS clone, then continues; no
/// memory state is kept). The cache key chains the parent key with the step's
/// content, so a rebuild cold boots the deepest unchanged snapshot and only
/// runs the steps after it. A build where nothing changed is a cache lookup.
/// Prints "label N%" every 10 %, from any thread.
final class PercentReporter: @unchecked Sendable {
    private let lock = NSLock()
    private var last = -1
    let label: String
    init(label: String) { self.label = label }
    func report(_ fraction: Double) {
        let p = Int(fraction * 100)
        lock.lock()
        let print = p / 10 != last / 10
        if print { last = p }
        lock.unlock()
        if print { FileHandle.standardError.write(Data("\(label) \(p)%\n".utf8)) }
    }
}

@MainActor
public final class ImageBuilder {
    public let store: Store
    public let manifest: BuildManifest
    public let log: (String) -> Void
    public var agentTimeout: TimeInterval = 900
    public var useCache = true
    public var pull: (ImageReference) async throws -> LocalImage

    private var runner: VMRunner?
    private var work: VMBundle!
    private var needsGrow = false

    public init(store: Store, manifest: BuildManifest, log: @escaping (String) -> Void,
                pull: @escaping (ImageReference) async throws -> LocalImage) {
        self.store = store
        self.manifest = manifest
        self.log = log
        self.pull = pull
    }

    var cacheRoot: URL { store.paths.cache.appendingPathComponent("build", isDirectory: true) }

    func cacheURL(_ key: String) -> URL { cacheRoot.appendingPathComponent(String(key.dropFirst(7).prefix(32)), isDirectory: true) }

    func isCached(_ key: String) -> Bool { useCache && VMBundle(url: cacheURL(key)).hasDisk }

    public func build(tag: ImageReference) async throws -> LocalImage {
        let started = Date()
        try FileManager.default.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
        let baseKey = try await baseCacheKey()
        let sipText = manifest.sipEnabled == false ? "sip-off:" + (manifest.recoveryScript ?? []).joined(separator: "\n") : ""
        var keys = [Self.hash(baseKey, hardwareDescription(), sipText)]
        for step in manifest.steps { keys.append(Self.hash(keys.last!, try describe(step))) }
        // The final image is the last step's disk after a clean shutdown.
        let finalKey = Self.hash(keys.last!, "final")

        if !isCached(finalKey) {
            if store.runningCount() >= 2 {
                throw UVMError.vmLimit("two VMs are already running; a build needs one of the two macOS VM slots")
            }
            let workDir = try store.paths.makeTemporaryDirectory(prefix: "build")
            defer { try? FileManager.default.removeItem(at: workDir) }
            work = VMBundle(url: workDir.appendingPathComponent("vm"))
            defer {
                if let r = runner { Task { @MainActor in await r.stop(timeout: 0, force: true) } }
                runner = nil
            }

            var resume = -1
            for i in stride(from: keys.count - 1, through: 0, by: -1) where isCached(keys[i]) {
                resume = i
                break
            }
            if resume >= 0 {
                log(resume == 0 ? "using cached base" : "steps 1-\(resume) cached")
                try VMBundle.copyFiles(from: cacheURL(keys[resume]), to: work.url)
            } else {
                try await prepareBase()
                if manifest.sipEnabled == false { try await disableSIP() }
                try VMBundle.copyFiles(from: work.url, to: cacheURL(keys[0]))
                resume = 0
            }
            for i in (resume + 1)..<keys.count {
                let stepStart = Date()
                try await run(manifest.steps[i - 1], number: i)
                if let runner {
                    try await runner.snapshotDisk(to: cacheURL(keys[i]))
                } else {
                    try VMBundle.copyFiles(from: work.url, to: cacheURL(keys[i]))
                }
                log("  step \(i) done in \(Self.seconds(since: stepStart))")
            }
            try await shutdown()
            try VMBundle.copyFiles(from: work.url, to: cacheURL(finalKey))
        } else {
            log("nothing changed: all \(manifest.steps.count) steps cached")
        }

        let staging = try store.paths.makeTemporaryDirectory(prefix: "image")
        try VMBundle.copyFiles(from: cacheURL(finalKey), to: staging)
        let bundle = VMBundle(url: staging)
        var config = try bundle.config()
        config.macAddress = nil
        config.created = Date()
        for (k, v) in manifest.labels { config.labels[k] = v }
        try bundle.writeConfig(config)
        let image = try store.commitImage(from: staging, as: tag,
                                          meta: ImageMeta(reference: tag.description, source: describeSource(), run: manifest.run))
        log("built \(tag) in \(Self.seconds(since: started))")
        return image
    }

    // MARK: VM state during a build

    private func ensureRunning() async throws -> VMRunner {
        if let runner { return runner }
        let config = try work.config()
        let control = try ControlSocket.path(for: work.url.deletingLastPathComponent(), name: "build-\(UUID().uuidString.prefix(8))")
        let r = try VMRunner(bundle: work, config: config, options: RunOptions(), controlPath: control)
        let bootStart = Date()
        try await r.start()
        let info = try await r.waitForAgent(timeout: agentTimeout)
        var detail = ""
        if let k = info.kernelBootTime, let a = info.agentStartTime {
            let s0 = bootStart.timeIntervalSince1970
            detail = String(format: " (kernel +%.1fs, agent +%.1fs)", k - s0, a - s0)
        }
        log("  booted macOS \(info.osVersion) in \(Self.seconds(since: bootStart))\(detail)")
        runner = r
        if needsGrow {
            needsGrow = false
            log("  growing the guest file system")
            _ = try? await exec(r, ["/bin/bash", "-c", "yes | diskutil repairDisk disk0 >/dev/null 2>&1; diskutil apfs resizeContainer disk0s2 0"], env: [:], user: nil)
        }
        return r
    }

    /// Clean shutdown, so the disk on file is consistent.
    private func shutdown() async throws {
        guard let r = runner else { return }
        runner = nil
        await r.stop(timeout: 300)
        guard r.stopped else { throw UVMError("the guest did not shut down") }
    }

    // MARK: Base

    private func baseCacheKey() async throws -> String {
        switch manifest.source {
        case .recovery, .host:
            throw UVMError.usage("images from recovery or host are built on Intel Macs")
        case let .ipsw(source, sha):
            return Self.hash("ipsw", source ?? "latest", sha ?? "", manifest.user.name, manifest.user.password,
                             manifest.user.autologin ? "1" : "0", String(manifest.disk ?? 0))
        case let .bundle(path):
            let dir = manifest.resolve(path)
            let disk = VMBundle(url: dir).diskURL
            let attrs = try? FileManager.default.attributesOfItem(atPath: disk.path)
            let stamp = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return Self.hash("bundle", dir.path, String(stamp), String((attrs?[.size] as? NSNumber)?.int64Value ?? 0))
        case let .image(ref):
            if !store.hasImage(ref) {
                guard ref.isRemote else { throw UVMError.notFound("image \(ref)") }
                log("pulling \(ref)")
                _ = try await pull(ref)
            }
            let image = try store.image(ref)
            let identity = image.meta.manifestDigest ?? (image.config.created.map { "\($0.timeIntervalSince1970)" } ?? image.meta.created.description)
            return Self.hash("image", ref.description, identity)
        }
    }

    private func hardwareDescription() -> String {
        var parts: [String] = []
        parts.append(manifest.cpus.map { String($0) } ?? "")
        parts.append(manifest.memory.map { String($0) } ?? "")
        if let d = manifest.display { parts.append("\(d.width)x\(d.height)") } else { parts.append("") }
        parts.append(manifest.disk.map { String($0) } ?? "")
        return parts.joined(separator: ",")
    }

    /// Puts the base disk (never booted by this build) into the work bundle.
    private func prepareBase() async throws {
        let agentBinary = try Bootstrap.locateAgent()
        var config: VMConfig
        switch manifest.source {
        case .recovery, .host:
            throw UVMError.usage("images from recovery or host are built on Intel Macs")
        case let .ipsw(source, sha):
            log("resolving restore image \(source ?? "latest")")
            let reporter = PercentReporter(label: "  downloading IPSW")
            let ipsw = try await RestoreImages.resolve(source, sha256: sha, paths: store.paths) { reporter.report($0) }
            let restoreImage = try await RestoreImages.load(ipsw)
            (_, config) = try MacOSInstall.createBundle(
                at: work.url, restoreImage: restoreImage, cpus: manifest.cpus, memory: manifest.memory,
                diskSize: manifest.disk ?? 80 * 1024 * 1024 * 1024, display: manifest.display)
            log("installing macOS \(config.osVersion ?? "") (\(config.osBuild ?? "")); this takes a while")
            var lastInstall = -1
            try await MacOSInstall.install(bundle: work, config: config, ipsw: ipsw) { fraction in
                let p = Int(fraction * 100)
                if p / 10 != lastInstall / 10 { lastInstall = p; self.log("  installing \(p)%") }
            }
            log("preparing the guest (user \(manifest.user.name), SSH, uvm-agent)")
            try Bootstrap.run(disk: work.diskURL, options: .init(createUser: true, user: manifest.user, agentBinary: agentBinary))
            config.defaultUser = manifest.user.name
            config.agent = true
        case let .bundle(path):
            let dir = manifest.resolve(path)
            guard VMBundle(url: dir).hasDisk else { throw UVMError.notFound("disk.img in \(dir.path)") }
            try VMBundle.copyFiles(from: dir, to: work.url)
            config = try work.config()
            try applyHardware(&config)
            if !config.agent {
                log("installing uvm-agent")
                try Bootstrap.run(disk: work.diskURL, options: .init(createUser: false, user: manifest.user, agentBinary: agentBinary))
                config.agent = true
            }
        case let .image(ref):
            let base = try store.image(ref)
            try VMBundle.copyFiles(from: base.bundle.url, to: work.url)
            config = try work.config()
            try applyHardware(&config)
            if !config.agent {
                log("installing uvm-agent into the base image")
                try Bootstrap.run(disk: work.diskURL, options: .init(createUser: false, user: manifest.user, agentBinary: agentBinary))
                config.agent = true
            }
        }
        config.macAddress = VMConfig.randomMACAddress()
        try work.writeConfig(config)
    }

    private func disableSIP() async throws {
        var config = try work.config()
        if config.labels[Self.sipLabel] == "disabled" { return }
        let scripts: [[Recovery.Action]]
        if let custom = manifest.recoveryScript {
            scripts = [try Recovery.parse(custom)]
        } else {
            scripts = Recovery.defaultScripts(user: manifest.user.name, password: manifest.user.password)
        }
        log("turning System Integrity Protection off")
        try await Recovery.disableSIP(bundle: work, scripts: scripts, agentTimeout: agentTimeout, log: log)
        config = try work.config()
        config.labels[Self.sipLabel] = "disabled"
        try work.writeConfig(config)
    }

    static let sipLabel = "dev.uvm.sip"

    private func applyHardware(_ config: inout VMConfig) throws {
        if let cpus = manifest.cpus { config.cpuCount = cpus }
        if let memory = manifest.memory { config.memorySize = memory }
        if let display = manifest.display { config.display = display }
        if let disk = manifest.disk, disk != config.diskSize {
            try work.resizeDisk(to: disk)
            config.diskSize = disk
            needsGrow = true
        }
    }

    private func describeSource() -> String {
        switch manifest.source {
        case let .ipsw(s, _): return "ipsw:\(s ?? "latest")"
        case let .bundle(p): return "disk:\(p)"
        case let .image(r): return r.description
        case let .host(selection): return "host:\(selection)"
        case let .recovery(v, sha): return "recovery\(v.map { ":" + $0 } ?? "")\(sha.map { "@sha256:" + $0 } ?? "")"
        }
    }

    // MARK: Steps

    func describe(_ step: BuildManifest.Step) throws -> String {
        let merged = manifest.env
        func envText(_ env: [String: String]) -> String {
            var e = merged
            for (k, v) in env { e[k] = v }
            return e.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "\n")
        }
        switch step {
        case let .run(command, env, user):
            return Self.hash("run", command, envText(env), user ?? "")
        case let .script(path, args, env, user):
            let url = manifest.resolve(path)
            guard let data = try? Data(contentsOf: url) else { throw UVMError.notFound("script \(url.path)") }
            return Self.hash("script", Digest.sha256(data), args.joined(separator: "\u{0}"), envText(env), user ?? "")
        case let .copy(src, dst, user):
            return Self.hash("copy", try Self.contentHash(manifest.resolve(src)), dst, user ?? "")
        case let .disable(labels):
            return Self.hash("disable", labels.joined(separator: "\n"))
        case let .offline(script, command, env):
            var content = command ?? ""
            if let script {
                let url = manifest.resolve(script)
                guard let data = try? Data(contentsOf: url) else { throw UVMError.notFound("script \(url.path)") }
                content = Digest.sha256(data)
            }
            return Self.hash("offline", content, envText(env))
        case .reboot:
            return "reboot"
        }
    }

    private func run(_ step: BuildManifest.Step, number n: Int) async throws {
        switch step {
        case let .run(command, env, user):
            log("step \(n): run \(command.split(separator: "\n").first ?? "")")
            let r = try await ensureRunning()
            try check(await exec(r, ["/bin/bash", "-e", "-c", command], env: env, user: user), n)
        case let .script(path, args, env, user):
            let url = manifest.resolve(path)
            log("step \(n): script \(url.lastPathComponent)")
            let data = try Data(contentsOf: url)
            let r = try await ensureRunning()
            let guestPath = "/private/tmp/uvm-step-\(n)-\(url.lastPathComponent)"
            try check(await exec(r, ["/bin/sh", "-c", "cat > '\(guestPath)' && chmod 755 '\(guestPath)'"],
                                 env: [:], user: nil, stdin: data), n)
            try check(await exec(r, ["/bin/bash", guestPath] + args, env: env, user: user), n)
            _ = try? await exec(r, ["/bin/rm", "-f", guestPath], env: [:], user: nil)
        case let .copy(src, dst, user):
            let url = manifest.resolve(src)
            log("step \(n): copy \(url.lastPathComponent) to \(dst)")
            try await copy(try await ensureRunning(), from: url, to: dst, owner: user, step: n)
        case let .disable(labels):
            log("step \(n): disable \(labels.count) launchd job(s)")
            let r = try await ensureRunning()
            let user = try work.config().defaultUser
            var lines = ["uid=$(id -u '\(user)')"]
            for label in labels {
                let parts = label.split(separator: "/", maxSplits: 1).map(String.init)
                let (domain, name) = parts.count == 2 ? (parts[0], parts[1]) : ("system", parts[0])
                let target = domain == "user" ? "gui/$uid/\(name)" : "system/\(name)"
                lines.append("launchctl disable '\(target)' || echo 'could not disable \(name)' >&2")
                if domain == "user" { lines.append("launchctl disable 'user/'$uid'/\(name)' 2>/dev/null || true") }
            }
            try check(await exec(r, ["/bin/sh", "-c", lines.joined(separator: "\n")], env: [:], user: nil), n)
        case let .offline(script, command, env):
            log("step \(n): offline \(script ?? "script")")
            try await shutdown()
            var merged = manifest.env
            for (k, v) in env { merged[k] = v }
            try Bootstrap.runOffline(disk: work.diskURL, script: script.map(manifest.resolve), command: command, env: merged)
        case .reboot:
            log("step \(n): reboot")
            try await shutdown()
        }
    }

    private func check(_ status: Int32, _ step: Int) throws {
        guard status == 0 else { throw UVMError("provisioning step \(step) failed with exit status \(status)", tag: "build-failed") }
    }

    private func copy(_ runner: VMRunner, from url: URL, to dst: String, owner: String?, step: Int) async throws {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { throw UVMError.notFound("\(url.path)") }
        let q = dst.replacingOccurrences(of: "'", with: "'\\''")
        let chown = owner.map { " && chown -R '\($0)' '\(q)'" } ?? ""
        if isDir.boolValue {
            let tar = Process()
            tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            tar.arguments = ["-C", url.path, "-cf", "-", "."]
            let pipe = Pipe()
            tar.standardOutput = pipe
            try tar.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            tar.waitUntilExit()
            guard tar.terminationStatus == 0 else { throw UVMError("tar failed for \(url.path)") }
            try check(await exec(runner, ["/bin/sh", "-c", "mkdir -p '\(q)' && tar -C '\(q)' -xf -\(chown)"],
                                 env: [:], user: nil, stdin: data), step)
        } else {
            let data = try Data(contentsOf: url)
            try check(await exec(runner, ["/bin/sh", "-c", "mkdir -p \"$(dirname '\(q)')\" && cat > '\(q)'\(chown)"],
                                 env: [:], user: nil, stdin: data), step)
        }
    }

    private func exec(_ runner: VMRunner, _ argv: [String], env: [String: String], user: String?, stdin: Data? = nil) async throws -> Int32 {
        var merged = manifest.env
        for (k, v) in env { merged[k] = v }
        let channel = try await runner.connectAgent()
        let request = AgentProtocol.Request(op: .exec, argv: argv, env: merged, user: user ?? "root")
        return try await Task.detached {
            try AgentClient.exec(channel, request, io: .init(stdin: nil), stdinData: stdin ?? Data())
        }.value
    }

    // MARK: Hashing

    static func hash(_ parts: String...) -> String {
        Digest.sha256(Data(parts.joined(separator: "\u{1}").utf8))
    }

    static func contentHash(_ url: URL) throws -> String {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { throw UVMError.notFound(url.path) }
        if !isDir.boolValue { return Digest.sha256(try Data(contentsOf: url)) }
        var parts: [String] = []
        let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey])
        while let item = e?.nextObject() as? URL {
            let rel = String(item.path.dropFirst(url.path.count))
            if (try? item.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                parts.append(rel + ":" + Digest.sha256(try Data(contentsOf: item)))
            } else {
                parts.append(rel + "/")
            }
        }
        return Digest.sha256(Data(parts.sorted().joined(separator: "\n").utf8))
    }

    static func seconds(since date: Date) -> String {
        String(format: "%.1f s", Date().timeIntervalSince(date))
    }
}
#endif
