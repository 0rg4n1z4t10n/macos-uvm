import Foundation

/// What the builders of images do alike: the Virtualization.framework backend's and the recovery-based one of `uvm`.
public enum BuildSteps {
    /// The guest's command and its standard input that put `url`, a file or a folder, at `dst`.
    public static func copy(from url: URL, to dst: String, owner: String? = nil) throws -> (argv: [String], stdin: Data) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { throw UVMError.notFound(url.path) }
        let q = dst.replacingOccurrences(of: "'", with: "'\\''")
        let chown = owner.map { " && chown -R '\($0)' '\(q)'" } ?? ""
        guard isDir.boolValue else {
            return (["/bin/sh", "-c", "mkdir -p \"$(dirname '\(q)')\" && cat > '\(q)'\(chown)"], try Data(contentsOf: url))
        }
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-C", url.path, "-cf", "-", "."]
        let pipe = Pipe()
        tar.standardOutput = pipe
        try tar.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        tar.waitUntilExit()
        guard tar.terminationStatus == 0 else { throw UVMError("tar failed for \(url.path)") }
        return (["/bin/sh", "-c", "mkdir -p '\(q)' && tar -C '\(q)' -xf -\(chown)"], data)
    }

    /// A digest of a file, or of a folder's names and files.
    public static func contentHash(_ url: URL) throws -> String {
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

    public static func seconds(since date: Date) -> String {
        String(format: "%.1f s", Date().timeIntervalSince(date))
    }
}
