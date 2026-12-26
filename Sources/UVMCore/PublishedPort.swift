import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// A TCP port of the guest that is reached at an address of the host, as docker's `-p` writes it.
public struct PublishedPort: Codable, Equatable, Sendable, CustomStringConvertible {
    public static let localhost = "127.0.0.1"

    public var address: String
    /// 0: any free port, chosen when the VM starts.
    public var hostPort: UInt16
    public var guestPort: UInt16

    public init(address: String = PublishedPort.localhost, hostPort: UInt16, guestPort: UInt16) {
        self.address = address
        self.hostPort = hostPort
        self.guestPort = guestPort
    }

    /// Where the host listens, with an IPv6 address in brackets.
    public var hostAddress: String { "\(address.contains(":") ? "[\(address)]" : address):\(hostPort)" }

    /// What parse, uvm-start's PORTS and `uvm-vmm-core -p` take.
    public var description: String { "\(hostAddress):\(guestPort)" }

    /// Parses [IP:][HOST_PORT:]GUEST_PORT[/tcp]; a range FIRST-LAST on both sides publishes each port of it.
    public static func parse(_ text: String) throws -> [PublishedPort] {
        func bad(_ why: String) -> UVMError { UVMError.usage("cannot publish '\(text)': \(why)") }
        var spec = Substring(text)
        if let slash = spec.lastIndex(of: "/") {
            guard spec[spec.index(after: slash)...].lowercased() == "tcp" else { throw bad("only TCP ports can be published") }
            spec = spec[..<slash]
        }
        var address = localhost
        if spec.hasPrefix("[") {
            guard let end = spec.firstIndex(of: "]"), spec[end...].hasPrefix("]:") else {
                throw bad("expected [IPv6 address]:HOST_PORT:GUEST_PORT")
            }
            address = String(spec[spec.index(after: spec.startIndex)..<end])
            var a = in6_addr()
            guard inet_pton(AF_INET6, address, &a) == 1 else { throw bad("\(address) is not an IPv6 address") }
            spec = spec[spec.index(end, offsetBy: 2)...]
            guard spec.contains(":") else { throw bad("expected [IPv6 address]:HOST_PORT:GUEST_PORT") }
        }
        var parts = spec.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count == 3, !text.hasPrefix("[") {
            address = String(parts.removeFirst())
            var a = in_addr()
            guard inet_pton(AF_INET, address, &a) == 1 else { throw bad("'\(address)' is not an IP address of this Mac") }
        }
        guard parts.count <= 2, let last = parts.last else { throw bad("expected [IP:][HOST_PORT:]GUEST_PORT[/tcp]") }

        func range(_ text: Substring, from least: UInt16) throws -> ClosedRange<UInt16> {
            let ends = text.split(separator: "-", omittingEmptySubsequences: false).map { end -> UInt16? in
                end.allSatisfy { $0.isASCII && $0.isNumber } ? UInt16(end) : nil
            }
            guard ends.count <= 2, let first = ends.first ?? nil, let last = ends.last ?? nil, first >= least, first <= last else {
                throw bad("'\(text)' is not a port from \(least) to 65535")
            }
            return first...last
        }
        let guest = try range(last, from: 1)
        guard parts.count == 2, !parts[0].isEmpty else {
            return guest.map { PublishedPort(address: address, hostPort: 0, guestPort: $0) }
        }
        let host = try range(parts[0], from: 0)
        guard host.count == guest.count, host.count == 1 || host.lowerBound > 0 else {
            throw bad("the ranges of host and guest ports differ in length")
        }
        return zip(host, guest).map { PublishedPort(address: address, hostPort: $0, guestPort: $1) }
    }

    /// The ports of `requested` that the backend's answer lacks: each needs one of its own, with the same host port unless 0.
    public static func unpublished(_ requested: [PublishedPort], in published: [PublishedPort]) -> [PublishedPort] {
        var left = published
        return requested.sorted { $0.hostPort != 0 && $1.hostPort == 0 }.filter { want in
            guard let i = left.firstIndex(where: { $0.guestPort == want.guestPort && (want.hostPort == 0 || $0.hostPort == want.hostPort) })
            else { return true }
            left.remove(at: i)
            return false
        }
    }
}

/// `ports:` and `volumes:` of the uvm.yaml an image was built from. They name this Mac's ports and folders, so they are
/// kept in the local image (image.json) and never pushed: an image from a registry opens no port and shares no folder.
public struct RunDefaults: Codable, Equatable, Sendable {
    public var ports: [PublishedPort]
    public var shares: [Share]

    public init(ports: [PublishedPort] = [], shares: [Share] = []) {
        self.ports = ports
        self.shares = shares
    }

    public var isEmpty: Bool { ports.isEmpty && shares.isEmpty }

    /// The defaults with the command line's options in place of those for the same guest port or guest folder.
    public func merged(ports more: [PublishedPort], shares moreShares: [Share]) -> RunDefaults {
        RunDefaults(ports: ports.filter { p in !more.contains { $0.guestPort == p.guestPort } } + more,
                    shares: shares.filter { s in !moreShares.contains { $0.tag == s.tag } } + moreShares)
    }
}
