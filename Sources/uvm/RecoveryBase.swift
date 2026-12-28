import Foundation
import UVMCore
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Runs host tools for the recovery base, optionally through sudo.
enum HostTool {
    /// hdiutil fails now and then on CI Macs ("Resource busy"); it gets three tries.
    @discardableResult
    static func run(_ argv: [String], sudo: Bool = false, environment: [String: String] = [:], quiet: Bool = false) throws -> String {
        let tries = argv.first?.hasSuffix("/hdiutil") == true && argv.dropFirst().first != "detach" ? 3 : 1
        for attempt in 1...tries {
            do {
                return try runOnce(argv, sudo: sudo, environment: environment, quiet: quiet)
            } catch where attempt < tries {
                FileHandle.standardError.write(Data("uvm: \(error); trying again\n".utf8))
                sleep(5)
            }
        }
        return try runOnce(argv, sudo: sudo, environment: environment, quiet: quiet)
    }

    private static func runOnce(_ argv: [String], sudo: Bool, environment: [String: String], quiet: Bool) throws -> String {
        var args = argv
        if sudo && getuid() != 0 {
            let env = environment.map { "\($0.key)=\($0.value)" }
            args = ["/usr/bin/sudo", "-n", "/usr/bin/env"] + env + argv
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: args[0])
        p.arguments = Array(args.dropFirst())
        if !sudo || getuid() == 0 {
            var e = ProcessInfo.processInfo.environment
            for (k, v) in environment { e[k] = v }
            p.environment = e
        }
        let out = Pipe()
        p.standardOutput = out
        let err = Pipe()
        p.standardError = quiet ? FileHandle.nullDevice : err
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let errData = quiet ? Data() : err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        guard p.terminationStatus == 0 else {
            let detail = (String(decoding: errData, as: UTF8.self) + text).split(separator: "\n").suffix(5).joined(separator: "\n")
            let sudoHint = sudo && detail.contains("password") ? " (uvm needs sudo without a password prompt here, or run `sudo -v` first)" : ""
            throw UVMError("\(URL(fileURLWithPath: argv[0]).lastPathComponent) \(argv.dropFirst().joined(separator: " ").suffix(300)) failed (status \(p.terminationStatus))\(sudoHint): \(detail.isEmpty ? text.suffix(400).description : detail)")
        }
        return text
    }
}

/// Apple's macOS recovery (BaseSystem.dmg) as an image base on Intel Macs. Each Mac
/// gets the file from Apple itself (its own Recovery volume or Apple's update
/// server) and turns it into a boot disk with uvm's recovery scripts; images only
/// carry the file's SHA-256, so nothing of Apple's is ever pushed.
enum RecoveryBase {
    static let flags = ["MODE": "session", "EARLY": "1", "INSPECT": "0"]

    /// Where uvm's recovery scripts (vmm/recovery) are.
    static func scriptsDirectory() throws -> URL {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let env = ProcessInfo.processInfo.environment["UVM_RECOVERY_SCRIPTS"] { candidates.append(URL(fileURLWithPath: env)) }
        let dir = Executable.url.deletingLastPathComponent()
        candidates += [dir.appendingPathComponent("../libexec/macos-uvm/recovery").standardizedFileURL,
                       URL(fileURLWithPath: "/usr/local/libexec/macos-uvm/recovery")]
        var up = dir
        for _ in 0..<6 {
            candidates.append(up.appendingPathComponent("vmm/recovery"))
            up = up.deletingLastPathComponent()
        }
        guard let found = candidates.first(where: { fm.fileExists(atPath: $0.appendingPathComponent("mkrecovery.sh").path) }) else {
            throw UVMError.notFound("uvm's recovery scripts (mkrecovery.sh); reinstall macos-uvm or set UVM_RECOVERY_SCRIPTS")
        }
        return found
    }

    /// The vmm tree whose ci/mkbase.sh makes the direct-boot base (vmm/ in the repo, libexec/macos-uvm/vmm installed).
    static func vmmTree() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let env = ProcessInfo.processInfo.environment["UVM_VMM_TREE"] { candidates.append(URL(fileURLWithPath: env)) }
        let dir = Executable.url.deletingLastPathComponent()
        candidates += [dir.appendingPathComponent("../libexec/macos-uvm/vmm").standardizedFileURL,
                       URL(fileURLWithPath: "/usr/local/libexec/macos-uvm/vmm")]
        var up = dir
        for _ in 0..<6 {
            candidates.append(up.appendingPathComponent("vmm"))
            up = up.deletingLastPathComponent()
        }
        return candidates.first { fm.fileExists(atPath: $0.appendingPathComponent("ci/mkbase.sh").path) }
    }

    /// The layout new bases get: the direct boot when this Mac has mkbase.sh, unless UVM_BASE_LAYOUT=apfs-opencore.
    static func defaultLayout() -> String {
        if ProcessInfo.processInfo.environment["UVM_BASE_LAYOUT"] == BaseImage.apfsOpenCore { return BaseImage.apfsOpenCore }
        return vmmTree() == nil ? BaseImage.apfsOpenCore : BaseImage.hfsKCBoot
    }

    static let directFlags = ["WARMLIST": "0", "CACHE_HASHES": "code"]

    /// SHA-256 of what turns Apple's file into a direct-boot base: mkbase.sh and what it runs.
    static func directFlags(secure: Bool) -> [String: String] {
        secure ? directFlags.merging(["SECURE": "1"], uniquingKeysWith: { a, _ in a }) : directFlags
    }

    static func directRecipe(secure: Bool = false) throws -> String {
        guard let tree = vmmTree() else { throw UVMError.notFound("uvm's base tools (vmm/ci/mkbase.sh); reinstall macos-uvm or set UVM_VMM_TREE") }
        var parts = ["layout=\(BaseImage.hfsKCBoot)"] + directFlags(secure: secure).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        let fm = FileManager.default
        let fromRecovery = ["volumes.py", "com.github.uvm.agent.plist", "com.github.uvm.net.plist", "com.github.uvm.dns.plist",
                            "datavolume.sh", "rc.cdrom.sh"].map { "recovery/" + $0 }
        for top in ["ci/mkbase.sh", "ci/get-basesystem.sh"] + fromRecovery + ["hostbase", "guest"] {
            let url = tree.appendingPathComponent(top)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            var files = [top]
            if isDir.boolValue {
                files = (fm.subpaths(atPath: url.path) ?? [])
                    .filter { !$0.hasPrefix("build") && !$0.contains("/build/") && !$0.hasPrefix(".") && !$0.contains("/.") }
                    .map { top + "/" + $0 }
                    .filter { var d: ObjCBool = false; return fm.fileExists(atPath: tree.appendingPathComponent($0).path, isDirectory: &d) && !d.boolValue }
                    .sorted()
            }
            for f in files { parts.append(f + ":" + Digest.sha256(try Data(contentsOf: tree.appendingPathComponent(f)))) }
        }
        return String(Digest.sha256(Data(parts.joined(separator: "\n").utf8)).dropFirst("sha256:".count))
    }

    /// SHA-256 of the scripts and settings that turn Apple's file into a boot disk.
    static func recipe() throws -> String {
        let dir = try scriptsDirectory()
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { !$0.hasPrefix(".") }.sorted()
        var parts = flags.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        for name in names {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: dir.appendingPathComponent(name).path, isDirectory: &isDir), isDir.boolValue { continue }
            let data = try Data(contentsOf: dir.appendingPathComponent(name))
            parts.append(name + ":" + Digest.sha256(data))
        }
        return String(Digest.sha256(Data(parts.joined(separator: "\n").utf8)).dropFirst("sha256:".count))
    }

    static func hex(_ digest: String) -> String {
        digest.hasPrefix("sha256:") ? String(digest.dropFirst(7)) : digest
    }

    /// Returns the base (with this Mac's file's hash) and the folder of what was made from it: disk.img, and for the
    /// direct boot boot.kc, boot-uuid, image.json and sources.sha256.
    /// `want` pins the exact file; `version` asks for a macOS version when nothing is pinned: "15", "15.0" or "24A335".
    /// `secure` (or want.secure) makes the direct-boot base for the stock kernel's security checks.
    static func prepare(store: Store, want: BaseImage?, version: String?, secure: Bool = false,
                        log: (String) -> Void) async throws -> (BaseImage, URL) {
        #if os(macOS)
        let layout = want?.layout ?? (want == nil ? defaultLayout() : BaseImage.apfsOpenCore)
        let direct = layout == BaseImage.hfsKCBoot
        let secure = direct && (want?.secure ?? secure)
        let recipeHash = try (direct ? directRecipe(secure: secure) : recipe())
        let root = store.paths.cache.appendingPathComponent(direct ? "bases" : "recovery", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if let want, let ready = cached(root: root, sha: want.sha256, recipe: recipeHash) {
            if direct { writeAgentMarker(into: ready, onlyIfMissing: true) }
            return (try JSON.read(BaseImage.self, from: ready.appendingPathComponent("base.json")), ready)
        }
        let request = try version.flatMap { want == nil ? try RecoveryCatalog.Request($0) : nil }
        if let request, request != .newest(request.major), let entry = try? RecoveryCatalog.find(request, in: RecoveryCatalog.entries(with: added(store))), let ready = cached(root: root, sha: entry.sha256, recipe: recipeHash) {
            return (try JSON.read(BaseImage.self, from: ready.appendingPathComponent("base.json")), ready)
        }
        let dmg = try await fetch(root: store.paths.cache.appendingPathComponent("recovery", isDirectory: true),
                                  want: want, version: version ?? want?.osVersion, log: log)
        let sha = hex(try sha256(of: dmg))
        let size = (try FileManager.default.attributesOfItem(atPath: dmg.path)[.size] as? NSNumber)?.uint64Value ?? 0
        if let want, want.sha256 != sha {
            throw UVMError("this Mac's macOS recovery (sha256 \(sha.prefix(12))…) is not the one the image was built on (\(want.reference)); " +
                           "Apple no longer serves that file here: rebuild the image on `from: recovery`", code: .notFound)
        }
        if let ready = cached(root: root, sha: sha, recipe: recipeHash) {
            if direct { writeAgentMarker(into: ready, onlyIfMissing: true) }
            return (try JSON.read(BaseImage.self, from: ready.appendingPathComponent("base.json")), ready)
        }
        let (osVersion, osBuild) = (try? systemVersion(of: dmg)) ?? (nil, nil)
        var base = BaseImage(sha256: sha, size: size, osVersion: osVersion, osBuild: osBuild,
                             boardID: want?.boardID, recipe: recipeHash, layout: layout, secure: secure ? true : nil)
        if base.boardID == nil, let v = osVersion, let major = v.split(separator: ".").first {
            base.boardID = AppleRecovery.boardIDs(forMajor: String(major)).first
        }
        log("making the recovery base (macOS \(osVersion ?? "?") \(osBuild ?? ""), \(direct ? "direct boot" : "firmware boot"), needs sudo)")
        let work = root.appendingPathComponent("work-\(getpid())", isDirectory: true)
        try? FileManager.default.removeItem(at: work)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let raw = work.appendingPathComponent("BaseSystem")
        try HostTool.run(["/usr/bin/hdiutil", "convert", dmg.path, "-format", "UDTO", "-o", raw.path])
        var outputs = ["disk.img"]
        if direct {
            let tree = try writableTree(store: store, recipe: recipeHash)
            try HostTool.run(["/bin/bash", tree.appendingPathComponent("ci/mkbase.sh").path, work.path],
                             environment: directFlags(secure: secure).merging(prebuiltFlags(installed: vmmTree()), uniquingKeysWith: { a, _ in a }))
            writeAgentMarker(into: work, onlyIfMissing: false)
            outputs += ["boot.kc", "boot-uuid", "image.json", "sources.sha256", BaseAgent.markerName] + (secure ? ["secure-base"] : [])
            base.files = try PushPolicy.contentHash(sourcesList: work.appendingPathComponent("sources.sha256"))
            base.changed = try changedFiles(imageJSON: work.appendingPathComponent("image.json"))
            if let info = try? JSONSerialization.jsonObject(with: Data(contentsOf: work.appendingPathComponent("image.json"))) as? [String: Any] {
                if base.osVersion == nil, let v = info["macOS"] as? String, !v.isEmpty { base.osVersion = v }
                if base.osBuild == nil, let b = info["build"] as? String, !b.isEmpty { base.osBuild = b }
            }
        } else {
            let scripts = try scriptsDirectory()
            try HostTool.run(["/bin/bash", scripts.appendingPathComponent("mkrecovery.sh").path,
                              raw.path + ".cdr", work.appendingPathComponent("disk.img").path, work.appendingPathComponent("facts.txt").path],
                             environment: flags)
        }
        let dest = root.appendingPathComponent("\(sha)-\(recipeHash.prefix(16))", isDirectory: true)
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        for name in outputs {
            try FileManager.default.moveItem(at: work.appendingPathComponent(name), to: dest.appendingPathComponent(name))
        }
        try JSON.write(base, to: dest.appendingPathComponent("base.json"))
        return (base, dest)
        #else
        throw UVMError.usage("recovery-based images run on Intel Macs")
        #endif
    }

    /// An installed tree comes with its programs built, and apfs-volumes beside it in place of volumes.py,
    /// so that making a base needs neither make nor python3 (both are only stubs without the command line tools).
    static func prebuiltFlags(installed tree: URL?) -> [String: String] {
        guard let tree else { return [:] }
        let volumes = tree.deletingLastPathComponent().appendingPathComponent("apfs-volumes")
        guard access(volumes.path, X_OK) == 0 else { return [:] }
        return ["PREBUILT": "1", "VOLUMES": volumes.path]
    }

    /// mkbase.sh builds the guest programs beside itself; an installed tree is root's, so it runs from this user's copy.
    static func writableTree(store: Store, recipe: String) throws -> URL {
        guard let tree = vmmTree() else { throw UVMError.notFound("uvm's base tools (vmm/ci/mkbase.sh)") }
        if access(tree.appendingPathComponent("guest").path, W_OK) == 0 { return tree }
        let copy = store.paths.cache.appendingPathComponent("vmm-tree/\(recipe.prefix(16))", isDirectory: true)
        if FileManager.default.fileExists(atPath: copy.appendingPathComponent("ci/mkbase.sh").path) { return copy }
        let partial = copy.deletingLastPathComponent().appendingPathComponent("partial-\(getpid())")
        try? FileManager.default.removeItem(at: partial)
        try FileManager.default.createDirectory(at: partial.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: tree, to: partial)
        try? FileManager.default.removeItem(at: copy)
        try FileManager.default.moveItem(at: partial, to: copy)
        return copy
    }


    /// disk.changed of mkbase's image.json: Apple files the recipe changed.
    static func changedFiles(imageJSON: URL) throws -> [String] {
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: imageJSON)) as? [String: Any]
        let disk = object?["disk"] as? [String: Any]
        return (disk?["changed"] as? [String]) ?? []
    }

    /// Gives a pulled image whose base is Apple's recovery its disk.img (and boot files), made on this Mac.
    static func materialize(store: Store, bundle: VMBundle, quiet: Bool) async throws {
        let config = try bundle.config()
        guard let want = config.base, !bundle.hasDisk else { return }
        let log: (String) -> Void = { if !quiet { Console.info($0) } }
        let (made, dir) = try await made(store: store, want: want, log: log)
        try install(base: dir, into: bundle)
        if let services = config.services, !services.isEmpty {
            try ServiceLayers.validate(names: services)
            try ServiceLayerMaker.ensure(base: made, baseDisk: dir.appendingPathComponent("disk.img"), names: services) { if !quiet { Console.info($0) } }
        }
    }

    /// The base an image names, made on this Mac if it isn't there: Apple's recovery or this Mac's own files.
    static func made(store: Store, want: BaseImage, log: (String) -> Void) async throws -> (BaseImage, URL) {
        if want.layout == BaseImage.arm64Direct {
            let (base, dir) = try prepareArm64(store: store, log: log)
            guard base.sha256 == want.sha256 else {
                throw UVMError("this image was built on an Apple silicon base made from other parts (\(want.sha256.prefix(12))…, this uvm makes \(base.sha256.prefix(12))…): "
                               + "build it again with this uvm, or use the uvm it was built with", tag: "base-mismatch")
            }
            return (base, dir)
        }
        switch want.kind {
        case BaseImage.appleRecovery: return try await prepare(store: store, want: want, version: want.osVersion, log: log)
        case BaseImage.hostFiles: return try HostBase.prepare(store: store, want: want, selection: want.selection ?? "full", log: log)
        default: throw UVMError.usage("unknown image base \(want.kind)")
        }
    }

    /// The agent features of a direct-boot base, read from the agent's source in the tree whose recipe made it.
    static func writeAgentMarker(into dir: URL, onlyIfMissing: Bool) {
        let file = dir.appendingPathComponent(BaseAgent.markerName)
        if onlyIfMissing, FileManager.default.fileExists(atPath: file.path) { return }
        guard let source = vmmTree().flatMap({ try? String(contentsOf: $0.appendingPathComponent("guest/agent.c"), encoding: .utf8) }) else { return }
        try? Data(BaseAgent.marker(BaseAgent.features(agentSource: source)).utf8).write(to: file)
    }

    /// Makes the base of an image or instance again when its agent lacks what these shares need, and installs it under the
    /// bundle's layers; says so in one line.
    static func remakeIfStale(store: Store, bundle: VMBundle, shares: [Share], log: (String) -> Void) async throws {
        let config = try bundle.config()
        let marker = try? String(contentsOf: bundle.bootDirectory.appendingPathComponent(BaseAgent.markerName), encoding: .utf8)
        let missing = BaseAgent.missing(for: shares, layout: config.base?.layout, marker: marker)
        guard let want = config.base, !missing.isEmpty else { return }
        if DiskWrites.hasChanges(in: bundle.url) {
            let name = bundle.url.lastPathComponent
            throw UVMError("instance \(name)'s base predates shared folders (its agent lacks \(missing.joined(separator: ", "))); making it again would "
                           + "replace the system disk that its changes in \(bundle.url.appendingPathComponent(DiskWrites.fileName).path) belong to. "
                           + "Start it without these -v folders, or `uvm rm \(name)` and `uvm run` again", tag: "writes-mismatch")
        }
        log(BaseAgent.remakeNotice(missing: missing))
        let (_, dir) = try await made(store: store, want: want, log: log)
        let made = try? String(contentsOf: dir.appendingPathComponent(BaseAgent.markerName), encoding: .utf8)
        let still = BaseAgent.missing(for: shares, layout: want.layout, marker: made)
        guard still.isEmpty else { throw UVMError(BaseAgent.toolsTooOld(missing: still)) }
        try install(base: dir, into: bundle, replacing: true)
    }

    /// Clones a prepared base into a bundle: disk.img, and boot/ for the direct boot. `replacing` puts it in place of the
    /// bundle's own in one step, so that a failure leaves the old one.
    static func install(base dir: URL, into bundle: VMBundle, replacing: Bool = false) throws {
        let fm = FileManager.default
        let map = dir.appendingPathComponent("disk.map"), arm64 = dir.appendingPathComponent(arm64Image)
        let source = fm.fileExists(atPath: map.path) ? map : fm.fileExists(atPath: arm64.path) ? arm64 : dir.appendingPathComponent("disk.img")
        if replacing {
            let fresh = bundle.url.appendingPathComponent("disk.img.new")
            try? fm.removeItem(at: fresh)
            try fm.copyItem(at: source, to: fresh)
            guard rename(fresh.path, bundle.diskURL.path) == 0 else {
                let error = String(cString: strerror(errno))
                try? fm.removeItem(at: fresh)
                throw UVMError("can't put the new base in place of \(bundle.diskURL.path): \(error)")
            }
        } else {
            try fm.copyItem(at: source, to: bundle.diskURL)
        }
        if fm.fileExists(atPath: arm64.path) {
            try? fm.removeItem(at: bundle.bootDirectory)
            try fm.createDirectory(at: bundle.bootDirectory, withIntermediateDirectories: true)
            for name in arm64Files where fm.fileExists(atPath: dir.appendingPathComponent(name).path) {
                try fm.copyItem(at: dir.appendingPathComponent(name), to: bundle.bootDirectory.appendingPathComponent(name))
            }
            return
        }
        guard fm.fileExists(atPath: dir.appendingPathComponent("boot.kc").path) else { return }
        try? fm.removeItem(at: bundle.bootDirectory)
        try fm.createDirectory(at: bundle.bootDirectory, withIntermediateDirectories: true)
        for name in ["boot.kc", "boot-uuid", "image.json", "sources.sha256", "secure-base", BaseAgent.markerName]
        where fm.fileExists(atPath: dir.appendingPathComponent(name).path) {
            try fm.copyItem(at: dir.appendingPathComponent(name), to: bundle.bootDirectory.appendingPathComponent(name))
        }
    }

    private static func cached(root: URL, sha: String, recipe: String) -> URL? {
        let dir = root.appendingPathComponent("\(sha)-\(recipe.prefix(16))")
        let fm = FileManager.default
        return fm.fileExists(atPath: dir.appendingPathComponent("disk.img").path)
            && fm.fileExists(atPath: dir.appendingPathComponent("base.json").path) ? dir : nil
    }

    static func added(_ store: Store) -> AddedRecoveries {
        AddedRecoveries(folder: store.paths.cache.appendingPathComponent("recovery/apple", isDirectory: true))
    }

    static func sha256(of url: URL) throws -> String {
        try Digest.sha256(file: url)
    }

    #if os(macOS)
    /// BaseSystem.dmg from UVM_RECOVERY_DMG, uvm's cache, this Mac's Recovery volume if it has the macOS that is asked for,
    /// or Apple: the whole update of that version (RecoveryCatalog), and for an image on another file Apple's recovery service.
    private static func fetch(root: URL, want: BaseImage?, version: String?, log: (String) -> Void) async throws -> URL {
        let fm = FileManager.default
        if let env = ProcessInfo.processInfo.environment["UVM_RECOVERY_DMG"], !env.isEmpty {
            return URL(fileURLWithPath: env)
        }
        let downloads = root.appendingPathComponent("apple", isDirectory: true)
        try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
        func kept(_ sha: String) -> URL? {
            let file = downloads.appendingPathComponent("\(sha).dmg")
            return fm.fileExists(atPath: file.path) ? file : nil
        }
        func keep(_ file: URL, _ sha: String) throws -> URL {
            let to = downloads.appendingPathComponent("\(sha).dmg")
            try? fm.removeItem(at: to)
            try fm.moveItem(at: file, to: to)
            return to
        }
        if let want, let file = kept(want.sha256) { return file }

        let host = hostVersion()
        let hostMajor = RecoveryCatalog.Request.newest(String(ProcessInfo.processInfo.operatingSystemVersion.majorVersion))
        // An image's own version only says where to look; its file is told by its hash.
        let asked = want == nil ? try version.map(RecoveryCatalog.Request.init)
            : version.flatMap { try? RecoveryCatalog.Request($0) }.map { RecoveryCatalog.Request.newest($0.major) }
        let request = asked ?? hostMajor
        let known = RecoveryCatalog.entries(with: AddedRecoveries(folder: downloads))
        let entry = want.map { RecoveryCatalog.entry(sha256: $0.sha256) } ?? (try? RecoveryCatalog.find(request, in: known))
        if case .newest = request {} else if let entry, let file = kept(entry.sha256) { return file }

        var tried: [String] = []
        if request.fits(version: host.version, build: host.build) {
            do {
                if let sha = try? knownLocalRecovery(index: downloads.appendingPathComponent("local.json")), let file = kept(sha),
                   want == nil || want?.sha256 == sha, fits(file, request) { return file }
                let local = try localRecoveryDMG(into: downloads)
                let sha = hex(try sha256(of: local))
                if let id = try? localRecoveryIdentity() {
                    try? JSONSerialization.data(withJSONObject: ["id": id, "sha256": sha]).write(to: downloads.appendingPathComponent("local.json"))
                }
                if want == nil || want?.sha256 == sha, fits(local, request) { return try keep(local, sha) }
                try? fm.removeItem(at: local)
                tried.append("this Mac's Recovery volume has another build")
            } catch {
                tried.append("this Mac's Recovery volume: \(error)")
            }
        }
        let dir = downloads.appendingPathComponent("download", isDirectory: true)
        if want == nil || entry != nil {
            let entry = try entry ?? RecoveryCatalog.find(request, in: known)
            if let file = kept(entry.sha256) { return file }
            guard let update = entry.update else { throw UVMError.notFound("the recovery system of macOS \(entry.name) that was added") }
            log("fetching the recovery system of macOS \(entry.name) from Apple (\(ByteSize.format(entry.size)))")
            let dmg = try await AppleUpdate.download(update, to: dir)
            let sha = hex(try sha256(of: dmg))
            guard sha == entry.sha256 else {
                try? fm.removeItem(at: dmg)
                throw UVMError("Apple now serves another file for macOS \(entry.name) than the one uvm knows (\(sha.prefix(12))… in place of \(entry.sha256.prefix(12))…); update uvm")
            }
            return try keep(dmg, sha)
        }
        guard let want else { throw UVMError("no recovery system") }
        log("asking Apple's recovery service for macOS \(request.major)")
        let image: AppleRecovery.Image
        if let board = want.boardID {
            image = try await AppleRecovery.locate(boardID: board, os: "default")
        } else {
            image = try await AppleRecovery.locate(major: request.major)
        }
        let dmg = try await AppleRecovery.download(image, to: dir)
        let sha = hex(try sha256(of: dmg))
        guard want.sha256 == sha else {
            throw UVMError("Apple's recovery service now serves another file than the image's base (\(want.reference)); " +
                           (tried.isEmpty ? "" : tried.joined(separator: "; ") + "; ") + "rebuild the image on `from: recovery`")
        }
        return try keep(dmg, sha)
    }

    /// Takes the recovery system out of a file of the user's, checks Apple's signature on it and keeps it for `from: recovery:VERSION`.
    static func add(_ file: URL, store: Store, log: (String) -> Void) async throws -> RecoveryCatalog.Entry {
        let fm = FileManager.default
        let downloads = store.paths.cache.appendingPathComponent("recovery/apple", isDirectory: true)
        let work = downloads.appendingPathComponent("add-\(getpid())", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        var mounted: [URL] = []
        defer {
            for mount in mounted.reversed() { _ = try? HostTool.run(["/usr/bin/hdiutil", "detach", "-force", mount.path], quiet: true) }
            try? fm.removeItem(at: work)
        }
        var found = try RecoveryFile.look(at: file), depth = 0
        while true {
            depth += 1
            guard depth < 6 else { throw UVMError.notFound("a recovery system in \(file.lastPathComponent)") }
            switch found {
            case let .package(package):
                log("taking SharedSupport.dmg out of \(package.lastPathComponent)")
                try HostTool.run(["/usr/bin/xar", "-x", "-f", package.path, "-C", work.path, "SharedSupport.dmg"])
                found = .image(work.appendingPathComponent("SharedSupport.dmg"))
            case let .image(image):
                let mount = work.appendingPathComponent("image-\(depth)", isDirectory: true)
                try fm.createDirectory(at: mount, withIntermediateDirectories: true)
                try HostTool.run(["/usr/bin/hdiutil", "attach", "-readonly", "-nobrowse", "-noverify", "-mountpoint", mount.path, image.path])
                mounted.append(mount)
                found = try RecoveryFile.look(at: mount)
            case let .update(zip):
                log("reading the recovery system out of \(zip.lastPathComponent)")
                let dmg = try await AppleUpdate.download(zip, to: work)
                return try keepAdded(dmg, in: downloads)
            case let .system(dmg, chunklist):
                log("checking Apple's signature on \(dmg.lastPathComponent)")
                let copy = work.appendingPathComponent("copy.dmg")
                try fm.copyItem(at: dmg, to: copy)
                try RecoveryFile.check(dmg: copy, chunklist: chunklist)
                return try keepAdded(copy, in: downloads)
            }
        }
    }

    private static func keepAdded(_ dmg: URL, in downloads: URL) throws -> RecoveryCatalog.Entry {
        let sha = hex(try sha256(of: dmg))
        guard case let (version?, build?) = try systemVersion(of: dmg) else { throw UVMError("the recovery system doesn't say which macOS it is") }
        let size = (try FileManager.default.attributesOfItem(atPath: dmg.path)[.size] as? NSNumber)?.uint64Value ?? 0
        let entry = RecoveryCatalog.Entry(version: version, build: build, sha256: sha, size: size, update: nil)
        let to = downloads.appendingPathComponent("\(sha).dmg")
        try? FileManager.default.removeItem(at: to)
        try FileManager.default.moveItem(at: dmg, to: to)
        try AddedRecoveries(folder: downloads).add(entry)
        return entry
    }

    /// Only a request for one version needs a look into the file.
    private static func fits(_ dmg: URL, _ request: RecoveryCatalog.Request) -> Bool {
        if case .newest = request { return true }
        guard let found = try? systemVersion(of: dmg) else { return false }
        return request.fits(version: found.0, build: found.1)
    }

    private static func hostVersion() -> (version: String?, build: String?) {
        func ask(_ option: String) -> String? {
            (try? HostTool.run(["/usr/bin/sw_vers", option]))?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return (ask("-productVersion"), ask("-buildVersion"))
    }

    /// Path, size and time of this Mac's BaseSystem.dmg, to skip copying and hashing it again.
    private static func localRecoveryIdentity() throws -> String {
        let src = try localRecoverySource()
        return src + " " + (try HostTool.run(["/usr/bin/stat", "-f", "%z %m", src], sudo: true)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func knownLocalRecovery(index: URL) throws -> String? {
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: index)) as? [String: String]
        guard let id = object?["id"], let sha = object?["sha256"], try localRecoveryIdentity() == id else { return nil }
        return sha
    }

    private static func localRecoverySource() throws -> String {
        let list = try HostTool.run(["/usr/sbin/diskutil", "list"])
        guard let line = list.split(separator: "\n").first(where: { $0.contains("Recovery") }),
              let dev = line.split(separator: " ").last.map(String.init) else {
            throw UVMError.notFound("a Recovery volume")
        }
        _ = try? HostTool.run(["/usr/sbin/diskutil", "mount", dev], sudo: true, quiet: true)
        let info = try HostTool.run(["/usr/sbin/diskutil", "info", dev])
        guard let mp = info.split(separator: "\n").first(where: { $0.contains("Mount Point") })?
            .split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces), !mp.isEmpty else {
            throw UVMError("could not mount the Recovery volume \(dev)")
        }
        let found = try HostTool.run(["/usr/bin/find", mp, "-maxdepth", "3", "-name", "BaseSystem.dmg"], sudo: true)
        guard let src = found.split(separator: "\n").first.map(String.init) else {
            throw UVMError.notFound("BaseSystem.dmg on the Recovery volume")
        }
        return src
    }

    private static func localRecoveryDMG(into dir: URL) throws -> URL {
        let src = try localRecoverySource()
        let dest = dir.appendingPathComponent("local-\(getpid()).dmg")
        try HostTool.run(["/bin/cp", src, dest.path], sudo: true)
        try HostTool.run(["/usr/sbin/chown", "\(getuid())", dest.path], sudo: true)
        return dest
    }

    private static func systemVersion(of dmg: URL) throws -> (String?, String?) {
        let mount = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-bs-\(getpid())")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: mount) }
        try HostTool.run(["/usr/bin/hdiutil", "attach", "-readonly", "-nobrowse", "-noverify",
                          "-mountpoint", mount.path, dmg.path])
        defer { _ = try? HostTool.run(["/usr/bin/hdiutil", "detach", "-force", mount.path], quiet: true) }
        let plist = mount.appendingPathComponent("System/Library/CoreServices/SystemVersion.plist")
        let data = try Data(contentsOf: plist)
        let dict = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        return (dict?["ProductVersion"] as? String, dict?["ProductBuildVersion"] as? String)
    }
    #endif
}
