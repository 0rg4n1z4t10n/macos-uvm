import Foundation
import XCTest
@testable import UVMCore
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

private final class GuestShell {
    let process = Process()
    let input = Pipe()
    let output = Pipe()
    let dir: URL
    let shell: SerialShell
    let grouped: Bool

    init() throws {
        signal(SIGPIPE, SIG_IGN)
        let script = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("vmm/recovery/shell.sh").path
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-shell-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        grouped = FileManager.default.isExecutableFile(atPath: "/usr/bin/setsid")
        if grouped {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/setsid")
            process.arguments = ["bash", script]
        } else {
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [script]
        }
        var env = ProcessInfo.processInfo.environment
        env["UVM_CONSOLE"] = "/dev/stdin"
        env["UVM_SHELL_DIR"] = dir.appendingPathComponent("spool").path
        process.environment = env
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output
        let fd = input.fileHandleForWriting.fileDescriptor
        shell = SerialShell(write: { line in try? FD.writeAll(fd, Data((line + "\n").utf8)) })
        try process.run()
        let readFD = output.fileHandleForReading.fileDescriptor
        let shell = self.shell
        Thread.detachNewThread {
            var pending = Data()
            while let chunk = try? FD.read(readFD, max: 65536) {
                pending.append(chunk)
                while let nl = pending.firstIndex(of: 10) {
                    shell.feed(String(decoding: pending[pending.startIndex..<nl], as: UTF8.self))
                    pending.removeSubrange(pending.startIndex...nl)
                }
            }
        }
        try shell.waitReady(timeout: 20)
    }

    func stop() {
        kill(grouped ? -process.processIdentifier : process.processIdentifier, SIGKILL)
        try? FileManager.default.removeItem(at: dir)
    }
}

private final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func append(_ d: Data) { lock.lock(); data.append(d); lock.unlock() }
    var text: String { lock.lock(); defer { lock.unlock() }; return String(decoding: data, as: UTF8.self) }
}

final class SerialShellTests: XCTestCase {
    private var guest: GuestShell!

    override func setUpWithError() throws {
        guest = try GuestShell()
    }

    override func tearDown() {
        guest?.stop()
        guest = nil
    }

    private func run(_ script: String, timeout: Int = 30) throws -> (Int32, [String]) {
        var lines: [String] = []
        let rc = try guest.shell.run(Data(script.utf8), timeout: timeout) { lines.append($0) }
        return (rc, lines)
    }

    func testReadyAndPing() throws {
        XCTAssertTrue(guest.shell.isReady)
        try guest.shell.ping(timeout: 10)
        try guest.shell.ping(timeout: 10)
    }

    func testSilentConsoleFailsClearly() {
        let silent = SerialShell(write: { _ in })
        XCTAssertFalse(silent.isReady)
        XCTAssertThrowsError(try silent.ping(timeout: 0.5)) { XCTAssertTrue("\($0)".contains("did not answer a ping"), "\($0)") }
        XCTAssertThrowsError(try silent.waitReady(timeout: 0.5)) { XCTAssertTrue("\($0)".contains("did not start"), "\($0)") }
    }

    func testRunOutputAndExitCodes() throws {
        let (ok, lines) = try run("echo one\necho two >&2\nprintf '  spaced \\\\ line\\n'\necho\necho last\n")
        XCTAssertEqual(ok, 0)
        XCTAssertEqual(lines, ["one", "two", "  spaced \\ line", "", "last"])
        let (failed, none) = try run("exit 7")
        XCTAssertEqual(failed, 7)
        XCTAssertEqual(none, [])
    }

    func testTimeout() throws {
        let started = Date()
        let (rc, lines) = try run("echo start\nsleep 30\necho never\n", timeout: 2)
        XCTAssertEqual(rc, 124)
        XCTAssertEqual(lines, ["start"])
        XCTAssertLessThan(Date().timeIntervalSince(started), 20)
        try guest.shell.ping(timeout: 10)
    }

    func testMultiChunkScript() throws {
        let long = String(repeating: "abcdefghij", count: 150)
        let script = "x='\(long)'\necho ${#x}\necho \"$x\"\n"
        XCTAssertGreaterThan(Data(script.utf8).base64EncodedString().count, SerialShell.chunkSize * 2)
        let (rc, lines) = try run(script)
        XCTAssertEqual(rc, 0)
        XCTAssertEqual(lines, ["1500", long])
    }

    func testPutBinaryFile() throws {
        var payload = Data((0...255).map { UInt8($0) })
        for i in 0..<3000 { payload.append(UInt8((i * 7919) & 0xFF)) }
        XCTAssertGreaterThan(payload.base64EncodedString().count, SerialShell.chunkSize * 4)
        let path = guest.dir.appendingPathComponent("sub dir/it's.bin").path
        try guest.shell.put(payload, to: path)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), payload)
        let (rc, lines) = try run("wc -c < \(AgentBridge.quote(path)) | tr -d ' '\nod -An -tx1 -v \(AgentBridge.quote(path)) | tr -d ' \\n'; echo\n")
        XCTAssertEqual(rc, 0)
        XCTAssertEqual(lines.first, "\(payload.count)")
        XCTAssertEqual(lines.last, payload.map { String(format: "%02x", $0) }.joined())
        try guest.shell.put(Data(), to: path)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), Data())
    }

    private func bridge() throws -> FrameChannel {
        var fds: [Int32] = [0, 0]
        #if canImport(Darwin)
        let kind = SOCK_STREAM
        #else
        let kind = Int32(SOCK_STREAM.rawValue)
        #endif
        XCTAssertEqual(socketpair(AF_UNIX, kind, 0, &fds), 0)
        let server = FrameChannel(fd: fds[0])
        let shell = guest.shell
        Thread.detachNewThread {
            AgentBridge.serve(server, shell: shell, info: AgentProtocol.Info(version: 1, osVersion: "recovery", hostname: "uvm-test"))
        }
        return FrameChannel(fd: fds[1])
    }

    func testBridgePing() throws {
        let info = try AgentClient.ping(try bridge())
        XCTAssertEqual(info.hostname, "uvm-test")
        XCTAssertEqual(info.osVersion, "recovery")
    }

    func testBridgeExec() throws {
        let out = Collected()
        let request = AgentProtocol.Request(op: .exec, argv: ["sh", "-c", "echo \"$GREETING in $(pwd)\"; echo err >&2; printf partial; exit 5"],
                                            env: ["GREETING": "it's me"], user: "nobody", cwd: guest.dir.path)
        let rc = try AgentClient.exec(try bridge(), request, io: .init(stdin: nil, stdout: out.append, stderr: { _ in }), stdinData: Data())
        XCTAssertEqual(rc, 5)
        let dir = guest.dir.resolvingSymlinksInPath().path
        XCTAssertTrue(["it's me in \(guest.dir.path)\nerr\npartial\n", "it's me in \(dir)\nerr\npartial\n"].contains(out.text), out.text)
    }

    func testBridgeExecWithStdin() throws {
        let out = Collected()
        let stdin = Data((0..<2000).map { "line \($0)\n" }.joined().utf8)
        let request = AgentProtocol.Request(op: .exec, argv: ["sh", "-c", "wc -l | tr -d ' '"])
        let rc = try AgentClient.exec(try bridge(), request, io: .init(stdin: nil, stdout: out.append, stderr: { _ in }), stdinData: stdin)
        XCTAssertEqual(rc, 0)
        XCTAssertEqual(out.text, "2000\n")
    }

    func testBridgeExecWithoutStdinClose() throws {
        let channel = try bridge()
        try channel.send(Frame.json(.request, AgentProtocol.Request(op: .exec, argv: ["echo", "no stdin"])))
        var text = ""
        while let frame = try channel.receive() {
            if frame.type == .stdout { text += String(decoding: frame.payload, as: UTF8.self) }
            if frame.type == .exit {
                XCTAssertEqual(try frame.decode(AgentProtocol.Exit.self).status, 0)
                break
            }
        }
        XCTAssertEqual(text, "no stdin\n")
    }

    func testBridgeLineModeShell() throws {
        let out = Collected()
        let request = AgentProtocol.Request(op: .exec, tty: true)
        let typed = "cd \(AgentBridge.quote(guest.dir.path))\rpwd\recho hi\u{7F}\u{7F}ello\r\u{1B}[Afalse\rexit 3\r"
        let rc = try AgentClient.exec(try bridge(), request, io: .init(stdin: nil, stdout: out.append, stderr: { _ in }),
                                      stdinData: Data(typed.utf8))
        XCTAssertEqual(rc, 3)
        XCTAssertTrue(out.text.hasPrefix("# cd "), out.text)
        XCTAssertTrue(out.text.contains("\r\n\(guest.dir.path)\r\n# ") || out.text.contains("\r\n\(guest.dir.resolvingSymlinksInPath().path)\r\n# "), out.text)
        XCTAssertTrue(out.text.contains("echo hi\u{8} \u{8}\u{8} \u{8}ello\r\nello\r\n# false\r\n# exit 3\r\n"), out.text)
    }

    func testBridgeLineModeEndsOnStdinClose() throws {
        let out = Collected()
        let request = AgentProtocol.Request(op: .exec)
        let rc = try AgentClient.exec(try bridge(), request, io: .init(stdin: nil, stdout: out.append, stderr: { _ in }),
                                      stdinData: Data("echo a\nsh -c 'exit 4'\necho b; exit 9".utf8))
        XCTAssertEqual(rc, 9)
        XCTAssertEqual(out.text, "a\nb\n")
    }
}
