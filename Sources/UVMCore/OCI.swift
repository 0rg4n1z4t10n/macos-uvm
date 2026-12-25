import Foundation
import Crypto

/// Media types used for VM images in OCI registries.
public enum MediaType {
    public static let ociManifest = "application/vnd.oci.image.manifest.v1+json"
    public static let ociIndex = "application/vnd.oci.image.index.v1+json"
    public static let dockerManifest = "application/vnd.docker.distribution.manifest.v2+json"

    public static let artifact = "application/vnd.uvm.vm.v1"
    public static let config = "application/vnd.uvm.config.v1+json"
    public static let diskChunk = "application/vnd.uvm.disk.chunk.v1"
    public static let diskChunkLZ4 = "application/vnd.uvm.disk.chunk.v1+lz4"
    public static let auxStorage = "application/vnd.uvm.auxstorage.v1"

    // Tart images (read only, experimental).
    public static let tartConfig = "application/vnd.cirruslabs.tart.config.v1"
    public static let tartDiskV2 = "application/vnd.cirruslabs.tart.disk.v2"
    public static let tartNVRAM = "application/vnd.cirruslabs.tart.nvram.v1"
}

public enum Annotation {
    public static let chunkOffset = "dev.uvm.disk.chunk.offset"
    public static let chunkSize = "dev.uvm.disk.chunk.uncompressed-size"
    public static let chunkDigest = "dev.uvm.disk.chunk.uncompressed-digest"
    public static let diskSize = "dev.uvm.disk.size"
    /// On a disk chunk: the disk in config.disks it belongs to; absent means disk.img.
    public static let diskName = "dev.uvm.disk.name"
    /// On the manifest of an image whose disk.img each Mac makes for itself: BaseImage.reference.
    public static let base = "dev.uvm.base"
    public static let created = "org.opencontainers.image.created"
    public static let tartUncompressedSize = "org.cirruslabs.tart.uncompressed-size"
    public static let tartUncompressedDisk = "org.cirruslabs.tart.uncompressed-disk-size"
}

public struct Descriptor: Codable, Equatable, Sendable {
    public var mediaType: String
    public var digest: String
    public var size: Int64
    public var annotations: [String: String]?
    public var platform: Platform?
    public var artifactType: String?

    public struct Platform: Codable, Equatable, Sendable {
        public var architecture: String
        public var os: String
        public init(architecture: String, os: String) { self.architecture = architecture; self.os = os }
    }

    public init(mediaType: String, digest: String, size: Int64, annotations: [String: String]? = nil) {
        self.mediaType = mediaType
        self.digest = digest
        self.size = size
        self.annotations = annotations
    }
}

public struct OCIManifest: Codable, Equatable, Sendable {
    public var schemaVersion: Int = 2
    public var mediaType: String?
    public var artifactType: String?
    public var config: Descriptor
    public var layers: [Descriptor]
    public var annotations: [String: String]?

    public init(config: Descriptor, layers: [Descriptor], annotations: [String: String]? = nil) {
        self.mediaType = MediaType.ociManifest
        self.artifactType = MediaType.artifact
        self.config = config
        self.layers = layers
        self.annotations = annotations
    }
}

public struct OCIIndex: Codable, Sendable {
    public var schemaVersion: Int = 2
    public var mediaType: String? = MediaType.ociIndex
    public var manifests: [Descriptor]

    public init(manifests: [Descriptor]) { self.manifests = manifests }
}

public enum Digest {
    public static func sha256(_ data: Data) -> String {
        "sha256:" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func sha256(file url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = handle.readData(ofLength: 8 * 1024 * 1024)
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return "sha256:" + hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Tart's config.json, for importing Tart images.
struct TartConfig: Decodable {
    var hardwareModel: String?
    var ecid: String?
    var cpuCount: Int?
    var memorySize: UInt64?
    var macAddress: String?
    var display: TartDisplay?

    struct TartDisplay: Decodable {
        var width: Int?
        var height: Int?
    }

    func toVMConfig(diskSize: UInt64) -> VMConfig {
        var c = VMConfig(cpuCount: cpuCount ?? 4, memorySize: memorySize ?? 8 * 1024 * 1024 * 1024,
                         diskSize: diskSize, defaultUser: "admin", agent: false)
        c.hardwareModel = hardwareModel
        c.machineIdentifier = ecid
        c.macAddress = macAddress
        if let d = display, let w = d.width, let h = d.height { c.display = .init(width: w, height: h) }
        c.labels["dev.uvm.imported-from"] = "tart"
        return c
    }
}
