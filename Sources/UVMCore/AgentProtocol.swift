import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Wire protocol between the host and uvm-agent, carried over virtio-vsock.
/// Every frame is: 1 byte type, 4 bytes big-endian payload length, payload.
public enum AgentProtocol {
    public static let port: UInt32 = 7070
    public static let version = 1
    public static let maxFrame = 16 * 1024 * 1024

    public enum FrameType: UInt8, Sendable {
        case request = 1
        case stdin = 2
        case stdinClose = 3
        case stdout = 4
        case stderr = 5
        case exit = 6
        case resize = 7
        case error = 8
        case signal = 9
        case response = 10
    }

    public struct Request: Codable, Equatable, Sendable {
        public enum Operation: String, Codable, Sendable { case ping, exec, shutdown, put, get, connect }
        public var op: Operation
        public var argv: [String]
        public var env: [String: String]
        public var user: String?
        public var cwd: String?
        public var tty: Bool
        public var rows: UInt16
        public var cols: UInt16
        public var path: String?
        public var mode: UInt16?
        /// connect: a TCP port of the guest, and a numeric address (default: its loopback).
        public var port: UInt16?
        public var host: String?

        public init(op: Operation, argv: [String] = [], env: [String: String] = [:], user: String? = nil,
                    cwd: String? = nil, tty: Bool = false, rows: UInt16 = 24, cols: UInt16 = 80,
                    path: String? = nil, mode: UInt16? = nil, port: UInt16? = nil, host: String? = nil) {
            self.port = port
            self.host = host
            self.path = path
            self.mode = mode
            self.op = op
            self.argv = argv
            self.env = env
            self.user = user
            self.cwd = cwd
            self.tty = tty
            self.rows = rows
            self.cols = cols
        }
    }

    public struct PutResult: Codable, Equatable, Sendable {
        public var bytes: UInt64
        public init(bytes: UInt64) { self.bytes = bytes }
    }

    public struct FileInfo: Codable, Equatable, Sendable {
        public var size: UInt64
        public var mode: UInt16
        public init(size: UInt64, mode: UInt16) { self.size = size; self.mode = mode }
    }

    public struct Exit: Codable, Equatable, Sendable {
        public var status: Int32
        public init(status: Int32) { self.status = status }
    }

    public struct Resize: Codable, Equatable, Sendable {
        public var rows: UInt16
        public var cols: UInt16
        public init(rows: UInt16, cols: UInt16) { self.rows = rows; self.cols = cols }
    }

    public struct SignalMessage: Codable, Equatable, Sendable {
        public var signal: Int32
        public init(signal: Int32) { self.signal = signal }
    }

    public struct Info: Codable, Equatable, Sendable {
        public var version: Int
        public var osVersion: String
        public var hostname: String
        /// Guest kernel boot time and agent start time (Unix seconds, guest clock,
        /// which starts from the host's clock), for boot timelines.
        public var kernelBootTime: Double?
        public var agentStartTime: Double?
        /// Operations beyond the first version's, such as "connect".
        public var features: [String]?
        public init(version: Int, osVersion: String, hostname: String,
                    kernelBootTime: Double? = nil, agentStartTime: Double? = nil, features: [String]? = nil) {
            self.features = features
            self.version = version
            self.osVersion = osVersion
            self.hostname = hostname
            self.kernelBootTime = kernelBootTime
            self.agentStartTime = agentStartTime
        }
    }
}

public struct Frame: Equatable, Sendable {
    public var type: AgentProtocol.FrameType
    public var payload: Data

    public init(_ type: AgentProtocol.FrameType, _ payload: Data = Data()) {
        self.type = type
        self.payload = payload
    }

    public static func json<T: Encodable>(_ type: AgentProtocol.FrameType, _ value: T) throws -> Frame {
        Frame(type, try JSONEncoder().encode(value))
    }

    public func decode<T: Decodable>(_ t: T.Type) throws -> T {
        try JSONDecoder().decode(t, from: payload)
    }

    public func encoded() -> Data {
        var d = Data(capacity: 5 + payload.count)
        d.append(type.rawValue)
        var len = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: &len) { d.append(contentsOf: $0) }
        d.append(payload)
        return d
    }

    /// Parses one frame from the start of `buffer`, returning it and the bytes consumed.
    public static func parse(_ buffer: Data) throws -> (Frame, Int)? {
        guard buffer.count >= 5 else { return nil }
        let start = buffer.startIndex
        let len = buffer[start + 1 ..< start + 5].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        guard len <= AgentProtocol.maxFrame else { throw UVMError("agent frame too large (\(len) bytes)") }
        guard buffer.count >= 5 + Int(len) else { return nil }
        guard let type = AgentProtocol.FrameType(rawValue: buffer[start]) else {
            throw UVMError("unknown agent frame type \(buffer[start])")
        }
        let payload = buffer.subdata(in: start + 5 ..< start + 5 + Int(len))
        return (Frame(type, payload), 5 + Int(len))
    }
}

/// Blocking frame reader/writer over a file descriptor. Writes are serialised.
public final class FrameChannel: @unchecked Sendable {
    public let fd: Int32
    private let writeLock = NSLock()
    private var buffer = Data()
    private let ownsFD: Bool

    public init(fd: Int32, ownsFD: Bool = true) {
        self.fd = fd
        self.ownsFD = ownsFD
    }

    deinit { if ownsFD { close(fd) } }

    public func send(_ frame: Frame) throws {
        let data = frame.encoded()
        writeLock.lock()
        defer { writeLock.unlock() }
        try FD.writeAll(fd, data)
    }

    /// Returns nil at end of stream.
    public func receive() throws -> Frame? {
        while true {
            if let (frame, used) = try Frame.parse(buffer) {
                buffer.removeSubrange(buffer.startIndex ..< buffer.startIndex + used)
                return frame
            }
            guard let chunk = try FD.read(fd, max: 256 * 1024) else {
                if buffer.isEmpty { return nil }
                throw UVMError("agent connection closed mid-frame")
            }
            buffer.append(chunk)
        }
    }

    /// Takes the bytes that came behind the last frame, for what isn't framed.
    public func takeBuffered() -> Data {
        defer { buffer = Data() }
        return buffer
    }

    public func shutdownWrite() { _ = shutdown(fd, Int32(SHUT_WR)) }
}

public enum FD {
    public static func writeAll(_ fd: Int32, _ data: Data) throws {
        try data.withUnsafeBytes { raw in
            guard var p = raw.baseAddress else { return }
            var left = raw.count
            while left > 0 {
                let n = write(fd, p, left)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw UVMError("write failed: \(String(cString: strerror(errno)))")
                }
                left -= n
                p += n
            }
        }
    }

    /// Returns nil at EOF.
    public static func read(_ fd: Int32, max: Int) throws -> Data? {
        var data = Data(count: max)
        while true {
            let n = data.withUnsafeMutableBytes { Glue.read(fd, $0.baseAddress!, max) }
            if n < 0 {
                if errno == EINTR { continue }
                if errno == ECONNRESET { return nil }
                throw UVMError("read failed: \(String(cString: strerror(errno)))")
            }
            if n == 0 { return nil }
            data.removeSubrange(n..<max)
            return data
        }
    }

    /// Copies bytes from `from` to `to` until EOF on `from`.
    public static func pump(from: Int32, to: Int32) {
        while let chunk = try? read(from, max: 256 * 1024) {
            if (try? writeAll(to, chunk)) == nil { break }
        }
    }
}

enum Glue {
    static func read(_ fd: Int32, _ p: UnsafeMutableRawPointer, _ n: Int) -> Int {
        #if canImport(Darwin)
        return Darwin.read(fd, p, n)
        #else
        return Glibc.read(fd, p, n)
        #endif
    }
}

/// Unix domain socket helpers (the control socket of a running instance).
public enum UnixSocket {
    static func address(_ path: String) throws -> sockaddr_un {
        var addr = sockaddr_un()
        #if canImport(Darwin)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        #endif
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count < capacity else { throw UVMError("socket path too long: \(path)") }
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for (i, b) in bytes.enumerated() { buf[i] = b }
            buf[bytes.count] = 0
        }
        return addr
    }

    public static func listen(path: String) throws -> Int32 {
        unlink(path)
        #if canImport(Darwin)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        #else
        let fd = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        guard fd >= 0 else { throw UVMError("socket() failed") }
        var addr = try address(path)
        let r = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard r == 0, Glibc_or_Darwin_listen(fd, 16) == 0 else {
            close(fd)
            throw UVMError("cannot listen on \(path): \(String(cString: strerror(errno)))")
        }
        chmod(path, 0o600)
        return fd
    }

    public static func connect(path: String) throws -> Int32 {
        #if canImport(Darwin)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        #else
        let fd = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        guard fd >= 0 else { throw UVMError("socket() failed") }
        var addr = try address(path)
        let r = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Glibc_or_Darwin_connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard r == 0 else {
            close(fd)
            throw UVMError("cannot connect to \(path): \(String(cString: strerror(errno)))")
        }
        return fd
    }
}

@inline(__always) func Glibc_or_Darwin_listen(_ fd: Int32, _ n: Int32) -> Int32 {
    #if canImport(Darwin)
    return Darwin.listen(fd, n)
    #else
    return Glibc.listen(fd, n)
    #endif
}

@inline(__always) func Glibc_or_Darwin_connect(_ fd: Int32, _ a: UnsafePointer<sockaddr>, _ l: socklen_t) -> Int32 {
    #if canImport(Darwin)
    return Darwin.connect(fd, a, l)
    #else
    return Glibc.connect(fd, a, l)
    #endif
}

/// Reads one "\n"-terminated line byte by byte (so nothing after it is consumed).
public func readLine(fd: Int32, limit: Int = 1024) -> String? {
    var bytes: [UInt8] = []
    var c: UInt8 = 0
    while bytes.count < limit {
        let n = Glue.read(fd, &c, 1)
        if n <= 0 { return nil }
        if c == 10 { return String(decoding: bytes, as: UTF8.self) }
        bytes.append(c)
    }
    return nil
}
