import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// File names inside an image or instance directory.
public enum BundleFile {
    public static let config = "config.json"
    public static let disk = "disk.img"
    public static let nvram = "nvram.bin"
    /// Backend files that override the installed ones (uvm-vmm: fw.fd, opencore.img).
    public static let firmware = "firmware"
    /// Further disks: disks/NAME.img (see VMConfig.disks).
    public static let disks = "disks"
    /// What a direct boot needs beside disk.img, made on this Mac and never pushed: boot/boot.kc, boot/boot-uuid.
    public static let boot = "boot"
    /// An instance's own writable disk (/Volumes/uvmwork) on the recovery base, made at its first start, never in an image.
    public static let workDisk = "uvmwork.img"
    public static let imageMeta = "image.json"
    public static let instanceMeta = "instance.json"
    public static let lock = "instance.lock"
    public static let control = "control.sock"
    public static let log = "vm.log"
    /// Output of the command given to `uvm run -d IMAGE -- COMMAND`, which `uvm logs` prints.
    public static let output = "output.log"
}

/// Metadata about a local image.
public struct ImageMeta: Codable, Equatable, Sendable {
    public var reference: String
    /// Digest of the registry manifest the image came from (or was last pushed as).
    public var manifestDigest: String?
    public var created: Date
    public var source: String?
    public var run: RunDefaults?

    public init(reference: String, manifestDigest: String? = nil, created: Date = Date(), source: String? = nil, run: RunDefaults? = nil) {
        self.run = run?.isEmpty == false ? run : nil
        self.reference = reference
        self.manifestDigest = manifestDigest
        self.created = created
        self.source = source
    }
}

public struct Share: Codable, Equatable, Sendable {
    public var hostPath: String
    /// The name of the virtio-fs device or shared folder the guest sees.
    public var tag: String
    public var readOnly: Bool
    /// Where uvm mounts the folder in the guest; nil leaves it where the backend puts folders named by a tag.
    public var guestPath: String?

    public init(hostPath: String, tag: String, readOnly: Bool, guestPath: String? = nil) {
        self.hostPath = hostPath
        self.tag = tag
        self.readOnly = readOnly
        self.guestPath = guestPath
    }

    /// Parses HOST_DIR:GUEST_DIR[:ro|:rw], or HOST_DIR[:TAG][:ro|:rw]. A relative HOST_DIR starts at `directory`
    /// (default: the current one).
    public static func parse(_ text: String, relativeTo directory: URL? = nil) throws -> Share {
        var parts = text.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        var readOnly = false
        if let last = parts.last, parts.count > 1, last == "ro" || last == "rw" {
            readOnly = last == "ro"
            parts.removeLast()
        }
        guard let host = parts.first, !host.isEmpty, parts.count <= 2, !text.contains("\n") else {
            throw UVMError.usage("volume must look like HOST_DIR:GUEST_DIR[:ro] or HOST_DIR[:TAG][:ro], got \(text)")
        }
        let url = URL(fileURLWithPath: (host as NSString).expandingTildeInPath, relativeTo: directory).standardizedFileURL
        guard parts.count == 2, parts[1].hasPrefix("/") else {
            let tag = parts.count == 2 && !parts[1].isEmpty ? parts[1] : url.lastPathComponent
            guard !tag.contains("/") else { throw UVMError.usage("a folder in the guest starts with /, and a tag has no / (\(tag))") }
            return Share(hostPath: url.path, tag: tag, readOnly: readOnly)
        }
        let names = parts[1].split(separator: "/")
        guard !names.isEmpty, !names.contains(".."), !names.contains(".") else {
            throw UVMError.usage("\(parts[1]) can't be a shared folder's place in the guest")
        }
        let guestPath = "/" + names.joined(separator: "/")
        let digest = Digest.sha256(Data(guestPath.utf8)).dropFirst("sha256:".count).prefix(16)
        return Share(hostPath: url.path, tag: "uvm-\(digest)", readOnly: readOnly, guestPath: guestPath)
    }

    public func requireFolder() throws {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: hostPath, isDirectory: &isDir), isDir.boolValue else {
            throw UVMError.notFound("directory \(hostPath)")
        }
    }

    /// docker's -v form, as uvm takes it back.
    public var argument: String { "\(hostPath):\(guestPath ?? tag)\(readOnly ? ":ro" : "")" }

    /// Refuses two folders for one place in the guest (or one tag).
    public static func requireDistinct(_ shares: [Share]) throws {
        var seen = Set<String>()
        for share in shares where !seen.insert(share.tag).inserted {
            throw UVMError.usage("two shared folders for \(share.guestPath ?? share.tag) in the guest")
        }
    }

    /// The commands that mount shares (with a guestPath) in the guest, outer folders first. On the macOS recovery base one
    /// `uvm-init share` makes every folder (its / is read-only until a folder needs it) and mounts them all without mount_virtiofs.
    public static func mountCommands(_ shares: [Share], recoveryBase: Bool = false) -> [(shares: [Share], argv: [String])] {
        let placed = shares.filter { $0.guestPath != nil }.sorted { $0.guestPath!.utf8.count < $1.guestPath!.utf8.count }
        guard !placed.isEmpty else { return [] }
        if recoveryBase {
            return [(placed, [BaseAgent.initCommand, "share"] + placed.flatMap { [$0.tag, $0.guestPath!] })]
        }
        return placed.map { share in
            ([share], ["/bin/sh", "-c", "/bin/mkdir -p \"$2\" && exec /sbin/mount_virtiofs \"$1\" \"$2\"", "uvm", share.tag, share.guestPath!])
        }
    }
}

public struct InstanceMeta: Codable, Equatable, Sendable {
    public var name: String
    public var image: String
    public var created: Date
    public var ephemeral: Bool
    public var shares: [Share]
    /// Ports asked for, and where they are published while the VM runs.
    public var ports: [PublishedPort]?
    public var publishedPorts: [PublishedPort]?
    /// PID of the process that owns the running VM (only meaningful while running).
    public var pid: Int32?
    /// Seconds from starting the VM until its guest agent answered (the boot time).
    public var bootSeconds: Double?
    /// Backend that runs the VM, and whether uvm can reach its guest agent.
    public var backend: String?
    public var agentReachable: Bool?
    /// The command given to `uvm run`, how it was run (`uvm start` runs it again), and its exit status once it ended.
    public var command: [String]?
    public var commandUser: String?
    public var commandWorkdir: String?
    public var commandEnv: [String: String]?
    public var exitCode: Int32?

    public init(name: String, image: String, created: Date = Date(), ephemeral: Bool = false, shares: [Share] = [],
                ports: [PublishedPort] = [], pid: Int32? = nil) {
        self.name = name
        self.image = image
        self.created = created
        self.ephemeral = ephemeral
        self.shares = shares
        self.ports = ports.isEmpty ? nil : ports
        self.pid = pid
    }
}

/// A directory holding config.json, disk.img and nvram.bin.
public struct VMBundle: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    public var configURL: URL { url.appendingPathComponent(BundleFile.config) }
    public var diskURL: URL { url.appendingPathComponent(BundleFile.disk) }
    public var nvramURL: URL { url.appendingPathComponent(BundleFile.nvram) }
    public var hasDisk: Bool { FileManager.default.fileExists(atPath: diskURL.path) }
    public var bootDirectory: URL { url.appendingPathComponent(BundleFile.boot) }
    /// disk.img starts by direct kernel boot: boot/boot.kc and boot/boot-uuid are there.
    public var hasDirectBoot: Bool {
        let fm = FileManager.default
        return ["boot.kc", "boot-uuid"].allSatisfy { fm.fileExists(atPath: bootDirectory.appendingPathComponent($0).path) }
            || fm.fileExists(atPath: bootDirectory.appendingPathComponent("kernel.raw").path)
    }
    public func diskURL(named name: String) -> URL {
        url.appendingPathComponent(BundleFile.disks).appendingPathComponent("\(name).img")
    }

    public func config() throws -> VMConfig { try JSON.read(VMConfig.self, from: configURL) }
    public func writeConfig(_ c: VMConfig) throws { try JSON.write(c, to: configURL) }

    /// Bytes actually allocated on disk (sparse files count only their data).
    public func allocatedSize() -> UInt64 {
        let disksDir = url.appendingPathComponent(BundleFile.disks)
        let extra = (try? FileManager.default.contentsOfDirectory(at: disksDir, includingPropertiesForKeys: nil)) ?? []
        var total: UInt64 = 0
        let kept = [DiskWrites.fileName, BundleFile.workDisk].map { url.appendingPathComponent($0) }
        for file in [configURL, diskURL, nvramURL] + kept + extra {
            var st = stat()
            if stat(file.path, &st) == 0 { total += UInt64(st.st_blocks) * 512 }
        }
        return total
    }

    static let copiedFiles = [BundleFile.config, BundleFile.disk, BundleFile.nvram, BundleFile.firmware, BundleFile.disks, BundleFile.boot]

    /// Copies the bundle. On APFS FileManager clones, so this is instant and
    /// takes no extra space until either copy changes.
    public func clone(to destination: URL) throws -> VMBundle {
        let fm = FileManager.default
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        for name in Self.copiedFiles {
            let src = url.appendingPathComponent(name)
            guard fm.fileExists(atPath: src.path) else { continue }
            let dst = destination.appendingPathComponent(name)
            if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
            try fm.copyItem(at: src, to: dst)
        }
        return VMBundle(url: destination)
    }

    /// Clones config, disks and NVRAM from one directory into another (replacing them).
    public static func copyFiles(from src: URL, to dst: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dst, withIntermediateDirectories: true)
        for name in Self.copiedFiles {
            let from = src.appendingPathComponent(name)
            guard fm.fileExists(atPath: from.path) else { continue }
            let to = dst.appendingPathComponent(name)
            try? fm.removeItem(at: to)
            try fm.copyItem(at: from, to: to)
        }
    }

    /// Grows (never shrinks) the raw disk file.
    public func resizeDisk(to size: UInt64) throws {
        let fd = open(diskURL.path, O_RDWR)
        guard fd >= 0 else { throw UVMError("cannot open \(diskURL.path): \(String(cString: strerror(errno)))") }
        defer { close(fd) }
        var st = stat()
        fstat(fd, &st)
        guard UInt64(st.st_size) <= size else {
            throw UVMError.usage("disk can only grow (current \(ByteSize.format(UInt64(st.st_size))))")
        }
        guard ftruncate(fd, off_t(size)) == 0 else {
            throw UVMError("cannot resize disk: \(String(cString: strerror(errno)))")
        }
    }

    public static func createSparseFile(at url: URL, size: UInt64) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let fd = open(url.path, O_RDWR)
        guard fd >= 0 else { throw UVMError("cannot create \(url.path)") }
        defer { close(fd) }
        guard ftruncate(fd, off_t(size)) == 0 else {
            throw UVMError("cannot size \(url.path): \(String(cString: strerror(errno)))")
        }
    }
}

public struct LocalImage: Sendable {
    public var reference: ImageReference
    public var bundle: VMBundle
    public var meta: ImageMeta
    public var config: VMConfig
}


public enum InstanceState: String, Codable, Sendable {
    case running
    case stopped
}

public struct Instance: Sendable {
    public var bundle: VMBundle
    public var meta: InstanceMeta
    public var state: InstanceState

    public var name: String { meta.name }
    public var controlSocket: URL { bundle.url.appendingPathComponent(BundleFile.control) }
    public var lockURL: URL { bundle.url.appendingPathComponent(BundleFile.lock) }
    public var logURL: URL { bundle.url.appendingPathComponent(BundleFile.log) }
    public var outputURL: URL { bundle.url.appendingPathComponent(BundleFile.output) }
}

/// Holds an exclusive flock on an instance while its VM runs. Other processes
/// detect a running instance by failing to take the lock, which stays correct
/// even when the owner crashes.
public final class InstanceLock {
    private let fd: Int32

    public init(url: URL) throws {
        fd = open(url.path, O_RDWR | O_CREAT, 0o644)
        guard fd >= 0 else { throw UVMError("cannot open \(url.path)") }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw UVMError("instance is already running", code: .alreadyExists, tag: "already-running")
        }
    }

    deinit {
        flock(fd, LOCK_UN)
        close(fd)
    }

    public static func isHeld(at url: URL) -> Bool {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        if flock(fd, LOCK_SH | LOCK_NB) == 0 {
            flock(fd, LOCK_UN)
            return false
        }
        return true
    }
}

public final class Store: @unchecked Sendable {
    public let paths: UVMPaths
    private let fm = FileManager.default

    public init(paths: UVMPaths = UVMPaths()) throws {
        self.paths = paths
        try paths.ensure()
    }

    // MARK: Images

    public func imageURL(_ ref: ImageReference) -> URL {
        paths.images.appendingPathComponent(ref.storageKey, isDirectory: true)
    }

    public func image(_ ref: ImageReference) throws -> LocalImage {
        let url = imageURL(ref)
        let bundle = VMBundle(url: url)
        guard fm.fileExists(atPath: bundle.configURL.path) else { throw UVMError.notFound("image \(ref)") }
        let meta = (try? JSON.read(ImageMeta.self, from: url.appendingPathComponent(BundleFile.imageMeta)))
            ?? ImageMeta(reference: ref.description)
        return LocalImage(reference: ref, bundle: bundle, meta: meta, config: try bundle.config())
    }

    public func hasImage(_ ref: ImageReference) -> Bool {
        fm.fileExists(atPath: VMBundle(url: imageURL(ref)).configURL.path)
    }

    public func images() -> [LocalImage] {
        let dirs = (try? fm.contentsOfDirectory(at: paths.images, includingPropertiesForKeys: nil)) ?? []
        return dirs.compactMap { dir -> LocalImage? in
            guard let meta = try? JSON.read(ImageMeta.self, from: dir.appendingPathComponent(BundleFile.imageMeta)),
                  let ref = try? ImageReference(parsing: meta.reference),
                  let config = try? VMBundle(url: dir).config()
            else { return nil }
            return LocalImage(reference: ref, bundle: VMBundle(url: dir), meta: meta, config: config)
        }.sorted { $0.reference.description < $1.reference.description }
    }

    /// Moves a fully written bundle directory into place as `ref`, replacing any existing image.
    @discardableResult
    public func commitImage(from staging: URL, as ref: ImageReference, meta: ImageMeta) throws -> LocalImage {
        try JSON.write(meta, to: staging.appendingPathComponent(BundleFile.imageMeta))
        let dest = imageURL(ref)
        if fm.fileExists(atPath: dest.path) {
            let trash = try paths.makeTemporaryDirectory(prefix: "trash")
            try fm.moveItem(at: dest, to: trash.appendingPathComponent("old"))
            try fm.moveItem(at: staging, to: dest)
            try? fm.removeItem(at: trash)
        } else {
            try fm.moveItem(at: staging, to: dest)
        }
        return try image(ref)
    }

    /// Copies (clones) an existing bundle into the store as an image.
    @discardableResult
    public func saveImage(from bundle: VMBundle, as ref: ImageReference, meta: ImageMeta) throws -> LocalImage {
        let staging = try paths.makeTemporaryDirectory(prefix: "image")
        _ = try bundle.clone(to: staging)
        return try commitImage(from: staging, as: ref, meta: meta)
    }

    public func tag(_ source: ImageReference, as target: ImageReference) throws {
        let src = try image(source)
        var meta = src.meta
        meta.reference = target.description
        if target.registry != source.registry || target.repository != source.repository { meta.manifestDigest = nil }
        try saveImage(from: src.bundle, as: target, meta: meta)
    }

    public func removeImage(_ ref: ImageReference) throws {
        let url = imageURL(ref)
        guard fm.fileExists(atPath: url.path) else { throw UVMError.notFound("image \(ref)") }
        try fm.removeItem(at: url)
    }

    // MARK: Instances

    public func instanceURL(_ name: String) -> URL {
        paths.instances.appendingPathComponent(name, isDirectory: true)
    }

    public static func validateInstanceName(_ name: String) throws {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        guard !name.isEmpty, name.count <= 64, !name.hasPrefix("."), !name.hasPrefix("-"),
              name.unicodeScalars.allSatisfy({ allowed.contains($0) })
        else {
            throw UVMError.usage("invalid instance name '\(name)' (letters, digits, '.', '_', '-')")
        }
    }

    public func instance(_ name: String) throws -> Instance {
        try Self.validateInstanceName(name)
        let url = instanceURL(name)
        let metaURL = url.appendingPathComponent(BundleFile.instanceMeta)
        guard fm.fileExists(atPath: metaURL.path) else { throw UVMError.notFound("instance \(name)") }
        let meta = try JSON.read(InstanceMeta.self, from: metaURL)
        let running = InstanceLock.isHeld(at: url.appendingPathComponent(BundleFile.lock))
        return Instance(bundle: VMBundle(url: url), meta: meta, state: running ? .running : .stopped)
    }

    public func instances() -> [Instance] {
        let dirs = (try? fm.contentsOfDirectory(at: paths.instances, includingPropertiesForKeys: nil)) ?? []
        return dirs.compactMap { try? instance($0.lastPathComponent) }.sorted { $0.meta.created < $1.meta.created }
    }

    public func runningCount() -> Int { instances().filter { $0.state == .running }.count }

    public func uniqueInstanceName(prefix: String = "uvm") -> String {
        while true {
            let name = "\(prefix)-\(String(UInt32.random(in: 0...UInt32.max), radix: 16))"
            if !fm.fileExists(atPath: instanceURL(name).path) { return name }
        }
    }

    /// Clones `image` into a new instance with a fresh MAC address.
    public func createInstance(name: String, from image: LocalImage, ephemeral: Bool, shares: [Share],
                               ports: [PublishedPort] = [], cpus: Int? = nil, memory: UInt64? = nil,
                               bootArguments: [String] = []) throws -> Instance {
        try Self.validateInstanceName(name)
        let url = instanceURL(name)
        guard !fm.fileExists(atPath: url.path) else { throw UVMError.alreadyExists("instance \(name)") }
        let staging = try paths.makeTemporaryDirectory(prefix: "instance")
        do {
            let bundle = try image.bundle.clone(to: staging)
            var config = try bundle.config()
            config.macAddress = VMConfig.randomMACAddress()
            if let cpus { config.cpuCount = cpus }
            if let memory { config.memorySize = memory }
            if !bootArguments.isEmpty { config.bootArguments = (config.bootArguments ?? []) + bootArguments }
            try bundle.writeConfig(config)
            let meta = InstanceMeta(name: name, image: image.reference.description, ephemeral: ephemeral, shares: shares, ports: ports)
            try JSON.write(meta, to: staging.appendingPathComponent(BundleFile.instanceMeta))
            try fm.moveItem(at: staging, to: url)
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
        return try instance(name)
    }

    public func updateInstanceMeta(_ name: String, _ change: (inout InstanceMeta) -> Void) throws {
        let url = instanceURL(name).appendingPathComponent(BundleFile.instanceMeta)
        var meta = try JSON.read(InstanceMeta.self, from: url)
        change(&meta)
        try JSON.write(meta, to: url)
    }

    public func removeInstance(_ name: String) throws {
        let inst = try instance(name)
        guard inst.state != .running else {
            throw UVMError("instance \(name) is running; stop it first or use rm -f", code: .failure, tag: "running")
        }
        // Move aside first so a half-deleted instance never shows up as valid.
        let trash = try paths.makeTemporaryDirectory(prefix: "trash")
        try fm.moveItem(at: inst.bundle.url, to: trash.appendingPathComponent(name))
        try fm.removeItem(at: trash)
    }

    /// Deletes an instance directory without checking whether it runs. Used by
    /// the process that owns the VM after it stopped.
    public func deleteInstanceFiles(_ name: String) throws {
        try Self.validateInstanceName(name)
        let url = instanceURL(name)
        guard fm.fileExists(atPath: url.path) else { return }
        let trash = try paths.makeTemporaryDirectory(prefix: "trash")
        try fm.moveItem(at: url, to: trash.appendingPathComponent(name))
        try fm.removeItem(at: trash)
    }

    /// Removes leftovers in tmp (crashed builds and pulls).
    public func pruneTemporary() {
        let dirs = (try? fm.contentsOfDirectory(at: paths.tmp, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let cutoff = Date().addingTimeInterval(-24 * 3600)
        for dir in dirs {
            let date = (try? dir.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            if date < cutoff || dir.lastPathComponent.hasPrefix("trash-") { try? fm.removeItem(at: dir) }
        }
    }
}
