import Foundation
import XCTest
@testable import UVMCore

private let base = BaseImage(sha256: String(repeating: "a", count: 64), size: 1, osVersion: "15.8.3", recipe: "r1", layout: BaseImage.hfsKCBoot)

private func manifest(_ text: String) throws -> BuildManifest {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bootargs-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("uvm.yaml")
    try text.write(to: file, atomically: true, encoding: .utf8)
    return try BuildManifest.load(from: file)
}

final class BootArgumentsTests: XCTestCase {
    func testImageArgumentsComeBeforeTheLayerCount() throws {
        let m = try manifest("from: recovery\nboot-args: [debug=0x100, -v]\n")
        XCTAssertEqual(m.bootArguments, ["debug=0x100", "-v"])
        var config = m.recoveryBuildConfig(base: base)
        XCTAssertEqual(config.bootArguments, ["debug=0x100", "-v"])
        XCTAssertEqual(DirectBoot.environment(config: config, disks: 2)["MORE_BOOT_ARGS"], "debug=0x100 -v uvm.layers=2")
        config.bootArguments = nil
        XCTAssertEqual(DirectBoot.environment(config: config, disks: 2)["MORE_BOOT_ARGS"], "uvm.layers=2")
        XCTAssertNil(DirectBoot.environment(config: config, disks: 0)["MORE_BOOT_ARGS"])
    }

    func testAStringSplitsIntoWords() throws {
        XCTAssertEqual(try manifest("from: host\nboot-args: \"debug=0x100  keepsyms=1\"\n").bootArguments, ["debug=0x100", "keepsyms=1"])
    }

    func testOnlyImagesWithABase() {
        XCTAssertThrowsError(try manifest("from: ghcr.io/a/b:1\nboot-args: [-v]\n"))
        XCTAssertThrowsError(try manifest("from: ipsw:latest\nboot-args: [-v]\n"))
    }

    func testRefused() {
        for bad in ["uvm.layers=3", "uvm.launchd=1", "a\"b", "it's", "tab\there", "", "é=1", String(repeating: "x", count: 513)] {
            XCTAssertThrowsError(try DirectBoot.validateBootArguments([bad]), bad)
        }
        XCTAssertNoThrow(try DirectBoot.validateBootArguments(["amfi_get_out_of_my_way=0", "-v", "debug=0x14e", "a,b"]))
    }

    func testConfigKeepsThem() throws {
        var config = VMConfig()
        config.bootArguments = ["-v"]
        let back = try JSONDecoder().decode(VMConfig.self, from: JSONEncoder().encode(config))
        XCTAssertEqual(back.bootArguments, ["-v"])
        XCTAssertNil(try JSONDecoder().decode(VMConfig.self, from: JSONEncoder().encode(VMConfig())).bootArguments)
    }

    func testAnAmfiArgumentCountsAsTheCheckSetting() {
        var config = VMConfig()
        config.bootArguments = ["amfi=0x80"]
        let spec = DirectBoot.Spec(uvmStart: URL(fileURLWithPath: "/x/uvm-start"), base: URL(fileURLWithPath: "/b/disk.img"),
                                   vmDirectory: URL(fileURLWithPath: "/tmp/vm"), disks: [], cpus: 2, memoryMB: 2048, systemID: "00",
                                   environment: DirectBoot.environment(config: config, disks: 1))
        XCTAssertFalse(spec.codeSigningChecksOff(inherited: [:]))
    }

    func testInstanceAddsRunArgumentsAfterTheImage() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("bootargs-store-\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: home) }
        let store = try Store(paths: UVMPaths(home: home))
        let src = try makeFakeBundle(at: home.appendingPathComponent("src"), diskSize: 4 * 1024 * 1024)
        var config = try src.config()
        config.base = base
        config.bootArguments = ["-v"]
        try src.writeConfig(config)
        let ref = try ImageReference(parsing: "local/bootargs:1")
        let image = try store.saveImage(from: src, as: ref, meta: ImageMeta(reference: ref.description))
        let inst = try store.createInstance(name: "ba", from: image, ephemeral: true, shares: [], bootArguments: ["debug=0x100"])
        XCTAssertEqual(try inst.bundle.config().bootArguments, ["-v", "debug=0x100"])
        XCTAssertEqual(try store.image(ref).config.bootArguments, ["-v"])
    }
}
