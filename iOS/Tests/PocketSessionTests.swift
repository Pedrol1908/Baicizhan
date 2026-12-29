import XCTest
@testable import VocabularyPractice

final class PocketSessionTests: XCTestCase {
    private var group: StudyReceipt {
        StudyReceipt(id: UUID(), mode: .learning, date: .now, wordCount: 2,
                     attempts: 6, correctAnswers: 6, missedWords: 0, wordIDs: nil)
    }

    func testLocalAndLegacyReceiptsNeverAdvertiseUpload() {
        var receipt = group
        XCTAssertEqual(PocketResultStep.make(receipt, next: nil, signedIn: false, current: false), .home)
        XCTAssertEqual(PocketResultStep.make(receipt, next: .learning, signedIn: false, current: false), .next(.learning))
        receipt.topics = [1, 2]
        XCTAssertEqual(PocketResultStep.make(receipt, next: .learning, signedIn: true, current: true), .home)
    }

    func testPendingReceiptCannotOfferReviewUntilAcknowledgedAndCurrent() {
        var receipt = group
        receipt.topics = [1, 2]
        receipt.nativeRound = NativeRound(id: "pocket-session", bookID: 11, mode: .learning,
                                          day: 1, category: 0, life: 1,
                                          rows: [NativeRoundRow(topic: 1, interval: 0, updatedDay: 1),
                                                 NativeRoundRow(topic: 2, interval: 0, updatedDay: 1)])
        XCTAssertEqual(PocketResultStep.make(receipt, next: .review, signedIn: false, current: true), .home)
        XCTAssertEqual(PocketResultStep.make(receipt, next: .review, signedIn: true, current: true), .retry)
        receipt.synced = true
        XCTAssertEqual(PocketResultStep.make(receipt, next: .review, signedIn: true, current: false), .refresh)
        XCTAssertEqual(PocketResultStep.make(receipt, next: .review, signedIn: true, current: true), .next(.review))
        XCTAssertEqual(PocketResultStep.make(receipt, next: nil, signedIn: true, current: true), .home)
    }

    func testSpellingCorrectionDoesNotIncrementComboOrExposeAnswerWhenPaused() throws {
        let word = VocabularyWord(text: "adapt", meaning: "适应")
        var round = StudyRound(mode: .spelling, words: [word], library: [word])
        let prompt = try XCTUnwrap(round.current)
        let initial = try XCTUnwrap(PocketTurn(round))
        round.answer("adopt", word: word)
        XCTAssertEqual(round.feedback?.correct, false)
        XCTAssertEqual(round.reviewableHistory(for: word).count, 1)
        round.advance()
        XCTAssertEqual(round.current?.id, prompt.id)
        XCTAssertNotEqual(PocketTurn(round), initial)
        XCTAssertTrue(round.reviewableHistory(for: word).isEmpty)
        round.answer("adapt", word: word)
        XCTAssertEqual(round.independentRun, 0)
        XCTAssertEqual(round.progressCompleted, 0)
        round.advance()
        XCTAssertEqual(round.current?.isRetry, true)
        round.answer("adapt", word: word)
        XCTAssertEqual(round.progressCompleted, 1)
        XCTAssertEqual(round.independentRun, 1)
    }
}
