import Foundation
import UVMCore
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Runs host tools for the recovery base, optionally through sudo.
enum HostTool {
    @discardableResult
    static func run(_ argv: [String], sudo: Bool = false, environment: [String: String] = [:], quiet: Bool = false) throws -> String {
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
            let detail = String(decoding: errData, as: UTF8.self).split(separator: "\n").suffix(5).joined(separator: "\n")
            let sudoHint = sudo && detail.contains("password") ? " (uvm needs sudo without a password prompt here, or run `sudo -v` first)" : ""
            throw UVMError("\(URL(fileURLWithPath: argv[0]).lastPathComponent) failed (status \(p.terminationStatus))\(sudoHint): \(detail.isEmpty ? text.suffix(400).description : detail)")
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

    /// Returns the base (with this Mac's file's hash) and a boot disk made from it.
    /// `want` pins the exact file; `version` asks for a macOS major version when nothing is pinned.
    static func prepare(store: Store, want: BaseImage?, version: String?, log: (String) -> Void) async throws -> (BaseImage, URL) {
        #if os(macOS)
        let recipe = try recipe()
        let root = store.paths.cache.appendingPathComponent("recovery", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if let want, let ready = cachedDisk(root: root, sha: want.sha256, recipe: recipe) {
            var base = want
            base.recipe = recipe
            return (base, ready)
        }
        let dmg = try await fetch(root: root, want: want, version: version ?? want?.osVersion, log: log)
        let sha = hex(try sha256(of: dmg))
        let size = (try FileManager.default.attributesOfItem(atPath: dmg.path)[.size] as? NSNumber)?.uint64Value ?? 0
        if let want, want.sha256 != sha {
            throw UVMError("this Mac's macOS recovery (sha256 \(sha.prefix(12))…) is not the one the image was built on (\(want.reference)); " +
                           "Apple no longer serves that file here: rebuild the image on `from: recovery`")
        }
        let (osVersion, osBuild) = (try? systemVersion(of: dmg)) ?? (nil, nil)
        var base = BaseImage(sha256: sha, size: size, osVersion: osVersion, osBuild: osBuild,
                             boardID: want?.boardID, recipe: recipe)
        if base.boardID == nil, let v = osVersion, let major = v.split(separator: ".").first {
            base.boardID = AppleRecovery.boardIDs(forMajor: String(major)).first
        }
        if let ready = cachedDisk(root: root, sha: sha, recipe: recipe) { return (base, ready) }
        log("making the recovery boot disk (macOS \(osVersion ?? "?") \(osBuild ?? ""), needs sudo)")
        let work = root.appendingPathComponent("work-\(getpid())", isDirectory: true)
        try? FileManager.default.removeItem(at: work)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let raw = work.appendingPathComponent("BaseSystem")
        try HostTool.run(["/usr/bin/hdiutil", "convert", "-quiet", dmg.path, "-format", "UDTO", "-o", raw.path])
        let out = work.appendingPathComponent("disk.img")
        let scripts = try scriptsDirectory()
        try HostTool.run(["/bin/bash", scripts.appendingPathComponent("mkrecovery.sh").path,
                          raw.path + ".cdr", out.path, work.appendingPathComponent("facts.txt").path],
                         environment: flags)
        let dest = root.appendingPathComponent("\(sha)-\(recipe.prefix(16))", isDirectory: true)
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: out, to: dest.appendingPathComponent("disk.img"))
        try JSON.write(base, to: dest.appendingPathComponent("base.json"))
        return (base, dest.appendingPathComponent("disk.img"))
        #else
        throw UVMError.usage("recovery-based images run on Intel Macs")
        #endif
    }

    /// Gives a pulled image whose base is Apple's recovery its disk.img, made on this Mac.
    static func materialize(store: Store, bundle: VMBundle, quiet: Bool) async throws {
        let config = try bundle.config()
        guard let want = config.base, !bundle.hasDisk else { return }
        guard want.kind == BaseImage.appleRecovery else { throw UVMError.usage("unknown image base \(want.kind)") }
        let (_, disk) = try await prepare(store: store, want: want, version: want.osVersion) { if !quiet { Console.info($0) } }
        try FileManager.default.copyItem(at: disk, to: bundle.diskURL)
    }

    private static func cachedDisk(root: URL, sha: String, recipe: String) -> URL? {
        let disk = root.appendingPathComponent("\(sha)-\(recipe.prefix(16))/disk.img")
        return FileManager.default.fileExists(atPath: disk.path) ? disk : nil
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
                let local = try localRecoveryDMG(into: downloads)
                let sha = hex(try sha256(of: local))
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

    private static func localRecoveryDMG(into dir: URL) throws -> URL {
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
        let dest = dir.appendingPathComponent("local-\(getpid()).dmg")
        try HostTool.run(["/bin/cp", src, dest.path], sudo: true)
        try HostTool.run(["/usr/sbin/chown", "\(getuid())", dest.path], sudo: true)
        return dest
    }

    private static func systemVersion(of dmg: URL) throws -> (String?, String?) {
        let mount = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-bs-\(getpid())")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: mount) }
        try HostTool.run(["/usr/bin/hdiutil", "attach", "-quiet", "-readonly", "-nobrowse", "-noverify",
                          "-mountpoint", mount.path, dmg.path])
        defer { _ = try? HostTool.run(["/usr/bin/hdiutil", "detach", "-force", mount.path], quiet: true) }
        let plist = mount.appendingPathComponent("System/Library/CoreServices/SystemVersion.plist")
        let data = try Data(contentsOf: plist)
        let dict = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        return (dict?["ProductVersion"] as? String, dict?["ProductBuildVersion"] as? String)
    }
    #endif
}
