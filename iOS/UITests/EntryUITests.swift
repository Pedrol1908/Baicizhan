import XCTest

@MainActor
final class EntryUITests: XCTestCase {
    func testLoginFormAndNewLearningEntry() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let login = app.buttons["登录查看今日计划"]
        XCTAssertTrue(login.waitForExistence(timeout: 15))
        login.tap()
        XCTAssertTrue(app.textFields["11 位手机号"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["登录并读取计划"].isEnabled)
        app.buttons["关闭"].tap()
        let learn = app.buttons["practice.start.learning"]
        XCTAssertTrue(learn.waitForExistence(timeout: 5))
        learn.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "practice.choice").firstMatch.waitForExistence(timeout: 8))
    }
}
