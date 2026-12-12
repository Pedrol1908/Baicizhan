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

    func testCorrectionsIdentifyASingleEditWithoutGivingCreditOrGuessingMultipleEdits() {
        let word = VocabularyWord(text: "notice", meaning: "注意到")
        XCTAssertEqual(word.spellingCorrection("notise"), "第 5 位应把「s」换成「c」")
        XCTAssertEqual(word.spellingCorrection("notic"), "第 6 位漏了「e」")
        XCTAssertEqual(word.spellingCorrection("xnotice"), "第 1 位多了「x」")
        XCTAssertEqual(word.spellingCorrection("notcie"), "第 4 位和第 5 位顺序反了")
        XCTAssertEqual(word.spellingCorrection("noaxyz"), "从第 3 位开始核对拼写")
        XCTAssertEqual(word.spellingCorrection(" no tice "), "第 3 位多了空格")
        XCTAssertNil(word.spellingCorrection(" ＮＯＴＩＣＥ "))
        XCTAssertNil(word.spellingCorrection(""))
        XCTAssertNil(word.spellingCorrection(String(repeating: "x", count: 1_000_000)))
        XCTAssertFalse(word.acceptsSpelling("notise"))
        let apostrophe = VocabularyWord(text: "don't", meaning: "不要")
        XCTAssertNil(apostrophe.spellingCorrection("DON’T"))
        XCTAssertEqual(apostrophe.spellingCorrection("dont"), "第 4 位漏了「'」")
        let phrase = VocabularyWord(text: "ice cream", meaning: "冰激凌")
        XCTAssertEqual(phrase.spellingCorrection("icecream"), "第 4 位漏了空格")
        let accented = VocabularyWord(text: "café", meaning: "咖啡馆")
        XCTAssertEqual(accented.spellingCorrection("cafe"), "第 4 位应把「e」换成「é」")
    }

    func testLookupRanksExactAndPrefixAndSearchesChineseWithoutDuplicatingWords() {
        let late = VocabularyWord(text: "late", meaning: "迟到")
        let later = VocabularyWord(text: "later", meaning: "较晚")
        let plate = VocabularyWord(text: "plate", meaning: "盘子")
        let words = [plate, later, late]
        let hits = WordLookup.find(" ＬＡＴＥ ", in: words, references: [late])
        XCTAssertEqual(hits.map { $0.word.text }, ["late", "later", "plate"])
        XCTAssertEqual(hits.first?.reference, false)
        XCTAssertEqual(WordLookup.find("盘子", in: words, references: []).first?.word.id, plate.id)
        XCTAssertTrue(WordLookup.find("  ", in: words).isEmpty)
        XCTAssertEqual(WordLookup.find("abandon", in: []).first?.word.text, "abandon")
        XCTAssertEqual(WordLookup.find("abandon", in: []).first?.reference, true)
    }

    func testQuickPassCountsUniqueRevealsAndIsIndependentOfTheReviewQueue() {
        var pass = QuickPass()
        pass.flip(first.id)
        pass.flip(first.id)
        XCTAssertTrue(pass.shown.isEmpty)
        XCTAssertEqual(pass.seen, [first.id])
        pass.mark(second.id)
        XCTAssertEqual(pass.marked, [second.id])
        pass.mark(second.id)
        XCTAssertTrue(pass.marked.isEmpty)
        let data = DayTopics(roadmap: [3, 2, 1], records: [
            AccountTopicRecord(topic: 1, stage: 50000, removed: false, interval: 7,
                               nextReviewDay: 20261209, lastStudyDay: 20261204)
        ], today: 20261210)
        XCTAssertEqual(QuickRange.book.topics(data), [3, 2, 1])
        XCTAssertEqual(QuickRange.due.topics(data), [1])
        XCTAssertEqual(data.due, [1])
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
