import Foundation
import XCTest
@testable import UVMCore
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

final class DiskWritesTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("diskwrites-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
    }

    private func makeDisk(size: Int = 1 << 20) throws -> URL {
        let disk = dir.appendingPathComponent("disk.img")
        XCTAssertTrue(FileManager.default.createFile(atPath: disk.path, contents: nil))
        XCTAssertEqual(truncate(disk.path, off_t(size)), 0)
        return disk
    }

    /// A file laid out as block_cow.c makes it.
    private func makeWrites(for stamp: DiskWrites.Stamp, written: [UInt64]) throws -> URL {
        let url = dir.appendingPathComponent(DiskWrites.fileName)
        let pages = (stamp.size + 4095) / 4096, bitmapBytes = (pages + 7) / 8
        var bitmap = [UInt8](repeating: 0, count: Int(bitmapBytes))
        for p in written { bitmap[Int(p / 8)] |= UInt8(1 << (p % 8)) }
        var trailer = Data(Array("UVMCOW1".utf8) + [0])
        for word in [stamp.size, stamp.size, stamp.modified] { withUnsafeBytes(of: word.littleEndian) { trailer.append(contentsOf: $0) } }
        XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: nil))
        let h = try FileHandle(forWritingTo: url)
        try h.seek(toOffset: pages * 4096)
        h.write(Data(bitmap) + trailer)
        try h.close()
        return url
    }

    private var record: URL { dir.appendingPathComponent(DiskWrites.recordName) }

    func testCountsWrittenPages() throws {
        let stamp = try DiskWrites.stamp(of: try makeDisk(), base: nil)
        let writes = try makeWrites(for: stamp, written: [0, 3, 200, 255])
        XCTAssertEqual(DiskWrites.trailer(of: writes), .init(size: stamp.size, baseSize: stamp.size, baseModified: stamp.modified))
        XCTAssertEqual(DiskWrites.writtenPages(of: writes), 4)
        XCTAssertTrue(DiskWrites.hasChanges(in: dir))
        try Data("not a writes file".utf8).write(to: writes)
        XCTAssertNil(DiskWrites.trailer(of: writes))
        XCTAssertEqual(DiskWrites.writtenPages(of: writes), 0)
        XCTAssertEqual(DiskWrites.writtenPages(of: dir.appendingPathComponent("none")), 0)
    }

    func testFirstStartMakesTheRecord() throws {
        let disk = try makeDisk()
        let base = BaseImage(sha256: "aa", size: 1, osVersion: "15", recipe: "r1")
        let writes = try DiskWrites.prepare(directory: dir, disk: disk, base: base, instance: "a")
        XCTAssertEqual(writes, dir.appendingPathComponent("disk.writes"))
        let saved = try JSON.read(DiskWrites.Stamp.self, from: record)
        XCTAssertEqual(saved, try DiskWrites.stamp(of: disk, base: base))
        XCTAssertEqual(saved.recipe, "r1")
    }

    func testKeptWhenItBelongsToTheDisk() throws {
        let disk = try makeDisk()
        let stamp = try DiskWrites.stamp(of: disk, base: nil)
        try JSON.write(stamp, to: record)
        let writes = try makeWrites(for: stamp, written: [7])
        XCTAssertEqual(DiskWrites.decide(writes: writes, record: record, current: stamp), .keep)
        XCTAssertEqual(try DiskWrites.prepare(directory: dir, disk: disk, base: nil, instance: "a"), writes)
        XCTAssertEqual(DiskWrites.writtenPages(of: writes), 1)
    }

    func testNothingWrittenStartsAnew() throws {
        let disk = try makeDisk()
        var old = try DiskWrites.stamp(of: disk, base: nil)
        old.modified += 1
        let writes = try makeWrites(for: old, written: [])
        XCTAssertEqual(DiskWrites.decide(writes: writes, record: record, current: try DiskWrites.stamp(of: disk, base: nil)), .fresh)
        _ = try DiskWrites.prepare(directory: dir, disk: disk, base: nil, instance: "a")
        XCTAssertFalse(FileManager.default.fileExists(atPath: writes.path))
    }

    func testRefusedWhenTheDiskChanged() throws {
        let disk = try makeDisk()
        let stamp = try DiskWrites.stamp(of: disk, base: nil)
        try JSON.write(stamp, to: record)
        let writes = try makeWrites(for: stamp, written: [1, 2])
        var times = [timespec(tv_sec: 1_000_000, tv_nsec: 0), timespec(tv_sec: 1_000_000, tv_nsec: 0)]
        XCTAssertEqual(utimensat(AT_FDCWD, disk.path, &times, 0), 0)
        XCTAssertThrowsError(try DiskWrites.prepare(directory: dir, disk: disk, base: nil, instance: "web")) { error in
            let e = error as? UVMError
            XCTAssertEqual(e?.tag, "writes-mismatch")
            XCTAssertTrue(e?.message.contains("has changed since") == true, e?.message ?? "")
            XCTAssertTrue(e?.message.contains("`uvm rm web`") == true)
            XCTAssertTrue(e?.message.contains(writes.path) == true)
        }
        XCTAssertEqual(DiskWrites.writtenPages(of: writes), 2)
    }

    func testRefusedWhenTheBaseWasMadeAgain() throws {
        let disk = try makeDisk()
        let then = try DiskWrites.stamp(of: disk, base: BaseImage(sha256: "aa", size: 1, recipe: "r1"))
        try JSON.write(then, to: record)
        let writes = try makeWrites(for: then, written: [1])
        let now = try DiskWrites.stamp(of: disk, base: BaseImage(sha256: "aa", size: 1, recipe: "r2"))
        guard case let .refuse(why) = DiskWrites.decide(writes: writes, record: record, current: now) else { return XCTFail() }
        XCTAssertTrue(why.contains("made again"), why)
        let other = try DiskWrites.stamp(of: disk, base: BaseImage(sha256: "bb", size: 1, recipe: "r1"))
        guard case .refuse = DiskWrites.decide(writes: writes, record: record, current: other) else { return XCTFail() }
    }

    func testRefusedWithoutARecord() throws {
        let disk = try makeDisk()
        let writes = try makeWrites(for: try DiskWrites.stamp(of: disk, base: nil), written: [1])
        guard case let .refuse(why) = DiskWrites.decide(writes: writes, record: record, current: try DiskWrites.stamp(of: disk, base: nil))
        else { return XCTFail() }
        XCTAssertTrue(why.contains("no record"), why)
    }

    func testTurnedOffWithoutSyncIsRefused() throws {
        let disk = try makeDisk()
        let stamp = try DiskWrites.stamp(of: disk, base: nil)
        try JSON.write(stamp, to: record)
        let writes = try makeWrites(for: stamp, written: [4, 5])
        try DiskWrites.markRunning(in: dir)
        XCTAssertTrue(DiskWrites.wasRunning(in: dir))
        XCTAssertEqual(DiskWrites.decide(writes: writes, record: record, current: stamp, wasRunning: true), .unclean("8 KiB"))
        XCTAssertThrowsError(try DiskWrites.prepare(directory: dir, disk: disk, base: nil, instance: "web")) { error in
            let e = error as? UVMError
            XCTAssertEqual(e?.tag, "writes-unclean")
            XCTAssertTrue(e?.message.contains("turned off without syncing") == true, e?.message ?? "")
            XCTAssertTrue(e?.message.contains("`uvm rm web` and `uvm run` again start fresh") == true)
            XCTAssertTrue(e?.message.contains("delete \(writes.path)") == true)
        }
        XCTAssertEqual(DiskWrites.writtenPages(of: writes), 2)
        DiskWrites.markStopped(in: dir)
        XCTAssertFalse(DiskWrites.wasRunning(in: dir))
        XCTAssertEqual(try DiskWrites.prepare(directory: dir, disk: disk, base: nil, instance: "web"), writes)
    }

    func testTurnedOffWithNothingWrittenStarts() throws {
        let disk = try makeDisk()
        try DiskWrites.markRunning(in: dir)
        let writes = try makeWrites(for: try DiskWrites.stamp(of: disk, base: nil), written: [])
        XCTAssertEqual(try DiskWrites.prepare(directory: dir, disk: disk, base: nil, instance: "a"), writes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: writes.path))
        XCTAssertEqual(DiskWrites.decide(writes: writes, record: record, current: try DiskWrites.stamp(of: disk, base: nil), wasRunning: true), .fresh)
    }

    func testCommaInThePathIsRefused() throws {
        let odd = dir.appendingPathComponent("a,b")
        try FileManager.default.createDirectory(at: odd, withIntermediateDirectories: true)
        XCTAssertThrowsError(try DiskWrites.prepare(directory: odd, disk: try makeDisk(), base: nil, instance: "a"))
    }

    func testBuildMessage() {
        let text = DiskWrites.lostInBuild(step: 3, layer: "/Volumes/uvmdata")
        XCTAssertTrue(text.hasPrefix("build step 3 wrote to the system disk, outside /Volumes/uvmdata"))
        XCTAssertTrue(text.contains("uvm-init writable"))
    }

    func testStartEnvironmentNamesTheFile() {
        var spec = DirectBoot.Spec(uvmStart: URL(fileURLWithPath: "/x/uvm-start"), base: URL(fileURLWithPath: "/b/disk.img"),
                                   vmDirectory: URL(fileURLWithPath: "/tmp/vm"), cpus: 1, memoryMB: 1024, systemID: "00",
                                   environment: ["WRITES": "/elsewhere"], writes: URL(fileURLWithPath: "/i/a/disk.writes"))
        XCTAssertEqual(spec.startEnvironment(eventsFD: 3)["WRITES"], "/i/a/disk.writes")
        spec.writes = nil
        XCTAssertNil(spec.startEnvironment(eventsFD: 3)["WRITES"])
    }
}

final class RunFolderTests: XCTestCase {
    var parent: URL!

    override func setUpWithError() throws {
        parent = FileManager.default.temporaryDirectory.appendingPathComponent("runfolder-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: parent)
    }

    private func mode(_ path: String) -> mode_t {
        var st = stat()
        XCTAssertEqual(lstat(path, &st), 0)
        return st.st_mode & 0o777
    }

    private func assertRefused(_ path: String, uid: uid_t = getuid(), _ words: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try RunFolder.ensure(path, uid: uid), file: file, line: line) { error in
            let e = error as? UVMError
            XCTAssertEqual(e?.tag, "unsafe-run-folder", file: file, line: line)
            XCTAssertTrue(e?.message.contains(words) == true, e?.message ?? "", file: file, line: line)
        }
    }

    func testMadePrivate() throws {
        let path = parent.appendingPathComponent("uvm-1").path
        let old = umask(0)
        defer { umask(old) }
        XCTAssertEqual(try RunFolder.ensure(path).path, path)
        XCTAssertEqual(mode(path), 0o700)
        XCTAssertNoThrow(try RunFolder.ensure(path))
    }

    func testSymbolicLinkRefused() throws {
        let target = parent.appendingPathComponent("elsewhere").path
        XCTAssertEqual(mkdir(target, 0o700), 0)
        let path = parent.appendingPathComponent("uvm-1").path
        XCTAssertEqual(symlink(target, path), 0)
        assertRefused(path, "a symbolic link")
        let file = parent.appendingPathComponent("uvm-2").path
        XCTAssertTrue(FileManager.default.createFile(atPath: file, contents: nil))
        assertRefused(file, "not a folder")
    }

    func testSomeoneElsesFolderRefused() throws {
        let path = parent.appendingPathComponent("uvm-1").path
        XCTAssertEqual(mkdir(path, 0o700), 0)
        assertRefused(path, uid: getuid() + 1, "belongs to user \(getuid())")
    }

    func testOpenToOthersRefused() throws {
        let path = parent.appendingPathComponent("uvm-1").path
        XCTAssertEqual(mkdir(path, 0o700), 0)
        XCTAssertEqual(chmod(path, 0o755), 0)
        assertRefused(path, "mode 755")
    }
}
