import XCTest
@testable import VocabularyPractice

final class TrainingTests: XCTestCase {
    func testEveryReadingHasCompleteDefinitionsQuestionsAndSyntax() throws {
        let all = ReadingLibrary.all
        XCTAssertEqual(all.count, 12)
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        XCTAssertEqual(all.flatMap(\.sentences).count, 66)
        XCTAssertEqual(ReadingLibrary.lexicon.count, 511)
        for story in all {
            XCTAssertEqual(URL(string: story.url)?.scheme, "https")
            XCTAssertTrue(story.sentences.indices.contains(story.syntax.index))
            XCTAssertEqual(story.quiz.count, 2)
            for q in story.quiz {
                XCTAssertEqual(q.choices.count, 4)
                XCTAssertTrue(q.choices.indices.contains(q.answer))
                XCTAssertFalse(q.note.isEmpty)
            }
            for line in story.sentences {
                XCTAssertFalse(line.zh.isEmpty)
                for word in ReadingLibrary.words(line.en) {
                    let term = try XCTUnwrap(ReadingLibrary.lexicon[word], word)
                    XCTAssertFalse(term.ipa.isEmpty || term.zh.isEmpty || term.lemma.isEmpty)
                }
            }
        }
    }

    func testRecommendationsPrioritizeTodaysVocabularyAndRotateCompletedReadings() throws {
        var reader = ReadingProfile()
        let article = try XCTUnwrap(ReadingLibrary.all.first)
        let unique = article.terms.subtracting(ReadingLibrary.all.dropFirst().flatMap(\.terms))
        let word = try XCTUnwrap(unique.first)
        reader.today.insert(word)
        reader.statuses[word] = .due
        let coverage = reader.coverage(article)
        XCTAssertEqual(coverage.known, 1)
        XCTAssertEqual(coverage.hits, 1)
        let list = reader.recommendations(day: 5, finished: [:])
        XCTAssertEqual(list.first?.id, article.id)
        XCTAssertEqual(Set(list.map(\.id)).count, 3)
        XCTAssertFalse(reader.recommendations(day: 6, finished: [article.id: 5]).contains { $0.id == article.id })
    }

    func testProfileDoesNotTreatUnknownOrOtherBookAsNew() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let zone = TimeZone(secondsFromGMT: 0)!
        let day = AccountPlan(book: nil, readAt: now, studyTimeZone: zone).selection.today
        let rows = [
            AccountTopicRecord(topic: 1, stage: 10_000, removed: false, interval: 2, nextReviewDay: 20300809, lastStudyDay: day),
            AccountTopicRecord(topic: 2, stage: 50_000, removed: false, interval: 12, nextReviewDay: 20201201, lastStudyDay: 20201130),
            AccountTopicRecord(topic: 3, stage: 50_000, removed: false, interval: 100, nextReviewDay: 20300809, lastStudyDay: 20201201)
        ]
        let plan = AccountPlan(book: nil, readAt: now, bookId: 7, topics: [1,2,3,4,5], records: rows, studyTimeZone: zone)
        let cards = (1...5).map { n in
            VocabularyWord(text: "test\(n)", meaning: "词义").identified(
                as: UUID(), for: BookTopic(book: n == 5 ? 8 : 7, topic: Int32(n)))
        }
        let profile = ReadingProfile(state: StudyState(words: cards), plan: plan, metadata: [], guest: false)
        XCTAssertTrue(profile.verified)
        XCTAssertEqual(profile.today, ["test1"])
        XCTAssertEqual(profile.status("TEST1"), .learning)
        XCTAssertEqual(profile.status("test2"), .due)
        XCTAssertEqual(profile.status("test3"), .familiar)
        XCTAssertEqual(profile.status("test4"), .new)
        XCTAssertEqual(profile.status("test5"), .unknown)
        XCTAssertEqual(profile.status("other"), .unknown)
        XCTAssertTrue(ReadingProfile(state: StudyState(words: cards), plan: nil, metadata: [], guest: false).statuses.isEmpty)
    }

    func testSentenceLoopIncludesEndAndAllowsRepeatingOneSentence() {
        var loop = ReadingLoop()
        XCTAssertNil(loop.next(5, count: 6))
        loop.start(2)
        loop.finish(1)
        XCTAssertNil(loop.b)
        loop.finish(4)
        XCTAssertEqual(loop.next(3, count: 6), 4)
        XCTAssertEqual(loop.next(4, count: 6), 2)
        loop.start(1)
        loop.finish(1)
        XCTAssertEqual(loop.next(1, count: 6), 1)
    }

    @MainActor func testWrongSelectionSavedOnceAndTrainingDoesNotChangePractice() async throws {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "study.json")
        let store = StudyStore(stateURL: file)
        let round = try XCTUnwrap(store.begin(.learning))
        let prompt = try XCTUnwrap(store.state.round?.current)
        let picked = try XCTUnwrap(prompt.distractors.first)
        store.answer(picked.value, roundID: round)
        store.answer(picked.value, roundID: round)
        let pair = try XCTUnwrap(store.training.records.ranked.first)
        XCTAssertEqual(pair.wrong, picked.word)
        XCTAssertEqual(pair.mistakes, 1)
        XCTAssertEqual(pair.wrongMeaning, picked.meaning)
        let previous = try Data(contentsOf: file)
        store.training.log("易混词辨析", correct: 1, count: 1, pair: pair.id)
        store.training.log("精读", correct: 1, count: 2, article: "earth")
        XCTAssertEqual(try Data(contentsOf: file), previous)
        XCTAssertTrue(store.state.pendingSync.isEmpty)
        let restored = StudyStore(stateURL: file).training.records
        XCTAssertEqual(restored.days[ReadingLibrary.day()]?.attempts, 3)
        XCTAssertEqual(restored.pairs[pair.id]?.passes, 1)
        XCTAssertNotNil(restored.finished["earth"])
        let another = StudyStore(stateURL: dir.appending(path: "other.json"))
        XCTAssertTrue(another.training.records.pairs.isEmpty)
        XCTAssertTrue(another.training.records.days.isEmpty)
    }

    func testChineseDistractorAndWeightedPractice() throws {
        var book = TrainingRecords()
        let choice = StudyChoice(StarterDeck.words[3], english: false)
        for _ in 0..<5 { book.register(StarterDeck.words[0], choice: choice, english: false) }
        book.register(StarterDeck.words[1], choice: choice, english: false)
        book.register(StarterDeck.words[2], choice: choice, english: false)
        let common = try XCTUnwrap(book.ranked.first)
        XCTAssertEqual(common.wrongMeaning, choice.title)
        XCTAssertEqual(common.mistakes, 5)
        let queue = book.practiceQueue()
        XCTAssertGreaterThan(queue.filter { $0.id == common.id }.count, 1)
        XCTAssertFalse(zip(queue, queue.dropFirst()).contains { pair in pair.0.id == pair.1.id })
    }

    func testVoiceAndDictationRetainNumbersAndMissingWords() {
        XCTAssertTrue(TranscriptCheck("I’m here, at 10.", "i'm HERE at 10!").matched)
        XCTAssertFalse(TranscriptCheck("at 10", "at 20").matched)
        let check = TranscriptCheck("A small blue bird", "A blue bird")
        XCTAssertEqual(check.missing, [1])
        XCTAssertEqual(check.accuracy, 75)
        XCTAssertEqual(TranscriptCheck("a bird", "a blue bird").extra, ["blue"])
        let parts = [VoiceSegment(word: "a", start: 0, length: 0.25, confidence: 1),
                     VoiceSegment(word: "bird", start: 0.35, length: 0.45, confidence: 1)]
        let score = VoiceScore(reference: "a bird", actual: "a bird", parts: parts,
                               energy: [.init(time: 0.1, rms: 0.1), .init(time: 0.4, rms: 0.2)])
        XCTAssertEqual(score.pronunciation, 100)
        XCTAssertEqual(score.fluency, 100)
        XCTAssertEqual(score.stress, 100)
        XCTAssertNil(VoiceScore(reference: "a bird", actual: "bird", parts: [], energy: []).stress)
    }

    func testTranslationAndWritingMaterial() throws {
        let item = try XCTUnwrap(TranslationTask.four.first)
        let notes = item.feedback("many city can improves")
        XCTAssertTrue(notes.contains { $0.contains("情态动词") })
        XCTAssertTrue(notes.contains { $0.contains("复数") })
        XCTAssertEqual(TranslationTask.four.count + TranslationTask.six.count, 10)
        XCTAssertEqual(Set(WritingPhrase.all.map(\.id)).count, 24)
    }

    func testPaperRequiresAllThirtyAnswersAndMatchingPaperID() throws {
        let paper = ExamPaper(band: "cet4", code: "2018-06-1")
        var items: [[String: Any]] = []
        for section in ExamPaper.Section.allCases {
            for n in section.first..<(section.first + 10) {
                items.append(["sectionId": section.rawValue, "no": n, "passageId": "a",
                              "stem": "Which is true?", "answer": "B", "paraOptions": ["A", "B"],
                              "options": [["text": "One", "label": "A"], ["text": "Two", "label": "B"]]])
            }
        }
        func data() throws -> Data {
            try JSONSerialization.data(withJSONObject: ["id": paper.code, "examId": "cet4", "questions": items,
                                                       "passages": ["a": ["raw": "Sample passage"]]])
        }
        XCTAssertEqual(try paper.parse(data())[.reading]?.count, 10)
        XCTAssertEqual(try paper.parse(data())[.matching]?.first?.answer, "B")
        XCTAssertThrowsError(try ExamPaper(band: "cet6", code: paper.code).parse(data()))
        items[0]["answer"] = "Z"
        XCTAssertThrowsError(try paper.parse(data()))
        items.removeFirst()
        XCTAssertThrowsError(try paper.parse(data()))
    }

    func testWidgetUsesAccountSnapshotOrHidesCounts() throws {
        let now = Date()
        let book = AccountBook(title: "测试", dailyNew: 10, groupSize: 10, learning: .init(done: 1, total: 1),
                               review: .init(done: 1, total: 3), studyDay: now)
        let plan = AccountPlan(book: book, readAt: now)
        let state = StudyState(words: StarterDeck.words)
        let snapshot = try XCTUnwrap(StudySnapshot.make(state: state, signedIn: true, plan: plan, at: now))
        XCTAssertEqual(snapshot.learning, 0)
        XCTAssertEqual(snapshot.review, 2)
        XCTAssertFalse(snapshot.guest)
        XCTAssertNil(StudySnapshot.make(state: state, signedIn: true, plan: nil, at: now))
        XCTAssertNil(StudySnapshot.make(state: state, signedIn: true, plan: plan, at: now.addingTimeInterval(172800)))
        XCTAssertNil(StudySnapshot.daily(at: now).learning)
        XCTAssertTrue(StudySnapshot.make(state: state, signedIn: false, plan: nil, at: now)?.guest == true)
    }
}
