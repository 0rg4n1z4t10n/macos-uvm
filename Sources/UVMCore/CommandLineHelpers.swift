import Foundation

/// docker's --env-file: KEY=VALUE per line, `#` comments and blank lines skipped, a bare KEY takes the host's value
/// (and is left out when the host has none). Values are taken as written, quotes included.
public enum EnvFile {
    public static func parse(_ text: String, host: [String: String] = ProcessInfo.processInfo.environment) throws -> [(String, String)] {
        var out: [(String, String)] = []
        for (n, raw) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            let line = Substring(raw)
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let key: Substring
            let value: String?
            if let eq = trimmed.firstIndex(of: "=") {
                key = trimmed[..<eq]
                value = String(trimmed[trimmed.index(after: eq)...])
            } else {
                key = trimmed.reversed().drop { $0 == " " || $0 == "\t" }.reversed().reduce(into: Substring()) { $0.append($1) }
                value = host[String(key)]
            }
            guard !key.isEmpty, !key.contains(where: { $0 == " " || $0 == "\t" }) else {
                throw UVMError.usage("env file line \(n + 1): expected KEY=VALUE or KEY")
            }
            if let value { out.append((String(key), value)) }
        }
        return out
    }

    public static func load(_ path: String) throws -> [(String, String)] {
        guard let data = FileManager.default.contents(atPath: path) else { throw UVMError.notFound("env file \(path)") }
        return try parse(String(decoding: data, as: UTF8.self))
    }
}

public enum LogTail {
    /// The last `lines` lines of `data` (all of it when `lines` is nil); a last line without a newline counts.
    public static func last(_ data: Data, lines: Int?) -> Data {
        guard let lines else { return data }
        guard lines > 0 else { return Data() }
        let bytes = [UInt8](data)
        var end = bytes.count
        if end > 0, bytes[end - 1] == 0x0A { end -= 1 }
        var found = 0
        var i = end
        while i > 0 {
            if bytes[i - 1] == 0x0A {
                found += 1
                if found == lines { return Data(bytes[i...]) }
            }
            i -= 1
        }
        return data
    }

    /// docker's --tail: "all" or a number.
    public static func parseCount(_ text: String) throws -> Int? {
        if text == "all" { return nil }
        guard let n = Int(text), n >= 0 else { throw UVMError.usage("--tail takes a number or all") }
        return n
    }
}
