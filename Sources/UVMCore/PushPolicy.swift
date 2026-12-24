import Foundation

/// What may leave this Mac in an image whose base is Apple's: only our layers, never Apple's files or a base
/// that changes them.
public enum PushPolicy {
    public static let localOnlyKinds: Set<String> = ["host-image", "host-live"]

    /// Refuses an image whose base can't be remade on another Mac as it is, or whose recipe changes Apple's files.
    public static func check(base: BaseImage) throws {
        if localOnlyKinds.contains(base.kind) {
            throw UVMError("this image's base is made of this Mac's own system (\(base.kind)); it can't be pushed", tag: "local-base")
        }
        if let changed = base.changed, !changed.isEmpty {
            throw UVMError("this image's base changes Apple's files (\(changed.joined(separator: ", "))); such an image can't be pushed",
                           tag: "changed-base")
        }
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

    /// What identifies a base's files: the SHA-256 of their sorted hashes. The list's paths name the temporary
    /// mount the files were read from, so they differ from one build to the next.
    public static func contentHash(sourcesList: URL) throws -> String {
        let all = try String(contentsOf: sourcesList, encoding: .utf8).split(separator: "\n").compactMap { line -> String? in
            let h = line.split(separator: " ", maxSplits: 1).first.map { String($0).lowercased() }
            return h?.count == 64 ? h : nil
        }.sorted()
        return String(Digest.sha256(Data(all.joined(separator: "\n").utf8)).dropFirst("sha256:".count))
    }

    /// Throws if a layer file is a copy of one of the base's (Apple's) files.
    public static func checkLayer(name: String, files: [(path: String, sha256: String)], baseFiles: [String: String]) throws {
        for f in files {
            if let apple = baseFiles[f.sha256.lowercased()] {
                throw UVMError("layer \(name) holds a copy of the base's \(apple) (\(f.path)); Apple's files can't be pushed",
                               tag: "apple-file")
            }
        }
    }
}
