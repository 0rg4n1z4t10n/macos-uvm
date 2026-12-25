import Foundation
import XCTest
@testable import UVMCore

private struct Memory: RandomAccessSource {
    var data: Data
    var size: UInt64 { UInt64(data.count) }

    func read(_ range: Range<UInt64>) async throws -> Data {
        guard range.upperBound <= size else { throw UVMError("beyond the end") }
        return Data(data[Int(range.lowerBound)..<Int(range.upperBound)])
    }
}

/// Small zips in the two forms that Apple's updates have, with the chunk list that AppleRecoveryTests signs.
final class AppleUpdateTests: XCTestCase {
    /// macOS 11: the disk image itself, deflated.
    static let eleven = data("""
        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
        """)
    /// macOS 12 and later: a patch to nothing in pbzx (an xz piece, one as it is, another xz piece), zip64.
    static let later = data("""
        UEstc3RhcnQgUEsDBC0AAAAAAAAAAAAEbGVTCAAAAAgAAAA7AAQAQXNzZXREYXRhL3BheWxvYWR2Mi9iYXNlc3lzdGVtX3BhdGNoZXMvYXJtNjRlQmFzZVN5c3RlbS5kbWcAAAAAbm90
        IHRoaXNQSwMELQAAAAAAAAAAAPN5tDi0CwAAtAsAADsABABBc3NldERhdGEvcGF5bG9hZHYyL2Jhc2VzeXN0ZW1fcGF0Y2hlcy94ODZfNjRCYXNlU3lzdGVtLmRtZwAAAABCWERJRkY1
        MAAAAAAAAAAADRQAAAAAAAAAAAAAAAAAAHgLAAAAAAAAU2swTCHu+dtgwpSaoxXJj6oHX3NwYnp4AAAAAAAACAAAAAAAAAAIAAAAAAAAAAIA/Td6WFoAAATm1rRGAgAhARYAAAB0L+Wj
        4Af/AcBdAAAAUlAKhPmbsoAhqWnWJ+A+BlpfBI1T1AS6OVcFCcFVJN6duHFZMWChn/lvSXPyyOqMuhqLKWkhgP4zg2avRm3snomKC4PwPA6Jjj/tX+eekNkc/zL0suA5UbLSFBW0xXG6
        2wbjeZqfuzjBsACskwuqBhkDEggVW5vISPAyLv4toIfI8KTg0lHrjWdWkrJNhMXxhjHfamJbwnkt2fc8c7p0dAfYPKlWIiShZvhahF8wZ9L2S0kufyDr2/gQDpR4d8c/a++0zZXib/ZE
        bgbPC4Iay9t68FeNmP+QwD7mwRJBde4DnqjoegSRtWQZgRnBNvoSVd+s3iA16RrN8nANkWI0/pg61+sqPANuBcD+7eDI9ZzXwuPUa9wawKPmnIFiJEjN5UkA+7zRbD2J7o6gIXnpy3oT
        tQ/5nek1ja1Ru+KCZe5uMtUhB4sEpw+RvvzX3/ZNii1qT5guG5ufaxl/FpsyQXOz8OOlZAtbmED1w9sIuOPBSwiQy8ce/iPBIC6HKlWEAnacYLgd3AuaAJFBjdBJu35yuYc1PvqZ+Y30
        gnvDIYWd0duHKa1s6gS/kWJ56Zm8WZBpFelw/powgYgpTsAADuH19suT6RQAAdwDgBAAABJndhCxxGf7AgAAAAAEWVoAAAAAAAAIAAAAAAAAAAgApayzusHIz9bd5Ovy+QAHDhUcIyox
        OD9GTVRbYmlwd36FjJOaoaivtr3Ey9LZ4Ofu9fwDChEYHyYtNDtCSVBXXmVsc3qBiI+WnaSrsrnAx87V3OPq8fj/Bg0UGyIpMDc+RUxTWmFob3Z9hIuSmaCnrrW8w8rR2N/m7fT7AgkQ
        Fx4lLDM6QUhPVl1ka3J5gIeOlZyjqrG4v8bN1Nvi6fD3/gUMExohKC82PURLUllgZ251fIOKkZifpq20u8LJ0Nfe5ezz+gEIDxYdJCsyOUBHTlVcY2pxeH+GjZSboqmwt77FzNPa4ejv
        9v0ECxIZICcuNTxDSlFYX2ZtdHuCiZCXnqWss7rByM/W3eTr8vkABw4VHCMqMTg/Rk1UW2JpcHd+hYyTmqGor7a9xMvS2eDn7vX8AwoRGB8mLTQ7QklQV15lbHN6gYiPlp2kq7K5wMfO
        1dzj6vH4/wYNFBsiKTA3PkVMU1phaG92fYSLkpmgp661vMPK0djf5u30+wIJEBceJSwzOkFIT1ZdZGtyeYCHjpWco6qxuL/GzdTb4unw9/4FDBMaISgvNj1ES1JZYGdudXyDipGYn6at
        tLvCydDX3uXs8/oBCA8WHSQrMjlAR05VXGNqcXh/ho2Um6KpsLe+xczT2uHo7/b9BAsSGSAnLjU8Q0pRWF9mbXR7gomQl56lrLO6wcjP1t3k6/L5AAcOFRwjKjE4P0ZNVFtiaXB3foWM
        k5qhqK+2vcTL0tng5+71/AMKERgfJi00O0JJUFdeZWxzeoGIj5adpKuyucDHztXc4+rx+P8GDRQbIikwNz5FTFNaYWhvdn2Ei5KZoKeutbzDytHY3+bt9PsCCRAXHiUsMzpBSE9WXWRr
        cnmAh46VnKOqsbi/xs3U2+Lp8Pf+BQwTGiEoLzY9REtSWWBnbnV8g4qRmJ+mrbS7wsnQ197l7PP6AQgPFh0kKzI5QEdOVVxjanF4f4aNlJuiqbC3vsXM09rh6O/2/QQLEhkgJy41PENK
        UVhfZm10e4KJkJeepayzusHIz9bd5Ovy+QAHDhUcIyoxOD9GTVRbYmlwd36FjJOaoaivtr3Ey9LZ4Ofu9fwDChEYHyYtNDtCSVBXXmVsc3qBiI+WnaSrsrnAx87V3OPq8fj/Bg0UGyIp
        MDc+RUxTWmFob3Z9hIuSmaCnrrW8w8rR2N/m7fT7AgkQFx4lLDM6QUhPVl1ka3J5gIeOlZyjqrG4v8bN1Nvi6fD3/gUMExohKC82PURLUllgZ251fIOKkZifpq20u8LJ0Nfe5ezz+gEI
        DxYdJCsyOUBHTlVcY2pxeH+GjZSboqmwt77FzNPa4ejv9v0ECxIZICcuNTxDSlFYX2ZtdHuCiZCXnqWss7rByM/W3eTr8vkABw4VHCMqMTg/Rk1UW2JpcHd+hYyTmqGor7a9xMvS2eDn
        7vX8AwoRGB8mLTQ7QklQV15lbHN6gYiPlp2kq7K5wMfO1dzj6vH4/wYNFBsiKTA3PkVMU1phaG92fYSLkpmgp661vMPK0djf5u30+wIJEBceJSwzOkFIT1ZdZGtyeYCHjpWco6qxuL/G
        zdTb4unw9/4FDBMaISgvNj1ES1JZYGdudXyDipGYn6attLvCydDX3uXs8/oBCA8WHSQrMjlAR05VXGNqcXh/ho2Um6KpsLe+xczT2uHo7/b9BAsSGSAnLjU8Q0pRWF9mbXR7gomQl56l
        rLO6wcjP1t3k6/L5AAcOFRwjKjE4P0ZNVFtiaXB3foWMk5qhqK+2vcTL0tng5+71/AMKERgfJi00O0JJUFdeZWxzeoGIj5adpKuyucDHztXc4+rx+P8GDRQbIikwNz5FTFNaYWhvdn2E
        i5KZoKeutbzDytHY3+bt9PsCCRAXHiUsMzpBSE9WXWRrcnmAh46VnKOqsbi/xs3U2+Lp8Pf+BQwTGiEoLzY9REtSWWBnbnV8g4qRmJ+mrbS7wsnQ197l7PP6AQgPFh0kKzI5QEdOVVxj
        anF4f4aNlJuiqbC3vsXM09rh6O/2/QQLEhkgJy41PENKUVhfZm10e4KJkJeepayzusHIz9bd5Ovy+QAHDhUcIyoxOD9GTVRbYmlwd36FjJOaoaivtr3Ey9LZ4Ofu9fwDChEYHyYtNDtC
        SVBXXmVsc3qBiI+WnaSrsrnAx87V3OPq8fj/Bg0UGyIpMDc+RUxTWmFob3Z9hIuSmaCnrrW8w8rR2N/m7fT7AgkQFx4lLDM6QUhPVl1ka3J5gIeOlZyjqrG4v8bN1Nvi6fD3/gUMExoh
        KC82PURLUllgZ251fIOKkZifpq20u8LJ0Nfe5ezz+gEIDxYdJCsyOUBHTlVcY2pxeH+GjZSboqmwt77FzNPa4ejv9v0ECxIZICcuNTxDSlFYX2ZtdHuCiZCXnqWss7rByM/W3eTr8vkA
        Bw4VHCMqMTg/Rk1UW2JpcHd+hYyTmqGor7a9xMvS2eDn7vX8AwoRGB8mLTQ7QklQV15lbHN6gYiPlp2kq7K5wMfO1dzj6vH4/wYNFBsiKTA3PkVMU1phaG92fYSLkpmgp661vMPK0djf
        5u30+wIJEBceJSwzOkFIT1ZdZGtyeYCHjpWco6qxuL/GzdTb4unw9/4FDBMaISgvNj1ES1JZYGdudXyDipGYn6attLvCydDX3uXs8/oBCA8WHSQrMjlAR05VXGNqcXh/ho2Um6KpsLe+
        xczT2uHo7/b9BAsSGSAnLjU8Q0pRWF9mbXR7gomQl54AAAAAAAAEDQAAAAAAAAE8/Td6WFoAAATm1rRGAgAhARYAAAB0L+Wj4AQMAPpdAFKrElRaQiwFjLYoFVbKHzUwY52oE6oIq+iE
        i8ZGpinK9BbNegsMBhSav8ZvVJK93vKc0yon8jIiQRaW11BnzCCUkjygOqgncKY+rdT1hj+af0oJxe+2bUJxxEpUtw5hEH63qvdTCPpIlBk8YZWEbjGoVK+SSzp1qwwIrvMtdfP/0y+h
        DYqZHTZbioEAUbeNIA5sVdpVzc9LcCUyeEEnLUDxKZnf2pSXLqSWFqkU1+3NkNO0VItPIUri0Iu4neLUTGwYf9ermzkKmsvrM51T/ai/iGYrYjoGR+wmhG4KlWIapGe2TKwJTkxKVPIb
        yDneHZk/3ZS6Mp9hRgAAAAAqiA1q3JUOLQABlgKNCAAAvU2KY7HEZ/sCAAAAAARZWlBLAwQtAAAACAAAAAAAmibPn5UBAACQAQAAJgAEAEFzc2V0RGF0YS9SZXN0b3JlL0Jhc2VTeXN0
        ZW0uY2h1bmtsaXN0AAAAAAGQAW/+Q05LTCQAAAABAQEAAwAAAAAAAAAkAAAAAAAAAJAAAAAAAAAA6AMAAE5MKUszH3ogmaN5vsNLn5/APcRqtGXZmPTWg9pTSH5tJQAAACpY/vtCy24t
        4gjRnRk8bPyX2SERSeGC4K0kw0PB3siyABAAANAQ9tdtDrTc5dW1s0AUqKFX7EOApmwk19RVqb9lLbFKfYTCA27XIa/HVHTP6rnQ4cAYBBpxIemtOqfvb+JAYHSLFigSjKmDBdVEaJO2
        4czP4xKXNqte8CnlEFcjPbIGrrbgHDAdzE+HBNxKd7n67NywYx2xriwmZs/4hVbykQ4OFUY2vMkFRlVCGqqZvrf/EFcNf1GpAbeSfw6nKJJ2Ec192WcMOieg4+UAKVoYMFgxAMX129zr
        XCqBP64UiXYNzs7RUac0+fx6ikzjo3F2yl8JwQJQjzHL7kTqa2n9DQUpSy5/PZis4prArJ57cRc2lpKy5hWZd7i+8vpvkTalFMhwMS5vAWaFLhuOxFIn5hWKawuYal6MT1UNUm0PUU3K
        ilBLAQItAC0AAAAAAAAAAAAEbGVT//////////87ABwAAAAAAAAAAAAAAP////9Bc3NldERhdGEvcGF5bG9hZHYyL2Jhc2VzeXN0ZW1fcGF0Y2hlcy9hcm02NGVCYXNlU3lzdGVtLmRt
        ZwEAGAAIAAAAAAAAAAgAAAAAAAAACQAAAAAAAABQSwECLQAtAAAAAAAAAAAA83m0OP//////////OwAcAAAAAAAAAAAAAAD/////QXNzZXREYXRhL3BheWxvYWR2Mi9iYXNlc3lzdGVt
        X3BhdGNoZXMveDg2XzY0QmFzZVN5c3RlbS5kbWcBABgAtAsAAAAAAAC0CwAAAAAAAG4AAAAAAAAAUEsBAi0ALQAAAAgAAAAAAJomz5///////////yYAHAAAAAAAAAAAAAAA/////0Fz
        c2V0RGF0YS9SZXN0b3JlL0Jhc2VTeXN0ZW0uY2h1bmtsaXN0AQAYAJABAAAAAAAAlQEAAAAAAAB/DAAAAAAAAFBLBgYsAAAAAAAAAC0ALQAAAAAAAAAAAAMAAAAAAAAAAwAAAAAAAAB6
        AQAAAAAAAFwOAAAAAAAAUEsGBwAAAADWDwAAAAAAAAEAAABQSwUGAAAAAAMAAwD//////////wAA
        """)

    static func data(_ text: String) -> Data { Data(base64Encoded: text, options: .ignoreUnknownCharacters)! }

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-update-\(UUID().uuidString)")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func fetch(_ zip: Data) async throws -> Data {
        let file = try await AppleUpdate.download(from: Memory(data: zip), to: directory, modulus: AppleRecoveryTests.testModulus)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted(), ["BaseSystem.chunklist", "BaseSystem.dmg"])
        return try Data(contentsOf: file)
    }

    private func failure(_ zip: Data, modulus: [UInt8] = AppleRecoveryTests.testModulus) async -> String {
        do {
            _ = try await AppleUpdate.download(from: Memory(data: zip), to: directory, modulus: modulus)
            return "none"
        } catch { return "\(error)" }
    }

    func testReadsTheRecoverySystemOutOfBothForms() async throws {
        let eleven = try await fetch(Self.eleven)
        XCTAssertEqual(eleven, AppleRecoveryTests.image)
        let later = try await fetch(Self.later)
        XCTAssertEqual(later, AppleRecoveryTests.image)
    }

    func testFetchesOnlyWhatItNeeds() async throws {
        let index = try await ZipIndex.read(Memory(data: Self.later))
        XCTAssertEqual(index.entries.count, 3)
        XCTAssertEqual(index.entries[AppleUpdate.chunklistName]?.method, 8)
        XCTAssertEqual(index.entries[AppleUpdate.patchName]?.method, 0)
        XCTAssertNil(index.entries[AppleUpdate.imageName])
    }

    func testRefusesAnotherSignature() async {
        let message = await failure(Self.later, modulus: AppleRecovery.appleEFIROMKey)
        XCTAssertTrue(message.contains("signature is not Apple's"), message)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("BaseSystem.dmg").path))
    }

    func testRefusesAChangedImage() async throws {
        let entry = try await ZipIndex.read(Memory(data: Self.later)).entries[AppleUpdate.patchName]!
        let at = try await ZipIndex(entries: [:]).location(of: entry, in: Memory(data: Self.later))
        var changed = Self.later
        // The second piece is stored as it is, so a changed byte in it unpacks and only the chunk list can tell.
        let raw = changed.range(of: AppleRecoveryTests.image[2048..<2148], in: Int(at.lowerBound)..<Int(at.upperBound))!
        changed[raw.lowerBound] ^= 1
        let message = await failure(changed)
        XCTAssertTrue(message.contains("does not match its chunklist"), message)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("BaseSystem.dmg").path))
    }

    func testRefusesWhatIsNoZipOrCutOff() async {
        for zip in [Data(), Data(repeating: 7, count: 4000), Data(Self.later.prefix(900)), Self.eleven.dropFirst(500) + Data()] {
            let message = await failure(Data(zip))
            XCTAssertNotEqual(message, "none")
        }
    }

    func testRefusesAPatchToAnOlderFile() async throws {
        let entry = try await ZipIndex.read(Memory(data: Self.later)).entries[AppleUpdate.patchName]!
        let at = try await ZipIndex(entries: [:]).location(of: entry, in: Memory(data: Self.later))
        var changed = Self.later
        changed[Int(at.lowerBound) + 24] = 9
        let message = await failure(changed)
        XCTAssertTrue(message.contains("a patch to an older file"), message)
    }

    /// Reads from Apple's server: UVM_TEST_APPLE="11.0.1 15.0" swift test --filter testApple
    func testAppleStillServesTheVersions() async throws {
        guard let versions = ProcessInfo.processInfo.environment["UVM_TEST_APPLE"], !versions.isEmpty else { throw XCTSkip("needs the network") }
        for version in versions.split(separator: " ") {
            let entry = try RecoveryCatalog.find(try RecoveryCatalog.Request(String(version)))
            let start = Date()
            let file = try await AppleUpdate.download(entry.update!, to: directory)
            XCTAssertEqual(try Digest.sha256(file: file), "sha256:" + entry.sha256, entry.name)
            print("\(entry.name): \(entry.size) bytes, \(Int(Date().timeIntervalSince(start))) s")
        }
    }
}
