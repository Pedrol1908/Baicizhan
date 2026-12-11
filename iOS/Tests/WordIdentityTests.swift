import XCTest
@testable import VocabularyPractice

final class WordIdentityTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_709_251_200)

    func testRevisitingOfficialTopicKeepsOneIdentityPerBookAndEarlierQuestionText() throws {
        let original = VocabularyWord(text: "notice", meaning: "注意", topicID: 1)
        let changed = VocabularyWord(text: "notice", meaning: "注意到", topicID: 1)
        let learn = AccountStudyGroup(mode: .learning, topics: [1], bookID: 7, studyDay: 20240301)
        let review = AccountStudyGroup(mode: .review, topics: [1], bookID: 7, studyDay: 20240302)
        var state = StudyState(words: [])
        let learnID = try XCTUnwrap(state.start(group: learn, selectedWords: [original]))
        let choices = try XCTUnwrap(state.round?.current).choices
        let reviewID = try XCTUnwrap(state.start(group: review, selectedWords: [changed]))
        XCTAssertEqual(state.words.count, 1)
        XCTAssertEqual(state.words.first?.id, original.id)
        XCTAssertEqual(state.words.first?.meaning, changed.meaning)
        XCTAssertEqual(state.round?.wordIDs, [original.id])
        state.answer(changed.meaning, roundID: reviewID)
        let receipt = try XCTUnwrap(state.advance(roundID: reviewID, now: date))
        XCTAssertEqual(state.progress.count, 1)
        XCTAssertEqual(state.resume(group: learn), learnID)
        XCTAssertEqual(state.round?.current?.choices, choices)
        XCTAssertEqual(state.word(withID: original.id, in: learnID)?.meaning, original.meaning)
        state.answer(original.text, roundID: learnID)
        XCTAssertEqual(state.round?.feedback?.correct, true)

        let next = AccountStudyGroup(mode: .review, topics: [1], bookID: 7, studyDay: 20240303)
        let revision = VocabularyWord(text: "notice", meaning: "察觉", topicID: 1)
        _ = try XCTUnwrap(state.start(group: next, selectedWords: [revision]))
        XCTAssertEqual(state.word(withID: original.id, in: receipt.id)?.meaning, changed.meaning)
        let other = AccountStudyGroup(mode: .review, topics: [1], bookID: 8, studyDay: 20240303)
        _ = try XCTUnwrap(state.start(group: other, selectedWords: [original]))
        XCTAssertEqual(state.words.count, 2)
        XCTAssertNotEqual(state.round?.wordIDs.first, original.id)
        XCTAssertEqual(Set(state.words.compactMap(\.bookID)), Set([7, 8]))

        state.replaceWords([original], bookID: 8)
        XCTAssertEqual(state.words.first?.bookID, 8)
        state.replaceWords([revision], bookID: 7)
        XCTAssertEqual(state.words.first?.id, original.id)
        XCTAssertEqual(state.word(withID: original.id, in: receipt.id)?.meaning, changed.meaning)
    }

    @MainActor
    func testOldIDsMergeByBookEvidenceWithoutRewritingPausedQuestionsOrReceipts() throws {
        struct OldState: Encodable {
            let words: [VocabularyWord]
            let dailyGoal = 10
            let progress: [UUID: WordProgress]
            let receipts: [StudyReceipt]
            let pausedRounds: [String: StudyRound]
        }
        let first = VocabularyWord(text: "safe", meaning: "安全", topicID: 10)
        let second = VocabularyWord(text: "safe", meaning: "保险箱", topicID: 10)
        let otherBook = VocabularyWord(text: "safe", meaning: "可靠", topicID: 10)
        func receipt(_ id: UUID, book: Int32) -> StudyReceipt {
            StudyReceipt(id: UUID(), mode: .learning, date: date, wordCount: 1, attempts: 2, correctAnswers: 1,
                         missedWords: 1, wordIDs: [id], topics: [10], bookID: book, studyDay: 20240301, synced: true)
        }
        let receipts = [receipt(first.id, book: 1), receipt(second.id, book: 1), receipt(otherBook.id, book: 2)]
        let yesterday = WordProgress(level: 1, lastStudied: date.addingTimeInterval(-86_400), due: date)
        let newer = WordProgress(level: 3, lastStudied: date, due: date.addingTimeInterval(86_400))
        var paused = StudyRound(mode: .review, words: [second], library: [second, otherBook],
                                topics: [10], bookID: 1, studyDay: 20240301)
        let prompt = try XCTUnwrap(paused.current)
        let wrong = try XCTUnwrap(prompt.choices.first { $0 != second.meaning })
        paused.answer(wrong, word: second)
        let fixture = OldState(words: [first, second, otherBook],
                               progress: [first.id: yesterday, second.id: newer, otherBook.id: yesterday],
                               receipts: receipts, pausedRounds: ["review": paused])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try JSONEncoder().encode(fixture).write(to: file)
        let store = StudyStore(stateURL: file)
        XCTAssertNil(store.alert)
        XCTAssertEqual(store.state.words.count, 2)
        XCTAssertEqual(store.state.progress.count, 2)
        XCTAssertEqual(store.state.progress[first.id]?.due, newer.due)
        XCTAssertNil(store.state.progress[second.id])
        XCTAssertEqual(store.state.receipts.map(\.wordIDs), receipts.map(\.wordIDs))
        XCTAssertEqual(store.state.receipts.map(\.correctAnswers), [1, 1, 1])
        XCTAssertEqual(store.state.word(withID: second.id, in: receipts[1].id)?.meaning, second.meaning)

        let group = AccountStudyGroup(mode: .review, topics: [10], bookID: 1, studyDay: 20240301)
        XCTAssertEqual(store.resume(group: group), paused.id)
        XCTAssertEqual(store.state.round?.current?.id, prompt.id)
        XCTAssertEqual(store.state.round?.current?.choices, prompt.choices)
        XCTAssertEqual(store.state.round?.feedback?.response, wrong)
        store.advance(roundID: paused.id)
        store.answer(second.meaning, roundID: paused.id)
        XCTAssertEqual(store.state.round?.feedback?.correct, true)
        store.advance(roundID: paused.id)
        store.answer(second.meaning, roundID: paused.id)
        let done = try XCTUnwrap(store.advance(roundID: paused.id))
        XCTAssertEqual(done.wordIDs, [second.id])
        let reopened = StudyStore(stateURL: file)
        XCTAssertEqual(reopened.state.words.count, 2)
        XCTAssertEqual(reopened.state.progress.count, 2)
        XCTAssertNil(reopened.state.progress[second.id])
        XCTAssertEqual(reopened.state.word(withID: second.id, in: done.id)?.meaning, second.meaning)
    }
}
