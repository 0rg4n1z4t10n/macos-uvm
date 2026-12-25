import Foundation
import XCTest
@testable import UVMCore

final class DirectBootExitTests: XCTestCase {
    func testExitCodes() {
        XCTAssertEqual(DirectBoot.Exit(code: 0), .poweredOff)
        XCTAssertEqual(DirectBoot.Exit(code: 2), .badArguments)
        XCTAssertEqual(DirectBoot.Exit(code: 10), .reset)
        XCTAssertEqual(DirectBoot.Exit(code: 11), .tripleFault)
        XCTAssertEqual(DirectBoot.Exit(code: 12), .vmmFailed)
        XCTAssertEqual(DirectBoot.Exit(code: 13), .vmmNotRun)
        XCTAssertEqual(DirectBoot.Exit(code: 14), .forcedOff)
        XCTAssertEqual(DirectBoot.Exit(code: 143), .signal(15))
        XCTAssertEqual(DirectBoot.Exit(code: 7), .other(7))
        XCTAssertEqual(DirectBoot.Exit(waitStatus: 11 << 8), .tripleFault)
        XCTAssertEqual(DirectBoot.Exit(waitStatus: 9), .signal(9))
        XCTAssertFalse(DirectBoot.Exit.badArguments.retryable)
        XCTAssertTrue(DirectBoot.Exit.tripleFault.retryable)
    }

    func testEnvironment() {
        let spec = DirectBoot.Spec(uvmStart: URL(fileURLWithPath: "/x/uvm-start"), base: URL(fileURLWithPath: "/b/disk.img"),
                                   vmDirectory: URL(fileURLWithPath: "/tmp/vm"),
                                   disks: [.init(path: "/l/a.img", readOnly: true), .init(path: "/l/b.img", readOnly: false)],
                                   cpus: 3, memoryMB: 3072, systemID: "00", bootArguments: "uvm.layers=2",
                                   environment: ["NET": "1", "TRIM": "1"])
        let env = spec.startEnvironment(eventsFD: 3)
        XCTAssertEqual(env["DISKS"], "/l/a.img:ro,/l/b.img")
        XCTAssertEqual(env["CPUS"], "3")
        XCTAssertEqual(env["MEM"], "3072M")
        XCTAssertEqual(env["SERIAL"], "/tmp/vm/serial.log")
        XCTAssertEqual(env["EVENTS_FD"], "3")
        XCTAssertEqual(env["BOOT_ARGS"], "uvm.layers=2")
        XCTAssertEqual(env["TRIM"], "1")
        XCTAssertNil(env["NET"], "the network is uvm's decision, not the caller's environment's")
        XCTAssertEqual(DirectBoot.newSystemID().count, 32)
    }

    func testVsockConnectHandshake() throws {
        let vm = URL(fileURLWithPath: "/tmp/uvm-vs-\(UUID().uuidString.prefix(6))")
        defer { try? FileManager.default.removeItem(at: vm) }
        try FileManager.default.createDirectory(at: VsockHost.directory(vm), withIntermediateDirectories: true)
        let listener = try UnixSocket.listen(path: VsockHost.directory(vm).appendingPathComponent("connect").path)
        defer { close(listener) }
        let got = Collector()
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            let c = accept(listener, nil, nil)
            if let d = try? FD.read(c, max: 64) { got.add(d) }
            close(c)
            done.signal()
        }
        let fd = try VsockHost.connect(vmDirectory: vm, port: 7070)
        _ = done.wait(timeout: .now() + 5)
        close(fd)
        XCTAssertEqual(got.text, "00000003.00001b9e\n")
        XCTAssertEqual(VsockHost.listenerPath(vmDirectory: vm, port: 7071), vm.path + "/vsock/00000002.00001b9f")
    }
}

/// uvm-start stood in for by a shell script that runs the recovery base's agent (UVM_GUEST_AGENT) as the "guest".
final class DirectBootSupervisorTests: XCTestCase {
    var root: URL!
    var agent: String!

    static let standIn = """
    #!/bin/sh
    vm=$2
    env > "$vm/env.txt"
    n=$(cat "$vm/tries" 2>/dev/null || echo 0); n=$((n + 1)); echo $n > "$vm/tries"
    echo "{\\"event\\":\\"started\\",\\"pid\\":$$,\\"system_id\\":\\"$(cat "$vm/system-id")\\",\\"time\\":1}" >&3
    mode=$STANDIN
    if [ "$mode" = flaky ]; then if [ $n -ge 2 ]; then mode=ok; else mode=hang; fi; fi
    case $mode in
    crash) echo "panic(cpu 0)" > "$SERIAL"; echo '{"event":"exited","code":11,"signal":0,"time":2}' >&3; exit 11;;
    bad) exit 2;;
    hang) trap 'echo "{\\"event\\":\\"exited\\",\\"code\\":0}" >&3; exit 0' QUIT TERM; while :; do sleep 1; done;;
    ok) "$AGENT" agent --unix "$vm/vsock/agent.sock" --ready "$vm/vsock/00000002.00001b9f" --no-vsock & a=$!
        trap 'kill $a; echo "{\\"event\\":\\"exited\\",\\"code\\":0}" >&3; exit 0' QUIT TERM
        while kill -0 $a 2>/dev/null; do sleep 1; done;;
    esac
    """

    override func setUpWithError() throws {
        guard let path = ProcessInfo.processInfo.environment["UVM_GUEST_AGENT"] else { throw XCTSkip("UVM_GUEST_AGENT not set") }
        agent = path
        root = URL(fileURLWithPath: "/tmp/uvm-db-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let script = root.appendingPathComponent("uvm-start")
        try Data(Self.standIn.utf8).write(to: script)
        chmod(script.path, 0o755)
        FileManager.default.createFile(atPath: root.appendingPathComponent("disk.img").path, contents: Data())
    }

    override func tearDown() { if let root { try? FileManager.default.removeItem(at: root) } }

    func supervisor(_ mode: String, deadline: Double = 5) -> DirectBootSupervisor {
        let spec = DirectBoot.Spec(uvmStart: root.appendingPathComponent("uvm-start"), base: root.appendingPathComponent("disk.img"),
                                   vmDirectory: root.appendingPathComponent("vm"),
                                   disks: [.init(path: "/layers/a.img", readOnly: true), .init(path: "/layers/top.img", readOnly: false)],
                                   cpus: 2, memoryMB: 2048, systemID: "00112233445566778899aabbccddeeff",
                                   environment: ["STANDIN": mode, "AGENT": agent])
        return DirectBootSupervisor(spec: spec, deadline: deadline, logs: root.appendingPathComponent("logs"))
    }

    func testStartsAndAnswers() throws {
        let s = supervisor("ok")
        let started = try s.start()
        XCTAssertEqual(started.attempt, 1)
        XCTAssertEqual(started.ready["event"] as? String, "ready")
        let env = try String(contentsOf: s.spec.vmDirectory.appendingPathComponent("env.txt"), encoding: .utf8)
        XCTAssertTrue(env.contains("DISKS=/layers/a.img:ro,/layers/top.img"), env)
        XCTAssertTrue(env.contains("MEM=2048M"), env)
        XCTAssertTrue(env.contains("EVENTS_FD=3"), env)
        let events = started.process.currentEvents
        XCTAssertEqual(events.first?.event, "started")
        XCTAssertEqual(events.first?.systemID, "00112233445566778899aabbccddeeff")
        let info = try AgentClient.ping(FrameChannel(fd: try UnixSocket.connect(path: s.spec.vmDirectory.path + "/vsock/agent.sock")))
        XCTAssertEqual(info.version, AgentProtocol.version)
        XCTAssertEqual(started.process.stopForGood(grace: 10), .poweredOff)
        XCTAssertEqual(started.process.currentEvents.last?.event, "exited")
    }

    func testSecondTryAfterNoAnswer() throws {
        let s = supervisor("flaky", deadline: 2)
        let started = try s.start()
        XCTAssertEqual(started.attempt, 2)
        let kept = s.logs.appendingPathComponent("attempt-1/events.jsonl")
        XCTAssertTrue(try String(contentsOf: kept, encoding: .utf8).contains("\"started\""))
        _ = started.process.stopForGood(grace: 10)
    }

    func testCrashTwiceKeepsBothLogs() throws {
        let s = supervisor("crash")
        XCTAssertThrowsError(try s.start()) { error in
            XCTAssertEqual((error as? UVMError)?.tag, "boot-failed")
            XCTAssertTrue((error as? UVMError)?.message.contains("triple fault") ?? false, "\(error)")
        }
        for n in 1...2 {
            let serial = s.logs.appendingPathComponent("attempt-\(n)/serial.log")
            XCTAssertEqual(try String(contentsOf: serial, encoding: .utf8), "panic(cpu 0)\n")
        }
    }

    func testPowerOffReachesAProcessStartedFromAThreadThatBlocksSignals() throws {
        let spec = supervisor("hang").spec
        var made: DirectBootProcess?
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            var all = sigset_t()
            sigfillset(&all)
            pthread_sigmask(SIG_BLOCK, &all, nil)
            made = try? DirectBootProcess(spec)
            done.signal()
        }
        done.wait()
        let process = try XCTUnwrap(made)
        usleep(500_000)
        process.powerOff()
        XCTAssertEqual(process.wait(timeout: 5), .poweredOff)
    }

    func testBadArgumentsAreNotRetried() throws {
        let s = supervisor("bad")
        XCTAssertThrowsError(try s.start())
        XCTAssertEqual(try String(contentsOf: s.spec.vmDirectory.appendingPathComponent("tries"), encoding: .utf8), "1\n")
    }
}

final class LayerManifestTests: XCTestCase {
    let dir = URL(fileURLWithPath: "/tmp")

    func testLayerDescriptor() throws {
        let m = try BuildManifest.parse("""
        from: recovery:15
        layer:
          name: tools
          order: 50
          path: [bin, opt/node/bin]
          services: jobs/com.example.db.plist
        """, baseDirectory: dir)
        XCTAssertEqual(m.layer.name, "tools")
        XCTAssertEqual(String(decoding: m.layer.descriptor!, as: UTF8.self),
                       #"{"order":50,"path":["bin","opt\/node\/bin"],"services":["jobs\/com.example.db.plist"]}"#)
        XCTAssertNil(try BuildManifest.parse("from: recovery", baseDirectory: dir).layer.descriptor)
        XCTAssertEqual(try BuildManifest.parse("from: recovery", baseDirectory: dir).layer.name, "uvmdata")
    }

    func testLayerRefusals() {
        for bad in ["layer: {path: [/usr/bin]}", "layer: {path: [a/../b]}", "layer: {services: ['a:b']}",
                    "layer: {order: 1000}", "layer: {name: 'a b'}", "layer: {extra: 1}"] {
            XCTAssertThrowsError(try BuildManifest.parse("from: recovery\n" + bad, baseDirectory: dir), bad)
        }
        XCTAssertThrowsError(try BuildManifest.parse("from: ipsw:latest\nlayer: {path: [bin]}", baseDirectory: dir))
    }

    func testSecureKey() throws {
        XCTAssertTrue(try BuildManifest.parse("from: recovery\nsecure: true", baseDirectory: dir).secure)
        XCTAssertTrue(try BuildManifest.parse("from: recovery:15\nsecure: yes", baseDirectory: dir).secure)
        XCTAssertFalse(try BuildManifest.parse("from: recovery\nsecure: false", baseDirectory: dir).secure)
        XCTAssertFalse(try BuildManifest.parse("from: recovery", baseDirectory: dir).secure)
        XCTAssertThrowsError(try BuildManifest.parse("from: recovery\nsecure: maybe", baseDirectory: dir))
        XCTAssertThrowsError(try BuildManifest.parse("from: ghcr.io/o/i:1\nsecure: true", baseDirectory: dir))
        XCTAssertFalse(try BuildManifest.parse("from: ghcr.io/o/i:1\nsecure: false", baseDirectory: dir).secure)
        XCTAssertTrue(try BuildManifest.parse("from: recovery\ncode-signing-checks: true", baseDirectory: dir).codeSigningChecks)
        XCTAssertFalse(try BuildManifest.parse("from: recovery", baseDirectory: dir).codeSigningChecks)
        XCTAssertThrowsError(try BuildManifest.parse("from: recovery\ncode-signing-checks: maybe", baseDirectory: dir))
        var config = VMConfig()
        config.codeSigningChecks = true
        XCTAssertEqual(try JSONDecoder().decode(VMConfig.self, from: JSONEncoder().encode(config)).codeSigningChecks, true)
        let base = BaseImage(sha256: "ab", size: 1, recipe: "r", secure: true)
        let decoded = try JSONDecoder().decode(BaseImage.self, from: JSONEncoder().encode(base))
        XCTAssertEqual(decoded.secure, true)
        XCTAssertNil(try JSONDecoder().decode(BaseImage.self, from: Data(#"{"kind":"apple-recovery","sha256":"ab","size":1,"recipe":"r"}"#.utf8)).secure)
    }
}

final class HostFilesTests: XCTestCase {
    func testManifest() throws {
        let dir = URL(fileURLWithPath: "/tmp")
        XCTAssertEqual(try BuildManifest.parse("from: host", baseDirectory: dir).source, .host(selection: "full"))
        XCTAssertEqual(try BuildManifest.parse("from: host:small\nlayer: {path: [bin]}", baseDirectory: dir).source, .host(selection: "small"))
        XCTAssertThrowsError(try BuildManifest.parse("from: host:everything", baseDirectory: dir))
        for text in ["from: host\nservices: [all]", "from: host:small\nlayer: {services: [jobs/a.plist]}"] {
            XCTAssertThrowsError(try BuildManifest.parse(text, baseDirectory: dir)) { XCTAssertTrue("\($0)".contains("from: host yet"), "\($0)") }
        }
    }

    func testBaseIsPushedAsARecipeOnly() throws {
        let base = BaseImage(kind: BaseImage.hostFiles, sha256: String(repeating: "a", count: 64), size: 1, osBuild: "24H241", recipe: "r",
                             layout: BaseImage.hfsKCBoot, selection: "full", kernel: "k")
        XCTAssertNoThrow(try PushPolicy.check(base: base))
        XCTAssertEqual(try JSONDecoder().decode(BaseImage.self, from: JSONEncoder().encode(base)), base)

        let home = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-host-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let bundle = try makeFakeBundle(at: home, diskSize: 1024 * 1024)
        var config = try bundle.config()
        config.base = base
        config.disks = [DiskSpec(name: "data", size: 1024)]
        XCTAssertEqual(try ImageTransfer.pushSources(bundle: bundle, config: config).map(\.name), ["data"])
        let pushed = String(decoding: try ImageTransfer.pushedConfig(config, diskSizes: [("data", 1024)]).data, as: UTF8.self)
        XCTAssertTrue(pushed.contains("host-files") && !pushed.contains("/System/") && !pushed.contains("disk.map"), pushed)
    }

    func testCopiesOfHostFilesAreRefused() throws {
        let h = String(repeating: "1", count: 64)
        var hashed: [String] = []
        let (files, paths) = PushPolicy.hostFiles(listing: "10\t/usr/bin/true\n11\t/usr/share/dict/a b\n0\t/usr/share/empty\nbad\n",
                                                  layerSizes: [10, 0]) { hashed.append($0); return h.uppercased() }
        XCTAssertEqual(hashed, ["/usr/bin/true"])
        XCTAssertEqual(files, [h: "/usr/bin/true"])
        XCTAssertEqual(paths, ["/usr/bin/true", "/usr/share/dict/a b", "/usr/share/empty"])
        func check(_ path: String, _ hash: String) throws {
            try PushPolicy.checkLayer(name: "l", files: [(path, hash)], baseFiles: files, basePaths: paths)
        }
        XCTAssertThrowsError(try check("/bin/mine", h))
        XCTAssertThrowsError(try check("/usr/share/dict/a b", String(repeating: "2", count: 64)))
        XCTAssertNoThrow(try check("/bin/mine", String(repeating: "2", count: 64)))
    }
}

final class PushPolicyTests: XCTestCase {
    func testBaseChecks() throws {
        var base = BaseImage(sha256: String(repeating: "a", count: 64), size: 1, recipe: "r", layout: BaseImage.hfsKCBoot,
                             files: "f", changed: [])
        XCTAssertNoThrow(try PushPolicy.check(base: base))
        base.changed = ["libnetwork"]
        XCTAssertNoThrow(try PushPolicy.check(base: base), "the base is never pushed; only layers are checked")
        base.changed = nil
        base.kind = "host-image"
        XCTAssertThrowsError(try PushPolicy.check(base: base)) { XCTAssertEqual(($0 as? UVMError)?.tag, "local-base") }
    }

    func testCopiesOfBaseFilesAreRefused() throws {
        let list = FileManager.default.temporaryDirectory.appendingPathComponent("sources-\(UUID().uuidString.prefix(6)).sha256")
        defer { try? FileManager.default.removeItem(at: list) }
        let h1 = String(repeating: "1", count: 64), h2 = String(repeating: "2", count: 64)
        try "\(h1)  ./usr/bin/true\n\(h2)  ./System/Library/Frameworks/Foo\n".write(to: list, atomically: true, encoding: .utf8)
        let files = try PushPolicy.baseFiles(list)
        XCTAssertEqual(files[h1], "./usr/bin/true")
        XCTAssertNoThrow(try PushPolicy.checkLayer(name: "uvmdata", files: [("/bin/tool", String(repeating: "3", count: 64))], baseFiles: files))
        XCTAssertThrowsError(try PushPolicy.checkLayer(name: "uvmdata", files: [("/bin/mytrue", h1.uppercased())], baseFiles: files)) {
            XCTAssertEqual(($0 as? UVMError)?.tag, "apple-file")
        }
        XCTAssertThrowsError(try PushPolicy.checkLayer(name: "l", files: [("/usr/bin/true", String(repeating: "4", count: 64))], baseFiles: files))
        XCTAssertThrowsError(try PushPolicy.checkLayer(name: "l", files: [("/opt/System/Library/Foo", String(repeating: "5", count: 64))], baseFiles: files))
        XCTAssertThrowsError(try PushPolicy.checkLayer(name: "l", files: [("/x/dyld_shared_cache_x86_64h", String(repeating: "6", count: 64))], baseFiles: files))
        XCTAssertNoThrow(try PushPolicy.checkLayer(name: "l", files: [("/bin/hello.sh", String(repeating: "7", count: 64)), ("/Library/x", String(repeating: "8", count: 64))], baseFiles: files))
        let empty = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        let withEmpty = files.merging([empty: "./var/empty-file"]) { a, _ in a }
        XCTAssertNoThrow(try PushPolicy.checkLayer(name: "l", files: [("/uvm-session", empty)], baseFiles: withEmpty))
        XCTAssertEqual(PushPolicy.relativeBasePath("/tmp/tmp.AbC123/usr/bin/true"), "/usr/bin/true")
        XCTAssertEqual(PushPolicy.relativeBasePath("/var/folders/ab/cd/T/tmp.Q/usr/lib/x"), "/usr/lib/x")
        let decoded = try JSONDecoder().decode(BaseImage.self, from: Data(#"{"kind":"apple-recovery","sha256":"ab","size":1,"recipe":"r"}"#.utf8))
        XCTAssertNil(decoded.layout, "older images have no layout and boot through the firmware")
    }
}

final class BaseIdentityTests: XCTestCase {
    func testContentHashIgnoresPaths() throws {
        let dir = FileManager.default.temporaryDirectory
        let a = dir.appendingPathComponent("a-\(UUID().uuidString.prefix(6)).sha256")
        let b = dir.appendingPathComponent("b-\(UUID().uuidString.prefix(6)).sha256")
        defer { try? FileManager.default.removeItem(at: a); try? FileManager.default.removeItem(at: b) }
        let h1 = String(repeating: "1", count: 64), h2 = String(repeating: "2", count: 64)
        try "\(h1)  /tmp/tmp.X/usr/bin/true\n\(h2)  /w/work-12/boot.kc.src\n".write(to: a, atomically: true, encoding: .utf8)
        try "\(h2)  /w/work-99/boot.kc.src\n\(h1)  /tmp/tmp.Y/usr/bin/true\n".write(to: b, atomically: true, encoding: .utf8)
        XCTAssertEqual(try PushPolicy.contentHash(sourcesList: a), try PushPolicy.contentHash(sourcesList: b))
    }

    func testWaitForDisk() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-busy-\(getpid()).img")
        FileManager.default.createFile(atPath: file.path, contents: Data(count: 4096))
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertNoThrow(try DirectBoot.waitForDisk(file.path, readOnly: false, timeout: 0))
        let holder = open(file.path, O_RDWR)
        XCTAssertEqual(flock(holder, LOCK_EX), 0)
        XCTAssertThrowsError(try DirectBoot.waitForDisk(file.path, readOnly: true, timeout: 0.3)) {
            XCTAssertTrue("\($0)".contains(file.path), "\($0)")
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) { close(holder) }
        XCTAssertNoThrow(try DirectBoot.waitForDisk(file.path, readOnly: false, timeout: 5))
    }

    func testCacheCheckFollowsTheBase() throws {
        func env(_ json: String?, _ recorded: String?, _ caller: [String: String] = [:]) -> [String: String] {
            DirectBoot.cacheEnvironment(imageJSON: json, recorded: recorded, environment: caller)
        }
        XCTAssertEqual(env(nil, "code"), ["UVM_VMM_CACHE_LATER": "0"], "0.0.6's bases keep the check on")
        XCTAssertEqual(env(nil, "all"), ["UVM_VMM_CACHE_LATER": "0"], "a secure base is signed in one part")
        XCTAssertEqual(env(nil, "later"), ["UVM_VMM_CACHE_LATER": "1"])
        XCTAssertEqual(env("all,later", "code"), ["UVM_VMM_CACHE_LATER": "1"], "the base's own image.json goes first")
        XCTAssertEqual(env("code", "later"), ["UVM_VMM_CACHE_LATER": "0"])
        XCTAssertEqual(env(nil, nil, ["UVM_VMM_CACHE_LATER": "1"]), [:], "the caller's own choice is kept")
        XCTAssertEqual(env(nil, nil), ["UVM_VMM_CACHE_LATER": "0"], "0.0.5's and 0.0.6's images record nothing and have one signature")
        XCTAssertEqual(BaseRecipe.cacheHashes(secure: false), "code")
        XCTAssertEqual(BaseRecipe.cacheHashes(secure: true), "all")
    }

    func testCacheHashesFromImageJSON() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("image.json")
        XCTAssertNil(DirectBoot.cacheHashes(imageJSON: file))
        try Data(("{\"format\": 1, \"macOS\": \"15.6\", \"volume\": \"X\", \"cache_hashes\": \"all,later\",\n \"disk\": {\"changed\": [" +
                  String(repeating: "\"x\", ", count: 2000) + "\"y\"]}}\n").utf8).write(to: file)
        XCTAssertEqual(DirectBoot.cacheHashes(imageJSON: file), "all,later")
        try Data("{\"format\": 1, \"volume\": \"X\",\n \"disk\": {}}\n".utf8).write(to: file)
        XCTAssertNil(DirectBoot.cacheHashes(imageJSON: file), "a base made before uvm recorded it")
    }

    func testBaseRecordKeepsCacheHashes() throws {
        let base = BaseImage(sha256: "00", size: 1, recipe: "r", layout: BaseImage.hfsKCBoot, cacheHashes: "code")
        let data = try JSONEncoder().encode(base)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"cacheHashes\":\"code\""))
        XCTAssertEqual(try JSONDecoder().decode(BaseImage.self, from: data).cacheHashes, "code")
        let old = try JSONDecoder().decode(BaseImage.self, from: Data(#"{"kind":"apple-recovery","sha256":"00","size":1,"recipe":"r"}"#.utf8))
        XCTAssertNil(old.cacheHashes)
    }

    func testKextSummary() {
        XCTAssertEqual(DirectBoot.kextSummary(log: "x\nkcboot: kext list 900 bytes, was 0 (1 ms)\nkcboot: 412 kexts left out (8 ms)\n"), "412 left out (8 ms)")
        XCTAssertEqual(DirectBoot.kextSummary(log: "kcboot: every kext stays: no list\n"), "all loaded (no list)")
        XCTAssertEqual(DirectBoot.kextSummary(log: "nothing\n"), "")
    }

    func testTimingLines() {
        let log = "console\nboot> uvm-vmm: uvm's own preparation 0.21 s, uvm-start to the guest agent's answer 2.40 s (try 1)\nuvm-vmm: kernel drivers: 412 left out (8 ms)\nuvm-vmm: other\n"
        XCTAssertEqual(DirectBoot.timingLines(log: log), ["uvm-vmm: uvm's own preparation 0.21 s, uvm-start to the guest agent's answer 2.40 s (try 1)", "uvm-vmm: kernel drivers: 412 left out (8 ms)"])
        XCTAssertEqual(DirectBoot.timingLines(log: "nothing\n"), [])
    }
}
