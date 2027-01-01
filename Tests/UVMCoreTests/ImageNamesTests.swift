import XCTest
@testable import UVMCore

final class ImageNamesTests: XCTestCase {
    func testAppleSiliconTags() throws {
        XCTAssertEqual(ImageNames.arm64(try ImageReference(parsing: "ghcr.io/o/r:1")).description, "ghcr.io/o/r:1-arm64")
        XCTAssertEqual(ImageNames.arm64(try ImageReference(parsing: "ghcr.io/o/r:1-arm64")).description, "ghcr.io/o/r:1-arm64")
        XCTAssertEqual(ImageNames.arm64(try ImageReference(parsing: "ghcr.io/o/r")).tag, "latest-arm64")
        let pinned = try ImageReference(parsing: "ghcr.io/o/r@sha256:" + String(repeating: "a", count: 64))
        XCTAssertEqual(ImageNames.arm64(pinned), pinned)
    }
}
