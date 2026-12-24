import Crypto
import Foundation
import XCTest
@testable import UVMCore

final class AppleRecoveryTests: XCTestCase {
    static let testModulus = AppleRecovery.hexBytes(
        "9D69CC59EB9F248BA7B49B57A434B0B6664110401085666B121A53E68CB8223C7E2DA250943E731AE14CFA2499700A9DFE6F4FF2B15D52AC3228200FAAFDE9E8"
            + "C6C41D89F424EDD368B2E96A1EE79FE6041E3216721750E22336ADB99ED86A631C39BCC7267C90BD1712DF28F11294EF2BC1A69BD6615678686335029F8CEEC6"
            + "FB0202C1238460E67AC5CCED54E8E7B4DC408C7562B118AD2D94D89130D08BDC06F6DFA55F1D87C50CC75D8511F9707C860FD488983CD5D9A6D6E68C3F726EFE"
            + "BCF7943458C574DF623F35C4038A3525C8410D965141C50188B3ED2740594116C0194ED340D0EC0ED2E17BC25958883C0A6A307701602AA696126C88763AE723")

    // OpenSSL's PKCS#1 v1.5 SHA-256 signature, big-endian, of `signedPart` under the throwaway key above.
    static let testSignature = AppleRecovery.hexBytes(
        "8ACA4D510F6D520D554F8C5E6A980B6B8A15E62752C48E1B2E8566016F2E3170C814A536916FFAF2BEB8779915E6B292963617717B9EACC09AE2AC983D7F2E4B"
            + "29050DFD696BEA44EECB318F5002C1095FCA7671A3E34C8A7AFCF934A751D1CECE0D768914AE3F812A5CEBDCDBF5C500315830185A2900E5E3A0273A0C67D97D"
            + "CD11769228A70E7F92B701A9517F0D5710FFB7BE99AA1A42554605C9BC3646150E0E91F25685F8CF66262CAEB11D63B0DCECFAB9774ADC04874FCC1D301CE0B6"
            + "AE06B23D235710E529F05EAB369712E3CFCCE1B6936844D50583A98C1228168B746040E26FEFA73AADE921711A0418C0E1D0B9EACF7454C7AF21D76E03C2847D")

    static let chunkData: [Data] = [
        Data((0..<1000).map { UInt8($0 % 251) }),
        Data(repeating: 0xAB, count: 37),
        Data((0..<4096).map { UInt8(truncatingIfNeeded: $0 * 7) }),
    ]

    static var image: Data { chunkData.reduce(Data(), +) }

    static func le<T: FixedWidthInteger>(_ v: T) -> Data {
        withUnsafeBytes(of: v.littleEndian) { Data($0) }
    }

    static func signedPart(chunks: [Data] = chunkData, method: UInt8 = 1, magic: String = "CNKL") -> Data {
        var d = Data(magic.utf8)
        d += le(UInt32(0x24))
        d += Data([1, 1, method, 0])
        d += le(UInt64(chunks.count))
        d += le(UInt64(0x24))
        d += le(UInt64(0x24 + 0x24 * chunks.count))
        for c in chunks {
            d += le(UInt32(c.count))
            d += Data(SHA256.hash(data: c))
        }
        return d
    }

    static func chunklist() -> Data {
        signedPart() + Data(testSignature.reversed())
    }

    func testParsesChunklist() throws {
        let list = try AppleRecovery.Chunklist(data: Self.chunklist())
        XCTAssertEqual(list.chunks.count, 3)
        XCTAssertEqual(list.chunks.map(\.size), [1000, 37, 4096])
        XCTAssertEqual(list.chunks[1].sha256, Data(SHA256.hash(data: Self.chunkData[1])))
        XCTAssertEqual(list.totalSize, 5133)
        XCTAssertEqual(list.signatureMethod, 1)
    }

    func testRejectsMalformedChunklists() {
        let good = Self.chunklist()
        XCTAssertThrowsError(try AppleRecovery.Chunklist(data: good.prefix(20)))
        XCTAssertThrowsError(try AppleRecovery.Chunklist(data: Self.signedPart(magic: "XNKL") + Data(Self.testSignature)))
        XCTAssertThrowsError(try AppleRecovery.Chunklist(data: good.dropLast()))
        XCTAssertThrowsError(try AppleRecovery.Chunklist(data: good + Data([0])))
        XCTAssertThrowsError(try AppleRecovery.Chunklist(data: Self.signedPart(method: 3) + Data(Self.testSignature)))
        var wrongCount = good
        wrongCount[12] = 4
        XCTAssertThrowsError(try AppleRecovery.Chunklist(data: wrongCount))
        var hugeCount = good
        hugeCount[19] = 0xFF
        XCTAssertThrowsError(try AppleRecovery.Chunklist(data: hugeCount))
        XCTAssertThrowsError(try AppleRecovery.Chunklist(data: Self.signedPart(chunks: [Data()]) + Data(Self.testSignature)))
    }

    func testSignatureVerifies() throws {
        let list = try AppleRecovery.Chunklist(data: Self.chunklist())
        XCTAssertNoThrow(try list.verifySignature(modulus: Self.testModulus))
        XCTAssertThrowsError(try list.verifySignature(), "a test key's signature must not pass as Apple's")
    }

    func testTamperedChunklistFailsSignature() throws {
        var data = Self.chunklist()
        data[0x24 + 4] ^= 0x01
        let list = try AppleRecovery.Chunklist(data: data)
        XCTAssertThrowsError(try list.verifySignature(modulus: Self.testModulus))
        var badSignature = Self.chunklist()
        badSignature[badSignature.count - 1] ^= 0x80
        XCTAssertThrowsError(try AppleRecovery.Chunklist(data: badSignature).verifySignature(modulus: Self.testModulus))
    }

    func testUnsignedChunklistIsRefused() throws {
        let part = Self.signedPart(method: 2)
        let list = try AppleRecovery.Chunklist(data: part + Data(SHA256.hash(data: part)))
        XCTAssertEqual(list.signatureMethod, 2)
        XCTAssertThrowsError(try list.verifySignature(modulus: Self.testModulus))
    }

    func testAppleKeyIsRSA2048() {
        XCTAssertEqual(AppleRecovery.appleEFIROMKey.count, 256)
        XCTAssertEqual(AppleRecovery.appleEFIROMKey.first, 0xC3)
        XCTAssertEqual(AppleRecovery.appleEFIROMKey.last, 0xCF)
    }

    func testVerifierAcceptsAnySplit() throws {
        let list = try AppleRecovery.Chunklist(data: Self.chunklist())
        let image = Self.image
        for step in [1, 7, 999, 1000, 1037, 4096, 5133] {
            var v = AppleRecovery.ChunkVerifier(chunks: list.chunks)
            var at = 0
            while at < image.count {
                let end = min(at + step, image.count)
                try v.update(image[at..<end])
                at = end
            }
            XCTAssertNoThrow(try v.finish(), "split \(step)")
            XCTAssertEqual(v.verifiedBytes, 5133)
        }
    }

    func testVerifierCatchesCorruptionTruncationAndExtraBytes() throws {
        let list = try AppleRecovery.Chunklist(data: Self.chunklist())
        var corrupt = Self.image
        corrupt[1010] ^= 0xFF
        var v = AppleRecovery.ChunkVerifier(chunks: list.chunks)
        XCTAssertThrowsError(try v.update(corrupt))
        XCTAssertEqual(v.verifiedBytes, 1000)
        XCTAssertEqual(v.index, 1)

        var short = AppleRecovery.ChunkVerifier(chunks: list.chunks)
        try short.update(Self.image.prefix(5000))
        XCTAssertThrowsError(try short.finish())

        var long = AppleRecovery.ChunkVerifier(chunks: list.chunks)
        XCTAssertThrowsError(try long.update(Self.image + Data([0])))
    }

    func testVerifyFileAndResumeState() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-recovery-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let list = try AppleRecovery.Chunklist(data: Self.chunklist())

        let full = dir.appendingPathComponent("BaseSystem.dmg")
        try Self.image.write(to: full)
        XCTAssertNoThrow(try list.verify(fileAt: full))
        var bad = Self.image
        bad[5132] ^= 1
        try bad.write(to: full)
        XCTAssertThrowsError(try list.verify(fileAt: full))

        let part = dir.appendingPathComponent("BaseSystem.dmg.part")
        try Self.image.prefix(1500).write(to: part)
        let resumed = AppleRecovery.resumeState(of: part, chunklist: list)
        XCTAssertEqual(resumed.verifiedBytes, 1037)
        XCTAssertEqual(resumed.receivedBytes, 1037)

        var garbage = Self.image.prefix(1500)
        garbage[3] ^= 1
        try garbage.write(to: part)
        XCTAssertEqual(AppleRecovery.resumeState(of: part, chunklist: list).verifiedBytes, 0)
    }

    func testParsesRecoveryAnswer() throws {
        let answer = """
            AP: 041-12345\r
            AU: http://oscdn.apple.com/content/downloads/00/00/041-12345/abc/RecoveryImage/BaseSystem.dmg\r
            AH: 0123456789ABCDEF\r
            AT: expires=1;path=/;acl=x~hmac=abc\r
            CU: http://oscdn.apple.com/content/downloads/00/00/041-12345/abc/RecoveryImage/BaseSystem.chunklist\r
            CH: FEDCBA9876543210\r
            CT: expires=2;path=/;acl=y~hmac=def\r

            """
        let image = try AppleRecovery.parseImageInfo(answer)
        XCTAssertEqual(image.product, "041-12345")
        XCTAssertEqual(image.dmgURL.lastPathComponent, "BaseSystem.dmg")
        XCTAssertEqual(image.dmgToken, "expires=1;path=/;acl=x~hmac=abc")
        XCTAssertEqual(image.chunklistURL.lastPathComponent, "BaseSystem.chunklist")
        XCTAssertEqual(image.chunklistToken, "expires=2;path=/;acl=y~hmac=def")
        XCTAssertEqual(try AppleRecovery.fileName(image.dmgURL), "BaseSystem.dmg")
    }

    func testRejectsIncompleteOrForeignAnswers() {
        XCTAssertThrowsError(try AppleRecovery.parseImageInfo("AP: 041-1\nAU: http://oscdn.apple.com/a/BaseSystem.dmg\n"))
        let foreign = """
            AP: 041-1
            AU: http://example.com/BaseSystem.dmg
            AT: t
            CU: http://oscdn.apple.com/BaseSystem.chunklist
            CT: t
            """
        XCTAssertThrowsError(try AppleRecovery.parseImageInfo(foreign))
        let lookalike = foreign.replacingOccurrences(of: "example.com", with: "evilapple.com")
        XCTAssertThrowsError(try AppleRecovery.parseImageInfo(lookalike))
        let file = foreign.replacingOccurrences(of: "http://example.com", with: "file:///etc")
        XCTAssertThrowsError(try AppleRecovery.parseImageInfo(file))
    }

    func testSessionCookie() {
        XCTAssertEqual(AppleRecovery.sessionCookie(from: "session=ABC123; Domain=.apple.com; Path=/; HttpOnly"), "session=ABC123")
        XCTAssertEqual(AppleRecovery.sessionCookie(from: "other=1; Path=/, session=XYZ; Path=/"), "session=XYZ")
        XCTAssertNil(AppleRecovery.sessionCookie(from: "other=1; Path=/"))
        XCTAssertNil(AppleRecovery.sessionCookie(from: nil))
    }

    func testRequestBody() {
        let body = AppleRecovery.requestBody(boardID: "Mac-7BA5B2D9E42DDD94", mlb: AppleRecovery.zeroMLB, os: "default")
        let lines = body.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.map { String($0.prefix(while: { $0 != "=" })) }, ["cid", "sn", "bid", "k", "fg", "os"])
        XCTAssertEqual(lines[1], "sn=00000000000000000")
        XCTAssertEqual(lines[2], "bid=Mac-7BA5B2D9E42DDD94")
        XCTAssertEqual(lines[5], "os=default")
        let hex = CharacterSet(charactersIn: "0123456789ABCDEF")
        for (i, length) in [(0, 16), (3, 64), (4, 64)] {
            let value = lines[i].split(separator: "=")[1]
            XCTAssertEqual(value.count, length)
            XCTAssertTrue(value.unicodeScalars.allSatisfy { hex.contains($0) })
        }
    }

    func testLocateValidatesArguments() async {
        do {
            _ = try await AppleRecovery.locate(boardID: "Mac-7BA5B2D9E42DDD94", mlb: "short")
            XCTFail("expected a usage error")
        } catch let error as UVMError {
            XCTAssertEqual(error.code, .usage)
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testBoardIDs() {
        XCTAssertEqual(AppleRecovery.boards.count, 77)
        let sequoia = AppleRecovery.boardIDs(forMajor: "15")
        XCTAssertEqual(sequoia.count, 10)
        XCTAssertTrue(sequoia.contains("Mac-7BA5B2D9E42DDD94"))
        XCTAssertEqual(AppleRecovery.boardIDs(forMajor: "15.2"), sequoia)
        let tahoe = AppleRecovery.boardIDs(forMajor: "26")
        XCTAssertEqual(tahoe.count, 6)
        XCTAssertTrue(tahoe.contains("Mac-27AD2F918AE68F61"))
        XCTAssertEqual(AppleRecovery.boardIDs(forMajor: "10.13").count, 14)
        XCTAssertTrue(AppleRecovery.boardIDs(forMajor: "10.14").isEmpty)
        XCTAssertTrue(AppleRecovery.boardIDs(forMajor: "99").isEmpty)
    }

    func testSources() {
        for major in ["10.7", "10.8", "10.9", "10.10", "10.11", "10.12", "10.13", "10.14", "10.15", "11", "12", "13", "14", "15", "26"] {
            let s = AppleRecovery.source(forMajor: major)
            XCTAssertNotNil(s, major)
            XCTAssertEqual(s?.mlb.count, 17, major)
            XCTAssertNotNil(s.flatMap { AppleRecovery.boards[$0.boardID] }, major)
        }
        XCTAssertEqual(AppleRecovery.source(forMajor: "26")?.os, "latest")
        XCTAssertEqual(AppleRecovery.source(forMajor: "10.13.6")?.mlb, "00000000000J80300")
        XCTAssertNil(AppleRecovery.source(forMajor: "10.6"))
    }
}
