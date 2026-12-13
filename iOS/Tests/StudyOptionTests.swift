import XCTest
@testable import VocabularyPractice

final class StudyOptionTests: XCTestCase {
    private func card(_ number: Int) -> VocabularyWord {
        VocabularyWord(text: "term\(number)", meaning: "释义\(number)", topicID: Int32(number))
    }

    private func assertDifferent(_ a: StudyPrompt, _ b: StudyPrompt,
                                 file: StaticString = #filePath, line: UInt = #line) {
        for current in b.distractors {
            XCTAssertFalse(a.distractors.contains { $0.conflicts(with: current) }, file: file, line: line)
        }
    }

    func testV2SimilarReferencesAreValidatedAndKeepServerOrder() async throws {
        func ref(_ id: Int64, _ word: String) -> PlanValue {
            .fields([1: .number(id), 2: .number(5), 3: .binary(Data(word.utf8))])
        }
        let rows: [PlanValue] = [ref(1, "self"), ref(-1, "invalid"), ref(2, "  "), ref(2, " spare "),
                                 ref(3, "SPARE"), ref(4, "TERM1"), ref(2, "sameID"), .other, ref(9, "nine")]
        let key = OfficialRoadmapTopic(topicID: 1, wordLevelID: 5, tagID: 0)
        let service = OfficialLibraryService { _ in
            let basic: PlanValue = .fields([1: .number(1), 2: .binary(Data("term1".utf8))])
            return .fields([0: .fields([2: .fields([1: basic]), 5: .list(rows)])])
        }
        let resource = try await service.resource(for: key)
        XCTAssertEqual(resource?.similarWords.map(\.topicID), [2, 9])
        XCTAssertEqual(resource?.similarWords.first?.word, "spare")
        XCTAssertEqual(resource?.similarWords.first?.wordLevelID, 5)
        let missing = OfficialLibraryService { _ in .fields([5: .boolean(true)]) }
        let partial = try await missing.resource(for: key, fallbackWord: "term1")
        XCTAssertEqual(partial?.similarWords, [])
        let other = OfficialLibraryService { _ in
            .fields([2: .fields([1: .fields([1: .number(12)])]), 5: .list(rows)])
        }
        let mismatch = try await other.resource(for: key, fallbackWord: "term1")
        XCTAssertNil(mismatch)
    }

    func testLimitedDefinitionsDoNotBreakEnglishOrIntroduceEmptyChineseOptions() async throws {
        let refs = [OfficialSimilarWord(topicID: 30, wordLevelID: 5, word: "term30")]
        let service = OfficialLibraryService { _ in throw PlanError.rateLimited }
        let words = (1...8).map(card)
        let options = try await service.studyOptions(for: words, similar: [1: refs], roadmap: [],
                                                     cached: [], style: .confusable, allowFetch: true)
        let session = StudyRound(mode: .learning, words: [words[0]], library: words, optionPool: options)
        XCTAssertTrue(session.prompts[0].choices.contains("term30"))
        XCTAssertFalse(session.prompts[1].choices.contains(""))
        XCTAssertEqual(session.prompts[1].choices.count, 4)
        let expired = OfficialLibraryService { _ in throw PlanError.expired }
        do {
            _ = try await expired.studyOptions(for: words, similar: [1: refs], roadmap: [],
                                               cached: [], style: .confusable, allowFetch: true)
            XCTFail("Session expiry must not be ignored")
        } catch PlanError.expired {}
    }

    func testBothModesAvoidRepeatedWordsAcrossStagesAndAfterRestoring() throws {
        let words = (1...10).map(card)
        let shared = (21...23).map(card)
        let pool = StudyOptionPool(similar: Dictionary(uniqueKeysWithValues: words.map { ($0.topicID!, shared) }))
        for mode in [StudyMode.learning, .review] {
            let built = StudyRound(mode: mode, words: words, library: words, optionPool: pool)
            var session = try JSONDecoder().decode(StudyRound.self, from: JSONEncoder().encode(built))
            XCTAssertEqual(session.current?.distractors.compactMap(\.topic), [21, 22, 23])
            var previous: StudyPrompt?
            while let prompt = session.current {
                let target = try XCTUnwrap(words.first { $0.id == prompt.wordID })
                XCTAssertEqual(prompt.visibleChoices(for: target).count, 4)
                if let previous { assertDifferent(previous, prompt) }
                previous = prompt
                session.answer(prompt.kind.selectsEnglish ? target.text : target.meaning, word: target)
                session.advance()
            }
            XCTAssertEqual(session.progressCompleted, mode == .review ? 10 : 30)
        }
    }

    func testCollisionOnIDHeadwordOrDisplayedMeaningUsesFreshBookAlternatives() throws {
        let words = (1...12).map(card)
        let collisions = [
            VocabularyWord(text: "different", meaning: "其他", topicID: 21),
            VocabularyWord(text: "TeRm22", meaning: "新", topicID: 90),
            VocabularyWord(text: "another", meaning: " 释义23\n", topicID: 91)
        ]
        let pool = StudyOptionPool(similar: [1: (21...23).map(card), 2: collisions])
        let session = StudyRound(mode: .review, words: Array(words.prefix(2)), library: words, optionPool: pool)
        assertDifferent(session.prompts[0], session.prompts[1])
        XCTAssertTrue(session.prompts[1].distractors.allSatisfy { ($0.topic ?? 0) <= 12 })
    }

    func testCorrectionKeepsOptionsButInsertingRetryChecksActualNeighbour() throws {
        let words = (1...11).map(card)
        let same = (21...23).map(card)
        var session = StudyRound(mode: .review, words: Array(words.prefix(3)), library: words,
                                 optionPool: StudyOptionPool(similar: [1: same, 3: same]))
        let first = try XCTUnwrap(session.current)
        session.answer("释义21", word: words[0])
        session.advance()
        let correction = try XCTUnwrap(session.current)
        XCTAssertEqual(Set(first.choices), Set(correction.choices))
        XCTAssertTrue(zip(first.choices, correction.choices).allSatisfy { $0.0 != $0.1 })
        for word in words.prefix(3) {
            session.answer(word.meaning, word: word)
            session.advance()
        }
        let retry = try XCTUnwrap(session.current)
        XCTAssertTrue(retry.isRetry)
        assertDifferent(session.prompts[2], retry)
        XCTAssertTrue(retry.choices.contains(words[0].meaning))
        XCTAssertEqual(session.progressCompleted, 2)
        session.answer(words[0].meaning, word: words[0])
        session.advance()
        XCTAssertTrue(session.isFinished)
    }

    func testSettingsAreIndependentAndSavedGroupsKeepTheirOriginalOptions() throws {
        let target = card(1)
        let learning = AccountStudyGroup(mode: .learning, topics: [1], bookID: 7, studyDay: 20261213)
        let review = AccountStudyGroup(mode: .review, topics: [1], bookID: 7, studyDay: 20261213)
        let pool = StudyOptionPool(similar: [1: (21...23).map(card)], supplement: (2...12).map(card))
        var state = StudyState(words: [])
        XCTAssertEqual(state.distractorStyle(for: .review), .confusable)
        XCTAssertEqual(state.distractorStyle(for: .learning), .confusable)
        state.setDistractorStyle(.random, for: .review)
        let id = try XCTUnwrap(state.start(group: learning, selectedWords: [target], optionPool: pool))
        let original = try XCTUnwrap(state.round?.current)
        XCTAssertEqual(original.distractors.compactMap(\.topic), [21, 22, 23])
        state = try JSONDecoder().decode(StudyState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(state.distractorStyle(for: .review), .random)
        XCTAssertEqual(state.distractorStyle(for: .learning), .confusable)
        XCTAssertNotNil(state.start(group: review, selectedWords: [target], optionPool: pool))
        let random = try XCTUnwrap(state.round?.current)
        XCTAssertTrue(random.distractors.allSatisfy { (2...12).contains(Int($0.topic ?? 0)) })
        state.setDistractorStyle(.random, for: .learning)
        XCTAssertEqual(state.start(group: learning, selectedWords: [target]), id)
        XCTAssertEqual(state.round?.current?.choices, original.choices)
        XCTAssertEqual(state.words.count, 1)
    }

    func testSmallGroupsBorrowOnlyFromCurrentBookAndRememberGroupBoundary() throws {
        var state = StudyState(words: [])
        let library = (1...10).map(card)
        state.replaceWords(library, bookID: 7)
        let unrelated = AccountStudyGroup(mode: .review, topics: [90], bookID: 8, studyDay: 20261213)
        XCTAssertNotNil(state.start(group: unrelated, selectedWords: [card(90)]))
        let pool = StudyOptionPool(similar: [1: (4...6).map(card), 2: (4...6).map(card)])
        var previous: StudyPrompt?
        for item in library.prefix(2) {
            let group = AccountStudyGroup(mode: .review, topics: [item.topicID!], bookID: 7, studyDay: 20261213)
            let id = try XCTUnwrap(state.start(group: group, selectedWords: [item], optionPool: pool))
            let prompt = try XCTUnwrap(state.round?.current)
            XCTAssertTrue(prompt.distractors.allSatisfy { (1...10).contains(Int($0.topic ?? 0)) })
            if let previous { assertDifferent(previous, prompt) }
            state.answer(item.meaning, roundID: id)
            XCTAssertNotNil(state.advance(roundID: id, now: .now))
            previous = prompt
        }
        let tiny = Array(library.prefix(4))
        let session = StudyRound(mode: .review, words: tiny, library: tiny)
        for prompt in session.prompts {
            XCTAssertEqual(Set(prompt.choices), Set(tiny.map(\.meaning)))
        }
    }

    func testSharedTrioDoesNotAlternateAcrossThirtyQuestionsInEitherMode() throws {
        let library = (1...50).map(card)
        let targets = Array(library.prefix(10))
        let trio = (101...103).map(card)
        let pool = StudyOptionPool(similar: Dictionary(uniqueKeysWithValues: targets.map { ($0.topicID!, trio) }))
        for style in [DistractorStyle.confusable, .random] {
            let session = StudyRound(mode: .learning, words: targets, library: library,
                                     distractorStyle: style, optionPool: pool)
            XCTAssertEqual(session.prompts.count, 30)
            var uses: [Int32: Int] = [:]
            var byTarget: [UUID: Set<Int32>] = [:]
            for (offset, prompt) in session.prompts.enumerated() {
                let topics = Set(prompt.distractors.compactMap(\.topic))
                XCTAssertEqual(topics.count, 3)
                if style == .random { XCTAssertTrue(topics.allSatisfy { $0 <= 50 }) }
                for earlier in session.prompts[..<offset].suffix(5) { assertDifferent(earlier, prompt) }
                XCTAssertTrue(byTarget[prompt.wordID, default: []].isDisjoint(with: topics))
                byTarget[prompt.wordID, default: []].formUnion(topics)
                for id in topics { uses[id, default: 0] += 1 }
                if offset == 9 { XCTAssertEqual(uses.count, 30) }
            }
            XCTAssertGreaterThanOrEqual(uses.count, 48)
            XCTAssertLessThanOrEqual(uses.values.max() ?? 0, 3)
        }
    }

    func testLearningRotatesLongOfficialListAcrossAllThreeStages() throws {
        let target = card(1)
        let refs = (41...49).map(card)
        let round = StudyRound(mode: .learning, words: [target], library: (1...24).map(card),
                               optionPool: StudyOptionPool(similar: [1: refs]))
        let selected = round.prompts.flatMap(\.distractors).compactMap(\.topic)
        XCTAssertEqual(selected.count, 9)
        XCTAssertEqual(Set(selected), Set(refs.compactMap(\.topicID)))
    }

    func testWarmCacheStillSamplesNewBookWordsAndSkipsRecentlyShownTopics() async throws {
        let roadmap = (1...150).map { OfficialRoadmapTopic(topicID: Int32($0), wordLevelID: 7, tagID: 1) }
        let warm = (1...24).map(card)
        let recent = Set((25...54).map { Int32($0) })
        for style in [DistractorStyle.confusable, .random] {
            var calls = 0
            let service = OfficialLibraryService { query in
                guard case .wordMeta(let keys) = query else { throw PlanError.invalidData }
                calls += 1
                XCTAssertLessThanOrEqual(keys.count, 10)
                return .list(keys.map { key in
                    .fields([1: .fields([1: .number(Int64(key.topicID))]),
                             2: .binary(Data("term\(key.topicID)".utf8)),
                             3: .binary(Data("释义\(key.topicID)".utf8))])
                })
            }
            let pool = try await service.studyOptions(for: Array(warm.prefix(10)), similar: [:], roadmap: roadmap,
                                                      cached: warm, style: style, allowFetch: true, recentTopics: recent)
            let sampled = Set(pool.supplement.compactMap(\.topicID))
            XCTAssertEqual(calls, 4)
            XCTAssertEqual(sampled.count, 40)
            XCTAssertTrue(sampled.allSatisfy { (55...150).contains(Int($0)) })
        }
    }

    func testSpellingAndReopeningTheStoreDoNotErasePreviousGroupRotation() throws {
        let words = (1...70).map(card)
        let targets = Array(words.prefix(10))
        let group = AccountStudyGroup(mode: .review, topics: targets.compactMap(\.topicID),
                                      bookID: 7, studyDay: 20261213)
        var state = StudyState(words: [])
        state.replaceWords(words, bookID: 7)
        state.reviewSpelling = true
        let session = try XCTUnwrap(state.start(group: group, selectedWords: targets))
        let prompts = try XCTUnwrap(state.round).prompts
        let shown = Set(prompts.flatMap(\.distractors).compactMap(\.topic))
        XCTAssertEqual(shown.count, 30)
        for prompt in prompts {
            let word = try XCTUnwrap(state.word(withID: prompt.wordID, in: session))
            state.answer(prompt.kind == .spelling ? word.text : word.meaning, roundID: session)
            state.advance(roundID: session, now: .now)
        }
        state = try JSONDecoder().decode(StudyState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(state.recentDistractors(bookID: 7).count, 30)
        XCTAssertTrue(state.recentDistractors(bookID: 8).isEmpty)
        let next = AccountStudyGroup(mode: .learning, topics: group.topics, bookID: 7, studyDay: 20261214)
        XCTAssertNotNil(state.start(group: next, selectedWords: targets))
        let firstStage = try XCTUnwrap(state.round).prompts.prefix(10)
        XCTAssertTrue(shown.isDisjoint(with: Set(firstStage.flatMap(\.distractors).compactMap(\.topic))))
    }
}
