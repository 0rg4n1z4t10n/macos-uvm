import Darwin
import FoundationEssentials

public struct SHA256: Sendable {
    public struct Digest: Sequence, Sendable {
        let bytes: [UInt8]
        public func makeIterator() -> IndexingIterator<[UInt8]> { bytes.makeIterator() }
    }

    private var context = CC_SHA256_CTX()

    public init() { CC_SHA256_Init(&context) }

    public static func hash<D: DataProtocol>(data: D) -> Digest {
        var hash = SHA256()
        hash.update(data: data)
        return hash.finalize()
    }

    public mutating func update<D: DataProtocol>(data: D) {
        for region in data.regions {
            region.withUnsafeBytes { bytes in
                var rest = bytes[...]
                while !rest.isEmpty {
                    let part = rest.prefix(1 << 30)
                    CC_SHA256_Update(&context, UnsafeRawBufferPointer(rebasing: part).baseAddress, UInt32(part.count))
                    rest = rest.dropFirst(part.count)
                }
            }
        }
    }

    public func finalize() -> Digest {
        var copy = context, bytes = [UInt8](repeating: 0, count: 32)
        CC_SHA256_Final(&bytes, &copy)
        return Digest(bytes: bytes)
    }
}
