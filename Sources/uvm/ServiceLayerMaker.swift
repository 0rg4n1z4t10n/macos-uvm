import Foundation
import UVMCore
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// The layer of Apple's services an image names, made on this Mac from the base it made and kept in uvm's cache,
/// keyed by the base and the recipes. It never goes into an image bundle, so nothing can push it.
enum ServiceLayerMaker {
    /// vmm/recovery/services in the repo, libexec/macos-uvm/vmm/recovery/services installed, or UVM_SERVICE_RECIPES.
    static func recipesDirectory() throws -> URL {
        var candidates: [URL] = []
        if let env = ProcessInfo.processInfo.environment["UVM_SERVICE_RECIPES"] { candidates.append(URL(fileURLWithPath: env)) }
        if let tree = RecoveryBase.vmmTree() { candidates.append(tree.appendingPathComponent("recovery/services")) }
        if let scripts = try? RecoveryBase.scriptsDirectory() { candidates.append(scripts.appendingPathComponent("services")) }
        guard let found = candidates.first(where: { !ServiceLayers.available(in: $0).isEmpty }) else {
            throw UVMError.notFound("uvm's service recipes (vmm/recovery/services); reinstall macos-uvm or set UVM_SERVICE_RECIPES")
        }
        return found
    }

    static func cached(key: String) -> URL {
        UVMPaths().cache.appendingPathComponent("service-layers/\(key)/\(ServiceLayers.volumeName).img")
    }

    /// The cached layer for `names` on `base`, made first if it isn't there. `baseDisk` is a disk of that base.
    @discardableResult
    static func ensure(base: BaseImage, baseDisk: URL, names: [String], log: (String) -> Void) throws -> URL {
        let recipes = try recipesDirectory()
        let key = try ServiceLayers.cacheKey(base: base, names: names, recipes: recipes)
        let disk = cached(key: key)
        let fm = FileManager.default
        if fm.fileExists(atPath: disk.path) { return disk }
        #if os(macOS)
        guard (base.layout ?? BaseImage.apfsOpenCore) == BaseImage.hfsKCBoot else {
            throw UVMError.usage("services: needs a base that starts directly (\(BaseImage.hfsKCBoot)); this one is \(base.layout ?? BaseImage.apfsOpenCore)")
        }
        let all = try ServiceLayers.resolve(names, in: recipes)
        log("making the layer of Apple's services (\(all.joined(separator: ", "))) from this Mac's base")
        let dir = disk.deletingLastPathComponent()
        try fm.createDirectory(at: dir.deletingLastPathComponent(), withIntermediateDirectories: true)
        let work = dir.deletingLastPathComponent().appendingPathComponent("making-\(getpid())-\(key.prefix(12))", isDirectory: true)
        try? fm.removeItem(at: work)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let mount = fm.temporaryDirectory.appendingPathComponent("uvm-base-\(getpid())-\(UUID().uuidString.prefix(6))")
        try fm.createDirectory(at: mount, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: mount) }
        let files = work.appendingPathComponent("files", isDirectory: true)
        do {
            let clone = try LayerMount.attachReplayed(baseDisk, at: mount, owners: false)
            defer { try? fm.removeItem(at: clone) }
            defer { _ = try? HostTool.run(["/usr/bin/hdiutil", "detach", "-force", mount.path], quiet: true) }
            try ServiceLayers.make(root: mount, out: files, names: names, recipes: recipes)
        }
        let out = work.appendingPathComponent("layer")
        try HostTool.run(["/usr/bin/hdiutil", "create", "-fs", "JHFS+", "-volname", ServiceLayers.volumeName, "-layout", "GPTSPUD",
                          "-format", "UDTO", "-srcfolder", files.path, out.path])
        let made = work.appendingPathComponent("made", isDirectory: true)
        try fm.createDirectory(at: made, withIntermediateDirectories: true)
        try fm.moveItem(at: out.appendingPathExtension("cdr"), to: made.appendingPathComponent(disk.lastPathComponent))
        if rename(made.path, dir.path) != 0, !fm.fileExists(atPath: disk.path) {
            throw UVMError("cannot keep the layer of Apple's services in \(dir.path): \(String(cString: strerror(errno)))")
        }
        return disk
        #else
        _ = baseDisk
        throw UVMError.usage("layers of Apple's services are made on Intel Macs")
        #endif
    }

    /// A disk of `base` on this Mac: the one in uvm's cache when it is there, else `fallback`.
    static func baseDisk(for base: BaseImage, fallback: URL) -> URL {
        let cached = UVMPaths().cache.appendingPathComponent("bases/\(base.sha256)-\(base.recipe.prefix(16))/disk.img")
        return FileManager.default.fileExists(atPath: cached.path) ? cached : fallback
    }
}
