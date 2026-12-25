import Foundation
import XCTest
@testable import UVMCore

final class RecoveryFileTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-recovery-file-\(UUID().uuidString)", isDirectory: true)

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func put(_ paths: String...) throws {
        for path in paths {
            let file = directory.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: file)
        }
    }

    private func look(_ path: String) -> String {
        func short(_ url: URL) -> String { String(url.path.dropFirst(directory.path.count + 1)) }
        do {
            switch try RecoveryFile.look(at: directory.appendingPathComponent(path)) {
            case let .system(dmg, chunklist): return "system \(short(dmg)) \(short(chunklist))"
            case let .update(zip): return "update \(short(zip))"
            case let .image(image): return "image \(short(image))"
            case let .package(package): return "package \(short(package))"
            }
        } catch { return "\(error)" }
    }

    func testInstallersOfEveryAge() throws {
        try put("Install macOS High Sierra.app/Contents/SharedSupport/BaseSystem.dmg", "Install macOS High Sierra.app/Contents/SharedSupport/BaseSystem.chunklist",
                "Install macOS High Sierra.app/Contents/SharedSupport/InstallESD.dmg", "Install OS X Mavericks.app/Contents/SharedSupport/InstallESD.dmg",
                "Install macOS Sequoia.app/Contents/SharedSupport/SharedSupport.dmg", "Install macOS Tahoe.app/Contents/Info.plist", "InstallAssistant.pkg")
        let support = "Install macOS High Sierra.app/Contents/SharedSupport"
        XCTAssertEqual(look("Install macOS High Sierra.app"), "system \(support)/BaseSystem.dmg \(support)/BaseSystem.chunklist")
        XCTAssertEqual(look("Install OS X Mavericks.app"), "image Install OS X Mavericks.app/Contents/SharedSupport/InstallESD.dmg")
        XCTAssertEqual(look("Install macOS Sequoia.app"), "image Install macOS Sequoia.app/Contents/SharedSupport/SharedSupport.dmg")
        XCTAssertEqual(look("InstallAssistant.pkg"), "package InstallAssistant.pkg")
        XCTAssertTrue(look("Install macOS Tahoe.app").hasPrefix("no-recovery-system: Install macOS Tahoe.app holds no recovery system"), look("Install macOS Tahoe.app"))
    }

    func testImagesAndWhatIsInThem() throws {
        try put("esd/BaseSystem.dmg", "esd/BaseSystem.chunklist", "esd/InstallESD.dmg", "support/com_apple_MobileAsset_MacSoftwareUpdate/abc.zip",
                "support/com_apple_MobileAsset_MacSoftwareUpdate/com_apple_MobileAsset_MacSoftwareUpdate.xml",
                "usb/Install macOS Catalina.app/Contents/SharedSupport/SharedSupport.dmg", "alone/BaseSystem.dmg", "own/15.dmg", "own/15.chunklist", "odd/readme.txt")
        XCTAssertEqual(look("esd"), "system esd/BaseSystem.dmg esd/BaseSystem.chunklist")
        XCTAssertEqual(look("esd/BaseSystem.dmg"), "system esd/BaseSystem.dmg esd/BaseSystem.chunklist")
        XCTAssertEqual(look("esd/InstallESD.dmg"), "image esd/InstallESD.dmg")
        XCTAssertEqual(look("own/15.dmg"), "system own/15.dmg own/15.chunklist")
        XCTAssertEqual(look("support"), "update support/com_apple_MobileAsset_MacSoftwareUpdate/abc.zip")
        XCTAssertEqual(look("usb"), "image usb/Install macOS Catalina.app/Contents/SharedSupport/SharedSupport.dmg")
        XCTAssertEqual(look("alone/BaseSystem.dmg"), "image alone/BaseSystem.dmg")
        for bad in ["odd", "odd/readme.txt"] { XCTAssertTrue(look(bad).hasPrefix("no-recovery-system: "), look(bad)) }
        XCTAssertFalse(look("missing.dmg").hasPrefix("image"))
    }

    func testAddedVersionsAreFoundWhileTheirFileIsThere() throws {
        try put("cafe.dmg")
        let added = AddedRecoveries(folder: directory)
        XCTAssertEqual(added.entries, [])
        XCTAssertThrowsError(try RecoveryCatalog.find(.build("17A365"), in: RecoveryCatalog.entries(with: added)))
        let first = RecoveryCatalog.Entry(version: "10.13", build: "17A365", sha256: "cafe", size: 1, update: nil)
        try added.add(first)
        try added.add(first)
        XCTAssertEqual(added.entries, [first])
        for request in ["17A365", "10.13"] {
            XCTAssertEqual(try RecoveryCatalog.find(RecoveryCatalog.Request(request), in: RecoveryCatalog.entries(with: added)), first)
        }
        XCTAssertEqual(try RecoveryCatalog.find(.newest("15"), in: RecoveryCatalog.entries(with: added)), try RecoveryCatalog.find(.newest("15")))
        try FileManager.default.removeItem(at: directory.appendingPathComponent("cafe.dmg"))
        XCTAssertEqual(added.entries, [])
    }
}
