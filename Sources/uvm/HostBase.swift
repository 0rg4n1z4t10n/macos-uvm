import Foundation
import UVMCore

/// This Mac's own macOS as an image base (Intel): a list of its files that the VMM shows to the guest as a disk
/// (vmm/hostbase), so nothing is downloaded or copied but the kernel. An image carries only what identifies the system;
/// a Mac with the same build of macOS makes the same base from its own files, and no other Mac can.
enum HostBase {
    private static func script(store: Store) throws -> (tree: URL, recipe: String) {
        let recipe = try RecoveryBase.directRecipe()
        return (try RecoveryBase.writableTree(store: store, recipe: recipe), recipe)
    }

    static func prepare(store: Store, want: BaseImage?, selection: String, log: (String) -> Void) throws -> (BaseImage, URL) {
        #if os(macOS)
        let (tree, recipe) = try script(store: store)
        let tool = tree.appendingPathComponent("hostbase/hostbase.sh").path
        let environment = ["CACHE": store.paths.cache.appendingPathComponent("host", isDirectory: true).path]
        log("listing this Mac's macOS (\(selection)), some seconds the first time")
        let output: String
        if let want {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-recipe-\(getpid()).json")
            defer { try? FileManager.default.removeItem(at: file) }
            try JSONSerialization.data(withJSONObject: ["build": want.osBuild ?? "", "files": selection, "system": want.sha256,
                                                        "kernel": want.kernel ?? ""], options: [.sortedKeys]).write(to: file)
            do {
                output = try HostTool.run(["/bin/bash", tool, "from", file.path], environment: environment)
            } catch let error as UVMError where error.message.contains("failed (status 3)") {
                let why = error.message.components(separatedBy: "failed (status 3): ").last ?? error.message
                throw UVMError("the image's base is this Mac's own macOS, and it was made on macOS \(want.osVersion ?? "?") (build \(want.osBuild ?? "?")): it runs only on Intel Macs with that build and the same system files (\(why))",
                               code: .notFound, tag: "host-build")
            }
        } else {
            output = try HostTool.run(["/bin/bash", tool, "map", selection], environment: environment)
        }
        guard let path = output.split(separator: "\n").last else { throw UVMError("hostbase.sh named no folder") }
        let dir = URL(fileURLWithPath: String(path), isDirectory: true)
        RecoveryBase.writeAgentMarker(into: dir, onlyIfMissing: true)
        return (try base(imageJSON: Data(contentsOf: dir.appendingPathComponent("image.json")), recipe: recipe), dir)
        #else
        throw UVMError.usage("images from the host's macOS run on Intel Macs")
        #endif
    }

    static func base(imageJSON: Data, recipe: String) throws -> BaseImage {
        guard let info = try JSONSerialization.jsonObject(with: imageJSON) as? [String: Any],
              let disk = info["disk"] as? [String: Any], let system = disk["system"] as? String,
              let kernel = (info["kernel"] as? [String: Any])?["sha256"] as? String
        else { throw UVMError("the base's image.json lacks its system or kernel") }
        return BaseImage(kind: BaseImage.hostFiles, sha256: system, size: (disk["disk"] as? NSNumber)?.uint64Value ?? 0,
                         osVersion: info["macOS"] as? String, osBuild: info["build"] as? String, recipe: recipe,
                         layout: BaseImage.hfsKCBoot, changed: disk["changed"] as? [String],
                         cacheHashes: info["cache_hashes"] as? String ?? "later", selection: info["files"] as? String, kernel: kernel)
    }

    /// The files the map refers to belong to the macOS it was made on; after an update they are others.
    static func checkUnchanged(_ base: BaseImage) throws {
        guard base.kind == BaseImage.hostFiles, let build = base.osBuild else { return }
        #if os(macOS)
        let now = try HostTool.run(["/usr/bin/sw_vers", "-buildVersion"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard now == build else {
            throw UVMError("this image reads the files of macOS build \(build), and this Mac now has \(now): build it again", code: .notFound, tag: "host-build")
        }
        #endif
    }

    /// Which of the host's files the base shows, with hashes of those that could be in a layer.
    static func files(of disk: URL, layerSizes: Set<UInt64>) throws -> (files: [String: String], paths: Set<String>) {
        guard let tree = RecoveryBase.vmmTree() else { throw UVMError.notFound("uvm's base tools (vmm/hostbase)") }
        let listing = try HostTool.run([tree.appendingPathComponent("hostbase/build/hostfs").path, "list", disk.path])
        return try PushPolicy.hostFiles(listing: listing, layerSizes: layerSizes) {
            RecoveryBase.hex(try Digest.sha256(file: URL(fileURLWithPath: $0)))
        }
    }
}
