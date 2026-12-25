import Foundation
import XCTest
@testable import UVMCore

/// Makes a small fake VM bundle: a sparse disk with a few non-zero regions.
func makeFakeBundle(at dir: URL, diskSize: UInt64 = 600 * 1024 * 1024) throws -> VMBundle {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let b = VMBundle(url: dir)
    try VMBundle.createSparseFile(at: b.diskURL, size: diskSize)
    let disk = try DiskFile(url: b.diskURL, writable: true)
    try disk.write(Data("boot sector".utf8), offset: 0)
    try disk.write(Data(repeating: 0xAB, count: 1024 * 1024), offset: 300 * 1024 * 1024 + 17)
    try disk.write(Data("tail".utf8), offset: diskSize - 4)
    try Data("nvram-bytes".utf8).write(to: b.nvramURL)
    var config = VMConfig(cpuCount: 2, memorySize: 4 * 1024 * 1024 * 1024, diskSize: diskSize)
    config.hardwareModel = Data("hw".utf8).base64EncodedString()
    config.macAddress = VMConfig.randomMACAddress()
    config.labels["test"] = "yes"
    try b.writeConfig(config)
    return b
}

/// Adds disks/NAME.img (sparse, with `bytes` at `offset`) and lists it in the bundle's config.
func addDisk(to bundle: VMBundle, name: String, size: UInt64, bytes: Data, at offset: UInt64) throws {
    let url = bundle.diskURL(named: name)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try VMBundle.createSparseFile(at: url, size: size)
    try DiskFile(url: url, writable: true).write(bytes, offset: offset)
    var config = try bundle.config()
    config.disks.append(DiskSpec(name: name, size: size))
    try bundle.writeConfig(config)
}

final class StoreTests: XCTestCase {
    var home: URL!
    var store: Store!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-test-\(UUID().uuidString)")
        store = try Store(paths: UVMPaths(home: home))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    func testImageAndInstanceLifecycle() throws {
        let src = try makeFakeBundle(at: home.appendingPathComponent("src"))
        let ref = try ImageReference(parsing: "local/test:1")
        let image = try store.saveImage(from: src, as: ref, meta: ImageMeta(reference: ref.description))
        XCTAssertEqual(store.images().map(\.reference), [ref])

        let inst = try store.createInstance(name: "one", from: image, ephemeral: true, shares: [], cpus: 3)
        XCTAssertEqual(inst.state, .stopped)
        let cfg = try inst.bundle.config()
        XCTAssertEqual(cfg.cpuCount, 3)
        XCTAssertNotEqual(cfg.macAddress, try src.config().macAddress)
        XCTAssertThrowsError(try store.createInstance(name: "one", from: image, ephemeral: false, shares: [])) { e in
            XCTAssertEqual((e as? UVMError)?.code, .alreadyExists)
        }

        do {
            let lock = try InstanceLock(url: inst.lockURL)
            XCTAssertEqual(try store.instance("one").state, .running)
            XCTAssertEqual(store.runningCount(), 1)
            XCTAssertThrowsError(try store.removeInstance("one"))
            _ = lock
        }
        XCTAssertEqual(try store.instance("one").state, .stopped)
        try store.removeInstance("one")
        XCTAssertThrowsError(try store.instance("one")) { XCTAssertEqual(($0 as? UVMError)?.code, .notFound) }

        try store.tag(ref, as: try ImageReference(parsing: "local/test:2"))
        XCTAssertEqual(store.images().count, 2)
        try store.removeImage(ref)
        XCTAssertEqual(store.images().count, 1)
    }

    func testExtraDisksAreClonedWithTheBundle() throws {
        let src = try makeFakeBundle(at: home.appendingPathComponent("src"), diskSize: 4 * 1024 * 1024)
        try addDisk(to: src, name: "data", size: 2 * 1024 * 1024, bytes: Data(repeating: 0x5A, count: 64 * 1024), at: 4096)
        try addDisk(to: src, name: "scratch", size: 1024 * 1024, bytes: Data("x".utf8), at: 0)
        let before = src.allocatedSize()

        let copy = try src.clone(to: home.appendingPathComponent("copy"))
        for name in ["data", "scratch"] {
            XCTAssertEqual(try Data(contentsOf: copy.diskURL(named: name)), try Data(contentsOf: src.diskURL(named: name)))
        }
        XCTAssertGreaterThanOrEqual(copy.allocatedSize(), 64 * 1024)

        let copied = home.appendingPathComponent("copied")
        try VMBundle.copyFiles(from: src.url, to: copied)
        XCTAssertEqual(try Data(contentsOf: VMBundle(url: copied).diskURL(named: "data")),
                       try Data(contentsOf: src.diskURL(named: "data")))

        let ref = try ImageReference(parsing: "local/disks:1")
        let image = try store.saveImage(from: src, as: ref, meta: ImageMeta(reference: ref.description))
        XCTAssertEqual(try Data(contentsOf: image.bundle.diskURL(named: "scratch")), try Data(contentsOf: src.diskURL(named: "scratch")))
        XCTAssertEqual(image.config.disks.map(\.name), ["data", "scratch"])
        XCTAssertGreaterThanOrEqual(image.bundle.allocatedSize(), 64 * 1024)

        let inst = try store.createInstance(name: "withdisks", from: image, ephemeral: false, shares: [])
        XCTAssertEqual(try Data(contentsOf: inst.bundle.diskURL(named: "data")), try Data(contentsOf: src.diskURL(named: "data")))
        try DiskFile(url: inst.bundle.diskURL(named: "data"), writable: true).write(Data([1]), offset: 0)
        XCTAssertEqual(try DiskFile(url: image.bundle.diskURL(named: "data"), writable: false).read(offset: 0, count: 1), Data([0]),
                       "an instance's disks are copies, not the image's own files")
        XCTAssertEqual(src.allocatedSize(), before)
    }

    func testAllocatedSizeCountsExtraDisks() throws {
        let src = try makeFakeBundle(at: home.appendingPathComponent("src"), diskSize: 4 * 1024 * 1024)
        let without = src.allocatedSize()
        try addDisk(to: src, name: "data", size: 8 * 1024 * 1024, bytes: Data(repeating: 1, count: 1024 * 1024), at: 0)
        XCTAssertGreaterThanOrEqual(src.allocatedSize(), without + 1024 * 1024)
    }

    func testControlSocketPathFallback() throws {
        let long = URL(fileURLWithPath: "/" + String(repeating: "x", count: 120))
        XCTAssertEqual(try ControlSocket.path(for: long, name: "n"), "/tmp/uvm-\(getuid())/n.sock")
        XCTAssertEqual(try ControlSocket.path(for: URL(fileURLWithPath: "/a"), name: "n"), "/a/control.sock")
    }
}
