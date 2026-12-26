import Foundation

/// Shared folders on the macOS recovery base are virtio-fs devices that uvm mounts through the guest's agent. That agent has
/// to know "connect" and "refresh" (docs/spec/agent-protocol.md), and the base has to have `uvm-init writable`, which makes a
/// folder anywhere in the guest ("writable"), and `uvm-init share`, which makes the folders and mounts them in one go ("share");
/// a base made before it did is made again.
public enum BaseAgent {
    /// Beside a base's disk, and in an image's boot/: the features of the agent built into that disk, on one line.
    public static let markerName = "agent-features"
    public static let sharesNeed = ["connect", "refresh", "writable", "share"]
    public static let initCommand = "/usr/local/uvm/uvm-init"

    /// The features the agent lists in its answer to ping, read from its source (vmm/guest/agent.c).
    public static func features(agentSource: String) -> [String] {
        guard let start = agentSource.range(of: "\\\"features\\\":[") else { return [] }
        let rest = agentSource[start.upperBound...]
        guard let end = rest.firstIndex(of: "]") else { return [] }
        let pieces = rest[..<end].components(separatedBy: "\\\"")
        return pieces.indices.filter { $0 % 2 == 1 }.map { pieces[$0] }.filter { name in
            !name.isEmpty && name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
        }
    }

    public static func marker(_ features: [String]) -> String { features.joined(separator: " ") + "\n" }

    public static func features(marker: String?) -> Set<String> {
        Set((marker ?? "").split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))
    }

    /// What the agent of an image's base lacks for these shares; empty when nothing has to be done.
    public static func missing(for shares: [Share], layout: String?, marker: String?) -> [String] {
        guard !shares.isEmpty, layout == BaseImage.hfsKCBoot else { return [] }
        let have = features(marker: marker)
        return sharesNeed.filter { !have.contains($0) }
    }

    public static func remakeNotice(missing: [String]) -> String {
        "uvm: this image's base predates shared folders (its agent lacks \(list(missing))): making the base again"
    }

    public static func toolsTooOld(missing: [String]) -> String {
        "the base tools installed with uvm make an agent without \(list(missing)), which shared folders need; reinstall macos-uvm"
    }

    static func list(_ names: [String]) -> String {
        names.count < 2 ? names.joined() : names.dropLast().joined(separator: ", ") + " and " + names.last!
    }
}

extension Share {
    /// Where uvm mounts a folder in a guest on the macOS recovery base: the folder asked for, or /Volumes/TAG for a tag.
    public var recoveryBaseMountPoint: String { guestPath ?? "/Volumes/\(tag)" }

    /// Why a folder couldn't be mounted, from what the guest's mount command printed.
    public static func mountFailure(_ shares: [Share], output: String) -> String {
        let places = BaseAgent.list(shares.map { "\($0.hostPath)\(shares.count > 1 ? " at \($0.guestPath ?? $0.tag)" : "")" })
        let reason = output.trimmingCharacters(in: .whitespacesAndNewlines)
        let said = reason.isEmpty ? "the guest's mount failed" : reason
        return shares.count == 1 ? "\(places) can't be shared at \(shares[0].guestPath ?? shares[0].tag): \(said)" : "\(places) can't be shared: \(said)"
    }
}
