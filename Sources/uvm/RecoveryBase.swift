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

    /// Runs a long tool with its output on stderr, where the user sees its progress.
    static func runShowingOutput(_ argv: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: argv[0])
        p.arguments = Array(argv.dropFirst())
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.standardError
        p.standardError = FileHandle.standardError
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw UVMError("\(URL(fileURLWithPath: argv[0]).lastPathComponent) \(argv.dropFirst().joined(separator: " ")) failed (status \(p.terminationStatus))")
        }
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
/// gets the file from Apple itself (its own Recovery volume or Apple's recovery
/// service) and turns it into a boot disk with uvm's recovery scripts; images only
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
    /// Apple silicon has only its own.
    static func defaultLayout() -> String {
        if Arch.host == Arch.arm64 { return BaseImage.arm64Direct }
        if ProcessInfo.processInfo.environment["UVM_BASE_LAYOUT"] == BaseImage.apfsOpenCore { return BaseImage.apfsOpenCore }
        return vmmTree() == nil ? BaseImage.apfsOpenCore : BaseImage.hfsKCBoot
    }

    static let directFlags = ["WARMLIST": "0"]

    /// SHA-256 of what turns Apple's file into a direct-boot base: mkbase.sh and what it runs.
    static func directFlags(secure: Bool) -> [String: String] {
        secure ? directFlags.merging(["SECURE": "1"], uniquingKeysWith: { a, _ in a }) : directFlags
    }

    static func directRecipe(secure: Bool = false) throws -> String {
        guard let tree = vmmTree() else { throw UVMError.notFound("uvm's base tools (vmm/ci/mkbase.sh); reinstall macos-uvm or set UVM_VMM_TREE") }
        var parts = ["layout=\(BaseImage.hfsKCBoot)"] + directFlags(secure: secure).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        let fm = FileManager.default
        for top in ["ci/mkbase.sh", "ci/get-basesystem.sh", "recovery/volumes.py", "hostbase", "guest"] {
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
    /// `want` pins the exact file; `version` asks for a macOS major version when nothing is pinned.
    /// `secure` (or want.secure) makes the direct-boot base for the stock kernel's security checks.
    static func prepare(store: Store, want: BaseImage?, version: String?, secure: Bool = false,
                        log: (String) -> Void) async throws -> (BaseImage, URL) {
        #if os(macOS)
        let layout = try DirectBootHost.baseLayout(want: want, host: Arch.host, intelDefault: defaultLayout)
        if layout == BaseImage.arm64Direct { return try prepareArm64(store: store, want: want, log: log) }
        let direct = layout == BaseImage.hfsKCBoot
        let secure = direct && (want?.secure ?? secure)
        let recipeHash = try (direct ? directRecipe(secure: secure) : recipe())
        let root = store.paths.cache.appendingPathComponent(direct ? "bases" : "recovery", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if let want, let ready = cached(root: root, sha: want.sha256, recipe: recipeHash) {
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
            outputs += ["boot.kc", "boot-uuid", "image.json", "sources.sha256"] + (secure ? ["secure-base"] : [])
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

    /// Apple silicon: uvm-start --make-base makes the base in one folder of the cache and keeps its downloads there,
    /// so a second run does nothing while uvm-start's guest programs stay the same.
    static func prepareArm64(store: Store, want: BaseImage?, log: (String) -> Void) throws -> (BaseImage, URL) {
        guard let start = DirectBootSession.locateStart() else {
            throw UVMError.notFound("uvm-start for Apple silicon (libexec/macos-uvm/\(DirectBootHost.partsFolder)/uvm-start); reinstall macos-uvm or set UVM_START")
        }
        let dir = store.paths.cache.appendingPathComponent(DirectBootHost.arm64BaseFolder, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        log(DirectBootHost.makeBaseNotice(directory: dir, alreadyMade: DirectBootHost.isArm64Base(dir)))
        try HostTool.runShowingOutput(DirectBootHost.makeBaseArguments(uvmStart: start, directory: dir))
        let base = try DirectBootHost.arm64Base(directory: dir)
        if let want, !want.sha256.isEmpty, want.sha256 != base.sha256 {
            throw UVMError("this Mac's Apple silicon base (Apple's recovery system sha256 \(base.sha256.prefix(12))…) is not the one the image was built on (\(want.reference)); " +
                           "rebuild the image on `from: recovery`", code: .notFound)
        }
        return (base, dir)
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
        guard want.kind == BaseImage.appleRecovery else { throw UVMError.usage("unknown image base \(want.kind)") }
        let (_, dir) = try await prepare(store: store, want: want, version: want.osVersion) { if !quiet { Console.info($0) } }
        try install(base: dir, into: bundle)
    }

    /// Clones a prepared base into a bundle: disk.img, and boot/ for the direct boot.
    static func install(base dir: URL, into bundle: VMBundle) throws {
        if DirectBootHost.isArm64Base(dir) { return try DirectBootHost.installArm64(base: dir, into: bundle) }
        let fm = FileManager.default
        try fm.copyItem(at: dir.appendingPathComponent("disk.img"), to: bundle.diskURL)
        guard fm.fileExists(atPath: dir.appendingPathComponent("boot.kc").path) else { return }
        try? fm.removeItem(at: bundle.bootDirectory)
        try fm.createDirectory(at: bundle.bootDirectory, withIntermediateDirectories: true)
        for name in ["boot.kc", "boot-uuid", "image.json", "sources.sha256", "secure-base"] where fm.fileExists(atPath: dir.appendingPathComponent(name).path) {
            try fm.copyItem(at: dir.appendingPathComponent(name), to: bundle.bootDirectory.appendingPathComponent(name))
        }
    }

    private static func cached(root: URL, sha: String, recipe: String) -> URL? {
        let dir = root.appendingPathComponent("\(sha)-\(recipe.prefix(16))")
        let fm = FileManager.default
        return fm.fileExists(atPath: dir.appendingPathComponent("disk.img").path)
            && fm.fileExists(atPath: dir.appendingPathComponent("base.json").path) ? dir : nil
    }

    static func sha256(of url: URL) throws -> String {
        try Digest.sha256(file: url)
    }

    #if os(macOS)
    /// BaseSystem.dmg from UVM_RECOVERY_DMG, this Mac's Recovery volume, or Apple's recovery service.
    private static func fetch(root: URL, want: BaseImage?, version: String?, log: (String) -> Void) async throws -> URL {
        let fm = FileManager.default
        if let env = ProcessInfo.processInfo.environment["UVM_RECOVERY_DMG"], !env.isEmpty {
            return URL(fileURLWithPath: env)
        }
        let downloads = root.appendingPathComponent("apple", isDirectory: true)
        try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
        if let want {
            let kept = downloads.appendingPathComponent("\(want.sha256).dmg")
            if fm.fileExists(atPath: kept.path) { return kept }
        }
        var tried: [String] = []
        let hostMajor = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        let wantMajor = version?.split(separator: ".").first.map(String.init)
        if wantMajor == nil || wantMajor == String(hostMajor) {
            do {
                if let sha = try? knownLocalRecovery(index: downloads.appendingPathComponent("local.json")) {
                    let kept = downloads.appendingPathComponent("\(sha).dmg")
                    if fm.fileExists(atPath: kept.path), want == nil || want?.sha256 == sha { return kept }
                }
                let local = try localRecoveryDMG(into: downloads)
                let sha = hex(try sha256(of: local))
                if let id = try? localRecoveryIdentity() {
                    try? JSONSerialization.data(withJSONObject: ["id": id, "sha256": sha]).write(to: downloads.appendingPathComponent("local.json"))
                }
                if want == nil || want?.sha256 == sha {
                    let kept = downloads.appendingPathComponent("\(sha).dmg")
                    try? fm.removeItem(at: kept)
                    try fm.moveItem(at: local, to: kept)
                    return kept
                }
                try? fm.removeItem(at: local)
                tried.append("this Mac's Recovery volume has another build")
            } catch {
                tried.append("this Mac's Recovery volume: \(error)")
            }
        }
        let major = wantMajor ?? String(hostMajor)
        log("asking Apple's recovery service for macOS \(major)")
        let image: AppleRecovery.Image
        if let board = want?.boardID {
            image = try await AppleRecovery.locate(boardID: board, os: "default")
        } else {
            image = try await AppleRecovery.locate(major: major)
        }
        let dir = downloads.appendingPathComponent("download", isDirectory: true)
        let dmg = try await AppleRecovery.download(image, to: dir)
        let sha = hex(try sha256(of: dmg))
        if let want, want.sha256 != sha {
            throw UVMError("Apple's recovery service now serves another file than the image's base (\(want.reference)); " +
                           (tried.isEmpty ? "" : tried.joined(separator: "; ") + "; ") + "rebuild the image on `from: recovery`")
        }
        let kept = downloads.appendingPathComponent("\(sha).dmg")
        try? fm.removeItem(at: kept)
        try fm.moveItem(at: dmg, to: kept)
        return kept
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
