import Foundation

/// Looks up guest IP addresses in the macOS DHCP server's lease file
/// (/var/db/dhcpd_leases), which the NAT network of Virtualization.framework uses.
public enum DHCPLeases {
    public static let defaultPath = "/var/db/dhcpd_leases"

    public static func ip(forMAC mac: String, leases text: String) -> String? {
        let wanted = normalize(mac)
        var best: (ip: String, lease: UInt64)?
        var ip: String?
        var hw: String?
        var lease: UInt64 = 0
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line == "{" {
                ip = nil; hw = nil; lease = 0
            } else if line == "}" {
                if let ip, let hw, normalize(hw) == wanted, best == nil || lease >= best!.lease {
                    best = (ip, lease)
                }
            } else if let eq = line.firstIndex(of: "=") {
                let key = line[..<eq]
                let value = String(line[line.index(after: eq)...])
                switch key {
                case "ip_address": ip = value
                case "hw_address": hw = value.split(separator: ",").last.map(String.init)
                case "lease": lease = UInt64(value.dropFirst(2), radix: 16) ?? 0
                default: break
                }
            }
        }
        return best?.ip
    }

    public static func ip(forMAC mac: String, path: String = defaultPath) -> String? {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        return ip(forMAC: mac, leases: text)
    }

    /// dhcpd writes octets without leading zeros ("1:2:3:a:b:c").
    static func normalize(_ mac: String) -> String {
        mac.lowercased().split(separator: ":").map { part -> String in
            let trimmed = part.drop(while: { $0 == "0" })
            return trimmed.isEmpty ? "0" : String(trimmed)
        }.joined(separator: ":")
    }
}
