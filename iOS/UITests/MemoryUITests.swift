import XCTest

@MainActor
final class MemoryUITests: XCTestCase {
    private func openHome(largeBacklog: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launchEnvironment["VOCABULARY_UI_TEST_ACCOUNT"] = "read-only"
        if largeBacklog {
            app.launchEnvironment["VOCABULARY_UI_TEST_BACKLOG"] = "1"
            app.launchArguments += ["-study.appearance", "sky"]
        }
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

    func testOverdueBacklogEnablesReviewFromHomeAndDueList() {
        let app = openHome(largeBacklog: true)
        let review = app.buttons["practice.start.review"]
        XCTAssertTrue(review.waitForExistence(timeout: 8))
        XCTAssertTrue(review.wait(for: \.isEnabled, toEqual: true, timeout: 6))
        let meter = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '113'")).firstMatch
        XCTAssertTrue(meter.waitForExistence(timeout: 5))
        capture(app, name: "backlog-home")

        let due = app.buttons["memory.due"]
        reveal(due, in: app)
        XCTAssertTrue(due.label.contains("999"), due.label)
        capture(app, name: "backlog-calendar")
        due.tap()
        let start = app.buttons["memory.startReview"]
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        XCTAssertTrue(start.wait(for: \.isEnabled, toEqual: true, timeout: 6))
        XCTAssertTrue(app.buttons["recall.open"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["memory.word.1"].exists)
        capture(app, name: "backlog-due")
    }

    func testDueWordsCalendarAndDetails() {
        let app = openHome()
        let due = app.buttons["memory.due"]
        reveal(due, in: app)
        capture(app, name: "memory-calendar")
        due.tap()
        let word = app.buttons["memory.word.1"]
        let opened = word.waitForExistence(timeout: 8)
        if !opened {
            capture(app, name: "memory-after-tap")
            print(app.debugDescription.prefix(6000))
        }
        XCTAssertTrue(opened)
        XCTAssertTrue(word.label.contains("2026年12月9日"), word.label)
        XCTAssertTrue(app.buttons["memory.startReview"].exists)
        XCTAssertTrue(app.buttons["recall.open"].waitForExistence(timeout: 5))
        capture(app, name: "memory-due")
        word.tap()
        XCTAssertTrue(app.staticTexts["memory.sentence"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["memory.headword"].label, "voyage")
        XCTAssertTrue(app.buttons["word.sentenceAudio"].waitForExistence(timeout: 5))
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
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["memory.week"].tap()
        XCTAssertTrue(app.buttons["memory.day.20261217"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'memory.day.'")).count, 7)
        capture(app, name: "full-week")
    }

    func testBookPreviewDoesNotSwitchStudyPlan() {
        let app = openHome()
        app.tabBars.buttons["词库"].tap()
        let other = app.buttons["library.book.8"]
        XCTAssertTrue(other.waitForExistence(timeout: 6))
        other.tap()
        let preview = app.buttons["library.preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        preview.tap()
        let sample = app.descendants(matching: .any).matching(identifier: "library.sample.1").firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["library.switch"].exists)
        capture(app, name: "book-preview")
        app.buttons["library.switch"].tap()
        let cancel = app.alerts.buttons["暂不切换"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 6))
        XCTAssertTrue(app.alerts.buttons["确认切换"].exists)
        capture(app, name: "book-confirm")
        cancel.tap()
        XCTAssertTrue(app.buttons["library.switch"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["library.book.7"].tap()
        XCTAssertTrue(app.buttons["library.records"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["library.switch"].exists)
    }

    func testProgressOpensBookDetailsWithoutASwitchAction() {
        let app = openHome()
        app.tabBars.buttons["进度"].tap()
        let other = app.buttons["progress.book.8"]
        XCTAssertTrue(other.waitForExistence(timeout: 8))
        capture(app, name: "book-progress")
        other.tap()
        XCTAssertTrue(app.buttons["library.preview"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["library.switch"].exists)
        XCTAssertFalse(app.buttons["library.records"].exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["progress.book.7"].tap()
        let records = app.buttons["library.records"]
        XCTAssertTrue(records.waitForExistence(timeout: 6))
        records.tap()
        let filter = app.descendants(matching: .any).matching(identifier: "memory.scope").firstMatch
        XCTAssertTrue(filter.waitForExistence(timeout: 6))
        filter.tap()
        let overdue = app.buttons["已逾期"]
        XCTAssertTrue(overdue.waitForExistence(timeout: 5))
        overdue.tap()
        XCTAssertTrue(app.buttons["memory.word.1"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["memory.word.2"].exists)
        XCTAssertTrue(app.buttons["recall.open"].waitForExistence(timeout: 6))
        capture(app, name: "memory-overdue")
    }

    func testQuickStudyHasReadOnlyCardsAndWordLookup() {
        let app = openHome()
        let quick = app.buttons["tools.quick"]
        reveal(quick, in: app)
        quick.tap()
        let word = app.buttons.matching(identifier: "quick.word").firstMatch
        XCTAssertTrue(word.waitForExistence(timeout: 10))
        XCTAssertTrue(word.label.contains("voyage"))
        word.tap()
        XCTAssertTrue(word.label.contains("航行"))
        app.buttons.matching(identifier: "quick.mark").firstMatch.tap()
        XCTAssertTrue(app.buttons["recall.open"].waitForExistence(timeout: 5))
        capture(app, name: "quick-study")
        app.buttons["quick.close"].tap()
        let lookup = app.buttons["tools.lookup"]
        XCTAssertTrue(lookup.waitForExistence(timeout: 6))
        lookup.tap()
        let field = app.textFields["lookup.input"]
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        field.tap()
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 4)
        field.typeText("abandon")
        let match = app.buttons["lookup.hit.abandon"]
        XCTAssertTrue(match.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["lookup.dictionary"].exists)
        capture(app, name: "lookup")
        match.tap()
        XCTAssertTrue(app.staticTexts["abandon"].waitForExistence(timeout: 6))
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
