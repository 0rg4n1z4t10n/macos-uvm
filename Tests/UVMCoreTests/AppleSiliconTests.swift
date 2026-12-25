import Foundation
import XCTest
@testable import UVMCore
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

final class AppleSiliconHostTests: XCTestCase {
    func testGuestArchitecture() throws {
        XCTAssertNoThrow(try DirectBootHost.checkGuest(arch: "amd64", host: Arch.amd64))
        XCTAssertNoThrow(try DirectBootHost.checkGuest(arch: "x86_64", host: Arch.amd64))
        XCTAssertThrowsError(try DirectBootHost.checkGuest(arch: "arm64", host: Arch.amd64)) {
            XCTAssertEqual(($0 as? UVMError)?.message, "the vmm backend runs amd64 guests; this image is arm64")
        }
        XCTAssertNoThrow(try DirectBootHost.checkGuest(arch: "arm64", host: Arch.arm64))
        XCTAssertThrowsError(try DirectBootHost.checkGuest(arch: "amd64", host: Arch.arm64)) {
            XCTAssertEqual(($0 as? UVMError)?.message, "the vmm backend on Apple silicon runs arm64 guests; this image is amd64")
        }
        XCTAssertEqual(DirectBootHost.guestArch(layout: BaseImage.arm64Direct), Arch.arm64)
        XCTAssertEqual(DirectBootHost.guestArch(layout: BaseImage.hfsKCBoot), Arch.amd64)
        XCTAssertEqual(DirectBootHost.guestArch(layout: nil), Arch.amd64)
        XCTAssertTrue(DirectBootHost.isDirect(layout: BaseImage.hfsKCBoot))
        XCTAssertTrue(DirectBootHost.isDirect(layout: BaseImage.arm64Direct))
        XCTAssertFalse(DirectBootHost.isDirect(layout: BaseImage.apfsOpenCore))
    }

    func testStartCandidates() {
        let exe = URL(fileURLWithPath: "/opt/uvm/bin")
        let core = URL(fileURLWithPath: "/opt/uvm/libexec/macos-uvm")
        XCTAssertEqual(DirectBootHost.startCandidates(host: Arch.amd64, environment: [:], executableDirectory: exe, coreDirectory: core).map(\.path),
                       ["/opt/uvm/libexec/macos-uvm/uvm-start", "/opt/uvm/libexec/macos-uvm/uvm-start", "/usr/local/libexec/macos-uvm/uvm-start"])
        XCTAssertEqual(DirectBootHost.startCandidates(host: Arch.amd64, environment: ["UVM_START": "/x/uvm-start"], executableDirectory: exe,
                                                      coreDirectory: nil).map(\.path),
                       ["/x/uvm-start", "/opt/uvm/libexec/macos-uvm/uvm-start", "/usr/local/libexec/macos-uvm/uvm-start"])
        XCTAssertEqual(DirectBootHost.startCandidates(host: Arch.arm64, environment: ["UVM_START": "/x/uvm-start"], executableDirectory: exe,
                                                      coreDirectory: core).map(\.path),
                       ["/x/uvm-start", "/opt/uvm/libexec/macos-uvm/arm64/uvm-start", "/usr/local/libexec/macos-uvm/arm64/uvm-start"],
                       "Intel's uvm-start beside uvm-vmm-core is never taken on Apple silicon")
    }

    func testAvailability() {
        XCTAssertNil(DirectBootHost.arm64UnavailableReason(macOSMajor: 27, insideVM: false, startFound: true))
        XCTAssertNotNil(DirectBootHost.arm64UnavailableReason(macOSMajor: 14, insideVM: false, startFound: true))
        XCTAssertNotNil(DirectBootHost.arm64UnavailableReason(macOSMajor: 27, insideVM: true, startFound: true))
        XCTAssertNotNil(DirectBootHost.arm64UnavailableReason(macOSMajor: 27, insideVM: false, startFound: false))
        XCTAssertTrue(DirectBootHost.canPause(host: Arch.amd64))
        XCTAssertFalse(DirectBootHost.canPause(host: Arch.arm64), "SIGUSR1 would end Apple silicon's uvm-start")
        XCTAssertTrue(DirectBootHost.layerRemakeNeedsAdministrator(host: Arch.amd64))
        XCTAssertFalse(DirectBootHost.layerRemakeNeedsAdministrator(host: Arch.arm64))
    }

    func testBaseLayout() throws {
        let pinned = BaseImage(sha256: String(repeating: "a", count: 64), size: 0, recipe: "")
        var intel = pinned
        intel.layout = BaseImage.hfsKCBoot
        var arm = pinned
        arm.layout = BaseImage.arm64Direct
        let kc = { BaseImage.hfsKCBoot }
        XCTAssertEqual(try DirectBootHost.baseLayout(want: nil, host: Arch.amd64, intelDefault: kc), BaseImage.hfsKCBoot)
        XCTAssertEqual(try DirectBootHost.baseLayout(want: pinned, host: Arch.amd64, intelDefault: kc), BaseImage.apfsOpenCore)
        XCTAssertEqual(try DirectBootHost.baseLayout(want: intel, host: Arch.amd64, intelDefault: kc), BaseImage.hfsKCBoot)
        XCTAssertThrowsError(try DirectBootHost.baseLayout(want: arm, host: Arch.amd64, intelDefault: kc))
        XCTAssertEqual(try DirectBootHost.baseLayout(want: nil, host: Arch.arm64, intelDefault: kc), BaseImage.arm64Direct)
        XCTAssertEqual(try DirectBootHost.baseLayout(want: pinned, host: Arch.arm64, intelDefault: kc), BaseImage.arm64Direct)
        XCTAssertEqual(try DirectBootHost.baseLayout(want: arm, host: Arch.arm64, intelDefault: kc), BaseImage.arm64Direct)
        XCTAssertThrowsError(try DirectBootHost.baseLayout(want: intel, host: Arch.arm64, intelDefault: kc))
    }

    func testMakeBaseNotice() {
        let dir = URL(fileURLWithPath: "/Users/u/Library/Application Support/macos-uvm/cache/bases/arm64")
        let first = DirectBootHost.makeBaseNotice(directory: dir, alreadyMade: false)
        for part in ["1.7 GB", "5.4 GB", "arm64", dir.path, "no administrator password"] { XCTAssertTrue(first.contains(part), part) }
        XCTAssertTrue(DirectBootHost.makeBaseNotice(directory: dir, alreadyMade: true).contains("arm64"))
        XCTAssertEqual(DirectBootHost.makeBaseArguments(uvmStart: URL(fileURLWithPath: "/l/arm64/uvm-start"), directory: dir),
                       ["/l/arm64/uvm-start", "--make-base", dir.path])
    }

    func testRestoreVersion() {
        let (v, b) = DirectBootHost.restoreVersion(complete: "image version 27.3.1 build 26C91, 1712 MB downloaded\n")
        XCTAssertEqual(v, "27.3.1")
        XCTAssertEqual(b, "26C91")
        let (none, noBuild) = DirectBootHost.restoreVersion(complete: "")
        XCTAssertNil(none)
        XCTAssertNil(noBuild)
    }
}

final class AppleSiliconBaseTests: XCTestCase {
    var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-as-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeBase() throws -> URL {
        let dir = root.appendingPathComponent("bases/arm64", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: 70_000).write(to: dir.appendingPathComponent("base.img"))
        for name in DirectBootHost.arm64BaseFiles { try Data(name.utf8).write(to: dir.appendingPathComponent(name)) }
        try Data("Apple's recovery system".utf8).write(to: dir.appendingPathComponent("base.dmg"))
        try Data("6 jobs 1 2 3".utf8).write(to: dir.appendingPathComponent("base-recipe.txt"))
        try Data("image version 27.3.1 build 26C91, 1712 MB downloaded\n".utf8).write(to: dir.appendingPathComponent("complete.txt"))
        return dir
    }

    func testIdentity() throws {
        let dir = try makeBase()
        XCTAssertTrue(DirectBootHost.isArm64Base(dir))
        let base = try DirectBootHost.arm64Base(directory: dir)
        XCTAssertEqual("sha256:" + base.sha256, Digest.sha256(Data("Apple's recovery system".utf8)))
        XCTAssertEqual(base.size, UInt64("Apple's recovery system".utf8.count))
        XCTAssertEqual(base.osVersion, "27.3.1")
        XCTAssertEqual(base.osBuild, "26C91")
        XCTAssertEqual(base.layout, BaseImage.arm64Direct)
        XCTAssertEqual(base.kind, BaseImage.appleRecovery)
        XCTAssertNil(base.secure)
        XCTAssertEqual(try DirectBootHost.arm64Base(directory: dir), base)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("base-key.txt").path))

        try Data("6 jobs 1 2 4".utf8).write(to: dir.appendingPathComponent("base-recipe.txt"))
        let remade = try DirectBootHost.arm64Base(directory: dir)
        XCTAssertNotEqual(remade.recipe, base.recipe)
        XCTAssertEqual(remade.sha256, base.sha256, "the same Apple file names the same base")

        try FileManager.default.removeItem(at: dir.appendingPathComponent("kernel-places.raw"))
        XCTAssertFalse(DirectBootHost.isArm64Base(dir))
        XCTAssertThrowsError(try DirectBootHost.arm64Base(directory: dir))
    }

    func testInstallCloneAndStartImage() throws {
        let dir = try makeBase()
        let image = VMBundle(url: root.appendingPathComponent("image"))
        try FileManager.default.createDirectory(at: image.url, withIntermediateDirectories: true)
        try DirectBootHost.installArm64(base: dir, into: image)
        XCTAssertEqual(try Data(contentsOf: image.diskURL), try Data(contentsOf: dir.appendingPathComponent("base.img")))
        XCTAssertTrue(image.hasArm64DirectBoot)
        XCTAssertTrue(image.hasDirectBoot)
        XCTAssertFalse(FileManager.default.fileExists(atPath: image.bootDirectory.appendingPathComponent("base.img").path))

        let instance = try image.clone(to: root.appendingPathComponent("instance"))
        XCTAssertTrue(instance.hasArm64DirectBoot)
        for _ in 0..<2 {
            let start = try DirectBootHost.arm64StartImage(bundle: instance)
            XCTAssertEqual(start.deletingLastPathComponent().standardizedFileURL, instance.bootDirectory.standardizedFileURL)
            var a = stat(), b = stat()
            XCTAssertEqual(stat(start.path, &a), 0)
            XCTAssertEqual(stat(instance.diskURL.path, &b), 0)
            XCTAssertEqual(a.st_ino, b.st_ino, "a hard link: uvm-start resolves the image's links before it reads the files beside it")
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: start.path)[.type] as? FileAttributeType, .typeRegular)
            for name in DirectBootHost.arm64BaseFiles {
                XCTAssertTrue(FileManager.default.fileExists(atPath: start.deletingLastPathComponent().appendingPathComponent(name).path), name)
            }
        }
        XCTAssertFalse(VMBundle(url: root).hasDirectBoot)
    }

    func testArm64BaseIsNeverPushed() throws {
        let dir = try makeBase()
        let bundle = VMBundle(url: root.appendingPathComponent("built"))
        try FileManager.default.createDirectory(at: bundle.url, withIntermediateDirectories: true)
        try DirectBootHost.installArm64(base: dir, into: bundle)
        try FileManager.default.createDirectory(at: bundle.url.appendingPathComponent(BundleFile.disks), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 4096).write(to: bundle.diskURL(named: "uvmdata"))
        var config = VMConfig(diskSize: 0, defaultUser: "root")
        config.arch = DirectBootHost.guestArch(layout: BaseImage.arm64Direct)
        config.base = try DirectBootHost.arm64Base(directory: dir)
        config.disks = [DiskSpec(name: "uvmdata", size: 4096, readOnly: true)]
        try bundle.writeConfig(config)
        XCTAssertNoThrow(try PushPolicy.check(base: config.base!))
        let sources = try ImageTransfer.pushSources(bundle: bundle, config: config)
        XCTAssertEqual(sources.map(\.name), ["uvmdata"], "neither disk.img (the base) nor boot/ (Apple's kernel) is pushed")
        XCTAssertFalse(sources.contains { $0.url.path.hasPrefix(bundle.bootDirectory.path) })
        XCTAssertFalse(config.needsAuxiliaryStorage, "an image on a base has no nvram.bin")
        var plain = VMConfig()
        plain.arch = Arch.arm64
        XCTAssertTrue(plain.needsAuxiliaryStorage)
        plain.arch = Arch.amd64
        XCTAssertFalse(plain.needsAuxiliaryStorage)
    }
}

final class BackendPreferenceTests: XCTestCase {
    @MainActor
    func testBaseImagesGoToThePreferringBackend() async throws {
        let saved = Backends.registry
        defer { Backends.registry = saved }
        let vz = ExternalBackend(name: "test-vz", program: URL(fileURLWithPath: "/nonexistent/vz"), architectures: [Arch.arm64])
        vz.availability = { nil }
        let vmm = ExternalBackend(name: "test-vmm", program: URL(fileURLWithPath: "/nonexistent/vmm"), architectures: [Arch.arm64])
        var vmmWhy: String? = nil
        vmm.availability = { vmmWhy }
        vmm.preference = { $0.base != nil }
        Backends.registry = [vz, vmm]

        var plain = VMConfig()
        plain.arch = Arch.arm64
        var onBase = plain
        onBase.base = BaseImage(sha256: "ab", size: 1, recipe: "r", layout: BaseImage.arm64Direct)
        XCTAssertEqual(try Backends.select(nil, for: plain).name, "test-vz")
        XCTAssertEqual(try Backends.select(nil, for: onBase).name, "test-vmm")
        XCTAssertEqual(try Backends.select("test-vz", for: onBase).name, "test-vz")
        vmmWhy = "uvm-start is not installed"
        XCTAssertThrowsError(try Backends.select(nil, for: onBase)) {
            XCTAssertTrue("\($0)".contains("uvm-start is not installed"))
        }
        var intel = onBase
        intel.arch = Arch.amd64
        XCTAssertThrowsError(try Backends.select(nil, for: intel), "no backend here runs amd64")
        vmm.preference = nil
        vmmWhy = nil
        XCTAssertEqual(try Backends.select(nil, for: onBase).name, "test-vz", "without a preference the order decides, as before")
    }
}
