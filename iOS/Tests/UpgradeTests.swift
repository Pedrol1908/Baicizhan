import XCTest
@testable import VocabularyPractice

final class UpgradeTests: XCTestCase {
    private let word = VocabularyWord(text: "adapt", meaning: "适应")
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func row(_ hour: Int, correct: Bool, kind: QuestionKind = .meaning) -> StudyMoment {
        StudyMoment(promptID: UUID(), wordID: word.id, wordKey: word.key,
                    when: now.addingTimeInterval(Double(hour * 3600)), correct: correct, hinted: false, first: true,
                    mistaken: nil, ms: 1200, questionKind: kind)
    }

    func testCountdownSuspensionPreservesTimeAndManualChoice() {
        var timer = TurnCountdown(prompt: UUID(), seconds: 3.2, now: 5)
        timer.pause(at: 6)
        timer.pause(at: 7)
        XCTAssertEqual(timer.left(at: 80), 2.2, accuracy: 0.001)
        timer.resume(at: 90)
        XCTAssertEqual(timer.left(at: 91), 1.2, accuracy: 0.001)
        XCTAssertEqual(timer.left(at: 100), 0)
        let fast = row(0, correct: true)
        XCTAssertEqual(TurnCountdown.duration(base: 0, adaptive: false, row: fast, correction: true, context: true), 0)
        let quick = TurnCountdown.duration(base: 0, adaptive: true, row: fast, correction: false, context: false)
        XCTAssertGreaterThan(TurnCountdown.duration(base: 0, adaptive: true, row: fast, correction: true, context: false), quick)
    }

    func testStagesExcludeImmediateCorrectionAndKeepDelayedCredit() throws {
        var round = StudyRound(mode: .learning, words: [word], library: StarterDeck.words)
        XCTAssertEqual(StageSlice.progress(round).map(\.total), [1,1,1])
        let other = try XCTUnwrap(round.current?.distractors.first)
        round.answer(other.value, word: word)
        round.advance()
        round.answer(word.text, word: word)
        XCTAssertEqual(StageSlice.progress(round).map(\.done), [0,0,0])
        round.advance()
        round.answer(word.text, word: word)
        XCTAssertEqual(StageSlice.progress(round).map(\.done), [1,0,0])
        XCTAssertEqual(round.progressCompleted, 1)
    }

    func testTwoHintsRequireAnotherRecall() {
        var round = StudyRound(mode: .learning, words: [word], library: StarterDeck.words)
        XCTAssertNotEqual(GuidedHints.first(word, kind: .pictureWord), GuidedHints.second(word, kind: .pictureWord))
        round.answer(word.text, word: word, usedHint: true)
        XCTAssertEqual(StageSlice.progress(round).first?.done, 0)
    }

    func testIndependentGroupsAndRecovery() {
        var data = StudyInsights()
        var correction = row(0, correct: false)
        correction.correction = true
        data.rounds[UUID()] = [row(-96, correct: false), correction, correction]
        XCTAssertTrue(LearningQuality(data, now: now).risks.isEmpty)
        data.rounds[UUID()] = [row(-72, correct: false)]
        data.rounds[UUID()] = [row(-48, correct: false)]
        XCTAssertTrue(LearningQuality(data, now: now).risks.first?.stubborn == true)
        data.rounds[UUID()] = [row(-24, correct: true)]
        data.rounds[UUID()] = [row(0, correct: true)]
        let report = LearningQuality(data, now: now)
        XCTAssertTrue(report.risks.isEmpty)
        XCTAssertEqual(report.period(7).rate, 40)
        XCTAssertEqual(report.period(7).scores[.meaning]?.correct, 2)
        XCTAssertEqual(report.period(7).scores[.meaning]?.total, 5)
        XCTAssertNil(report.period(7, previous: true).rate)
    }

    func testTransferFailureAndRelapse() {
        var data = StudyInsights()
        data.rounds[UUID()] = [row(0, correct: true), row(0, correct: false, kind: .audioWord)]
        XCTAssertEqual(LearningQuality(data, now: now).risks.first?.fragile, true)
        data.rounds = [UUID(): [row(-48, correct: true)], UUID(): [row(-24, correct: true)], UUID(): [row(0, correct: false)]]
        let result = LearningQuality(data, now: now)
        XCTAssertEqual(result.risks.first?.fragile, true)
        XCTAssertEqual(result.risks.first?.today, true)
        XCTAssertEqual(result.period(1).first, 1)
    }

    func testPersonalFitNeedsDataAndHeldOutImprovement() {
        var series = [UUID: [(Date, Int)]]()
        for i in 0..<120 {
            let first = now.addingTimeInterval(Double(i) * 1000)
            series[UUID()] = [(first, 3), (first.addingTimeInterval(86400 * 2), i % 2 == 0 ? 1 : 3)]
        }
        let fit = RecallParameters.fit(series)
        XCTAssertTrue(fit.validated)
        XCTAssertNotEqual(fit.weights, Retention.defaults)
        XCTAssertEqual(fit.observations, 120)
        XCTAssertEqual(RecallParameters.fit([:]).weights, Retention.defaults)
        let allPassed = series.mapValues { rows in rows.map { ($0.0, 3) } }
        XCTAssertFalse(RecallParameters.fit(allPassed).validated)
        let reversed = series.mapValues { rows in
            rows.map { ($0.0, $0.0.timeIntervalSince(now) >= 86400 * 2 + 96000 ? 3 : $0.1) }
        }
        XCTAssertFalse(RecallParameters.fit(reversed).validated)
    }

    func testEstimatedFinishIgnoresOtherBooksAndRollbacks() throws {
        let samples = [BookSample(book: 2, date: now.addingTimeInterval(-864000), learned: 50),
                       BookSample(book: 1, date: now.addingTimeInterval(-432000), learned: 10)]
        let estimate = try XCTUnwrap(CompletionEstimate.make(book: 1, learned: 20, total: 100, samples: samples, now: now))
        XCTAssertEqual(estimate.speed, 2)
        XCTAssertNil(CompletionEstimate.make(book: 2, learned: 20, total: 100, samples: samples, now: now))
        XCTAssertNil(CompletionEstimate.make(book: 1, learned: 101, total: 100, samples: samples, now: now))
        XCTAssertNil(CompletionEstimate.make(book: 1, learned: 10, total: 100, samples: samples, now: now))
    }

    func testModulesAndDateOnlyGoal() throws {
        XCTAssertEqual(HomeModule.visible("考试倒计时|坏数据|考试倒计时|复习日历"), [.exam,.calendar])
        XCTAssertTrue(HomeModule.visible("").isEmpty)
        let goal = try XCTUnwrap(ExamGoal.read("六级/2027/6/12"))
        XCTAssertEqual(ExamGoal.read(goal.saved)?.date, goal.date)
        XCTAssertTrue(goal.caption(goal.date).contains("今天"))
        XCTAssertNil(ExamGoal.read("四级/2027/2/31"))
    }

    func testRealAffixEdgesAndFrequencyQuiz() {
        let index = WordNetworkIndex(["unfair": ["un","fair",""], "fairly": ["","fair","ly"], "fake": ["x","a",""]])
        XCTAssertEqual(Set(index.related("unfair", index: 1)), ["fair","fairly"])
        XCTAssertNil(index.parts["fake"])
        let phrases = SkillQuestion.phrases(preferred: ["adapt"])
        XCTAssertEqual(phrases.count, 10)
        for q in phrases {
            XCTAssertEqual(Set(q.choices).count, 4)
            XCTAssertTrue(q.choices.contains(q.answer))
        }
        let deck = SkillQuestion.sounds(preferred: ["ship"])
        XCTAssertEqual(deck.count, 10)
        XCTAssertTrue(deck[0].choices.contains("ship"))
        XCTAssertEqual(SkillQuestion.reinforce([word,word]).count, 1)
    }

    @MainActor func testMarkedPhonemesAndSlowIntervals() {
        XCTAssertEqual(PronunciationContrast.different("ʃɪp", "ʃip"), [1])
        XCTAssertTrue(PronunciationContrast.different("aɪ", "aɪ").isEmpty)
        let pair = Confusion(id: "adapt|adopt", target: "adapt", meaning: "适应", wrong: "adopt", wrongMeaning: "采用")
        XCTAssertEqual(pair.extraTip(pair.distinction + "盯住中间的 a 和 o。"), "盯住中间的 a 和 o。")
        var sample = FrameWindow()
        sample.record(0.008, expected: 0.008)
        sample.record(0.035, expected: 0.016)
        sample.record(0.024, expected: 0)
        XCTAssertEqual(sample.long, 1)
        XCTAssertEqual(sample.total, 2)
        XCTAssertEqual(sample.peakMS, 35)
    }
}
