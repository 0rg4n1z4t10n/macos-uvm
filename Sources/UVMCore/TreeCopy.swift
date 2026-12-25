import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// docker cp's rules for what ends up where.
public enum CopyRules {
    public enum Kind: String, Sendable { case file, directory, missing }

    /// `tar -c -C directory member`; member "." archives the directory's contents.
    public struct TarSource: Equatable, Sendable {
        public var directory: String
        public var member: String
        public init(directory: String, member: String) { self.directory = directory; self.member = member }
    }

    public enum Plan: Equatable, Sendable {
        case file(destination: String)
        /// Extract `source` into `destination`, creating it first when `create` is set.
        case directory(source: TarSource, destination: String, create: Bool)
    }

    public static func plan(source: String, sourceKind: Kind, destination: String, destinationKind: Kind) throws -> Plan {
        switch (sourceKind, destinationKind) {
        case (.missing, _):
            throw UVMError.notFound(source)
        case (.file, .directory):
            return .file(destination: join(destination, basename(trimSlashes(source))))
        case (.file, .missing) where destination.hasSuffix("/"):
            throw UVMError.notFound("directory \(destination)")
        case (.file, _):
            return .file(destination: destination)
        case (.directory, .file):
            throw UVMError.usage("cannot copy directory \(source) onto file \(destination)")
        case (.directory, .missing):
            return .directory(source: TarSource(directory: source, member: "."), destination: destination, create: true)
        case (.directory, .directory):
            let trimmed = trimSlashes(source)
            let name = basename(trimmed)
            if name == "." || trimmed == "/" {
                return .directory(source: TarSource(directory: source, member: "."), destination: destination, create: false)
            }
            let member = name.hasPrefix("-") ? "./" + name : name
            return .directory(source: TarSource(directory: dirname(trimmed), member: member), destination: destination, create: false)
        }
    }

    public static func hostKind(_ path: String) -> Kind {
        var st = stat()
        guard stat(path, &st) == 0 else { return .missing }
        return (st.st_mode & S_IFMT) == S_IFDIR ? .directory : .file
    }

    /// A guest command that prints the kind of $1.
    public static func probeArgv(_ path: String) -> [String] {
        ["/bin/sh", "-c", "if [ -d \"$1\" ]; then echo directory; elif [ -e \"$1\" ]; then echo file; else echo missing; fi",
         "sh", path]
    }

    public static func parseProbe(_ output: String) throws -> Kind {
        guard let kind = Kind(rawValue: output.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw UVMError("unexpected answer from the guest about a path: \(output)")
        }
        return kind
    }

    static func trimSlashes(_ path: String) -> String {
        var p = Substring(path)
        while p.count > 1, p.hasSuffix("/") { p = p.dropLast() }
        return String(p)
    }

    static func basename(_ path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return path }
        return String(path[path.index(after: slash)...])
    }

    static func dirname(_ path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "." }
        return slash == path.startIndex ? "/" : String(path[..<slash])
    }

    static func join(_ directory: String, _ name: String) -> String {
        directory.hasSuffix("/") ? directory + name : directory + "/" + name
    }
}

/// Copies folders through the guest agent as a tar stream (tar on both sides).
public enum TreeCopy {
    public static let guestTar = "/usr/bin/tar"

    public static func hostTar() -> String {
        if FileManager.default.isExecutableFile(atPath: "/usr/bin/tar") { return "/usr/bin/tar" }
        let path = ProcessInfo.processInfo.environment["PATH"] ?? "/bin:/usr/bin"
        for dir in path.split(separator: ":") where FileManager.default.isExecutableFile(atPath: "\(dir)/tar") {
            return "\(dir)/tar"
        }
        return "tar"
    }

    public static func createArguments(_ source: CopyRules.TarSource) -> [String] {
        ["-c", "-C", source.directory, "-f", "-", source.member]
    }

    public static func extractArguments(into directory: String) -> [String] {
        ["-x", "--no-same-owner", "-C", directory, "-f", "-"]
    }

    public static func guestKind(_ channel: FrameChannel, _ path: String) throws -> CopyRules.Kind {
        try CopyRules.parseProbe(try check(channel, CopyRules.probeArgv(path), user: nil))
    }

    public static func makeGuestDirectory(_ channel: FrameChannel, _ path: String, user: String?) throws {
        _ = try check(channel, ["/bin/mkdir", path], user: user)
    }

    /// Runs a short guest command and returns its output; fails with its error output when it fails.
    static func check(_ channel: FrameChannel, _ argv: [String], user: String?) throws -> String {
        let out = Buffer(), err = Buffer()
        let request = AgentProtocol.Request(op: .exec, argv: argv, user: user)
        let status = try AgentClient.exec(channel, request, io: .init(stdin: nil, stdout: out.add, stderr: err.add), stdinData: Data())
        guard status == 0 else {
            let message = err.text.trimmingCharacters(in: .whitespacesAndNewlines)
            throw UVMError(message.isEmpty ? "\(argv[0]) failed in the guest (status \(status))" : message, tag: "guest")
        }
        return out.text
    }

    /// Archives `source` on this machine and extracts it into `directory` in the guest.
    public static func send(_ source: CopyRules.TarSource, to channel: FrameChannel, into directory: String, user: String?) throws {
        let pipe = Pipe()
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: hostTar())
        tar.arguments = createArguments(source)
        tar.standardOutput = pipe
        try tar.run()
        let request = AgentProtocol.Request(op: .exec, argv: [guestTar] + extractArguments(into: directory), user: user)
        let status: Int32
        do {
            status = try AgentClient.exec(channel, request, io: .init(stdin: pipe.fileHandleForReading.fileDescriptor, stdout: { _ in }))
        } catch {
            tar.terminate()
            tar.waitUntilExit()
            throw error
        }
        if status != 0 { tar.terminate() }
        tar.waitUntilExit()
        guard status == 0 else { throw UVMError("tar failed in the guest (status \(status))", tag: "guest") }
        guard tar.terminationStatus == 0 else { throw UVMError("tar failed on this machine (status \(tar.terminationStatus))") }
    }

    /// Archives `source` in the guest and hands the archive to `sink` in order.
    public static func receive(_ source: CopyRules.TarSource, from channel: FrameChannel, user: String?,
                               to sink: @escaping (Data) throws -> Void) throws {
        let failure = Failure()
        let request = AgentProtocol.Request(op: .exec, argv: [guestTar] + createArguments(source), user: user)
        let status = try AgentClient.exec(channel, request, io: .init(stdin: nil, stdout: { data in
            guard failure.error == nil else { return }
            do {
                try sink(data)
            } catch {
                failure.error = error
                try? channel.send(Frame.json(.signal, AgentProtocol.SignalMessage(signal: SIGTERM)))
            }
        }), stdinData: Data())
        if let error = failure.error { throw error }
        guard status == 0 else { throw UVMError("tar failed in the guest (status \(status))", tag: "guest") }
    }

    /// Archives `source` in the guest and extracts it into `directory` on this machine.
    public static func extract(_ source: CopyRules.TarSource, from channel: FrameChannel, user: String?, into directory: String) throws {
        let pipe = Pipe()
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: hostTar())
        tar.arguments = extractArguments(into: directory)
        tar.standardInput = pipe
        try tar.run()
        let input = pipe.fileHandleForWriting
        do {
            try receive(source, from: channel, user: user) { try FD.writeAll(input.fileDescriptor, $0) }
        } catch {
            try? input.close()
            tar.waitUntilExit()
            throw error
        }
        try input.close()
        tar.waitUntilExit()
        guard tar.terminationStatus == 0 else { throw UVMError("tar failed on this machine (status \(tar.terminationStatus))") }
    }

    private final class Buffer: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func add(_ d: Data) { lock.lock(); data.append(d); lock.unlock() }
        var text: String { lock.lock(); defer { lock.unlock() }; return String(decoding: data, as: UTF8.self) }
    }

    private final class Failure: @unchecked Sendable {
        var error: Error?
    }
}
