import XCTest
@testable import VocabularyPractice

final class PracticeInputTests: XCTestCase {
    private let first = VocabularyWord(text: "adapt", meaning: "适应")
    private let second = VocabularyWord(text: "adopt", meaning: "采用")

    func testOnlyLiveButtonsCanAnswerAfterSettingsAndRepeatedCorrections() throws {
        for mode in [StudyMode.learning, .review] {
            var round = StudyRound(mode: mode, words: [first, second], library: StarterDeck.words)
            let original = try XCTUnwrap(round.current)
            let opening = UUID()
            let old = try XCTUnwrap(PracticeInput(round, presentation: opening))
            let resumed = UUID()
            XCTAssertFalse(old.valid(in: round, presentation: resumed))
            var current = try XCTUnwrap(PracticeInput(round, presentation: resumed))
            XCTAssertTrue(current.valid(in: round, presentation: resumed))
            for _ in 0..<3 {
                let wrong = try XCTUnwrap(round.current?.distractors.first)
                round.answer(wrong.value, word: first)
                XCTAssertFalse(current.valid(in: round, presentation: resumed))
                XCTAssertNil(PracticeInput(round, presentation: resumed))
                XCTAssertEqual(round.feedback?.correct, false)
                round.advance()
                XCTAssertEqual(round.current?.id, original.id)
                XCTAssertFalse(current.valid(in: round, presentation: resumed))
                current = try XCTUnwrap(PracticeInput(round, presentation: resumed))
                XCTAssertTrue(current.valid(in: round, presentation: resumed))
                XCTAssertEqual(round.progressCompleted, 0)
            }
            round.answer(original.kind.selectsEnglish ? first.text : first.meaning, word: first)
            XCTAssertEqual(round.progressCompleted, 0)
            round.advance()
            XCTAssertFalse(current.valid(in: round, presentation: resumed))
            XCTAssertNotNil(PracticeInput(round, presentation: resumed))
        }
    }

    func testNextPromptIsAnswerableWithoutAnAnimationCallback() throws {
        let session = UUID()
        for mode in [StudyMode.learning, .review] {
            var round = StudyRound(mode: mode, words: [first, second], library: StarterDeck.words)
            var seen: [PracticeInput] = []
            for _ in 0..<round.prompts.count {
                let current = try XCTUnwrap(PracticeInput(round, presentation: session))
                XCTAssertTrue(seen.allSatisfy { !$0.valid(in: round, presentation: session) })
                let prompt = try XCTUnwrap(round.current)
                let word = prompt.wordID == first.id ? first : second
                round.answer(prompt.kind.selectsEnglish ? word.text : word.meaning, word: word)
                let key = AutoTurnKey.make(round, accepted: current.promptID, enabled: true, paused: false, delay: 0)
                XCTAssertEqual(key != nil, round.position + 1 < round.prompts.count)
                seen.append(current)
                round.advance()
            }
            XCTAssertNil(PracticeInput(round, presentation: session))
            XCTAssertEqual(round.attempts, round.prompts.count)
        }
    }
}
