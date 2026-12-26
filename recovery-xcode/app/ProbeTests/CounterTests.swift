import Metal
import Testing
import UIKit
import XCTest
@testable import Probe

final class CounterXCTests: XCTestCase {
    func testIncrement() {
        let counter = Counter()
        counter.increment()
        counter.increment(by: 2)
        XCTAssertEqual(counter.value, 3)
    }

    @MainActor
    func testRunsInsideTheAppOnIOS() {
        XCTAssertEqual(Bundle.main.bundleIdentifier, "dev.uvm.probe")
        XCTAssertEqual(UIDevice.current.systemName, "iOS")
        print("UVM-TEST \(UIDevice.current.name), iOS \(UIDevice.current.systemVersion)")
        print("UVM-METAL \(MTLCreateSystemDefaultDevice()?.name ?? "none")")
    }

    func testURLSessionReadsAFile() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("probe.txt")
        try Data("probe".utf8).write(to: url)
        let (data, _) = try await URLSession.shared.data(from: url)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "probe")
    }
}

@Test(arguments: [(0, "0 taps"), (1, "1 tap"), (2, "2 taps")])
func label(count: Int, expected: String) {
    let counter = Counter()
    counter.increment(by: count)
    #expect(counter.label == expected)
}
