import XCTest
@testable import UVMCore

final class CommandLineHelpersTests: XCTestCase {
    func testEnvFile() throws {
        let env = try EnvFile.parse("# comment\n\nA=1\nC=x=y\r\n  D=\"q\"\nHOSTONLY\nMISSING\nE=\n", host: ["HOSTONLY": "from-host"])
        XCTAssertEqual(env.map { "\($0.0)=\($0.1)" }, ["A=1", "C=x=y", "D=\"q\"", "HOSTONLY=from-host", "E="])
        XCTAssertThrowsError(try EnvFile.parse("B C=two\n", host: [:]))
        XCTAssertThrowsError(try EnvFile.parse("=x\n", host: [:]))
    }

    func testTail() throws {
        let d = Data("a\nb\nc\n".utf8)
        XCTAssertEqual(String(decoding: LogTail.last(d, lines: 2), as: UTF8.self), "b\nc\n")
        XCTAssertEqual(String(decoding: LogTail.last(d, lines: 5), as: UTF8.self), "a\nb\nc\n")
        XCTAssertEqual(String(decoding: LogTail.last(Data("a\nb".utf8), lines: 1), as: UTF8.self), "b")
        XCTAssertEqual(LogTail.last(d, lines: 0), Data())
        XCTAssertEqual(LogTail.last(d, lines: nil), d)
        XCTAssertNil(try LogTail.parseCount("all"))
        XCTAssertEqual(try LogTail.parseCount("3"), 3)
        XCTAssertThrowsError(try LogTail.parseCount("-1"))
    }

    func testInstanceMetaKeepsOldRecords() throws {
        let old = #"{"name":"a","image":"i","created":0,"ephemeral":false,"shares":[]}"#
        let meta = try JSONDecoder().decode(InstanceMeta.self, from: Data(old.utf8))
        XCTAssertNil(meta.exitCode)
        XCTAssertNil(meta.command)
    }
}
