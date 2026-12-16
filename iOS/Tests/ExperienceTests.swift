import XCTest
@testable import VocabularyPractice

final class ExperienceTests: XCTestCase {
    func testGroupedMeaningsOnlyChangeTheDisplay() throws {
        let fatal = VocabularyWord(text: "fatal", meaning: "adj. 致命的；adj. 毁灭性的；灾难性的；严重的；无效的")
        XCTAssertEqual(fatal.studyMeaning, "adj. 致命的、毁灭性的、灾难性的、严重的")
        XCTAssertEqual(StudyMeaning.compact("n. 证据；v. 表明；n. 证明；v. 说明"), "n. 证据、证明；v. 表明、说明")
        let library = [fatal] + Array(StarterDeck.words.prefix(3))
        var round = StudyRound(mode: .review, words: [fatal], library: library)
        let card = try XCTUnwrap(round.current)
        XCTAssertEqual(card.title(for: fatal.meaning, word: fatal), "adj. 致命的、毁灭性的")
        round.answer(fatal.meaning, word: fatal)
        XCTAssertEqual(round.feedback?.correct, true)
        XCTAssertEqual(round.feedback?.expected, fatal.meaning)
    }

    func testSubjectTagsRetainUniqueSensesWithoutRepeatingPlainGlosses() {
        let metal = "n. 金属；【物】金属；v. 用金属包；用碎石修筑"
        XCTAssertEqual(StudyMeaning.compact(metal, limit: 2), "n. 金属；v. 用金属包")
        XCTAssertEqual(StudyMeaning.compact("n. 【物】金属；金属；[化] 金属；【医】金属中毒"), "n. 金属、【医】金属中毒")
        XCTAssertEqual(StudyMeaning.compact("n. 【物】金属；v. 金属"), "n. 【物】金属；v. 金属")
    }

    func testTwoSenseCollisionExpandsWithoutChangingKeysOrCorrection() throws {
        let target = VocabularyWord(text: "aqua", meaning: "n. 水；液体；浅绿色")
        let neighbor = VocabularyWord(text: "aqua2", meaning: "n. 水；液体；溶液")
        let library = [target, neighbor] + Array(StarterDeck.words.prefix(2))
        var round = StudyRound(mode: .review, words: [target], library: library)
        let card = try XCTUnwrap(round.current)
        XCTAssertEqual(card.title(for: target.meaning, word: target), "n. 水、液体、浅绿色")
        XCTAssertEqual(card.visibleChoices(for: target).count, 4)
        round.answer(neighbor.meaning, word: target)
        round.advance()
        let restored = try JSONDecoder().decode(StudyRound.self, from: JSONEncoder().encode(round))
        XCTAssertEqual(restored.current?.labels, card.labels)
        XCTAssertEqual(Set(restored.current?.choices ?? []), Set(card.choices))
        XCTAssertEqual(restored.progressCompleted, 0)
    }

    private func moment(_ word: VocabularyWord, _ wrong: String? = nil, ms: Int = 700,
                        guessed: Bool = false, first: Bool = true) -> StudyMoment {
        StudyMoment(promptID: UUID(), wordID: word.id, wordKey: word.key, when: Date(),
                    correct: wrong == nil, hinted: false, first: first, mistaken: wrong, ms: ms, guessed: guessed)
    }

    func testAdaptiveTiersRespectBookIdentityAndFirstAttempts() throws {
        let target = VocabularyWord(text: "adapt", meaning: "v. 适应")
        let twin = VocabularyWord(text: "adapt", meaning: "v. 改编")
        let good = moment(target)
        XCTAssertEqual(OptionProfile(recent: []).level, .initial)
        XCTAssertEqual(OptionProfile(recent: [good]).level, .grammar)
        XCTAssertEqual(OptionProfile(recent: [good,good]).level, .soundAndSpelling)
        XCTAssertEqual(OptionProfile(recent: [good,good,good]).level, .related)
        XCTAssertEqual(OptionProfile(recent: [moment(target, guessed: true),good]).level, .initial)
        XCTAssertEqual(OptionProfile(recent: [moment(target, ms: 5200),good]).level, .initial)
        var insights = StudyInsights()
        insights.rounds[UUID()] = [moment(twin, "alter"), moment(target, "adopt"), moment(target, first: false)]
        let profile = try XCTUnwrap(OptionProfile.profiles(for: [target], in: insights)[target.id])
        XCTAssertEqual(profile.mistaken, ["adopt": 1])
        XCTAssertEqual(profile.level, .initial)
    }

    func testAdaptiveRankingPrefersMatchingPartFormSoundThenMeaning() {
        let word = VocabularyWord(text: "adapt", meaning: "v. 适应", phoneticUS: "/ədæpt/")
        func score(_ term: String, _ label: String, _ count: Int, ipa: String? = nil) -> Int {
            let profile = OptionProfile(recent: Array(repeating: moment(word), count: count))
            let candidate = VocabularyWord(text: term, meaning: label, phoneticUS: ipa)
            return profile.priority(for: StudyChoice(word, english: false))(StudyChoice(candidate, english: false), 1)
        }
        XCTAssertLessThan(score("cook", "v. 烹调", 1), score("pool", "n. 池塘", 1))
        XCTAssertLessThan(score("adopt", "v. 采纳", 2), score("cook", "v. 烹调", 2))
        XCTAssertLessThan(score("test", "n. 测试", 2, ipa: "/ədɑpt/"), score("cook", "v. 烹调", 2))
        XCTAssertLessThan(score("adjust", "v. 调整", 3), score("adopt", "v. 采纳", 3))
    }

    func testRealMischoiceRotatesAndLeavesOfficialOrderAlone() throws {
        let target = VocabularyWord(text: "affect", meaning: "v. 影响", topicID: 1)
        let other = VocabularyWord(text: "effect", meaning: "n. 结果", topicID: 2)
        let cards = [target,other] + StarterDeck.words
        var log = StudyInsights()
        log.rounds[UUID()] = [moment(target, "effect")]
        func round(_ previous: [StudyChoice]) -> StudyRound {
            StudyRound(mode: .review, words: [target,other], library: cards, topics: [1,2],
                       previousDistractors: previous, optionHistory: log)
        }
        let built = round([])
        let shown = try XCTUnwrap(built.current).distractors
        XCTAssertEqual(shown.first?.word, "effect")
        XCTAssertEqual(built.topics, [1,2])
        XCTAssertEqual(built.prompts.map(\.wordID), [target.id, other.id])
        XCTAssertTrue(try XCTUnwrap(round(shown).current).distractors.allSatisfy { $0.word != "effect" })
        let outside = VocabularyWord(text: "outside", meaning: "外面")
        let random = StudyRound(mode: .review, words: [target], library: cards, distractorStyle: .random,
                                optionPool: .init(similar: [1:[outside]]), optionHistory: log)
        XCTAssertFalse(random.prompts[0].distractors.contains { $0.word == outside.key })
    }

    func testExpandableCuesUseAvailableEvidenceAndRealMistakes() {
        let word = VocabularyWord(text: "adapt", meaning: "适应")
        let rows = MemoryCue.more(for: word, primary: MemoryCue.tip(for: word), pastError: "adopt")
        XCTAssertTrue(rows.contains { $0.contains("上次误选 adopt") })
        XCTAssertTrue(rows.contains { $0.contains("构词提示") })
        XCTAssertTrue(rows.contains { $0.contains("常用搭配") })
        XCTAssertTrue(rows.contains { $0.contains("义项样本") })
        XCTAssertTrue(MemoryCue.tip(for: VocabularyWord(text: "fatal", meaning: "致命的")).contains("fatal accident"))
        XCTAssertTrue(MemoryCue.tip(for: VocabularyWord(text: "address", meaning: "地址")).contains("shortage"))
        let unknown = VocabularyWord(text: "xyzxyzzy", meaning: "虚构词")
        XCTAssertTrue(MemoryCue.more(for: unknown, primary: "", pastError: nil).isEmpty)
    }

    func testVoicePreferencesAndOldProgress() throws {
        let empty = StudyState(words: [])
        let old = try JSONEncoder().encode(empty)
        var state = try JSONDecoder().decode(StudyState.self, from: old)
        XCTAssertTrue(state.playsAutomatically && state.allowsReplay)
        state.automaticVoice = false
        XCTAssertTrue(!state.playsAutomatically && state.allowsReplay)
        state.manualVoice = false
        XCTAssertFalse(state.hasPracticeVoice)
        state.automaticVoice = true
        XCTAssertTrue(state.playsAutomatically && !state.allowsReplay)
        state.autoPronounce = false
        XCTAssertFalse(state.hasPracticeVoice)
        let restored = try JSONDecoder().decode(StudyState.self, from: JSONEncoder().encode(state))
        XCTAssertFalse(restored.hasPracticeVoice)
        let us = VocabularyWord(text: "ask", meaning: "问", audioUS: "us")
        XCTAssertEqual(PracticeAccent.us.recording(us), "us")
        XCTAssertNil(PracticeAccent.uk.recording(us))
        XCTAssertEqual(PracticeAccent.uk.language, "en-GB")
    }

    func testWarmupSelectsNextTwoCardsAndRespectsSwitches() throws {
        let words = (1...4).map { i in
            VocabularyWord(text: "w\(i)", meaning: "词\(i)", audioUS: "https://example.org/us\(i)",
                           audioUK: "https://example.org/uk\(i)", imageURL: "https://example.org/p\(i)")
        }
        var state = StudyState(words: words)
        state.showLearningPictures = true
        let round = StudyRound(mode: .learning, words: words, library: words)
        let paths = PracticeAsset.upcoming(round, state: state, accent: .uk).map { $0.url.lastPathComponent }
        XCTAssertEqual(paths, ["p2","uk2","p3","uk3"])
        state.showLearningPictures = false
        state.manualVoice = false
        XCTAssertEqual(PracticeAsset.upcoming(round, state: state, accent: .us).count, 2)
        state.automaticVoice = false
        XCTAssertTrue(PracticeAsset.upcoming(round, state: state, accent: .uk).isEmpty)
    }

    private actor FetchCount {
        var count = 0
        func called() { count += 1 }
    }

    func testCacheCoalescesRequestsAndRejectsBadContent() async throws {
        let counter = FetchCount()
        let media = PracticeMedia { url in
            await counter.called()
            try await Task.sleep(for: .milliseconds(20))
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                 headerFields: ["Content-Type": "audio/mpeg", "Cache-Control": url.path == "/private" ? "no-store" : "max-age=60"])!
            return (Data([1,2,3]), response)
        }
        let audio = try XCTUnwrap(PracticeAsset.audioLink("https://example.org/public"))
        async let a = media.load(audio)
        async let b = media.load(audio)
        let result = try await (a,b)
        XCTAssertEqual(result.0,result.1)
        _ = try await media.load(audio)
        let once = await counter.count
        XCTAssertEqual(once, 1)
        await media.reset()
        _ = try await media.load(audio)
        let hidden = try XCTUnwrap(PracticeAsset.audioLink("https://example.org/private"))
        await media.warm([hidden,hidden])
        let total = await counter.count
        XCTAssertEqual(total, 4)
        do {
            _ = try await media.load(.image(audio.url))
            XCTFail("Invalid image accepted")
        } catch { XCTAssertEqual((error as? URLError)?.code, .cannotDecodeContentData) }
        XCTAssertNil(PracticeAsset.audioLink("http://example.org/plain"))
    }

    func testAllContextCardsAndResultsAreUnambiguous() throws {
        XCTAssertEqual(ContextSense.all.count, 64)
        XCTAssertEqual(Set(ContextSense.all.map(\.word)).count, 64)
        for card in ContextSense.all {
            XCTAssertEqual(Set(card.meanings).count, 4)
            XCTAssertTrue(card.en.lowercased().contains(card.word))
            XCTAssertFalse(card.zh.isEmpty || card.clue.isEmpty)
        }
        var session = ContextSession(cards: ContextSense.all)
        XCTAssertEqual(session.questions.count, 8)
        for index in 0..<8 {
            let card = try XCTUnwrap(session.current).card
            XCTAssertNil(session.choose("unknown", for: card.id))
            XCTAssertEqual(session.choose(index == 0 ? card.common : card.sense, for: card.id), index != 0)
            XCTAssertNil(session.choose(card.sense, for: card.id))
            session.advance()
        }
        XCTAssertNil(session.current)
        XCTAssertEqual(session.errors.count, 1)
        XCTAssertEqual(ContextSession(cards: session.errors).questions.count, 1)
    }

    @MainActor func testContextScoresAreLocalAndReopenByProfile() throws {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "progress.json")
        let store = StudyStore(stateURL: url)
        _ = try XCTUnwrap(store.begin(.learning))
        let before = try Data(contentsOf: url)
        store.training.log("熟词僻义", count: 1, sense: "book")
        XCTAssertEqual(store.training.records.senseScores?["book"]?.missed, true)
        store.training.log("熟词僻义", correct: 1, count: 1, sense: "book")
        let next = StudyStore(stateURL: url)
        let score = try XCTUnwrap(next.training.records.senseScores?["book"])
        XCTAssertEqual(score.correct, 1)
        XCTAssertEqual(score.attempts, 2)
        XCTAssertFalse(score.missed)
        XCTAssertTrue(next.state.pendingSync.isEmpty)
        XCTAssertEqual(try Data(contentsOf: url), before)
        XCTAssertNil(StudyStore(stateURL: dir.appending(path: "other.json")).training.records.senseScores)
    }
}
