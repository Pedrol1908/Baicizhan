import XCTest
import NaturalLanguage
@testable import VocabularyPractice

final class StudyInsightTests: XCTestCase {
    private let card = VocabularyWord(text: "adapt", meaning: "适应")
    private let other = VocabularyWord(text: "adopt", meaning: "采用", phoneticUS: "/əˈdɑpt/", audioUS: "https://example.invalid/audio")
    private var library: [VocabularyWord] { [card, other] + Array(StarterDeck.words.prefix(2)) }

    func testBundledLexiconAndChangedLetters() throws {
        let adapt = WordInsight.lookup("ADAPT")
        XCTAssertEqual(adapt.f?["p"], "adapted")
        XCTAssertTrue(adapt.d?.contains("adaptation") == true)
        XCTAssertTrue(adapt.s?.contains("adjust") == true)
        XCTAssertEqual(WordInsight.lookup("unhappiness").m?.count, 3)
        XCTAssertEqual(WordInsight.lookup("patient").a, ["impatient"])
        XCTAssertEqual(WordInsight.lookup("run").f?["p"], "ran")
        XCTAssertEqual(WordInsight.lookup("run").f?["d"], "run")
        XCTAssertEqual(WordInsight.lookup("affect").c, [2,3])
        XCTAssertNotNil(adapt.i)
        XCTAssertFalse(adapt.g?.isEmpty ?? true)
        XCTAssertTrue(StarterDeck.words.allSatisfy { (WordInsight.lookup($0.text).p?.count ?? 0) >= 2 })
        XCTAssertNil(WordInsight.lookup("no-word-123").c)
        XCTAssertEqual(WordInsight.changedLetters("adapt", "adopt"), Set([2]))
        XCTAssertEqual(WordInsight.changedLetters("effect", "affect"), Set([0]))
        XCTAssertEqual(WordInsight.changedLetters("economical", "economic"), Set([8,9]))
        XCTAssertTrue(WordInsight.changedLetters("study", "STUDY").isEmpty)
        XCTAssertNotNil(Bundle.main.url(forResource: "StudyLexicon-LICENSE", withExtension: "txt"))
    }

    func testSentenceGrammarAndStudyDates() {
        let parsed = SentenceAnatomy("They began a voyage together.")
        XCTAssertEqual(parsed.subject, "They")
        XCTAssertEqual(parsed.predicate, "began")
        let phrase = SentenceAnatomy("People adapt to change.")
        XCTAssertEqual(phrase.subject, "People")
        XCTAssertEqual(phrase.predicate, "adapt")
        XCTAssertEqual(phrase.prepositional, "to change")
        XCTAssertNil(phrase.object)
        let ambiguous = SentenceAnatomy(words: ["People", "adapt", "to", "change"],
                                        tags: [.verb, nil, .conjunction, .verb])
        XCTAssertEqual(ambiguous.predicate, "adapt")
        XCTAssertEqual(ambiguous.prepositional, "to change")
        let untagged = SentenceAnatomy(words: ["They", "can", "rely", "on", "us"],
                                       tags: Array(repeating: nil, count: 5))
        XCTAssertEqual(untagged.predicate, "can rely")
        XCTAssertEqual(untagged.prepositional, "on us")
        XCTAssertNil(untagged.object)
        XCTAssertNotNil(parsed.note)
        XCTAssertNotNil(SentenceAnatomy("I will call when he arrives.").clause)
        XCTAssertNil(SentenceAnatomy("").predicate)
        let row = AccountTopicRecord(topic: 22, stage: 50000, removed: false, interval: 4,
                                     nextReviewDay: 20260401, lastStudyDay: 20260328)
        XCTAssertEqual(WordMastery.official(row, today: 20260402)?.previous, "5 天前")
        XCTAssertEqual(WordMastery.official(row, today: 20260402)?.level, "待复习")
        let empty = AccountTopicRecord(topic: 45, stage: 0, removed: false, interval: 0, nextReviewDay: 0, lastStudyDay: 0)
        XCTAssertNil(WordMastery.official(empty, today: 20260402))
    }

    func testRecallDelayDoesNotHideCorrectionsOrChangeProgress() {
        var round = StudyRound(mode: .review, words: [card], library: library)
        XCTAssertTrue(RecallDelay.tap.hidesChoices(in: round))
        XCTAssertTrue(RecallDelay.timed.hidesChoices(in: round))
        XCTAssertFalse(RecallDelay.off.hidesChoices(in: round))
        XCTAssertFalse(RecallDelay.tap.hidesChoices(in: StudyRound(mode: .learning, words: [card], library: library)))
        round.answer(other.meaning, word: card)
        XCTAssertTrue(round.showMistakeTip)
        XCTAssertFalse(RecallDelay.tap.hidesChoices(in: round))
        round.advance()
        XCTAssertFalse(RecallDelay.tap.hidesChoices(in: round))
        round.answer(card.meaning, word: card)
        XCTAssertEqual(round.progressCompleted, 0)
        round.advance()
        XCTAssertTrue(RecallDelay.tap.hidesChoices(in: round))
    }

    func testPausedClockAndConfidenceThresholds() {
        var clock = AnswerClock()
        clock.run(true, at: 12)
        clock.run(false, at: 13)
        clock.run(false, at: 99)
        clock.run(true, at: 100)
        XCTAssertEqual(clock.milliseconds(at: 101), 2000)
        var log = StudyInsights()
        var round = StudyRound(mode: .learning, words: [card], library: library)
        let before = round
        round.answer(card.text, word: card)
        log.record(before: before, after: round, word: card, elapsed: 2000)
        XCTAssertEqual(log.rounds[round.id]?.last?.speed, "反应较快")
        log.record(before: before, after: round, word: card, elapsed: 5000)
        XCTAssertEqual(log.rounds[round.id]?.last?.hesitant, false)
        log.record(before: before, after: round, word: card, elapsed: 5001)
        XCTAssertEqual(log.rounds[round.id]?.last?.hesitant, true)
        round.advance()
        let sentence = round
        round.answer(card.meaning, word: card)
        log.record(before: sentence, after: round, word: card, elapsed: 16000)
        XCTAssertNil(log.rounds[round.id]?.last?.ms)
    }

    func testReportDeduplicatesCorrectionsAndSortsWeakWords() throws {
        var round = StudyRound(mode: .review, words: [card,other], library: library)
        var data = StudyInsights()
        func answer(_ word: VocabularyWord, _ text: String, _ elapsed: Int, hint: Bool = false) {
            let old = round
            round.answer(text, word: word, usedHint: hint)
            data.record(before: old, after: round, word: word, elapsed: elapsed)
            round.advance()
        }
        answer(card, other.meaning, 1200)
        answer(card, other.meaning, 3000)
        answer(card, card.meaning, 1900)
        answer(other, other.meaning, 5500)
        let rows = try XCTUnwrap(data.rounds[round.id])
        let report = GroupReport(rows)
        XCTAssertEqual(report.first.count, 2)
        XCTAssertEqual(report.firstAccuracy, 50)
        XCTAssertEqual(report.pairs, 1)
        XCTAssertEqual(report.slow, [other.id])
        XCTAssertEqual(report.weak(in: [other,card]).map(\.id), [card.id,other.id])
        XCTAssertEqual(try XCTUnwrap(report.average), 3.35, accuracy: 0.001)
        XCTAssertEqual(data.previousMistake(word: card.key)?.mistaken, "adopt")
        XCTAssertEqual(data.previousMistake(word: card.key, excluding: rows[0].promptID)?.mistaken, nil)
        var learned = StudyRound(mode: .learning, words: [card], library: library)
        let first = learned
        learned.answer(card.text, word: card, usedHint: true)
        data.record(before: first, after: learned, word: card, elapsed: 8000)
        let hints = GroupReport(try XCTUnwrap(data.rounds[learned.id]))
        XCTAssertEqual(hints.hinted, [card.id])
        XCTAssertTrue(hints.slow.isEmpty)
        XCTAssertTrue(hints.independent.isEmpty)
    }

    @MainActor func testNotesStarsAndGuessesArePrivateAndSurviveRelaunch() async throws {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "study.json")
        let store = StudyStore(stateURL: file, initialWords: library)
        let id = try XCTUnwrap(store.begin(.learning))
        let prompt = try XCTUnwrap(store.state.round?.current)
        store.answer(card.text, roundID: id, elapsedMilliseconds: 9700, responseMS: 1300)
        let progress = try Data(contentsOf: file)
        store.training.toggleStar(card)
        store.training.personal { log in
            log.edit(card, note: "  适应变化  ")
            log.toggleGuess(round: id, prompt: prompt.id)
        }
        let reloaded = StudyStore(stateURL: file).training.insights
        XCTAssertEqual(reloaded.cards[card.key]?.note, "适应变化")
        XCTAssertEqual(reloaded.cards[card.key]?.saved, true)
        let report = GroupReport(try XCTUnwrap(reloaded.rounds[id]))
        XCTAssertEqual(report.guessed, [card.id])
        XCTAssertTrue(report.independent.isEmpty)
        XCTAssertEqual(report.weak(in: library).map(\.id), [card.id])
        XCTAssertEqual(try Data(contentsOf: file), progress)
        XCTAssertTrue(store.state.pendingSync.isEmpty)
        XCTAssertTrue(StudyStore(stateURL: dir.appending(path: "separate.json")).training.insights.cards.isEmpty)
        store.training.toggleStar(card)
        store.training.personal { log in
            log.edit(card, note: "")
            log.toggleGuess(round: id, prompt: prompt.id)
        }
        XCTAssertNil(store.training.insights.cards[card.key])
        XCTAssertEqual(store.training.insights.rounds[id]?.last?.guessed, false)
    }

    func testEarlierTrainingRecordsAndCandidateAudio() throws {
        let original = TrainingRecords()
        let old = try JSONEncoder().encode(original)
        XCTAssertNil(try JSONDecoder().decode(TrainingRecords.self, from: old).insights)
        let choice = StudyChoice(other, english: false)
        var log = TrainingRecords()
        log.register(card, choice: choice, english: false)
        XCTAssertEqual(log.ranked.first?.wrongIPA, other.phoneticUS)
        XCTAssertEqual(log.ranked.first?.wrongAudio, other.audioUS)
    }
}
