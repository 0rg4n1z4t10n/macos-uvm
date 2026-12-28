import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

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

/// /tmp/uvm-UID: the VMs' run folders and sockets that need a short path. Others can make things in /tmp, so the folder is
/// used only when it is a real folder of this user's that nobody else can open.
public enum RunFolder {
    /// UVM_RUN_DIR moves it, for a sandbox that can't write /tmp; keep it short, since socket paths are limited to 104 bytes.
    public static var path: String { ProcessInfo.processInfo.environment["UVM_RUN_DIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp/uvm-\(getuid())" }

    @discardableResult
    public static func ensure(_ path: String = RunFolder.path, uid: uid_t = getuid()) throws -> URL {
        if mkdir(path, 0o700) != 0 && errno != EEXIST {
            throw UVMError("can't make \(path): \(String(cString: strerror(errno)))")
        }
        var st = stat()
        guard lstat(path, &st) == 0 else { throw UVMError("can't read \(path): \(String(cString: strerror(errno)))") }
        let fix = "uvm keeps its VMs' sockets there; remove it, and uvm makes it again"
        guard st.st_mode & S_IFMT == S_IFDIR else {
            throw UVMError("\(path) is \(st.st_mode & S_IFMT == S_IFLNK ? "a symbolic link" : "not a folder"), which uvm doesn't follow: \(fix)", tag: "unsafe-run-folder")
        }
        guard st.st_uid == uid else {
            throw UVMError("\(path) belongs to user \(st.st_uid), not to you (\(uid)): \(fix)", tag: "unsafe-run-folder")
        }
        guard st.st_mode & 0o077 == 0 else {
            throw UVMError("\(path) can be opened by others (mode \(String(st.st_mode & 0o777, radix: 8))): \(fix), or chmod 700 it", tag: "unsafe-run-folder")
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
}
