import XCTest
@testable import VocabularyPractice

final class RecallTests: XCTestCase {
    private let first = VocabularyWord(text: "notice", meaning: "通知")
    private let second = VocabularyWord(text: "voyage", meaning: "航行")

    func testOnlyActualMistakesAppearAfterReloadAndHintedSuccessIsSeparate() throws {
        var state = StudyState(words: [first, second])
        let id = try XCTUnwrap(state.start(.spelling, now: .now))
        for response in ["notixe", "wrong", first.text] {
            state.answer(response, roundID: id)
            state.advance(roundID: id, now: .now)
        }
        state.answer(second.text, roundID: id, usedHint: true)
        state.advance(roundID: id, now: .now)
        for word in [first, second] {
            state.answer(word.text, roundID: id)
            state.advance(roundID: id, now: .now)
        }
        XCTAssertNil(state.round)
        let restored = try JSONDecoder().decode(StudyState.self, from: JSONEncoder().encode(state))
        let receipt = try XCTUnwrap(restored.receipts.first)
        XCTAssertEqual(receipt.missedWords, 1)
        XCTAssertEqual(receipt.missedWordIDs, [first.id])
        let cards = ReceiptCards(receipt: receipt, state: restored)
        XCTAssertEqual(cards.words, [first, second])
        XCTAssertEqual(cards.missed, [first])
        XCTAssertTrue(cards.hasMissList)
        var deck = RecallDeck(cards.missed)
        deck.reveal(first.id)
        deck.rate(first.id, again: true)
        deck.restart(onlyMarked: true)
        XCTAssertTrue(restored.progress.isEmpty)
        XCTAssertEqual(restored.receipts.count, 1)
        XCTAssertTrue(restored.pendingSync.isEmpty)
    }

    func testLegacyReceiptKeepsItsCountWithoutInventingWrongWords() throws {
        let receipt = StudyReceipt(id: UUID(), mode: .review, date: .now, wordCount: 2,
                                   attempts: 3, correctAnswers: 2, missedWords: 1,
                                   wordIDs: [first.id, first.id, second.id])
        let data = try JSONEncoder().encode(receipt)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("missedWordIDs"))
        let restored = try JSONDecoder().decode(StudyReceipt.self, from: data)
        let cards = ReceiptCards(receipt: restored, state: StudyState(words: [first, second]))
        XCTAssertFalse(cards.hasMissList)
        XCTAssertEqual(cards.words, [first, second])
        XCTAssertTrue(cards.missed.isEmpty)
        XCTAssertEqual(restored.missedWords, 1)
    }

    func testTypedRecallsKeepMistakesForAnotherPassAndDictationFollowsTheAudioSwitch() {
        XCTAssertFalse(RecallStyle.available(pronunciation: false).contains(.dictation))
        XCTAssertTrue(RecallStyle.available(pronunciation: true).contains(.dictation))
        var deck = RecallDeck([first, second])
        deck.submit("notise", for: second.id)
        XCTAssertNil(deck.typedCorrectly)
        deck.submit("notise", for: first.id)
        XCTAssertEqual(deck.typedCorrectly, false)
        deck.hide()
        deck.submit("notice", for: first.id)
        XCTAssertEqual(deck.submitted, "notise")
        deck.rate(first.id, again: false)
        XCTAssertEqual(deck.repeatCards, [first])
        XCTAssertNil(deck.submitted)
        deck.submit(" ＶＯＹＡＧＥ  ", for: second.id)
        XCTAssertEqual(deck.typedCorrectly, true)
        deck.rate(second.id, again: false)
        deck.restart(onlyMarked: true)
        XCTAssertEqual(deck.current, first)
        deck.submit("", for: first.id)
        XCTAssertEqual(deck.typedCorrectly, false)
        deck.rate(first.id, again: false)
        XCTAssertEqual(deck.repeatCards, [first])
        deck.restart(onlyMarked: true)
        deck.submit("notice", for: first.id)
        deck.rate(first.id, again: false)
        XCTAssertTrue(deck.repeatCards.isEmpty)
        XCTAssertNil(deck.current)
    }

    func testSmartKeyboardPunctuationDoesNotWeakenTheSpellingCheck() {
        let compound = VocabularyWord(text: "well-known", meaning: "知名的")
        XCTAssertTrue(compound.acceptsSpelling("Well‑Known"))
        XCTAssertFalse(compound.acceptsSpelling("well known"))
        XCTAssertFalse(compound.acceptsSpelling("wellknown"))
        let contraction = VocabularyWord(text: "don't", meaning: "不要")
        XCTAssertTrue(contraction.acceptsSpelling("DON’T"))
        XCTAssertFalse(contraction.acceptsSpelling("dont"))
        XCTAssertFalse(VocabularyWord(text: "résumé", meaning: "简历").acceptsSpelling("resume"))
        var round = StudyRound(mode: .spelling, words: [contraction], library: [contraction])
        round.answer("don’t", word: contraction)
        XCTAssertEqual(round.feedback?.correct, true)
    }

    func testDeckRequiresRevealAndReplaysOnlyMarkedWords() {
        var deck = RecallDeck([first, second, first])
        XCTAssertEqual(deck.cards, [first, second])
        deck.rate(first.id, again: true)
        XCTAssertEqual(deck.index, 0)
        deck.reveal(second.id)
        XCTAssertFalse(deck.revealed)
        deck.reveal(first.id)
        deck.hide()
        XCTAssertFalse(deck.revealed)
        deck.reveal(first.id)
        deck.rate(first.id, again: true)
        deck.rate(first.id, again: true)
        XCTAssertEqual(deck.current, second)
        XCTAssertFalse(deck.revealed)
        deck.restart(onlyMarked: true)
        XCTAssertEqual(deck.current, second)
        deck.reveal(second.id)
        deck.rate(second.id, again: false)
        XCTAssertNil(deck.current)
        XCTAssertEqual(deck.repeatCards, [first])
        deck.restart(onlyMarked: true)
        XCTAssertEqual(deck.round, 2)
        XCTAssertEqual(deck.cards, [first])
        XCTAssertFalse(deck.revealed)
        deck.reveal(first.id)
        deck.rate(first.id, again: false)
        deck.restart(onlyMarked: true)
        XCTAssertNil(deck.current)
        deck.restart(onlyMarked: false)
        XCTAssertEqual(deck.round, 3)
        XCTAssertEqual(deck.cards, [first, second])
    }
}
