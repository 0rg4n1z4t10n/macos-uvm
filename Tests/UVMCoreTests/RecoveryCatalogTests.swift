import XCTest
@testable import UVMCore

final class RecoveryCatalogTests: XCTestCase {
    static let some = RecoveryCatalog.parse(["15.0 24A335", "15.0.1 24A348", "15.2 24C101", "15.8.5 24H350", "15.1 24B83", "15.1 24B2083", "14.0 23A344", "11.0.1 20B29", "26.0 25A354"]
        .map { "\($0) 1 \($0.replacingOccurrences(of: " ", with: "-")) a/b.zip" }.joined(separator: "\n"))

    private func build(_ text: String) throws -> String {
        try RecoveryCatalog.find(RecoveryCatalog.Request(text), in: Self.some).build
    }

    private func failure(_ text: String) -> String {
        do { return try "found " + build(text) } catch { return "\(error)" }
    }

    func testAMajorVersionIsTheNewestAndAnExactOneIsItself() throws {
        XCTAssertEqual(try build("15"), "24H350")
        XCTAssertEqual(try build("15.0"), "24A335")
        XCTAssertEqual(try build("15.0.0"), "24A335")
        XCTAssertEqual(try build("15.0.1"), "24A348")
        XCTAssertEqual(try build("24A335"), "24A335")
        XCTAssertEqual(try build("26"), "25A354")
        XCTAssertEqual(try build("15.1"), "24B2083", "the newest build of a version that has several")
        XCTAssertEqual(try build("24B83"), "24B83")
    }

    func testAMissingVersionNamesTheNearest() {
        XCTAssertEqual(failure("15.3"), "macos-version: uvm knows no download of macOS 15.3; the nearest that uvm can fetch from Apple: "
            + "15.1 (24B2083), 15.2 (24C101), 15.8.5 (24H350); `recovery:15` is the newest, 15.8.5 (24H350). With its installer at hand: uvm recovery add \"Install macOS ….app\"")
        XCTAssertTrue(failure("14.1").contains("macOS 14.1; the nearest that uvm can fetch from Apple: 14.0 (23A344);"), failure("14.1"))
        XCTAssertTrue(failure("24A336").contains("build 24A336; the nearest that uvm can fetch from Apple: 15.0 (24A335), 15.0.1 (24A348), 15.1 (24B83);"), failure("24A336"))
        XCTAssertTrue(failure("12").contains("uvm can fetch macOS 11 to 26 from Apple"), failure("12"))
        XCTAssertTrue(failure("10.13").contains("10.15 and older aren't bases for uvm yet"), failure("10.13"))
        XCTAssertTrue(failure("17A365").contains("10.15 and older aren't bases for uvm yet"), failure("17A365"))
    }

    func testRequests() throws {
        XCTAssertEqual(try RecoveryCatalog.Request("15"), .newest("15"))
        XCTAssertEqual(try RecoveryCatalog.Request("10.13"), .newest("10.13"))
        XCTAssertEqual(try RecoveryCatalog.Request("10.13.6"), .exact("10.13.6"))
        XCTAssertEqual(try RecoveryCatalog.Request("26.0"), .exact("26.0"))
        XCTAssertEqual(try RecoveryCatalog.Request("24B2083"), .build("24B2083"))
        for (build, major) in ["17A365": "10.13", "19H2": "10.15", "20B29": "11", "24A335": "15", "25A354": "26", "26A428": "27"] {
            XCTAssertEqual(try RecoveryCatalog.Request(build).major, major)
        }
        for bad in ["sequoia", "15.", "15.0.0.1", "24A", "v15", "15 ", "latest"] {
            XCTAssertThrowsError(try RecoveryCatalog.Request(bad), bad)
        }
        XCTAssertTrue(try RecoveryCatalog.Request("15.0").fits(version: "15.0", build: nil))
        XCTAssertFalse(try RecoveryCatalog.Request("15.0").fits(version: "15.0.1", build: nil))
        XCTAssertFalse(try RecoveryCatalog.Request("15.0").fits(version: nil, build: nil))
        XCTAssertTrue(try RecoveryCatalog.Request("15").fits(version: "15.8.3", build: nil))
        XCTAssertFalse(try RecoveryCatalog.Request("1").fits(version: "15.8.3", build: nil))
    }

    func testTheManifestTakesVersionsAndBuilds() throws {
        let here = URL(fileURLWithPath: "/tmp")
        XCTAssertEqual(try BuildManifest.parse("from: recovery:15.0", baseDirectory: here).source, .recovery(version: "15.0", sha256: nil))
        XCTAssertEqual(try BuildManifest.parse("from: recovery:24A335", baseDirectory: here).source, .recovery(version: "24A335", sha256: nil))
        XCTAssertEqual(try BuildManifest.parse("from: recovery", baseDirectory: here).source, .recovery(version: nil, sha256: nil))
        XCTAssertThrowsError(try BuildManifest.parse("from: recovery:sequoia", baseDirectory: here))
    }

    func testTheListItself() throws {
        let entries = RecoveryCatalog.entries
        XCTAssertEqual(Set(entries.map { AppleRecovery.majorVersion($0.version) }), ["11", "12", "13", "14", "15", "26"])
        XCTAssertEqual(Set(entries.map(\.build)).count, entries.count)
        XCTAssertEqual(Set(entries.map(\.sha256)).count, entries.count)
        for entry in entries {
            XCTAssertEqual(entry.sha256.count, 64, entry.name)
            XCTAssertTrue((400 << 20..<2 << 30).contains(Int(entry.size)), entry.name)
            XCTAssertEqual(entry.update?.host, "updates.cdn-apple.com")
            XCTAssertTrue(entry.update!.path.contains("/com_apple_MobileAsset_MacSoftwareUpdate/") && entry.update!.pathExtension == "zip", entry.name)
            XCTAssertEqual(try RecoveryCatalog.find(.build(entry.build)), entry)
            XCTAssertEqual(try RecoveryCatalog.Request(entry.build).major, AppleRecovery.majorVersion(entry.version))
            XCTAssertEqual(RecoveryCatalog.entry(sha256: entry.sha256), entry)
        }
        XCTAssertEqual(try RecoveryCatalog.find(.exact("15.0")).build, "24A335")
        XCTAssertEqual(try RecoveryCatalog.find(.exact("11.0.1")).build, "20B29")
    }
}
