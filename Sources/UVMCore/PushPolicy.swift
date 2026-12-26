import Foundation

/// What may leave this Mac in an image whose base is Apple's: only our layers, never Apple's files or a base
/// that changes them.
public enum PushPolicy {
    static let emptySHA256 = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
    public static let localOnlyKinds: Set<String> = ["host-image", "host-live"]

    /// Refuses an image whose base another Mac can't make from Apple's file. The base itself is never pushed, so a
    /// recipe that changes Apple's files on this Mac (the fast base's libnetwork) is no reason to refuse.
    public static func check(base: BaseImage) throws {
        if localOnlyKinds.contains(base.kind) {
            throw UVMError("this image's base is made of this Mac's own system (\(base.kind)); it can't be pushed", tag: "local-base")
        }
    }

    /// Refuses an image that carries a layer of Apple's services: each Mac makes its own from the names in `services`.
    public static func check(config: VMConfig) throws {
        if let disk = config.disks.first(where: { $0.name == ServiceLayers.volumeName }) {
            throw UVMError("this image carries \(disk.name), a layer of copies of Apple's job files; only the names of its services can be pushed",
                           tag: "service-layer")
        }
        if let base = config.base { try check(base: base) }
    }

    /// Paths no layer may hold, whatever their contents: they are where macOS keeps Apple's own files.
    public static func forbiddenPath(_ path: String) -> Bool {
        let parts = path.split(separator: "/").map(String.init)
        for i in parts.indices where parts[i] == "System" && i + 1 < parts.count && parts[i + 1] == "Library" { return true }
        return parts.contains { $0.lowercased().contains("dyld") }
    }

    /// The SHA-256 of every file the base took (sources.sha256: "HEX  PATH" lines), by hash.
    public static func baseFiles(_ list: URL) throws -> [String: String] {
        var files: [String: String] = [:]
        for line in try String(contentsOf: list, encoding: .utf8).split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard parts.count == 2, parts[0].count == 64 else { continue }
            files[String(parts[0]).lowercased()] = parts[1].trimmingCharacters(in: .whitespaces)
        }
        return files
    }

    /// A host-files base has no list of hashes, since hashing a whole macOS takes minutes. LISTING is what `hostfs list` says of
    /// it, "SIZE<tab>PATH" lines; only files as large as one of the layers' are hashed, as no other can be a copy.
    public static func hostFiles(listing: String, layerSizes: Set<UInt64>, hash: (String) throws -> String) rethrows
        -> (files: [String: String], paths: Set<String>) {
        var files: [String: String] = [:], paths: Set<String> = []
        for line in listing.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2, let size = UInt64(parts[0]) else { continue }
            let path = String(parts[1])
            paths.insert(path)
            if size > 0, layerSizes.contains(size) { files[try hash(path).lowercased()] = path }
        }
        return (files, paths)
    }

    /// What identifies a base's files: the SHA-256 of their sorted hashes. The list's paths name the temporary
    /// mount the files were read from, so they differ from one build to the next.
    public static func contentHash(sourcesList: URL) throws -> String {
        let all = try String(contentsOf: sourcesList, encoding: .utf8).split(separator: "\n").compactMap { line -> String? in
            let h = line.split(separator: " ", maxSplits: 1).first.map { String($0).lowercased() }
            return h?.count == 64 ? h : nil
        }.sorted()
        return String(Digest.sha256(Data(all.joined(separator: "\n").utf8)).dropFirst("sha256:".count))
    }

    /// Throws if a layer file is one of the base's (Apple's) files, by contents or by path, or lies where Apple's
    /// files live (System/Library, dyld).
    public static func checkLayer(name: String, files: [(path: String, sha256: String)], baseFiles: [String: String],
                                  basePaths: Set<String> = []) throws {
        let basePaths = basePaths.union(baseFiles.values.map(relativeBasePath))
        for f in files {
            if f.sha256.lowercased() != emptySHA256, let apple = baseFiles[f.sha256.lowercased()] {
                throw UVMError("layer \(name) holds a copy of the base's \(apple) (\(f.path)); Apple's files can't be pushed",
                               tag: "apple-file")
            }
            if forbiddenPath(f.path) || basePaths.contains(relativeBasePath(f.path)) {
                throw UVMError("layer \(name) holds \(f.path), a place for Apple's files; such a layer can't be pushed", tag: "apple-file")
            }
        }
    }

    /// A base list path from its volume root: sources.sha256 names files under a temporary mount (/tmp/tmp.X/usr/bin/true).
    static func relativeBasePath(_ path: String) -> String {
        var p = path
        if let r = p.range(of: #"^/(private/)?(var/folders/[^/]+/[^/]+/T|tmp)/tmp\.[^/]+"#, options: .regularExpression) { p.removeSubrange(r) }
        while p.hasPrefix("./") { p.removeFirst(2) }
        return p.hasPrefix("/") ? p : "/" + p
    }
}
