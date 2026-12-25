import Foundation
import XCTest
@testable import UVMCore

final class VMPauseTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-pause-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
    }

    /// A stand-in for uvm-vmm-core: `onPause` runs on SIGUSR1, and SIGUSR2 removes the file as the core does.
    private func core(_ pause: VMPause, onPause: String) throws -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "trap '\(onPause)' USR1; trap 'rm -f \"$UVM_VMM_PAUSED\"' USR2; echo up > \"$UVM_VMM_PAUSED.up\"; while :; do sleep 0.02; done"]
        p.environment = ProcessInfo.processInfo.environment.merging(pause.environment) { _, ours in ours }
        try p.run()
        let deadline = Date().addingTimeInterval(5)
        while access(pause.marker.path + ".up", F_OK) != 0, Date() < deadline { usleep(10_000) }
        return p
    }

    private func stop(_ p: Process) {
        p.terminate()
        p.waitUntilExit()
    }

    func testEnvironmentNamesTheFileInTheVMFolder() {
        let pause = VMPause(directory: URL(fileURLWithPath: "/tmp/uvm-501/abc"))
        XCTAssertEqual(pause.environment, ["UVM_VMM_PAUSED": "/tmp/uvm-501/abc/paused"])
    }

    func testOKOnlyOnceTheCoreMadeTheFile() throws {
        let pause = VMPause(directory: dir, timeout: 5)
        let p = try core(pause, onPause: "sleep 0.3; touch \"$UVM_VMM_PAUSED\"")
        defer { stop(p) }
        FileManager.default.createFile(atPath: pause.marker.path, contents: nil)
        let t0 = Date()
        XCTAssertEqual(pause.pause(pid: p.processIdentifier), "OK")
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(t0), 0.25, "a file left from an earlier pause doesn't count")
        XCTAssertTrue(pause.isPaused)
        XCTAssertEqual(pause.resume(pid: p.processIdentifier), "OK")
        XCTAssertFalse(pause.isPaused)
    }

    func testErrWhenTheVMDoesNotComeToRest() throws {
        let pause = VMPause(directory: dir, timeout: 0.5)
        let p = try core(pause, onPause: ":")
        defer { stop(p) }
        let t0 = Date()
        XCTAssertEqual(pause.pause(pid: p.processIdentifier), VMPause.restless)
        XCTAssertLessThan(Date().timeIntervalSince(t0), 3)
        XCTAssertFalse(pause.isPaused)
    }

    func testErrWhenTheCoreIsGone() throws {
        let pause = VMPause(directory: dir, timeout: 5)
        XCTAssertEqual(pause.pause(pid: nil), "ERR the VMM is not running")
        XCTAssertEqual(pause.resume(pid: nil), "ERR the VMM is not running")
        let p = try core(pause, onPause: "exit 0")
        let t0 = Date()
        XCTAssertTrue(pause.pause(pid: p.processIdentifier).hasPrefix("ERR"))
        XCTAssertLessThan(Date().timeIntervalSince(t0), 4)
        p.waitUntilExit()
    }
}
