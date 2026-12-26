import XCTest
@testable import UVMCore

final class TreeCopyTests: XCTestCase {
    typealias Plan = CopyRules.Plan
    typealias Source = CopyRules.TarSource

    func plan(_ src: String, _ srcKind: CopyRules.Kind, _ dst: String, _ dstKind: CopyRules.Kind) throws -> Plan {
        try CopyRules.plan(source: src, sourceKind: srcKind, destination: dst, destinationKind: dstKind)
    }

    func testFileRules() throws {
        XCTAssertEqual(try plan("a/tool", .file, "/bin/x", .missing), .file(destination: "/bin/x"))
        XCTAssertEqual(try plan("a/tool", .file, "/bin/x", .file), .file(destination: "/bin/x"))
        XCTAssertEqual(try plan("a/tool", .file, "/bin", .directory), .file(destination: "/bin/tool"))
        XCTAssertEqual(try plan("/v/tool", .file, "out/", .directory), .file(destination: "out/tool"))
        XCTAssertThrowsError(try plan("tool", .file, "/nope/", .missing))
        XCTAssertThrowsError(try plan("tool", .missing, "/x", .missing)) { XCTAssertEqual(($0 as? UVMError)?.code, .notFound) }
    }

    func testDirectoryRules() throws {
        XCTAssertEqual(try plan("site", .directory, "/srv/new", .missing),
                       .directory(source: Source(directory: "site", member: "."), destination: "/srv/new", create: true))
        XCTAssertEqual(try plan("a/site", .directory, "/srv", .directory),
                       .directory(source: Source(directory: "a", member: "site"), destination: "/srv", create: false))
        XCTAssertEqual(try plan("/a/site/", .directory, "/srv", .directory),
                       .directory(source: Source(directory: "/a", member: "site"), destination: "/srv", create: false))
        XCTAssertEqual(try plan("site", .directory, "/srv", .directory),
                       .directory(source: Source(directory: ".", member: "site"), destination: "/srv", create: false))
        XCTAssertEqual(try plan("/site", .directory, "out", .directory),
                       .directory(source: Source(directory: "/", member: "site"), destination: "out", create: false))
        XCTAssertEqual(try plan("a/site/.", .directory, "/srv", .directory),
                       .directory(source: Source(directory: "a/site/.", member: "."), destination: "/srv", create: false))
        XCTAssertEqual(try plan(".", .directory, "/srv", .directory),
                       .directory(source: Source(directory: ".", member: "."), destination: "/srv", create: false))
        XCTAssertEqual(try plan("/", .directory, "out", .directory),
                       .directory(source: Source(directory: "/", member: "."), destination: "out", create: false))
        XCTAssertEqual(try plan("a/-x", .directory, "/srv", .directory),
                       .directory(source: Source(directory: "a", member: "./-x"), destination: "/srv", create: false))
        XCTAssertThrowsError(try plan("site", .directory, "/etc/hosts", .file)) { XCTAssertEqual(($0 as? UVMError)?.code, .usage) }
    }

    func testTarArguments() {
        XCTAssertEqual(TreeCopy.createArguments(Source(directory: "/a", member: "site")), ["-c", "-C", "/a", "-f", "-", "site"])
        XCTAssertEqual(TreeCopy.extractArguments(into: "/srv"), ["-x", "--no-same-owner", "-C", "/srv", "-f", "-"])
    }

    func testProbe() throws {
        XCTAssertEqual(CopyRules.probeArgv("/x y").last, "/x y")
        XCTAssertEqual(try CopyRules.parseProbe("directory\n"), .directory)
        XCTAssertEqual(try CopyRules.parseProbe("missing\n"), .missing)
        XCTAssertThrowsError(try CopyRules.parseProbe("sh: bad\n"))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-kind-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data().write(to: dir.appendingPathComponent("f"))
        XCTAssertEqual(CopyRules.hostKind(dir.path), .directory)
        XCTAssertEqual(CopyRules.hostKind(dir.appendingPathComponent("f").path), .file)
        XCTAssertEqual(CopyRules.hostKind(dir.appendingPathComponent("none").path), .missing)
    }
}
