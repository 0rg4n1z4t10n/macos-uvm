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
        let m = try BuildManifest.parse("from: ipsw:latest\nports: [22:22, 8080, '127.0.0.1:1:2']\nvolumes:\n  - .:/src:ro\n  - /opt:/opt", baseDirectory: dir)
        XCTAssertEqual(m.run.ports.map(\.description), ["127.0.0.1:22:22", "127.0.0.1:0:8080", "127.0.0.1:1:2"])
        XCTAssertEqual(m.run.shares.map(\.hostPath), ["/project", "/opt"])
        XCTAssertEqual(m.run.shares.map(\.guestPath), ["/src", "/opt"])
        XCTAssertTrue(try BuildManifest.parse("from: recovery", baseDirectory: dir).run.isEmpty)
        XCTAssertEqual(try BuildManifest.parse("from: recovery\nports: [8080:80]", baseDirectory: dir).run.ports.count, 1)
        XCTAssertThrowsError(try BuildManifest.parse("from: recovery\nvolumes: ['.:/src']", baseDirectory: dir)) {
            XCTAssertTrue("\($0)".contains("uvm cp"), "\($0)")
        }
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

final class PortsAndFoldersChecksTests: XCTestCase {
    func testUnpublished() throws {
        let asked = try ["8080:80", "81", "82", "9000:80"].flatMap(PublishedPort.parse)
        let all = try ["127.0.0.1:8080:80", "127.0.0.1:49152:81", "127.0.0.1:49153:82", "127.0.0.1:9000:80"].flatMap(PublishedPort.parse)
        XCTAssertEqual(PublishedPort.unpublished(asked, in: all), [])
        XCTAssertEqual(PublishedPort.unpublished(asked, in: []).count, 4)
        XCTAssertEqual(PublishedPort.unpublished(asked, in: Array(all.dropLast())).map(\.description), ["127.0.0.1:9000:80"])
        XCTAssertEqual(PublishedPort.unpublished(try PublishedPort.parse("80") + PublishedPort.parse("8080:80"),
                                                 in: try PublishedPort.parse("127.0.0.1:8080:80")).map(\.description), ["127.0.0.1:0:80"])
    }

    func testOneFolderForOnePlace() throws {
        XCTAssertNoThrow(try Share.requireDistinct(try ["/a:/src", "/b:/src2", "/c:tag"].map { try Share.parse($0) }))
        for pair in [["/a:/src", "/b:/src/"], ["/a:tag", "/b:tag:ro"]] {
            XCTAssertThrowsError(try Share.requireDistinct(try pair.map { try Share.parse($0) }), "\(pair)") {
                XCTAssertEqual(($0 as? UVMError)?.code, .usage)
            }
        }
        XCTAssertEqual(try Share.parse("/a:/src:ro").argument, "/a:/src:ro")
    }
}

/// ports: and volumes: name this Mac's ports and folders: they stay in image.json, and push uploads neither.
final class PushLeavesRunDefaultsOutTests: XCTestCase {
    var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-test-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: home) }

    static let hostFolder = "/Users/someone/private-project-src"
    static let run = RunDefaults(ports: try! ["18080:80", "0.0.0.0:2222:22"].flatMap(PublishedPort.parse),
                                 shares: [Share(hostPath: hostFolder, tag: "uvm-0123456789abcdef", readOnly: false, guestPath: "/src")])

    func builtImage(_ store: Store, _ ref: String) throws -> LocalImage {
        let src = try makeFakeBundle(at: home.appendingPathComponent("src-\(UUID().uuidString)"), diskSize: 4 * 1024 * 1024)
        let reference = try ImageReference(parsing: ref)
        return try store.saveImage(from: src, as: reference, meta: ImageMeta(reference: reference.description, run: Self.run))
    }

    static func assertNothingOfThisMac(_ text: String, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        for word in ["private-project-src", "hostPort", "guestPort", "hostPath", "guestPath", "0.0.0.0", "\"ports\"", "\"shares\"", "\"run\""] {
            XCTAssertFalse(text.contains(word), "\(what) has \(word): \(text)", file: file, line: line)
        }
    }

    func testWhatPushUploads() throws {
        let store = try Store(paths: UVMPaths(home: home))
        let image = try builtImage(store, "local/with-run:1")
        let local = try String(contentsOf: image.bundle.url.appendingPathComponent(BundleFile.imageMeta), encoding: .utf8)
        XCTAssertTrue(local.contains("private-project-src") && local.contains("18080"), "kept on this Mac: \(local)")
        XCTAssertEqual(try store.image(image.reference).meta.run, Self.run)

        let config = try image.bundle.config()
        let sources = try ImageTransfer.pushSources(bundle: image.bundle, config: config)
        let (data, annotations) = try ImageTransfer.pushedConfig(config, diskSizes: sources.map { ($0.name, 4 * 1024 * 1024) })
        Self.assertNothingOfThisMac(String(decoding: data, as: UTF8.self), "the image config")
        Self.assertNothingOfThisMac(annotations.map { "\($0.key)=\($0.value)" }.joined(separator: "\n"), "the manifest's annotations")
        XCTAssertEqual(annotations["test"], "yes")
        XCTAssertNil(try JSON.decoder().decode(VMConfig.self, from: data).macAddress)
    }

    /// End to end against a registry (UVM_TEST_REGISTRY): every blob and manifest the push stored, and the image pulled back.
    func testPushAndPullThroughARegistry() async throws {
        guard let registry = ProcessInfo.processInfo.environment["UVM_TEST_REGISTRY"] else { throw XCTSkip("UVM_TEST_REGISTRY not set") }
        let store = try Store(paths: UVMPaths(home: home))
        let ref = try ImageReference(parsing: "\(registry)/uvm-test/run-defaults:\(UUID().uuidString.prefix(8).lowercased())")
        let image = try builtImage(store, ref.description)
        let digest = try await ImageTransfer().push(bundle: image.bundle, to: ref)

        let client = try RegistryClient(reference: ref)
        let index = try await client.fetchRaw(reference: ref.reference)
        let raw = try XCTUnwrap(index)
        Self.assertNothingOfThisMac(String(decoding: raw.data, as: UTF8.self), "the index")
        let (manifest, fetched, rawManifest) = try await client.fetchManifest(reference: ref.reference, arch: Arch.arm64)
        XCTAssertEqual(fetched, digest)
        Self.assertNothingOfThisMac(String(decoding: rawManifest, as: UTF8.self), "the manifest")
        let configBlob = try await client.fetchBlob(manifest.config)
        Self.assertNothingOfThisMac(String(decoding: configBlob, as: UTF8.self), "the config blob")
        for layer in manifest.layers where layer.mediaType == MediaType.auxStorage {
            let blob = try await client.fetchBlob(layer)
            Self.assertNothingOfThisMac(String(decoding: blob, as: UTF8.self), "the auxiliary storage")
        }

        let other = try Store(paths: UVMPaths(home: home.appendingPathComponent("other")))
        let staging = try other.paths.makeTemporaryDirectory(prefix: "pull")
        _ = try await ImageTransfer().pull(ref, into: staging, arch: Arch.arm64)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staging.appendingPathComponent(BundleFile.imageMeta).path))
        let pulled = try other.commitImage(from: staging, as: ref, meta: ImageMeta(reference: ref.description, manifestDigest: digest))
        XCTAssertNil(pulled.meta.run)
    }
}
