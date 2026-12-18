import XCTest
@testable import VocabularyPractice

final class LearningAnalysisTests: XCTestCase {
    let word = VocabularyWord(text: "drift", meaning: "漂移")
    let date = Date(timeIntervalSince1970: 1_760_000_000)

    func testStressKeepsNucleiCodasAndBoundaries() {
        func marked(_ text: String, _ level: Int = 2) -> String {
            String(zip(text, IPAStress.levels(text)).compactMap { $0.1 == level ? $0.0 : nil })
        }
        XCTAssertEqual(marked("/səbˈstænʃəl/"), "ˈstæn")
        XCTAssertEqual(marked("/səbˈstænʃl/"), "ˈstæn")
        XCTAssertEqual(marked("/ˈfeɪtl/"), "ˈfeɪ")
        XCTAssertEqual(marked("əˈdæpt"), "ˈdæpt")
        XCTAssertEqual(marked("/ˌɪnfɝˈmeɪʃən/"), "ˈmeɪ")
        XCTAssertEqual(marked("ˌɪn.fəˈmeɪ.ʃən", 1), "ˌɪn")
        XCTAssertEqual(marked("[ˈkɑː.tən]"), "ˈkɑː")
        XCTAssertEqual(marked("/raɪt/"), "")
    }

    func testSentenceMatchIsBoundedAndPreservesTheText() throws {
        let sentence = "Drift, drift! A snowdrift."
        let hits = SentenceMatch.english(sentence, word: "drift")
        XCTAssertEqual(hits.map { String(sentence[$0]) }, ["Drift","drift"])
        XCTAssertFalse(SentenceMatch.english("They adapted quickly.", word: "adapt").isEmpty)
        XCTAssertEqual(SentenceMatch.english("Adapt, adapting and adapted.", word: "adapt").count, 3)
        let text = "云在天空中漂移。"
        let match = try XCTUnwrap(SentenceMatch.chinese(text, gloss: "n. 趋势；vi. 漂移（随风）"))
        XCTAssertEqual(String(text[match]), "漂移")
        XCTAssertNil(SentenceMatch.chinese(text, gloss: "n. 方向"))
    }

    func testCompleteGlossAndEquivalentSensesCannotCompete() {
        let target = VocabularyWord(text: "focus", meaning: "焦点；中心；集中；重点；援助")
        let repeated = VocabularyWord(text: "help", meaning: "vt. 帮助（某人）")
        let pool = [("apple","苹果"),("fold","折叠"),("dawn","黎明"),("box","盒子")].map {
            VocabularyWord(text: $0.0, meaning: $0.1)
        }
        var planner = StudyOptionPlanner(words: [target], library: pool, previous: [])
        for english in [true, false] {
            let selected = planner.plan(for: target, english: english, preferred: [repeated])
            XCTAssertGreaterThanOrEqual(selected.count, 4)
            XCTAssertFalse(selected.contains { $0.word == repeated.key })
        }
        XCTAssertFalse(StudyMeaning.senseKeys("adj. 明显的").isDisjoint(with: StudyMeaning.senseKeys("显著")))
        XCTAssertTrue(StudyMeaning.senseKeys("允许").isDisjoint(with: StudyMeaning.senseKeys("不允许")))
        XCTAssertTrue(StudyMeaning.senseKeys("适应").isDisjoint(with: StudyMeaning.senseKeys("采用")))
    }

    func testPaceHasMinimumSampleBoundsAndRobustTail() {
        XCTAssertEqual(RecallPace.cutoff(Array(repeating: 7000, count: 11)), 5000)
        XCTAssertEqual(RecallPace.cutoff(Array(repeating: 1300, count: 12)), 2500)
        XCTAssertEqual(RecallPace.cutoff(Array(repeating: 4000, count: 14) + [0, 999999, 28000]), 5000)
        XCTAssertEqual(RecallPace.cutoff(Array(repeating: 18000, count: 60)), 15000)
    }

    func testPaceIsPersonalAndGuessDoesNotTrainIt() throws {
        var data = StudyInsights()
        data.pace = [QuestionKind.meaning.rawValue: Array(repeating: 6000, count: 12)]
        var round = StudyRound(mode: .review, words: [word], library: StarterDeck.words)
        let before = round
        round.answer(word.meaning, word: word)
        data.record(before: before, after: round, word: word, elapsed: 6600)
        let row = try XCTUnwrap(data.rounds[round.id]?.last)
        XCTAssertEqual(row.cutoffMS, 7000)
        XCTAssertFalse(row.hesitant)
        XCTAssertEqual(data.pace?["meaning"]?.count, 13)
        data.toggleGuess(round: round.id, prompt: row.promptID)
        XCTAssertEqual(data.pace?["meaning"]?.count, 12)
        XCTAssertEqual(data.rounds[round.id]?.last?.cutoffMS, 7000)
    }

    func testForgettingCurveUsesFSRS6AndObservedRecall() {
        let fresh = Retention(grade: 3, at: date)
        XCTAssertEqual(fresh.stability, 2.3065, accuracy: 0.00001)
        XCTAssertEqual(fresh.probability(at: date), 1)
        XCTAssertEqual(fresh.probability(at: fresh.threshold), 0.9, accuracy: 0.000001)
        let after = date.addingTimeInterval(604800)
        XCTAssertLessThan(fresh.probability(at: after), 0.9)
        var failed = fresh, passed = fresh
        passed.observe(grade: 3, at: after)
        failed.observe(grade: 1, at: after)
        XCTAssertGreaterThan(passed.stability, fresh.stability)
        XCTAssertLessThan(failed.stability, fresh.stability)
        XCTAssertGreaterThan(failed.difficulty, passed.difficulty)
        XCTAssertEqual(failed.probability(at: after), 1)
        passed.observe(grade: 4, at: date)
        XCTAssertEqual(passed.count, 2)
    }

    func testThreeStagesContributeOneEventAndFiveIndependentScores() throws {
        func event(_ kind: QuestionKind, correct: Bool = true, first: Bool = true) -> StudyMoment {
            StudyMoment(promptID: UUID(), wordID: word.id, wordKey: word.key, when: date,
                        correct: correct, hinted: false, first: first, mistaken: nil, ms: 1800,
                        correction: !first, questionKind: kind)
        }
        var records = TrainingRecords()
        var data = StudyInsights()
        data.rounds[UUID()] = [event(.sentence), event(.audioWord, correct: false), event(.pictureWord),
                               event(.audioWord, first: false)]
        data.rounds[UUID()] = [event(.meaning)]
        records.insights = data
        records.spellings = [SpellingSample(wordID: word.id, key: word.key, when: date, independent: true, promptID: UUID())]
        let result = try XCTUnwrap(records.analysis(at: date)[word.id])
        XCTAssertEqual(result.memory?.count, 2)
        XCTAssertEqual(result.scores.count, 5)
        XCTAssertEqual(result.scores[.listening]?.total, 1)
        XCTAssertEqual(result.scores[.listening]?.percent, 0)
        XCTAssertEqual(result.scores[.spelling]?.percent, 100)
        XCTAssertTrue(records.analysis(at: date.addingTimeInterval(-1)).isEmpty)
        XCTAssertNil(SkillCount().percent)
    }

    func testContextLibraryContainsTwoDistinctSensesAndNoDoubleTap() throws {
        XCTAssertEqual(Set(ContextPairDrill.Example.all.keys), Set(ContextSense.byWord.keys))
        XCTAssertEqual(ContextPairDrill.Example.all.count, 64)
        for card in ContextSense.all {
            var drill = ContextPairDrill(records: TrainingRecords(), preferred: [], only: card.word)
            XCTAssertEqual(drill.deck.count, 2)
            XCTAssertEqual(Set(drill.deck.map(\.meaning)).count, 2)
            XCTAssertEqual(Set(drill.deck.map(\.sentence)).count, 2)
            let q = try XCTUnwrap(drill.current)
            XCTAssertEqual(Set(q.choices).count, 4)
            XCTAssertTrue(try XCTUnwrap(drill.submit(q.meaning, for: q.id)))
            XCTAssertNil(drill.submit(q.meaning, for: q.id))
            drill.advance(q.id)
            XCTAssertNotEqual(drill.current?.id, q.id)
            XCTAssertEqual(drill.correct, 1)
        }
    }

    func testBackupRoundTripExcludesSecretsAndRejectsDamage() throws {
        var data = TrainingRecords()
        let sample = VocabularyWord(text: "note", meaning: "笔记", audioUS: "https://example.invalid/?credential=private")
        data.addToShelf(sample, name: "四级")
        data.insights?.edit(sample, note: "记得复习")
        data.insights?.partial[UUID()] = 3456
        data.lastSync = date
        let raw = try StudyArchive.encode(data, profile: "a")
        let string = String(decoding: raw, as: UTF8.self)
        for secret in ["credential","lastSync","pendingSync","nativeRound","3456.00"] {
            XCTAssertFalse(string.contains(secret))
        }
        let copy = try StudyArchive.decode(raw, profile: "a").records
        XCTAssertEqual(copy.insights?.cards["note"]?.note, "记得复习")
        XCTAssertTrue(copy.insights?.partial.isEmpty == true)
        XCTAssertEqual(copy.shelves?["四级"], ["note"])
        XCTAssertThrowsError(try StudyArchive.decode(raw, profile: "b"))
        let damaged = string.replacingOccurrences(of: "记得复习", with: "无效数据")
        XCTAssertThrowsError(try StudyArchive.decode(Data(damaged.utf8), profile: "a"))
        data.contextPractice = ["note": SkillCount(correct: 2, total: 1)]
        XCTAssertThrowsError(try StudyArchive.encode(data, profile: "a"))
    }

    @MainActor func testRestoreDoesNotTouchProgressOrReplaceServerSnapshot() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = StudyStore(stateURL: root.appending(path: "progress.json"))
        let round = try XCTUnwrap(store.begin(.learning))
        let journal = store.training
        journal.update { $0.lastSync = date }
        let raw = try StudyArchive.encode(journal.records, profile: journal.backupScope)
        journal.update { $0.addToShelf(word, name: "我的词") }
        try journal.restore(StudyArchive.decode(raw, profile: journal.backupScope))
        XCTAssertNil(journal.records.shelves)
        XCTAssertEqual(journal.records.lastSync, date)
        XCTAssertEqual(store.state.round?.id, round)
        try journal.undoRestore()
        XCTAssertEqual(journal.records.shelves?["我的词"], ["drift"])
        XCTAssertEqual(store.state.round?.id, round)
    }

    func testCSVEscapesQuotesAndFormulaPrefixes() {
        var records = TrainingRecords()
        records.spellings = [SpellingSample(wordID: word.id, key: " =1,\"test\"", when: date, independent: false, promptID: UUID())]
        let csv = String(decoding: StudyArchive.csv(records), as: UTF8.self)
        XCTAssertTrue(csv.contains("\"' =1,\"\"test\"\"\""))
        XCTAssertTrue(csv.hasSuffix("\r\n"))
    }
}
