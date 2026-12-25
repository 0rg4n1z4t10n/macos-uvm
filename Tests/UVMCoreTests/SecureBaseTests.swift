import Foundation
import XCTest
@testable import UVMCore

final class SecureBaseTests: XCTestCase {
    func config(secure: Bool?, layout: String? = BaseImage.hfsKCBoot, kind: String = BaseImage.appleRecovery) -> VMConfig {
        var c = VMConfig()
        c.base = BaseImage(kind: kind, sha256: "ab", size: 1, recipe: "r", layout: layout, secure: secure)
        return c
    }

    func testRefusesImagesWithoutASecureBase() {
        XCTAssertNil(SecureBase.refusal(config: config(secure: true)))
        let plain = SecureBase.refusal(config: config(secure: nil))
        XCTAssertNotNil(plain)
        XCTAssertTrue(plain?.contains("secure: true") == true, plain ?? "")
        XCTAssertNotNil(SecureBase.refusal(config: config(secure: false)))
        XCTAssertNotNil(SecureBase.refusal(config: config(secure: true, layout: BaseImage.apfsOpenCore)))
        XCTAssertNotNil(SecureBase.refusal(config: config(secure: true, layout: nil)))
        XCTAssertNotNil(SecureBase.refusal(config: VMConfig()))
        XCTAssertNotNil(SecureBase.refusal(config: config(secure: true, kind: "other")))
    }

    func testStartEnvironment() throws {
        XCTAssertEqual(try SecureBase.startEnvironment(wanted: true, hasMarker: true, codeSigningChecks: false),
                       ["UVM_VMM_SECURE": "1", "UVM_VMM_AMFI": "1"])
        XCTAssertEqual(try SecureBase.startEnvironment(wanted: true, hasMarker: true, codeSigningChecks: true),
                       ["UVM_VMM_SECURE": "1", "UVM_VMM_AMFI": "1"])
        XCTAssertEqual(try SecureBase.startEnvironment(wanted: false, hasMarker: false, codeSigningChecks: true), ["UVM_VMM_AMFI": "1"])
        XCTAssertEqual(try SecureBase.startEnvironment(wanted: false, hasMarker: false, codeSigningChecks: false), [:])
        XCTAssertEqual(try SecureBase.startEnvironment(wanted: false, hasMarker: true, codeSigningChecks: false), [:])
        XCTAssertThrowsError(try SecureBase.startEnvironment(wanted: true, hasMarker: false, codeSigningChecks: true)) { error in
            let e = error as? UVMError
            XCTAssertEqual(e?.code, .usage)
            XCTAssertEqual(e?.tag, "no-secure-base")
            XCTAssertTrue(e?.message.contains("secure: true") == true)
        }
    }

    func testRequestedByTheRunsEnvironment() {
        XCTAssertTrue(SecureBase.requested(["UVM_VMM_SECURE": "1"]))
        XCTAssertFalse(SecureBase.requested(["UVM_VMM_SECURE": "0"]))
        XCTAssertFalse(SecureBase.requested([:]))
    }

    func testBaseRecipeNaming() {
        let files = [(path: "ci/mkbase.sh", sha256: "sha256:01"), (path: "hostbase/base-spec.sh", sha256: "sha256:02")]
        XCTAssertEqual(BaseRecipe.flags(secure: false), ["WARMLIST": "0", "CACHE_HASHES": "code"])
        XCTAssertEqual(BaseRecipe.flags(secure: true), ["WARMLIST": "0", "CACHE_HASHES": "code", "SECURE": "1"])
        let plain = BaseRecipe.hash(secure: false, files: files), secure = BaseRecipe.hash(secure: true, files: files)
        XCTAssertNotEqual(plain, secure)
        XCTAssertEqual(plain, BaseRecipe.hash(secure: false, files: files))
        XCTAssertNotEqual(plain, BaseRecipe.hash(secure: false, files: [files[0], (path: "hostbase/base-spec.sh", sha256: "sha256:03")]))
        XCTAssertEqual(plain.count, 64)
        XCTAssertNotEqual(BaseRecipe.folderName(sha256: "cafe", recipe: plain), BaseRecipe.folderName(sha256: "cafe", recipe: secure))
        XCTAssertEqual(BaseRecipe.folderName(sha256: "cafe", recipe: secure), "cafe-" + secure.prefix(16))
        for f in ["recovery/com.github.uvm.agent.plist", "recovery/com.github.uvm.net.plist", "recovery/com.github.uvm.dns.plist",
                  "recovery/datavolume.sh", "recovery/rc.cdrom.sh", "hostbase", "ci/mkbase.sh"] {
            XCTAssertTrue(BaseRecipe.inputs.contains(f), f)
        }
    }

    func testRecoveryOriginNeedsApplesSignature() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-secure-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let dmg = dir.appendingPathComponent("BaseSystem.dmg")
        XCTAssertEqual(SecureBase.chunklist(for: dmg).lastPathComponent, "BaseSystem.chunklist")
        try AppleRecoveryTests.image.write(to: dmg)
        XCTAssertThrowsError(try SecureBase.recoveryOrigin(dmg: dmg, sha256: "ab", modulus: AppleRecoveryTests.testModulus), "no chunklist")
        try AppleRecoveryTests.chunklist().write(to: SecureBase.chunklist(for: dmg))
        XCTAssertEqual(try SecureBase.recoveryOrigin(dmg: dmg, sha256: "ab", modulus: AppleRecoveryTests.testModulus),
                       "BaseSystem.dmg sha256 ab, Apple's signature on its chunklist checked")
        XCTAssertThrowsError(try SecureBase.recoveryOrigin(dmg: dmg, sha256: "ab"), "signed by another key than Apple's")
        var changed = AppleRecoveryTests.image
        changed[17] ^= 1
        try changed.write(to: dmg)
        XCTAssertThrowsError(try SecureBase.recoveryOrigin(dmg: dmg, sha256: "ab", modulus: AppleRecoveryTests.testModulus), "a changed image")
        let mkbase = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../vmm/ci/mkbase.sh")
        if let script = try? String(contentsOf: mkbase, encoding: .utf8) {
            XCTAssertTrue(script.contains("grep -q \"Apple's signature on its chunklist checked\" BaseSystem.origin"), "mkbase.sh looks for the line uvm writes")
        }
    }
}
