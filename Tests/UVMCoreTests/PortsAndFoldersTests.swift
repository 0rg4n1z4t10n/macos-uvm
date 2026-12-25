import Foundation
import XCTest
@testable import UVMCore

final class PublishedPortTests: XCTestCase {
    func one(_ text: String) throws -> String {
        let ports = try PublishedPort.parse(text)
        XCTAssertEqual(ports.count, 1, text)
        return ports[0].description
    }

    func testDockersForms() throws {
        XCTAssertEqual(try one("8080:80"), "127.0.0.1:8080:80")
        XCTAssertEqual(try one("127.0.0.1:8080:80"), "127.0.0.1:8080:80")
        XCTAssertEqual(try one("0.0.0.0:8080:80/tcp"), "0.0.0.0:8080:80")
        XCTAssertEqual(try one("80"), "127.0.0.1:0:80")
        XCTAssertEqual(try one("192.168.1.5::80"), "192.168.1.5:0:80")
        XCTAssertEqual(try one("[::1]:8080:80"), "[::1]:8080:80")
        XCTAssertEqual(try one("[::1]::80"), "[::1]:0:80")
        XCTAssertEqual(try PublishedPort.parse("8000-8002:9000-9002").map(\.description),
                       ["127.0.0.1:8000:9000", "127.0.0.1:8001:9001", "127.0.0.1:8002:9002"])
        XCTAssertEqual(try PublishedPort.parse("90-91").map(\.hostPort), [0, 0])
    }

    func testRefusals() {
        for bad in ["", ":", "80:", "a:80", "8080:0", "8080:65536", "8080:80/udp", "localhost:8080:80", "1:2:3:4", "::1:8080:80", "[::1]:80",
                    "[::1:8080:80", "[127.0.0.1]:8080:80", "8000-8001:80", "8002-8000:80-82", "+80:80", "8080:-80", "0-1:80-81", "8080:80-", "8080:٣"] {
            XCTAssertThrowsError(try PublishedPort.parse(bad), bad) { XCTAssertEqual(($0 as? UVMError)?.code, .usage) }
        }
    }

    func testRoundTrip() throws {
        let ports = try ["8080:80", "[::]:0:22"].flatMap(PublishedPort.parse)
        XCTAssertEqual(try ports.flatMap { try PublishedPort.parse($0.description) }, ports)
        XCTAssertEqual(ports[1].hostAddress, "[::]:0")
    }

    func testTheVMMsLines() {
        let log = "uvm-vmm: port 127.0.0.1:49152 -> 80\nkcboot: x\nuvm-vmm: port [::1]:8080 -> 81\nuvm-vmm: port x\n"
        XCTAssertEqual(DirectBoot.publishedPorts(log: log).map(\.description), ["127.0.0.1:49152:80", "[::1]:8080:81"])
        XCTAssertEqual(DirectBoot.portFailure(log: "a\nuvm-vmm: cannot publish port 127.0.0.1:80: Permission denied\n"),
                       "cannot publish port 127.0.0.1:80: Permission denied")
        XCTAssertEqual(DirectBoot.Exit(code: 15), .portTaken)
        XCTAssertFalse(DirectBoot.Exit.portTaken.retryable)
    }
}

final class SharedFolderTests: XCTestCase {
    func testDockersForm() throws {
        let share = try Share.parse("/tmp/src:/work//src/:ro")
        XCTAssertEqual(share.hostPath, "/tmp/src")
        XCTAssertEqual(share.guestPath, "/work/src")
        XCTAssertTrue(share.readOnly)
        XCTAssertLessThanOrEqual(share.tag.utf8.count, 36)
        XCTAssertEqual(share.tag, try Share.parse("/elsewhere:/work/src").tag, "one folder of the guest has one tag")
        XCTAssertNotEqual(share.tag, try Share.parse("/tmp/src:/work/src2").tag)
        XCTAssertFalse(try Share.parse("/tmp/src:/work").readOnly)
        XCTAssertNil(try Share.parse("/tmp/src:work").guestPath)
        XCTAssertEqual(try Share.parse("sub:/work", relativeTo: URL(fileURLWithPath: "/base", isDirectory: true)).hostPath, "/base/sub")
        XCTAssertEqual(try Share.parse(".:/work", relativeTo: URL(fileURLWithPath: "/base", isDirectory: true)).hostPath, "/base")
        for bad in ["/tmp:/", "/tmp:/a/../b", "/tmp:/a:rx", ":/a", "", "/tmp:a/b", "/tmp:/a\n/b"] {
            XCTAssertThrowsError(try Share.parse(bad), bad)
        }
    }

    func testOuterFoldersAreMountedFirst() throws {
        let shares = try ["/tmp:/a/b", "/tmp:/a", "/tmp:tag"].map { try Share.parse($0) }
        XCTAssertEqual(Share.mountCommands(shares).map { $0.argv.last }, ["/a", "/a/b"])
    }

    func testStartEnvironment() throws {
        let file = URL(fileURLWithPath: "/x")
        let spec = DirectBoot.Spec(uvmStart: file, base: file, vmDirectory: file,
                                   shares: [Share(hostPath: "/a b", tag: "s", readOnly: false), Share(hostPath: "/c", tag: "r", readOnly: true),
                                            Share(hostPath: "/d:ro", tag: "d", readOnly: false)],
                                   ports: try PublishedPort.parse("8080:80") + PublishedPort.parse("81"), cpus: 1, memoryMB: 1, systemID: "00")
        XCTAssertEqual(spec.startEnvironment(eventsFD: 3)["SHARES"], "s=/a b\nr=/c:ro\nd=/d:ro/")
        XCTAssertEqual(spec.startEnvironment(eventsFD: 3)["PORTS"], "127.0.0.1:8080:80 127.0.0.1:0:81")
        let none = DirectBoot.Spec(uvmStart: file, base: file, vmDirectory: file, cpus: 1, memoryMB: 1, systemID: "00", environment: ["PORTS": "1:1"])
        XCTAssertEqual(none.startEnvironment(eventsFD: 3)["PORTS"], "")
        XCTAssertEqual(none.startEnvironment(eventsFD: 3)["SHARES"], "")
    }
}

final class RunDefaultsTests: XCTestCase {
    let dir = URL(fileURLWithPath: "/project", isDirectory: true)

    func testManifest() throws {
        let m = try BuildManifest.parse("from: recovery\nports: [22:22, 8080, '127.0.0.1:1:2']\nvolumes:\n  - .:/src:ro\n  - /opt:/opt", baseDirectory: dir)
        XCTAssertEqual(m.run.ports.map(\.description), ["127.0.0.1:22:22", "127.0.0.1:0:8080", "127.0.0.1:1:2"])
        XCTAssertEqual(m.run.shares.map(\.hostPath), ["/project", "/opt"])
        XCTAssertEqual(m.run.shares.map(\.guestPath), ["/src", "/opt"])
        XCTAssertTrue(try BuildManifest.parse("from: recovery", baseDirectory: dir).run.isEmpty)
        for bad in ["ports: 80", "ports: [[80]]", "ports: ['80/udp']", "volumes: {a: b}", "volumes: ['/a:/b:/c']"] {
            XCTAssertThrowsError(try BuildManifest.parse("from: recovery\n" + bad, baseDirectory: dir), bad)
        }
    }

    func testTheCommandLineGoesFirst() throws {
        let defaults = RunDefaults(ports: try ["8080:80", "2222:22"].flatMap(PublishedPort.parse), shares: [try Share.parse("/a:/src")])
        let merged = defaults.merged(ports: try PublishedPort.parse("9090:80"), shares: [try Share.parse("/b:/src:ro"), try Share.parse("/c:/c")])
        XCTAssertEqual(merged.ports.map(\.description), ["127.0.0.1:2222:22", "127.0.0.1:9090:80"])
        XCTAssertEqual(merged.shares.map(\.hostPath), ["/b", "/c"])
    }

    func testKeptWithTheLocalImageOnly() throws {
        let meta = ImageMeta(reference: "a:1", run: RunDefaults(ports: try PublishedPort.parse("8080:80")))
        let data = try JSON.encoder().encode(meta)
        XCTAssertEqual(try JSON.decoder().decode(ImageMeta.self, from: data).run, meta.run)
        XCTAssertNil(ImageMeta(reference: "a:1", run: RunDefaults()).run)
        XCTAssertFalse(String(decoding: try JSON.encoder().encode(VMConfig()), as: UTF8.self).contains("ports"))
        let old = #"{"name":"i","image":"a:1","created":"2026-01-01T00:00:00Z","ephemeral":false,"shares":[{"hostPath":"/a","tag":"t","readOnly":true}]}"#
        XCTAssertNil(try JSON.decoder().decode(InstanceMeta.self, from: Data(old.utf8)).ports)
    }
}
