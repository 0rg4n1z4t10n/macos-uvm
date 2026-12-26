import Foundation

/// Where macos-uvm keeps its state. Everything lives in one app-specific
/// directory: ~/Library/Application Support/macos-uvm by default, or $UVM_HOME.
public struct UVMPaths: Sendable {
    public let home: URL

    public init(home: URL? = nil) {
        if let home {
            self.home = home
        } else if let env = ProcessInfo.processInfo.environment["UVM_HOME"], !env.isEmpty {
            self.home = URL(fileURLWithPath: (env as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            #if os(macOS)
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            #else
            let base = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".local/share")
            #endif
            self.home = base.appendingPathComponent("macos-uvm", isDirectory: true)
        }
    }

    public var images: URL { home.appendingPathComponent("images", isDirectory: true) }
    public var instances: URL { home.appendingPathComponent("instances", isDirectory: true) }
    public var cache: URL { home.appendingPathComponent("cache", isDirectory: true) }
    public var ipswCache: URL { cache.appendingPathComponent("ipsw", isDirectory: true) }
    public var tmp: URL { home.appendingPathComponent("tmp", isDirectory: true) }
    public var credentials: URL { home.appendingPathComponent("credentials.json") }

    public func ensure() throws {
        for dir in [home, images, instances, cache, ipswCache, tmp] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    /// A fresh temporary directory inside the store (same volume, so renames and clones work).
    public func makeTemporaryDirectory(prefix: String) throws -> URL {
        try ensure()
        let dir = tmp.appendingPathComponent("\(prefix)-\(UUID().uuidString.prefix(8).lowercased())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

/// This program's own file, also when it was started by name through $PATH.
public enum Executable {
    public static var url: URL {
        if let url = Bundle.main.executableURL { return url.resolvingSymlinksInPath() }
        return URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    }
}
