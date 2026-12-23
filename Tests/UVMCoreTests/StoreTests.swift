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

    func testControlSocketPathFallback() {
        let long = URL(fileURLWithPath: "/" + String(repeating: "x", count: 120))
        XCTAssertTrue(ControlSocket.path(for: long, name: "n").hasPrefix("/tmp/uvm-"))
        XCTAssertEqual(ControlSocket.path(for: URL(fileURLWithPath: "/a"), name: "n"), "/a/control.sock")
    }
}
