@_exported import Compression
import Foundation

public enum Algorithm {
    case zlib, lzma, lz4

    var number: compression_algorithm {
        switch self {
        case .zlib: return COMPRESSION_ZLIB
        case .lzma: return COMPRESSION_LZMA
        case .lz4: return COMPRESSION_LZ4
        }
    }
}

public enum FilterOperation { case compress, decompress }
public enum FilterError: Error { case filterInitError, filterProcessError }

public final class OutputFilter {
    private var stream = compression_stream(dst_ptr: UnsafeMutablePointer<UInt8>(bitPattern: 1)!, dst_size: 0, src_ptr: UnsafePointer<UInt8>(bitPattern: 1)!, src_size: 0, state: nil)
    private let room: UnsafeMutableBufferPointer<UInt8>
    private let sink: (Data?) throws -> Void
    private var ended = false

    public init(_ operation: FilterOperation, using algorithm: Algorithm, bufferCapacity: Int = 65536, writingTo sink: @escaping (Data?) throws -> Void) throws {
        self.sink = sink
        room = .allocate(capacity: bufferCapacity)
        guard compression_stream_init(&stream, operation == .compress ? COMPRESSION_STREAM_ENCODE : COMPRESSION_STREAM_DECODE, algorithm.number) == COMPRESSION_STATUS_OK else {
            throw FilterError.filterInitError
        }
    }

    deinit {
        _ = compression_stream_destroy(&stream)
        room.deallocate()
    }

    private func process(_ bytes: UnsafeRawBufferPointer, last: Bool) throws {
        stream.src_ptr = bytes.bindMemory(to: UInt8.self).baseAddress ?? UnsafePointer(bitPattern: 1)!
        stream.src_size = bytes.count
        while !ended {
            stream.dst_ptr = room.baseAddress!
            stream.dst_size = room.count
            let status = compression_stream_process(&stream, last ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0)
            guard status != COMPRESSION_STATUS_ERROR else { throw FilterError.filterProcessError }
            let made = room.count - stream.dst_size
            if made > 0 { try sink(Data(UnsafeRawBufferPointer(rebasing: UnsafeRawBufferPointer(room)[..<made]))) }
            ended = status == COMPRESSION_STATUS_END
            if !last, stream.src_size == 0, stream.dst_size > 0 { break }
        }
    }

    public func write(_ data: Data?) throws {
        guard let data else { return try finalize() }
        if !data.isEmpty { try data.withUnsafeBytes { try process($0, last: false) } }
    }

    public func finalize() throws {
        try process(UnsafeRawBufferPointer(start: nil, count: 0), last: true)
        try sink(nil)
    }
}
