import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// The guest's changes to its read-only system disk: the VMM's `writes=` file (vmm/hv/src/lib/block_cow.c), kept in the
/// instance's folder from one start to the next and deleted with it. The file holds the written pages at their place, a bit
/// for each page, then which disk it belongs to (the disk's size and modification time). The VMM empties a file that belongs
/// to another disk; uvm refuses to start instead, so that nothing is lost without a word.
public enum DiskWrites {
    public static let fileName = "disk.writes"
    /// Which base disk the file was made for, written by uvm beside it.
    public static let recordName = "disk.writes.json"
    /// There while a VM runs, removed after a stop that synced the guest's disks first.
    public static let runningName = "running"
    static let page: UInt64 = 4096
    static let magic = Array("UVMCOW1".utf8) + [0]
    static let trailerSize: UInt64 = 32

    public struct Trailer: Equatable, Sendable {
        public var size: UInt64
        public var baseSize: UInt64
        public var baseModified: UInt64
    }

    /// What identifies the base disk: its size and modification time in nanoseconds, as the VMM compares them, and the
    /// image's base (its file's hash and recipe) when there is one.
    public struct Stamp: Codable, Equatable, Sendable {
        public var size: UInt64
        public var modified: UInt64
        public var base: String?
        public var recipe: String?

        public init(size: UInt64, modified: UInt64, base: String? = nil, recipe: String? = nil) {
            self.size = size
            self.modified = modified
            self.base = base
            self.recipe = recipe
        }
    }

    public enum Decision: Equatable, Sendable {
        /// Nothing written yet, or no file: start with an empty one.
        case fresh
        case keep
        case refuse(String)
        /// Written to, and the VM was turned off without a sync: the volume may be damaged.
        case unclean(String)
    }

    public static func stamp(of disk: URL, base: BaseImage?) throws -> Stamp {
        var st = stat()
        guard stat(disk.path, &st) == 0 else { throw UVMError("can't read \(disk.path): \(String(cString: strerror(errno)))") }
        #if canImport(Darwin)
        let t = st.st_mtimespec
        #else
        let t = st.st_mtim
        #endif
        return Stamp(size: UInt64(st.st_size), modified: UInt64(t.tv_sec) * 1_000_000_000 + UInt64(t.tv_nsec),
                     base: base?.sha256, recipe: base?.recipe)
    }

    private static func layout(fileSize: UInt64, diskSize: UInt64) -> (pages: UInt64, bitmap: UInt64)? {
        let pages = (diskSize + page - 1) / page, bitmap = (pages + 7) / 8
        guard pages.multipliedReportingOverflow(by: page).overflow == false,
              fileSize == pages * page + bitmap + trailerSize else { return nil }
        return (pages, bitmap)
    }

    public static func trailer(of url: URL) -> Trailer? {
        guard let h = FileHandle(forReadingAtPath: url.path) else { return nil }
        defer { try? h.close() }
        guard let end = try? h.seekToEnd(), end >= trailerSize else { return nil }
        try? h.seek(toOffset: end - trailerSize)
        guard let data = try? h.read(upToCount: Int(trailerSize)), data.count == Int(trailerSize),
              Array(data.prefix(8)) == magic else { return nil }
        func word(_ i: Int) -> UInt64 {
            data.subdata(in: 8 + i * 8 ..< 16 + i * 8).withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(as: UInt64.self)) }
        }
        let t = Trailer(size: word(0), baseSize: word(1), baseModified: word(2))
        return layout(fileSize: end, diskSize: t.size) == nil ? nil : t
    }

    /// How many pages of the disk the guest has written; 0 when there is no such file.
    public static func writtenPages(of url: URL) -> UInt64 {
        guard let t = trailer(of: url), let h = FileHandle(forReadingAtPath: url.path) else { return 0 }
        defer { try? h.close() }
        guard let end = try? h.seekToEnd(), let (pages, bitmap) = layout(fileSize: end, diskSize: t.size) else { return 0 }
        try? h.seek(toOffset: pages * page)
        var count: UInt64 = 0, left = bitmap
        while left > 0, let chunk = try? h.read(upToCount: Int(min(left, 1 << 20))), !chunk.isEmpty {
            for byte in chunk { count += UInt64(byte.nonzeroBitCount) }
            left -= UInt64(chunk.count)
        }
        return count
    }

    public static func decide(writes: URL, record: URL, current: Stamp, wasRunning: Bool = false) -> Decision {
        let pages = writtenPages(of: writes)
        guard pages > 0 else { return .fresh }
        let written = ByteSize.format(pages * page)
        if wasRunning { return .unclean(written) }
        guard let data = try? Data(contentsOf: record), let was = try? JSON.decoder().decode(Stamp.self, from: data) else {
            return .refuse("\(written) of changes to the system disk, with no record of which base disk they belong to")
        }
        if let a = was.base, let b = current.base, a != b {
            return .refuse("\(written) of changes to the system disk, made on another base (\(a.prefix(12)), now \(b.prefix(12)))")
        }
        if let a = was.recipe, let b = current.recipe, a != b {
            return .refuse("\(written) of changes to the system disk, made on a base that has been made again since (recipe \(a.prefix(12)), now \(b.prefix(12)))")
        }
        let trailer = trailer(of: writes)
        if was.size != current.size || was.modified != current.modified
            || trailer?.baseSize != current.size || trailer?.baseModified != current.modified {
            return .refuse("\(written) of changes to the system disk, made on a base disk that has changed since (disk.img was replaced or written to)")
        }
        return .keep
    }

    /// The writes file for a start on `disk`: kept when it belongs to it, made anew when nothing was written, refused otherwise.
    public static func prepare(directory: URL, disk: URL, base: BaseImage?, instance: String) throws -> URL {
        let fm = FileManager.default
        let writes = directory.appendingPathComponent(fileName), record = directory.appendingPathComponent(recordName)
        guard !writes.path.contains(",") else {
            throw UVMError("the VM's folder \(directory.path) has a comma in its path, which the VMM's disk options can't take; set UVM_HOME to another folder")
        }
        let current = try stamp(of: disk, base: base)
        switch decide(writes: writes, record: record, current: current, wasRunning: wasRunning(in: directory)) {
        case .keep:
            return writes
        case .fresh:
            try? fm.removeItem(at: writes)
            try JSON.write(current, to: record)
            return writes
        case let .refuse(why):
            throw UVMError("instance \(instance) has \(why); the VMM would empty \(writes.path), so the VM isn't started. "
                           + "`uvm rm \(instance)` and `uvm run` again start fresh; to keep the instance and lose only these changes, delete \(writes.path)",
                           tag: "writes-mismatch")
        case let .unclean(written):
            throw UVMError(uncleanRefusal(instance: instance, written: written, writes: writes), tag: "writes-unclean")
        }
    }

    public static func uncleanRefusal(instance: String, written: String, writes: URL) -> String {
        "instance \(instance) was turned off without syncing its disks (uvm kill, uvm stop -f, or uvm or this Mac ended while it ran) "
            + "after it had written \(written) to its system disk, so macOS may find that volume damaged and the VM isn't started with those changes. "
            + "`uvm rm \(instance)` and `uvm run` again start fresh; to keep the instance, its /Volumes/uvmwork included, and lose only "
            + "the changes to the system disk, delete \(writes.path)"
    }

    /// A copy of the base disk keeps its modification time, which the writes file names it by.
    public static func keepTimes(of source: URL, on copy: URL) throws {
        var st = stat()
        guard stat(source.path, &st) == 0 else { throw UVMError("can't read \(source.path): \(String(cString: strerror(errno)))") }
        #if canImport(Darwin)
        var times = [st.st_atimespec, st.st_mtimespec]
        #else
        var times = [st.st_atim, st.st_mtim]
        #endif
        guard utimensat(AT_FDCWD, copy.path, &times, 0) == 0 else {
            throw UVMError("can't set the times of \(copy.path): \(String(cString: strerror(errno)))")
        }
    }

    public static func wasRunning(in directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent(runningName).path)
    }

    public static func markRunning(in directory: URL) throws {
        try Data("\(getpid())\n".utf8).write(to: directory.appendingPathComponent(runningName))
    }

    public static func markStopped(in directory: URL) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(runningName))
    }

    /// Whether the guest has changed the system disk of the VM whose folder this is.
    public static func hasChanges(in directory: URL) -> Bool {
        writtenPages(of: directory.appendingPathComponent(fileName)) > 0
    }

    /// A build step that wrote to the system disk: an image keeps only its layer, so those files would be gone.
    public static func lostInBuild(step: Int, layer: String) -> String {
        "build step \(step) wrote to the system disk, outside \(layer) (after `uvm-init writable` on a folder such as /opt, or a remount of /); "
            + "an image keeps only its layer, so those files would be lost. Put them under \(layer) ($UVM_DATA) instead, "
            + "for example with an install prefix there, and use folders elsewhere only at run time"
    }
}
