import Darwin
import FoundationEssentials

public struct ObjCBool: ExpressibleByBooleanLiteral, Sendable {
    public var boolValue: Bool
    public init(_ value: Bool) { boolValue = value }
    public init(booleanLiteral value: Bool) { boolValue = value }
}

public struct URLResourceKey: Hashable, Sendable {
    let name: String
    public static let contentModificationDateKey = URLResourceKey(name: "date")
    public static let isRegularFileKey = URLResourceKey(name: "regular")
    public static let isDirectoryKey = URLResourceKey(name: "folder")
    public static let fileSizeKey = URLResourceKey(name: "size")
}

public struct URLResourceValues: Sendable {
    public let contentModificationDate: Date?, isRegularFile: Bool?, isDirectory: Bool?, fileSize: Int?
}

extension URL {
    public func resourceValues(forKeys keys: Set<URLResourceKey>) throws -> URLResourceValues {
        var facts = stat()
        guard lstat(path, &facts) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let date = Date(timeIntervalSince1970: Double(facts.st_mtimespec.tv_sec) + Double(facts.st_mtimespec.tv_nsec) / 1e9)
        return URLResourceValues(contentModificationDate: date, isRegularFile: facts.st_mode & S_IFMT == S_IFREG, isDirectory: facts.st_mode & S_IFMT == S_IFDIR, fileSize: Int(facts.st_size))
    }
}

open class FileManager: FoundationEssentials.FileManager, @unchecked Sendable {
    private static let one = FileManager()
    open override class var `default`: FileManager { one }

    public final class DirectoryEnumerator: Sequence, IteratorProtocol {
        public func next() -> Any? { nextObject() }
        private var folders: [(URL, [String])]
        init(_ url: URL) { folders = [(url, Self.names(url))] }
        private static func names(_ url: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted(by: >) }

        public func nextObject() -> Any? {
            while let (folder, names) = folders.last {
                guard let name = names.last else { folders.removeLast(); continue }
                folders[folders.count - 1].1.removeLast()
                let url = folder.appendingPathComponent(name)
                if (try? url.resourceValues(forKeys: []))?.isDirectory == true { folders.append((url, Self.names(url))) }
                return url
            }
            return nil
        }
    }

    public func contentsOfDirectory(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?) throws -> [URL] {
        try contentsOfDirectory(atPath: url.path).map { url.appendingPathComponent($0) }
    }

    public func enumerator(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?) -> DirectoryEnumerator? { DirectoryEnumerator(url) }
    public func subpaths(atPath path: String) -> [String]? { try? subpathsOfDirectory(atPath: path) }

    open override func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any] {
        var found = try super.attributesOfItem(atPath: path)
        var facts = stat()
        if lstat(path, &facts) == 0 {
            found[.size] = NSNumber(value: Int64(facts.st_size))
            found[.posixPermissions] = NSNumber(value: Int(facts.st_mode & 0o7777))
        }
        return found
    }

    public func fileExists(atPath path: String, isDirectory: UnsafeMutablePointer<ObjCBool>?) -> Bool {
        var facts = stat()
        guard stat(path, &facts) == 0 else { return false }
        isDirectory?.pointee = ObjCBool(facts.st_mode & S_IFMT == S_IFDIR)
        return true
    }
}

public final class Bundle: Sendable {
    public static let main = Bundle()
    public var executableURL: URL? {
        var size: UInt32 = 0
        _NSGetExecutablePath(nil, &size)
        var path = [CChar](repeating: 0, count: Int(size))
        return _NSGetExecutablePath(&path, &size) == 0 ? URL(fileURLWithPath: String(cString: path)) : nil
    }
    public var executablePath: String? { executableURL?.path }
}

public final class FileHandle: @unchecked Sendable {
    public let fileDescriptor: Int32
    private let closes: Bool, lock = NSLock()
    private var open = true

    public init(fileDescriptor: Int32, closeOnDealloc: Bool = false) { (self.fileDescriptor, closes) = (fileDescriptor, closeOnDealloc) }
    deinit { if closes { try? close() } }

    private convenience init(_ path: String, _ flags: Int32) throws {
        let fd = Darwin.open(path, flags | O_CLOEXEC)
        guard fd >= 0 else { throw FileHandle.failure() }
        self.init(fileDescriptor: fd, closeOnDealloc: true)
    }
    public convenience init(forReadingFrom url: URL) throws { try self.init(url.path, O_RDONLY) }
    public convenience init(forWritingTo url: URL) throws { try self.init(url.path, O_WRONLY) }
    public convenience init(forUpdating url: URL) throws { try self.init(url.path, O_RDWR) }
    public convenience init?(forReadingAtPath path: String) { try? self.init(path, O_RDONLY) }
    public convenience init?(forWritingAtPath path: String) { try? self.init(path, O_WRONLY) }
    public convenience init?(forUpdatingAtPath path: String) { try? self.init(path, O_RDWR) }

    public static let standardInput = FileHandle(fileDescriptor: 0)
    public static let standardOutput = FileHandle(fileDescriptor: 1)
    public static let standardError = FileHandle(fileDescriptor: 2)
    public static let nullDevice = FileHandle(fileDescriptor: Darwin.open("/dev/null", O_RDWR | O_CLOEXEC))

    static func failure() -> Error { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

    private func part(_ count: Int) throws -> Data {
        var data = Data(count: count)
        while true {
            let got = data.withUnsafeMutableBytes { Darwin.read(fileDescriptor, $0.baseAddress, count) }
            if got < 0 && errno == EINTR { continue }
            guard got >= 0 else { throw FileHandle.failure() }
            return data.prefix(got)
        }
    }

    public func read(upToCount count: Int) throws -> Data? {
        var data = Data()
        while data.count < count {
            let more = try part(min(count - data.count, 1 << 24))
            if more.isEmpty { break }
            if data.isEmpty && more.count == count { return Data(more) }
            data.append(more)
        }
        return data.isEmpty ? nil : data
    }
    public func readToEnd() throws -> Data? {
        var data = Data()
        while case let more = try part(1 << 16), !more.isEmpty { data.append(more) }
        return data.isEmpty ? nil : data
    }
    public func readData(ofLength count: Int) -> Data { (try? read(upToCount: count)) ?? Data() }
    public func readDataToEndOfFile() -> Data { (try? readToEnd()) ?? Data() }
    public var availableData: Data { (try? part(1 << 16)).map { Data($0) } ?? Data() }

    public func write<D: DataProtocol>(contentsOf data: D) throws {
        for region in data.regions {
            try region.withUnsafeBytes { bytes in
                var rest = bytes[...]
                while !rest.isEmpty {
                    let sent = Darwin.write(fileDescriptor, UnsafeRawBufferPointer(rebasing: rest).baseAddress, min(rest.count, 1 << 30))
                    if sent < 0 && errno == EINTR { continue }
                    guard sent >= 0 else { throw FileHandle.failure() }
                    rest = rest.dropFirst(sent)
                }
            }
        }
    }
    public func write(_ data: Data) { try? write(contentsOf: data) }

    private func place(_ offset: Int64, _ from: Int32) throws -> UInt64 {
        let at = lseek(fileDescriptor, offset, from)
        guard at >= 0 else { throw FileHandle.failure() }
        return UInt64(at)
    }
    public func offset() throws -> UInt64 { try place(0, SEEK_CUR) }
    @discardableResult public func seekToEnd() throws -> UInt64 { try place(0, SEEK_END) }
    @discardableResult public func seekToEndOfFile() -> UInt64 { (try? seekToEnd()) ?? 0 }
    public func seek(toOffset offset: UInt64) throws { _ = try place(Int64(offset), SEEK_SET) }
    public func seek(toFileOffset offset: UInt64) { try? seek(toOffset: offset) }
    public func truncate(atOffset offset: UInt64) throws {
        guard ftruncate(fileDescriptor, off_t(offset)) == 0 else { throw FileHandle.failure() }
        try seek(toOffset: offset)
    }
    public func synchronize() throws { guard fsync(fileDescriptor) == 0 else { throw FileHandle.failure() } }

    public func close() throws {
        guard lock.withLock({ defer { open = false }; return open }) else { return }
        guard Darwin.close(fileDescriptor) == 0 else { throw FileHandle.failure() }
    }
    public func closeFile() { try? close() }
}

public final class Pipe: Sendable {
    public let fileHandleForReading, fileHandleForWriting: FileHandle
    public init() {
        var ends: [Int32] = [-1, -1]
        pipe(&ends)
        for end in ends { _ = fcntl(end, F_SETFD, FD_CLOEXEC) }
        fileHandleForReading = FileHandle(fileDescriptor: ends[0], closeOnDealloc: true)
        fileHandleForWriting = FileHandle(fileDescriptor: ends[1], closeOnDealloc: true)
    }
}

public final class Process: @unchecked Sendable {
    public enum TerminationReason: Int, Sendable { case exit = 1, uncaughtSignal = 2 }

    public var executableURL: URL?, arguments: [String]?, environment: [String: String]?, currentDirectoryURL: URL?
    public var standardInput: Any?, standardOutput: Any?, standardError: Any?
    public var terminationHandler: (@Sendable (Process) -> Void)?
    public private(set) var processIdentifier: Int32 = 0
    private let changed = NSCondition()
    private var status: Int32?

    public init() {}

    public static func run(_ url: URL, arguments: [String], terminationHandler: (@Sendable (Process) -> Void)? = nil) throws -> Process {
        let process = Process()
        (process.executableURL, process.arguments, process.terminationHandler) = (url, arguments, terminationHandler)
        try process.run()
        return process
    }

    public func run() throws {
        guard let path = executableURL?.path else { throw POSIXError(.ENOENT) }
        var actions: posix_spawn_file_actions_t?, settings: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&settings)
        defer {
            posix_spawn_file_actions_destroy(&actions)
            posix_spawnattr_destroy(&settings)
        }
        var given: [FileHandle] = []
        for (number, wanted, writes) in [(Int32(0), standardInput, false), (1, standardOutput, true), (2, standardError, true)] {
            let handle: FileHandle?
            if let pipe = wanted as? Pipe {
                handle = writes ? pipe.fileHandleForWriting : pipe.fileHandleForReading
                given.append(handle!)
            } else { handle = wanted as? FileHandle }
            let from = handle?.fileDescriptor ?? number
            posix_spawn_file_actions_adddup2(&actions, from, number)
        }
        if let folder = currentDirectoryURL { posix_spawn_file_actions_addchdir_np(&actions, folder.path) }
        var none = sigset_t(), all = sigset_t()
        sigemptyset(&none)
        sigfillset(&all)
        posix_spawnattr_setsigmask(&settings, &none)
        posix_spawnattr_setsigdefault(&settings, &all)
        posix_spawnattr_setflags(&settings, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))

        var words = ([path] + (arguments ?? [])).map { strdup($0) } + [nil]
        var names = (environment ?? ProcessInfo.processInfo.environment).map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (words + names).forEach { free($0) } }
        let failed = posix_spawn(&processIdentifier, path, &actions, &settings, &words, &names)
        guard failed == 0 else { throw POSIXError(POSIXErrorCode(rawValue: failed) ?? .EIO) }
        given.forEach { $0.closeFile() }
        Thread.detachNewThread { [self] in
            var status: Int32 = 0
            while waitpid(processIdentifier, &status, 0) < 0 && errno == EINTR {}
            changed.withLock { self.status = status; changed.broadcast() }
            terminationHandler?(self)
        }
    }

    public var isRunning: Bool { changed.withLock { processIdentifier != 0 && status == nil } }
    public func waitUntilExit() { changed.withLock { while status == nil { changed.wait() } } }
    public var terminationStatus: Int32 {
        let status = changed.withLock { self.status } ?? 0
        return status & 0x7f == 0 ? status >> 8 & 0xff : status & 0x7f
    }
    public var terminationReason: TerminationReason { (changed.withLock { status } ?? 0) & 0x7f == 0 ? .exit : .uncaughtSignal }
    public func terminate() { if isRunning { kill(processIdentifier, SIGTERM) } }
    public func interrupt() { if isRunning { kill(processIdentifier, SIGINT) } }
}
