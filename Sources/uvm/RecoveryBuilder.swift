import Foundation
import UVMCore
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Builds images on the macOS recovery base (Intel): disk.img is the recovery boot
/// disk this Mac makes from Apple's file, and the steps' results live on the data
/// disk (disks/uvmdata.img, /Volumes/uvmdata in the guest), the only disk pushed.
/// Each step's data disk is cached under a key chained from the base and the steps.
@MainActor
final class RecoveryBuilder {
    var dataDisk: String { manifest.layer.name }
    var guestData: String { "/Volumes/" + manifest.layer.name }

    let store: Store
    let manifest: BuildManifest
    let log: (String) -> Void
    var useCache = true

    init(store: Store, manifest: BuildManifest, log: @escaping (String) -> Void) {
        self.store = store
        self.manifest = manifest
        self.log = log
    }

    private var cacheRoot: URL { store.paths.cache.appendingPathComponent("recovery-steps", isDirectory: true) }

    func build(tag: ImageReference) async throws -> LocalImage {
        let start = Date()
        let waitForWorkDisk = DirectBootSession.workDiskTemplateInBackground()
        let base: BaseImage, baseDirectory: URL
        switch manifest.source {
        case let .recovery(version, _) where VMM.guestArch == Arch.arm64:
            if let version { throw UVMError.usage("from: recovery:\(version) isn't there on Apple silicon yet; write from: recovery") }
            if manifest.secure { throw UVMError.usage("secure: true isn't there on Apple silicon yet") }
            (base, baseDirectory) = try RecoveryBase.prepareArm64(store: store, log: log)
        case let .recovery(version, sha):
            let want = sha.map { BaseImage(sha256: $0, size: 0, osVersion: version, recipe: "") }
            (base, baseDirectory) = try await RecoveryBase.prepare(store: store, want: want, version: version, secure: manifest.secure, log: log)
        case let .host(selection):
            if manifest.secure { throw UVMError.usage("secure: true needs `from: recovery`") }
            (base, baseDirectory) = try HostBase.prepare(store: store, want: nil, selection: selection, log: log)
        default: throw UVMError("not a recovery or host manifest")
        }
        log("base \(base.reference) ready after \(Self.seconds(since: start))")
        if !manifest.services.isEmpty, base.layout == BaseImage.arm64Direct {
            throw UVMError.usage("services: isn't there on Apple silicon yet")
        }
        if manifest.layer.writable, base.layout != BaseImage.hfsKCBoot, base.layout != BaseImage.arm64Direct {
            throw UVMError.usage("layer.writable needs a base that starts directly (\(BaseImage.hfsKCBoot))")
        }
        if !manifest.services.isEmpty {
            try ServiceLayerMaker.ensure(base: base, baseDisk: baseDirectory.appendingPathComponent("disk.img"), names: manifest.services, log: log)
        }

        let dataSize = manifest.layerSize
        let config = manifest.recoveryBuildConfig(base: base)

        var keys: [String] = []
        let descriptor = manifest.layer.descriptor.map { String(decoding: $0, as: UTF8.self) } ?? ""
        var key = Self.hash("recovery", base.sha256, base.recipe, String(dataSize), String(config.cpuCount), String(config.memorySize),
                            dataDisk, descriptor)
        if !manifest.services.isEmpty { key = Self.hash(key, "services", manifest.services.joined(separator: ",")) }
        if !manifest.bootArguments.isEmpty { key = Self.hash(key, "boot-args", manifest.bootArguments.joined(separator: " ")) }
        keys.append(key)
        for step in manifest.steps {
            key = Self.hash(key, try describe(step))
            keys.append(key)
        }

        let work = try store.paths.makeTemporaryDirectory(prefix: "build")
        let bundle = VMBundle(url: work)
        defer { try? FileManager.default.removeItem(at: work) }
        try bundle.writeConfig(config)
        try RecoveryBase.install(base: baseDirectory, into: bundle)
        try FileManager.default.createDirectory(at: bundle.diskURL(named: dataDisk).deletingLastPathComponent(),
                                                withIntermediateDirectories: true)

        var done = 0
        if useCache {
            for i in stride(from: keys.count - 1, through: 0, by: -1) {
                let cached = cacheRoot.appendingPathComponent(keys[i]).appendingPathComponent("\(dataDisk).img")
                if FileManager.default.fileExists(atPath: cached.path) {
                    try FileManager.default.copyItem(at: cached, to: bundle.diskURL(named: dataDisk))
                    done = i + 1
                    log(i == 0 ? "data disk from cache" : "steps 1-\(i) from cache")
                    break
                }
            }
        }
        if done == 0 {
            try makeDataDisk(at: bundle.diskURL(named: dataDisk), size: dataSize)
            try saveToCache(bundle, key: keys[0])
            done = 1
        }

        if done < keys.count {
            let backend = try Backends.select(nil, for: config)
            try backend.require(.agent, for: config)
            let control = try ControlSocket.path(for: work, name: "build")
            var options = LaunchOptions(controlPath: control)
            options.logPath = work.appendingPathComponent("console.log").path
            log("booting the recovery VM (\(backend.name))")
            let handle = try await backend.launch(bundle: bundle, config: config, options: options)
            var stopped = false
            do {
                let info = try await handle.waitForAgent(timeout: 600)
                log("guest shell ready after \(Self.seconds(since: start)) (macOS \(info.osVersion))")
                let writes = work.appendingPathComponent(DiskWrites.fileName)
                let written = DiskWrites.writtenPages(of: writes)
                for i in done..<keys.count {
                    let step = manifest.steps[i - 1]
                    try await run(step, number: i, handle: handle)
                    _ = try await exec(handle, ["/bin/sync"], env: [:])
                    if DiskWrites.writtenPages(of: writes) > written {
                        throw UVMError(DiskWrites.lostInBuild(step: i, layer: guestData), tag: "build-failed")
                    }
                    try await snapshot(handle: handle, bundle: bundle, key: keys[i])
                }
                await handle.stop(timeout: 60, force: false)
                stopped = true
            } catch {
                if !stopped { await handle.stop(timeout: 0, force: true) }
                let kept = store.paths.cache.appendingPathComponent("build-logs/last", isDirectory: true)
                try? FileManager.default.removeItem(at: kept)
                try? FileManager.default.createDirectory(at: kept.deletingLastPathComponent(), withIntermediateDirectories: true)
                if (try? FileManager.default.copyItem(at: work.appendingPathComponent("logs"), to: kept)) != nil {
                    self.log("the VM's logs are kept in \(kept.path)")
                }
                if let log = try? String(contentsOfFile: options.logPath!, encoding: .utf8) {
                    self.log("last console lines:\n" + log.split(separator: "\n").suffix(15).joined(separator: "\n"))
                }
                throw error
            }
        }

        let clean = cacheRoot.appendingPathComponent(keys[keys.count - 1]).appendingPathComponent("\(dataDisk).img")
        if FileManager.default.fileExists(atPath: clean.path) {
            try? FileManager.default.removeItem(at: bundle.diskURL(named: dataDisk))
            try FileManager.default.copyItem(at: clean, to: bundle.diskURL(named: dataDisk))
        }
        do {
            if !manifest.steps.isEmpty { try Self.remake(layer: bundle.diskURL(named: dataDisk), name: dataDisk, size: dataSize, log: log) }
        } catch {
            let kept = store.paths.cache.appendingPathComponent("build-logs/last-layer", isDirectory: true)
            try? FileManager.default.removeItem(at: kept)
            try? FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
            if (try? FileManager.default.copyItem(at: bundle.diskURL(named: dataDisk), to: kept.appendingPathComponent("\(dataDisk).img"))) != nil {
                log("the layer that could not be read is kept in \(kept.path)")
            }
            throw error
        }
        var final = try bundle.config()
        final.disks = manifest.recoveryImageDisks(final.disks)
        try bundle.writeConfig(final)
        let image = try store.saveImage(from: bundle, as: tag,
                                        meta: ImageMeta(reference: tag.description, source: "build:\(manifest.baseDirectory.path)",
                                                        run: manifest.run))
        waitForWorkDisk()
        log("built \(tag) in \(Self.seconds(since: start))")
        return image
    }

    /// Takes what the steps wrote and deleted out of the layer's free space; a volume that wasn't unmounted cleanly is made anew from its files.
    static func remake(layer url: URL, name: String, size: UInt64, log: (String) -> Void) throws {
        #if os(macOS)
        if try HFSDisk.clean(url) {
            log("layer \(name) cleared of what the steps deleted")
            return
        }
        let fm = FileManager.default
        let mount = fm.temporaryDirectory.appendingPathComponent("uvm-layer-\(getpid())")
        try? fm.removeItem(at: mount)
        try fm.createDirectory(at: mount, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: mount) }
        let clone = try LayerMount.attachReplayed(url, at: mount, owners: true)
        defer { try? fm.removeItem(at: clone) }
        var attached = true
        defer { if attached { _ = try? HostTool.run(["/usr/bin/hdiutil", "detach", "-force", mount.path], quiet: true) } }
        let files = url.deletingLastPathComponent().appendingPathComponent("files-\(getpid())", isDirectory: true)
        _ = try? HostTool.run(["/bin/rm", "-rf", files.path], sudo: true, quiet: true)
        defer { _ = try? HostTool.run(["/bin/rm", "-rf", files.path], sudo: true, quiet: true) }
        try HostTool.run(["/usr/bin/rsync", "-a", "--exclude=/.fseventsd", "--exclude=/.Spotlight-V100", "--exclude=/.Trashes",
                          "--exclude=/.TemporaryItems", mount.path + "/", files.path + "/"], sudo: true)
        let out = url.deletingLastPathComponent().appendingPathComponent("fresh-\(getpid())")
        try? fm.removeItem(at: out.appendingPathExtension("cdr"))
        let mb = max(64, size / (1024 * 1024))
        try HostTool.run(["/usr/bin/hdiutil", "create", "-fs", "JHFS+", "-volname", name, "-size", "\(mb)m", "-layout", "GPTSPUD",
                          "-format", "UDTO", "-srcfolder", files.path, out.path], sudo: true)
        try HostTool.run(["/usr/sbin/chown", "\(getuid())", out.appendingPathExtension("cdr").path], sudo: true)
        _ = try? HostTool.run(["/usr/bin/hdiutil", "detach", "-force", mount.path], quiet: true)
        attached = false
        try fm.removeItem(at: url)
        try fm.moveItem(at: out.appendingPathExtension("cdr"), to: url)
        log("layer \(name) made anew from its files")
        #endif
    }

    private func makeDataDisk(at url: URL, size: UInt64) throws {
        #if os(macOS)
        let src = url.deletingLastPathComponent().appendingPathComponent("datadir-\(getpid())")
        try? FileManager.default.removeItem(at: src)
        try FileManager.default.createDirectory(at: src.appendingPathComponent("work"), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: src.appendingPathComponent("uvm-session").path, contents: nil)
        if let descriptor = manifest.layer.descriptor {
            FileManager.default.createFile(atPath: src.appendingPathComponent("uvm-layer.json").path, contents: descriptor)
        }
        defer { try? FileManager.default.removeItem(at: src) }
        let out = url.deletingPathExtension()
        let mb = max(64, size / (1024 * 1024))
        if try HFSDisk.make(volume: dataDisk, megabytes: mb, from: src, at: url) { return }
        try HostTool.run(["/usr/bin/hdiutil", "create", "-fs", "JHFS+", "-volname", dataDisk,
                          "-size", "\(mb)m", "-layout", "GPTSPUD", "-format", "UDTO", "-srcfolder", src.path, out.path])
        try FileManager.default.moveItem(at: out.appendingPathExtension("cdr"), to: url)
        #else
        throw UVMError.usage("recovery-based images are built on Intel Macs")
        #endif
    }

    private func saveToCache(_ bundle: VMBundle, key: String) throws {
        let dir = cacheRoot.appendingPathComponent(key)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: bundle.diskURL(named: dataDisk), to: dir.appendingPathComponent("\(dataDisk).img"))
    }

    /// The layer is remounted read-only around the copy, so the copy is a cleanly unmounted volume.
    private func snapshot(handle: VMHandle, bundle: VMBundle, key: String) async throws {
        _ = try await exec(handle, ["/bin/rm", "-rf"] + [".fseventsd", ".Spotlight-V100", ".Trashes", ".TemporaryItems"].map { "\(guestData)/\($0)" },
                           env: [:], cwd: "/")
        _ = try await exec(handle, ["/bin/sync"], env: [:])
        let clean = (try? await exec(handle, ["/sbin/mount", "-u", "-r", guestData], env: [:], cwd: "/")) == 0
        let paused = try? ControlSocket.command(handle.controlPath, "PAUSE")
        if let paused, paused != "OK" { FileHandle.standardError.write(Data("uvm: PAUSE: \(paused)\n".utf8)) }
        do {
            try saveToCache(bundle, key: key)
        } catch {
            if paused != nil { _ = try? ControlSocket.command(handle.controlPath, "RESUME") }
            throw error
        }
        if paused != nil { _ = try? ControlSocket.command(handle.controlPath, "RESUME") }
        if clean { _ = try await exec(handle, ["/sbin/mount", "-u", "-w", guestData], env: [:], cwd: "/") }
    }

    // MARK: Steps

    func describe(_ step: BuildManifest.Step) throws -> String {
        func envText(_ env: [String: String]) -> String {
            var e = manifest.env
            for (k, v) in env { e[k] = v }
            return e.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "\n")
        }
        switch step {
        case let .run(command, env, _):
            return Self.hash("run", command, envText(env))
        case let .script(path, args, env, _):
            let url = manifest.resolve(path)
            guard let data = try? Data(contentsOf: url) else { throw UVMError.notFound("script \(url.path)") }
            return Self.hash("script", Digest.sha256(data), args.joined(separator: "\u{0}"), envText(env))
        case let .copy(src, dst, _):
            return Self.hash("copy", try Self.contentHash(manifest.resolve(src)), try guestPath(dst))
        case .reboot, .disable, .offline:
            throw UVMError.usage("recovery-based images support run, script and copy steps")
        }
    }

    /// Only the data disk is kept, so copies go there: relative paths are under
    /// /Volumes/uvmdata, and absolute ones must be too.
    func guestPath(_ dst: String) throws -> String {
        if dst.hasPrefix("/") {
            guard dst == guestData || dst.hasPrefix(guestData + "/") else {
                throw UVMError.usage("copy destination \(dst) would be lost: only the data disk (\(guestData)) is kept in recovery-based images")
            }
            return dst
        }
        return guestData + "/" + dst
    }

    private func run(_ step: BuildManifest.Step, number n: Int, handle: VMHandle) async throws {
        switch step {
        case let .run(command, env, _):
            log("step \(n): run \(command.split(separator: "\n").first ?? "")")
            try check(await exec(handle, ["/bin/bash", "-e", "-c", command], env: env), n)
        case let .script(path, args, env, _):
            let url = manifest.resolve(path)
            log("step \(n): script \(url.lastPathComponent)")
            let guest = "/tmp/uvm-step-\(n)-\(url.lastPathComponent)"
            try check(await exec(handle, ["/bin/sh", "-c", "cat > '\(guest)' && chmod 755 '\(guest)'"], env: [:],
                                 stdin: try Data(contentsOf: url)), n)
            try check(await exec(handle, ["/bin/bash", guest] + args, env: env), n)
        case let .copy(src, dst, _):
            let url = manifest.resolve(src)
            let target = try guestPath(dst)
            log("step \(n): copy \(url.lastPathComponent) to \(target)")
            try await copy(handle, from: url, to: target, step: n)
        case .reboot, .disable, .offline:
            throw UVMError.usage("recovery-based images support run, script and copy steps")
        }
    }

    private func copy(_ handle: VMHandle, from url: URL, to dst: String, step: Int) async throws {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { throw UVMError.notFound(url.path) }
        let q = dst.replacingOccurrences(of: "'", with: "'\\''")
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
            try check(await exec(handle, ["/bin/sh", "-c", "mkdir -p '\(q)' && tar -C '\(q)' -xf -"], env: [:], stdin: data), step)
        } else {
            try check(await exec(handle, ["/bin/sh", "-c", "mkdir -p \"$(dirname '\(q)')\" && cat > '\(q)'"], env: [:],
                                 stdin: try Data(contentsOf: url)), step)
        }
    }

    private func check(_ status: Int32, _ step: Int) throws {
        guard status == 0 else { throw UVMError("build step \(step) failed with exit status \(status)", tag: "build-failed") }
    }

    private func exec(_ handle: VMHandle, _ argv: [String], env: [String: String], stdin: Data? = nil, cwd: String? = nil) async throws -> Int32 {
        var merged = manifest.env
        for (k, v) in env { merged[k] = v }
        merged["UVM_DATA"] = guestData
        let channel = try await handle.connectAgent()
        let request = AgentProtocol.Request(op: .exec, argv: argv, env: merged, user: "root", cwd: cwd ?? guestData)
        let log = self.log
        return try await Task.detached {
            try AgentClient.exec(channel, request,
                                 io: .init(stdin: nil, stdout: { d in log("  " + String(decoding: d, as: UTF8.self).trimmingCharacters(in: .newlines)) },
                                           stderr: { d in log("  " + String(decoding: d, as: UTF8.self).trimmingCharacters(in: .newlines)) }),
                                 stdinData: stdin ?? Data())
        }.value
    }

    static func hash(_ parts: String...) -> String {
        String(Digest.sha256(Data(parts.joined(separator: "\u{1}").utf8)).dropFirst("sha256:".count))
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

/// A layer whose volume wasn't unmounted cleanly in the guest (its journal not yet written back) attaches only
/// read-write, which replays the journal. Its clone is attached instead, so the layer itself stays as it is.
enum LayerMount {
    static func attachReplayed(_ disk: URL, at mount: URL, owners: Bool) throws -> URL {
        #if os(macOS)
        let clone = disk.deletingLastPathComponent().appendingPathComponent(".replay-\(getpid())-\(disk.lastPathComponent)")
        try? FileManager.default.removeItem(at: clone)
        try FileManager.default.copyItem(at: disk, to: clone)
        do {
            try HostTool.run(["/usr/bin/hdiutil", "attach", "-nobrowse", "-noverify", "-owners", owners ? "on" : "off",
                              "-imagekey", "diskimage-class=CRawDiskImage", "-mountpoint", mount.path, clone.path])
        } catch {
            try? FileManager.default.removeItem(at: clone)
            throw error
        }
        return clone
        #else
        throw UVMError.usage("layers are read on macOS")
        #endif
    }
}

/// Lists what a data disk holds and refuses Apple's programs, before a push.
enum DiskContents {
    struct Entry { var path: String; var size: UInt64; var sha256: String }

    static func list(_ disk: URL) throws -> [Entry] {
        #if os(macOS)
        let mount = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-disk-\(getpid())-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: mount) }
        let clone = try LayerMount.attachReplayed(disk, at: mount, owners: false)
        defer { try? FileManager.default.removeItem(at: clone) }
        defer { _ = try? HostTool.run(["/usr/bin/hdiutil", "detach", "-force", mount.path], quiet: true) }
        var entries: [Entry] = []
        let root = mount.resolvingSymlinksInPath().path
        let e = FileManager.default.enumerator(at: mount.resolvingSymlinksInPath(), includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])
        while let item = e?.nextObject() as? URL {
            let values = try? item.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values?.isRegularFile == true else { continue }
            let path = item.resolvingSymlinksInPath().path
            guard path.hasPrefix(root + "/") else { continue }
            let rel = String(path.dropFirst(root.count))
            if rel.hasPrefix("/.fseventsd") || rel.hasPrefix("/.Spotlight") || rel.hasPrefix("/.Trashes") { continue }
            if try appleSigned(item) {
                throw UVMError("\(disk.lastPathComponent) holds a program signed by Apple (\(rel)); Apple's files can't be pushed",
                               tag: "apple-file")
            }
            entries.append(Entry(path: rel, size: UInt64(values?.fileSize ?? 0),
                                 sha256: String(try Digest.sha256(file: item).dropFirst("sha256:".count))))
        }
        return entries.sorted { $0.path < $1.path }
        #else
        throw UVMError.usage("listing a disk needs macOS")
        #endif
    }

    private static func appleSigned(_ url: URL) throws -> Bool {
        guard let h = FileHandle(forReadingAtPath: url.path) else { return false }
        let magic = h.readData(ofLength: 4)
        try? h.close()
        let machO: [[UInt8]] = [[0xcf, 0xfa, 0xed, 0xfe], [0xce, 0xfa, 0xed, 0xfe], [0xca, 0xfe, 0xba, 0xbe]]
        guard machO.contains(Array(magic)) else { return false }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        p.arguments = ["-dvv", url.path]
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        let text = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        return text.contains("Authority=Software Signing") || text.contains("Authority=Apple Code Signing Certification Authority")
    }
}
