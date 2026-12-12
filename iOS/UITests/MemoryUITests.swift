import XCTest

@MainActor
final class MemoryUITests: XCTestCase {
    private func openHome() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launchEnvironment["VOCABULARY_UI_TEST_ACCOUNT"] = "read-only"
        app.launch()
        XCTAssertTrue(app.staticTexts.matching(identifier: "四级词汇 · 测试数据").firstMatch.waitForExistence(timeout: 15))
        return app
    }

    private func reveal(_ item: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<4 {
            if item.exists, item.isHittable { return }
            app.swipeUp()
        }
        XCTAssertTrue(item.isHittable)
    }

    func testDueWordsCalendarAndDetails() {
        let app = openHome()
        let due = app.buttons["memory.due"]
        reveal(due, in: app)
        capture(app, name: "memory-calendar")
        due.tap()
        let word = app.buttons["memory.word.1"]
        XCTAssertTrue(word.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["memory.startReview"].exists)
        XCTAssertTrue(app.buttons["recall.open"].waitForExistence(timeout: 5))
        capture(app, name: "memory-due")
        word.tap()
        XCTAssertTrue(app.staticTexts["memory.sentence"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["memory.headword"].label, "voyage")
        capture(app, name: "memory-detail")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["memory.startReview"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let tomorrow = app.buttons["memory.day.20261211"]
        reveal(tomorrow, in: app)
        tomorrow.tap()
        XCTAssertTrue(app.buttons["memory.word.3"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["memory.startReview"].exists)
        XCTAssertTrue(app.buttons["recall.open"].waitForExistence(timeout: 5))
    }

    func testMemoryFiltersAndPaging() {
        let app = openHome()
        let history = app.buttons["memory.history"]
        reveal(history, in: app)
        history.tap()
        let next = app.buttons["memory.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 8))
        next.tap()
        XCTAssertTrue(app.buttons["memory.word.12"].waitForExistence(timeout: 6))
        let filter = app.descendants(matching: .any).matching(identifier: "memory.scope").firstMatch
        XCTAssertTrue(filter.waitForExistence(timeout: 5))
        filter.tap()
        let reinforce = app.buttons["待巩固"]
        XCTAssertTrue(reinforce.waitForExistence(timeout: 5))
        reinforce.tap()
        XCTAssertTrue(app.buttons["memory.word.1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["memory.word.4"].exists)
        XCTAssertFalse(app.buttons["memory.word.12"].exists)
        XCTAssertFalse(next.exists)
        XCTAssertTrue(app.buttons["recall.open"].waitForExistence(timeout: 5))
        capture(app, name: "memory-reinforce")
    }
}
