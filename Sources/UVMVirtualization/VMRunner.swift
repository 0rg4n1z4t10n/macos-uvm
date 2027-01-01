#if os(macOS) && arch(arm64)
import Foundation
import UVMCore
import Virtualization

/// Hands a result from the main actor to a thread that waits for it.
private final class Opened: @unchecked Sendable {
    private let done = DispatchSemaphore(value: 0)
    private var result: Result<Int32, Error> = .failure(UVMError("no connection"))
    func set(_ r: Result<Int32, Error>) { result = r; done.signal() }
    func wait() throws -> Int32 { done.wait(); return try result.get() }
}

/// Owns one running VM: starts it, serves its control socket, and stops it.
/// All Virtualization.framework calls happen on the main queue.
@MainActor
public final class VMRunner: NSObject, VZVirtualMachineDelegate, VMHandle {
    public let bundle: VMBundle
    public let config: VMConfig
    public let controlPath: String
    public private(set) var vm: VZVirtualMachine!
    public let configuration: VZVirtualMachineConfiguration
    private var stopWaiters: [CheckedContinuation<Void, Never>] = []
    public private(set) var stopError: Error?
    public private(set) var stopped = false
    private var controlFD: Int32 = -1
    var publisher: PortPublisher?
    private var liveConnections: [ObjectIdentifier: VZVirtioSocketConnection] = [:]
    /// Called on the main actor when the guest stops by itself or after `stop`.
    public var onStop: ((Error?) -> Void)?

    public init(bundle: VMBundle, config: VMConfig, options: RunOptions, controlPath: String) throws {
        self.bundle = bundle
        self.config = config
        self.controlPath = controlPath
        configuration = try VMFactory.configuration(bundle: bundle, config: config, options: options)
        super.init()
        vm = VZVirtualMachine(configuration: configuration)
        vm.delegate = self
    }

    // MARK: Lifecycle

    public func pause() async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            vm.pause { cont.resume(with: $0) }
        }
    }

    public func resume() async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            vm.resume { cont.resume(with: $0) }
        }
    }

    /// Copies the disk of the running VM into `directory` (with NVRAM and config).
    /// The guest flushes its file systems first and is paused during the clone,
    /// so the copy is what a power cut at that instant would leave: APFS boots it
    /// cleanly. No memory state is kept; the copy is always cold booted.
    public func snapshotDisk(to directory: URL) async throws {
        await run(["/bin/sync"])
        try await pause()
        do {
            try VMBundle.copyFiles(from: bundle.url, to: directory)
        } catch {
            try? await resume()
            throw error
        }
        try await resume()
    }

    @discardableResult
    func run(_ argv: [String]) async -> Int32 {
        guard let channel = try? await connectAgent() else { return -1 }
        let request = AgentProtocol.Request(op: .exec, argv: argv, user: "root")
        return await Task.detached {
            (try? AgentClient.exec(channel, request, io: .init(stdin: nil, stdout: { _ in }, stderr: { _ in }), stdinData: Data())) ?? -1
        }.value
    }

    public func start(recovery: Bool = false) async throws {
        let options = VZMacOSVirtualMachineStartOptions()
        options.startUpFromMacOSRecovery = recovery
        do {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                vm.start(options: options) { error in
                    if let error { cont.resume(throwing: error) } else { cont.resume() }
                }
            }
        } catch {
            throw VMFactory.translate(error)
        }
        try startControlServer()
        publisher?.start(log: { FileHandle.standardError.write(Data("uvm: \($0)\n".utf8)) }) { [weak self] in
            let opened = Opened()
            Task { @MainActor [weak self] in
                do { opened.set(.success(try await self?.agentFD() ?? -1)) } catch { opened.set(.failure(error)) }
            }
            return try opened.wait()
        }
    }

    public func waitUntilStopped() async {
        if stopped { return }
        await withCheckedContinuation { stopWaiters.append($0) }
    }

    private func markStopped(_ error: Error?) {
        guard !stopped else { return }
        stopped = true
        stopError = error
        publisher?.stop()
        if controlFD >= 0 {
            close(controlFD)
            controlFD = -1
            unlink(controlPath)
        }
        for c in liveConnections.values { c.close() }
        liveConnections.removeAll()
        let waiters = stopWaiters
        stopWaiters.removeAll()
        for w in waiters { w.resume() }
        onStop?(error)
    }

    nonisolated public func guestDidStop(_ virtualMachine: VZVirtualMachine) {
        Task { @MainActor in self.markStopped(nil) }
    }

    nonisolated public func virtualMachine(_ virtualMachine: VZVirtualMachine, didStopWithError error: Error) {
        Task { @MainActor in self.markStopped(error) }
    }

    /// Asks the guest to shut down (through the agent, else the power button),
    /// and forces it off after `timeout` seconds.
    public func stop(timeout: TimeInterval) async { await stop(timeout: timeout, force: false) }

    public func stop(timeout: TimeInterval, force: Bool) async {
        if stopped { return }
        if !force {
            var asked = false
            if config.agent, let channel = try? await connectAgent() {
                await Task.detached { AgentClient.sync(channel) }.value
            }
            if config.agent, let channel = try? await connectAgent() {
                let ok = await Task.detached { (try? AgentClient.shutdown(channel)) != nil }.value
                asked = ok
            }
            if !asked, vm.canRequestStop { try? vm.requestStop() }
            let deadline = Date().addingTimeInterval(timeout)
            while !stopped, Date() < deadline {
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        if !stopped, vm.canStop {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                vm.stop { _ in cont.resume() }
            }
            markStopped(nil)
        }
    }

    // MARK: Agent

    /// Opens a raw vsock connection to uvm-agent.
    public func connectAgentConnection() async throws -> VZVirtioSocketConnection {
        guard let device = vm.socketDevices.first as? VZVirtioSocketDevice else {
            throw UVMError("VM has no socket device")
        }
        return try await withCheckedThrowingContinuation { cont in
            device.connect(toPort: AgentProtocol.port) { result in
                cont.resume(with: result)
            }
        }
    }

    public func connectAgent() async throws -> FrameChannel { FrameChannel(fd: try await agentFD()) }

    private func agentFD() async throws -> Int32 {
        let connection = try await connectAgentConnection()
        let fd = dup(connection.fileDescriptor)
        connection.close()
        guard fd >= 0 else { throw UVMError("cannot duplicate agent connection") }
        return fd
    }

    /// Waits until the agent answers a ping.
    public func waitForAgent(timeout: TimeInterval) async throws -> AgentProtocol.Info {
        let deadline = Date().addingTimeInterval(timeout)
        var lastError: Error = UVMError("timed out")
        while Date() < deadline {
            if stopped { throw UVMError("the VM stopped before its agent came up") }
            do {
                let channel = try await connectAgent()
                return try await Task.detached { try AgentClient.ping(channel) }.value
            } catch {
                lastError = error
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        throw UVMError("guest agent did not answer within \(Int(timeout)) s (\(lastError))", tag: "agent-timeout")
    }

    // MARK: Control socket

    private func startControlServer() throws {
        controlFD = try UnixSocket.listen(path: controlPath)
        let fd = controlFD
        Thread.detachNewThread { [weak self] in
            while true {
                let client = accept(fd, nil, nil)
                if client < 0 {
                    if errno == EINTR { continue }
                    return
                }
                Thread.detachNewThread {
                    guard let line = readLine(fd: client) else { close(client); return }
                    Task { @MainActor [weak self] in
                        guard let self else { close(client); return }
                        await self.handleControl(line.trimmingCharacters(in: .whitespaces), client: client)
                    }
                }
            }
        }
    }

    private func reply(_ fd: Int32, _ text: String) {
        try? FD.writeAll(fd, Data((text + "\n").utf8))
    }

    private func handleControl(_ command: String, client: Int32) async {
        switch command {
        case "STATUS":
            reply(client, stopped ? "stopped" : "running")
            close(client)
        case "STOP":
            reply(client, "OK")
            close(client)
            await stop(timeout: 60)
        case "KILL":
            reply(client, "OK")
            close(client)
            await stop(timeout: 0, force: true)
        case "PORTS":
            reply(client, (["OK"] + (publisher?.published ?? []).map(\.description)).joined(separator: " "))
            close(client)
        case "AGENT":
            do {
                let connection = try await connectAgentConnection()
                let key = ObjectIdentifier(connection)
                liveConnections[key] = connection
                reply(client, "OK")
                let guestFD = connection.fileDescriptor
                Thread.detachNewThread { [weak self] in
                    let group = DispatchGroup()
                    group.enter()
                    Thread.detachNewThread {
                        FD.pump(from: client, to: guestFD)
                        shutdown(guestFD, SHUT_WR)
                        group.leave()
                    }
                    FD.pump(from: guestFD, to: client)
                    shutdown(client, SHUT_WR)
                    group.wait()
                    close(client)
                    Task { @MainActor [weak self] in
                        self?.liveConnections.removeValue(forKey: key)?.close()
                    }
                }
            } catch {
                reply(client, "ERR guest agent unavailable: \(error)")
                close(client)
            }
        default:
            reply(client, "ERR unknown command")
            close(client)
        }
    }
}
#endif
