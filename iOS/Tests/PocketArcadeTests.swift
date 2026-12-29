import XCTest
@testable import VocabularyPractice

final class PocketArcadeTests: XCTestCase {
    func testSoloUsesOnlyTodaysFirstAttemptRisksInTheCurrentBook() throws {
        let now = Date()
        let words = StarterDeck.words
        let foreign = words[5].identified(as: UUID(), for: BookTopic(book: 3, topic: 7))
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now)!
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now)!
        func answer(_ word: VocabularyWord, date: Date, good: Bool = false, first: Bool = true) -> StudyMoment {
            StudyMoment(promptID: UUID(), wordID: word.id, wordKey: word.key, when: date, correct: good,
                        hinted: false, first: first, mistaken: nil, ms: 1000)
        }
        var data = StudyInsights()
        data.rounds[UUID()] = [
            answer(words[0], date: now), answer(words[1], date: yesterday),
            answer(words[2], date: now, good: true), answer(words[3], date: now, first: false),
            answer(words[4], date: tomorrow), answer(foreign, date: now)
        ]
        var quiz = ArcadeRound(duel: false, library: words, state: StudyState(words: words + [foreign]),
                               insights: data, book: nil, now: now)
        XCTAssertEqual(quiz.cards.map(\.word.id), [words[0].id])
        let card = try XCTUnwrap(quiz.current)
        XCTAssertEqual(Set(card.options.map(\.title)).count, 4)
        XCTAssertNil(quiz.confirm())
        quiz.select(17)
        XCTAssertNil(quiz.confirm())
        quiz.select(card.answer)
        XCTAssertEqual(quiz.confirm(), .feedback)
        quiz.select((card.answer + 1) % 4)
        XCTAssertEqual(quiz.selected, card.answer)
        XCTAssertEqual(quiz.confirm(), .finished)
        XCTAssertNil(quiz.confirm())
        XCTAssertEqual(quiz.scores[0].correct, 1)
        XCTAssertTrue(quiz.missed.isEmpty)
    }

    func testDuelRequiresHandoffResetsSelectionAndKeepsBothCombosSeparate() throws {
        let state = StudyState(words: [])
        let solo = ArcadeRound(duel: false, library: [], state: state, insights: StudyInsights(), book: nil)
        XCTAssertTrue(solo.cards.isEmpty)
        var game = ArcadeRound(duel: true, library: [], state: state, insights: StudyInsights(), book: nil)
        XCTAssertTrue(game.includesStarter)
        XCTAssertEqual(game.cards.count, 10)
        XCTAssertEqual(Set(game.cards.map(\.word.key)).count, 10)
        for i in 0..<10 {
            let card = try XCTUnwrap(game.current)
            XCTAssertEqual(game.player, i % 2)
            XCTAssertEqual(game.phase, .handoff)
            game.select(card.answer)
            XCTAssertNil(game.selected)
            XCTAssertEqual(game.confirm(), .picking)
            XCTAssertNil(game.confirm())
            let answer = i == 5 ? (card.answer + 1) % 4 : card.answer
            game.select(answer)
            XCTAssertEqual(game.confirm(), .feedback)
            XCTAssertEqual(game.confirm(), i == 9 ? .finished : .handoff)
        }
        XCTAssertNil(game.current)
        XCTAssertEqual(game.scores.map(\.correct), [5, 4])
        XCTAssertEqual(game.scores.map(\.best), [5, 2])
        XCTAssertEqual(game.missed.map(\.id), [game.cards[5].word.id])
        XCTAssertNil(game.confirm())
        XCTAssertTrue(state.receipts.isEmpty)
        XCTAssertNil(state.round)
    }
}
