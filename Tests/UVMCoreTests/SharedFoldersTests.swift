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
        XCTAssertEqual(BaseAgent.missing(for: [share], layout: hfs, marker: nil), ["connect", "refresh"])
        XCTAssertEqual(BaseAgent.missing(for: [share], layout: hfs, marker: "put get connect\n"), ["refresh"])
        XCTAssertEqual(BaseAgent.missing(for: [share], layout: hfs, marker: BaseAgent.marker(["put", "connect", "refresh"])), [])
        XCTAssertEqual(BaseAgent.missing(for: [], layout: hfs, marker: nil), [])
        XCTAssertEqual(BaseAgent.missing(for: [share], layout: BaseImage.apfsOpenCore, marker: nil), [])
        XCTAssertEqual(BaseAgent.missing(for: [share], layout: nil, marker: nil), [])
        XCTAssertTrue(BaseAgent.remakeNotice(missing: ["refresh"]).hasPrefix("uvm: "))
        XCTAssertFalse(BaseAgent.remakeNotice(missing: ["connect", "refresh"]).contains("\n"))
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
        let ro = Share.mountFailure(s, output: "mkdir: /src: Read-only file system\n")
        XCTAssertTrue(ro.hasPrefix("/h can't be shared at /src: mkdir: /src: Read-only file system (the guest's / is read-only"), ro)
        XCTAssertEqual(Share.mountFailure(s, output: "no such tag\n"), "/h can't be shared at /src: no such tag")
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
}
