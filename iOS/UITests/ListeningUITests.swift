import XCTest

@MainActor
final class ListeningUITests: XCTestCase {
    func testPausedSegmentCanBeSetAdjustedAndCleared() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launchEnvironment["VOCABULARY_UI_TEST_AUDIO"] = "silent"
        app.launch()
        let a = app.buttons["listening.markA"]
        let b = app.buttons["listening.markB"]
        XCTAssertTrue(a.waitForExistence(timeout: 15))
        XCTAssertFalse(b.isEnabled)
        a.tap()
        app.buttons["listening.forward"].tap()
        let enabled = NSPredicate(format: "enabled == true")
        let ready = XCTNSPredicateExpectation(predicate: enabled, object: b)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 6), .completed)
        b.tap()
        let limit = app.segmentedControls["listening.limit"]
        XCTAssertTrue(limit.waitForExistence(timeout: 5))
        limit.buttons.element(boundBy: 1).tap()
        let earlier = app.buttons["listening.B.earlier"]
        XCTAssertTrue(earlier.waitForExistence(timeout: 5))
        if !earlier.isHittable { app.swipeUp() }
        earlier.tap()
        XCTAssertTrue(app.staticTexts["listening.count"].label.contains("已暂停"))
        capture(app, name: "listening-loop")
        let clear = app.buttons["listening.clear"]
        if !clear.isHittable { app.swipeDown() }
        clear.tap()
        XCTAssertTrue(limit.waitForNonExistence(timeout: 5))
        XCTAssertFalse(b.isEnabled)
    }
}
