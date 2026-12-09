import XCTest
@testable import VocabularyPractice

final class StudyTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    private func library() -> [VocabularyWord] {
        [
            VocabularyWord(text: "notice", meaning: "注意到", example: "I noticed the sign."),
            VocabularyWord(text: "gather", meaning: "收集"),
            VocabularyWord(text: "steady", meaning: "平稳的")
        ]
    }

    func testDesktopCSVPreservesQuotedCellsAndIgnoresBOM() throws {
        let text = "\u{feff}单词,释义,例句\r\nnotice,\"注意到,察觉\",\"I said \"\"notice\"\".\"\r\n"
        let word = try XCTUnwrap(WordFile.decode(Data(text.utf8), separator: ",").first)

        XCTAssertEqual(word.text, "notice")
        XCTAssertEqual(word.meaning, "注意到,察觉")
        XCTAssertEqual(word.example, "I said \"notice\".")
    }

    func testTabExportImportDeduplicatesWithinFileAndExistingLibrary() throws {
        let text = "\u{feff}单词\t释义\r\nNOTICE\t看见\r\nadapt\t适应\r\nadapt\t调整\r\n"
        var state = StudyState(words: library())
        let report = state.add(try WordFile.decode(Data(text.utf8), separator: "\t"))

        XCTAssertEqual(report.added, 1)
        XCTAssertEqual(report.skipped, 2)
        XCTAssertEqual(state.words.last?.text, "adapt")
        XCTAssertEqual(state.words.first?.meaning, "注意到")
    }

    func testMalformedImportProvidesRowNumber() {
        let data = Data("单词,释义\nadapt,适应\nincomplete".utf8)
        XCTAssertThrowsError(try WordFile.decode(data, separator: ",")) { error in
            guard let problem = error as? WordFile.Problem, case .missingColumns(3) = problem else {
                return XCTFail("Expected an incomplete third row")
            }
        }
    }

    func testWrongAnswerIsRequeuedOnceAndRestoresAfterEncoding() throws {
        let list = library()
        var state = StudyState(words: list)
        let id = try XCTUnwrap(state.start(.learning, now: date))
        let originalCount = try XCTUnwrap(state.round).prompts.count
        let prompt = try XCTUnwrap(state.round?.current)
        let word = try XCTUnwrap(list.first { $0.id == prompt.wordID })
        let mistake = try XCTUnwrap(prompt.choices.first { $0 != word.meaning })

        state.answer(mistake, roundID: id)
        state.answer(mistake, roundID: id)
        let restored = try JSONDecoder().decode(StudyState.self, from: JSONEncoder().encode(state))
        let round = try XCTUnwrap(restored.round)

        XCTAssertEqual(round.id, id)
        XCTAssertEqual(round.prompts.count, originalCount + 1)
        XCTAssertEqual(round.attempts, 1)
        XCTAssertEqual(round.prompts.last?.isRetry, true)
        XCTAssertEqual(round.feedback?.correct, false)
    }

    func testFinishingRoundRecordsProgressOnlyOnceAndMakesWordsDueTomorrow() throws {
        let words = library()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        var state = StudyState(words: words)
        let id = try XCTUnwrap(state.start(.learning, now: date, calendar: calendar))

        let questionCount = try XCTUnwrap(state.round).prompts.count
        for _ in 0..<questionCount {
            let prompt = try XCTUnwrap(state.round?.current)
            let word = try XCTUnwrap(words.first { $0.id == prompt.wordID })
            state.answer(word.meaning, roundID: id)
            state.advance(roundID: id, now: date, calendar: calendar)
        }
        state.advance(roundID: id, now: date, calendar: calendar)

        XCTAssertNil(state.round)
        XCTAssertEqual(state.receipts.count, 1)
        XCTAssertEqual(state.count(.learning, on: date, calendar: calendar), words.count)
        XCTAssertEqual(state.available(.review, now: date, calendar: calendar).count, 0)
        let tomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: date))
        XCTAssertEqual(state.available(.review, now: tomorrow, calendar: calendar).count, words.count)
    }

    func testSpellingAcceptsCaseAndKeepsItsResultSeparateFromNewWordProgress() throws {
        let word = try XCTUnwrap(library().first)
        var state = StudyState(words: [word])
        let id = try XCTUnwrap(state.start(.spelling, now: date))
        state.answer(" NOTICE ", roundID: id)
        XCTAssertEqual(state.round?.feedback?.correct, true)
        state.advance(roundID: id, now: date)

        XCTAssertEqual(state.receipts.first?.mode, .spelling)
        XCTAssertTrue(state.progress.isEmpty)
        XCTAssertEqual(state.available(.learning, now: date).map(\.id), [word.id])
    }

    @MainActor
    func testStoreRestoresRoundAndAnswerFromDisk() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let location = folder.appendingPathComponent("progress.json")
        defer { try? FileManager.default.removeItem(at: folder) }

        let store = StudyStore(stateURL: location)
        let id = try XCTUnwrap(store.begin(.learning))
        let answer = try XCTUnwrap(store.state.round?.current?.choices.first)
        store.answer(answer, roundID: id)

        let reopened = StudyStore(stateURL: location)
        XCTAssertEqual(reopened.state.round?.id, id)
        XCTAssertEqual(reopened.state.round?.feedback?.response, answer)
        XCTAssertNil(reopened.alert)
    }
}
