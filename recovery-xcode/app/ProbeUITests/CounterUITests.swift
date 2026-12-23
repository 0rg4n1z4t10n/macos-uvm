import XCTest

final class CounterUITests: XCTestCase {
    @MainActor
    func testTappingCounts() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let count = app.staticTexts["count"]
        XCTAssertTrue(count.waitForExistence(timeout: 60))
        XCTAssertEqual(count.label, "0 taps")
        app.buttons["tap"].tap()
        XCTAssertTrue(app.staticTexts["1 tap"].waitForExistence(timeout: 20))
    }
}
