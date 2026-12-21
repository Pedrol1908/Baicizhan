import XCTest
@testable import VocabularyPractice

final class PracticePerformanceTests: XCTestCase {
    private let word = VocabularyWord(text: "adapt", meaning: "适应")

    func testPlainChoicesKeepWrappingAndBypassOnlyUnstyledLabels() {
        XCTAssertEqual(MeaningLabel.plainLabel(" 适应 "), "适\u{2060}应")
        XCTAssertEqual(MeaningLabel.plainLabel("航行中"), "航行\u{2060}中")
        XCTAssertEqual(MeaningLabel.plainLabel("河"), "河")
        XCTAssertEqual(MeaningLabel.plainLabel("adopt"), "adopt")
        XCTAssertNil(MeaningLabel.plainLabel("n. 森林"))
        XCTAssertNil(MeaningLabel.plainLabel("适应；改编"))
        XCTAssertNil(MeaningLabel.plainLabel("调整、改编"))
    }

    func testIndexPreservesFirstMatchSnapshotsAndArrayEncoding() throws {
        let duplicate = VocabularyWord(id: word.id, text: word.text, meaning: "改编")
        let other = VocabularyWord(text: "adopt", meaning: "采用")
        var list = IndexedWords(wrappedValue: [word, duplicate, other])
        XCTAssertTrue(list.prepare())
        XCTAssertFalse(list.prepare())
        XCTAssertEqual(list.word(word.id), word)
        let old = list
        list.wrappedValue.removeFirst()
        XCTAssertEqual(list.word(word.id), duplicate)
        XCTAssertEqual(old.word(word.id), word)
        XCTAssertTrue(list.prepare())
        XCTAssertNil(list.word(UUID()))
        list.wrappedValue.swapAt(0, 1)
        XCTAssertEqual(list.word(word.id), duplicate)
        let bytes = try JSONEncoder().encode(list)
        XCTAssertEqual(try JSONDecoder().decode([VocabularyWord].self, from: bytes), [other, duplicate])
        var restored = try JSONDecoder().decode(IndexedWords.self, from: bytes)
        XCTAssertTrue(restored.prepare())
        XCTAssertEqual(restored.word(other.id), other)
    }

    func testRestoredCatalogAndImportKeepActiveQuestionIdentity() throws {
        var original = StudyState(words: [word])
        let id = try XCTUnwrap(original.start(.learning, now: Date()))
        let bytes = try JSONEncoder().encode(original)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertNotNil(object["words"] as? [[String: Any]])
        XCTAssertNil(object["offsets"])
        var state = try JSONDecoder().decode(StudyState.self, from: bytes)
        state.restoreWordIdentities()
        let second = VocabularyWord(text: "adopt", meaning: "采用")
        XCTAssertEqual(state.add([word, second]).added, 1)
        XCTAssertEqual(state.word(withID: word.id, in: id), word)
        XCTAssertEqual(state.word(withID: second.id), second)
        state.answer(word.text, roundID: id)
        XCTAssertEqual(state.round?.feedback?.correct, true)
        XCTAssertNil(original.round?.feedback)
        XCTAssertNil(original.word(withID: second.id))
    }

    func testRepeatedLookupsNearEndOfTenThousandWordCatalog() {
        let cards = (0..<10_000).map { VocabularyWord(text: "test\($0)", meaning: "词\($0)") }
        var list = IndexedWords(wrappedValue: cards)
        let ids = (0..<200).map { cards[9_999 - $0 % 100].id }
        let start = ProcessInfo.processInfo.systemUptime
        let linear = ids.compactMap { list.word($0)?.text }
        let built = ProcessInfo.processInfo.systemUptime
        XCTAssertTrue(list.prepare())
        let ready = ProcessInfo.processInfo.systemUptime
        let indexed = ids.compactMap { list.word($0)?.text }
        let stop = ProcessInfo.processInfo.systemUptime
        XCTAssertEqual(linear.count, ids.count)
        XCTAssertEqual(indexed, linear)
        XCTAssertFalse(list.prepare())
        // No timing threshold. Times are diagnostic and only comparable within this run.
        print("LOOKUP_BENCHMARK words=10000 queries=200 linear_ms=\((built-start)*1000) build_ms=\((ready-built)*1000) indexed_ms=\((stop-ready)*1000)")
    }

    func testProgressMatchesPreviousQueueRulesThroughRetriesAndRelaunch() throws {
        let cards = [word, VocabularyWord(text: "adopt", meaning: "采用"),
                     VocabularyWord(text: "forest", meaning: "森林")]
        for mode in [StudyMode.review, .learning] {
            var round = StudyRound(mode: mode, words: cards, library: cards + StarterDeck.words)
            func compare(_ live: StudyRound) {
                let summary = RoundProgress(live)
                let total = live.prompts.filter { !$0.isRetry }.count
                let pending = live.prompts.dropFirst(live.position + (live.feedback?.correct == true ? 1 : 0))
                let remaining = Set(pending.map { "\($0.wordID)/\($0.stage ?? -1)" })
                XCTAssertEqual(summary.total, total)
                XCTAssertEqual(summary.completed, max(0, total - remaining.count))
                XCTAssertEqual(summary.stages.map(\.total).reduce(0, +), total)
                for slice in summary.stages {
                    let rows = pending.filter { $0.stage == slice.id }
                    XCTAssertEqual(slice.waiting, Set(rows.filter(\.isRetry).map(\.wordID)).count)
                    XCTAssertEqual(slice.done, max(0, slice.total - Set(rows.map(\.wordID)).count))
                }
            }
            while let p = round.current, round.attempts < 24 {
                compare(round)
                let card = try XCTUnwrap(cards.first { $0.id == p.wordID })
                let answer = p.kind.selectsEnglish ? card.text : card.meaning
                if round.attempts < 2 {
                    round.answer(try XCTUnwrap(p.distractors.first?.value), word: card)
                } else {
                    round.answer(answer, word: card, usedHint: round.attempts == 4)
                }
                compare(round)
                round = try JSONDecoder().decode(StudyRound.self, from: JSONEncoder().encode(round))
                compare(round)
                round.advance()
            }
            compare(round)
            XCTAssertTrue(round.isFinished)
            XCTAssertEqual(round.progressCompleted, round.progressTotal)
        }
    }

    func testUnstagedProgressCountsDifferentQuestionKindsForOneWord() throws {
        let group = StudyRound(mode: .review, words: [word], library: StarterDeck.words, reviewSpelling: true)
        let json = try JSONEncoder().encode(group)
        var saved = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        var prompts = try XCTUnwrap(saved["prompts"] as? [[String: Any]])
        for n in prompts.indices { prompts[n].removeValue(forKey: "stage") }
        saved["prompts"] = prompts
        var round = try JSONDecoder().decode(StudyRound.self, from: JSONSerialization.data(withJSONObject: saved))
        XCTAssertNil(round.stageTitle)
        XCTAssertEqual(round.progressCompleted, 0)
        XCTAssertEqual(StageSlice.progress(round).map(\.total), [2])
        round.answer(word.meaning, word: word)
        XCTAssertEqual(StageSlice.progress(round).map(\.done), [1])
        round.advance()
        round.answer(word.text, word: word)
        XCTAssertEqual(StageSlice.progress(round).map(\.done), [2])
    }

    func testDrawerRequestsCannotToggleAfterCorrectionOrRepeatedMiss() throws {
        var round = StudyRound(mode: .review, words: [word], library: StarterDeck.words)
        XCTAssertNil(DrawerRequest(true, from: round))
        let wrong = try XCTUnwrap(round.current?.distractors.first?.value)
        round.answer(wrong, word: word)
        let open = try XCTUnwrap(DrawerRequest(true, from: round))
        let close = try XCTUnwrap(DrawerRequest(false, from: round))
        XCTAssertTrue(open.applies(to: round, expanded: false, interrupted: false))
        XCTAssertTrue(close.applies(to: round, expanded: true, interrupted: false))
        XCTAssertFalse(open.applies(to: round, expanded: true, interrupted: false))
        XCTAssertFalse(open.applies(to: round, expanded: false, interrupted: true))
        let prompt = round.current?.id
        round.advance()
        XCTAssertFalse(open.applies(to: round, expanded: false, interrupted: false))
        round.answer(wrong, word: word)
        XCTAssertEqual(prompt, round.current?.id)
        XCTAssertFalse(open.applies(to: round, expanded: false, interrupted: false))
        XCTAssertFalse(close.applies(to: round, expanded: true, interrupted: false))
        XCTAssertNotNil(DrawerRequest(true, from: round))
    }

    func testWarmDifferencesAreDirectionalAndCanBePurged() throws {
        let other = VocabularyWord(text: "adopt", meaning: "采用")
        let prompt = StudyPrompt(wordID: word.id, kind: .meaning, stage: 0,
            plan: [StudyChoice(word, english: false), StudyChoice(other, english: false)])
        for accent in [PracticeAccent.us, .uk] {
            ContrastOffsets.clear()
            ContrastOffsets.prepare(prompt, word: word, accent: accent)
            XCTAssertEqual(WordInsight.changedLetters("Adapt", "adopt"), [2])
            XCTAssertEqual(WordInsight.changedLetters("adopt", "adapt"), [2])
            XCTAssertEqual(WordInsight.changedLetters("stable", "table"), [0])
            XCTAssertTrue(WordInsight.changedLetters("table", "stable").isEmpty)
            XCTAssertEqual(WordInsight.changedLetters("letter", "leter"), [2])
            XCTAssertEqual(ContrastOffsets.sounds("tʃɒp", "tʃp"), [2])
            XCTAssertTrue(ContrastOffsets.sounds("tʃp", "tʃɒp").isEmpty)
            XCTAssertEqual(ContrastOffsets.sounds("dæpt", "dɒpt"), [1])
            XCTAssertEqual(ContrastOffsets.clean("[ /dæpt/ ]"), "dæpt")
        }
        XCTAssertEqual(ContrastOffsets.pronunciation("qxunknown", fallback: "/x/", accent: .us), "x")
        XCTAssertEqual(ContrastOffsets.pronunciation("qxunknown", fallback: "/x/", accent: .uk), "")
        for n in 0...270 { _ = WordInsight.changedLetters("word\(n)", "words") }
        XCTAssertEqual(WordInsight.changedLetters("adapt", "adopt"), [2])
    }
}
