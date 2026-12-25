import Foundation

/// A recovery system in something the user has: an installer app of any macOS, a disk image or package that holds one,
/// Apple's whole update, or BaseSystem.dmg with its chunk list.
public enum RecoveryFile {
    public enum Found: Equatable, Sendable {
        case system(dmg: URL, chunklist: URL)
        /// Apple's whole update, a zip.
        case update(URL)
        /// A disk image to look into.
        case image(URL)
        /// InstallAssistant.pkg.
        case package(URL)
    }

    /// `place` is a file, an app or a folder, such as a mounted disk image.
    public static func look(at place: URL) throws -> Found {
        let fm = FileManager.default
        var isFolder: ObjCBool = false
        guard fm.fileExists(atPath: place.path, isDirectory: &isFolder) else { throw UVMError.notFound(place.path) }
        guard isFolder.boolValue else {
            switch place.pathExtension.lowercased() {
            case "zip": return .update(place)
            case "pkg": return .package(place)
            case "dmg":
                let folder = place.deletingLastPathComponent()
                let lists = [place.deletingPathExtension().appendingPathExtension("chunklist"), folder.appendingPathComponent("BaseSystem.chunklist")]
                if let list = lists.first(where: { fm.fileExists(atPath: $0.path) }), place.lastPathComponent != "InstallESD.dmg" {
                    return .system(dmg: place, chunklist: list)
                }
                return .image(place)
            default: throw nothing(in: place)
            }
        }
        let names = ((try? fm.contentsOfDirectory(atPath: place.path)) ?? []).sorted()
        // Up to 10.12 an installer's files lie one image deeper; from 11 on the recovery system is inside Apple's update.
        for folder in [place, place.appendingPathComponent("Contents/SharedSupport")] {
            let dmg = folder.appendingPathComponent("BaseSystem.dmg"), list = folder.appendingPathComponent("BaseSystem.chunklist")
            if fm.fileExists(atPath: dmg.path), fm.fileExists(atPath: list.path) { return .system(dmg: dmg, chunklist: list) }
            for name in ["InstallESD.dmg", "SharedSupport.dmg"] where fm.fileExists(atPath: folder.appendingPathComponent(name).path) {
                return .image(folder.appendingPathComponent(name))
            }
        }
        let updates = place.appendingPathComponent("com_apple_MobileAsset_MacSoftwareUpdate")
        if let zip = ((try? fm.contentsOfDirectory(atPath: updates.path)) ?? []).sorted().first(where: { $0.hasSuffix(".zip") }) {
            return .update(updates.appendingPathComponent(zip))
        }
        if let app = names.first(where: { $0.hasPrefix("Install ") && $0.hasSuffix(".app") }), place.pathExtension != "app" {
            return try look(at: place.appendingPathComponent(app))
        }
        throw nothing(in: place)
    }

    /// Checks that the recovery system is as Apple signed it.
    public static func check(dmg: URL, chunklist: URL) throws {
        let list = try AppleRecovery.Chunklist(data: Data(contentsOf: chunklist))
        try list.verifySignature()
        try list.verify(fileAt: dmg)
    }

    static func nothing(in place: URL) -> UVMError {
        UVMError("\(place.lastPathComponent) holds no recovery system that uvm knows; give it \"Install macOS ….app\" (gigabytes, not the 20 MB one), "
            + "InstallAssistant.pkg, InstallESD.dmg, or BaseSystem.dmg beside BaseSystem.chunklist", code: .notFound, tag: "no-recovery-system")
    }
}

/// The recovery systems that the user added, kept in uvm's cache as SHA256.dmg beside those that uvm downloaded.
public struct AddedRecoveries: Sendable {
    let folder: URL
    private var list: URL { folder.appendingPathComponent("added.json") }

    private struct Item: Codable {
        var version: String
        var build: String
        var sha256: String
        var size: UInt64
    }

    public init(folder: URL) { self.folder = folder }

    /// Only those whose file is still there.
    public var entries: [RecoveryCatalog.Entry] {
        guard let data = try? Data(contentsOf: list), let items = try? JSONDecoder().decode([Item].self, from: data) else { return [] }
        return items.filter { FileManager.default.fileExists(atPath: folder.appendingPathComponent("\($0.sha256).dmg").path) }
            .map { RecoveryCatalog.Entry(version: $0.version, build: $0.build, sha256: $0.sha256, size: $0.size, update: nil) }
    }

    public func add(_ entry: RecoveryCatalog.Entry) throws {
        let all = entries.filter { $0.sha256 != entry.sha256 } + [entry]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(all.map { Item(version: $0.version, build: $0.build, sha256: $0.sha256, size: $0.size) }).write(to: list, options: .atomic)
    }
}
