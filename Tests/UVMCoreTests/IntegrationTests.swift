import Foundation
import XCTest
@testable import UVMCore

let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// Starts an agent on a Unix socket (no VM needed) for the contract below.
final class AgentProcess {
    let process = Process()
    let socketPath = "/tmp/uvm-agent-test-\(UUID().uuidString.prefix(8)).sock"

    init(executable: URL, arguments: (String) -> [String]) throws {
        signal(SIGPIPE, SIG_IGN)
        process.executableURL = executable
        process.arguments = arguments(socketPath)
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        for _ in 0..<50 where !FileManager.default.fileExists(atPath: socketPath) { usleep(100_000) }
    }

    /// uvm's own agent, built by swift build.
    static func uvmAgent() throws -> AgentProcess {
        let here = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        let candidates = [here, here.deletingLastPathComponent(), here.deletingLastPathComponent().deletingLastPathComponent(),
                          here.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()]
            .map { $0.appendingPathComponent("uvm-agent") }
        guard let executable = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            throw XCTSkip("uvm-agent not built (run swift build first)")
        }
        return try AgentProcess(executable: executable) { ["--unix", $0] }
    }

    /// The recovery base's agent (vmm/guest/agent.c, `make build/agent-linux`), named by UVM_GUEST_AGENT.
    static func guestAgent() throws -> AgentProcess {
        guard let path = ProcessInfo.processInfo.environment["UVM_GUEST_AGENT"] else { throw XCTSkip("UVM_GUEST_AGENT not set") }
        return try AgentProcess(executable: URL(fileURLWithPath: path)) { ["agent", "--unix", $0, "--no-vsock"] }
    }

    func stop() {
        process.terminate()
        process.waitUntilExit()
        unlink(socketPath)
    }

    func connect() throws -> FrameChannel { FrameChannel(fd: try UnixSocket.connect(path: socketPath)) }
}

/// What uvm needs from any agent it talks to: uvm's own (uvm-agent) and the recovery base's (vmm/guest).
struct AgentContract {
    let agent: AgentProcess
    var me: String { ProcessInfo.processInfo.environment["USER"] ?? NSUserName() }

    func ping() throws {
        let info = try AgentClient.ping(try agent.connect())
        XCTAssertEqual(info.version, AgentProtocol.version)
        XCTAssertFalse(info.hostname.isEmpty)
    }

    func execStdinStdoutStderrAndStatus() throws {
        let out = Collector(), err = Collector()
        let request = AgentProtocol.Request(op: .exec, argv: ["/bin/sh", "-c", "tr a-z A-Z; echo oops >&2; exit 7"], user: me)
        let status = try AgentClient.exec(try agent.connect(), request, io: .init(stdin: nil, stdout: out.add, stderr: err.add),
                                          stdinData: Data("hello world".utf8))
        XCTAssertEqual(status, 7)
        XCTAssertEqual(out.text, "HELLO WORLD")
        XCTAssertEqual(err.text, "oops\n")
    }

    func largeStdin() throws {
        let out = Collector()
        let payload = Data(repeating: 0x61, count: 5 * 1024 * 1024)
        let request = AgentProtocol.Request(op: .exec, argv: ["/bin/sh", "-c", "wc -c | tr -d ' '"], user: me)
        let status = try AgentClient.exec(try agent.connect(), request, io: .init(stdin: nil, stdout: out.add, stderr: { _ in }), stdinData: payload)
        XCTAssertEqual(status, 0)
        XCTAssertEqual(out.text.trimmingCharacters(in: .whitespacesAndNewlines), String(payload.count))
    }

    func environmentAndWorkdir() throws {
        let out = Collector()
        let request = AgentProtocol.Request(op: .exec, argv: ["/bin/sh", "-c", "echo $FOO; pwd"], env: ["FOO": "bar"], user: me, cwd: "/tmp")
        let status = try AgentClient.exec(try agent.connect(), request, io: .init(stdin: nil, stdout: out.add, stderr: { _ in }), stdinData: Data())
        XCTAssertEqual(status, 0)
        XCTAssertTrue(["bar\n/tmp\n", "bar\n/private/tmp\n"].contains(out.text), out.text)
    }

    func tty() throws {
        let out = Collector()
        let request = AgentProtocol.Request(op: .exec, argv: ["/bin/sh", "-c", "test -t 0 && stty size"], user: me, tty: true, rows: 33, cols: 101)
        let status = try AgentClient.exec(try agent.connect(), request, io: .init(stdin: nil, stdout: out.add, stderr: { _ in }), stdinData: Data())
        XCTAssertEqual(status, 0)
        XCTAssertTrue(out.text.contains("33 101"), out.text)
    }

    func signalEndsCommand() throws {
        let channel = try agent.connect()
        let request = AgentProtocol.Request(op: .exec, argv: ["/bin/sh", "-c", "exec sleep 30"], user: me)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
            try? channel.send(Frame.json(.signal, AgentProtocol.SignalMessage(signal: SIGTERM)))
        }
        let status = try AgentClient.exec(channel, request, io: .init(stdin: nil, stdout: { _ in }, stderr: { _ in }), stdinData: Data())
        XCTAssertEqual(status, 128 + SIGTERM)
    }

    func missingCommand() throws {
        let request = AgentProtocol.Request(op: .exec, argv: ["no-such-command-xyz"], user: me)
        XCTAssertThrowsError(try AgentClient.exec(try agent.connect(), request, io: .init(stdin: nil, stdout: { _ in }, stderr: { _ in }), stdinData: Data()))
    }

    func putAndGet() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-put-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let payload = Data((0..<(3 * 1024 * 1024 + 17)).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let local = dir.appendingPathComponent("in")
        try payload.write(to: local)
        let remote = dir.appendingPathComponent("out").path
        let fd = open(local.path, O_RDONLY)
        defer { close(fd) }
        let bytes = try AgentClient.put(try agent.connect(), path: remote, mode: 0o640, from: fd)
        XCTAssertEqual(bytes, UInt64(payload.count))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: remote)), payload)
        let back = Collector()
        let info = try AgentClient.get(try agent.connect(), path: remote, to: back.add)
        XCTAssertEqual(info.size, UInt64(payload.count))
        XCTAssertEqual(info.mode, 0o640)
        XCTAssertEqual(back.bytes, payload)
        XCTAssertThrowsError(try AgentClient.get(try agent.connect(), path: dir.path, to: { _ in }))
        XCTAssertThrowsError(try AgentClient.get(try agent.connect(), path: remote + ".missing", to: { _ in }))
    }

    func folderRoundTrip() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("uvm-tree-\(UUID().uuidString.prefix(8))")
        defer { try? fm.removeItem(at: root) }
        let site = root.appendingPathComponent("host/site")
        try fm.createDirectory(at: site.appendingPathComponent("sub/deeper"), withIntermediateDirectories: true)
        let big = Data((0..<(2 * 1024 * 1024 + 5)).map { UInt8(truncatingIfNeeded: $0 &* 7) })
        try big.write(to: site.appendingPathComponent("sub/deeper/big.bin"))
        try Data("hi\n".utf8).write(to: site.appendingPathComponent("a b.txt"))
        chmod(site.appendingPathComponent("a b.txt").path, 0o750)
        let guest = root.appendingPathComponent("guest")
        try fm.createDirectory(at: guest, withIntermediateDirectories: true)

        XCTAssertEqual(try TreeCopy.guestKind(try agent.connect(), guest.path), .directory)
        XCTAssertEqual(try TreeCopy.guestKind(try agent.connect(), site.appendingPathComponent("a b.txt").path), .file)
        XCTAssertEqual(try TreeCopy.guestKind(try agent.connect(), guest.appendingPathComponent("none").path), .missing)

        guard case .directory(let into, let intoDir, false) = try CopyRules.plan(
            source: site.path, sourceKind: .directory, destination: guest.path, destinationKind: .directory) else { return XCTFail() }
        try TreeCopy.send(into, to: try agent.connect(), into: intoDir, user: me)
        XCTAssertEqual(try Data(contentsOf: guest.appendingPathComponent("site/sub/deeper/big.bin")), big)
        XCTAssertEqual(try fm.attributesOfItem(atPath: guest.appendingPathComponent("site/a b.txt").path)[.posixPermissions] as? Int, 0o750)

        let fresh = guest.appendingPathComponent("fresh").path
        guard case .directory(let contents, let freshDir, true) = try CopyRules.plan(
            source: site.path + "/.", sourceKind: .directory, destination: fresh, destinationKind: .missing) else { return XCTFail() }
        try TreeCopy.makeGuestDirectory(try agent.connect(), freshDir, user: me)
        try TreeCopy.send(contents, to: try agent.connect(), into: freshDir, user: me)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: fresh + "/sub/deeper/big.bin")), big)
        XCTAssertThrowsError(try TreeCopy.makeGuestDirectory(try agent.connect(), freshDir, user: me))

        let back = root.appendingPathComponent("back")
        try fm.createDirectory(at: back, withIntermediateDirectories: true)
        try TreeCopy.extract(CopyRules.TarSource(directory: guest.path, member: "site"), from: try agent.connect(), user: me, into: back.path)
        XCTAssertEqual(try Data(contentsOf: back.appendingPathComponent("site/sub/deeper/big.bin")), big)
        XCTAssertEqual(try Data(contentsOf: back.appendingPathComponent("site/a b.txt")), Data("hi\n".utf8))

        let archive = Collector()
        try TreeCopy.receive(CopyRules.TarSource(directory: fresh, member: "."), from: try agent.connect(), user: me, to: archive.add)
        XCTAssertGreaterThan(archive.bytes.count, big.count)
        XCTAssertThrowsError(try TreeCopy.receive(CopyRules.TarSource(directory: fresh, member: "nothing"), from: try agent.connect(),
                                                  user: me, to: { _ in }))
        struct Stop: Error {}
        XCTAssertThrowsError(try TreeCopy.receive(CopyRules.TarSource(directory: fresh, member: "."), from: try agent.connect(),
                                                  user: me, to: { _ in throw Stop() })) { XCTAssertTrue($0 is Stop) }
    }
}

final class AgentIntegrationTests: XCTestCase {
    var agent: AgentProcess!
    var contract: AgentContract { AgentContract(agent: agent) }

    override func setUpWithError() throws { agent = try AgentProcess.uvmAgent() }

    override func tearDown() { agent?.stop() }

    func testPing() throws { try contract.ping() }
    func testExecStdinStdoutStderrAndStatus() throws { try contract.execStdinStdoutStderrAndStatus() }
    func testLargeStdin() throws { try contract.largeStdin() }
    func testEnvironmentAndWorkdir() throws { try contract.environmentAndWorkdir() }
    func testTTY() throws { try contract.tty() }
    func testSignal() throws { try contract.signalEndsCommand() }
    func testMissingCommand() throws { try contract.missingCommand() }
    func testPutAndGet() throws { try contract.putAndGet() }
    func testFolderRoundTrip() throws { try contract.folderRoundTrip() }
}

final class GuestAgentIntegrationTests: XCTestCase {
    var agent: AgentProcess!
    var contract: AgentContract { AgentContract(agent: agent) }

    override func setUpWithError() throws { agent = try AgentProcess.guestAgent() }

    override func tearDown() { agent?.stop() }

    func testPing() throws { try contract.ping() }
    func testExecStdinStdoutStderrAndStatus() throws { try contract.execStdinStdoutStderrAndStatus() }
    func testLargeStdin() throws { try contract.largeStdin() }
    func testEnvironmentAndWorkdir() throws { try contract.environmentAndWorkdir() }
    func testTTY() throws { try contract.tty() }
    func testSignal() throws { try contract.signalEndsCommand() }
    func testMissingCommand() throws { try contract.missingCommand() }
    func testPutAndGet() throws { try contract.putAndGet() }
    func testFolderRoundTrip() throws { try contract.folderRoundTrip() }
}

final class Collector: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func add(_ d: Data) { lock.lock(); data.append(d); lock.unlock() }
    var text: String { lock.lock(); defer { lock.unlock() }; return String(decoding: data, as: UTF8.self) }
    var bytes: Data { lock.lock(); defer { lock.unlock() }; return data }
}

/// Push and pull against a real registry. Set UVM_TEST_REGISTRY=localhost:5000
/// (for example `docker run -d -p 5000:5000 registry:2`).
final class RegistryIntegrationTests: XCTestCase {
    func testPushPullRoundTrip() async throws {
        guard let registry = ProcessInfo.processInfo.environment["UVM_TEST_REGISTRY"] else {
            throw XCTSkip("UVM_TEST_REGISTRY not set")
        }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-reg-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let src = try makeFakeBundle(at: home.appendingPathComponent("src"))
        let ref = try ImageReference(parsing: "\(registry)/uvm-test/image:\(UUID().uuidString.prefix(8).lowercased())")
        let transfer = ImageTransfer(concurrency: 3)
        let digest = try await transfer.push(bundle: src, to: ref, extraTags: ["also"])

        let client = try RegistryClient(reference: ref)
        let (manifest, fetched, _) = try await client.fetchManifest(reference: ref.reference, arch: Arch.arm64)
        XCTAssertEqual(fetched, digest)
        XCTAssertEqual(manifest.artifactType, MediaType.artifact)
        XCTAssertEqual(manifest.config.mediaType, MediaType.config)
        let chunks = manifest.layers.filter { $0.mediaType.hasPrefix(MediaType.diskChunk) }
        XCTAssertEqual(chunks.count, 3, "600 MiB disk = 3 chunks, all non-zero here")
        let aliased = try await client.fetchManifest(reference: "also", arch: Arch.arm64).digest
        XCTAssertEqual(aliased, digest)

        // Pushing again uploads nothing new.
        let again = try await transfer.push(bundle: src, to: ref)
        XCTAssertEqual(again, digest)

        let dst = home.appendingPathComponent("dst")
        let (pulledDigest, config) = try await transfer.pull(ref, into: dst, arch: Arch.arm64)
        XCTAssertEqual(pulledDigest, digest)
        XCTAssertEqual(config.cpuCount, 2)
        XCTAssertNil(config.macAddress, "per-instance identity is not published")
        XCTAssertEqual(config.labels["test"], "yes")
        let a = try Data(contentsOf: src.diskURL), b = try Data(contentsOf: VMBundle(url: dst).diskURL)
        XCTAssertEqual(a.count, b.count)
        XCTAssertTrue(a == b, "disk contents differ after round trip")
        XCTAssertEqual(try Data(contentsOf: VMBundle(url: dst).nvramURL), Data("nvram-bytes".utf8))
        // Sparse: far less allocated than the logical size.
        XCTAssertLessThan(VMBundle(url: dst).allocatedSize(), 50 * 1024 * 1024)
    }

    func testMultiArchitectureTag() async throws {
        guard let registry = ProcessInfo.processInfo.environment["UVM_TEST_REGISTRY"] else {
            throw XCTSkip("UVM_TEST_REGISTRY not set")
        }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-reg-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let arm = try makeFakeBundle(at: home.appendingPathComponent("arm"), diskSize: 8 * 1024 * 1024)
        let intel = try makeFakeBundle(at: home.appendingPathComponent("intel"), diskSize: 8 * 1024 * 1024)
        var c = try intel.config()
        c.arch = Arch.amd64
        c.labels["flavour"] = "intel"
        try intel.writeConfig(c)
        let ref = try ImageReference(parsing: "\(registry)/uvm-test/multi:\(UUID().uuidString.prefix(8).lowercased())")
        let armDigest = try await ImageTransfer().push(bundle: arm, to: ref)
        let intelDigest = try await ImageTransfer().push(bundle: intel, to: ref)
        // Pushing arm64 again replaces only the arm64 entry.
        _ = try await ImageTransfer().push(bundle: arm, to: ref)

        let client = try RegistryClient(reference: ref)
        let raw = try await client.fetchRaw(reference: ref.reference)
        let index = try JSONDecoder().decode(OCIIndex.self, from: XCTUnwrap(raw).data)
        XCTAssertEqual(index.manifests.compactMap { $0.platform?.architecture }, ["amd64", "arm64"])
        let pickedARM = try await client.fetchManifest(reference: ref.reference, arch: Arch.arm64)
        XCTAssertEqual(pickedARM.digest, armDigest)
        let pickedIntel = try await client.fetchManifest(reference: ref.reference, arch: Arch.amd64)
        XCTAssertEqual(pickedIntel.digest, intelDigest)
        let (_, pulled) = try await ImageTransfer().pull(ref, into: home.appendingPathComponent("p"), arch: Arch.amd64)
        XCTAssertEqual(pulled.arch, Arch.amd64)
        XCTAssertEqual(pulled.labels["flavour"], "intel")
    }

    func testZeroChunksAreSkipped() async throws {
        guard let registry = ProcessInfo.processInfo.environment["UVM_TEST_REGISTRY"] else {
            throw XCTSkip("UVM_TEST_REGISTRY not set")
        }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-reg-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let dir = home.appendingPathComponent("b")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let b = VMBundle(url: dir)
        try VMBundle.createSparseFile(at: b.diskURL, size: 1024 * 1024 * 1024)
        try DiskFile(url: b.diskURL, writable: true).write(Data([1]), offset: 700 * 1024 * 1024)
        try Data("n".utf8).write(to: b.nvramURL)
        var c = VMConfig(diskSize: 1024 * 1024 * 1024)
        c.hardwareModel = "aHc="
        try b.writeConfig(c)
        let ref = try ImageReference(parsing: "\(registry)/uvm-test/sparse:1")
        _ = try await ImageTransfer().push(bundle: b, to: ref)
        let (manifest, _, _) = try await RegistryClient(reference: ref).fetchManifest(reference: "1", arch: Arch.arm64)
        let chunks = manifest.layers.filter { $0.mediaType.hasPrefix(MediaType.diskChunk) }
        XCTAssertEqual(chunks.count, 1)
        XCTAssertEqual(chunks.first?.annotations?[Annotation.chunkOffset], String(512 * 1024 * 1024))
        let dst = home.appendingPathComponent("d")
        _ = try await ImageTransfer().pull(ref, into: dst, arch: Arch.arm64)
        let pulled = try DiskFile(url: VMBundle(url: dst).diskURL, writable: false)
        XCTAssertEqual(pulled.size, 1024 * 1024 * 1024)
        XCTAssertEqual(try pulled.read(offset: 700 * 1024 * 1024, count: 1), Data([1]))
    }

    func testBaseImagePushesOnlyNamedDisks() async throws {
        guard let registry = ProcessInfo.processInfo.environment["UVM_TEST_REGISTRY"] else {
            throw XCTSkip("UVM_TEST_REGISTRY not set")
        }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-reg-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let src = try makeFakeBundle(at: home.appendingPathComponent("src"), diskSize: 16 * 1024 * 1024)
        try DiskFile(url: src.diskURL, writable: true).write(Data(repeating: 0xEE, count: 1024 * 1024), offset: 4096)
        let chunk = UInt64(ImageTransfer.chunkSize)
        try addDisk(to: src, name: "data", size: 2 * chunk + 1024 * 1024, bytes: Data("first chunk".utf8), at: 10)
        try DiskFile(url: src.diskURL(named: "data"), writable: true).write(Data(repeating: 0x42, count: 4096), offset: 2 * chunk + 77)
        try addDisk(to: src, name: "tools", size: 8 * 1024 * 1024, bytes: Data(repeating: 0x07, count: 300_000), at: 1234)
        var c = try src.config()
        let base = BaseImage(sha256: String(repeating: "ab", count: 32), size: 123_456, osVersion: "15.8.3", recipe: "r1")
        c.base = base
        try src.writeConfig(c)

        let ref = try ImageReference(parsing: "\(registry)/uvm-test/base:\(UUID().uuidString.prefix(8).lowercased())")
        let digest = try await ImageTransfer(concurrency: 2).push(bundle: src, to: ref)
        let (manifest, _, _) = try await RegistryClient(reference: ref).fetchManifest(reference: ref.reference, arch: Arch.arm64)
        let chunks = manifest.layers.filter { $0.mediaType.hasPrefix(MediaType.diskChunk) }
        XCTAssertEqual(chunks.map { $0.annotations?[Annotation.diskName] }, ["data", "data", "tools"],
                       "only the named disks are pushed, the zero chunk of data is skipped, nothing for disk.img")
        XCTAssertEqual(chunks.map { $0.annotations?[Annotation.chunkOffset] }, ["0", String(2 * chunk), "0"])
        XCTAssertEqual(manifest.annotations?[Annotation.base], base.reference)
        XCTAssertNil(manifest.annotations?[Annotation.diskSize])
        XCTAssertEqual(manifest.layers.count, 4, "three disk chunks and the NVRAM")

        let dst = home.appendingPathComponent("dst")
        let (pulledDigest, config) = try await ImageTransfer().pull(ref, into: dst, arch: Arch.arm64)
        XCTAssertEqual(pulledDigest, digest)
        XCTAssertEqual(config.base, base)
        XCTAssertEqual(config.disks.map(\.name), ["data", "tools"])
        let pulled = VMBundle(url: dst)
        XCTAssertFalse(pulled.hasDisk, "the caller makes disk.img from the base")
        for name in ["data", "tools"] {
            let a = try Data(contentsOf: src.diskURL(named: name)), b = try Data(contentsOf: pulled.diskURL(named: name))
            XCTAssertEqual(a.count, b.count, name)
            XCTAssertTrue(a == b, "\(name) differs after round trip")
        }
        XCTAssertLessThan(pulled.allocatedSize(), 50 * 1024 * 1024)
    }

    func testPlainImageWithExtraDiskRoundTrips() async throws {
        guard let registry = ProcessInfo.processInfo.environment["UVM_TEST_REGISTRY"] else {
            throw XCTSkip("UVM_TEST_REGISTRY not set")
        }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-reg-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let src = try makeFakeBundle(at: home.appendingPathComponent("src"))
        try addDisk(to: src, name: "extra", size: 4 * 1024 * 1024, bytes: Data(repeating: 0x99, count: 70_000), at: 1_000_000)
        let ref = try ImageReference(parsing: "\(registry)/uvm-test/extra:\(UUID().uuidString.prefix(8).lowercased())")
        _ = try await ImageTransfer().push(bundle: src, to: ref)
        let (manifest, _, _) = try await RegistryClient(reference: ref).fetchManifest(reference: ref.reference, arch: Arch.arm64)
        let chunks = manifest.layers.filter { $0.mediaType.hasPrefix(MediaType.diskChunk) }
        XCTAssertEqual(chunks.map { $0.annotations?[Annotation.diskName] }, [nil, nil, nil, "extra"])
        XCTAssertEqual(manifest.annotations?[Annotation.diskSize], String(600 * 1024 * 1024))
        XCTAssertNil(manifest.annotations?[Annotation.base])

        let dst = home.appendingPathComponent("dst")
        let (_, config) = try await ImageTransfer().pull(ref, into: dst, arch: Arch.arm64)
        XCTAssertEqual(config.disks, [DiskSpec(name: "extra", size: 4 * 1024 * 1024)])
        let pulled = VMBundle(url: dst)
        XCTAssertTrue(try Data(contentsOf: src.diskURL) == Data(contentsOf: pulled.diskURL))
        XCTAssertTrue(try Data(contentsOf: src.diskURL(named: "extra")) == Data(contentsOf: pulled.diskURL(named: "extra")))
    }
}

final class BaseImagePushGuardTests: XCTestCase {
    func testBaseImageNeverPushesDiskImg() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-guard-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let src = try makeFakeBundle(at: home.appendingPathComponent("src"), diskSize: 1024 * 1024)
        var c = try src.config()
        c.base = BaseImage(sha256: String(repeating: "cd", count: 32), size: 1, recipe: "r")
        c.disks = [DiskSpec(name: "data", size: 1024)]
        XCTAssertEqual(try ImageTransfer.pushSources(bundle: src, config: c).map(\.name), ["data"])

        c.disks.append(DiskSpec(name: "disk", size: 1024))
        try src.writeConfig(c)
        XCTAssertThrowsError(try ImageTransfer.pushSources(bundle: src, config: c)) {
            XCTAssertEqual(($0 as? UVMError)?.tag, "base-disk-push")
        }
        let ref = try ImageReference(parsing: "127.0.0.1:1/uvm-test/guard:1")
        do {
            _ = try await ImageTransfer().push(bundle: src, to: ref)
            XCTFail("push of a base image with a disk named disk.img must fail")
        } catch {
            XCTAssertEqual((error as? UVMError)?.tag, "base-disk-push")
        }

        for bad in ["../escape", "a/b", "", ".hidden"] {
            c.disks = [DiskSpec(name: bad, size: 1)]
            XCTAssertThrowsError(try ImageTransfer.pushSources(bundle: src, config: c), bad)
        }
        c.disks = [DiskSpec(name: "x", size: 1), DiskSpec(name: "x", size: 1)]
        XCTAssertThrowsError(try ImageTransfer.pushSources(bundle: src, config: c))
    }
}
