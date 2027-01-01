import CUVMShims
import Foundation
import XCTest
@testable import UVMCore

/// A TCP server on this machine, which is also "the guest": it serves each connection on a thread and closes it.
final class TestServer: @unchecked Sendable {
    let port: UInt16
    private let fd: Int32

    init(_ address: String = "127.0.0.1", serve: @escaping @Sendable (Int32) -> Void) throws {
        fd = uvm_tcp_open(address, 0, 128)
        guard fd >= 0 else { throw XCTSkip("no \(address) here") }
        port = uvm_tcp_port(fd)
        Thread.detachNewThread { [fd] in
            while true {
                let client = accept(fd, nil, nil)
                if client < 0 { return }
                Thread.detachNewThread { serve(client) }
            }
        }
    }

    func stop() {
        shutdown(fd, Int32(SHUT_RDWR))
        close(fd)
    }

    static let echo: @Sendable (Int32) -> Void = { fd in
        FD.pump(from: fd, to: fd)
        close(fd)
    }
}

func readAll(_ fd: Int32) -> Data? {
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 65536)
    while true {
        let n = recv(fd, &buffer, buffer.count, 0)
        if n < 0 { return nil }
        if n == 0 { return data }
        data.append(contentsOf: buffer[..<n])
    }
}

func pattern(_ count: Int, _ seed: Int) -> Data { Data((0..<count).map { UInt8(truncatingIfNeeded: ($0 &* 31) ^ ($0 >> 9) &+ seed) }) }

final class PortPublisherTests: XCTestCase {
    static let agents: [(name: String, start: () throws -> AgentProcess)] = [
        ("uvm-agent", { try AgentProcess.uvmAgent() }), ("the recovery base's", { try AgentProcess.guestAgent() }),
    ]
    var agent: AgentProcess!
    var publisher: PortPublisher?

    override func setUp() { signal(SIGPIPE, SIG_IGN) }
    override func tearDown() {
        publisher?.stop()
        agent?.stop()
    }

    /// Runs a test against each agent there is.
    func eachAgent(_ body: (String) throws -> Void) throws {
        var ran = 0
        for (name, start) in Self.agents {
            guard let agent = try? start() else { continue }
            self.agent = agent
            let features = try AgentClient.ping(try agent.connect()).features ?? []
            guard name == "uvm-agent" || features.contains("connect") else {
                agent.stop()
                continue
            }
            try body(name)
            publisher?.stop()
            publisher = nil
            agent.stop()
            self.agent = nil
            ran += 1
        }
        if ran == 0 { throw XCTSkip("no agent built") }
    }

    func publish(_ guest: UInt16, log: @escaping @Sendable (String) -> Void = { _ in }) throws -> UInt16 {
        let publisher = try PortPublisher([PublishedPort(hostPort: 0, guestPort: guest)])
        let path = agent.socketPath
        publisher.start(log: log) { try UnixSocket.connect(path: path) }
        self.publisher = publisher
        XCTAssertNotEqual(publisher.published[0].hostPort, 0)
        return publisher.published[0].hostPort
    }

    /// A connect that fails once is tried again, and its error said, since GitHub's Intel Macs refused one now and then (twice in 2026-12).
    func dial(_ port: UInt16) -> Int32 {
        var fd = uvm_tcp_open("127.0.0.1", port, 0)
        for _ in 0..<2 where fd < 0 {
            print("connect to 127.0.0.1:\(port) failed: \(String(cString: strerror(errno))); trying again")
            usleep(200_000)
            fd = uvm_tcp_open("127.0.0.1", port, 0)
        }
        XCTAssertGreaterThanOrEqual(fd, 0)
        var wait = timeval(tv_sec: 20, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        return fd
    }

    func testBytesBothWaysAndHalfClose() throws {
        try eachAgent { name in
            let server = try TestServer(serve: TestServer.echo)
            defer { server.stop() }
            let port = try publish(server.port)
            let group = DispatchGroup()
            for i in 0..<8 {
                let fd = dial(port), data = pattern(3_000_000 + i, i)
                Thread.detachNewThread {
                    try? FD.writeAll(fd, data)
                    shutdown(fd, Int32(SHUT_WR))
                }
                group.enter()
                Thread.detachNewThread {
                    XCTAssertEqual(readAll(fd), data, "\(name), connection \(i)")
                    close(fd)
                    group.leave()
                }
            }
            XCTAssertEqual(group.wait(timeout: .now() + 60), .success)
        }
    }

    func testManyConnections() throws {
        try eachAgent { name in
            let server = try TestServer { fd in
                try? FD.writeAll(fd, Data("hello".utf8))
                close(fd)
            }
            defer { server.stop() }
            let port = try publish(server.port)
            for i in 0..<200 {
                let fd = dial(port)
                XCTAssertEqual(readAll(fd), Data("hello".utf8), "\(name), connection \(i)")
                close(fd)
            }
        }
    }

    func testNothingListens() throws {
        try eachAgent { name in
            let server = try TestServer(serve: TestServer.echo)
            server.stop()
            let log = Collector()
            let fd = dial(try publish(server.port) { log.add(Data($0.utf8)) })
            XCTAssertNil(readAll(fd), "\(name): the connection breaks off")
            close(fd)
            XCTAssertEqual(log.text, "", "a closed port is nothing to report")
        }
    }

    func testAServerThatBreaksOff() throws {
        try eachAgent { name in
            let server = try TestServer { fd in
                var byte: UInt8 = 0
                _ = recv(fd, &byte, 1, 0)
                uvm_tcp_reset(fd)
            }
            defer { server.stop() }
            let fd = dial(try publish(server.port))
            try FD.writeAll(fd, Data([1]))
            _ = readAll(fd)
            let deadline = Date().addingTimeInterval(10)
            var failed = false
            while !failed, Date() < deadline {
                failed = (try? FD.writeAll(fd, Data([1]))) == nil
                usleep(50_000)
            }
            XCTAssertTrue(failed, "\(name): what the client still sends fails")
            close(fd)
        }
    }

    func testAClientThatBreaksOff() throws {
        try eachAgent { name in
            let ended = DispatchSemaphore(value: 0)
            let server = try TestServer { fd in
                var byte: UInt8 = 0
                while recv(fd, &byte, 1, 0) > 0 {}
                ended.signal()
                close(fd)
            }
            defer { server.stop() }
            let fd = dial(try publish(server.port))
            try FD.writeAll(fd, Data([1]))
            usleep(300_000)
            uvm_tcp_reset(fd)
            XCTAssertEqual(ended.wait(timeout: .now() + 10), .success, name)
        }
    }

    func testAClientThatStopsReadingGoesAway() throws {
        try eachAgent { name in
            let ended = DispatchSemaphore(value: 0)
            let server = try TestServer { fd in
                let block = Data(count: 1 << 20)
                while (try? FD.writeAll(fd, block)) != nil {}
                ended.signal()
                close(fd)
            }
            defer { server.stop() }
            let fd = dial(try publish(server.port))
            sleep(1)
            uvm_tcp_reset(fd)
            XCTAssertEqual(ended.wait(timeout: .now() + 10), .success, name)
        }
    }

    func testIPv6LoopbackOfTheGuest() throws {
        try eachAgent { name in
            let server = try TestServer("::1", serve: TestServer.echo)
            defer { server.stop() }
            let fd = dial(try publish(server.port))
            try FD.writeAll(fd, Data("six".utf8))
            shutdown(fd, Int32(SHUT_WR))
            XCTAssertEqual(readAll(fd), Data("six".utf8), name)
            close(fd)
        }
    }

    func testConnectOfTheAgentItself() throws {
        try eachAgent { name in
            let server = try TestServer(serve: TestServer.echo)
            defer { server.stop() }
            XCTAssertTrue(try AgentClient.ping(try agent.connect()).features?.contains("connect") ?? false, name)

            let channel = try agent.connect()
            let request = try Frame.json(.request, AgentProtocol.Request(op: .connect, port: server.port))
            try FD.writeAll(channel.fd, request.encoded() + Data("right behind".utf8))
            channel.shutdownWrite()
            let answer = try XCTUnwrap(try channel.receive())
            XCTAssertEqual(answer.type, .response, name)
            XCTAssertEqual(channel.takeBuffered() + (readAll(channel.fd) ?? Data()), Data("right behind".utf8), name)

            for (bad, text) in [(AgentProtocol.Request(op: .connect), "port"), (.init(op: .connect, port: 80, host: "localhost"), "failed: "),
                                (.init(op: .connect, port: 1), "refused: "), (.init(op: .connect, port: 1, host: "127.0.0.1"), "refused: ")] {
                let channel = try agent.connect()
                try channel.send(Frame.json(.request, bad))
                let answer = try XCTUnwrap(try channel.receive())
                XCTAssertEqual(answer.type, .error)
                XCTAssertTrue(String(decoding: answer.payload, as: UTF8.self).contains(text), "\(name): \(String(decoding: answer.payload, as: UTF8.self))")
            }
        }
    }

    func testConnectionsWaitForTheAgent() throws {
        let server = try TestServer(serve: TestServer.echo)
        defer { server.stop() }
        agent = try AgentProcess.uvmAgent()
        let path = agent.socketPath, begin = Date().addingTimeInterval(1)
        let publisher = try PortPublisher([PublishedPort(hostPort: 0, guestPort: server.port)])
        self.publisher = publisher
        publisher.start { if Date() < begin { throw UVMError("not yet") }; return try UnixSocket.connect(path: path) }
        let fd = dial(publisher.published[0].hostPort)
        try FD.writeAll(fd, Data("early".utf8))
        shutdown(fd, Int32(SHUT_WR))
        XCTAssertEqual(readAll(fd), Data("early".utf8))
        close(fd)
    }

    func testAnAgentWithoutConnect() throws {
        let path = "/tmp/uvm-old-\(UUID().uuidString.prefix(6))", listener = try UnixSocket.listen(path: path)
        defer { unlink(path) }
        Thread.detachNewThread {
            while true {
                let client = accept(listener, nil, nil)
                if client < 0 { return }
                let channel = FrameChannel(fd: client)
                _ = try? channel.receive()
                try? channel.send(Frame(.error, Data("expected a request frame".utf8)))
            }
        }
        let log = Collector(), publisher = try PortPublisher([PublishedPort(hostPort: 0, guestPort: 80)])
        self.publisher = publisher
        publisher.start(log: { log.add(Data(($0 + "\n").utf8)) }) { try UnixSocket.connect(path: path) }
        for _ in 0..<3 {
            let fd = dial(publisher.published[0].hostPort)
            XCTAssertNil(readAll(fd))
            close(fd)
        }
        XCTAssertEqual(log.text.split(separator: "\n").count, 1, log.text)
        XCTAssertTrue(log.text.contains("built again"))
    }

    func testAPortThatIsTaken() throws {
        let first = try PortPublisher([PublishedPort(hostPort: 0, guestPort: 80)])
        let port = first.published[0].hostPort
        XCTAssertThrowsError(try PortPublisher([PublishedPort(hostPort: 0, guestPort: 1), PublishedPort(hostPort: port, guestPort: 80)])) {
            XCTAssertEqual(($0 as? UVMError)?.tag, "port-taken")
            XCTAssertTrue("\($0)".contains("127.0.0.1:\(port)"), "\($0)")
        }
        first.start { throw UVMError("none") }
        first.stop()
        usleep(600_000)
        publisher = try PortPublisher([PublishedPort(hostPort: port, guestPort: 80)])
    }
}
