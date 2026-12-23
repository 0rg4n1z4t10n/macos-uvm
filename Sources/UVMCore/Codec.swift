import Foundation
#if canImport(Compression)
import Compression
#endif

/// Compresses disk chunks. Images use Apple's LZ4 (fast to compress and
/// decompress); the uncompressed codec exists for tests and debugging.
public protocol ChunkCodec: Sendable {
    var mediaType: String { get }
    func encode(_ data: Data) throws -> Data
    func decode(_ data: Data, expectedSize: Int) throws -> Data
}

public struct IdentityCodec: ChunkCodec {
    public init() {}
    public var mediaType: String { MediaType.diskChunk }
    public func encode(_ data: Data) throws -> Data { data }
    public func decode(_ data: Data, expectedSize: Int) throws -> Data { data }
}

#if canImport(Compression)
public struct LZ4Codec: ChunkCodec {
    public init() {}
    public var mediaType: String { MediaType.diskChunkLZ4 }

    public func encode(_ data: Data) throws -> Data {
        try process(data, operation: COMPRESSION_STREAM_ENCODE, sizeHint: data.count / 2 + 64 * 1024)
    }

    public func decode(_ data: Data, expectedSize: Int) throws -> Data {
        let out = try process(data, operation: COMPRESSION_STREAM_DECODE, sizeHint: max(expectedSize, 64 * 1024))
        return out
    }

    private func process(_ input: Data, operation: compression_stream_operation, sizeHint: Int) throws -> Data {
        var stream = compression_stream(dst_ptr: UnsafeMutablePointer<UInt8>(bitPattern: 1)!, dst_size: 0,
                                        src_ptr: UnsafePointer<UInt8>(bitPattern: 1)!, src_size: 0, state: nil)
        guard compression_stream_init(&stream, operation, COMPRESSION_LZ4) == COMPRESSION_STATUS_OK else {
            throw UVMError("cannot initialise LZ4")
        }
        defer { compression_stream_destroy(&stream) }
        let bufferSize = 4 * 1024 * 1024
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        var output = Data()
        output.reserveCapacity(sizeHint)
        try input.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let base = raw.bindMemory(to: UInt8.self).baseAddress ?? UnsafePointer<UInt8>(bitPattern: 1)!
            stream.src_ptr = base
            stream.src_size = input.count
            while true {
                stream.dst_ptr = buffer
                stream.dst_size = bufferSize
                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                output.append(buffer, count: bufferSize - stream.dst_size)
                if status == COMPRESSION_STATUS_END { break }
                guard status == COMPRESSION_STATUS_OK else { throw UVMError("LZ4 stream failed") }
            }
        }
        return output
    }
}
#endif

public enum Codecs {
    public static func `default`() -> ChunkCodec {
        #if canImport(Compression)
        return LZ4Codec()
        #else
        return IdentityCodec()
        #endif
    }

    /// Codec for a layer media type, or nil if this build can't read it.
    public static func forMediaType(_ mediaType: String) -> ChunkCodec? {
        switch mediaType {
        case MediaType.diskChunk: return IdentityCodec()
        #if canImport(Compression)
        case MediaType.diskChunkLZ4, MediaType.tartDiskV2: return LZ4Codec()
        #endif
        default: return nil
        }
    }
}
