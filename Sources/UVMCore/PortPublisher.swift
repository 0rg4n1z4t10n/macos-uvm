import CUVMShims
import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Publishes TCP ports of a guest on this machine for a VM whose agent is reached in this process; uvm-vmm has its own
/// (vmm/hv/src/lib/publish.c). Each connection becomes one agent connection with the operation `connect`.
public final class PortPublisher: @unchecked Sendable {
    /// The ports, with those chosen for 0.
    public let published: [PublishedPort]
    private let listeners: [Int32]
    private let lock = NSLock()
    private var stopped = false
    private var answered = false
    private var complained = Set<UInt16>()

    /// How long a connection waits for the first answer of the guest's agent, and for one later.
    static let startWait = 120.0, laterWait = 5.0

    /// Takes the ports, so that one that can't be had is known before the VM starts.
    public init(_ ports: [PublishedPort]) throws {
        var fds: [Int32] = [], taken: [PublishedPort] = []
        for var port in ports {
            let fd = uvm_tcp_open(port.address, port.hostPort, 128)
            guard fd >= 0 else {
                let why = String(cString: strerror(errno))
                for fd in fds { close(fd) }
                throw UVMError("cannot publish port \(port.hostAddress): \(why)", tag: "port-taken")
            }
            _ = fcntl(fd, F_SETFL, O_NONBLOCK)
            port.hostPort = uvm_tcp_port(fd)
            fds.append(fd)
            taken.append(port)
        }
        listeners = fds
        published = taken
    }

    /// Serves until `stop`. `openAgent` gives a new connection to the guest's agent, or throws while there is none.
    public func start(log: @escaping @Sendable (String) -> Void = { _ in }, openAgent: @escaping @Sendable () throws -> Int32) {
        signal(SIGPIPE, SIG_IGN)
        Thread.detachNewThread { [self] in
            var polled = listeners.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
            while !isStopped {
                guard poll(&polled, nfds_t(polled.count), 250) > 0 else { continue }
                for (i, p) in polled.enumerated() where p.revents != 0 {
                    let client = accept(p.fd, nil, nil)
                    guard client >= 0 else {
                        if errno == EMFILE || errno == ENFILE { usleep(100_000) }
                        continue
                    }
                    _ = fcntl(client, F_SETFD, FD_CLOEXEC)
                    _ = fcntl(client, F_SETFL, 0)
                    let port = published[i].guestPort
                    Thread.detachNewThread { [self] in serve(client, port, log, openAgent) }
                }
            }
            for fd in listeners { close(fd) }
        }
    }

    public func stop() {
        lock.lock()
        stopped = true
        lock.unlock()
    }

    private var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    private func serve(_ client: Int32, _ port: UInt16, _ log: (String) -> Void, _ openAgent: () throws -> Int32) {
        let began = Date()
        while !isStopped {
            if let guest = try? openAgent(), guest >= 0 {
                if let answer = Self.ask(guest, port) {
                    lock.lock()
                    answered = true
                    let news = answer.type != .response && !answer.payload.starts(with: Data("refused:".utf8)) && complained.insert(port).inserted
                    lock.unlock()
                    if answer.type == .response {
                        _ = uvm_relay(client, guest, nil, 0, 0)
                        return
                    }
                    close(guest)
                    if news {
                        log("published port \(port): the agent in the guest says: \(String(decoding: answer.payload.prefix(500), as: UTF8.self))"
                            + " (an image made by an older uvm has to be built again to publish ports)")
                    }
                    break
                }
                close(guest)
            }
            lock.lock()
            let wait = answered ? Self.laterWait : Self.startWait
            lock.unlock()
            if Date().timeIntervalSince(began) > wait { break }
            usleep(100_000)
        }
        uvm_tcp_reset(client)
    }

    /// The agent's answer, read to its last byte and no further, or nil when there is none.
    private static func ask(_ guest: Int32, _ port: UInt16) -> Frame? {
        var wait = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(guest, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        guard let request = try? Frame.json(.request, AgentProtocol.Request(op: .connect, port: port)),
              (try? FD.writeAll(guest, request.encoded())) != nil
        else { return nil }
        var data = Data(), want = 5
        while data.count < want {
            guard let more = try? FD.read(guest, max: want - data.count) else { return nil }
            data.append(more)
            if data.count == 5 { want += data.dropFirst().reduce(0) { $0 << 8 | Int($1) } }
            if want > 65536 { return nil }
        }
        wait.tv_sec = 0
        setsockopt(guest, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        return try? Frame.parse(data)?.0
    }
}
