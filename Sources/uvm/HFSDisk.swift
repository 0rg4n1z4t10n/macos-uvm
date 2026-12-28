import Foundation
import UVMCore

/// HFS+ disks that hostfs (vmm/hostbase) writes and cleans by itself. hdiutil attaches a disk to the Mac for either, through
/// services of macOS that several of GitHub's Macs went silent in, and writes a new disk's empty space out.
/// Without the program, which a source tree may not have built, nil or false says so, and the caller takes hdiutil.
enum HFSDisk {
    /// The Intel tree's hostfs, else the one the Apple silicon VMM ships beside its uvm-start, which writes no journal.
    private static func tool() -> (path: String, journal: Bool)? {
        if let path = RecoveryBase.vmmTree()?.appendingPathComponent("hostbase/build/hostfs").path, access(path, X_OK) == 0 {
            return (path, true)
        }
        if Arch.host == Arch.arm64, let start = DirectBootSession.locateStart() {
            let path = start.deletingLastPathComponent().appendingPathComponent("hostfs").path
            if access(path, X_OK) == 0 { return (path, false) }
        }
        return nil
    }

    /// The lines hostfs reads: a volume with macOS's kind of journal where the program writes one, everything on it root's.
    static func spec(volume: String, megabytes: UInt64, folder: URL, journal: Bool = true) -> String? {
        let fields = [volume, folder.path]
        guard !fields.contains(where: { $0.contains("\t") || $0.contains("\n") }) else { return nil }
        return "volume\t\(volume)\nowner\troot\n\(journal ? "journal\n" : "")room\t\(megabytes)\ntree\t\(folder.path)\t/\tall\n"
    }

    /// A disk with the files of `folder` and `megabytes` free, which take no space on the Mac until they are used.
    static func make(volume: String, megabytes: UInt64, from folder: URL, at disk: URL) throws -> Bool {
        guard let (tool, journal) = tool(), let text = spec(volume: volume, megabytes: megabytes, folder: folder, journal: journal) else { return false }
        let file = disk.deletingLastPathComponent().appendingPathComponent(".spec-\(getpid())-\(disk.lastPathComponent)")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(text.utf8).write(to: file)
        try HostTool.run([tool, "image", file.path, disk.path])
        return true
    }

    /// Writes zeros over what was deleted from the disk. False if its volume wasn't unmounted cleanly; the disk is then unchanged.
    static func clean(_ disk: URL) throws -> Bool {
        guard let (tool, full) = tool(), full else { return false }
        do {
            try HostTool.run([tool, "clean", disk.path])
            return true
        } catch let error as UVMError where error.message.contains("failed (status 3)") {
            return false
        }
    }
}
