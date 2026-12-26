import Crypto
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Client for Apple's Internet Recovery service (osrecovery.apple.com), the protocol OpenCorePkg's macrecovery.py speaks.
public enum AppleRecovery {
    public static let zeroMLB = "00000000000000000"
    static let userAgent = "InternetRecovery/1.0"
    static let service = URL(string: "http://osrecovery.apple.com/")!

    public struct Image: Sendable, Equatable {
        public var product: String
        public var dmgURL: URL
        public var dmgToken: String
        public var chunklistURL: URL
        public var chunklistToken: String

        public init(product: String, dmgURL: URL, dmgToken: String, chunklistURL: URL, chunklistToken: String) {
            self.product = product
            self.dmgURL = dmgURL
            self.dmgToken = dmgToken
            self.chunklistURL = chunklistURL
            self.chunklistToken = chunklistToken
        }
    }

    /// A board ID and logic board serial that Apple's service answers with a given macOS version.
    public struct Source: Sendable, Equatable {
        public var boardID: String
        public var mlb: String
        public var os: String
    }

    // MARK: Locate

    /// Asks Apple which recovery image a board gets (os: "default" or "latest", as macrecovery does).
    public static func locate(boardID: String, mlb: String = zeroMLB, os: String = "default") async throws -> Image {
        guard mlb.count == 17 else { throw UVMError.usage("logic board serial must be 17 characters, got \(mlb.count)") }
        guard os == "default" || os == "latest" else { throw UVMError.usage("os must be \"default\" or \"latest\", got \"\(os)\"") }
        let session = makeSession()
        defer { session.finishTasksAndInvalidate() }

        var hello = URLRequest(url: service)
        hello.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (_, first) = try await send(session, hello)
        try checkStatus(first, Data(), "recovery session")
        guard let cookie = sessionCookie(from: first.value(forHTTPHeaderField: "Set-Cookie")) else {
            throw UVMError("osrecovery.apple.com returned no session cookie")
        }

        var query = URLRequest(url: service.appendingPathComponent("InstallationPayload/RecoveryImage"))
        query.httpMethod = "POST"
        query.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        query.setValue(cookie, forHTTPHeaderField: "Cookie")
        query.setValue("text/plain", forHTTPHeaderField: "Content-Type")
        query.httpBody = Data(requestBody(boardID: boardID, mlb: mlb, os: os).utf8)
        let (data, response) = try await send(session, query)
        try checkStatus(response, data, "recovery image lookup for \(boardID)")
        return try parseImageInfo(String(decoding: data, as: UTF8.self))
    }

    /// Looks up the image for a macOS major version ("10.13", "15", "26") with the board and serial known to get it.
    public static func locate(major version: String) async throws -> Image {
        guard let s = source(forMajor: version) else { throw UVMError.notFound("recovery source for macOS \(version)") }
        return try await locate(boardID: s.boardID, mlb: s.mlb, os: s.os)
    }

    static func requestBody(boardID: String, mlb: String, os: String) -> String {
        [("cid", randomHex(16)), ("sn", mlb), ("bid", boardID), ("k", randomHex(64)), ("fg", randomHex(64)), ("os", os)]
            .map { "\($0.0)=\($0.1)" }
            .joined(separator: "\n")
    }

    static func randomHex(_ count: Int) -> String {
        let digits = Array("0123456789ABCDEF")
        var rng = SystemRandomNumberGenerator()
        return String((0..<count).map { _ in digits[Int(rng.next() % 16)] })
    }

    static func sessionCookie(from header: String?) -> String? {
        guard let header, let start = header.range(of: "session=") else { return nil }
        let rest = header[start.lowerBound...]
        let end = rest.firstIndex(where: { $0 == ";" || $0 == "," }) ?? rest.endIndex
        let cookie = rest[..<end].trimmingCharacters(in: .whitespaces)
        return cookie == "session=" ? nil : cookie
    }

    static func parseImageInfo(_ text: String) throws -> Image {
        var info: [String: String] = [:]
        for raw in text.split(whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
            let line = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            guard let sep = line.range(of: ": ") else { continue }
            info[String(line[..<sep.lowerBound])] = String(line[sep.upperBound...])
        }
        func field(_ key: String) throws -> String {
            guard let value = info[key], !value.isEmpty else { throw UVMError("Apple's recovery service answer lacks \(key)") }
            return value
        }
        func assetURL(_ key: String) throws -> URL {
            let value = try field(key)
            guard let url = URL(string: value), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  let host = url.host?.lowercased(), host == "apple.com" || host.hasSuffix(".apple.com") else {
                throw UVMError("Apple's recovery service gave an unexpected \(key) URL: \(value)")
            }
            return url
        }
        return Image(product: try field("AP"), dmgURL: try assetURL("AU"), dmgToken: try field("AT"),
                     chunklistURL: try assetURL("CU"), chunklistToken: try field("CT"))
    }

    // MARK: Download

    /// Downloads BaseSystem.dmg (and its chunklist) into `directory`, verifies every chunk's SHA-256 against the
    /// chunklist, returns the dmg's URL. An interrupted download resumes from its last verified chunk.
    public static func download(_ image: Image, to directory: URL,
                                progress: (@Sendable (UInt64, UInt64) -> Void)? = nil) async throws -> URL {
        let dmgName = try fileName(image.dmgURL)
        let chunklistName = try fileName(image.chunklistURL)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let session = makeSession()
        defer { session.finishTasksAndInvalidate() }

        let (listData, listResponse) = try await send(session, assetRequest(image.chunklistURL, token: image.chunklistToken))
        try checkStatus(listResponse, listData, "download of \(chunklistName)")
        let chunklist = try Chunklist(data: listData)
        try chunklist.verifySignature()
        try listData.write(to: directory.appendingPathComponent(chunklistName), options: .atomic)

        let target = directory.appendingPathComponent(dmgName)
        if fileSize(target) == chunklist.totalSize, (try? chunklist.verify(fileAt: target)) != nil {
            progress?(chunklist.totalSize, chunklist.totalSize)
            return target
        }

        let part = directory.appendingPathComponent(dmgName + ".part")
        try await fetchVerified(image, to: part, chunklist: chunklist, progress: progress)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: part, to: target)
        return target
    }

    static func fetchVerified(_ image: Image, to part: URL, chunklist: Chunklist,
                              progress: (@Sendable (UInt64, UInt64) -> Void)?) async throws {
        var verifier = ChunkVerifier(chunks: chunklist.chunks)
        if FileManager.default.fileExists(atPath: part.path) {
            verifier = resumeState(of: part, chunklist: chunklist)
        } else {
            guard FileManager.default.createFile(atPath: part.path, contents: nil) else {
                throw UVMError("cannot create \(part.path)")
            }
        }
        var attempt = 0
        while true {
            let handle = try FileHandle(forWritingTo: part)
            defer { try? handle.close() }
            try handle.truncate(atOffset: verifier.verifiedBytes)
            try handle.seekToEnd()
            if verifier.isComplete { return }
            var request = assetRequest(image.dmgURL, token: image.dmgToken)
            if verifier.verifiedBytes > 0 {
                request.setValue("bytes=\(verifier.verifiedBytes)-", forHTTPHeaderField: "Range")
            }
            let stream = StreamingDownload(handle: handle, verifier: verifier, total: chunklist.totalSize, progress: progress)
            let reason: String
            do {
                verifier = try await stream.run(request)
                if verifier.isComplete {
                    try verifier.finish()
                    return
                }
                reason = "connection closed after \(verifier.receivedBytes) of \(chunklist.totalSize) bytes"
            } catch let error as RetryableDownloadError {
                verifier = stream.verifier
                reason = error.reason
            }
            verifier.dropPartialChunk()
            attempt += 1
            if attempt >= 5 { throw UVMError("download of \(image.dmgURL.lastPathComponent) failed: \(reason)") }
            try await Task.sleep(nanoseconds: UInt64(attempt * attempt) * 1_000_000_000)
        }
    }

    static func resumeState(of part: URL, chunklist: Chunklist) -> ChunkVerifier {
        var verifier = ChunkVerifier(chunks: chunklist.chunks)
        guard let handle = try? FileHandle(forReadingFrom: part) else { return verifier }
        defer { try? handle.close() }
        do {
            while true {
                let block = handle.readData(ofLength: 8 * 1024 * 1024)
                if block.isEmpty { break }
                try verifier.update(block)
            }
        } catch {
            return ChunkVerifier(chunks: chunklist.chunks)
        }
        verifier.dropPartialChunk()
        return verifier
    }

    static func fileName(_ url: URL) throws -> String {
        let name = url.lastPathComponent
        guard !name.isEmpty, name != "/", name != ".", name != "..", !name.contains("/") else {
            throw UVMError("cannot name a file after \(url.absoluteString)")
        }
        return name
    }

    static func fileSize(_ url: URL) -> UInt64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.uint64Value
    }

    // MARK: HTTP

    static func makeSession() -> URLSession {
        URLSession(configuration: sessionConfiguration())
    }

    static func sessionConfiguration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 6 * 3600
        return config
    }

    static func assetRequest(_ url: URL, token: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("AssetToken=\(token)", forHTTPHeaderField: "Cookie")
        return request
    }

    // A tool built with an Info.plist may be refused plain HTTP by App Transport Security; the same hosts serve HTTPS.
    static func secureFallback(_ request: URLRequest, after error: Error) -> URLRequest? {
        guard let error = error as? URLError, error.code.rawValue == -1022,
              let url = request.url, url.scheme == "http",
              var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        comps.scheme = "https"
        var secure = request
        secure.url = comps.url
        return secure
    }

    static func send(_ session: URLSession, _ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var request = request
        var attempt = 0
        while true {
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw UVMError("unexpected response from \(request.url?.host ?? "Apple")") }
                if [429, 500, 502, 503, 504].contains(http.statusCode), attempt < 4 {
                    attempt += 1
                    try await Task.sleep(nanoseconds: UInt64(attempt * attempt) * 1_000_000_000)
                    continue
                }
                return (data, http)
            } catch {
                if let secure = secureFallback(request, after: error) {
                    request = secure
                    continue
                }
                guard let urlError = error as? URLError, urlError.code != .cancelled, attempt < 4 else { throw error }
                attempt += 1
                try await Task.sleep(nanoseconds: UInt64(attempt * attempt) * 1_000_000_000)
            }
        }
    }

    static func checkStatus(_ response: HTTPURLResponse, _ data: Data, _ what: String) throws {
        guard response.statusCode == 200 else {
            let body = String(decoding: data.prefix(300), as: UTF8.self)
            throw UVMError("\(what) failed: HTTP \(response.statusCode) \(body)")
        }
    }

    // MARK: Boards

    // Board IDs and the newest macOS each gets, from OpenCorePkg's macrecovery boards.json (BSD-3-Clause).
    static let boards: [String: String] = [
        "Mac-EE2EBD4B90B839A8": "13.7.8", "Mac-BE0E8AC46FE800CC": "11.7.11", "Mac-9AE82516C7C6B903": "12.7.6",
        "Mac-942452F5819B1C1B": "10.13.6", "Mac-942C5DF58193131B": "10.13.6", "Mac-C08A6BB70A942AC2": "10.13.6",
        "Mac-742912EFDBEE19B3": "10.13.6", "Mac-66F35F19FE2A0D05": "10.15.8", "Mac-2E6FAB96566FE58C": "10.15.8",
        "Mac-35C1E88140C3E6CF": "11.7.11", "Mac-7DF21CB3ED6977E5": "11.7.11", "Mac-9F18E312C5C2BF0B": "12.7.6",
        "Mac-937CB26E2E02BB01": "12.7.6", "Mac-827FAC58A8FDFA22": "14.8.9", "Mac-226CB3C6A851A671": "14.8.9",
        "Mac-0CFF9C7C2B63DF8D": "15.8.1", "Mac-C3EC7CD22292981F": "10.15.8", "Mac-AFD8A9D944EA4843": "10.15.8",
        "Mac-189A3D4F975D5FFC": "11.7.11", "Mac-3CBD00234E554E41": "11.7.11", "Mac-2BD1B31983FE1663": "11.7.11",
        "Mac-06F11FD93F0323C5": "12.7.6", "Mac-06F11F11946D27C5": "12.7.6", "Mac-E43C1C25D4880AD6": "12.7.6",
        "Mac-473D31EABEB93F9B": "12.7.6", "Mac-66E35819EE2D0D05": "12.7.6", "Mac-A5C67F76ED83108C": "12.7.6",
        "Mac-B4831CEBD52A0C4C": "13.7.8", "Mac-CAD6701F7CEA0921": "13.7.8", "Mac-551B86E5744E2388": "13.7.8",
        "Mac-937A206F2EE63C01": "15.8.1", "Mac-827FB448E656EC26": "15.8.1", "Mac-1E7E29AD0135F9BC": "15.8.1",
        "Mac-53FDB3D8DB8CA971": "15.8.1", "Mac-E1008331FDC96864": "26.7.1", "Mac-5F9802EFE386AA28": "26.7.1",
        "Mac-E7203C0F68AA0004": "15.8.1", "Mac-A61BADE1FDAD7B05": "26.7.1", "Mac-F22589C8": "10.13.6",
        "Mac-94245B3640C91C81": "10.13.6", "Mac-94245A3940C91C80": "10.13.6", "Mac-942459F5819B171B": "10.13.6",
        "Mac-4B7AC7E43945597E": "10.15.8", "Mac-6F01561E16C75D06": "10.15.8", "Mac-F60DEB81FF30ACF6": "12.7.6",
        "Mac-27AD2F918AE68F61": "26.7.1", "Mac-F2208EC8": "10.13.6", "Mac-8ED6AF5B48C039E1": "10.13.6",
        "Mac-4BC72D62AD45599E": "10.13.6", "Mac-7BA5B2794B2CDB12": "10.13.6", "Mac-031AEE4D24BFF0B1": "10.15.8",
        "Mac-F65AE981FFA204ED": "10.15.8", "Mac-35C5E08120C7EEAF": "12.7.6", "Mac-7BA5B2DFE22DDD8C": "15.8.1",
        "Mac-942B5BF58194151B": "10.13.6", "Mac-942B59F58194171B": "10.13.6", "Mac-00BE6ED71E35EB86": "10.15.8",
        "Mac-FC02E91DDD3FA6A4": "10.15.8", "Mac-7DF2A3B5E5D671ED": "10.15.8", "Mac-031B6874CF7F642A": "10.15.8",
        "Mac-27ADBB7B4CEE8E61": "10.15.8", "Mac-77EB7D7DAF985301": "10.15.8", "Mac-81E3E92DD6088272": "11.7.11",
        "Mac-42FD25EABCABB274": "11.7.11", "Mac-A369DDC4E67F1C45": "12.7.6", "Mac-FFE5EF870D7BA81A": "12.7.6",
        "Mac-DB15BD556843C820": "12.7.6", "Mac-65CE76090165799A": "12.7.6", "Mac-B809C3757DA9BB8D": "12.7.6",
        "Mac-4B682C642B45593E": "13.7.8", "Mac-77F17D7DA9285301": "13.7.8", "Mac-BE088AF8C5EB4FA2": "13.7.8",
        "Mac-AA95B1DDAB278B95": "15.8.1", "Mac-63001698E7A34814": "15.8.1", "Mac-CFF7D910A743CAAF": "26.7.1",
        "Mac-AF89B6D9451A490B": "26.7.1", "Mac-7BA5B2D9E42DDD94": "15.8.1",
    ]

    // Before Catalina, Apple only serves a version to a board when the serial carries a product code (macrecovery's recovery_urls.txt).
    static let sources: [String: Source] = [
        "10.7": Source(boardID: "Mac-2E6FAB96566FE58C", mlb: "00000000000F25Y00", os: "default"),
        "10.8": Source(boardID: "Mac-7DF2A3B5E5D671ED", mlb: "00000000000F65100", os: "default"),
        "10.9": Source(boardID: "Mac-F60DEB81FF30ACF6", mlb: "00000000000FNN100", os: "default"),
        "10.10": Source(boardID: "Mac-E43C1C25D4880AD6", mlb: "00000000000GDVW00", os: "default"),
        "10.11": Source(boardID: "Mac-FFE5EF870D7BA81A", mlb: "00000000000GQRX00", os: "default"),
        "10.12": Source(boardID: "Mac-77F17D7DA9285301", mlb: "00000000000J0DX00", os: "default"),
        "10.13": Source(boardID: "Mac-7BA5B2D9E42DDD94", mlb: "00000000000J80300", os: "default"),
        "10.14": Source(boardID: "Mac-7BA5B2DFE22DDD8C", mlb: "00000000000KXPG00", os: "default"),
        "10.15": Source(boardID: "Mac-00BE6ED71E35EB86", mlb: zeroMLB, os: "default"),
        "11": Source(boardID: "Mac-2BD1B31983FE1663", mlb: zeroMLB, os: "default"),
        "12": Source(boardID: "Mac-E43C1C25D4880AD6", mlb: zeroMLB, os: "default"),
        "13": Source(boardID: "Mac-B4831CEBD52A0C4C", mlb: zeroMLB, os: "default"),
        "14": Source(boardID: "Mac-827FAC58A8FDFA22", mlb: zeroMLB, os: "default"),
        "15": Source(boardID: "Mac-7BA5B2D9E42DDD94", mlb: zeroMLB, os: "default"),
        "26": Source(boardID: "Mac-CFF7D910A743CAAF", mlb: zeroMLB, os: "latest"),
    ]

    static func majorVersion(_ version: String) -> String {
        let parts = version.split(separator: ".")
        guard let first = parts.first else { return version }
        if first == "10", parts.count > 1 { return "10.\(parts[1])" }
        return String(first)
    }

    /// Board IDs whose newest macOS is the given major version (with the zero serial Apple serves them that version).
    public static func boardIDs(forMajor version: String) -> [String] {
        let major = majorVersion(version)
        return boards.filter { majorVersion($0.value) == major }.map(\.key).sorted()
    }

    /// The board, serial and os value known to get a macOS major version from Apple, 10.7 through 26.
    public static func source(forMajor version: String) -> Source? {
        sources[majorVersion(version)]
    }

    // MARK: Chunklist

    public struct Chunklist: Sendable {
        public struct Chunk: Sendable, Equatable {
            public var size: UInt32
            public var sha256: Data
        }

        static let headerSize = 0x24
        static let entrySize = 0x24

        public var chunks: [Chunk]
        public var signatureMethod: UInt8
        var signedBytes: Data
        var signature: Data

        public var totalSize: UInt64 { chunks.reduce(0) { $0 + UInt64($1.size) } }

        public init(data: Data) throws {
            let bytes = [UInt8](data)
            func bad(_ why: String) -> UVMError { UVMError("invalid chunklist: \(why)") }
            guard bytes.count >= Self.headerSize else { throw bad("too short") }
            guard bytes[0..<4] == [0x43, 0x4E, 0x4B, 0x4C] else { throw bad("bad magic") }
            guard le32(bytes, 4) == UInt32(Self.headerSize) else { throw bad("header size \(le32(bytes, 4))") }
            guard bytes[8] == 1 else { throw bad("version \(bytes[8])") }
            guard bytes[9] == 1 else { throw bad("chunk method \(bytes[9])") }
            let method = bytes[10]
            let count = le64(bytes, 12)
            let chunkOffset = le64(bytes, 20)
            let signatureOffset = le64(bytes, 28)
            guard count > 0, count <= UInt64(bytes.count / Self.entrySize) else { throw bad("chunk count \(count)") }
            guard chunkOffset == UInt64(Self.headerSize) else { throw bad("chunk offset \(chunkOffset)") }
            let entriesEnd = Self.headerSize + Int(count) * Self.entrySize
            guard signatureOffset == UInt64(entriesEnd) else { throw bad("signature offset \(signatureOffset)") }
            let signatureLength: Int
            switch method {
            case 1: signatureLength = 256
            case 2: signatureLength = 32
            default: throw bad("signature method \(method)")
            }
            guard bytes.count == entriesEnd + signatureLength else { throw bad("length \(bytes.count), expected \(entriesEnd + signatureLength)") }
            var chunks: [Chunk] = []
            chunks.reserveCapacity(Int(count))
            for i in 0..<Int(count) {
                let at = Self.headerSize + i * Self.entrySize
                let size = le32(bytes, at)
                guard size > 0 else { throw bad("chunk \(i) is empty") }
                chunks.append(Chunk(size: size, sha256: Data(bytes[(at + 4)..<(at + Self.entrySize)])))
            }
            self.chunks = chunks
            self.signatureMethod = method
            self.signedBytes = Data(bytes[0..<entriesEnd])
            self.signature = Data(bytes[entriesEnd...])
        }

        /// Checks that Apple signed this chunklist (RSA-2048, PKCS#1 v1.5, SHA-256), as Mac firmware does.
        public func verifySignature() throws {
            try verifySignature(modulus: AppleRecovery.appleEFIROMKey)
        }

        func verifySignature(modulus: [UInt8]) throws {
            guard signatureMethod == 1 else { throw UVMError("chunklist is not signed") }
            let digest = Data(SHA256.hash(data: signedBytes))
            guard RSA.verifyPKCS1SHA256(digest: [UInt8](digest), signatureLittleEndian: [UInt8](signature),
                                        modulusBigEndian: modulus) else {
                throw UVMError("chunklist signature is not Apple's")
            }
        }

        /// Verifies a downloaded file chunk by chunk.
        public func verify(fileAt url: URL) throws {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var verifier = ChunkVerifier(chunks: chunks)
            while true {
                let block = handle.readData(ofLength: 8 * 1024 * 1024)
                if block.isEmpty { break }
                try verifier.update(block)
            }
            try verifier.finish()
        }
    }

    static func le32(_ b: [UInt8], _ at: Int) -> UInt32 {
        (0..<4).reduce(UInt32(0)) { $0 | UInt32(b[at + $1]) << (8 * UInt32($1)) }
    }

    static func le64(_ b: [UInt8], _ at: Int) -> UInt64 {
        (0..<8).reduce(UInt64(0)) { $0 | UInt64(b[at + $1]) << (8 * UInt64($1)) }
    }

    struct ChunkVerifier {
        let chunks: [Chunklist.Chunk]
        private(set) var index = 0
        private(set) var verifiedBytes: UInt64 = 0
        private var filled: UInt32 = 0
        private var hasher = SHA256()

        init(chunks: [Chunklist.Chunk]) { self.chunks = chunks }

        var isComplete: Bool { index == chunks.count }
        var receivedBytes: UInt64 { verifiedBytes + UInt64(filled) }

        mutating func update(_ data: Data) throws {
            var offset = data.startIndex
            while offset < data.endIndex {
                guard index < chunks.count else { throw UVMError("BaseSystem image is larger than its chunklist") }
                let chunk = chunks[index]
                let take = min(Int(chunk.size - filled), data.endIndex - offset)
                hasher.update(data: data[offset..<(offset + take)])
                filled += UInt32(take)
                offset += take
                if filled == chunk.size {
                    guard Data(hasher.finalize()) == chunk.sha256 else {
                        throw UVMError("BaseSystem image chunk \(index + 1) of \(chunks.count) does not match its chunklist SHA-256")
                    }
                    verifiedBytes += UInt64(chunk.size)
                    index += 1
                    filled = 0
                    hasher = SHA256()
                }
            }
        }

        mutating func dropPartialChunk() {
            filled = 0
            hasher = SHA256()
        }

        mutating func reset() {
            self = ChunkVerifier(chunks: chunks)
        }

        func finish() throws {
            guard isComplete, filled == 0 else {
                throw UVMError("BaseSystem image is truncated: \(receivedBytes) of \(chunks.reduce(UInt64(0)) { $0 + UInt64($1.size) }) bytes")
            }
        }
    }

    static let appleEFIROMKey: [UInt8] = hexBytes(
        "C3E748CAD9CD384329E10E25A91E43E1A762FF529ADE578C935BDDF9B13F2179D4855E6FC89E9E29CA12517D17DFA1EDCE0BEBF0EA7B461FFE61D94E2BDF72C1"
            + "96F89ACD3536B644064014DAE25A15DB6BB0852ECBD120916318D1CCDEA3C84C92ED743FC176D0BACA920D3FCF3158AFF731F88CE0623182A8ED67E650515F"
            + "75745909F07D415F55FC15A35654D118C55A462D37A3ACDA08612F3F3F6571761EFCCBCC299AEE99B3A4FD6212CCFFF5EF37A2C334E871191F7E1C31960E01"
            + "0A54E86FA3F62E6D6905E1CD57732410A3EB0C6B4DEFDABE9F59BF1618758C751CD56CEF851D1C0EAA1C558E37AC108DA9089863D20E2E7E4BF475EC66FE6B3EFDCF")

    static func hexBytes(_ hex: String) -> [UInt8] {
        var out: [UInt8] = []
        var chars = hex.makeIterator()
        while let hi = chars.next(), let lo = chars.next() {
            out.append(UInt8(String([hi, lo]), radix: 16)!)
        }
        return out
    }
}

struct RetryableDownloadError: Error {
    var reason: String
}

final class StreamingDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let handle: FileHandle
    private let total: UInt64
    private let progress: (@Sendable (UInt64, UInt64) -> Void)?
    private(set) var verifier: AppleRecovery.ChunkVerifier
    private var failure: Error?
    private var lastReported: UInt64 = 0
    private var continuation: CheckedContinuation<Void, Error>?
    private var request: URLRequest?

    init(handle: FileHandle, verifier: AppleRecovery.ChunkVerifier, total: UInt64, progress: (@Sendable (UInt64, UInt64) -> Void)?) {
        self.handle = handle
        self.verifier = verifier
        self.total = total
        self.progress = progress
    }

    func run(_ request: URLRequest) async throws -> AppleRecovery.ChunkVerifier {
        var request = request
        while true {
            do {
                try await start(request)
                return verifier
            } catch {
                if let secure = AppleRecovery.secureFallback(request, after: error) {
                    request = secure
                    failure = nil
                    continue
                }
                if error is UVMError || error is RetryableDownloadError { throw error }
                if let urlError = error as? URLError, urlError.code == .cancelled { throw error }
                throw RetryableDownloadError(reason: "\(error)")
            }
        }
    }

    private func start(_ request: URLRequest) async throws {
        self.request = request
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: AppleRecovery.sessionConfiguration(), delegate: self, delegateQueue: queue)
        defer { session.finishTasksAndInvalidate() }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            continuation = c
            session.dataTask(with: request).resume()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let ranged = request?.value(forHTTPHeaderField: "Range") != nil
        do {
            switch status {
            case 206 where ranged:
                break
            case 200:
                if ranged {
                    try handle.truncate(atOffset: 0)
                    verifier.reset()
                }
            case 429, 500, 502, 503, 504:
                throw RetryableDownloadError(reason: "HTTP \(status)")
            default:
                throw UVMError("download of \(request?.url?.lastPathComponent ?? "recovery image") failed: HTTP \(status)")
            }
            completionHandler(.allow)
        } catch {
            failure = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        do {
            try handle.write(contentsOf: data)
            try verifier.update(data)
        } catch {
            failure = error
            dataTask.cancel()
            return
        }
        let received = verifier.receivedBytes
        if received - lastReported >= 1 << 20 || received == total {
            lastReported = received
            progress?(received, total)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let c = continuation
        continuation = nil
        if let failure {
            c?.resume(throwing: failure)
        } else if let error {
            c?.resume(throwing: error)
        } else {
            c?.resume()
        }
    }
}

/// Just enough big-number arithmetic to check an RSA-2048 signature with a public exponent.
enum RSA {
    static func verifyPKCS1SHA256(digest: [UInt8], signatureLittleEndian: [UInt8], modulusBigEndian: [UInt8],
                                  exponent: UInt32 = 65537) -> Bool {
        let k = modulusBigEndian.count
        guard digest.count == 32, signatureLittleEndian.count == k, k >= 62 else { return false }
        let n = limbs(fromLittleEndian: modulusBigEndian.reversed())
        let s = limbs(fromLittleEndian: signatureLittleEndian)
        guard compare(s, n) < 0 else { return false }
        let m = modPow(s, exponent, n)
        let digestInfo: [UInt8] = [0x30, 0x31, 0x30, 0x0D, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20]
        let padding = k - 3 - digestInfo.count - digest.count
        let expected: [UInt8] = [0x00, 0x01] + [UInt8](repeating: 0xFF, count: padding) + [0x00] + digestInfo + digest
        return bigEndianBytes(m, count: k) == expected
    }

    static func limbs<S: Sequence>(fromLittleEndian bytes: S) -> [UInt32] where S.Element == UInt8 {
        var out: [UInt32] = []
        var word: UInt32 = 0
        var shift: UInt32 = 0
        for b in bytes {
            word |= UInt32(b) << shift
            shift += 8
            if shift == 32 { out.append(word); word = 0; shift = 0 }
        }
        if shift > 0 { out.append(word) }
        return out
    }

    static func bigEndianBytes(_ x: [UInt32], count: Int) -> [UInt8] {
        var le: [UInt8] = []
        for w in x { for i in 0..<4 { le.append(UInt8(truncatingIfNeeded: w >> (8 * UInt32(i)))) } }
        if le.count < count { le += [UInt8](repeating: 0, count: count - le.count) }
        if le[count...].contains(where: { $0 != 0 }) { return [] }
        return Array(le[..<count].reversed())
    }

    static func compare(_ a: [UInt32], _ b: [UInt32]) -> Int {
        let len = max(a.count, b.count)
        for i in stride(from: len - 1, through: 0, by: -1) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }

    static func modPow(_ base: [UInt32], _ exponent: UInt32, _ n: [UInt32]) -> [UInt32] {
        var result = base
        let top = 31 - exponent.leadingZeroBitCount
        for bit in stride(from: top - 1, through: 0, by: -1) {
            result = mulMod(result, result, n)
            if exponent >> UInt32(bit) & 1 == 1 { result = mulMod(result, base, n) }
        }
        return result
    }

    static func mulMod(_ a: [UInt32], _ b: [UInt32], _ n: [UInt32]) -> [UInt32] {
        var product = [UInt32](repeating: 0, count: a.count + b.count)
        for i in 0..<a.count {
            var carry: UInt64 = 0
            let ai = UInt64(a[i])
            for j in 0..<b.count {
                let t = ai * UInt64(b[j]) + UInt64(product[i + j]) + carry
                product[i + j] = UInt32(truncatingIfNeeded: t)
                carry = t >> 32
            }
            product[i + b.count] = UInt32(truncatingIfNeeded: carry)
        }
        var r = [UInt32](repeating: 0, count: n.count + 1)
        let width = n.count + 1
        for bit in stride(from: product.count * 32 - 1, through: 0, by: -1) {
            var carry = (product[bit / 32] >> UInt32(bit % 32)) & 1
            for i in 0..<width {
                let next = r[i] >> 31
                r[i] = r[i] << 1 | carry
                carry = next
            }
            if compare(r, n) >= 0 {
                var borrow: UInt64 = 0
                for i in 0..<width {
                    let y = (i < n.count ? UInt64(n[i]) : 0) + borrow
                    let x = UInt64(r[i])
                    if x >= y {
                        r[i] = UInt32(x - y)
                        borrow = 0
                    } else {
                        r[i] = UInt32(x + (1 << 32) - y)
                        borrow = 1
                    }
                }
            }
        }
        return Array(r[..<n.count])
    }
}
