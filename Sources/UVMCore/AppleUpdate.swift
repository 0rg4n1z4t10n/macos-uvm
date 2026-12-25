import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Compression)
import Compression
#endif
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Reads the recovery system for Intel out of a whole macOS update on Apple's server. The update is a zip of 11 to
/// 18 GB, of which only the recovery system (up to 1.4 GB) and Apple's signed chunk list for it are fetched.
public enum AppleUpdate {
    static let chunklistName = "AssetData/Restore/BaseSystem.chunklist"
    /// macOS 11 has the disk image itself; later versions have a patch to nothing, which holds all of it.
    static let imageName = "AssetData/Restore/BaseSystem.dmg"
    static let patchName = "AssetData/payloadv2/basesystem_patches/x86_64BaseSystem.dmg"
    static let pieceSize: UInt64 = 16 << 20
    static let piecesAtOnce = 4

    /// Puts BaseSystem.dmg and BaseSystem.chunklist into `directory`. The chunk list has to be signed by Apple and
    /// every chunk of the image has to match it.
    public static func download(_ update: URL, to directory: URL,
                                progress: (@Sendable (UInt64, UInt64) -> Void)? = nil) async throws -> URL {
        if update.isFileURL {
            return try await download(from: LocalFile(update), to: directory, modulus: AppleRecovery.appleEFIROMKey, progress: progress)
        }
        let session = AppleRecovery.makeSession()
        defer { session.finishTasksAndInvalidate() }
        return try await download(from: try await WebFile.open(update, session: session), to: directory,
                                  modulus: AppleRecovery.appleEFIROMKey, progress: progress)
    }

    static func download(from source: any RandomAccessSource, to directory: URL, modulus: [UInt8],
                         progress: (@Sendable (UInt64, UInt64) -> Void)? = nil) async throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let zip = try await ZipIndex.read(source)
        let list = try await zip.data(of: chunklistName, in: source)
        let chunklist = try AppleRecovery.Chunklist(data: list)
        try chunklist.verifySignature(modulus: modulus)
        guard let name = [imageName, patchName].first(where: { zip.entries[$0] != nil }), let entry = zip.entries[name] else {
            throw UVMError("Apple's update holds no recovery system for Intel")
        }
        guard [0, 8].contains(entry.method) else { throw ZipIndex.unknown(entry.method, name) }

        let packed = directory.appendingPathComponent("BaseSystem.packed")
        let member = entry.method == 8 ? directory.appendingPathComponent("BaseSystem.member") : packed
        let target = directory.appendingPathComponent("BaseSystem.dmg")
        defer { for file in [packed, member] { try? FileManager.default.removeItem(at: file) } }
        try? FileManager.default.removeItem(at: target)
        try await copy(try await zip.location(of: entry, in: source), of: source, to: packed, progress: progress)
        if entry.method == 8 { try Unpack.inflate(packed, to: member, size: entry.size, crc: entry.crc) }
        if name == patchName {
            try await unpack(patch: member, to: target)
        } else {
            try FileManager.default.moveItem(at: member, to: target)
        }
        do {
            try chunklist.verify(fileAt: target)
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
        try list.write(to: directory.appendingPathComponent("BaseSystem.chunklist"), options: .atomic)
        return target
    }

    static func copy(_ range: Range<UInt64>, of source: any RandomAccessSource, to file: URL,
                     progress: (@Sendable (UInt64, UInt64) -> Void)?) async throws {
        let out = try OutputFile(file)
        let total = range.upperBound - range.lowerBound
        var next = range.lowerBound, done: UInt64 = 0
        try await withThrowingTaskGroup(of: UInt64.self) { group in
            func start() {
                guard next < range.upperBound else { return }
                let piece = next..<min(next + pieceSize, range.upperBound)
                next = piece.upperBound
                group.addTask {
                    let data = try await source.read(piece)
                    try out.write(data, at: piece.lowerBound - range.lowerBound)
                    return UInt64(data.count)
                }
            }
            for _ in 0..<piecesAtOnce { start() }
            while let count = try await group.next() {
                done += count
                progress?(done, total)
                start()
            }
        }
    }

    // MARK: Patch

    struct Piece: Equatable, Sendable {
        var packedAt: UInt64
        var packedSize: UInt64
        var at: UInt64
        var size: UInt64
    }

    /// "BXDIFF50", 8 bytes, the result's size, the control part's size (0: the patch needs no older file), the rest's
    /// size, a SHA-1; then pbzx: "pbzx", 8 bytes, and for each piece its size and packed size (big-endian) and an xz
    /// stream, or the piece as it is where the two sizes are the same.
    static func pieces(ofPatch file: URL) throws -> [Piece] {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        func bad(_ why: String) -> UVMError { UVMError("the recovery system in Apple's update has an unknown form: \(why)") }
        func take(_ count: Int) throws -> [UInt8] {
            let data = handle.readData(ofLength: count)
            guard data.count == count else { throw bad("it ends too early") }
            return [UInt8](data)
        }
        let end = AppleRecovery.fileSize(file) ?? 0
        let head = try take(72)
        guard head[0..<8].elementsEqual(Array("BXDIFF50".utf8)) else { throw bad("not a patch") }
        let size = AppleRecovery.le64(head, 16)
        guard AppleRecovery.le64(head, 24) == 0 else { throw bad("a patch to an older file") }
        guard AppleRecovery.le64(head, 32) == end - 60 else { throw bad("its size is wrong") }
        guard head[60..<64].elementsEqual(Array("pbzx".utf8)) else { throw bad("not pbzx") }
        var pieces: [Piece] = [], at: UInt64 = 72, out: UInt64 = 0
        while at < end {
            try handle.seek(toOffset: at)
            let sizes = try take(16)
            let piece = Piece(packedAt: at + 16, packedSize: be64(sizes, 8), at: out, size: be64(sizes, 0))
            guard piece.size > 0, piece.size <= 1 << 28, piece.packedSize <= piece.size, piece.packedSize <= end - piece.packedAt else {
                throw bad("piece \(pieces.count + 1) of \(piece.packedSize) to \(piece.size) bytes")
            }
            pieces.append(piece)
            at = piece.packedAt + piece.packedSize
            out += piece.size
        }
        guard out == size else { throw bad("\(out) bytes in place of \(size)") }
        return pieces
    }

    static func unpack(patch: URL, to target: URL) async throws {
        let list = try pieces(ofPatch: patch)
        let input = open(patch.path, O_RDONLY)
        guard input >= 0 else { throw UVMError("cannot read \(patch.path)") }
        defer { close(input) }
        let out = try OutputFile(target)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (index, piece) in list.enumerated() {
                if index >= ProcessInfo.processInfo.activeProcessorCount { try await group.next() }
                group.addTask {
                    var packed = Data(count: Int(piece.packedSize))
                    var have = 0
                    while have < packed.count {
                        let count = packed.withUnsafeMutableBytes {
                            pread(input, $0.baseAddress! + have, $0.count - have, off_t(piece.packedAt) + off_t(have))
                        }
                        guard count > 0 else { throw UVMError("cannot read \(patch.path)") }
                        have += count
                    }
                    let data = piece.packedSize == piece.size ? packed : try Unpack.xz(packed, size: Int(piece.size))
                    try out.write(data, at: piece.at)
                }
            }
            try await group.waitForAll()
        }
    }

    static func be64(_ b: [UInt8], _ at: Int) -> UInt64 {
        b[at..<(at + 8)].reduce(0) { $0 << 8 | UInt64($1) }
    }
}

/// Two ways of unpacking, by Apple's Compression library. Bases are made on Macs only, so on Linux the tests make do with xz and gzip.
enum Unpack {
    static func xz(_ data: Data, size: Int) throws -> Data {
        #if canImport(Compression)
        let out = try decode(data, size: size, COMPRESSION_LZMA)
        #else
        let out = try run("/usr/bin/xz", data)
        #endif
        guard out.count == size else { throw UVMError("a piece of the recovery system in Apple's update can't be unpacked") }
        return out
    }

    /// A small deflated file.
    static func inflate(_ data: Data, size: Int, crc: UInt32) throws -> Data {
        #if canImport(Compression)
        let out = try decode(data, size: size, COMPRESSION_ZLIB)
        #else
        let out = try run("/usr/bin/gzip", gzipHead + data + gzipTail(size: UInt64(size), crc: crc))
        #endif
        guard out.count == size else { throw UVMError("a file in Apple's update can't be unpacked") }
        return out
    }

    /// A deflated file of any size.
    static func inflate(_ file: URL, to target: URL, size: UInt64, crc: UInt32) throws {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        guard FileManager.default.createFile(atPath: target.path, contents: nil) else { throw UVMError("cannot create \(target.path)") }
        let output = try FileHandle(forWritingTo: target)
        defer { try? output.close() }
        #if canImport(Compression)
        let filter = try OutputFilter(.decompress, using: .zlib) { data in
            if let data { try output.write(contentsOf: data) }
        }
        while true {
            let block = input.readData(ofLength: 4 << 20)
            if block.isEmpty { break }
            try filter.write(block)
        }
        try filter.finalize()
        #else
        let packed = file.appendingPathExtension("gz")
        defer { try? FileManager.default.removeItem(at: packed) }
        try (gzipHead + (try Data(contentsOf: file, options: .alwaysMapped)) + gzipTail(size: size, crc: crc)).write(to: packed)
        let gzip = Process()
        gzip.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        gzip.arguments = ["-dc", packed.path]
        gzip.standardOutput = output
        try gzip.run()
        gzip.waitUntilExit()
        #endif
        guard AppleRecovery.fileSize(target) == size else { throw UVMError("the recovery system in Apple's update can't be unpacked") }
    }

    #if canImport(Compression)
    private static func decode(_ data: Data, size: Int, _ algorithm: compression_algorithm) throws -> Data {
        guard size > 0, !data.isEmpty else { return Data() }
        var out = Data(count: size)
        let count = out.withUnsafeMutableBytes { to in
            data.withUnsafeBytes { from in
                compression_decode_buffer(to.bindMemory(to: UInt8.self).baseAddress!, size,
                                          from.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, algorithm)
            }
        }
        return out.prefix(count)
    }
    #else
    static let gzipHead = Data([0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 3])

    static func gzipTail(size: UInt64, crc: UInt32) -> Data {
        Data([crc, UInt32(truncatingIfNeeded: size)].flatMap { v in (0..<4).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) } })
    }

    private static func run(_ tool: String, _ data: Data) throws -> Data {
        let packed = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-\(UUID().uuidString).\(tool.hasSuffix("xz") ? "xz" : "gz")")
        try data.write(to: packed)
        defer { try? FileManager.default.removeItem(at: packed) }
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = ["-dc", packed.path]
        process.standardOutput = pipe
        try process.run()
        let out = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? out : Data()
    }
    #endif
}

/// Something that can be read from anywhere in it.
protocol RandomAccessSource: Sendable {
    var size: UInt64 { get }
    func read(_ range: Range<UInt64>) async throws -> Data
}

/// A file on this Mac.
struct LocalFile: RandomAccessSource {
    let url: URL
    let size: UInt64

    init(_ url: URL) throws {
        guard let size = AppleRecovery.fileSize(url) else { throw UVMError.notFound(url.path) }
        self.url = url
        self.size = size
    }

    func read(_ range: Range<UInt64>) async throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: range.lowerBound)
        let data = handle.readData(ofLength: Int(range.upperBound - range.lowerBound))
        guard data.count == Int(range.upperBound - range.lowerBound) else { throw UVMError("\(url.lastPathComponent) ends too early") }
        return data
    }
}

struct WebFile: RandomAccessSource {
    let url: URL
    let session: URLSession
    let size: UInt64

    static func open(_ url: URL, session: URLSession) async throws -> WebFile {
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        let (_, response) = try await AppleRecovery.send(session, request)
        guard response.statusCode == 200, let size = response.value(forHTTPHeaderField: "Content-Length").flatMap(UInt64.init), size > 0 else {
            throw UVMError("Apple no longer serves \(url.lastPathComponent) (HTTP \(response.statusCode)); update uvm, whose list of macOS versions names it",
                           code: .notFound)
        }
        return WebFile(url: url, session: session, size: size)
    }

    func read(_ range: Range<UInt64>) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        for attempt in 1...3 {
            let (data, response) = try await AppleRecovery.send(session, request)
            guard response.statusCode == 206 else { throw UVMError("Apple's server answers HTTP \(response.statusCode) for a part of \(url.lastPathComponent)") }
            if data.count == range.count { return data }
            try await Task.sleep(nanoseconds: UInt64(attempt) * 1_000_000_000)
        }
        throw UVMError("Apple's server sends too little of \(url.lastPathComponent)")
    }
}

final class OutputFile: @unchecked Sendable {
    private let descriptor: Int32
    private let path: String

    init(_ file: URL) throws {
        path = file.path
        descriptor = open(file.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard descriptor >= 0 else { throw UVMError("cannot create \(file.path): \(String(cString: strerror(errno)))") }
    }

    deinit { close(descriptor) }

    func write(_ data: Data, at offset: UInt64) throws {
        try data.withUnsafeBytes { bytes in
            var done = 0
            while done < bytes.count {
                let count = pwrite(descriptor, bytes.baseAddress! + done, bytes.count - done, off_t(offset) + off_t(done))
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw UVMError("cannot write \(path): \(String(cString: strerror(errno)))") }
                done += count
            }
        }
    }
}

/// The list of files in a zip, zip64 included.
struct ZipIndex {
    struct Entry: Equatable {
        var method: UInt16
        var crc: UInt32
        var packedSize: UInt64
        var size: UInt64
        var header: UInt64
    }

    var entries: [String: Entry]

    static func read(_ source: any RandomAccessSource) async throws -> ZipIndex {
        let start = source.size > 65_557 ? source.size - 65_557 : 0
        let tail = [UInt8](try await source.read(start..<source.size))
        guard tail.count >= 22, let end = stride(from: tail.count - 22, through: 0, by: -1).first(where: { le(tail, $0, 4) == 0x0605_4B50 }) else {
            throw bad("no end record")
        }
        var size = le(tail, end + 12, 4), at = le(tail, end + 16, 4)
        if end >= 20, le(tail, end - 20, 4) == 0x0706_4B50 {
            let record = le(tail, end - 12, 8)
            guard record + 56 <= source.size else { throw bad("end record") }
            let big = [UInt8](try await source.read(record..<(record + 56)))
            guard le(big, 0, 4) == 0x0606_4B50 else { throw bad("zip64 end record") }
            (size, at) = (le(big, 40, 8), le(big, 48, 8))
        }
        guard size <= 1 << 28, at <= source.size, size <= source.size - at, size > 0 else { throw bad("directory of \(size) bytes at \(at)") }
        return ZipIndex(entries: try parse([UInt8](try await source.read(at..<(at + size)))))
    }

    static func parse(_ directory: [UInt8]) throws -> [String: Entry] {
        var entries: [String: Entry] = [:], at = 0
        while at + 46 <= directory.count, le(directory, at, 4) == 0x0201_4B50 {
            let name = Int(le(directory, at + 28, 2)), extra = Int(le(directory, at + 30, 2)), comment = Int(le(directory, at + 32, 2))
            let next = at + 46 + name + extra + comment
            guard next <= directory.count else { throw bad("directory ends too early") }
            var entry = Entry(method: UInt16(le(directory, at + 10, 2)), crc: UInt32(le(directory, at + 16, 4)),
                              packedSize: le(directory, at + 20, 4), size: le(directory, at + 24, 4), header: le(directory, at + 42, 4))
            var field = at + 46 + name
            let fieldsEnd = field + extra
            while field + 4 <= fieldsEnd {
                let kind = le(directory, field, 2), end = field + 4 + Int(le(directory, field + 2, 2))
                guard end <= fieldsEnd else { break }
                if kind == 1 {
                    var value = field + 4
                    for part in [\Entry.size, \Entry.packedSize, \Entry.header] where entry[keyPath: part] == 0xFFFF_FFFF {
                        guard value + 8 <= end else { throw bad("sizes") }
                        entry[keyPath: part] = le(directory, value, 8)
                        value += 8
                    }
                }
                field = end
            }
            entries[String(decoding: directory[(at + 46)..<(at + 46 + name)], as: UTF8.self)] = entry
            at = next
        }
        guard at == directory.count else { throw bad("directory") }
        return entries
    }

    func location(of entry: Entry, in source: any RandomAccessSource) async throws -> Range<UInt64> {
        guard entry.header <= source.size, source.size - entry.header >= 30 else { throw Self.bad("entry") }
        let head = [UInt8](try await source.read(entry.header..<(entry.header + 30)))
        guard Self.le(head, 0, 4) == 0x0403_4B50 else { throw Self.bad("entry") }
        let from = entry.header + 30 + Self.le(head, 26, 2) + Self.le(head, 28, 2)
        guard from <= source.size, entry.packedSize <= source.size - from else { throw Self.bad("entry") }
        return from..<(from + entry.packedSize)
    }

    /// A small file whole.
    func data(of name: String, in source: any RandomAccessSource) async throws -> Data {
        guard let entry = entries[name] else { throw UVMError("Apple's update holds no \(name)") }
        guard entry.size <= 1 << 24, entry.packedSize <= 1 << 24 else { throw Self.bad(name) }
        let data = try await source.read(try await location(of: entry, in: source))
        switch entry.method {
        case 0: return data
        case 8: return try Unpack.inflate(data, size: Int(entry.size), crc: entry.crc)
        default: throw Self.unknown(entry.method, name)
        }
    }

    static func unknown(_ method: UInt16, _ name: String) -> UVMError {
        UVMError("\(name) is compressed in a way uvm doesn't read (\(method))")
    }

    static func bad(_ what: String) -> UVMError { UVMError("Apple's update isn't a zip as expected: \(what)") }

    static func le(_ b: [UInt8], _ at: Int, _ count: Int) -> UInt64 {
        (0..<count).reduce(UInt64(0)) { $0 | UInt64(b[at + $1]) << (8 * UInt64($1)) }
    }
}
