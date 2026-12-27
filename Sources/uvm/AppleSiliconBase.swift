import Foundation
import UVMCore

/// Apple silicon: the arm64 uvm-start makes the base itself from Apple's restore image (`--make-base`), and uvm keeps it as an
/// image whose disk.img is base.img and whose boot/ folder holds the files that belong beside it. Nothing of it is pushed.
extension RecoveryBase {
    static let arm64Image = "base.img"
    static let arm64Files = ["kernel.raw", "kernel-placed.raw", "kernel-places.raw", "devicetree.raw", "base-trust.raw", "base-volume.txt"]
    static let arm64Optional: Set<String> = ["kernel-placed.raw", "kernel-places.raw"]
    static let arm64Reference = "recovery:arm64"

    /// Makes the base with `uvm-start --make-base` in uvm's cache (once; uvm-start does nothing when it is there) and saves it as `reference`.
    /// `made`: a folder where `uvm-start --make-base` already ran (the boot test's own cache, for one); nothing is downloaded then.
    static func makeArm64(store: Store, reference: String, made: URL? = nil, log: @escaping (String) -> Void) throws -> ImageReference {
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
            log("making the base in \(folder.path): the first time this downloads about 1.7 GB from Apple")
            let process = Process()
            process.executableURL = start
            process.arguments = ["--make-base", folder.path]
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw UVMError("uvm-start --make-base ended with status \(process.terminationStatus)") }
        }
        let image = folder.appendingPathComponent(arm64Image)
        guard fm.fileExists(atPath: image.path) else { throw UVMError("no \(arm64Image) in \(folder.path): it isn't a folder where uvm-start --make-base ran") }

        let staging = try store.paths.makeTemporaryDirectory(prefix: "arm64-base")
        defer { try? fm.removeItem(at: staging) }
        let boot = staging.appendingPathComponent(BundleFile.boot, isDirectory: true)
        try fm.createDirectory(at: boot, withIntermediateDirectories: true)
        var identity = Data()
        for name in arm64Files {
            let from = folder.appendingPathComponent(name)
            guard fm.fileExists(atPath: from.path) else {
                if arm64Optional.contains(name) { continue }
                throw UVMError("no \(name) in \(folder.path): the base there is incomplete")
            }
            try fm.copyItem(at: from, to: boot.appendingPathComponent(name))
            if ["base-trust.raw", "base-volume.txt"].contains(name) { identity.append(try Data(contentsOf: from)) }
        }
        try fm.copyItem(at: image, to: staging.appendingPathComponent(BundleFile.disk))
        let size = (try fm.attributesOfItem(atPath: image.path)[.size] as? NSNumber)?.uint64Value ?? 0
        let digest = Digest.sha256(identity).dropFirst("sha256:".count)
        var config = VMConfig(memorySize: 4 << 30, diskSize: size, defaultUser: "root", agent: true)
        config.arch = Arch.arm64
        config.base = BaseImage(sha256: String(digest), size: size, recipe: "uvm-start --make-base", layout: BaseImage.arm64Direct)
        try VMBundle(url: staging).writeConfig(config)
        let ref = try ImageReference(parsing: reference)
        _ = try store.saveImage(from: VMBundle(url: staging), as: ref, meta: ImageMeta(reference: ref.description, source: "uvm-start --make-base"))
        return ref
    }
}
