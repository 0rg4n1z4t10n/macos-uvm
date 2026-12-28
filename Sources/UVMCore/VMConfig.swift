import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Hardware description of a VM image or instance. Stored as config.json next
/// to the disk, and pushed to registries as the OCI config blob.
public struct VMConfig: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public struct Display: Codable, Equatable, Sendable {
        public var width: Int
        public var height: Int
        public var pixelsPerInch: Int

        public init(width: Int = 1920, height: Int = 1200, pixelsPerInch: Int = 144) {
            self.width = width
            self.height = height
            self.pixelsPerInch = pixelsPerInch
        }

        public static func parse(_ text: String) throws -> Display {
            let parts = text.lowercased().split(separator: "x").map { Int($0) }
            guard parts.count == 2, let w = parts[0], let h = parts[1], w > 0, h > 0 else {
                throw UVMError.usage("display must look like 1920x1200, got \(text)")
            }
            return Display(width: w, height: h)
        }
    }

    public var version: Int
    public var os: String
    public var arch: String
    /// VZMacHardwareModel.dataRepresentation, base64.
    public var hardwareModel: String?
    /// VZMacMachineIdentifier.dataRepresentation, base64.
    public var machineIdentifier: String?
    public var cpuCount: Int
    public var memorySize: UInt64
    public var diskSize: UInt64
    public var macAddress: String?
    public var display: Display
    /// Account the guest agent runs commands as by default.
    public var defaultUser: String
    /// Whether uvm-agent is installed in the image.
    public var agent: Bool
    /// macOS version and build of the guest, when known.
    public var osVersion: String?
    public var osBuild: String?
    public var labels: [String: String]
    public var created: Date?
    /// Set when disk.img is made on the user's Mac from a file Apple publishes
    /// (macOS recovery); such a disk is never pushed, only this reference.
    public var base: BaseImage?
    /// Further disks, attached after disk.img in this order (bundle file disks/NAME.img).
    public var disks: [DiskSpec]
    /// Recovery base on Intel: the kernel checks programs' code signatures as on a Mac (UVM_VMM_AMFI=1); off by default.
    public var codeSigningChecks: Bool?
    /// Layers of Apple's services by recipe name (vmm/recovery/services): each Mac makes them from its own base and
    /// attaches them read-only at every start; like the base, only the names are pushed.
    public var services: [String]?
    /// Kernel boot arguments added at every start of an image with a base, after the VMM's own (boot-args:, --boot-arg).
    public var bootArguments: [String]?

    public init(
        cpuCount: Int = 4,
        memorySize: UInt64 = 8 * 1024 * 1024 * 1024,
        diskSize: UInt64 = 64 * 1024 * 1024 * 1024,
        display: Display = Display(),
        defaultUser: String = "admin",
        agent: Bool = true
    ) {
        self.version = Self.currentVersion
        self.os = "darwin"
        self.arch = "arm64"
        self.cpuCount = cpuCount
        self.memorySize = memorySize
        self.diskSize = diskSize
        self.display = display
        self.defaultUser = defaultUser
        self.agent = agent
        self.labels = [:]
        self.disks = []
    }

    enum CodingKeys: String, CodingKey {
        case version, os, arch, hardwareModel, machineIdentifier, cpuCount, memorySize, diskSize,
             macAddress, display, defaultUser, agent, osVersion, osBuild, labels, created, base, disks, codeSigningChecks, services, bootArguments
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        os = try c.decodeIfPresent(String.self, forKey: .os) ?? "darwin"
        arch = try c.decodeIfPresent(String.self, forKey: .arch) ?? "arm64"
        hardwareModel = try c.decodeIfPresent(String.self, forKey: .hardwareModel)
        machineIdentifier = try c.decodeIfPresent(String.self, forKey: .machineIdentifier)
        cpuCount = try c.decodeIfPresent(Int.self, forKey: .cpuCount) ?? 4
        memorySize = try c.decodeIfPresent(UInt64.self, forKey: .memorySize) ?? 8 * 1024 * 1024 * 1024
        diskSize = try c.decodeIfPresent(UInt64.self, forKey: .diskSize) ?? 0
        macAddress = try c.decodeIfPresent(String.self, forKey: .macAddress)
        display = try c.decodeIfPresent(Display.self, forKey: .display) ?? Display()
        defaultUser = try c.decodeIfPresent(String.self, forKey: .defaultUser) ?? "admin"
        agent = try c.decodeIfPresent(Bool.self, forKey: .agent) ?? false
        osVersion = try c.decodeIfPresent(String.self, forKey: .osVersion)
        osBuild = try c.decodeIfPresent(String.self, forKey: .osBuild)
        labels = try c.decodeIfPresent([String: String].self, forKey: .labels) ?? [:]
        created = try c.decodeIfPresent(Date.self, forKey: .created)
        base = try c.decodeIfPresent(BaseImage.self, forKey: .base)
        disks = try c.decodeIfPresent([DiskSpec].self, forKey: .disks) ?? []
        codeSigningChecks = try c.decodeIfPresent(Bool.self, forKey: .codeSigningChecks)
        services = try c.decodeIfPresent([String].self, forKey: .services)
        bootArguments = try c.decodeIfPresent([String].self, forKey: .bootArguments)
    }

    /// A locally administered, unicast MAC address in the range Apple uses for VMs.
    public static func randomMACAddress() -> String {
        var bytes = (0..<6).map { _ in UInt8.random(in: 0...255) }
        bytes[0] = (bytes[0] | 0x02) & 0xFE
        return bytes.map { String(format: "%02x", $0) }.joined(separator: ":")
    }
}

/// A base disk that each Mac makes for itself from a file Apple publishes.
public struct BaseImage: Codable, Equatable, Sendable {
    public static let appleRecovery = "apple-recovery"
    /// This Mac's own macOS, read while the VM runs. Another Mac makes the same base from its own files if it has the same build.
    public static let hostFiles = "host-files"

    /// "apple-recovery": Apple's BaseSystem.dmg, turned into a boot disk by uvm's recovery scripts.
    public var kind: String
    /// SHA-256 (hex) and size of the file Apple publishes. For host-files the hash of what the system volume holds
    /// (hostbase.sh's "system"), and the bytes the VM sees.
    public var sha256: String
    public var size: UInt64
    public var osVersion: String?
    public var osBuild: String?
    /// Board ID to ask Apple's recovery service for this file.
    public var boardID: String?
    /// SHA-256 of the scripts and settings that turn the file into disk.img.
    public var recipe: String
    /// How the base starts: "hfs-kcboot" (HFS+ disk, kernel collection booted directly by uvm-vmm) or
    /// "apfs-opencore" (APFS disk through the firmware and OpenCore). Absent in older images: apfs-opencore.
    public var layout: String?
    /// SHA-256 of the base's sources.sha256 (every file taken, with its hash): what makes two bases the same.
    public var files: String?
    /// Apple files the recipe changes (image.json's disk.changed); push refuses an image whose base changes any.
    public var changed: [String]?
    /// Made for the stock kernel's security checks (mkbase.sh SECURE=1); its VMs start with them (UVM_VMM_SECURE=1).
    public var secure: Bool?
    /// host-files: which of the Mac's files the VM sees, "full" or "small", and the SHA-256 of its kernel collection.
    public var selection: String?
    public var kernel: String?

    public static let hfsKCBoot = "hfs-kcboot"
    /// Apple silicon: base.img of `uvm-start --make-base`, its kernel and other files in boot/, started by the arm64 uvm-start.
    public static let arm64Direct = "arm64-direct"
    public static let apfsOpenCore = "apfs-opencore"

    public init(kind: String = BaseImage.appleRecovery, sha256: String, size: UInt64, osVersion: String? = nil,
                osBuild: String? = nil, boardID: String? = nil, recipe: String, layout: String? = nil,
                files: String? = nil, changed: [String]? = nil, secure: Bool? = nil,
                selection: String? = nil, kernel: String? = nil) {
        self.selection = selection
        self.kernel = kernel
        self.secure = secure
        self.layout = layout
        self.files = files
        self.changed = changed
        self.kind = kind
        self.sha256 = sha256
        self.size = size
        self.osVersion = osVersion
        self.osBuild = osBuild
        self.boardID = boardID
        self.recipe = recipe
    }

    /// "apple-recovery:15.8.3@sha256:HEX".
    public var reference: String {
        "\(kind)\(osVersion.map { ":" + $0 } ?? "")@sha256:\(sha256)"
    }
}

public struct DiskSpec: Codable, Equatable, Sendable {
    public var name: String
    public var size: UInt64
    public var readOnly: Bool
    /// Each start gets a fresh clone of the disk, attached read-write and thrown away with the VM; the image's copy
    /// never changes.
    public var ephemeral: Bool?

    public init(name: String, size: UInt64, readOnly: Bool = false, ephemeral: Bool? = nil) {
        self.name = name
        self.size = size
        self.readOnly = readOnly
        self.ephemeral = ephemeral
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        size = try c.decodeIfPresent(UInt64.self, forKey: .size) ?? 0
        readOnly = try c.decodeIfPresent(Bool.self, forKey: .readOnly) ?? false
        ephemeral = try c.decodeIfPresent(Bool.self, forKey: .ephemeral)
    }
}

/// CPU architecture names as OCI uses them: "arm64" (Apple silicon) and "amd64" (Intel).
public enum Arch {
    public static let arm64 = "arm64"
    public static let amd64 = "amd64"

    public static var host: String {
        #if arch(arm64)
        return arm64
        #else
        return amd64
        #endif
    }

    public static func normalize(_ name: String) -> String {
        switch name.lowercased() {
        case "x86_64", "amd64", "intel": return amd64
        case "arm64", "aarch64", "apple": return arm64
        default: return name.lowercased()
        }
    }
}

public enum JSON {
    public static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    public static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    public static func write<T: Encodable>(_ value: T, to url: URL) throws {
        let data = try encoder().encode(value)
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString.prefix(6))")
        try data.write(to: tmp)
        // rename(2) replaces atomically, so readers never see a partial file.
        guard rename(tmp.path, url.path) == 0 else {
            try? FileManager.default.removeItem(at: tmp)
            throw UVMError("cannot write \(url.path): \(String(cString: strerror(errno)))")
        }
    }

    public static func read<T: Decodable>(_ type: T.Type, from url: URL) throws -> T {
        try decoder().decode(type, from: Data(contentsOf: url))
    }
}
