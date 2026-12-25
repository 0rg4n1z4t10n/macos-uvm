import Foundation
import XCTest
@testable import UVMCore

final class SharedFoldersTests: XCTestCase {
    let share = Share(hostPath: "/h", tag: "t", readOnly: false)

    func testFeaturesOfTheAgentInThisTree() throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../vmm/guest/agent.c").standardizedFileURL
        let features = BaseAgent.features(agentSource: try String(contentsOf: source, encoding: .utf8))
        for need in BaseAgent.sharesNeed { XCTAssertTrue(features.contains(need), "\(features)") }
        XCTAssertTrue(features.contains("put"), "\(features)")
    }

    func testFeaturesAcrossCStrings() {
        let c = #"snprintf(out, cap, "{\"version\":%d,\"features\":[\"put\",\"get\","\#n\t\t\t"\"connect\"]}", 1);"#
        XCTAssertEqual(BaseAgent.features(agentSource: c), ["put", "get", "connect"])
        XCTAssertEqual(BaseAgent.features(agentSource: "no list"), [])
        XCTAssertEqual(BaseAgent.features(agentSource: #""\"features\":["#), [])
    }

    func testWhatABaseLacks() {
        let hfs = BaseImage.hfsKCBoot
        XCTAssertEqual(BaseAgent.missing(for: [share], layout: hfs, marker: nil), ["connect", "refresh", "writable", "share"])
        XCTAssertEqual(BaseAgent.missing(for: [share], layout: hfs, marker: "put get connect\n"), ["refresh", "writable", "share"])
        XCTAssertEqual(BaseAgent.missing(for: [share], layout: hfs, marker: "put get connect refresh\n"), ["writable", "share"])
        XCTAssertEqual(BaseAgent.missing(for: [share], layout: hfs, marker: "put get connect refresh writable\n"), ["share"])
        XCTAssertEqual(BaseAgent.missing(for: [share], layout: hfs, marker: BaseAgent.marker(["put", "connect", "refresh", "writable", "share"])), [])
        XCTAssertEqual(BaseAgent.missing(for: [], layout: hfs, marker: nil), [])
        XCTAssertEqual(BaseAgent.missing(for: [share], layout: BaseImage.apfsOpenCore, marker: nil), [])
        XCTAssertEqual(BaseAgent.missing(for: [share], layout: nil, marker: nil), [])
        XCTAssertTrue(BaseAgent.remakeNotice(missing: ["refresh"]).hasPrefix("uvm: "))
        XCTAssertFalse(BaseAgent.remakeNotice(missing: ["connect", "refresh"]).contains("\n"))
        XCTAssertTrue(BaseAgent.remakeNotice(missing: ["writable"]).contains("(its agent lacks writable)"))
        XCTAssertTrue(BaseAgent.remakeNotice(missing: ["connect", "refresh", "writable"]).contains("lacks connect, refresh and writable)"))
        XCTAssertTrue(BaseAgent.remakeNotice(missing: ["share"]).contains("(its agent lacks share)"))
    }

    func testMarkerRoundTrip() {
        XCTAssertEqual(BaseAgent.features(marker: BaseAgent.marker(["a", "b"])), ["a", "b"])
        XCTAssertEqual(BaseAgent.features(marker: ""), [])
    }

    func testWhereFoldersGoOnTheRecoveryBase() throws {
        let runner = try Share.parse("/cfg:uvm-runner:ro")
        XCTAssertEqual(runner.tag, "uvm-runner")
        XCTAssertTrue(runner.readOnly)
        XCTAssertEqual(runner.recoveryBaseMountPoint, "/Volumes/uvm-runner")
        XCTAssertEqual(try Share.parse("/src:/Users/me/src").recoveryBaseMountPoint, "/Users/me/src")
    }

    func testMountFailures() {
        let s = Share(hostPath: "/h", tag: "uvm-1", readOnly: false, guestPath: "/src")
        let t = Share(hostPath: "/g", tag: "uvm-2", readOnly: true, guestPath: "/opt/x")
        XCTAssertEqual(Share.mountFailure([s], output: "/src: Read-only file system\n"), "/h can't be shared at /src: /src: Read-only file system")
        XCTAssertEqual(Share.mountFailure([s], output: "no such tag\n"), "/h can't be shared at /src: no such tag")
        XCTAssertEqual(Share.mountFailure([s, t], output: "/opt/x: Permission denied\n"), "/h at /src and /g at /opt/x can't be shared: /opt/x: Permission denied")
        XCTAssertEqual(Share.mountFailure([s], output: ""), "/h can't be shared at /src: the guest's mount failed")
    }

    func testReadOnlySharesReachTheVMM() {
        let spec = DirectBoot.Spec(uvmStart: URL(fileURLWithPath: "/s"), base: URL(fileURLWithPath: "/b"), vmDirectory: URL(fileURLWithPath: "/v"),
                                   shares: [Share(hostPath: "/cfg", tag: "uvm-runner", readOnly: true)], cpus: 1, memoryMB: 1, systemID: "0")
        XCTAssertEqual(spec.startEnvironment(eventsFD: 3)["SHARES"], "uvm-runner=/cfg:ro")
    }

    func testMountCommandsLeaveReadOnlyToTheVMM() {
        let commands = Share.mountCommands([Share(hostPath: "/cfg", tag: "uvm-runner", readOnly: true, guestPath: "/Volumes/uvm-runner")])
        XCTAssertEqual(commands.count, 1)
        XCTAssertFalse(commands[0].argv.contains("-r"))
        XCTAssertTrue(commands[0].argv[2].contains("/sbin/mount_virtiofs \"$1\" \"$2\""))
    }

    func testFoldersOnTheRecoveryBaseAreMadeAndMountedByOneUVMInitShare() throws {
        let src = try Share.parse("/h:/src")
        let commands = Share.mountCommands([src], recoveryBase: true)
        XCTAssertEqual(commands.count, 1)
        XCTAssertEqual(commands[0].argv, ["/usr/local/uvm/uvm-init", "share", src.tag, "/src"])
        XCTAssertEqual(commands[0].shares, [src])
        XCTAssertTrue(Share.mountCommands([src])[0].argv[2].hasPrefix("/bin/mkdir -p \"$2\" && "))
    }

    func testAllFoldersGoInOneCommandOuterFirst() throws {
        let shares = try ["/h:/a/b", "/h:/a:ro", "/h:tag", "/i:/opt/c"].map { try Share.parse($0) }
        let commands = Share.mountCommands(shares, recoveryBase: true)
        XCTAssertEqual(commands.count, 1)
        XCTAssertEqual(commands[0].argv, ["/usr/local/uvm/uvm-init", "share", shares[1].tag, "/a", shares[0].tag, "/a/b", shares[3].tag, "/opt/c"])
        XCTAssertEqual(commands[0].shares.map(\.guestPath), ["/a", "/a/b", "/opt/c"])
        XCTAssertFalse(commands[0].argv.contains("-r"))
        XCTAssertEqual(Share.mountCommands(shares).count, 3)
        XCTAssertTrue(Share.mountCommands([try Share.parse("/h:tag")], recoveryBase: true).isEmpty)
    }
}
