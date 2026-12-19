import XCTest
@testable import VocabularyPractice

final class Experience250Tests: XCTestCase {
    let word = VocabularyWord(text: "adapt", meaning: "适应")

    func testHundredConsecutiveAutoAdvancesAndStaleTouches() throws {
        // One continuous three-stage queue. No UI animation callbacks are used.
        var words = [VocabularyWord]()
        var cards = [UUID: VocabularyWord]()
        for i in 0..<36 {
            let term = "practice" + String(i)
            let gloss = "练习词" + String(i)
            let card = VocabularyWord(text: term, meaning: gloss)
            words.append(card)
            cards[card.id] = card
        }
        var round = StudyRound(mode: .learning, words: words, library: words)
        var last = [Int]()
        var automatic = 0
        while let prompt = round.current, round.attempts < 110 {
            let answer = try XCTUnwrap(cards[prompt.wordID])
            let index = try XCTUnwrap(prompt.answerPosition)
            if last.count >= 2 { XCTAssertFalse(last.suffix(2).allSatisfy { $0 == index }) }
            last.append(index)
            let old = UUID(), active = UUID()
            let stale = try XCTUnwrap(PracticeInput(round, presentation: old))
            round.pauseAnswer(promptID: prompt.id, elapsedMilliseconds: 10, usedHint: false)
            XCTAssertFalse(stale.valid(in: round, presentation: active))
            let touch = try XCTUnwrap(PracticeInput(round, presentation: active))
            let count = round.attempts
            for _ in 0..<10 where touch.valid(in: round, presentation: active) {
                round.answer(prompt.kind.selectsEnglish ? answer.text : answer.meaning, word: answer)
            }
            XCTAssertEqual(round.attempts, count + 1)
            XCTAssertNil(AutoTurnKey.make(round, accepted: prompt.id, enabled: true, paused: true, delay: 0))
            let key = AutoTurnKey.make(round, accepted: prompt.id, enabled: true, paused: false, delay: 0)
            if key != nil { automatic += 1 } else { XCTAssertEqual(round.position, 107) }
            round.advance()
            XCTAssertFalse(touch.valid(in: round, presentation: active))
            if round.attempts.isMultiple(of: 5) {
                round = try JSONDecoder().decode(StudyRound.self, from: JSONEncoder().encode(round))
            }
        }
        XCTAssertTrue(round.isFinished)
        XCTAssertEqual(automatic, 107)
        XCTAssertEqual(round.history?.count, 108)
        XCTAssertEqual(round.independentRun, 108)
        XCTAssertEqual(round.progressCompleted, 108)
    }

    func testHistoryAndCorrectionAreReadOnlyAndDoNotAdvance() throws {
        var round = StudyRound(mode: .review, words: [word], library: StarterDeck.words)
        let before = try XCTUnwrap(round.current)
        round.answer(try XCTUnwrap(before.distractors.first?.value), word: word)
        round.advance()
        let retry = try XCTUnwrap(round.current)
        XCTAssertEqual(Set(retry.choices), Set(before.choices))
        XCTAssertTrue(zip(retry.choices,before.choices).allSatisfy { $0 != $1 })
        round.answer(word.meaning, word: word)
        XCTAssertEqual(round.progressCompleted, 0)
        XCTAssertEqual(round.independentRun, 0)
        XCTAssertTrue(round.history?.last?.correction == true)
        round.advance()
        round.answer(word.meaning, word: word)
        XCTAssertEqual(round.independentRun, 1)
        XCTAssertEqual(round.progressCompleted, 1)
    }

    func testPauseConcealsAnswersUntilSubmissionAndKeepsCue() throws {
        var round = StudyRound(mode: .learning, words: [word], library: StarterDeck.words)
        let prompt = try XCTUnwrap(round.current)
        let cue = prompt.instruction(for: word, picturesOn: false, voiceOn: false)
        XCTAssertEqual(cue, "根据释义选择单词")
        round.answer(word.text, word: word, cue: cue)
        XCTAssertEqual(round.reviewableHistory(for: word).first?.cue, cue)
        round.advance()
        XCTAssertEqual(round.current?.kind, .sentence)
        XCTAssertTrue(round.reviewableHistory(for: word).isEmpty)
        XCTAssertEqual(round.history?.count, 1)
        round.answer(word.meaning, word: word)
        XCTAssertEqual(round.reviewableHistory(for: word).count, 2)
        round.advance()
        XCTAssertTrue(round.reviewableHistory(for: word).isEmpty)
        XCTAssertEqual(round.progressCompleted, 2)
    }

    func testContextAndCompactLabels() {
        let text = "n. 比赛；火柴；搭配；v. 匹配"
        XCTAssertEqual(StudyMeaning.compact(text, limit: 1, context: "请把这些颜色匹配起来。"), "v. 匹配")
        XCTAssertEqual(StudyMeaning.compact(text, limit: 1, context: "没有命中"), "n. 比赛")
        XCTAssertEqual(PracticeMedia.thumbnailSize(300), 512)
        XCTAssertEqual(PracticeMedia.thumbnailSize(1200), 1280)
        XCTAssertEqual(PracticeMedia.thumbnailSize(3000), 1600)
    }

    func testSubtitleTimingAndInvalidInputs() throws {
        let body = "1\r\n00:00:00,200 --> 00:00:02,000\r\nTake a look.\r\n\r\n2\r\n00:00:02,300 --> 00:00:03,700\r\nGood point!"
        let lines = try ListeningTranscript.parse(Data(body.utf8), duration: 4)
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].estimated)
        XCTAssertEqual(lines[0].active(at: 0.3), 0)
        XCTAssertNil(lines[0].active(at: 2.1))
        XCTAssertTrue(lines[0].hints.contains { $0.contains("弱读") })
        let vtt = "WEBVTT\n\n00:01.000 --> 00:04.500 align:start\n<i>look</i> up"
        XCTAssertEqual(try ListeningTranscript.parse(Data(vtt.utf8), duration: 5).first?.text, "look up")
        XCTAssertThrowsError(try ListeningTranscript.parse(Data(vtt.utf8), duration: 1))
        XCTAssertThrowsError(try ListeningTranscript.parse(Data(repeating: 0, count: 2_097_153), duration: 100))
        let exact = [TimedToken(word: "Next.", start: 0, end: 0.4), TimedToken(word: "Now", start: 0.75, end: 1)]
        let items = try ListeningTranscript.parse(JSONEncoder().encode(exact), duration: 1)
        XCTAssertEqual(items.count, 2)
        XCTAssertFalse(items[0].estimated)
        XCTAssertThrowsError(try ListeningTranscript.lines(Array(exact.reversed()), duration: 4))
    }

    func testSignalsAndTempoUseIndependentEvidenceOnly() throws {
        let now = Date()
        let previous = Calendar.current.date(byAdding: .day, value: -2, to: now)!
        func row(_ when: Date, correct: Bool) -> StudyMoment {
            StudyMoment(promptID: UUID(), wordID: word.id, wordKey: word.key, when: when,
                        correct: correct, hinted: false, first: true, mistaken: nil, ms: 1300)
        }
        let good = row(previous, correct: true)
        let wrong = row(now, correct: false)
        var insights = StudyInsights()
        insights.rounds[UUID()] = [good, wrong]
        let rhythm = StudyRhythm(insights, now: now)
        XCTAssertEqual(rhythm.losses.map(\.wordID), [word.id])
        XCTAssertNil(rhythm.best)
        XCTAssertTrue(MissReason.explanation(word, choice: nil, kind: .meaning, observations: insights, now: now).contains("遗忘"))
        func delay(_ run: Int, correction: Bool = false) -> Double {
            TurnCountdown.duration(base: 0, adaptive: true, row: good, correction: correction, context: false, streak: run)
        }
        XCTAssertLessThan(delay(6), delay(1))
        XCTAssertEqual(delay(6, correction: true), delay(0, correction: true))
        let memory = Retention(grade: 3, at: previous)
        let threshold = try XCTUnwrap(memory.crossing(0.8))
        XCTAssertEqual(memory.probability(at: threshold), 0.8, accuracy: 0.001)
        XCTAssertNil(memory.crossing(1))
    }

    @MainActor
    func testReviewMonthAndExamDeadlines() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = Date(timeIntervalSince1970: 1800000000)
        let month = ReviewLoad.month(nil, local: [now, now.addingTimeInterval(-999999), now.addingTimeInterval(86400)], today: now, calendar: calendar)
        XCTAssertEqual(month.count, 30)
        XCTAssertEqual(month.first?.count, 2)
        XCTAssertEqual(month[1].count, 1)
        XCTAssertEqual(ExamCoach.day(for: now.addingTimeInterval(30 * 86400), at: now, calendar: calendar), 1)
        XCTAssertNil(ExamCoach.day(for: now, at: now, calendar: calendar))
        XCTAssertEqual(ExamClock.left(deadline: now, now: now.addingTimeInterval(2)), 0)
        XCTAssertEqual(ExamClock.left(deadline: now, now: now.addingTimeInterval(-6.1)), 7)
    }

    func testExamIndexAndAccentResources() throws {
        XCTAssertEqual(PaperIndex.counts.count, 26)
        XCTAssertEqual(PaperIndex.counts.keys.filter { $0.hasPrefix("4-") }.count, 6)
        XCTAssertGreaterThan(PaperIndex.uk.count, 22000)
        XCTAssertNotNil(PracticeAccent.uk.phonetic(word))
        let key = try XCTUnwrap(PaperIndex.counts.values.first?.keys.first)
        XCTAssertFalse(PaperIndex.history(key).isEmpty)
        XCTAssertTrue(PaperIndex.coverage(ReadingProfile()).allSatisfy { $0.known == 0 && $0.tokens > 0 })
    }

    func testOrderedWritesAfterBurst() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        for n in 0..<120 {
            try PracticeWrites.save([n], to: url, background: true) { XCTFail("save failed") }
        }
        PracticeWrites.flush()
        XCTAssertEqual(try JSONDecoder().decode([Int].self, from: Data(contentsOf: url)), [119])
        try PracticeWrites.save([120], to: url, background: false) { XCTFail("save failed") }
        XCTAssertEqual(try JSONDecoder().decode([Int].self, from: Data(contentsOf: url)), [120])
    }
}
