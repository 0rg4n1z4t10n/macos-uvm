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
    }

    enum CodingKeys: String, CodingKey {
        case version, os, arch, hardwareModel, machineIdentifier, cpuCount, memorySize, diskSize,
             macAddress, display, defaultUser, agent, osVersion, osBuild, labels, created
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
    }

    /// A locally administered, unicast MAC address in the range Apple uses for VMs.
    public static func randomMACAddress() -> String {
        var bytes = (0..<6).map { _ in UInt8.random(in: 0...255) }
        bytes[0] = (bytes[0] | 0x02) & 0xFE
        return bytes.map { String(format: "%02x", $0) }.joined(separator: ":")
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
