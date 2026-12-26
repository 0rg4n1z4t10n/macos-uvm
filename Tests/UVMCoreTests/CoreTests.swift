import Foundation
import XCTest
@testable import UVMCore

final class ReferenceTests: XCTestCase {
    func testRemoteReference() throws {
        let r = try ImageReference(parsing: "ghcr.io/0rg4n1z4t10n/macos-runner:15.2")
        XCTAssertEqual(r.registry, "ghcr.io")
        XCTAssertEqual(r.repository, "0rg4n1z4t10n/macos-runner")
        XCTAssertEqual(r.tag, "15.2")
        XCTAssertEqual(r.description, "ghcr.io/0rg4n1z4t10n/macos-runner:15.2")
    }

    func testLocalAndDefaults() throws {
        let r = try ImageReference(parsing: "ci/xcode")
        XCTAssertNil(r.registry)
        XCTAssertEqual(r.tag, "latest")
        XCTAssertThrowsError(try r.requireRemote())
        let p = try ImageReference(parsing: "localhost:5000/a/b")
        XCTAssertEqual(p.registry, "localhost:5000")
        XCTAssertEqual(p.tag, "latest")
    }

    func testDigest() throws {
        let d = "sha256:" + String(repeating: "a", count: 64)
        let r = try ImageReference(parsing: "ghcr.io/x/y@\(d)")
        XCTAssertEqual(r.digest, d)
        XCTAssertNil(r.tag)
        XCTAssertEqual(r.reference, d)
    }

    func testInvalid() {
        XCTAssertThrowsError(try ImageReference(parsing: "Upper/Case"))
        XCTAssertThrowsError(try ImageReference(parsing: "a//b"))
        XCTAssertThrowsError(try ImageReference(parsing: "ghcr.io/x/y@sha256:short"))
    }

    func testStorageKeyIsUnique() throws {
        let a = try ImageReference(parsing: "ghcr.io/a/b:c").storageKey
        let b = try ImageReference(parsing: "ghcr.io/a_b:c").storageKey
        XCTAssertFalse(a.contains("/"))
        XCTAssertNotEqual(a, try ImageReference(parsing: "ghcr.io/a/b:d").storageKey)
        _ = b
    }
}

final class SizeTests: XCTestCase {
    func testParse() throws {
        XCTAssertEqual(try ByteSize.parse("8G"), 8 * 1024 * 1024 * 1024)
        XCTAssertEqual(try ByteSize.parse("8GiB"), 8 * 1024 * 1024 * 1024)
        XCTAssertEqual(try ByteSize.parse("1GB"), 1_000_000_000)
        XCTAssertEqual(try ByteSize.parse("512"), 512)
        XCTAssertEqual(try ByteSize.parse("1.5m"), 1_572_864)
        XCTAssertThrowsError(try ByteSize.parse("12 parsecs"))
    }

    func testFormat() {
        XCTAssertEqual(ByteSize.format(1024 * 1024 * 1024), "1 GiB")
        XCTAssertEqual(ByteSize.format(1536), "1.5 KiB")
    }
}

final class ManifestTests: XCTestCase {
    let base = URL(fileURLWithPath: "/tmp/ctx")

    func testFullManifest() throws {
        let m = try BuildManifest.parse("""
        apiVersion: uvm/v1alpha1
        kind: Image
        from: ghcr.io/0rg4n1z4t10n/macos-base:15
        cpus: 6
        memory: 12GiB
        disk: 100G
        display: 1280x800
        user:
          name: runner
          password: secret
          autologin: false
        env:
          CI: true
        labels:
          org.opencontainers.image.source: https://github.com/0rg4n1z4t10n/macos-uvm
        provision:
          - run: echo hello
          - script: ../runner/guest/install-runner.sh
            env: { RUNNER_USER: runner }
            args: [--fast]
          - copy: { src: files, dst: /usr/local/share/files }
            user: runner
          - reboot: true
          - plain string step
        """, baseDirectory: base)
        XCTAssertEqual(m.source, .image(try ImageReference(parsing: "ghcr.io/0rg4n1z4t10n/macos-base:15")))
        XCTAssertEqual(m.cpus, 6)
        XCTAssertEqual(m.memory, 12 * 1024 * 1024 * 1024)
        XCTAssertEqual(m.disk, 100 * 1024 * 1024 * 1024)
        XCTAssertEqual(m.display, VMConfig.Display(width: 1280, height: 800))
        XCTAssertEqual(m.user.name, "runner")
        XCTAssertFalse(m.user.autologin)
        XCTAssertEqual(m.env["CI"], "true")
        XCTAssertEqual(m.steps.count, 5)
        XCTAssertEqual(m.steps[1], .script(path: "../runner/guest/install-runner.sh", args: ["--fast"], env: ["RUNNER_USER": "runner"], user: nil))
        XCTAssertEqual(m.steps[2], .copy(src: "files", dst: "/usr/local/share/files", user: "runner"))
        XCTAssertEqual(m.steps[3], .reboot)
        XCTAssertEqual(m.steps[4], .run(command: "plain string step", env: [:], user: nil))
        XCTAssertEqual(m.resolve("../runner/x.sh").path, "/tmp/runner/x.sh")
    }

    func testIPSWSources() throws {
        XCTAssertEqual(try BuildManifest.parse("from: ipsw:latest", baseDirectory: base).source, .ipsw(nil, sha256: nil))
        XCTAssertEqual(try BuildManifest.parse("from: ipsw", baseDirectory: base).source, .ipsw(nil, sha256: nil))
        XCTAssertEqual(try BuildManifest.parse("from: ipsw:https://example.com/a.ipsw#sha256=ab", baseDirectory: base).source,
                       .ipsw("https://example.com/a.ipsw", sha256: "ab"))
    }

    func testMinimalBaseSteps() throws {
        let m = try BuildManifest.parse("""
        from: disk:./base
        provision:
          - offline: ./strip.sh
          - offline: |
              rm -rf "$UVM_DATA/Library/Caches/*"
          - disable: [system/com.apple.metadata.mds, user/com.apple.Siri.agent, com.apple.photoanalysisd]
          - disable: com.apple.ReportCrash
        """, baseDirectory: base)
        XCTAssertEqual(m.source, .bundle("./base"))
        XCTAssertEqual(m.steps[0], .offline(script: "./strip.sh", command: nil, env: [:]))
        XCTAssertEqual(m.steps[1], .offline(script: nil, command: "rm -rf \"$UVM_DATA/Library/Caches/*\"\n", env: [:]))
        XCTAssertEqual(m.steps[2], .disable(labels: ["system/com.apple.metadata.mds", "user/com.apple.Siri.agent", "com.apple.photoanalysisd"]))
        XCTAssertEqual(m.steps[3], .disable(labels: ["com.apple.ReportCrash"]))
        XCTAssertThrowsError(try BuildManifest.parse("from: ipsw\nprovision:\n  - disable: [gui/x]", baseDirectory: base))
    }

    func testSIP() throws {
        let m = try BuildManifest.parse("from: ipsw\nsip: disabled\nrecovery: [wait 5, key cmd+shift+t, type csrutil disable]", baseDirectory: base)
        XCTAssertEqual(m.sipEnabled, false)
        XCTAssertEqual(m.recoveryScript, ["wait 5", "key cmd+shift+t", "type csrutil disable"])
        XCTAssertNil(try BuildManifest.parse("from: ipsw", baseDirectory: base).sipEnabled)
        XCTAssertThrowsError(try BuildManifest.parse("from: ipsw\nsip: maybe", baseDirectory: base))
    }

    func testErrors() {
        XCTAssertThrowsError(try BuildManifest.parse("cpus: 2", baseDirectory: base))
        XCTAssertThrowsError(try BuildManifest.parse("from: ipsw\nbogus: 1", baseDirectory: base))
        XCTAssertThrowsError(try BuildManifest.parse("from: ipsw\nprovision:\n  - nothing: 1", baseDirectory: base))
        XCTAssertThrowsError(try BuildManifest.parse("from: ipsw\nkind: Pod", baseDirectory: base))
    }
}

final class ProtocolTests: XCTestCase {
    func testFrameRoundTrip() throws {
        let frame = try Frame.json(.request, AgentProtocol.Request(op: .exec, argv: ["/bin/echo", "hi"], tty: true))
        var buffer = frame.encoded()
        buffer.append(Frame(.stdin, Data("abc".utf8)).encoded())
        let (first, used) = try XCTUnwrap(Frame.parse(buffer))
        XCTAssertEqual(first.type, .request)
        XCTAssertEqual(try first.decode(AgentProtocol.Request.self).argv, ["/bin/echo", "hi"])
        let rest = buffer.subdata(in: used..<buffer.count)
        let (second, _) = try XCTUnwrap(Frame.parse(rest))
        XCTAssertEqual(second, Frame(.stdin, Data("abc".utf8)))
        XCTAssertNil(try Frame.parse(rest.prefix(4)))
    }

    func testChallengeParsing() {
        let (scheme, params) = RegistryClient.parseChallenge(#"Bearer realm="https://ghcr.io/token",service="ghcr.io",scope="repository:a/b:pull""#)
        XCTAssertEqual(scheme, "bearer")
        XCTAssertEqual(params["realm"], "https://ghcr.io/token")
        XCTAssertEqual(params["service"], "ghcr.io")
        XCTAssertEqual(params["scope"], "repository:a/b:pull")
    }

    func testLeases() {
        let text = """
        {
        \tname=old
        \tip_address=192.168.64.2
        \thw_address=1,a:b:c:d:e:f
        \tlease=0x5f000000
        }
        {
        \tname=new
        \tip_address=192.168.64.7
        \thw_address=1,a:b:c:d:e:f
        \tlease=0x6f000000
        }
        """
        XCTAssertEqual(DHCPLeases.ip(forMAC: "0a:0b:0c:0d:0e:0f", leases: text), "192.168.64.7")
        XCTAssertNil(DHCPLeases.ip(forMAC: "00:00:00:00:00:01", leases: text))
    }

    func testShareParsing() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("share-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertEqual(try Share.parse("\(dir.path):uvm-runner:ro"), Share(hostPath: dir.path, tag: "uvm-runner", readOnly: true))
        XCTAssertEqual(try Share.parse(dir.path).tag, dir.lastPathComponent)
        XCTAssertFalse(try Share.parse("\(dir.path):x:rw").readOnly)
        XCTAssertThrowsError(try Share.parse("/does/not/exist:x").requireFolder())
    }

    func testMACAddress() {
        let mac = VMConfig.randomMACAddress()
        let first = UInt8(mac.prefix(2), radix: 16)!
        XCTAssertEqual(first & 0x02, 0x02, "locally administered")
        XCTAssertEqual(first & 0x01, 0, "unicast")
        XCTAssertEqual(mac.split(separator: ":").count, 6)
    }
}
