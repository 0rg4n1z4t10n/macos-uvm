import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public struct TransferProgress: Sendable {
    public var completedBytes: UInt64
    public var totalBytes: UInt64
    public var transferredBytes: UInt64
}

public typealias ProgressHandler = @Sendable (TransferProgress) -> Void

/// Reads and writes raw disk images at offsets.
final class DiskFile: @unchecked Sendable {
    let fd: Int32

    init(url: URL, writable: Bool) throws {
        fd = open(url.path, writable ? O_RDWR : O_RDONLY)
        guard fd >= 0 else { throw UVMError("cannot open \(url.path): \(String(cString: strerror(errno)))") }
    }

    deinit { close(fd) }

    var size: UInt64 {
        var st = stat()
        fstat(fd, &st)
        return UInt64(st.st_size)
    }

    func read(offset: UInt64, count: Int) throws -> Data {
        var data = Data(count: count)
        let n = data.withUnsafeMutableBytes { buf -> Int in
            var done = 0
            while done < count {
                let r = pread(fd, buf.baseAddress! + done, count - done, off_t(offset) + off_t(done))
                if r <= 0 { return r < 0 ? -1 : done }
                done += r
            }
            return done
        }
        guard n >= 0 else { throw UVMError("read failed: \(String(cString: strerror(errno)))") }
        if n < count { data.removeSubrange(n..<count) }
        return data
    }

    func write(_ data: Data, offset: UInt64) throws {
        let ok = data.withUnsafeBytes { buf -> Bool in
            var done = 0
            while done < data.count {
                let w = pwrite(fd, buf.baseAddress! + done, data.count - done, off_t(offset) + off_t(done))
                if w <= 0 { return false }
                done += w
            }
            return true
        }
        guard ok else { throw UVMError("write failed: \(String(cString: strerror(errno)))") }
    }
}

extension Data {
    var isAllZero: Bool {
        withUnsafeBytes { raw -> Bool in
            let words = raw.count / 8
            let p = raw.baseAddress!
            for i in 0..<words where p.loadUnaligned(fromByteOffset: i * 8, as: UInt64.self) != 0 { return false }
            for i in (words * 8)..<raw.count where raw[i] != 0 { return false }
            return true
        }
    }
}

/// Runs `body` for every element with at most `limit` running at once.
func forEachConcurrently<T: Sendable>(_ items: [T], limit: Int, _ body: @escaping @Sendable (T) async throws -> Void) async throws {
    try await withThrowingTaskGroup(of: Void.self) { group in
        var iterator = items.makeIterator()
        for _ in 0..<limit {
            guard let item = iterator.next() else { break }
            group.addTask { try await body(item) }
        }
        while try await group.next() != nil {
            if let item = iterator.next() { group.addTask { try await body(item) } }
        }
    }
}

final class ProgressCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var completed: UInt64 = 0
    private var transferred: UInt64 = 0
    let total: UInt64
    let handler: ProgressHandler?

    init(total: UInt64, handler: ProgressHandler?) {
        self.total = total
        self.handler = handler
    }

    func add(completed c: UInt64, transferred t: UInt64) {
        lock.lock()
        completed += c
        transferred += t
        let p = TransferProgress(completedBytes: completed, totalBytes: total, transferredBytes: transferred)
        lock.unlock()
        handler?(p)
    }
}

/// Pushes and pulls VM bundles to and from OCI registries.
public struct ImageTransfer: Sendable {
    public static let chunkSize = 256 * 1024 * 1024
    public var concurrency: Int
    public var codec: ChunkCodec

    public init(concurrency: Int = 4, codec: ChunkCodec = Codecs.default()) {
        self.concurrency = concurrency
        self.codec = codec
    }

    // MARK: Push

    /// Uploads the bundle and tags it as `reference`. Returns the manifest digest.
    public func push(bundle: VMBundle, to reference: ImageReference, extraTags: [String] = [],
                     progress: ProgressHandler? = nil) async throws -> String {
        let ref = try reference.requireRemote()
        let client = try RegistryClient(reference: ref)
        let config = try bundle.config()
        let sources = try Self.pushSources(bundle: bundle, config: config)
        let files = try sources.map { try DiskFile(url: $0.url, writable: false) }
        let sizes = files.map(\.size)

        let names = sources.map(\.name)
        let items = sources.indices.flatMap { disk in
            stride(from: UInt64(0), to: sizes[disk], by: Self.chunkSize).map { PushItem(disk: disk, offset: $0) }
        }
        let counter = ProgressCounter(total: sizes.reduce(0, +), handler: progress)
        let results = ResultBox<(PushItem, Descriptor)>()
        let codec = self.codec
        try await forEachConcurrently(items, limit: concurrency) { item in
            let count = Int(min(UInt64(Self.chunkSize), sizes[item.disk] - item.offset))
            let raw = try files[item.disk].read(offset: item.offset, count: count)
            if raw.isAllZero {
                counter.add(completed: UInt64(count), transferred: 0)
                return
            }
            let encoded = try codec.encode(raw)
            let digest = Digest.sha256(encoded)
            let uploaded = try await client.pushBlob(encoded, digest: digest)
            var annotations = [
                Annotation.chunkOffset: String(item.offset),
                Annotation.chunkSize: String(count),
                Annotation.chunkDigest: Digest.sha256(raw),
            ]
            if let name = names[item.disk] { annotations[Annotation.diskName] = name }
            results.append((item, Descriptor(mediaType: codec.mediaType, digest: digest, size: Int64(encoded.count),
                                             annotations: annotations)))
            counter.add(completed: UInt64(count), transferred: uploaded ? UInt64(encoded.count) : 0)
        }
        var layers = results.values.sorted {
            ($0.0.disk, $0.0.offset) < ($1.0.disk, $1.0.offset)
        }.map(\.1)

        // Intel guests boot UEFI firmware from the backend and have no auxiliary storage.
        if let nvram = try? Data(contentsOf: bundle.nvramURL) {
            let nvramDigest = Digest.sha256(nvram)
            try await client.pushBlob(nvram, digest: nvramDigest)
            layers.append(Descriptor(mediaType: MediaType.auxStorage, digest: nvramDigest, size: Int64(nvram.count)))
        } else if Arch.normalize(config.arch) == Arch.arm64 {
            throw UVMError.notFound("\(bundle.nvramURL.path) (Apple silicon images need their auxiliary storage)")
        }

        let (configData, annotations) = try Self.pushedConfig(config, diskSizes: zip(sources.map(\.name), sizes).map { ($0, $1) })
        let configDigest = Digest.sha256(configData)
        try await client.pushBlob(configData, digest: configDigest)

        let manifest = OCIManifest(
            config: Descriptor(mediaType: MediaType.config, digest: configDigest, size: Int64(configData.count)),
            layers: layers, annotations: annotations)
        let manifestData = try JSON.encoder().encode(manifest)
        let digest = Digest.sha256(manifestData)
        // Store the manifest by digest, then point each tag at an index that
        // holds one manifest per architecture, keeping the other architectures
        // the tag already had. So pushing an arm64 and an amd64 build to the
        // same tag gives a multi-architecture image.
        try await client.putManifest(manifest, reference: digest)
        let entry = Descriptor(mediaType: MediaType.ociManifest, digest: digest, size: Int64(manifestData.count))
        for tag in [ref.reference] + extraTags where !tag.hasPrefix("sha256:") {
            try await updateIndex(client: client, tag: tag, entry: entry, arch: Arch.normalize(config.arch))
        }
        return digest
    }

    /// The image config and the manifest's annotations that a push uploads. They come from config.json alone: image.json,
    /// which holds the uvm.yaml's ports: and volumes: of the Mac that built the image, is never pushed.
    static func pushedConfig(_ config: VMConfig, diskSizes: [(name: String?, size: UInt64)]) throws -> (data: Data, annotations: [String: String]) {
        var config = config
        config.macAddress = nil
        for (name, size) in diskSizes {
            if let name {
                config.disks[config.disks.firstIndex { $0.name == name }!].size = size
            } else {
                config.diskSize = size
            }
        }
        // No push timestamp: the same image always pushes to the same digest.
        var annotations: [String: String] = [:]
        if config.base == nil { annotations[Annotation.diskSize] = String(config.diskSize) }
        if let created = config.created { annotations[Annotation.created] = ISO8601DateFormatter().string(from: created) }
        for (k, v) in config.labels { annotations[k] = v }
        if let base = config.base { annotations[Annotation.base] = base.reference }
        return (try JSON.encoder().encode(config), annotations)
    }

    /// The disk files a push reads: disk.img (unless the image has a base) and each named disk.
    static func pushSources(bundle: VMBundle, config: VMConfig) throws -> [(name: String?, url: URL)] {
        try validateDisks(config.disks)
        var sources: [(name: String?, url: URL)] = config.disks.map { ($0.name, bundle.diskURL(named: $0.name)) }
        if config.base == nil { sources.insert((nil, bundle.diskURL), at: 0) }
        if config.base != nil, let leak = sources.first(where: {
            $0.name == nil || $0.url.lastPathComponent == BundleFile.disk
                || $0.url.standardizedFileURL == bundle.diskURL.standardizedFileURL
        }) {
            throw UVMError("refusing to push \(leak.url.path): the image's disk.img is made from Apple's files, which are never published",
                           tag: "base-disk-push")
        }
        return sources
    }

    static func validateDisks(_ disks: [DiskSpec]) throws {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        var seen = Set<String>()
        for disk in disks {
            guard !disk.name.isEmpty, disk.name.count <= 64, !disk.name.hasPrefix("."),
                  disk.name.unicodeScalars.allSatisfy({ allowed.contains($0) })
            else { throw UVMError("invalid disk name '\(disk.name)' (letters, digits, '.', '_', '-')") }
            guard seen.insert(disk.name).inserted else { throw UVMError("disk '\(disk.name)' is listed twice") }
            guard disk.name != ServiceLayers.volumeName else {
                throw UVMError("disk '\(disk.name)' is the layer of Apple's services, which each Mac makes for itself", tag: "service-layer")
            }
        }
    }

    func updateIndex(client: RegistryClient, tag: String, entry: Descriptor, arch: String) async throws {
        var entries: [Descriptor] = []
        if let existing = try await client.fetchRaw(reference: tag) {
            if let index = try? JSONDecoder().decode(OCIIndex.self, from: existing.data),
               existing.mediaType == MediaType.ociIndex || (try? JSONDecoder().decode(OCIManifest.self, from: existing.data)) == nil {
                entries = index.manifests
            } else if let old = try? JSONDecoder().decode(OCIManifest.self, from: existing.data),
                      old.config.mediaType == MediaType.config,
                      let cfg = try? JSON.decoder().decode(VMConfig.self, from: await client.fetchBlob(old.config)) {
                var d = Descriptor(mediaType: MediaType.ociManifest, digest: Digest.sha256(existing.data), size: Int64(existing.data.count))
                d.platform = .init(architecture: Arch.normalize(cfg.arch), os: "darwin")
                d.artifactType = MediaType.artifact
                entries = [d]
            }
        }
        var mine = entry
        mine.platform = .init(architecture: arch, os: "darwin")
        mine.artifactType = MediaType.artifact
        entries.removeAll { $0.platform?.architecture == arch }
        entries.append(mine)
        entries.sort { ($0.platform?.architecture ?? "") < ($1.platform?.architecture ?? "") }
        try await client.putIndex(OCIIndex(manifests: entries), reference: tag)
    }

    // MARK: Pull

    /// Downloads `reference` into `destination` (an empty directory).
    /// Returns the manifest digest.
    public func pull(_ reference: ImageReference, into destination: URL, arch: String = Arch.host,
                     progress: ProgressHandler? = nil) async throws -> (digest: String, config: VMConfig) {
        let ref = try reference.requireRemote()
        let client = try RegistryClient(reference: ref)
        let (manifest, digest, _) = try await client.fetchManifest(reference: ref.reference, arch: arch)
        return try await pull(manifest: manifest, digest: digest, client: client, into: destination, progress: progress)
    }

    public func pull(manifest: OCIManifest, digest: String, client: RegistryClient, into destination: URL,
                     progress: ProgressHandler? = nil) async throws -> (digest: String, config: VMConfig) {
        let configData = try await client.fetchBlob(manifest.config)
        let diskLayers = manifest.layers.filter {
            [MediaType.diskChunk, MediaType.diskChunkLZ4, MediaType.tartDiskV2].contains($0.mediaType)
        }
        var config: VMConfig
        var plan: [PlannedChunk] = []
        switch manifest.config.mediaType {
        case MediaType.config:
            config = try JSON.decoder().decode(VMConfig.self, from: configData)
            for layer in diskLayers {
                guard let a = layer.annotations, let o = a[Annotation.chunkOffset].flatMap(UInt64.init),
                      let s = a[Annotation.chunkSize].flatMap(Int.init)
                else { throw UVMError("disk layer \(layer.digest) has no offset annotations") }
                plan.append(PlannedChunk(descriptor: layer, disk: a[Annotation.diskName], offset: o, size: s))
            }
        case MediaType.tartConfig:
            // Tart stores the disk as consecutive chunks without holes.
            var offset: UInt64 = 0
            for layer in diskLayers {
                guard let s = layer.annotations?[Annotation.tartUncompressedSize].flatMap(Int.init) else {
                    throw UVMError("Tart disk layer \(layer.digest) has no uncompressed size")
                }
                plan.append(PlannedChunk(descriptor: layer, disk: nil, offset: offset, size: s))
                offset += UInt64(s)
            }
            let diskSize = manifest.annotations?[Annotation.tartUncompressedDisk].flatMap(UInt64.init) ?? offset
            config = try JSONDecoder().decode(TartConfig.self, from: configData).toVMConfig(diskSize: diskSize)
        default:
            throw UVMError("unsupported image config type \(manifest.config.mediaType)")
        }
        config.arch = Arch.normalize(config.arch)
        guard config.os == "darwin", [Arch.arm64, Arch.amd64].contains(config.arch) else {
            throw UVMError("image is \(config.os)/\(config.arch); macOS images for arm64 or amd64 are supported")
        }
        try Self.validateDisks(config.disks)
        let names = Set(config.disks.map(\.name))
        for chunk in plan {
            if let name = chunk.disk {
                guard names.contains(name) else {
                    throw UVMError("disk layer \(chunk.descriptor.digest) belongs to disk '\(name)', which the image config does not list")
                }
            } else if config.base != nil {
                throw UVMError("disk layer \(chunk.descriptor.digest) is part of disk.img, which an image with a base never carries")
            }
        }
        func end(of disk: String?) -> UInt64 {
            plan.filter { $0.disk == disk }.map { $0.offset + UInt64($0.size) }.max() ?? 0
        }
        if config.base == nil { config.diskSize = max(config.diskSize, end(of: nil)) }
        for i in config.disks.indices { config.disks[i].size = max(config.disks[i].size, end(of: config.disks[i].name)) }

        let fm = FileManager.default
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        let bundle = VMBundle(url: destination)
        var files: [String?: DiskFile] = [:]
        if config.base == nil {
            try VMBundle.createSparseFile(at: bundle.diskURL, size: config.diskSize)
            files[nil] = try DiskFile(url: bundle.diskURL, writable: true)
        }
        if !config.disks.isEmpty {
            try fm.createDirectory(at: destination.appendingPathComponent(BundleFile.disks), withIntermediateDirectories: true)
        }
        for disk in config.disks {
            let url = bundle.diskURL(named: disk.name)
            try VMBundle.createSparseFile(at: url, size: disk.size)
            files[disk.name] = try DiskFile(url: url, writable: true)
        }
        let counter = ProgressCounter(total: plan.reduce(0) { $0 + UInt64($1.size) }, handler: progress)
        let items = plan.map { PullItem(descriptor: $0.descriptor, disk: files[$0.disk]!, offset: $0.offset, size: $0.size) }
        try await forEachConcurrently(items, limit: concurrency) { item in
            guard let codec = Codecs.forMediaType(item.descriptor.mediaType) else {
                throw UVMError("this build cannot decode \(item.descriptor.mediaType)")
            }
            let blob = try await client.fetchBlob(item.descriptor)
            let raw = try codec.decode(blob, expectedSize: item.size)
            guard raw.count == item.size else {
                throw UVMError("chunk \(item.descriptor.digest) decoded to \(raw.count) bytes, expected \(item.size)")
            }
            if let expected = item.descriptor.annotations?[Annotation.chunkDigest], Digest.sha256(raw) != expected {
                throw UVMError("chunk \(item.descriptor.digest) content digest mismatch")
            }
            try Self.writeSparse(raw, to: item.disk, at: item.offset)
            counter.add(completed: UInt64(item.size), transferred: UInt64(blob.count))
        }

        if let nvramLayer = manifest.layers.first(where: { [MediaType.auxStorage, MediaType.tartNVRAM].contains($0.mediaType) }) {
            try await client.fetchBlob(nvramLayer).write(to: bundle.nvramURL)
        } else if Arch.normalize(config.arch) == Arch.arm64 {
            throw UVMError("image has no auxiliary storage (NVRAM) layer")
        }
        try bundle.writeConfig(config)
        return (digest, config)
    }

    /// Writes only the non-zero 64 KiB blocks so pulled disks stay sparse.
    static func writeSparse(_ data: Data, to disk: DiskFile, at offset: UInt64) throws {
        let block = 64 * 1024
        var start = 0
        while start < data.count {
            let end = min(start + block, data.count)
            let slice = data.subdata(in: start..<end)
            if !slice.isAllZero { try disk.write(slice, offset: offset + UInt64(start)) }
            start = end
        }
    }
}

struct PushItem: Sendable {
    var disk: Int
    var offset: UInt64
}

struct PlannedChunk {
    var descriptor: Descriptor
    var disk: String?
    var offset: UInt64
    var size: Int
}

struct PullItem: Sendable {
    var descriptor: Descriptor
    var disk: DiskFile
    var offset: UInt64
    var size: Int
}

final class ResultBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [T] = []
    func append(_ item: T) { lock.lock(); items.append(item); lock.unlock() }
    var values: [T] { lock.lock(); defer { lock.unlock() }; return items }
}
