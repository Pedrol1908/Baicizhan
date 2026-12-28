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
    func testDailyTrainingAndReader() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let training = app.tabBars.buttons["英语训练"]
        XCTAssertTrue(training.waitForExistence(timeout: 15))
        training.tap()
        let first = app.buttons.matching(identifier: "training.article").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 12))
        XCTAssertEqual(app.buttons.matching(identifier: "training.article").count, 3)
        capture(app, name: "training-home")
        first.tap()
        let reader = app.segmentedControls.firstMatch
        XCTAssertTrue(reader.waitForExistence(timeout: 8))
        reader.buttons["双语"].tap()
        capture(app, name: "training-reader")
        let quiz = app.buttons["reader.quiz"]
        for _ in 0..<10 {
            if quiz.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(quiz.waitForExistence(timeout: 6))
        quiz.tap()
        XCTAssertTrue(app.navigationBars["阅读测试"].waitForExistence(timeout: 8))
        capture(app, name: "training-quiz")
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    func testTrainingPracticeAndPermissionBoundary() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let training = app.tabBars.buttons["英语训练"]
        XCTAssertTrue(training.waitForExistence(timeout: 15))
        training.tap()
        let speech = app.buttons["training.speaking"]
        for _ in 0..<5 {
            if speech.exists && speech.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(speech.waitForExistence(timeout: 8))
        capture(app, name: "training-tools")
        speech.tap()
        XCTAssertTrue(app.buttons["开始跟读"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        capture(app, name: "training-speaking")
    }

    func testReminderDefaultsToOffAndDoesNotPromptOnEntry() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let settings = app.tabBars.buttons["设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()
        let reminder = app.buttons["settings.reminder"]
        // Form creates rows lazily. The appearance section can put the
        // reminder outside the initial accessibility tree on short screens.
        for _ in 0..<3 {
            if reminder.exists && reminder.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(reminder.waitForExistence(timeout: 8))
        XCTAssertTrue(reminder.isHittable)
        reminder.tap()
        let enable = app.buttons["reminder.save"]
        XCTAssertTrue(enable.waitForExistence(timeout: 8))
        XCTAssertEqual(enable.label, "开启每日提醒")
        XCTAssertTrue(enable.isEnabled)
        XCTAssertFalse(app.buttons["reminder.disable"].exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        capture(app, name: "study-reminder")
    }

    @MainActor
    func testHomeCoverIsAvailableWithoutRequestingPhotoLibraryAccess() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let home = app.buttons["home.cover"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 15))
        XCTAssertTrue(home.isHittable)
        home.tap()
        let choose = app.buttons["cover.choose"].firstMatch
        XCTAssertTrue(choose.waitForExistence(timeout: 6))
        XCTAssertTrue(choose.isEnabled)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        capture(app, name: "home-cover")
        app.buttons["cover.done"].tap()
        XCTAssertTrue(choose.waitForNonExistence(timeout: 6))
        app.tabBars.buttons["设置"].tap()
        let row = app.buttons["settings.cover"]
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        row.tap()
        XCTAssertTrue(choose.waitForExistence(timeout: 6))
        XCTAssertFalse(app.alerts.firstMatch.exists)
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
