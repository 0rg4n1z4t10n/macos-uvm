import Foundation
import XCTest
@testable import UVMCore

final class ControlSocketServerTests: XCTestCase {
    func testCommandsAndThePumpToTheGuest() throws {
        let directory = URL(fileURLWithPath: "/tmp/uvm-control-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let guestPath = directory.appendingPathComponent("guest").path, controlPath = directory.appendingPathComponent("control").path

        // A guest that reads to the end and answers what it read, so both directions and the half-close have to work.
        let guestListener = try UnixSocket.listen(path: guestPath)
        defer { close(guestListener) }
        Thread.detachNewThread {
            let fd = accept(guestListener, nil, nil)
            var all = Data(), byte = [UInt8](repeating: 0, count: 256)
            while case let n = read(fd, &byte, byte.count), n > 0 { all.append(contentsOf: byte[0..<n]) }
            try? FD.writeAll(fd, Data("got ".utf8) + all)
            close(fd)
        }

        let listener = try UnixSocket.listen(path: controlPath)
        defer { close(listener) }
        Thread.detachNewThread {
            ControlSocket.serve(listener) { command, client in
                guard command == "AGENT" else { return ControlSocket.answer(client, "ERR unknown command \(command)") }
                guard let guest = try? UnixSocket.connect(path: guestPath) else { return ControlSocket.answer(client, "ERR no guest") }
                ControlSocket.reply(client, "OK")
                ControlSocket.pump(client, guest)
                close(guest)
            }
        }

        XCTAssertEqual(try ControlSocket.command(controlPath, "  NOPE "), "ERR unknown command NOPE")

        let fd = try UnixSocket.connect(path: controlPath)
        defer { close(fd) }
        try FD.writeAll(fd, Data("AGENT\n".utf8))
        XCTAssertEqual(readLine(fd: fd), "OK")
        try FD.writeAll(fd, Data("hello".utf8))
        shutdown(fd, Int32(SHUT_WR))
        var reply = Data(), buffer = [UInt8](repeating: 0, count: 256)
        while case let n = read(fd, &buffer, buffer.count), n > 0 { reply.append(contentsOf: buffer[0..<n]) }
        XCTAssertEqual(String(decoding: reply, as: UTF8.self), "got hello")
    }
}
