import XCTest

final class ReviewUITests: XCTestCase {
    private struct Word: Encodable {
        let id = UUID()
        let text: String
        let meaning: String
        var example: String? = nil
        var topicID: Int32? = nil
        var imageURL: String? = nil
        var phoneticUS: String? = nil
        var phoneticUK: String? = nil
        var exampleTranslation: String? = nil
    }

    private struct Due: Encodable {
        let level = 0
        private static let today = Calendar.current.startOfDay(for: Date())
        let lastStudied = Calendar.current.date(byAdding: .day, value: -15, to: Due.today)!
        let due = Calendar.current.date(byAdding: .day, value: -1, to: Due.today)!
    }

    private struct Fixture: Encodable {
        let words: [Word]
        let dailyGoal = 10
        let reviewSpelling = true
        let progress: [UUID: Due]
        let receipts: [Int] = []
        var newWordStyle: String? = nil
    }

    @MainActor
    private func pocketApp(_ fixture: Fixture, arguments: [String] = [], compact: Bool = false) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                                "-study.pocket", "YES", "-study.recallDelay", "off",
                                "-study.adaptiveTurns", "NO", "-study.waitSpeech", "NO"] + arguments
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        if compact { app.launchEnvironment["PRACTICE_LAYOUT"] = "compact" }
        app.launch()
        return app
    }

    @MainActor
    private func launchConsole() throws -> XCUIApplication {
        continueAfterFailure = false
        let target = Word(text: "adapt", meaning: "适应", example: "We adapt to change.", phoneticUS: "əˈdæpt")
        let others = [Word(text: "adopt", meaning: "采用"), Word(text: "accept", meaning: "接受"),
                      Word(text: "affect", meaning: "影响")]
        return try pocketApp(Fixture(words: [target] + others, progress: [target.id: Due()]),
                             arguments: ["-pocket.full", "YES", "-study.autoNext", "NO",
                                         "-study.font.zh", "ark12", "-study.font.en", "ark12"])
    }

    @MainActor
    func testPocketConsoleFiveTabsAndDirectionalNavigation() throws {
        let app = try launchConsole()
        let start = app.buttons["practice.start.review"]
        XCTAssertTrue(start.waitForExistence(timeout: 25))
        let pad = app.buttons["pocket.pad.1"]
        XCTAssertTrue(pad.waitForExistence(timeout: 10))
        XCTAssertTrue(pad.isHittable)
        capture(app, name: "pocket-home")
        let entries = ["pocket.books", "training.duel", "pocket.profile", "pocket.settings.appearance"]
        let names = ["books", "arcade", "progress", "system"]
        for i in entries.indices {
            pad.tap()
            let entry = app.buttons[entries[i]]
            XCTAssertTrue(entry.waitForExistence(timeout: 12), entries[i])
            XCTAssertTrue(entry.isHittable)
            XCTAssertTrue(app.buttons["pocket.tab.\(i + 1)"].isSelected)
            capture(app, name: "pocket-" + names[i])
        }
        app.buttons["pocket.confirm"].tap()
        XCTAssertTrue(app.buttons["pocket.option.0"].waitForExistence(timeout: 12))
        capture(app, name: "pocket-appearance")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["pocket.tab.0"].waitForExistence(timeout: 12))
        app.buttons["pocket.tab.0"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        XCTAssertTrue(app.buttons["session.pause"].waitForExistence(timeout: 12))
        app.buttons["session.pause"].tap()
        let resume = app.buttons["session.continue"]
        XCTAssertTrue(resume.waitForExistence(timeout: 12))
        capture(app, name: "pocket-paused")
        resume.tap()
        XCTAssertTrue(resume.waitForNonExistence(timeout: 12))
        XCTAssertEqual(app.buttons.matching(identifier: "pocket.choice").count, 4)
    }

    @MainActor
    func testPocketConsoleSingleSettingsAndLocalLibrary() throws {
        let app = try launchConsole()
        let review = app.buttons["practice.start.review"]
        XCTAssertTrue(review.waitForExistence(timeout: 25))
        XCTAssertFalse(app.buttons["pocket.today.due"].exists)
        XCTAssertFalse(app.buttons["pocket.today.more"].exists)
        XCTAssertFalse(app.buttons["pocket.today.profile"].exists)
        XCTAssertFalse(app.buttons["tools.quick"].exists)
        let gear = app.buttons["practice.settings"]
        gear.tap()
        let study = app.buttons["pocket.settings.study"]
        XCTAssertTrue(study.waitForExistence(timeout: 12))
        XCTAssertEqual(app.buttons.matching(identifier: "practice.settings").count, 1)
        XCTAssertTrue(app.buttons["pocket.tab.4"].isSelected)
        XCTAssertFalse(app.buttons["pocket.settings.all"].exists)
        study.tap()
        XCTAssertTrue(app.navigationBars["新学与复习"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.switches["settings.pronunciation"].firstMatch.waitForExistence(timeout: 10))
        capture(app, name: "pocket-study-options")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(gear.waitForExistence(timeout: 10))
        gear.tap()
        XCTAssertTrue(review.waitForExistence(timeout: 12))
        app.buttons["pocket.tab.1"].tap()
        let books = app.buttons["pocket.books"]
        XCTAssertTrue(books.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["tools.quick"].exists)
        XCTAssertTrue(app.buttons["practice.start.spelling"].exists)
        XCTAssertFalse(app.buttons["pocket.library.more"].exists)
        books.tap()
        XCTAssertTrue(app.navigationBars["本机词表"].waitForExistence(timeout: 12))
        let words = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'pocket.word.'"))
        XCTAssertTrue(words.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(words.firstMatch.isSelected)
        app.buttons["pocket.pad.2"].tap()
        XCTAssertTrue(words.element(boundBy: 1).wait(for: \.isSelected, toEqual: true, timeout: 10))
        capture(app, name: "pocket-library")
        gear.tap()
        XCTAssertTrue(study.waitForExistence(timeout: 12))
        gear.tap()
        XCTAssertTrue(app.navigationBars["本机词表"].waitForExistence(timeout: 12))
        XCTAssertTrue(words.element(boundBy: 1).isSelected)
    }

    @MainActor
    func testPocketConsoleTwoPlayersAndProfile() throws {
        let app = try launchConsole()
        let progress = app.buttons["pocket.tab.3"]
        XCTAssertTrue(progress.waitForExistence(timeout: 25))
        progress.tap()
        let profile = app.buttons["pocket.profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 10))
        profile.tap()
        XCTAssertTrue(app.navigationBars["玩家档案"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.descendants(matching: .any)["pocket.profile.summary"].firstMatch.waitForExistence(timeout: 12))
        capture(app, name: "pocket-achievements")
        app.buttons["pocket.pad.1"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["pocket.profile.heatmap"].firstMatch.waitForExistence(timeout: 10))
        capture(app, name: "pocket-heatmap")
        app.buttons["profile.next"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["pocket.profile.radar"].firstMatch.waitForExistence(timeout: 10))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let arcade = app.buttons["pocket.tab.2"]
        XCTAssertTrue(arcade.waitForExistence(timeout: 10))
        arcade.tap()
        let duel = app.buttons["training.duel"]
        XCTAssertTrue(duel.waitForExistence(timeout: 10))
        duel.tap()
        let action = app.buttons["pocket.confirm"]
        XCTAssertTrue(action.waitForExistence(timeout: 12))
        for player in 1...2 {
            let next = app.staticTexts["arcade.handoff"]
            XCTAssertTrue(next.waitForExistence(timeout: 12))
            XCTAssertTrue(next.label.contains(String(player)))
            action.tap()
            let option = app.buttons["arcade.choice.0"]
            XCTAssertTrue(option.waitForExistence(timeout: 10))
            XCTAssertFalse(app.buttons["arcade.confirm"].exists)
            XCTAssertFalse(app.buttons["arcade.speak"].exists)
            XCTAssertFalse(option.isSelected)
            action.tap()
            XCTAssertFalse(app.descendants(matching: .any)["arcade.feedback"].firstMatch.exists)
            option.tap()
            XCTAssertTrue(option.wait(for: \.isSelected, toEqual: true, timeout: 8))
            if player == 1 { capture(app, name: "pocket-duel") }
            action.tap()
            XCTAssertTrue(app.descendants(matching: .any)["arcade.feedback"].firstMatch.waitForExistence(timeout: 10))
            action.tap()
        }
    }

    @MainActor
    func testPocketConsoleContextChallengeControlsAndReturn() throws {
        let app = try launchConsole()
        let arcade = app.buttons["pocket.tab.2"]
        XCTAssertTrue(arcade.waitForExistence(timeout: 25))
        arcade.tap()
        let groups = app.buttons["training.practiceShelf"]
        XCTAssertTrue(groups.waitForExistence(timeout: 12))
        groups.tap()
        let context = app.buttons["training.context"]
        XCTAssertTrue(context.waitForExistence(timeout: 12))
        capture(app, name: "pocket-specials")
        context.tap()
        let choices = app.buttons.matching(identifier: "sense.choice")
        XCTAssertTrue(choices.firstMatch.waitForExistence(timeout: 12))
        let right = app.buttons["pocket.pad.1"]
        XCTAssertTrue(right.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["sense.confirm"].exists)
        XCTAssertFalse(app.buttons["sense.speak"].exists)
        let padTop = app.buttons["pocket.pad.0"].frame.minY
        XCTAssertEqual(choices.count, 4)
        for choice in choices.allElementsBoundByIndex {
            XCTAssertTrue(choice.isHittable)
            XCTAssertLessThan(choice.frame.maxY, padTop)
        }
        right.tap()
        XCTAssertEqual(choices.allElementsBoundByIndex.filter { $0.isSelected }.count, 1)
        capture(app, name: "pocket-context")
        let toggle = app.buttons["pocket.deck.toggle"]
        toggle.tap()
        let touch = app.buttons["sense.confirm"]
        XCTAssertTrue(touch.waitForExistence(timeout: 10))
        XCTAssertTrue(touch.isEnabled)
        XCTAssertTrue(app.buttons["sense.speak"].exists)
        capture(app, name: "pocket-context-touch")
        toggle.tap()
        let confirm = app.buttons["pocket.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        XCTAssertFalse(touch.exists)
        confirm.tap()
        let solution = app.descendants(matching: .any)["sense.solution"].firstMatch
        XCTAssertTrue(solution.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["sense.next"].exists)
        confirm.tap()
        XCTAssertTrue(solution.waitForNonExistence(timeout: 10))
        XCTAssertEqual(choices.allElementsBoundByIndex.filter { $0.isSelected }.count, 0)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(context.waitForExistence(timeout: 10))
        XCTAssertTrue(context.isSelected)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(groups.waitForExistence(timeout: 10))
        XCTAssertTrue(groups.isSelected)
    }

    @MainActor
    func testPocketLearningMistakeCorrectionThreeCuesAndSettlement() throws {
        continueAfterFailure = false
        let target = Word(text: "adapt", meaning: "适应", example: "It takes time to adapt to change.",
                          phoneticUS: "əˈdæpt", exampleTranslation: "适应变化需要时间。")
        let others = [Word(text: "adopt", meaning: "采用"), Word(text: "accept", meaning: "接受"),
                      Word(text: "affect", meaning: "影响")]
        let fixture = Fixture(words: [target] + others, progress: Dictionary(uniqueKeysWithValues: others.map { ($0.id, Due()) }))
        let app = try pocketApp(fixture, arguments: ["-study.autoNext", "NO"])
        let start = app.buttons["practice.start.learning"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        start.tap()
        let choices = app.buttons.matching(identifier: "pocket.choice")
        let blue = app.buttons["pocket.confirm"]
        func choice(_ label: String) -> XCUIElement {
            choices.matching(NSPredicate(format: "label == %@", label)).firstMatch
        }
        XCTAssertTrue(blue.waitForExistence(timeout: 8))
        XCTAssertEqual(choices.count, 4)
        let frame = blue.frame
        let top = app.buttons["pocket.back"].frame
        let bottom = app.buttons["提示"].frame
        XCTAssertEqual(top.midY, app.buttons["session.pause"].frame.midY, accuracy: 1)
        XCTAssertEqual(bottom.midX, app.frame.midX, accuracy: 1)
        XCTAssertGreaterThan(bottom.minY, top.maxY)
        XCTAssertLessThan(bottom.maxY, frame.minY)
        blue.tap()
        XCTAssertEqual(choices.count, 4)
        app.buttons["pocket.pad.1"].tap()
        XCTAssertEqual(choices.count, 4)
        let wrong = choices.matching(NSPredicate(format: "label != %@", target.text)).firstMatch
        wrong.tap()
        XCTAssertTrue(wrong.isSelected)
        capture(app, name: "pocket-learning")
        blue.tap()
        XCTAssertTrue(blue.wait(for: \.label, toEqual: "重新作答", timeout: 6))
        XCTAssertTrue(app.staticTexts["memory.tip"].waitForExistence(timeout: 6))
        let details = app.buttons["word.insight"].frame
        XCTAssertLessThanOrEqual(abs(details.minX - top.minX), 14)
        XCTAssertLessThanOrEqual(details.maxX, app.buttons["word.star"].frame.minX + 1)
        capture(app, name: "pocket-learning-miss")
        blue.tap()
        XCTAssertTrue(choice(target.text).waitForExistence(timeout: 6))
        XCTAssertEqual(choices.count, 4)
        XCTAssertEqual(blue.frame, frame)
        for (i, label) in [target.text, target.text, target.meaning, target.text].enumerated() {
            let button = choice(label)
            XCTAssertTrue(button.waitForExistence(timeout: 8))
            if i == 2 {
                XCTAssertTrue(app.staticTexts["pocket.sentence"].exists)
                XCTAssertEqual(app.buttons["提示"].frame.midX, app.frame.midX, accuracy: 1)
                capture(app, name: "pocket-sentence")
            }
            if i == 3 {
                XCTAssertTrue(app.buttons["pocket.audio"].exists)
                capture(app, name: "pocket-audio")
            }
            button.tap()
            blue.tap()
            XCTAssertTrue(blue.wait(for: \.label, toEqual: i == 3 ? "结算本组" : "下一题", timeout: 6))
            XCTAssertEqual(blue.frame, frame)
            if i == 0 { capture(app, name: "pocket-correction") }
            if i == 1 {
                let details = app.buttons["word.insight"].frame
                XCTAssertEqual(details.midY, bottom.midY, accuracy: 2)
                XCTAssertEqual(app.buttons["word.star"].frame.midY, details.midY, accuracy: 2)
                capture(app, name: "pocket-correct")
            }
            blue.tap()
        }
        XCTAssertTrue(app.staticTexts["新学完成"].waitForExistence(timeout: 8))
        capture(app, name: "pocket-settlement")
    }

    @MainActor
    func testPocketFontSettingsKeepTheAnswerAndAllowAnotherSelection() throws {
        continueAfterFailure = false
        let word = Word(text: "adapt", meaning: "适应", example: "We adapt to change.", phoneticUS: "əˈdæpt")
        let extra = [Word(text: "adopt", meaning: "采用"), Word(text: "accept", meaning: "接受"),
                     Word(text: "affect", meaning: "影响")]
        let app = try pocketApp(Fixture(words: [word] + extra, progress: [word.id: Due()]),
                                arguments: ["-study.autoNext", "NO"])
        let start = app.buttons["practice.start.review"]
        XCTAssertTrue(start.waitForExistence(timeout: 20))
        start.tap()
        let options = app.buttons.matching(identifier: "pocket.choice")
        let target = options.matching(NSPredicate(format: "label == %@", word.meaning)).firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 10))
        target.tap()
        XCTAssertTrue(target.isSelected)
        let originalFrame = target.frame
        let initial = (0..<4).map { options.element(boundBy: $0).label }
        app.buttons["practice.settings"].tap()
        let link = app.buttons["settings.fonts"]
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        link.tap()
        for (name, value) in [("fonts.chinese", "方舟像素 12px"), ("fonts.english", "方舟像素 10px")] {
            let button = app.buttons[name].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 10))
            button.tap()
            let option = app.buttons[value].firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: 8))
            option.tap()
        }
        capture(app, name: "pocket-font-settings")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let done = app.buttons["practice.settings.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 10))
        XCTAssertTrue(target.waitForExistence(timeout: 10))
        XCTAssertEqual(options.count, 4)
        XCTAssertTrue(target.isSelected)
        XCTAssertEqual(target.frame, originalFrame)
        XCTAssertEqual((0..<4).map { options.element(boundBy: $0).label }, initial)
        capture(app, name: "pocket-font-review")
        let different = options.matching(NSPredicate(format: "label != %@", word.meaning)).firstMatch
        different.tap()
        XCTAssertTrue(different.isSelected)
        target.tap()
        app.buttons["pocket.confirm"].tap()
        XCTAssertTrue(app.staticTexts["pocket.correct"].waitForExistence(timeout: 10))
        capture(app, name: "pocket-font-correct")
    }

    @MainActor
    func testPocketLongWordAndCorrectDetails() throws {
        continueAfterFailure = false
        // Longer than the original 12-letter bitmap limit. Exercise the
        // default handheld style, independent of earlier font picker tests.
        let sentence = "The app supports internationalization."
        let translation = "此应用支持国际化。"
        let word = Word(text: "internationalization", meaning: "国际化", example: sentence,
                        phoneticUS: "ˌɪntərˌnæʃənələˈzeɪʃən", exampleTranslation: translation)
        let fixture = Fixture(words: [word, Word(text: "translation", meaning: "翻译"),
                                      Word(text: "organization", meaning: "组织"),
                                      Word(text: "communication", meaning: "交流")],
                              progress: [word.id: Due()])
        let app = try pocketApp(fixture, arguments: ["-pocket.full", "YES", "-study.autoNext", "NO",
                                                     "-study.font.en", "original", "-study.font.zh", "automatic"])
        let start = app.buttons["practice.start.review"]
        XCTAssertTrue(start.waitForExistence(timeout: 25))
        start.tap()
        let choices = app.buttons.matching(identifier: "pocket.choice")
        let answer = choices.matching(NSPredicate(format: "label == %@", word.meaning)).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 10))
        let title = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", word.text)).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        XCTAssertGreaterThan(title.frame.width, 0)
        XCTAssertLessThanOrEqual(title.frame.maxY, choices.allElementsBoundByIndex.map { $0.frame.minY }.min() ?? 0)
        capture(app, name: "pocket-long-word")
        answer.tap()
        app.buttons["pocket.confirm"].tap()
        XCTAssertTrue(app.staticTexts["pocket.correct"].waitForExistence(timeout: 10))
        XCTAssertEqual(choices.count, 0)
        XCTAssertTrue(title.exists)
        XCTAssertTrue(app.staticTexts[sentence].exists)
        XCTAssertEqual(app.staticTexts["example.translation"].firstMatch.label, translation)
        capture(app, name: "pocket-long-correct")
        app.buttons["word.insight"].firstMatch.tap()
        XCTAssertTrue(app.buttons["insight.done"].waitForExistence(timeout: 10))
        capture(app, name: "pocket-long-insight")
    }

    @MainActor
    func testPocketReviewSettingsRetryAndTimerDoNotStealTheNextPress() throws {
        continueAfterFailure = false
        let target = Word(text: "adapt", meaning: "适应", example: "We adapt to change.", phoneticUS: "əˈdæpt")
        let next = Word(text: "adopt", meaning: "采用", phoneticUS: "əˈdɑːpt")
        let fixture = Fixture(words: [target, next, Word(text: "affect", meaning: "影响"),
                                      Word(text: "accept", meaning: "接受")],
                              progress: [target.id: Due(), next.id: Due()])
        let app = try pocketApp(fixture, arguments: ["-study.autoNext", "YES", "-study.holdSeconds", "5"])
        let start = app.buttons["practice.start.review"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        start.tap()
        let choices = app.buttons.matching(identifier: "pocket.choice")
        let blue = app.buttons["pocket.confirm"]
        func choice(_ label: String) -> XCUIElement {
            choices.matching(NSPredicate(format: "label == %@", label)).firstMatch
        }
        let first = choice(target.meaning)
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        first.tap()
        XCTAssertTrue(first.isSelected)
        capture(app, name: "pocket-review")
        app.buttons["practice.settings"].tap()
        let done = app.buttons["practice.settings.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 6))
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 10))
        XCTAssertTrue(first.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertTrue(first.isSelected)
        let wrong = choices.matching(NSPredicate(format: "label != %@", target.meaning)).firstMatch
        wrong.tap()
        blue.tap()
        XCTAssertTrue(blue.wait(for: \.label, toEqual: "重新作答", timeout: 6))
        XCTAssertFalse(app.buttons["practice.timer"].exists)
        capture(app, name: "pocket-review-miss")
        blue.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        XCTAssertFalse(first.isSelected)
        first.tap()
        blue.tap()
        XCTAssertTrue(app.buttons["practice.timer"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["pocket.stage"].wait(for: \.label, toEqual: "复习 · 第 1/2 轮", timeout: 10))
        let answer = choice(next.meaning)
        XCTAssertTrue(answer.waitForExistence(timeout: 6))
        XCTAssertFalse(answer.isSelected)
        answer.tap()
        blue.tap()
        // Waiting for the accessibility snapshot on a busy simulator can take
        // longer than the countdown itself. Confirm the actual destination.
        if blue.label == "下一题" { blue.tap() }
        XCTAssertTrue(app.staticTexts["pocket.stage"].wait(for: \.label, toEqual: "复习 · 回练", timeout: 12))
        XCTAssertTrue(first.waitForExistence(timeout: 6))
        XCTAssertEqual(choices.count, 4)
        XCTAssertFalse(first.isSelected)
        first.tap()
        blue.tap()
        XCTAssertTrue(app.textFields["输入英文单词"].waitForExistence(timeout: 15))
    }

    @MainActor
    func testPocketCompactDarkReviewAndInstantAdvance() throws {
        continueAfterFailure = false
        let a = Word(text: "adapt", meaning: "适应", phoneticUS: "əˈdæpt")
        let b = Word(text: "adopt", meaning: "采用")
        let fixture = Fixture(words: [a, b, Word(text: "affect", meaning: "影响"), Word(text: "accept", meaning: "接受")],
                              progress: [a.id: Due(), b.id: Due()])
        let app = try pocketApp(fixture, arguments: ["-study.autoNext", "YES", "-study.holdSeconds", "0", "-previewDark"], compact: true)
        let start = app.buttons["practice.start.review"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        start.tap()
        let choices = app.buttons.matching(identifier: "pocket.choice")
        let blue = app.buttons["pocket.confirm"]
        for name in [a.meaning, b.meaning] {
            let button = choices.matching(NSPredicate(format: "label == %@", name)).firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 8))
            XCTAssertFalse(button.isSelected)
            XCTAssertTrue(blue.isHittable)
            button.tap()
            if name == a.meaning { capture(app, name: "pocket-compact-dark") }
            blue.tap()
        }
        XCTAssertTrue(app.textFields["输入英文单词"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testHundredVisibleAutoTurnsStayInteractive() throws {
        continueAfterFailure = false
        var cards = [Word]()
        for index in 1...101 {
            cards.append(Word(text: "review" + String(index), meaning: "对应释义" + String(index)))
        }
        let fixture = Fixture(words: cards, progress: [:])
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN",
                                "-study.recallDelay","off","-study.autoNext","YES","-study.holdSeconds","0",
                                "-study.adaptiveTurns","NO","-study.waitSpeech","NO","-study.appearance","sky"]
        app.launchEnvironment["PRACTICE_STRESS"] = "101"
        app.launchEnvironment["PRACTICE_FRAME_REPORT"] = "1"
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        app.launch()
        let start = app.buttons["practice.start.review"]
        XCTAssertTrue(start.waitForExistence(timeout: 30))
        XCTAssertTrue(start.isEnabled)
        start.tap()
        let buttons = app.buttons.matching(identifier: "practice.choice")
        for (index,card) in cards.enumerated() {
            let title = app.staticTexts[card.text].firstMatch
            if !title.exists { XCTAssertTrue(title.waitForExistence(timeout: 7), card.text) }
            let right = buttons.matching(NSPredicate(format: "label == %@", card.meaning)).firstMatch
            XCTAssertTrue(right.isEnabled && right.isHittable, card.text)
            if index == 100 { capture(app, name: "hundred-turns") }
            right.tap()
        }
        XCTAssertTrue(app.buttons["practice.advance"].waitForExistence(timeout: 5))
        checkFrameReport(app, actions: ["automatic"])
    }

    @MainActor private func frameReports(_ app: XCUIApplication, scenario: String) -> (first: String, motion: String) {
        let raw = app.buttons["session.pause"].value as? String ?? ""
        let parts = raw.components(separatedBy: "|motion|")
        let motion = parts.count == 2 ? parts[1] : ""
        print("PRACTICE_MOTION \(scenario) " + motion)
        return (parts.first ?? "", motion)
    }

    @MainActor private func checkFrameReport(_ app: XCUIApplication, actions: [String]) {
        let scenario = actions.contains("swipe") ? "review.swipe" : "review.immediate"
        let report = frameReports(app, scenario: scenario).first
        // This is an event coverage check, never a device frame-rate threshold.
        print("PRACTICE_FRAMES " + report)
        XCTAssertTrue(report.contains("arrival="), "Missing view arrival measurements")
        for action in actions { XCTAssertTrue(report.contains(action + "="), "\(action) missing: \(report)") }
    }

    @MainActor
    func testLearningMotionAcrossWordSentenceAndListeningStages() throws {
        continueAfterFailure = false
        let words = [
            Word(text: "lake", meaning: "湖泊", example: "The lake is calm.", exampleTranslation: "湖泊很平静。"),
            Word(text: "forest", meaning: "森林", example: "We walked in a forest.", exampleTranslation: "我们在森林里散步。"),
            Word(text: "sky", meaning: "天空", example: "The sky is blue.", exampleTranslation: "天空是蓝色的。"),
            Word(text: "table", meaning: "桌子", example: "The table is new.", exampleTranslation: "桌子是新的。")
        ]
        let fixture = Fixture(words: words, progress: [:])
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN","-study.appearance","sky",
                                "-study.autoNext","NO","-study.preload","YES","-study.motionLevel","2",
                                "-study.focusMode","NO","-study.recallDelay","off"]
        app.launchEnvironment["PRACTICE_FRAME_REPORT"] = "1"
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        app.launch()
        let start = app.buttons["practice.start.learning"]
        XCTAssertTrue(start.waitForExistence(timeout: 25))
        start.tap()
        let options = app.buttons.matching(identifier: "practice.choice")
        let next = app.buttons["practice.advance"]
        for (stage, prompt) in ["根据释义选择单词", "根据例句选择释义", "听发音，选择单词"].enumerated() {
            for word in words {
                XCTAssertTrue(app.staticTexts[prompt].firstMatch.waitForExistence(timeout: 8))
                let answer = stage == 1 ? word.meaning : word.text
                let correct = options.matching(NSPredicate(format: "label == %@", answer)).firstMatch
                XCTAssertTrue(correct.wait(for: \.isHittable, toEqual: true, timeout: 6))
                XCTAssertTrue(correct.isEnabled)
                XCTAssertEqual(options.count, 4)
                XCTAssertFalse(next.exists)
                correct.tap()
                XCTAssertTrue(next.waitForExistence(timeout: 8))
                if stage == 2 && word.id == words.last?.id {
                    XCTAssertEqual(next.label, "结算本组")
                } else {
                    XCTAssertEqual(next.label, "下一题")
                    next.tap()
                    XCTAssertTrue(next.waitForNonExistence(timeout: 8))
                }
            }
        }
        let report = frameReports(app, scenario: "learning.manual")
        print("PRACTICE_MOTION learning.first " + report.first)
        XCTAssertTrue(report.first.contains("arrival=11,"), report.first)
        XCTAssertTrue(report.motion.contains("next="), report.motion)
    }

    @MainActor
    func testManualNextButtonAndExpiredCountdownInReview() throws {
        continueAfterFailure = false
        let words = [Word(text: "adapt", meaning: "适应"), Word(text: "adopt", meaning: "采用"),
                     Word(text: "cloud", meaning: "云朵"), Word(text: "forest", meaning: "森林"),
                     Word(text: "lake", meaning: "湖泊"), Word(text: "sky", meaning: "天空"),
                     Word(text: "table", meaning: "桌子")]
        for timed in [false, true] {
            let app = XCUIApplication()
            app.launchArguments += ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN","-study.appearance","sky",
                                    "-study.autoNext",timed ? "YES" : "NO","-study.holdSeconds","3",
                                    "-study.adaptiveTurns","NO","-study.waitSpeech","NO",
                                    "-study.motionLevel","2","-study.recallDelay","off"]
            let fixture = Fixture(words: words, progress: Dictionary(uniqueKeysWithValues: words.map { ($0.id, Due()) }))
            app.launchEnvironment["PRACTICE_FRAME_REPORT"] = "1"
            app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
            app.launch()
            let start = app.buttons["practice.start.review"]
            XCTAssertTrue(start.waitForExistence(timeout: 20))
            start.tap()
            let options = app.buttons.matching(identifier: "practice.choice")
            let next = app.buttons["practice.advance"]
            let timer = app.buttons["practice.timer"]
            for (index, word) in words.enumerated() {
                let title = app.staticTexts[word.text].firstMatch
                XCTAssertTrue(title.waitForExistence(timeout: 10), word.text)
                let right = options.matching(NSPredicate(format: "label == %@", word.meaning)).firstMatch
                XCTAssertTrue(right.wait(for: \.isHittable, toEqual: true, timeout: 6))
                XCTAssertEqual(options.count, 4)
                for option in options.allElementsBoundByIndex { XCTAssertTrue(option.isEnabled) }
                XCTAssertFalse(next.exists)
                if index + 1 == words.count { break }
                let before = ProcessInfo.processInfo.systemUptime
                right.tap()
                if timed {
                    // Exercise a visible countdown. The zero-delay path is a different code path.
                    XCTAssertTrue(timer.waitForExistence(timeout: 4))
                    XCTAssertTrue(timer.waitForNonExistence(timeout: 10))
                    XCTAssertGreaterThanOrEqual(ProcessInfo.processInfo.systemUptime - before, 2.95)
                } else {
                    XCTAssertTrue(next.waitForExistence(timeout: 6))
                    XCTAssertEqual(next.label, "下一题")
                    XCTAssertFalse(timer.exists)
                    next.tap()
                }
                XCTAssertTrue(next.waitForNonExistence(timeout: 8))
            }
            let action = timed ? "automatic" : "next"
            let report = frameReports(app, scenario: "review." + action).first
            print("PRACTICE_PACED \(action) " + report)
            XCTAssertTrue(report.contains(action + "="), report)
            XCTAssertTrue(report.contains("arrival=6,"), report)
            app.terminate()
        }
    }

    @MainActor
    func testSixteenMixedManualAndCountdownTurnsKeepOneLiveDock() throws {
        continueAfterFailure = false
        let words = (1...101).map { Word(text: "turn\($0)", meaning: "练习释义\($0)") }
        let fixture = Fixture(words: words, progress: [:])
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN","-study.appearance","sky",
                                "-study.autoNext","YES","-study.holdSeconds","4","-study.preload","YES",
                                "-study.adaptiveTurns","NO","-study.waitSpeech","NO","-study.recallDelay","off"]
        app.launchEnvironment["PRACTICE_STRESS"] = "101"
        app.launchEnvironment["PRACTICE_FRAME_REPORT"] = "1"
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        app.launch()
        let start = app.buttons["practice.start.review"]
        XCTAssertTrue(start.waitForExistence(timeout: 30))
        start.tap()
        let options = app.buttons.matching(identifier: "practice.choice")
        let next = app.buttons["practice.advance"]
        let timer = app.buttons["practice.timer"]
        for index in 0...16 {
            let word = words[index]
            XCTAssertTrue(app.staticTexts[word.text].firstMatch.waitForExistence(timeout: 10), word.text)
            let correct = options.matching(NSPredicate(format: "label == %@", word.meaning)).firstMatch
            XCTAssertTrue(correct.wait(for: \.isHittable, toEqual: true, timeout: 5))
            XCTAssertTrue(correct.isEnabled)
            XCTAssertEqual(options.count, 4)
            XCTAssertFalse(next.exists || timer.exists)
            let hint = app.buttons["提示"]
            let usable = hint.isHittable
            if !usable {
                print("DOCK_FAILURE index=\(index) hint=\(hint.debugDescription)")
                print(app.debugDescription)
                capture(app, name: "failed-dock")
            }
            XCTAssertTrue(usable, "Hint must accept input at turn \(index + 1)")
            if index == 16 { break }
            correct.tap()
            XCTAssertTrue(timer.waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["提示"].exists)
            if index.isMultiple(of: 2) {
                XCTAssertTrue(next.isHittable)
                next.tap()
            }
            XCTAssertTrue(next.waitForNonExistence(timeout: 10))
        }
        let report = frameReports(app, scenario: "review.mixed").first
        print("PRACTICE_MIXED " + report)
        for key in ["next=8,", "automatic=8,", "arrival=16,"] { XCTAssertTrue(report.contains(key), report) }
    }

    @MainActor
    func testRepeatedSwipesAndCorrectionsWithSpeechEnabled() throws {
        continueAfterFailure = false
        let words = [
            Word(text: "adapt", meaning: "适应", example: "It takes time to adapt.", exampleTranslation: "适应需要时间。"),
            Word(text: "adopt", meaning: "采用"),
            Word(text: "cloud", meaning: "云朵", example: "I see a cloud.", exampleTranslation: "我看见了云朵。"),
            Word(text: "forest", meaning: "森林"),
            Word(text: "lake", meaning: "湖泊", example: "The lake is calm.", exampleTranslation: "湖泊很平静。"),
            Word(text: "sky", meaning: "天空"),
            Word(text: "table", meaning: "桌子")
        ]
        let fixture = Fixture(words: words, progress: Dictionary(uniqueKeysWithValues: words.map { ($0.id, Due()) }))
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-study.appearance", "sky",
                                "-study.autoNext", "NO", "-study.recallDelay", "off", "-study.motionLevel", "2",
                                "-study.pairVoice", "YES", "-study.missVoice", "YES"]
        app.launchEnvironment["PRACTICE_FRAME_REPORT"] = "1"
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        app.launch()
        let start = app.buttons["practice.start.review"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        start.tap()
        let choices = app.buttons.matching(identifier: "practice.choice")
        let viewport = app.scrollViews.containing(.button, identifier: "practice.choice").firstMatch
        let advance = app.buttons["practice.advance"]
        for (index, word) in words.enumerated() {
            XCTAssertTrue(app.staticTexts[word.text].firstMatch.waitForExistence(timeout: 8))
            let right = choices.matching(NSPredicate(format: "label == %@", word.meaning)).firstMatch
            XCTAssertTrue(right.wait(for: \.isHittable, toEqual: true, timeout: 6))
            XCTAssertEqual(choices.count, 4)
            if index == words.count - 1 { break }
            if index.isMultiple(of: 2) {
                let wrong = choices.matching(NSPredicate(format: "label != %@", word.meaning)).firstMatch
                wrong.tap()
                XCTAssertTrue(app.buttons["contrast.expand"].firstMatch.waitForExistence(timeout: 6))
                XCTAssertTrue(app.buttons["pair.listen"].firstMatch.exists)
                XCTAssertEqual(advance.label, "重新作答")
                advance.tap()
                XCTAssertTrue(right.wait(for: \.isEnabled, toEqual: true, timeout: 6))
                XCTAssertEqual(choices.count, 4)
            }
            right.tap()
            XCTAssertTrue(advance.waitForExistence(timeout: 6))
            XCTAssertEqual(advance.label, "下一题")
            viewport.swipeLeft()
            XCTAssertTrue(advance.waitForNonExistence(timeout: 6))
        }
        checkFrameReport(app, actions: ["swipe", "mistake", "retry", "correct"])
    }

    @MainActor
    func testPauseHistoryAndResumeAfterBackground() throws {
        continueAfterFailure = false
        let fixture = Fixture(words: [Word(text: "adapt", meaning: "适应"),Word(text: "adopt", meaning: "采用"),
                                      Word(text: "forest", meaning: "森林"), Word(text: "voyage", meaning: "航行")], progress: [:])
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN","-study.autoNext","NO"]
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        app.launch()
        let start = app.buttons["practice.start.learning"]
        XCTAssertTrue(start.waitForExistence(timeout: 12))
        start.tap()
        let buttons = app.buttons.matching(identifier: "practice.choice")
        let right = buttons.matching(NSPredicate(format: "label == %@", "adapt")).firstMatch
        XCTAssertTrue(right.waitForExistence(timeout: 8))
        right.tap()
        let next = app.buttons["practice.advance"]
        XCTAssertTrue(next.waitForExistence(timeout: 6))
        app.buttons["session.pause"].tap()
        let resume = app.buttons["session.continue"]
        XCTAssertTrue(resume.waitForExistence(timeout: 6))
        capture(app, name: "session-history")
        resume.tap()
        XCTAssertTrue(resume.waitForNonExistence(timeout: 6))
        next.tap()
        for _ in 0..<2 {
            XCTAssertTrue(buttons.firstMatch.waitForExistence(timeout: 5))
            app.buttons["practice.settings"].tap()
            let done = app.buttons["practice.settings.done"]
            XCTAssertTrue(done.waitForExistence(timeout: 5))
            done.tap()
            XCTAssertTrue(done.waitForNonExistence(timeout: 5))
            XCUIDevice.shared.press(.home)
            app.activate()
            XCTAssertTrue(buttons.firstMatch.waitForExistence(timeout: 8))
            XCTAssertTrue(buttons.firstMatch.isEnabled)
        }
        let answer = buttons.matching(NSPredicate(format: "label == %@", "adopt")).firstMatch
        XCTAssertTrue(answer.isHittable)
        answer.tap()
        XCTAssertTrue(next.waitForExistence(timeout: 6))
    }

    @MainActor
    func testSprintTranslationWritingAndLocalListeningEntries() throws {
        continueAfterFailure = false
        let fixture = Fixture(words: [Word(text: "change", meaning: "改变")], progress: [:])
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN"]
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        app.launch()
        let tab = app.tabBars.buttons["英语训练"]
        XCTAssertTrue(tab.waitForExistence(timeout: 12))
        tab.tap()
        let pages = [("sprint","四六级冲刺","cet-sprint"), ("dailyTranslation","每日翻译","daily-translation"),
                     ("alternatives","写作替换词","writing-alternatives"), ("localListening","本机逐句精听","local-listening")]
        for (key,title,shot) in pages {
            let entry = app.buttons["training." + key]
            for _ in 0..<7 where !entry.isHittable { app.swipeUp() }
            XCTAssertTrue(entry.isHittable, key)
            entry.tap()
            let bar = app.navigationBars[title]
            XCTAssertTrue(bar.waitForExistence(timeout: 8), title)
            capture(app, name: shot)
            bar.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(bar.waitForNonExistence(timeout: 6))
        }
    }

    @MainActor
    private func typeAnswer(_ text: String, in field: XCUIElement, app: XCUIApplication) {
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        XCTAssertTrue(field.isEnabled)
        let keyboard = app.keyboards.firstMatch
        if !keyboard.exists { field.tap() }
        if !keyboard.waitForExistence(timeout: 3) {
            field.tap()
            _ = keyboard.waitForExistence(timeout: 3)
        }
        field.typeText(text)
    }

    @MainActor
    func testAdaptiveCountdownAndDrawerWithGradedHints() throws {
        continueAfterFailure = false
        let first = Word(text: "adapt", meaning: "适应", example: "People adapt to change.", phoneticUS: "/əˈdæpt/")
        let fixture = Fixture(words: [first, Word(text: "adopt", meaning: "采用", phoneticUS: "/əˈdɑpt/"),
                                    Word(text: "aside", meaning: "在旁边"), Word(text: "advice", meaning: "建议")], progress: [:])
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN","-study.appearance","sky",
                                "-study.autoNext","YES","-study.holdSeconds","5","-study.adaptiveTurns","YES",
                                "-study.focusMode","NO"]
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        app.launch()
        let start = app.buttons["practice.start.learning"]
        XCTAssertTrue(start.waitForExistence(timeout: 12))
        start.tap()
        let hint = app.buttons["提示"]
        XCTAssertTrue(hint.waitForExistence(timeout: 8))
        hint.tap()
        XCTAssertTrue(app.staticTexts["hint.level1"].waitForExistence(timeout: 4))
        hint.tap()
        XCTAssertTrue(app.staticTexts["hint.level2"].waitForExistence(timeout: 4))
        capture(app, name: "guided-hints")
        let options = app.buttons.matching(identifier: "practice.choice")
        let wrong = options.matching(NSPredicate(format: "label == %@", "adopt")).firstMatch
        wrong.tap()
        let expand = app.buttons["contrast.expand"].firstMatch
        XCTAssertTrue(expand.waitForExistence(timeout: 6))
        expand.tap()
        XCTAssertTrue(options.firstMatch.waitForNonExistence(timeout: 6))
        XCTAssertEqual(expand.value as? String, "已展开")
        capture(app, name: "expanded-drawer")
        expand.tap()
        XCTAssertTrue(options.firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(expand.value as? String, "已收起")
        let advance = app.buttons["practice.advance"]
        XCTAssertTrue(advance.isHittable)
        advance.tap()
        let right = options.matching(NSPredicate(format: "label == %@", "adapt")).firstMatch
        XCTAssertTrue(right.waitForExistence(timeout: 5))
        right.tap()
        let timer = app.buttons["practice.timer"]
        XCTAssertTrue(timer.waitForExistence(timeout: 4))
        timer.tap()
        XCTAssertEqual(timer.label, "继续自动切题")
        capture(app, name: "paused-countdown")
        timer.tap()
        XCTAssertTrue(timer.waitForNonExistence(timeout: 8))
        XCTAssertTrue(options.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(options.firstMatch.isEnabled)
    }

    @MainActor
    func testHomeCustomizationAndNewTrainingEntries() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let fixture = Fixture(words: [Word(text: "adapt", meaning: "适应")], progress: [:])
        app.launchArguments += ["-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN"]
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        app.launch()
        let button = app.buttons["home.edit"]
        XCTAssertTrue(button.waitForExistence(timeout: 12))
        for _ in 0..<3 where !button.isHittable { app.swipeUp() }
        button.tap()
        XCTAssertTrue(app.buttons["home.edit.done"].waitForExistence(timeout: 6))
        capture(app, name: "home-editor")
        app.buttons["home.edit.done"].tap()
        let report = app.buttons["home.report"]
        XCTAssertTrue(report.waitForExistence(timeout: 6))
        report.tap()
        XCTAssertTrue(app.navigationBars["学习质量报告"].waitForExistence(timeout: 6))
        capture(app, name: "quality-report")

        // The tab bar minimizes when scrolling to the editor. Start training
        // with the full bar just as on a fresh launch, regardless of scroll history.
        app.terminate()
        app.launch()
        let training = app.tabBars.buttons["英语训练"]
        XCTAssertTrue(training.waitForExistence(timeout: 12))
        training.tap()
        for key in ["phrases","sounds","network"] {
            let entry = app.buttons["training." + key]
            for _ in 0..<5 where !entry.isHittable { app.swipeUp() }
            XCTAssertTrue(entry.isHittable)
            entry.tap()
            if key == "network" {
                let first = app.buttons.matching(identifier: "network.node").firstMatch
                XCTAssertTrue(first.waitForExistence(timeout: 10))
                first.tap()
                capture(app, name: "word-family")
            } else {
                let options = app.buttons.matching(identifier: "skill.option")
                XCTAssertTrue(options.firstMatch.waitForExistence(timeout: 10))
                XCTAssertEqual(options.count, key == "phrases" ? 4 : 2)
                if key == "sounds" { app.buttons["skill.play"].tap() }
                options.firstMatch.tap()
                XCTAssertTrue(app.buttons["skill.next"].waitForExistence(timeout: 5))
                capture(app, name: key == "phrases" ? "phrase-quiz" : "sound-quiz")
                app.navigationBars.buttons.firstMatch.tap()
            }
        }
    }

    @MainActor
    func testCompactAndAccessibilityLayoutsKeepReviewControlsReachable() throws {
        continueAfterFailure = false
        let word = Word(text: "adapt", meaning: "适应", example: "People adapt to change.", phoneticUS: "/əˈdæpt/")
        let fixture = Fixture(words: [word, Word(text: "adopt", meaning: "采用"),
            Word(text: "forget", meaning: "忘记"), Word(text: "build", meaning: "建造")], progress: [word.id: Due()])
        for size in ["compact", "large"] {
            let app = XCUIApplication()
            app.launchArguments += ["-AppleLanguages","(zh-Hans)", "-AppleLocale","zh_CN", "-study.appearance","sky",
                                    "-study.recallDelay","off", "-study.autoNext","NO"]
            app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
            app.launchEnvironment["PRACTICE_LAYOUT"] = size
            app.launch()
            let start = app.buttons["practice.start.review"]
            XCTAssertTrue(start.waitForExistence(timeout: 12))
            start.tap()
            let choices = app.buttons.matching(identifier: "practice.choice")
            let viewport = app.scrollViews.containing(.button, identifier: "practice.choice").firstMatch
            let wrong = choices.matching(NSPredicate(format: "label == %@", "采用")).firstMatch
            XCTAssertTrue(wrong.waitForExistence(timeout: 8))
            XCTAssertEqual(choices.count, 4)
            XCTAssertLessThanOrEqual(viewport.frame.width, size == "compact" ? 321 : 376)
            for label in ["提示", "发音"] {
                let control = app.buttons[label].firstMatch
                XCTAssertTrue(control.isHittable)
                XCTAssertLessThanOrEqual(viewport.frame.maxY, control.frame.minY)
            }
            if !wrong.isHittable { viewport.swipeUp() }
            XCTAssertTrue(wrong.isHittable)
            for option in choices.allElementsBoundByIndex {
                XCTAssertGreaterThanOrEqual(option.frame.minX, viewport.frame.minX - 1)
                XCTAssertLessThanOrEqual(option.frame.maxX, viewport.frame.maxX + 1)
            }
            let initialGrid = choices.allElementsBoundByIndex.map(\.frame)
            let initialViewport = viewport.frame
            capture(app, name: "layout-" + size)
            wrong.tap()
            let advance = app.buttons["practice.advance"]
            XCTAssertTrue(advance.waitForExistence(timeout: 8))
            let target = app.staticTexts["contrast.target.title"].firstMatch
            let mistake = app.staticTexts["contrast.wrong.title"].firstMatch
            XCTAssertTrue(target.exists && mistake.exists)
            XCTAssertEqual(target.frame.minY, mistake.frame.minY, accuracy: 1)
            XCTAssertEqual(viewport.frame, initialViewport)
            assertFrozenGrid(choices, before: initialGrid)
            XCTAssertTrue(advance.isHittable)
            XCTAssertLessThan(target.frame.maxY, advance.frame.minY)
            for option in choices.allElementsBoundByIndex {
                XCTAssertLessThanOrEqual(option.frame.maxY, viewport.frame.maxY + 1)
            }
            capture(app, name: "mistake-" + size)
            let disclosure = app.buttons["contrast.expand"].firstMatch
            let tip = app.staticTexts["memory.tip"].firstMatch
            XCTAssertTrue(disclosure.isHittable)
            XCTAssertGreaterThanOrEqual(disclosure.frame.height, 44)
            XCTAssertFalse(tip.exists)
            disclosure.tap()
            XCTAssertTrue(tip.waitForExistence(timeout: 6))
            XCTAssertTrue(choices.firstMatch.waitForNonExistence(timeout: 6))
            XCTAssertTrue(advance.isHittable)
            XCTAssertTrue(disclosure.isHittable)
            capture(app, name: "expanded-" + size)
            disclosure.tap()
            XCTAssertTrue(tip.waitForNonExistence(timeout: 6))
            XCTAssertTrue(choices.firstMatch.waitForExistence(timeout: 6))
            XCTAssertEqual(choices.count, 4)
            XCTAssertTrue(advance.isHittable)
            advance.tap()
            XCTAssertTrue(advance.waitForNonExistence(timeout: 5))
            XCTAssertFalse(disclosure.exists)
            XCTAssertEqual(choices.count, 4)
            for button in choices.allElementsBoundByIndex { XCTAssertTrue(button.isEnabled) }
            let right = choices.matching(NSPredicate(format: "label == %@", "适应")).firstMatch
            if !right.isHittable { viewport.swipeUp() }
            right.tap()
            XCTAssertTrue(advance.waitForExistence(timeout: 8))
            XCTAssertTrue(advance.isHittable)
            XCTAssertLessThan(viewport.frame.maxY, advance.frame.minY)
            app.terminate()
        }
    }

    @MainActor
    func testPairedExamplesAndBackupEntry() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let fixture = Fixture(words: [Word(text: "address", meaning: "地址")], progress: [:])
        app.launchArguments += ["-AppleLanguages","(zh-Hans)", "-AppleLocale","zh_CN"]
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        app.launch()
        let training = app.tabBars.buttons["英语训练"]
        XCTAssertTrue(training.waitForExistence(timeout: 12))
        training.tap()
        let entry = app.buttons["training.contexts"]
        for _ in 0..<5 where !entry.isHittable { app.swipeUp() }
        XCTAssertTrue(entry.isHittable)
        entry.tap()
        let choices = app.buttons.matching(identifier: "contexts.choice")
        XCTAssertTrue(choices.firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(choices.count, 4)
        choices.firstMatch.tap()
        let next = app.buttons["contexts.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 6))
        capture(app, name: "paired-context")
        next.tap()
        XCTAssertTrue(next.waitForNonExistence(timeout: 6))
        // The training list may have minimized the tab bar. Exercise the
        // Files entry independently at the root, just as on a cold launch.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["设置"].waitForExistence(timeout: 12))
        app.tabBars.buttons["设置"].tap()
        let backup = app.buttons["settings.backup"].firstMatch
        for _ in 0..<4 {
            if backup.exists && backup.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(backup.isHittable)
        backup.tap()
        XCTAssertTrue(app.buttons["backup.json"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["backup.csv"].isHittable)
        XCTAssertTrue(app.buttons["backup.import"].isHittable)
        capture(app, name: "backup")
    }

    @MainActor
    func testHoldDoesNotSubmitThenAutoAdvanceOnlyOnce() throws {
        continueAfterFailure = false
        let first = Word(text: "adapt", meaning: "适应；适合；改编")
        let next = Word(text: "adopt", meaning: "采用")
        let words = [first,next,Word(text: "cloud", meaning: "云"),Word(text: "apple",meaning: "苹果")]
        let fixture = Fixture(words: words, progress: [first.id: Due(), next.id: Due()])
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(zh-Hans)", "-AppleLocale","zh_CN", "-study.autoNext","YES",
                                "-study.holdSeconds","0", "-study.appearance","sky", "-study.recallDelay","off"]
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        app.launch()
        let start = app.buttons["practice.start.review"]
        XCTAssertTrue(start.waitForExistence(timeout: 12))
        start.tap()
        let correct = app.buttons.matching(identifier: "practice.choice").matching(NSPredicate(format: "label CONTAINS %@", "适应")).firstMatch
        XCTAssertTrue(correct.waitForExistence(timeout: 8))
        correct.press(forDuration: 0.85)
        let full = app.staticTexts["practice.fullGloss"].firstMatch
        XCTAssertTrue(full.waitForExistence(timeout: 6))
        XCTAssertFalse(full.label.contains("adapt"))
        XCTAssertTrue(full.label.contains("改编"))
        capture(app, name: "full-gloss")
        app.buttons["practice.closeGloss"].tap()
        XCTAssertTrue(full.waitForNonExistence(timeout: 6))
        XCTAssertTrue(correct.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertFalse(app.buttons["practice.advance"].exists)
        correct.tap()
        XCTAssertTrue(app.staticTexts["adopt"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["practice.advance"].exists)
        capture(app, name: "auto-turn")
        app.buttons["返回今天"].tap()
        app.tabBars.buttons["今天"].tap()
        let summary = app.buttons["today.summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 8))
        summary.tap()
        capture(app, name: "today-summary")
        app.tabBars.buttons["进度"].tap()
        let dashboard = app.buttons["progress.dashboard"]
        XCTAssertTrue(dashboard.waitForExistence(timeout: 6))
        dashboard.tap()
        XCTAssertTrue(app.navigationBars["学习数据中心"].waitForExistence(timeout: 6))
        capture(app, name: "data-center")
        let analysis = app.buttons["analysis.open"].firstMatch
        XCTAssertTrue(analysis.waitForExistence(timeout: 6))
        analysis.tap()
        let word = app.buttons["analysis.word"].firstMatch
        XCTAssertTrue(word.waitForExistence(timeout: 8))
        word.tap()
        XCTAssertTrue(app.staticTexts["analysis.now"].firstMatch.waitForExistence(timeout: 6))
        capture(app, name: "ability-detail")
    }

    @MainActor
    func testTargetedRecallIsIndependent() throws {
        continueAfterFailure = false
        let fixture = Fixture(words: [Word(text: "adapt", meaning: "适应")], progress: [:])
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(zh-Hans)", "-AppleLocale","zh_CN"]
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        app.launch()
        let tab = app.tabBars.buttons["英语训练"]
        XCTAssertTrue(tab.waitForExistence(timeout: 12))
        tab.tap()
        let entry = app.buttons["training.targeted"]
        for _ in 0..<5 where !entry.isHittable { app.swipeUp() }
        XCTAssertTrue(entry.isHittable)
        entry.tap()
        let reverse = app.buttons["drill.逆向回忆"]
        XCTAssertTrue(reverse.waitForExistence(timeout: 6))
        capture(app, name: "targeted-menu")
        reverse.tap()
        let show = app.buttons["drill.show"]
        XCTAssertTrue(show.waitForExistence(timeout: 6))
        show.tap()
        XCTAssertTrue(app.buttons["drill.yes"].waitForExistence(timeout: 6))
        capture(app, name: "reverse-answer")
        app.buttons["drill.yes"].tap()
        XCTAssertTrue(app.staticTexts["仅计入本机专项训练"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testIvoryLongChoicesClearToolsAndBothContrastColumnsAlign() throws {
        continueAfterFailure = false
        let carton = Word(text: "carton", meaning: "n.（尤指装食品和液体的）硬纸盒；n. 纸板箱；n. 塑料箱",
                          example: "She opened a carton of milk.", phoneticUS: "/ˈkɑːtn/")
        let substantial = Word(text: "substantial", meaning: "adj. 可观的；adj. 显著的；adj. 重要的；adj. 真实的",
                               example: "They provided substantial discounts.", phoneticUS: "/səbˈstænʃl/")
        let suites = [
            [carton, Word(text: "cartel", meaning: "n. 卡特尔（操纵价格或商品供应的企业集团）"),
             Word(text: "cartoon", meaning: "n. 卡通（片）；n. 动画片；n. 漫画；n. 连环漫画"),
             Word(text: "carbon", meaning: "n. 碳；n. 复写纸；n. 【物】碳")],
            [substantial, Word(text: "subsidiary", meaning: "adj. 次要的；adj. 附属的；n. 子公司；n. 【财】子公司"),
             Word(text: "prove", meaning: "v. 证实"), Word(text: "subtraction", meaning: "n. 去除；n. 减法；n. 【数】减法")]
        ]
        for words in suites {
            let word = words[0]
            let app = XCUIApplication()
            app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                                    "-study.appearance", "ivory", "-study.recallDelay", "off"]
            let fixture = Fixture(words: words, progress: [word.id: Due()])
            app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
            app.launch()
            let start = app.buttons["practice.start.review"]
            XCTAssertTrue(start.waitForExistence(timeout: 12))
            start.tap()
            let choices = app.buttons.matching(identifier: "practice.choice")
            XCTAssertTrue(choices.firstMatch.waitForExistence(timeout: 8))
            let viewport = app.scrollViews.containing(.button, identifier: "practice.choice").firstMatch
            func assertFitsBeforeTapping() {
                assertAligned(choices)
                let hint = app.buttons["提示"]
                let sound = app.buttons["发音"]
                XCTAssertTrue(hint.isHittable && sound.isHittable)
                let top = min(hint.frame.minY, sound.frame.minY)
                for button in choices.allElementsBoundByIndex {
                    XCTAssertTrue(button.isHittable)
                    XCTAssertLessThanOrEqual(button.frame.maxY, viewport.frame.maxY + 1)
                    XCTAssertLessThanOrEqual(button.frame.maxY + 12, top)
                }
            }
            assertFitsBeforeTapping()
            if word.text == "carton" {
                XCTAssertTrue(choices.matching(NSPredicate(format: "label == %@", "n. 硬纸盒、纸板箱")).firstMatch.exists)
                capture(app, name: "ivory-carton")
            } else {
                let wrong = choices.matching(NSPredicate(format: "label CONTAINS %@", "次要的")).firstMatch
                XCTAssertTrue(wrong.isHittable)
                let beforeMiss = choices.allElementsBoundByIndex.map(\.frame)
                wrong.tap()
                let advance = app.buttons["practice.advance"]
                XCTAssertTrue(advance.waitForExistence(timeout: 8))
                assertAligned(choices, minimumHeight: 70)
                assertFrozenGrid(choices, before: beforeMiss)
                let target = app.staticTexts["contrast.target.title"].firstMatch
                let error = app.staticTexts["contrast.wrong.title"].firstMatch
                XCTAssertTrue(target.exists && error.exists)
                XCTAssertEqual(target.frame.minY, error.frame.minY, accuracy: 1)
                let a = app.staticTexts["contrast.target.gloss"].firstMatch
                let b = app.staticTexts["contrast.wrong.gloss"].firstMatch
                XCTAssertTrue(a.exists && b.exists)
                XCTAssertEqual(a.frame.minY, b.frame.minY, accuracy: 1)
                XCTAssertTrue(app.staticTexts["subsidiary"].firstMatch.exists)
                for button in choices.allElementsBoundByIndex {
                    XCTAssertLessThanOrEqual(button.frame.maxY, viewport.frame.maxY + 1)
                    XCTAssertFalse(button.isEnabled)
                }
                capture(app, name: "ivory-contrast")
                app.buttons["word.insight"].firstMatch.tap()
                let pin = app.buttons["pair.priority"].firstMatch
                XCTAssertTrue(pin.waitForExistence(timeout: 8))
                XCTAssertTrue(app.staticTexts["本题词卡例句"].firstMatch.waitForExistence(timeout: 5))
                XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "重要材料")).firstMatch.exists)
                capture(app, name: "comparison-details")
                pin.tap()
                XCTAssertTrue(pin.label.contains("已加入"))
                app.buttons["insight.done"].tap()
                XCTAssertTrue(advance.waitForExistence(timeout: 6))
                advance.tap()
                XCTAssertTrue(advance.waitForNonExistence(timeout: 6))
                assertFitsBeforeTapping()
                capture(app, name: "ivory-retry")
            }
            app.terminate()
        }
    }

    @MainActor
    func testReviewSkipsDuplicateSensesAndKeepsSpellingContrast() throws {
        continueAfterFailure = false
        let word = Word(text: "depiction", meaning: "n. 描写；描绘", phoneticUS: "/dɪˈpɪkʃn/")
        let fixture = Fixture(words: [word, Word(text: "description", meaning: "n. 描写；说明"),
                                      Word(text: "deception", meaning: "n. 欺骗"),
                                      Word(text: "adapt", meaning: "v. 适应"),
                                      Word(text: "return", meaning: "v. 归还")],
                              progress: [word.id: Due()])
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                                "-study.appearance", "sky", "-study.recallDelay", "off"]
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        app.launch()
        let start = app.buttons["practice.start.review"]
        XCTAssertTrue(start.waitForExistence(timeout: 12))
        start.tap()
        let choices = app.buttons.matching(identifier: "practice.choice")
        let wrong = choices.matching(NSPredicate(format: "label CONTAINS %@", "欺骗")).firstMatch
        XCTAssertTrue(wrong.waitForExistence(timeout: 8))
        XCTAssertEqual(choices.count, 4)
        XCTAssertEqual(choices.matching(NSPredicate(format: "label CONTAINS %@", "描写")).count, 1)
        capture(app, name: "sense-choices")
        wrong.tap()
        XCTAssertTrue(app.buttons["practice.advance"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["deception"].firstMatch.waitForExistence(timeout: 6))
        capture(app, name: "letter-contrast")
    }

    @MainActor
    func testLongReviewDefinitionsStayAboveFeedbackControls() throws {
        continueAfterFailure = false
        let target = Word(text: "fatal", meaning: "adj. 致命的；毁灭性的；灾难性的；造成严重后果的",
                          phoneticUS: "/ˈfeɪtl/", phoneticUK: "/ˈfeɪtl/")
        let fixture = Fixture(words: [target,
            Word(text: "fake", meaning: "n. 假货；赝品；假冒者；v. 假造"),
            Word(text: "stale", meaning: "adj. 不新鲜的；陈腐的"),
            Word(text: "metal", meaning: "n. 金属；【物】金属；v. 用金属包；用碎石修筑")
        ], progress: [target.id: Due()])
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                                "-study.appearance", "sky", "-study.recallDelay", "off"]
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        app.launch()
        let begin = app.buttons["practice.start.review"]
        XCTAssertTrue(begin.waitForExistence(timeout: 12))
        begin.tap()
        let choices = app.buttons.matching(identifier: "practice.choice")
        let correct = choices.matching(NSPredicate(format: "label CONTAINS %@", "致命的")).firstMatch
        XCTAssertTrue(correct.waitForExistence(timeout: 8))
        let viewport = app.scrollViews.containing(.button, identifier: "practice.choice").firstMatch
        if !correct.isHittable { viewport.swipeUp() }
        XCTAssertEqual(correct.label, "adj. 致命的、毁灭性的")
        let metal = choices.matching(NSPredicate(format: "label CONTAINS %@", "金属")).firstMatch
        XCTAssertEqual(metal.label, "n. 金属；v. 用金属包")
        assertAligned(choices)
        let initialChoice = correct.frame
        let head = app.staticTexts["fatal"].firstMatch
        let titleY = head.frame.minY
        capture(app, name: "review-before")
        correct.tap()
        let summary = app.staticTexts["answer.insight"].firstMatch
        let advance = app.buttons["practice.advance"]
        XCTAssertTrue(summary.waitForExistence(timeout: 8))
        XCTAssertTrue(advance.waitForExistence(timeout: 6))
        let details = app.buttons["word.insight"].firstMatch
        let star = app.buttons["word.star"].firstMatch
        let guess = app.buttons["answer.guess"].firstMatch
        func checkBoundaries() {
            XCTAssertLessThanOrEqual(viewport.frame.maxY, summary.frame.minY + 1)
            XCTAssertTrue(guess.isHittable)
            XCTAssertLessThanOrEqual(summary.frame.maxX, guess.frame.minX + 1)
            XCTAssertLessThanOrEqual(details.frame.maxX, star.frame.minX + 1)
            XCTAssertLessThanOrEqual(star.frame.maxX, advance.frame.minX + 1)
            for action in [details, star, advance] {
                XCTAssertTrue(action.isHittable)
                XCTAssertLessThanOrEqual(max(summary.frame.maxY, guess.frame.maxY), action.frame.minY + 1)
                XCTAssertEqual(action.frame.midY, advance.frame.midY, accuracy: 2)
            }
        }
        checkBoundaries()
        assertAligned(choices)
        XCTAssertEqual(head.frame.minY, titleY, accuracy: 1)
        XCTAssertEqual(correct.frame.minY, initialChoice.minY, accuracy: 1)
        XCTAssertEqual(correct.frame.height, initialChoice.height, accuracy: 1)
        capture(app, name: "review-footer")
        let originalTop = summary.frame.minY
        let more = app.buttons["memory.more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 6))
        if !more.isHittable { viewport.swipeUp() }
        more.tap()
        XCTAssertTrue(app.staticTexts["memory.line"].firstMatch.waitForExistence(timeout: 5))
        viewport.swipeUp()
        checkBoundaries()
        XCTAssertEqual(summary.frame.minY, originalTop, accuracy: 1)
        capture(app, name: "review-footer-scrolled")
        advance.tap()
        XCTAssertTrue(app.textFields["输入英文单词"].waitForExistence(timeout: 8))
    }

    @MainActor
    func testOverflowingDefinitionsActuallyScrollAboveAStationaryFooter() throws {
        continueAfterFailure = false
        let word = Word(text: "sustainable",
                        meaning: "adj. 能够在不耗尽自然资源的前提下长期维持下去的；在现有条件和可用预算范围内可以长期持续运作的",
                        phoneticUS: "/səˈsteɪnəbl/", phoneticUK: "/səˈsteɪnəbl/")
        let fixture = Fixture(words: [word, Word(text: "renewable", meaning: "adj. 可再生的"),
                                      Word(text: "limited", meaning: "adj. 有限的"),
                                      Word(text: "fragile", meaning: "adj. 易碎的")], progress: [word.id: Due()])
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                                "-study.appearance", "sky", "-study.recallDelay", "off"]
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        app.launch()
        let start = app.buttons["practice.start.review"]
        XCTAssertTrue(start.waitForExistence(timeout: 12))
        start.tap()
        let choices = app.buttons.matching(identifier: "practice.choice")
        let correct = choices.matching(NSPredicate(format: "label CONTAINS %@", "自然资源")).firstMatch
        XCTAssertTrue(correct.waitForExistence(timeout: 8))
        let viewport = app.scrollViews.containing(.button, identifier: "practice.choice").firstMatch
        if !correct.isHittable { viewport.swipeUp() }
        correct.tap()
        let advance = app.buttons["practice.advance"]
        let summary = app.staticTexts["answer.insight"].firstMatch
        XCTAssertTrue(advance.waitForExistence(timeout: 8))
        XCTAssertTrue(summary.waitForExistence(timeout: 8))
        assertAligned(choices)
        let footerTop = summary.frame.minY
        let bottom = choices.allElementsBoundByIndex.map { $0.frame.maxY }.max() ?? 0
        XCTAssertLessThanOrEqual(viewport.frame.maxY, footerTop + 1)
        capture(app, name: "overflow-top")
        viewport.swipeUp()
        XCTAssertLessThan(choices.allElementsBoundByIndex.map { $0.frame.maxY }.max() ?? 0, bottom - 5)
        XCTAssertEqual(summary.frame.minY, footerTop, accuracy: 1)
        XCTAssertLessThanOrEqual(viewport.frame.maxY, footerTop + 1)
        XCTAssertTrue(advance.isHittable)
        capture(app, name: "overflow-bottom")
    }

    @MainActor
    func testIndependentVoiceControlsAndContextTraining() throws {
        continueAfterFailure = false
        let target = Word(text: "adapt", meaning: "v. 适应", example: "People adapt to change.")
        let fixture = Fixture(words: [target], progress: [target.id: Due()])
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                                "-study.appearance", "sky", "-study.recallDelay", "off"]
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["设置"].waitForExistence(timeout: 12))
        app.tabBars.buttons["设置"].tap()
        let options = app.buttons["settings.experience"]
        XCTAssertTrue(options.waitForExistence(timeout: 8))
        options.tap()
        let picker = app.segmentedControls["practice.accent"]
        XCTAssertTrue(picker.waitForExistence(timeout: 8))
        picker.buttons["英音"].tap()
        XCTAssertTrue(picker.buttons["英音"].isSelected)
        let automatic = app.switches["practice.autoVoice"]
        let manual = app.switches["practice.manualVoice"]
        XCTAssertTrue(automatic.waitForExistence(timeout: 5))
        automatic.switches.firstMatch.exists ? automatic.switches.firstMatch.tap() : automatic.tap()
        let disabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "0"), object: automatic)
        XCTAssertEqual(XCTWaiter.wait(for: [disabled], timeout: 5), .completed)
        XCTAssertEqual(automatic.value as? String, "0")
        XCTAssertEqual(manual.value as? String, "1")
        XCTAssertTrue(app.switches["practice.adaptive"].exists)
        XCTAssertTrue(app.switches["practice.haptics"].exists)
        capture(app, name: "experience-settings")
        picker.buttons["美音"].tap()
        app.tabBars.buttons["今天"].tap()
        let review = app.buttons["practice.start.review"]
        XCTAssertTrue(review.waitForExistence(timeout: 8))
        review.tap()
        XCTAssertTrue(app.buttons["发音"].waitForExistence(timeout: 6))
        let choice = app.buttons.matching(identifier: "practice.choice")
            .matching(NSPredicate(format: "label CONTAINS %@", "适应")).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 6))
        choice.tap()
        let expand = app.buttons["memory.more"].firstMatch
        XCTAssertTrue(expand.waitForExistence(timeout: 6))
        let viewport = app.scrollViews.containing(.button, identifier: "practice.choice").firstMatch
        if !expand.isHittable { viewport.swipeUp() }
        expand.tap()
        XCTAssertTrue(app.staticTexts["memory.line"].firstMatch.waitForExistence(timeout: 6))
        viewport.swipeUp()
        capture(app, name: "cue-expanded")
        app.buttons["返回今天"].tap()
        app.tabBars.buttons["英语训练"].tap()
        let training = app.buttons["training.context"]
        for _ in 0..<5 {
            if training.exists && training.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(training.isHittable)
        training.tap()
        let sentence = app.staticTexts["sense.sentence"].firstMatch
        XCTAssertTrue(sentence.waitForExistence(timeout: 8))
        let prompt = sentence.label
        let choices = app.buttons.matching(identifier: "sense.choice")
        XCTAssertEqual(choices.count, 4)
        XCTAssertFalse(app.buttons["sense.next"].exists)
        capture(app, name: "context-question")
        choices.firstMatch.tap()
        let next = app.buttons["sense.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["sense.solution"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(choices.firstMatch.isEnabled)
        capture(app, name: "context-solution")
        next.tap()
        XCTAssertTrue(sentence.waitForExistence(timeout: 6))
        XCTAssertNotEqual(sentence.label, prompt)
        XCTAssertFalse(next.exists)
        XCTAssertEqual(choices.count, 4)
    }

    @MainActor
    func testSettingsResumeAndImmediateTurnsKeepLearningAndReviewInteractive() throws {
        continueAfterFailure = false
        let first = Word(text: "voyage", meaning: "航行")
        let second = Word(text: "forest", meaning: "森林")
        let due = Word(text: "adapt", meaning: "适应")
        let next = Word(text: "adopt", meaning: "采用")
        let fixture = Fixture(words: [first, second, due, next], progress: [due.id: Due(), next.id: Due()])
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages","(zh-Hans)", "-AppleLocale","zh_CN",
                                "-study.recallDelay","off",
                                "-study.autoNext","YES","-study.holdSeconds","0","-study.motionLevel","2"]
        // The argument domain takes precedence over AppStorage. Leave the theme
        // writable so changing it in the sheet exercises the real preference.
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        app.launch()
        let choices = app.buttons.matching(identifier: "practice.choice")
        let advance = app.buttons["practice.advance"]
        func button(_ label: String) -> XCUIElement {
            choices.matching(NSPredicate(format: "label == %@", label)).firstMatch
        }
        func settings(_ theme: String) {
            let before = choices.allElementsBoundByIndex.map(\.label)
            app.buttons["practice.settings"].tap()
            let picker = app.segmentedControls["practice.theme"]
            XCTAssertTrue(picker.waitForExistence(timeout: 6))
            picker.buttons[theme].tap()
            XCTAssertTrue(picker.buttons[theme].wait(for: \.isSelected, toEqual: true, timeout: 5))
            let voice = app.switches["practice.voice"].firstMatch
            XCTAssertTrue(voice.waitForExistence(timeout: 6))
            if voice.switches.firstMatch.exists { voice.switches.firstMatch.tap() } else { voice.tap() }
            app.buttons["practice.settings.done"].tap()
            XCTAssertTrue(picker.waitForNonExistence(timeout: 6))
            XCTAssertTrue(choices.firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 6))
            XCTAssertEqual(before, choices.allElementsBoundByIndex.map(\.label))
        }
        for (mode, answer, cue, right) in [
            ("learning", first.text, second.meaning, second.text),
            ("review", due.meaning, next.text, next.meaning)
        ] {
            let start = app.buttons["practice.start." + mode]
            XCTAssertTrue(start.waitForExistence(timeout: 12))
            start.tap()
            XCTAssertTrue(button(answer).waitForExistence(timeout: 8))
            settings("暖象牙")
            button(answer).tap()
            XCTAssertTrue(app.staticTexts[cue].firstMatch.waitForExistence(timeout: 8))
            XCTAssertTrue(button(right).isHittable)
            XCTAssertFalse(advance.exists)
            let initial = button(right).frame.size
            let wrong = choices.matching(NSPredicate(format: "label != %@", right)).firstMatch
            wrong.tap()
            XCTAssertTrue(advance.waitForExistence(timeout: 8))
            XCTAssertEqual(advance.label, "重新作答")
            XCTAssertEqual(initial.height, button(right).frame.height, accuracy: 1)
            XCTAssertEqual(initial.width, button(right).frame.width, accuracy: 1)
            capture(app, name: "stable-miss-" + mode)
            advance.tap()
            XCTAssertTrue(advance.waitForNonExistence(timeout: 6))
            XCTAssertEqual(initial.height, button(right).frame.height, accuracy: 1)
            settings("晴空蓝")
            XCTAssertEqual(app.staticTexts["practice.stage"].firstMatch.label, "订正")
            capture(app, name: "stable-retry-" + mode)
            button(right).tap()
            XCTAssertTrue(app.staticTexts["practice.stage"].firstMatch.wait(for: \.label, toEqual: "回练", timeout: 8))
            XCTAssertTrue(button(right).isHittable)
            button(right).tap()
            XCTAssertTrue(button(right).waitForNonExistence(timeout: 8))
            app.buttons["返回今天"].tap()
        }
    }

    @MainActor
    func testCorrectAnswerAdvancesOnePageInLearningAndReview() throws {
        continueAfterFailure = false
        let first = Word(text: "voyage", meaning: "航行", example: "They began a voyage together.")
        let second = Word(text: "forest", meaning: "森林")
        let due = Word(text: "adapt", meaning: "适应")
        let next = Word(text: "adopt", meaning: "采用")
        let fixture = Fixture(words: [first, second, due, next], progress: [due.id: Due(), next.id: Due()])
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                                "-study.appearance", "sky", "-study.recallDelay", "off", "-study.autoNext", "NO"]
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        app.launch()
        for (mode, answer, newCue, newAnswer) in [
            ("learning", first.text, second.meaning, second.text),
            ("review", due.meaning, next.text, next.meaning)
        ] {
            let begin = app.buttons["practice.start." + mode]
            XCTAssertTrue(begin.waitForExistence(timeout: 12))
            begin.tap()
            let choices = app.buttons.matching(identifier: "practice.choice")
            let correct = choices.matching(NSPredicate(format: "label == %@", answer)).firstMatch
            XCTAssertTrue(correct.waitForExistence(timeout: 8))
            correct.tap()
            let advance = app.buttons["practice.advance"]
            XCTAssertTrue(advance.waitForExistence(timeout: 8))
            XCTAssertEqual(advance.label, "下一题")
            XCTAssertFalse(app.staticTexts[newCue].exists)
            if mode == "review" {
                app.scrollViews.containing(.button, identifier: "practice.choice").firstMatch.swipeLeft()
            } else {
                advance.tap()
            }
            XCTAssertTrue(app.staticTexts[newCue].waitForExistence(timeout: 8))
            XCTAssertFalse(advance.exists)
            XCTAssertEqual(choices.count, 4)
            let available = choices.matching(NSPredicate(format: "label == %@", newAnswer)).firstMatch
            XCTAssertTrue(available.isHittable)
            available.tap()
            XCTAssertTrue(advance.waitForExistence(timeout: 6))
            XCTAssertEqual(advance.label, "下一题")
            if mode == "review" {
                advance.tap()
                XCTAssertTrue(app.textFields["输入英文单词"].waitForExistence(timeout: 8))
            }
            app.buttons["返回今天"].tap()
        }
    }

    @MainActor
    func testAnswerAnimationFlowAndRecallDelay() throws {
        continueAfterFailure = false
        let due = Word(text: "adapt", meaning: "适应")
        let fixture = Fixture(words: [Word(text: "affect", meaning: "影响"), Word(text: "effect", meaning: "结果"),
                                      due, Word(text: "adopt", meaning: "采用")], progress: [due.id: Due()])
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-study.appearance", "sky",
                                "-study.recallDelay", "tap", "-study.autoNext", "NO"]
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        app.launch()
        let tip = app.staticTexts["memory.tip"].firstMatch
        for (mode, answer) in [("learning", "effect"), ("review", "采用")] {
            let begin = app.buttons["practice.start." + mode]
            XCTAssertTrue(begin.waitForExistence(timeout: 12))
            begin.tap()
            let choices = app.buttons.matching(identifier: "practice.choice")
            let reveal = app.buttons["review.reveal"]
            if mode == "review" {
                XCTAssertTrue(reveal.waitForExistence(timeout: 8))
                XCTAssertEqual(choices.count, 0)
                capture(app, name: "insight-delay")
                reveal.tap()
            }
            let wrong = choices.matching(NSPredicate(format: "label == %@", answer)).firstMatch
            XCTAssertTrue(wrong.waitForExistence(timeout: 8))
            XCTAssertFalse(tip.exists)
            wrong.tap()
            XCTAssertTrue(tip.waitForExistence(timeout: 8))
            let listen = app.buttons["pair.listen"].firstMatch
            XCTAssertTrue(listen.waitForExistence(timeout: 6))
            if mode == "review" {
                capture(app, name: "insight-detail")
                let viewport = app.scrollViews.containing(.button, identifier: "practice.choice").firstMatch
                viewport.swipeLeft()
                XCTAssertEqual(app.buttons["practice.advance"].label, "重新作答")
                viewport.swipeUp()
                // The expanded drawer replaces the choice grid and keeps retry in reach.
                XCTAssertTrue(choices.firstMatch.waitForNonExistence(timeout: 8))
                XCTAssertTrue(app.buttons["contrast.expand"].firstMatch.exists)
                XCTAssertTrue(app.buttons["practice.advance"].wait(for: \.isHittable, toEqual: true, timeout: 6))
            }
            app.buttons["practice.advance"].tap()
            XCTAssertTrue(tip.waitForNonExistence(timeout: 5))
            XCTAssertFalse(reveal.exists)
            XCTAssertEqual(choices.count, 4)
            if mode == "learning" {
                // The correction has the same prompt ID. A second miss must present a fresh panel.
                XCTAssertTrue(wrong.waitForExistence(timeout: 6))
                wrong.tap()
                XCTAssertTrue(tip.waitForExistence(timeout: 8))
                let retry = app.buttons["practice.advance"]
                XCTAssertTrue(retry.waitForExistence(timeout: 6))
                XCTAssertEqual(retry.label, "重新作答")
                retry.tap()
                XCTAssertTrue(tip.waitForNonExistence(timeout: 6))
                XCTAssertEqual(choices.count, 4)
            } else {
                let right = choices.matching(NSPredicate(format: "label == %@", due.meaning)).firstMatch
                XCTAssertTrue(right.wait(for: \.isHittable, toEqual: true, timeout: 6))
                right.tap()
                XCTAssertTrue(app.staticTexts["answer.insight"].firstMatch.waitForExistence(timeout: 8))
            }
            app.buttons["返回今天"].tap()
        }
    }

    @MainActor
    func testLearningMistakeAndConfusionDrill() throws {
        continueAfterFailure = false
        let fixture = Fixture(words: [Word(text: "affect", meaning: "影响"), Word(text: "effect", meaning: "结果"),
                                      Word(text: "adapt", meaning: "适应"), Word(text: "adopt", meaning: "采用")],
                              progress: [:])
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-study.appearance", "sky"]
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        app.launch()
        let start = app.buttons["practice.start.learning"]
        XCTAssertTrue(start.waitForExistence(timeout: 12))
        start.tap()
        let wrong = app.buttons.matching(identifier: "practice.choice")
            .matching(NSPredicate(format: "label == %@", "effect")).firstMatch
        let tip = app.staticTexts["memory.tip"].firstMatch
        XCTAssertTrue(wrong.waitForExistence(timeout: 6))
        XCTAssertFalse(tip.exists)
        wrong.tap()
        XCTAssertTrue(tip.waitForExistence(timeout: 6))
        XCTAssertTrue(tip.label.contains("affect") && tip.label.contains("effect"))
        let advance = app.buttons["practice.advance"]
        XCTAssertEqual(advance.label, "重新作答")
        capture(app, name: "cue-learning")
        advance.tap()
        XCTAssertTrue(tip.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["practice.stage"].label, "订正")
        app.buttons["返回今天"].tap()
        app.tabBars.buttons["英语训练"].tap()
        let entry = app.buttons["training.confusion"]
        for _ in 0..<5 {
            if entry.exists && entry.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        entry.tap()
        let begin = app.buttons["confusion.start"]
        XCTAssertTrue(begin.waitForExistence(timeout: 6))
        XCTAssertEqual(app.buttons.matching(identifier: "confusion.pair").count, 1)
        capture(app, name: "cue-book")
        begin.tap()
        let choices = app.buttons.matching(identifier: "confusion.choice")
        XCTAssertTrue(choices.firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(choices.count, 2)
        XCTAssertFalse(tip.exists)
        choices.matching(NSPredicate(format: "label BEGINSWITH %@", "affect")).firstMatch.tap()
        XCTAssertTrue(tip.waitForExistence(timeout: 6))
        capture(app, name: "cue-drill")
        let finish = app.buttons["confusion.advance"]
        if !finish.isHittable { app.swipeUp() }
        finish.tap()
        XCTAssertTrue(app.buttons["再练一轮"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testLongReviewChoicesAndCorrectionThroughSettlement() throws {
        continueAfterFailure = false
        let target = Word(text: "notice", meaning: "n. 通知；告示；提醒人们留意某件事的文字。\nv. 察觉；注意到原先没有看见的细节。")
        let wrong = Word(text: "steady", meaning: "平稳的")
        let fixture = Fixture(words: [target, wrong, Word(text: "brief", meaning: "简短的"),
                                      Word(text: "settle", meaning: "解决；安顿下来")],
                              progress: [target.id: Due()])
        let app = XCUIApplication()
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        app.launch()
        let start = app.buttons["practice.start.review"]
        XCTAssertTrue(start.waitForExistence(timeout: 12))
        start.tap()
        let choices = app.buttons.matching(identifier: "practice.choice")
        func choice(startingWith prefix: String) -> XCUIElement {
            choices.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
        }
        let correct = choice(startingWith: "n. 通知")
        let incorrect = choice(startingWith: wrong.meaning)
        XCTAssertTrue(incorrect.waitForExistence(timeout: 8))
        capture(app, name: "review-choice")
        let scroll = app.scrollViews.containing(.button, identifier: "practice.choice").firstMatch
        scroll.swipeUp()
        assertAligned(choices)
        incorrect.tap()
        let tip = app.staticTexts["memory.tip"].firstMatch
        XCTAssertTrue(tip.waitForExistence(timeout: 6))
        // Read all four accessibility frames on the same settled layout.
        // XCTest queries each button separately during an active transition.
        assertAligned(choices, minimumHeight: 70)
        capture(app, name: "cue-review")
        let advance = app.buttons["practice.advance"]
        func advanceFrom(_ label: String) {
            XCTAssertTrue(advance.waitForExistence(timeout: 5))
            XCTAssertEqual(advance.label, label)
            XCTAssertTrue(advance.isHittable)
            advance.tap()
        }
        advanceFrom("重新作答")
        XCTAssertTrue(tip.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["practice.stage"].label, "订正")
        correct.tap()
        XCTAssertTrue(app.staticTexts["answer.insight"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["answer.insight"].label.contains("独立答对"))
        capture(app, name: "corrected")
        // Reopen the same saved round on the explanation side.
        app.buttons["返回今天"].tap()
        start.tap()
        advanceFrom("下一题")
        // This is the repeat of the missed word at the end of the meaning pass.
        XCTAssertTrue(correct.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["practice.stage"].label, "回练")
        scroll.swipeUp()
        correct.tap()
        advanceFrom("下一题")
        let field = app.textFields["输入英文单词"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["notice"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "n. 通知")).firstMatch.exists)
        capture(app, name: "review-spelling")
        typeAnswer("notice\n", in: field, app: app)
        advanceFrom("结算本组")
        XCTAssertTrue(app.staticTexts["复习完成"].waitForExistence(timeout: 5))
        capture(app, name: "review-result")
        let open = app.buttons["recall.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        open.tap()
        let reveal = app.buttons["recall.reveal"]
        XCTAssertTrue(reveal.waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["recall.meaning"].exists)
        XCTAssertFalse(tip.exists)
        reveal.tap()
        let again = app.buttons["recall.again"]
        XCTAssertTrue(again.waitForExistence(timeout: 5))
        XCTAssertTrue(tip.waitForExistence(timeout: 5))
        capture(app, name: "recall-card")
        if !again.isHittable { app.swipeUp() }
        again.tap()
        let repeatMarked = app.buttons["recall.repeat"]
        XCTAssertTrue(repeatMarked.waitForExistence(timeout: 5))
        repeatMarked.tap()
        XCTAssertTrue(reveal.waitForExistence(timeout: 5))
        reveal.tap()
        let gotIt = app.buttons["recall.gotIt"]
        XCTAssertTrue(gotIt.waitForExistence(timeout: 5))
        if !gotIt.isHittable { app.swipeUp() }
        gotIt.tap()
        XCTAssertTrue(app.staticTexts["recall.finished"].waitForExistence(timeout: 5))
        XCTAssertFalse(repeatMarked.exists)
        app.buttons["recall.restart"].tap()
        let modes = app.segmentedControls["recall.style"]
        XCTAssertTrue(modes.waitForExistence(timeout: 5))
        modes.buttons["听写"].tap()
        XCTAssertTrue(app.buttons["recall.listen"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["recall.word"].exists)
        XCTAssertFalse(app.staticTexts["recall.meaning"].exists)
        modes.buttons["拼写"].tap()
        let input = app.textFields["recall.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        typeAnswer("notise\n", in: input, app: app)
        XCTAssertTrue(app.staticTexts["recall.wrong"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["recall.correction"].label, "第 5 位应把「s」换成「c」")
        capture(app, name: "recall-spelling")
        let advanceCard = app.buttons["recall.advance"]
        if !advanceCard.isHittable { app.swipeUp() }
        advanceCard.tap()
        XCTAssertTrue(repeatMarked.waitForExistence(timeout: 5))
        repeatMarked.tap()
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["recall.check"].isEnabled)
        app.buttons["recall.close"].tap()
        XCTAssertTrue(app.staticTexts["复习完成"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testWordNotebookAndAnalysis() throws {
        continueAfterFailure = false
        let target = Word(text: "adapt", meaning: "适应", example: "People adapt to change.")
        let fixture = Fixture(words: [target], progress: [:])
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        app.launch()
        let start = app.buttons["practice.start.learning"]
        XCTAssertTrue(start.waitForExistence(timeout: 12))
        start.tap()
        let choice = app.buttons.matching(identifier: "practice.choice")
            .matching(NSPredicate(format: "label == %@", target.text)).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 8))
        choice.tap()
        let lens = app.buttons["word.insight"].firstMatch
        XCTAssertTrue(lens.waitForExistence(timeout: 6))
        lens.tap()
        let note = app.buttons["word.note"].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        app.buttons["word.slow"].firstMatch.tap()
        let star = app.buttons["insight.star"]
        XCTAssertTrue(star.waitForExistence(timeout: 6))
        star.tap()
        capture(app, name: "insight-main")
        XCTAssertEqual(star.label, "移出重点词本")
        note.tap()
        let input = app.descendants(matching: .any).matching(identifier: "note.input").firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 8))
        input.tap()
        input.typeText("adapt to change")
        app.buttons["note.save"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["word.savedNote"].firstMatch.waitForExistence(timeout: 8))
        let grammar = app.buttons["word.grammar"].firstMatch
        if !grammar.isHittable { app.swipeUp() }
        grammar.tap()
        let done = app.buttons["grammar.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        capture(app, name: "insight-grammar")
        done.tap()
        app.swipeUp()
        capture(app, name: "insight-terms")
        app.swipeUp()
        capture(app, name: "insight-branches")
        app.buttons["insight.done"].tap()
        app.buttons["返回今天"].tap()
        app.tabBars.buttons["词库"].tap()
        app.buttons["library.focus"].tap()
        let quick = app.buttons["focus.recall"]
        let opened = quick.waitForExistence(timeout: 8)
        capture(app, name: "insight-focus")
        XCTAssertTrue(opened)
        quick.tap()
        XCTAssertTrue(app.buttons["recall.reveal"].waitForExistence(timeout: 6))
    }

    @MainActor
    func testNewWordSentenceMeaningAndListeningReachSettlement() throws {
        continueAfterFailure = false
        let target = Word(text: "voyage", meaning: "航行", example: "They began a voyage together.")
        let fixture = Fixture(words: [target], progress: [:])
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-study.appearance", "sky"]
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        app.launch()
        let start = app.buttons["practice.start.learning"]
        XCTAssertTrue(start.waitForExistence(timeout: 12))
        start.tap()
        let stages = [("根据释义选择单词", target.text), ("根据例句选择释义", target.meaning),
                      ("听发音，选择单词", target.text)]
        for (index, stage) in stages.enumerated() {
            let (instruction, answer) = stage
            XCTAssertTrue(app.staticTexts[instruction].waitForExistence(timeout: 5))
            XCTAssertEqual(app.staticTexts["practice.stage"].label, "第 \(index + 1)/3 轮")
            let choice = app.buttons.matching(identifier: "practice.choice")
                .matching(NSPredicate(format: "label BEGINSWITH %@", answer)).firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 5))
            choice.tap()
            let advance = app.buttons["practice.advance"]
            XCTAssertTrue(advance.waitForExistence(timeout: 5))
            let audio = app.buttons["word.sentenceAudio"]
            XCTAssertTrue(audio.waitForExistence(timeout: 5))
            XCTAssertEqual(audio.label, "朗读例句")
            if index == 1 { capture(app, name: "sentence-correct") }
            if index == 0 {
                audio.tap()
                let guess = app.buttons["answer.guess"]
                XCTAssertTrue(guess.waitForExistence(timeout: 5))
                guess.tap()
            }
            advance.tap()
        }
        XCTAssertTrue(app.staticTexts["新学完成"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["recall.open"].exists)
        let weak = app.buttons["report.recall"]
        XCTAssertTrue(weak.waitForExistence(timeout: 6))
        capture(app, name: "insight-report")
        if !weak.isHittable { app.swipeUp() }
        weak.tap()
        XCTAssertTrue(app.buttons["recall.reveal"].waitForExistence(timeout: 6))
        app.buttons["recall.close"].tap()
    }

    @MainActor
    func testPauseRestoresSpellingDraftAndFeedbackButClearsTheCorrection() throws {
        continueAfterFailure = false
        let word = Word(text: "notice", meaning: "注意到")
        let fixture = Fixture(words: [word], progress: [:])
        let app = XCUIApplication()
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        app.launch()
        let start = app.buttons["practice.start.spelling"]
        let field = app.textFields["输入英文单词"]
        func open() {
            XCTAssertTrue(start.waitForExistence(timeout: 8))
            start.tap()
            XCTAssertTrue(field.waitForExistence(timeout: 5))
        }
        func reopen() {
            app.buttons["返回今天"].tap()
            open()
        }
        open()
        typeAnswer("not", in: field, app: app)
        reopen()
        XCTAssertEqual(field.value as? String, "not")
        typeAnswer("x\n", in: field, app: app)
        let advance = app.buttons["practice.advance"]
        XCTAssertTrue(advance.waitForExistence(timeout: 5))
        reopen()
        XCTAssertEqual(field.value as? String, "notx")
        XCTAssertFalse(field.isEnabled)
        XCTAssertEqual(advance.label, "重新作答")
        XCTAssertEqual(app.staticTexts["practice.correction"].label, "从第 4 位开始核对拼写")
        capture(app, name: "spelling-correction")
        advance.tap()
        XCTAssertFalse(app.staticTexts["practice.correction"].exists)
        XCTAssertTrue(field.isEnabled)
        XCTAssertFalse(app.buttons["确认拼写"].isEnabled)
        XCTAssertNotEqual(field.value as? String, "notx")
        typeAnswer("notice\n", in: field, app: app)
        XCTAssertTrue(advance.waitForExistence(timeout: 5))
        advance.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["确认拼写"].isEnabled)
    }

    @MainActor
    func testLearningAndReviewHaveIndependentDistractorControls() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        let fixture = Fixture(words: [Word(text: "voyage", meaning: "航行")], progress: [:])
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        app.launch()
        app.tabBars.buttons["设置"].tap()
        let learning = app.segmentedControls["settings.distractors.learning"]
        let review = app.segmentedControls["settings.distractors.review"]
        XCTAssertTrue(learning.waitForExistence(timeout: 8))
        XCTAssertTrue(review.waitForExistence(timeout: 8))
        XCTAssertTrue(learning.buttons["易混词"].isSelected)
        XCTAssertTrue(review.buttons["易混词"].isSelected)
        review.buttons["随机词"].tap()
        XCTAssertTrue(review.buttons["随机词"].isSelected)
        XCTAssertTrue(learning.buttons["易混词"].isSelected)
        capture(app, name: "distractor-settings")
        learning.buttons["随机词"].tap()
        review.buttons["易混词"].tap()
        XCTAssertTrue(learning.buttons["随机词"].isSelected)
        XCTAssertTrue(review.buttons["易混词"].isSelected)
    }

    @MainActor
    func testMissingImageFallsBackAndSettingsAllowSilentThreeStageStudy() throws {
        let word = Word(text: "voyage", meaning: "航行", example: "They began a voyage together.",
                        imageURL: "http://127.0.0.1:1/image.jpg")
        let app = XCUIApplication()
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(
            Fixture(words: [word], progress: [:])), as: UTF8.self)
        app.launch()
        let start = app.buttons["practice.start.learning"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        XCTAssertTrue(app.staticTexts["看图选词"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["航行"].waitForExistence(timeout: 8))
        app.buttons["返回今天"].tap()
        app.tabBars.buttons["设置"].tap()
        for id in ["settings.pronunciation", "settings.pictures"] {
            let toggle = app.switches[id]
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
            XCTAssertEqual(toggle.value as? String, "0")
        }
        app.tabBars.buttons["今天"].tap()
        start.tap()
        for title in ["根据释义选择单词", "根据例句选择释义", "根据释义选择单词"] {
            XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["播放发音"].exists)
            let choice = app.buttons.matching(identifier: "practice.choice")
                .matching(NSPredicate(format: "label == %@", title == "根据例句选择释义" ? word.meaning : word.text)).firstMatch
            choice.tap()
            XCTAssertTrue(app.buttons["practice.advance"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["word.sentenceAudio"].exists)
            app.buttons["practice.advance"].tap()
        }
        XCTAssertTrue(app.staticTexts["新学完成"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testThemeSelectionPersistsAndStylesHomeAndPractice() throws {
        continueAfterFailure = false
        let drift = Word(text: "drift", meaning: "漂移", example: "Clouds drift across the sky.", exampleTranslation: "云在天空中漂移。")
        let gather = Word(text: "gather", meaning: "收集", example: "We gather shells.")
        let fold = Word(text: "fold", meaning: "折叠", example: "Fold the paper.")
        let borrow = Word(text: "borrow", meaning: "借入", example: "Can I borrow a pen?")
        let fixture = Fixture(words: [drift, gather, fold, borrow],
                              progress: [gather.id: Due(), fold.id: Due(), borrow.id: Due()])
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launchEnvironment["VOCABULARY_UI_TEST_PROGRESS"] = String(decoding: try JSONEncoder().encode(fixture), as: UTF8.self)
        app.launch()
        let device = XCUIDevice.shared
        let previous = device.appearance
        defer { device.appearance = previous }
        device.appearance = .light
        app.tabBars.buttons["进度"].tap()
        XCTAssertTrue(app.navigationBars["进度"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.segmentedControls["settings.theme"].exists)
        func choose(_ title: String) {
            app.tabBars.buttons["设置"].tap()
            let button = app.segmentedControls.buttons[title]
            XCTAssertTrue(button.waitForExistence(timeout: 6))
            button.tap()
            XCTAssertTrue(button.isSelected)
            app.tabBars.buttons["今天"].tap()
        }
        for (title, key) in [("晴空蓝", "sky"), ("暖象牙", "ivory")] {
            choose(title)
            let learn = app.buttons["practice.start.learning"]
            XCTAssertTrue(learn.waitForExistence(timeout: 6))
            capture(app, name: "today-" + key)
            learn.tap()
            let choices = app.buttons.matching(identifier: "practice.choice")
            if key == "sky" {
                let first = choices.matching(NSPredicate(format: "label == %@", "drift")).firstMatch
                XCTAssertTrue(first.waitForExistence(timeout: 6))
                first.tap()
                app.buttons["practice.advance"].tap()
            }
            XCTAssertTrue(app.staticTexts["Clouds drift across the sky."].waitForExistence(timeout: 6))
            XCTAssertTrue(choices.matching(NSPredicate(format: "label == %@", "漂移")).firstMatch.exists)
            assertAligned(choices)
            capture(app, name: "sentence-" + key)
            if key == "sky" {
                app.buttons["practice.settings"].tap()
                let selection = app.segmentedControls["practice.theme"]
                XCTAssertTrue(selection.waitForExistence(timeout: 6))
                XCTAssertTrue(selection.buttons["晴空蓝"].isSelected)
                capture(app, name: "appearance-sheet")
                app.buttons["practice.settings.done"].tap()
                XCTAssertTrue(selection.waitForNonExistence(timeout: 6))
                XCTAssertEqual(choices.count, 4)
            } else {
                choices.matching(NSPredicate(format: "label == %@", "漂移")).firstMatch.tap()
                XCTAssertTrue(app.staticTexts["answer.insight"].waitForExistence(timeout: 6))
                XCTAssertTrue(app.staticTexts["example.translation"].firstMatch.waitForExistence(timeout: 6))
                capture(app, name: "sentence-correct-ivory")
            }
            app.buttons["返回今天"].tap()
            app.buttons["practice.start.review"].tap()
            XCTAssertTrue(app.staticTexts["选择正确释义"].waitForExistence(timeout: 6))
            assertAligned(choices)
            capture(app, name: "review-" + key)
            let hint = app.buttons["提示"]
            let sound = app.buttons["发音"]
            XCTAssertTrue(hint.isHittable)
            XCTAssertTrue(sound.isHittable)
            XCTAssertEqual(hint.frame.width, 44, accuracy: 1)
            XCTAssertEqual(sound.frame.height, 44, accuracy: 1)
            app.buttons["返回今天"].tap()
        }
        app.terminate()
        app.launch()
        app.tabBars.buttons["设置"].tap()
        XCTAssertTrue(app.segmentedControls.buttons["暖象牙"].isSelected)
        app.terminate()
        device.appearance = .dark
        app.launchArguments.append("-previewDark")
        app.launch()
        for (title, key) in [("晴空蓝", "sky"), ("暖象牙", "ivory")] {
            choose(title)
            let review = app.buttons["practice.start.review"]
            XCTAssertTrue(review.waitForExistence(timeout: 6))
            capture(app, name: "dark-home-" + key)
            review.tap()
            XCTAssertTrue(app.buttons["发音"].waitForExistence(timeout: 6))
            capture(app, name: "dark-review-" + key)
            app.buttons["返回今天"].tap()
        }
        app.tabBars.buttons["设置"].tap()
        app.segmentedControls.buttons["默认"].tap()
    }

    @MainActor
    private func assertFrozenGrid(_ choices: XCUIElementQuery, before: [CGRect]) {
        XCTAssertEqual(before.count, 4)
        let now = choices.allElementsBoundByIndex
        XCTAssertEqual(now.count, before.count)
        for (item, rect) in zip(now, before) {
            XCTAssertFalse(item.isEnabled)
            XCTAssertEqual(item.frame.minX, rect.minX, accuracy: 1)
            XCTAssertEqual(item.frame.minY, rect.minY, accuracy: 1)
            XCTAssertEqual(item.frame.width, rect.width, accuracy: 1)
            XCTAssertEqual(item.frame.height, rect.height, accuracy: 1)
        }
    }

    @MainActor
    private func assertAligned(_ choices: XCUIElementQuery, minimumHeight: CGFloat = 88) {
        var frames: [CGRect] = []
        for button in choices.allElementsBoundByIndex {
            frames.append(button.frame)
        }
        frames.sort { lhs, rhs in
            if abs(lhs.minY - rhs.minY) < 1 { return lhs.minX < rhs.minX }
            return lhs.minY < rhs.minY
        }
        XCTAssertEqual(frames.count, 4)
        guard frames.count == 4 else { return }
        XCTAssertGreaterThanOrEqual(frames[0].height, minimumHeight)
        for frame in frames.dropFirst() {
            XCTAssertEqual(frame.width, frames[0].width, accuracy: 1)
            XCTAssertEqual(frame.height, frames[0].height, accuracy: 1)
        }
        XCTAssertEqual(frames[0].minY, frames[1].minY, accuracy: 1)
        XCTAssertEqual(frames[2].minY, frames[3].minY, accuracy: 1)
        XCTAssertEqual(frames[0].minX, frames[2].minX, accuracy: 1)
        XCTAssertEqual(frames[1].minX, frames[3].minX, accuracy: 1)
        XCTAssertLessThan(frames[0].maxX, frames[1].minX)
        XCTAssertLessThan(frames[0].maxY, frames[2].minY)
    }
}
