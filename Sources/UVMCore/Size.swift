import Foundation

/// Parses and formats byte sizes. "8G", "8GiB" and "8g" are binary (GiB);
/// "8GB" is decimal. A bare number is bytes.
public enum ByteSize {
    public static func parse(_ text: String) throws -> UInt64 {
        let s = text.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { throw UVMError.usage("empty size") }
        var digits = ""
        var idx = s.startIndex
        while idx < s.endIndex, s[idx].isNumber || s[idx] == "." {
            digits.append(s[idx])
            idx = s.index(after: idx)
        }
        let unit = s[idx...].trimmingCharacters(in: .whitespaces).lowercased()
        guard let value = Double(digits) else { throw UVMError.usage("invalid size: \(text)") }
        let multiplier: Double
        switch unit {
        case "", "b": multiplier = 1
        case "k", "ki", "kib": multiplier = 1024
        case "m", "mi", "mib": multiplier = pow(1024, 2)
        case "g", "gi", "gib": multiplier = pow(1024, 3)
        case "t", "ti", "tib": multiplier = pow(1024, 4)
        case "kb": multiplier = 1e3
        case "mb": multiplier = 1e6
        case "gb": multiplier = 1e9
        case "tb": multiplier = 1e12
        default: throw UVMError.usage("invalid size unit in \(text)")
        }
        return UInt64(value * multiplier)
    }

    public static func format(_ bytes: UInt64) -> String {
        let units = ["B", "KiB", "MiB", "GiB", "TiB"]
        var value = Double(bytes)
        var unit = 0
        while value >= 1024, unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        if unit == 0 { return "\(bytes) B" }
        if value == value.rounded() { return "\(Int(value)) \(units[unit])" }
        return String(format: "%.1f", value) + " " + units[unit]
    }
}
