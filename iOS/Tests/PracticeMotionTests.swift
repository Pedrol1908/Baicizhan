import XCTest
@testable import VocabularyPractice

final class PracticeMotionTests: XCTestCase {
    func testSwipeThresholdAndDirection() {
        let short = CGSize(width: -35, height: 4)
        XCTAssertLessThan(ReviewSwipe.offset(for: short, reduced: false), 0)
        XCTAssertFalse(ReviewSwipe.accepts(short))
        XCTAssertFalse(ReviewSwipe.accepts(CGSize(width: -70, height: 0)))
        for drag in [CGSize(width: 150, height: 1), CGSize(width: -95, height: 90)] {
            XCTAssertFalse(ReviewSwipe.accepts(drag))
            XCTAssertEqual(ReviewSwipe.offset(for: drag, reduced: false), 0)
        }
        let long = CGSize(width: -300, height: 14)
        XCTAssertTrue(ReviewSwipe.accepts(long))
        XCTAssertEqual(ReviewSwipe.offset(for: long, reduced: true), 0)
        XCTAssertEqual(ReviewSwipe.offset(for: long, reduced: false), -96)
    }

    func testLongDragContinuesToTrackTheFingerWithoutMovingOffScreen() {
        var previous: CGFloat = 0
        for distance: CGFloat in [30, 71, 120, 170, 230, 300, 390, 650, 1000] {
            let offset = ReviewSwipe.offset(for: CGSize(width: -distance, height: 0), reduced: false)
            XCTAssertLessThan(offset, previous)
            XCTAssertGreaterThan(offset, -160)
            previous = offset
        }
    }

    @MainActor func testDrawerAndTurnTiming() {
        XCTAssertEqual(MistakePanelSlide.duration, 0.18, accuracy: 0.001)
        XCTAssertEqual(QuestionTurn(destination: UUID(), reduceMotion: false).duration, 0.14, accuracy: 0.001)
        XCTAssertEqual(QuestionTurn(destination: UUID(), reduceMotion: true).duration, 0.10, accuracy: 0.001)
    }

    func testHistoryExcludesCorrectionsOfThisQuestionAndUsesLatestPriorDay() throws {
        let now = Date(), today = Calendar.current.startOfDay(for: now)
        let card = VocabularyWord(text: "adapt", meaning: "适应")
        let current = UUID()
        func entry(_ date: Date, miss: String? = nil, prompt: UUID = UUID(), word: UUID? = nil) -> StudyMoment {
            StudyMoment(promptID: prompt, wordID: word ?? card.id, wordKey: card.key, when: date,
                        correct: miss == nil, hinted: false, first: true, mistaken: miss, ms: 700)
        }
        var data = StudyInsights()
        data.rounds[UUID()] = [entry(today.addingTimeInterval(-200), miss: "adept"),
                               entry(today.addingTimeInterval(-100))]
        data.rounds[UUID()] = [entry(today.addingTimeInterval(-20), miss: "adopt", word: UUID()),
                               entry(now, miss: "admit", prompt: current)]
        let result = try XCTUnwrap(PromptHistory.read(data, word: card, promptID: current, now: now))
        XCTAssertEqual(result.promptID, current)
        XCTAssertEqual(result.lastMistake, data.previousMistake(word: card.key, excluding: current)?.mistaken)
        XCTAssertEqual(result.lastMistake, "adopt")
        XCTAssertTrue(result.previouslyIndependent)
        data.rounds[UUID()] = [entry(today.addingTimeInterval(-50), miss: "adept")]
        let changed = try XCTUnwrap(PromptHistory.read(data, word: card, promptID: current, now: now))
        XCTAssertFalse(changed.previouslyIndependent)
    }

    func testHistoryLookupRefreshesCurrentGroupAndRebuildsOnRoundChange() async throws {
        let now = Date()
        let lookup = RoundHistoryLookup()
        let card = VocabularyWord(text: "adapt", meaning: "适应")
        let question = UUID()
        func miss(_ wrong: String, age: Double, prompt: UUID = UUID()) -> StudyMoment {
            StudyMoment(promptID: prompt, wordID: card.id, wordKey: card.key, when: now.addingTimeInterval(-age),
                        correct: false, hinted: false, first: true, mistaken: wrong, ms: 500)
        }
        var state = StudyState(words: [card])
        let id = try XCTUnwrap(state.start(.learning, now: now))
        var data = StudyInsights()
        data.rounds[UUID()] = [miss("adept", age: 80)]
        let old = await lookup.history(data, state: state, word: card, promptID: question, now: now)
        XCTAssertEqual(old?.lastMistake, "adept")
        data.rounds[id] = [miss("admit", age: 8), miss("adopt", age: 1, prompt: question)]
        let correction = await lookup.history(data, state: state, word: card, promptID: question, now: now)
        XCTAssertEqual(correction?.lastMistake, "admit")
        let next = await lookup.history(data, state: state, word: card, promptID: UUID(), now: now)
        XCTAssertEqual(next?.lastMistake, "adopt")
        var another = StudyState(words: [card])
        _ = try XCTUnwrap(another.start(.learning, now: now))
        let fresh = await lookup.history(StudyInsights(), state: another, word: card, promptID: question, now: now)
        XCTAssertNotNil(fresh)
        XCTAssertNil(fresh?.lastMistake)
    }

    func testWidgetSkipsForegroundAnswersAndPublishesOnExitOrSettlement() {
        var reads = 0
        func update(_ presented: Bool, _ active: Bool, _ foreground: Bool) -> PracticeWidgetUpdate {
            PracticeWidgetUpdate.select(inPractice: presented, roundActive: active, foreground: foreground) {
                reads += 1
                return nil
            }
        }
        XCTAssertEqual(update(true, true, true), .suspended)
        XCTAssertEqual(reads, 0)
        XCTAssertEqual(update(true, false, true), .publish(nil))
        XCTAssertEqual(update(false, true, true), .publish(nil))
        XCTAssertEqual(update(true, true, false), .publish(nil))
        XCTAssertEqual(reads, 3)
    }

    func testCachedCardAndContrastsFollowCurrentGloss() {
        let id = UUID()
        let old = VocabularyWord(id: id, text: "match", meaning: "火柴")
        let revised = VocabularyWord(id: id, text: "match", meaning: "比赛")
        for _ in 0..<2 {
            XCTAssertEqual(old.studyMeaning, "火柴")
            XCTAssertEqual(revised.studyMeaning, "比赛")
            XCTAssertEqual(StudyMeaning.contrast("比赛；火柴", against: "比赛"), "火柴")
            XCTAssertEqual(StudyMeaning.contrast("比赛；火柴", against: "火柴"), "比赛")
        }
    }

    func testHighlightsCanBeReusedAcrossStringInstancesAndPurged() {
        for _ in 0..<2 {
            let sentence = "🌳 A forest near a forest."
            let matches = SentenceMatch.english(sentence, word: "forest")
            XCTAssertEqual(matches.map { String(sentence[$0]) }, ["forest", "forest"])
            let zh = "附近有一片森林。"
            XCTAssertEqual(SentenceMatch.chinese(zh, gloss: "森林").map { String(zh[$0]) }, "森林")
            XCTAssertNil(SentenceMatch.chinese(zh, gloss: "海洋"))
        }
        SentenceMatch.clear()
        XCTAssertNil(SentenceMatch.chinese("附近有一片森林。", gloss: "海洋"))
    }
}
