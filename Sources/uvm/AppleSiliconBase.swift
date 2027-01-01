import Foundation
import UVMCore

/// Apple silicon: the arm64 uvm-start makes the base itself from Apple's restore image (`--make-base`), and uvm keeps it as an
/// image whose disk.img is base.img and whose boot/ folder holds the files that belong beside it. Nothing of it is pushed.
extension RecoveryBase {
    static let arm64Image = "base.img"
    static let arm64Files = ["kernel.raw", "kernel-placed.raw", "kernel-places.raw", "devicetree.raw", "base-trust.raw", "base-volume.txt"]
    static let arm64Optional: Set<String> = ["kernel-placed.raw", "kernel-places.raw"]
    static let arm64Reference = "recovery:arm64"
    /// Free space on the base's system disk, in MB, for what a VM writes (WRITES); base.img only looks larger, it takes no more room.
    static let arm64Room = 51200
    static let arm64Recipe = "uvm-start --make-base room \(arm64Room)"
    /// What `uvm-start --make-base` downloads from Apple and keeps: with these in its folder it downloads nothing.
    static let arm64Downloads = ["kernel.raw", "devicetree.raw", "trustcache.raw", "ramdisk.raw", "base.dmg"]

    /// The boot test app's folder, whose downloads uvm takes instead of fetching them again.
    static var bootTestFolder: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()).appendingPathComponent("Library/Caches/macos-uvm-boot-test", isDirectory: true)
    }

    /// The base's folder (base.img and its files) and what an image says about it.
    /// `made`: a folder where `uvm-start --make-base` already ran; it is taken as it is. Otherwise uvm's own folder in its cache, where
    /// uvm-start makes the base once (it does nothing when it was made from the same parts), after taking what the boot test app
    /// already downloaded, so that nothing is downloaded twice.
    static func prepareArm64(store: Store, made: URL? = nil, log: (String) -> Void) throws -> (BaseImage, URL) {
        guard VMM.guestArch == Arch.arm64 else { throw UVMError.usage("this base is for Apple silicon Macs") }
        let fm = FileManager.default
        let folder: URL
        if let made {
            folder = made
            log("taking the base that is in \(folder.path)")
        } else {
            guard let start = DirectBootSession.locateStart() else { throw UVMError("uvm-start for Apple silicon is not installed (set UVM_START)") }
            folder = store.paths.cache.appendingPathComponent("bases/arm64-direct", isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            seedArm64(folder, from: bootTestFolder, log: log)
            let missing = arm64Downloads.filter { !fm.fileExists(atPath: folder.appendingPathComponent($0).path) }
            if !missing.isEmpty { log("downloading Apple's kernel and recovery system: about 1.7 GB, kept in \(folder.path)") }
            let logFile = folder.appendingPathComponent("make-base.log")
            fm.createFile(atPath: logFile.path, contents: nil)
            let process = Process(), out = try FileHandle(forWritingTo: logFile)
            process.executableURL = start
            process.arguments = ["--make-base", folder.path]
            var environment = ProcessInfo.processInfo.environment
            environment["ROOM"] = String(arm64Room)
            process.environment = environment
            process.standardOutput = out
            process.standardError = out
            try process.run()
            process.waitUntilExit()
            try? out.close()
            guard process.terminationStatus == 0 else {
                let tail = ((try? String(contentsOf: logFile, encoding: .utf8)) ?? "").split(separator: "\n").suffix(5).joined(separator: "\n")
                throw UVMError("making the base failed (uvm-start --make-base, status \(process.terminationStatus)); its log is \(logFile.path):\n\(tail)")
            }
        }
        let image = folder.appendingPathComponent(arm64Image)
        guard fm.fileExists(atPath: image.path) else { throw UVMError("no \(arm64Image) in \(folder.path): it isn't a folder where uvm-start --make-base ran") }
        for name in arm64Files where !fm.fileExists(atPath: folder.appendingPathComponent(name).path) && !arm64Optional.contains(name) {
            throw UVMError("no \(name) in \(folder.path): the base there is incomplete")
        }
        var identity = Data()
        for name in ["base-trust.raw", "base-volume.txt"] { identity.append(try Data(contentsOf: folder.appendingPathComponent(name))) }
        let size = (try fm.attributesOfItem(atPath: image.path)[.size] as? NSNumber)?.uint64Value ?? 0
        let digest = String(Digest.sha256(identity).dropFirst("sha256:".count))
        return (BaseImage(sha256: digest, size: size, recipe: arm64Recipe, layout: BaseImage.arm64Direct), folder)
    }

    /// Clones (free on APFS) what the boot test app downloaded and made into uvm's folder, where uvm's folder lacks it. A base made
    /// there from other parts than uvm's is made again by uvm-start from these files, without a download.
    static func seedArm64(_ folder: URL, from other: URL, log: (String) -> Void) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: other.appendingPathComponent("kernel.raw").path) else { return }
        let names = arm64Downloads + ["base.dmg.aea", arm64Image, "base-recipe.txt", "base-spec.txt", "base-trustcache.raw"] + arm64Files
        var taken: [String] = []
        for name in Set(names).sorted() {
            let from = other.appendingPathComponent(name), to = folder.appendingPathComponent(name)
            guard fm.fileExists(atPath: from.path), !fm.fileExists(atPath: to.path) else { continue }
            if (try? fm.copyItem(at: from, to: to)) != nil { taken.append(name) }
        }
        guard !taken.isEmpty else { return }
        log("took \(taken.count) files that the boot test app had downloaded or made, from \(other.path)")
        let theirs = try? String(contentsOf: other.appendingPathComponent("base-recipe.txt"), encoding: .utf8)
        if theirs != nil, taken.contains("base-recipe.txt") {
            log("if its base was made from another version of the parts than uvm's, uvm makes its own from those files, without a download")
        }
    }

    /// The base alone, saved as `reference`, for `uvm run IMAGE -- COMMAND`.
    static func makeArm64(store: Store, reference: String, made: URL? = nil, log: (String) -> Void) throws -> ImageReference {
        let (base, folder) = try prepareArm64(store: store, made: made, log: log)
        let staging = try store.paths.makeTemporaryDirectory(prefix: "arm64-base")
        defer { try? FileManager.default.removeItem(at: staging) }
        let bundle = VMBundle(url: staging)
        var config = VMConfig(memorySize: 4 << 30, diskSize: base.size, defaultUser: "root", agent: true)
        config.arch = Arch.arm64
        config.base = base
        try bundle.writeConfig(config)
        try install(base: folder, into: bundle)
        let ref = try ImageReference(parsing: reference)
        _ = try store.saveImage(from: bundle, as: ref, meta: ImageMeta(reference: ref.description, source: arm64Recipe))
        return ref
    }
}
