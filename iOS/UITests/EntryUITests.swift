import XCTest

extension XCTestCase {
    @MainActor func capture(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(data: app.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
        attachment.name = "preview-" + name + ".png"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

@MainActor
final class EntryUITests: XCTestCase {
    func testReminderDefaultsToOffAndDoesNotPromptOnEntry() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let settings = app.tabBars.buttons["设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()
        let reminder = app.buttons["settings.reminder"]
        XCTAssertTrue(reminder.waitForExistence(timeout: 8))
        if !reminder.isHittable { app.swipeUp() }
        reminder.tap()
        let enable = app.buttons["reminder.save"]
        XCTAssertTrue(enable.waitForExistence(timeout: 8))
        XCTAssertEqual(enable.label, "开启每日提醒")
        XCTAssertTrue(enable.isEnabled)
        XCTAssertFalse(app.buttons["reminder.disable"].exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        capture(app, name: "study-reminder")
    }

    func testLoginFormAndNewLearningEntry() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let login = app.buttons["登录查看今日计划"]
        XCTAssertTrue(login.waitForExistence(timeout: 15))
        capture(app, name: "today")
        login.tap()
        XCTAssertTrue(app.textFields["11 位手机号"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["登录并读取计划"].isEnabled)
        capture(app, name: "login")
        app.buttons["关闭"].tap()
        let learn = app.buttons["practice.start.learning"]
        XCTAssertTrue(learn.waitForExistence(timeout: 5))
        learn.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "practice.choice").firstMatch.waitForExistence(timeout: 8))
        capture(app, name: "new-learning")
    }
}
