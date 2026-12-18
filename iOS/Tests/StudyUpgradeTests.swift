import XCTest
@testable import VocabularyPractice

final class StudyUpgradeTests: XCTestCase {
    let first = VocabularyWord(text: "adapt", meaning: "适应")
    let second = VocabularyWord(text: "adopt", meaning: "采用")

    func testSourcesAreBundledAndDerivationsReconstructEveryWord() throws {
        XCTAssertEqual(WordSource.roots.count, 7695)
        XCTAssertTrue(WordSource.roots.allSatisfy { $0.value.count == 3 && $0.value.joined() == $0.key })
        XCTAssertEqual(WordSource.roots["nonsense"], ["non", "sense", ""])
        XCTAssertEqual(WordSource.roots["careless"], ["", "care", "less"])
        XCTAssertTrue(WordSource.lookup("ADAPT")?.zh?.contains("适应") == true)
        XCTAssertNil(WordSource.lookup("random-non-entry-000"))
        XCTAssertGreaterThan(WordSource.all.values.filter { $0.use != nil }.count, 10000)
        XCTAssertNotNil(Bundle.main.url(forResource: "MorphyNet-LICENSE", withExtension: "txt"))
    }

    func testContrastDoesNotReplaceTheQuestionWithADifferentPartOfSpeech() throws {
        let source = try XCTUnwrap(WordSource.lookup("substantial"))
        XCTAssertEqual(source.pos, "adj")
        XCTAssertNotNil(source.usage(for: "adj. 重要的"))
        XCTAssertNil(source.usage(for: "n. 重要材料"))
        let entry = VocabularyWord(text: "substantial", meaning: "adj. 可观的", example: source.use)
        var data = TrainingRecords()
        data.register(entry, choice: StudyChoice(second, english: false), english: false)
        let pair = try XCTUnwrap(data.ranked.first)
        XCTAssertEqual(pair.meaning, entry.studyMeaning)
        XCTAssertEqual(pair.targetExample, source.use)
    }

    @MainActor func testContextMatchesWholeTokens() {
        XCTAssertNil(PaperExamples.find("adapt", in: ["They adapted the story."]))
        XCTAssertEqual(PaperExamples.find("ADAPT", in: ["We adapt to change."]), "We adapt to change.")
    }

    func testFullChineseGlossCannotRevealEnglishSpelling() {
        let text = GlossPreview.safe("adj. 可观的（substantial）；显著的；n. 真实的")
        XCTAssertEqual(text, "可观的；显著的； 真实的")
        XCTAssertNil(GlossPreview.safe("adj. substantial"))
        XCTAssertFalse(GlossPreview.safe("adapt 适应 / adopt 领养")!.contains("adapt"))
    }

    func testAutoAdvanceRequiresLiveAcceptedAnswerInThisPage() throws {
        var round = StudyRound(mode: .review, words: [first,second], library: StarterDeck.words)
        let id = try XCTUnwrap(round.current?.id)
        func key(_ accepted: UUID?, _ enabled: Bool = true, _ paused: Bool = false) -> AutoTurnKey? {
            AutoTurnKey.make(round, accepted: accepted, enabled: enabled, paused: paused, delay: 0)
        }
        XCTAssertNil(key(id))
        round.answer(first.meaning, word: first)
        XCTAssertNil(key(nil))
        XCTAssertNil(key(id, false))
        XCTAssertNil(key(id, true, true))
        XCTAssertNil(key(UUID()))
        XCTAssertEqual(key(id)?.delay, 0)
        round.advance()
        XCTAssertNil(key(id))
        round.answer(second.meaning, word: second)
        XCTAssertNil(key(round.current?.id))
    }

    func testMistakeDoesNotAutoAdvanceOrCountDuringCorrection() throws {
        var r = StudyRound(mode: .review, words: [first, second], library: StarterDeck.words)
        let prompt = try XCTUnwrap(r.current)
        let miss = try XCTUnwrap(prompt.distractors.first)
        r.answer(miss.value, word: first)
        XCTAssertNil(AutoTurnKey.make(r, accepted: prompt.id, enabled: true, paused: false, delay: 0))
        r.advance()
        XCTAssertEqual(r.current?.id, prompt.id)
        XCTAssertEqual(Set(r.current?.choices ?? []), Set(prompt.choices))
        XCTAssertNotEqual(r.current?.choices, prompt.choices)
        r.answer(first.meaning, word: first)
        XCTAssertEqual(r.progressCompleted, 0)
    }

    func testFeedbackReasonsAndSpellingSlipsAreBounded() {
        let choice = StudyChoice(second, english: false)
        XCTAssertEqual(MissReason.classify(first, picked: choice, kind: .meaning), "拼写相似")
        XCTAssertEqual(MissReason.classify(first, picked: choice, kind: .audioWord), "听音辨认")
        XCTAssertEqual(MissReason.letters("address", typed: "adresS"), "漏写 d")
        XCTAssertEqual(MissReason.letters("adapt", typed: "adopt"), "o → a")
        XCTAssertEqual(MissReason.letters("apple", typed: "appple"), "多写 p")
        XCTAssertNil(MissReason.letters("adapt", typed: "a whole sentence"))
    }

    func testOldRecordsAndNewShelvesRoundTripWithoutTouchingNotes() throws {
        let json = #"{"days":{},"finished":{},"pairs":{},"favorites":[]}"#
        var records = try JSONDecoder().decode(TrainingRecords.self, from: Data(json.utf8))
        XCTAssertNil(records.issues)
        records.insights = StudyInsights()
        records.insights?.edit(first, note: "my note")
        records.addToShelf(first, name: " 四级 ")
        records.addToShelf(first, name: "四级")
        let prompt = StudyPrompt(wordID: first.id, kind: .meaning, choices: ["适应","采取"])
        records.flag(first, prompt: prompt, reason: "释义重复")
        records.flag(first, prompt: prompt, reason: "释义重复")
        records.flag(first, prompt: prompt, reason: "图片错误")
        let saved = try JSONDecoder().decode(TrainingRecords.self, from: JSONEncoder().encode(records))
        XCTAssertEqual(saved.shelves?["四级"], [first.key])
        XCTAssertEqual(saved.insights?.cards[first.key]?.note, "my note")
        XCTAssertEqual(saved.issues?.count, 1)
        XCTAssertEqual(saved.issues?.first?.reasons, ["释义重复","图片错误"])
    }

    func testSnapshotHasOnlyOneRealReadingPerBookPerDay() {
        var records = TrainingRecords()
        let day = Date.now
        records.sample([.init(id: 1, learned: 111), .init(id: 2, learned: nil)], at: day)
        records.sample([.init(id: 1, learned: 120)], at: day)
        XCTAssertEqual(records.bookSamples?.map(\.learned), [120])
        records.sample([.init(id: 1, learned: -1)], at: day)
        XCTAssertEqual(records.bookSamples?.map(\.learned), [120])
    }

    func testLeapYearAndInvalidDueDates() {
        func lag(_ due: Int) -> Int? {
            let record = AccountTopicRecord(topic: 1, stage: 50000, removed: false, interval: 3,
                                            nextReviewDay: due, lastStudyDay: 20240220)
            return StudyTimeline.overdue(record, through: 20240301)
        }
        XCTAssertEqual(lag(20240228), 2)
        XCTAssertNil(lag(20240230))
        XCTAssertNil(lag(20240302))
    }

    func testTimelineAndDrillsSeparateFirstAttemptsAndCorrections() {
        var data = StudyInsights()
        let now = Date.now
        func row(_ card: VocabularyWord, _ time: Date, ms: Int, correct: Bool, fix: Bool = false,
                 guessed: Bool = false) -> StudyMoment {
            StudyMoment(promptID: UUID(), wordID: card.id, wordKey: card.key, when: time, correct: correct,
                        hinted: false, first: !fix, mistaken: nil, ms: ms, guessed: guessed, correction: fix)
        }
        data.rounds[UUID()] = [
            row(first, now, ms: 2000, correct: false), row(first, now, ms: 1000, correct: true, fix: true),
            row(second, now, ms: 5500, correct: true), row(first, now, ms: 1500, correct: true, guessed: true),
            row(second, Calendar.current.date(byAdding: .day, value: -1, to: now)!, ms: 1200, correct: true)
        ]
        let history = StudyTimeline(data, now: now)
        XCTAssertEqual(history.today.accuracy, 67)
        XCTAssertEqual(history.today.time, 10000)
        XCTAssertEqual(history.today.fixes, 1)
        XCTAssertEqual(history.streak, 2)
        XCTAssertNotNil(history.estimate(new: 3, review: 1, stages: 3))
        XCTAssertNil(StudyTimeline(StudyInsights()).estimate(new: 10, review: 2, stages: 3))
        var records = TrainingRecords()
        records.insights = data
        func ids(_ focus: DrillFocus) -> Set<String> {
            Set(DrillItem.build(focus, words: [first,second], records: records, now: now).map(\.word.key))
        }
        XCTAssertEqual(ids(.hesitate), [second.key])
        XCTAssertEqual(ids(.guess), [first.key])
        XCTAssertEqual(ids(.risk), [first.key])
        XCTAssertEqual(ids(.evening), [first.key, second.key])
    }

    @MainActor func testDrillsNeverSubmitAnOfficialAnswer() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = StudyStore(stateURL: folder.appending(path: "practice.json"))
        let session = try XCTUnwrap(store.begin(.learning))
        let before = store.state.round?.current?.id
        for focus in DrillFocus.allCases {
            store.training.log(focus.rawValue, correct: 1, count: 1)
        }
        XCTAssertEqual(store.state.round?.id, session)
        XCTAssertEqual(store.state.round?.current?.id, before)
        XCTAssertTrue(store.state.receipts.isEmpty)
        XCTAssertNil(store.training.records.insights)
        XCTAssertEqual(store.training.records.days.values.first?.attempts, DrillFocus.allCases.count)
    }

    @MainActor func testDraftSurvivesRelaunchWithoutAnExplicitPause() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "round.json")
        let store = StudyStore(stateURL: file, initialWords: [first])
        let id = try XCTUnwrap(store.begin(.spelling))
        let prompt = try XCTUnwrap(store.state.round?.current)
        for text in ["a", "ad", "ada"] {
            store.checkpointDraft(roundID: id, promptID: prompt.id, spelling: text, hint: true)
        }
        store.checkpointDraft(roundID: id, promptID: UUID(), spelling: "stale", hint: false)
        let restored = StudyStore(stateURL: file)
        XCTAssertEqual(restored.state.round?.pausedDraft?.spelling, "ada")
        XCTAssertEqual(restored.state.round?.pausedHint, true)
        XCTAssertEqual(restored.state.round?.pausedQuestionMS, 0)
        XCTAssertEqual(restored.state.round?.attempts, 0)
        XCTAssertTrue(restored.state.receipts.isEmpty)
    }

    func testBenchmarkSameChineseLabelsBeforeAndAfterCaching() {
        let labels = ["adj. 可观的；adj. 显著的；adj. 重要的；adj. 真实的", "n.（尤指装食品和液体的）硬纸盒；n. 纸板箱",
                      "n. 碳；n. 复写纸；n. 【物】碳", "adj. 次要的；adj. 附属的；n. 子公司"]
        for limit in [2,4] {
            for label in labels {
                XCTAssertEqual(StudyMeaning.tile(label, limit: limit), StudyMeaning.uncachedTile(label, limit: limit))
            }
        }
        func run(_ format: (String) -> String) -> (Int, Double) {
            let start = ProcessInfo.processInfo.systemUptime
            var bytes = 0
            for _ in 0..<250 { for label in labels { bytes += format(label).utf8.count } }
            return (bytes, (ProcessInfo.processInfo.systemUptime - start) * 1000)
        }
        let uncached = run { StudyMeaning.uncachedTile($0) }
        StudyMeaning.resetTiles()
        let cached = run { StudyMeaning.tile($0) }
        XCTAssertEqual(uncached.0, cached.0)
        print("LABEL_BENCHMARK count=1000 before_ms=\(uncached.1) after_ms=\(cached.1)")
    }
}
