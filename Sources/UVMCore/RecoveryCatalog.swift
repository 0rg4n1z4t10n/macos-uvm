import Foundation

/// The macOS versions that `from: recovery:VERSION` can name: for each, where Apple serves it and the SHA-256 of its
/// recovery system. RecoveryCatalogTable.swift has the list; docs/uvm-direct-boot.md says how it is made.
public enum RecoveryCatalog {
    public struct Entry: Equatable, Sendable {
        public var version: String
        public var build: String
        /// Of BaseSystem.dmg.
        public var sha256: String
        public var size: UInt64
        /// Apple's whole update, a zip that holds the recovery system; nil for one that the user added.
        public var update: URL?

        public init(version: String, build: String, sha256: String, size: UInt64, update: URL?) {
            self.version = version
            self.build = build
            self.sha256 = sha256
            self.size = size
            self.update = update
        }

        public var name: String { "\(version) (\(build))" }
    }

    /// What a manifest asks for.
    public enum Request: Equatable, Sendable {
        /// "15": the newest 15.
        case newest(String)
        /// "15.0", which is not 15.0.1.
        case exact(String)
        /// "24A335".
        case build(String)

        public init(_ text: String) throws {
            if text.range(of: "^[0-9]+[A-Z][0-9]+[a-z]?$", options: .regularExpression) != nil {
                self = .build(text)
            } else if text.range(of: "^[0-9]+(\\.[0-9]+){0,2}$", options: .regularExpression) != nil {
                self = AppleRecovery.majorVersion(text) == text ? .newest(text) : .exact(text)
            } else {
                throw UVMError.usage("recovery:\(text): expected a macOS version (15 for the newest 15, or 15.0) or a build (24A335)")
            }
        }

        /// The major version it lies in: "15", "10.13".
        public var major: String {
            switch self {
            case let .newest(version), let .exact(version): return AppleRecovery.majorVersion(version)
            case let .build(build):
                let kernel = Int(build.prefix { $0.isNumber }) ?? 0
                return kernel < 20 ? "10.\(max(kernel - 4, 0))" : "\(kernel < 25 ? kernel - 9 : kernel + 1)"
            }
        }

        /// Whether a macOS of this version and build is what was asked for.
        public func fits(version: String?, build: String?) -> Bool {
            switch self {
            case let .newest(major): return version.map(AppleRecovery.majorVersion) == major
            case let .exact(wanted): return version.map { RecoveryCatalog.numbers($0) } == RecoveryCatalog.numbers(wanted)
            case let .build(wanted): return build == wanted
            }
        }
    }

    /// Newest first.
    public static let entries: [Entry] = parse(table)

    static func parse(_ table: String) -> [Entry] {
        table.split(separator: "\n").map { line in
            let f = line.split(separator: " ").map(String.init)
            return Entry(version: f[0], build: f[1], sha256: f[3], size: UInt64(f[2])!, update: URL(string: "https://updates.cdn-apple.com/" + f[4])!)
        }.sorted { isOlder($1, $0) }
    }

    public static func entry(sha256: String) -> Entry? { entries.first { $0.sha256 == sha256 } }

    /// The list with what the user added.
    public static func entries(with added: AddedRecoveries) -> [Entry] {
        let own = added.entries.filter { entry(sha256: $0.sha256) == nil }
        return own.isEmpty ? entries : (entries + own).sorted { isOlder($1, $0) }
    }

    /// The newest build that fits; the error names the nearest versions there are.
    public static func find(_ request: Request, in entries: [Entry] = entries) throws -> Entry {
        if let found = entries.first(where: { request.fits(version: $0.version, build: $0.build) }) { return found }
        let majors = entries.map { AppleRecovery.majorVersion($0.version) }
        let same = entries.filter { AppleRecovery.majorVersion($0.version) == request.major }
        guard !same.isEmpty else {
            let old = request.major.hasPrefix("10.") ? "; 10.15 and older aren't bases for uvm yet" : ""
            throw missing(request, "uvm can fetch macOS \(majors.last ?? "?") to \(majors.first ?? "?") from Apple\(old)")
        }
        let older = same.filter { isOlder($0, request) }.prefix(2).reversed()
        let newer = same.filter { !isOlder($0, request) }.suffix(2).reversed()
        throw missing(request, "the nearest that uvm can fetch from Apple: " + (Array(older) + Array(newer)).map(\.name).joined(separator: ", ")
            + "; `recovery:\(request.major)` is the newest, \(same[0].name)")
    }

    private static func missing(_ request: Request, _ choices: String) -> UVMError {
        let what: String
        switch request {
        case let .newest(text), let .exact(text): what = text
        case let .build(text): what = "build " + text
        }
        return UVMError("uvm knows no download of macOS \(what); \(choices). With its installer at hand: uvm recovery add \"Install macOS ….app\"",
                        code: .notFound, tag: "macos-version")
    }

    /// "15.0" and "15.0.0" are the same version.
    static func numbers(_ version: String) -> [Int] {
        let parts = version.split(separator: ".").map { Int($0) ?? 0 }
        return parts + Array(repeating: 0, count: max(0, 3 - parts.count))
    }

    /// "24A335" as 24, "A", 335.
    static func parts(ofBuild build: String) -> (Int, String, Int) {
        let kernel = build.prefix { $0.isNumber }, rest = build.dropFirst(kernel.count)
        return (Int(kernel) ?? 0, String(rest.prefix(1)), Int(rest.dropFirst().prefix { $0.isNumber }) ?? 0)
    }

    static func isOlder(_ a: Entry, _ b: Entry) -> Bool {
        a.version == b.version ? parts(ofBuild: a.build) < parts(ofBuild: b.build)
            : numbers(a.version).lexicographicallyPrecedes(numbers(b.version))
    }

    private static func isOlder(_ entry: Entry, _ request: Request) -> Bool {
        switch request {
        case .newest: return true
        case let .exact(version): return numbers(entry.version).lexicographicallyPrecedes(numbers(version))
        case let .build(build): return parts(ofBuild: entry.build) < parts(ofBuild: build)
        }
    }
}
