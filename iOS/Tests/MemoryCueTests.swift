import XCTest
import SwiftUI
@testable import VocabularyPractice

final class MemoryCueTests: XCTestCase {
    private let target = VocabularyWord(text: "affect", meaning: "影响")
    private let other = VocabularyWord(text: "effect", meaning: "结果")
    private var book: [VocabularyWord] { [target, other] + Array(StarterDeck.words.prefix(2)) }

    func testQuestionTurnRequiresCorrectAnswerAndANewPrompt() throws {
        var round = StudyRound(mode: .review, words: [target, other], library: book)
        let first = round
        round.answer(target.meaning, word: target)
        let answered = round
        XCTAssertNil(QuestionTurn(from: answered, to: answered, reduceMotion: false))
        round.advance()
        let turn = try XCTUnwrap(QuestionTurn(from: answered, to: round, reduceMotion: false))
        XCTAssertEqual(turn.destination, round.current?.id)
        XCTAssertLessThanOrEqual(turn.duration, 0.20)
        XCTAssertEqual(QuestionTurn(from: answered, to: round, reduceMotion: true)?.duration, 0.10)
        XCTAssertNil(QuestionTurn(from: first, to: round, reduceMotion: false))
        XCTAssertNil(QuestionTurn(from: answered, to: first, reduceMotion: false))
        let different = StudyRound(mode: .review, words: [other], library: book)
        XCTAssertNil(QuestionTurn(from: answered, to: different, reduceMotion: false))
        round.answer(other.meaning, word: other)
        let last = round
        round.advance()
        XCTAssertNil(QuestionTurn(from: last, to: round, reduceMotion: false))
        XCTAssertNil(QuestionTurn(from: last, to: nil, reduceMotion: false))
    }

    func testQuestionTurnKeepsImmediateCorrectionStillAndAllowsIndependentRetry() throws {
        var round = StudyRound(mode: .learning, words: [target], library: book)
        round.answer(other.text, word: target)
        let wrong = round
        round.advance()
        XCTAssertNil(QuestionTurn(from: wrong, to: round, reduceMotion: false))
        round.answer(target.text, word: target)
        let corrected = round
        round.advance()
        XCTAssertEqual(round.progressCompleted, 0)
        XCTAssertEqual(round.current?.isRetry, true)
        let retry = try XCTUnwrap(QuestionTurn(from: corrected, to: round, reduceMotion: false))
        XCTAssertEqual(retry.destination, round.current?.id)
        round.answer(target.text, word: target)
        let independent = round
        round.advance()
        XCTAssertEqual(round.progressCompleted, 1)
        XCTAssertEqual(round.current?.kind, .sentence)
        XCTAssertNotNil(QuestionTurn(from: independent, to: round, reduceMotion: false))
    }

    @MainActor func testMistakePanelTravelsItsFullHeightAndSettles() async {
        for height: CGFloat in [170, 440, 610] {
            let size = CGSize(width: 390, height: height)
            func offset(_ phase: CGFloat, reduced: Bool = false) -> CGFloat {
                MistakePanelSlide(animatableData: phase, reduceMotion: reduced).effectValue(size: size).m32
            }
            XCTAssertGreaterThan(offset(0), height)
            XCTAssertGreaterThan(offset(0.2), offset(0.4))
            XCTAssertGreaterThan(offset(0.4), offset(0.6))
            XCTAssertGreaterThan(offset(0.4), height / 3)
            XCTAssertLessThan(offset(0.74), 0)
            XCTAssertGreaterThanOrEqual(offset(0.74), -14)
            XCTAssertGreaterThan(offset(0.9), offset(0.74))
            XCTAssertEqual(offset(1), 0, accuracy: 0.001)
            for t: CGFloat in [0, 0.2, 0.5, 0.74, 1] {
                XCTAssertEqual(offset(t, reduced: true), 0)
            }
        }
    }

    func testContrastIsBidirectionalAndUnlistedWordsUseTheActualCard() throws {
        for item in MemoryCue.contrasts {
            let first = VocabularyWord(text: item.a.uppercased(), meaning: "释义")
            let second = VocabularyWord(text: item.b, meaning: "释义")
            XCTAssertEqual(MemoryCue.tip(for: first, against: second.text), item.line)
            XCTAssertEqual(MemoryCue.tip(for: second, against: first.text), item.line)
        }
        let phrase = VocabularyWord(text: "signal", meaning: "信号", example: "The signal faded quickly.")
        XCTAssertTrue(MemoryCue.tip(for: phrase).contains("The signal faded"))
        XCTAssertTrue(MemoryCue.tip(for: VocabularyWord(text: "jelly", meaning: "果冻")).contains("ll"))
        XCTAssertTrue(MemoryCue.tip(for: VocabularyWord(text: "cat", meaning: "猫")).contains("猫"))
        XCTAssertTrue(MemoryCue.difference("angle", "ankle")?.contains("第 3 个") == true)
        XCTAssertTrue(MemoryCue.difference("plan", "plant")?.contains("「t」") == true)
        XCTAssertNil(MemoryCue.difference("plant", "plant"))
        XCTAssertNil(MemoryCue.difference("day", "paper"))
        XCTAssertTrue(StarterDeck.words.allSatisfy { !MemoryCue.tip(for: $0).isEmpty })
    }

    func testFirstStageOnlyAndCorrectionDoesNotRevealOrIncreaseProgress() throws {
        var round = StudyRound(mode: .learning, words: [target], library: book)
        XCTAssertFalse(round.showMistakeTip)
        round.answer(other.text, word: target)
        XCTAssertTrue(round.showMistakeTip)
        XCTAssertEqual(round.mistakenChoice?.word, other.key)
        let saved = try JSONDecoder().decode(StudyRound.self, from: JSONEncoder().encode(round))
        XCTAssertTrue(saved.showMistakeTip)
        XCTAssertEqual(saved.mistakenChoice?.word, other.key)
        let original = try XCTUnwrap(round.current).choices
        round.advance()
        XCTAssertFalse(round.showMistakeTip)
        XCTAssertNil(round.mistakenChoice)
        XCTAssertEqual(Set(try XCTUnwrap(round.current).choices), Set(original))
        round.answer(target.text, word: target)
        XCTAssertEqual(round.progressCompleted, 0)
        round.advance()
        round.answer(target.text, word: target)
        XCTAssertEqual(round.progressCompleted, 1)
        round.advance()
        XCTAssertEqual(round.current?.kind, .sentence)
        round.answer(other.meaning, word: target)
        XCTAssertFalse(round.showMistakeTip)
        XCTAssertEqual(round.mistakenChoice?.word, other.key)
        round.advance()
        round.answer(target.meaning, word: target)
        round.advance()
        round.answer(target.meaning, word: target)
        round.advance()
        XCTAssertEqual(round.current?.kind, .audioWord)
        round.answer(other.text, word: target)
        XCTAssertFalse(round.showMistakeTip)
        XCTAssertFalse(try XCTUnwrap(round.feedback).correct)
    }

    func testReviewMistakesIncludeSpellingButNeverInventASpellingPair() {
        var review = StudyRound(mode: .review, words: [target], library: book, reviewSpelling: true)
        review.answer(other.meaning, word: target)
        XCTAssertTrue(review.showMistakeTip)
        XCTAssertEqual(review.mistakenChoice?.word, other.key)
        for _ in 0..<2 {
            review.advance()
            review.answer(target.meaning, word: target)
            XCTAssertFalse(review.showMistakeTip)
        }
        review.advance()
        XCTAssertEqual(review.current?.kind, .spelling)
        review.answer(other.text, word: target)
        XCTAssertTrue(review.showMistakeTip)
        XCTAssertNil(review.mistakenChoice)
        var spelling = StudyRound(mode: .spelling, words: [target], library: book)
        spelling.answer(other.text, word: target)
        XCTAssertFalse(spelling.showMistakeTip)
    }

    func testWeightedMixUsesActualFiveFourThreeAndEarnedProgress() throws {
        var log = TrainingRecords()
        XCTAssertTrue(log.practiceQueue().isEmpty)
        for (a, b, count) in [(target, other, 5),
                              (VocabularyWord(text: "adapt", meaning: "适应"), VocabularyWord(text: "adopt", meaning: "采用"), 4),
                              (VocabularyWord(text: "economic", meaning: "经济的"), VocabularyWord(text: "economical", meaning: "节约的"), 3)] {
            for _ in 0..<count { log.register(a, choice: StudyChoice(b, english: true), english: true) }
        }
        let ordered = log.ranked
        XCTAssertEqual(ordered.map(\.mistakes), [5, 4, 3])
        let queue = log.practiceQueue()
        let counts = Dictionary(grouping: queue, by: \.target).mapValues(\.count)
        XCTAssertEqual(counts, ["affect": 5, "adapt": 4, "economic": 3])
        XCTAssertTrue(zip(queue, queue.dropFirst()).allSatisfy { pair in pair.0.id != pair.1.id })
        let deck = ConfusionQuestion.deck(queue)
        let affect = deck.filter { $0.pair.target == target.text }
        XCTAssertEqual(affect.map(\.answer), ["affect", "effect", "affect", "effect", "affect"])
        XCTAssertEqual(affect[1].prompt, other.meaning)
        XCTAssertTrue(deck.allSatisfy { $0.choices.count == 2 && $0.choices.contains($0.answer) })
        let id = try XCTUnwrap(ordered.first).id
        log.pairs[id]?.passes = 6
        XCTAssertEqual(log.practiceQueue().filter { $0.id == id }.count, 1)
        XCTAssertEqual(log.pairs[id]?.mistakes, 5)
        XCTAssertEqual(affect.count, 5)
        log.pairs[id]?.misses = 3
        XCTAssertGreaterThan(log.practiceQueue().filter { $0.id == id }.count, 1)
    }

    func testSmallAndLargeCollectionsDoNotLoopOrStarveUnseenPairs() throws {
        var records = TrainingRecords()
        for _ in 0..<9 { records.register(target, choice: StudyChoice(other, english: true), english: true) }
        XCTAssertEqual(records.practiceQueue().count, 1)
        for word in StarterDeck.words {
            let choice = StudyChoice(other, english: false)
            for _ in 0..<3 { records.register(word, choice: choice, english: false) }
            records.pairs[Confusion.key(word, choice)]?.passes = 1
        }
        let fresh = VocabularyWord(text: "zebra", meaning: "斑马")
        records.register(fresh, choice: StudyChoice(other, english: false), english: false)
        let queue = records.practiceQueue()
        XCTAssertLessThanOrEqual(queue.count, 20)
        XCTAssertTrue(queue.contains { $0.target == fresh.text })
        let pair = Confusion(id: "alpha|beta", target: "alpha", meaning: "甲", wrong: "beta")
        XCTAssertEqual(ConfusionQuestion.deck([pair, pair]).map(\.answer), ["alpha", "alpha"])
    }
}
