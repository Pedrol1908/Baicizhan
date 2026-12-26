import XCTest
@testable import VocabularyPractice

final class SessionCostTests: XCTestCase {
    func testCachedProgressIsCompleteJSONAcrossAnswersAndCorrections() throws {
        let cards = [VocabularyWord(text: "adapt", meaning: "适应", example: "},\"round\":null\n🌱"),
                     VocabularyWord(text: "adopt", meaning: "采用")]
        var state = StudyState(words: cards)
        XCTAssertNil(RoundArchive(state))
        let id = try XCTUnwrap(state.start(.learning, now: .now))
        let cache = try XCTUnwrap(RoundArchive(state))
        func compare(_ value: StudyState) throws {
            let round = try XCTUnwrap(value.round)
            let encoded = try cache.encode(round)
            let full = try JSONEncoder().encode(value)
            let left = try XCTUnwrap(JSONSerialization.jsonObject(with: full) as? NSDictionary)
            let right = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? NSDictionary)
            XCTAssertEqual(left, right)
            let restored = try JSONDecoder().decode(StudyState.self, from: encoded)
            XCTAssertEqual(restored.words, cards)
            XCTAssertEqual(restored.round?.attempts, round.attempts)
            XCTAssertEqual(restored.round?.current?.id, round.current?.id)
        }
        try compare(state)
        state.answer(cards[1].text, roundID: id)
        try compare(state)
        state.advance(roundID: id, now: .now)
        try compare(state)
        state.answer(cards[0].text, roundID: id)
        state.advance(roundID: id, now: .now)
        try compare(state)
        let unrelated = StudyRound(mode: .review, words: cards, library: cards)
        XCTAssertThrowsError(try cache.encode(unrelated))
    }

    @MainActor func testSameRoundSettingsEditsSurviveBackgroundSaveAndReload() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "practice.json")
        let cards = Array(StarterDeck.words.prefix(4))
        let store = StudyStore(stateURL: url, initialWords: cards)
        let id = try XCTUnwrap(store.begin(.learning))
        store.answer(cards[0].text, roundID: id, backgroundSave: true)
        store.setAutoPronounce(false)
        store.setShowLearningPictures(true)
        store.setGoal(17)
        store.advance(roundID: id, backgroundSave: true)
        let restored = StudyStore(stateURL: url)
        XCTAssertEqual(restored.state.round?.id, id)
        XCTAssertEqual(restored.state.round?.position, 1)
        XCTAssertEqual(restored.state.dailyGoal, 17)
        XCTAssertFalse(restored.state.autoPronounce)
        XCTAssertTrue(restored.state.showLearningPictures)
        XCTAssertEqual(restored.training.insights.rounds[id]?.count, 1)
    }
}
