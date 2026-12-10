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

    func testDefinitionsDifferingOnlyInWhitespaceAreOneChoice() throws {
        let target = VocabularyWord(text: "safe", meaning: "安全")
        let other = VocabularyWord(text: "secure", meaning: "安全 \n")
        var round = StudyRound(mode: .review, words: [target], library: [target, other])
        let prompt = try XCTUnwrap(round.current)
        let visible = prompt.visibleChoices(for: target)
        XCTAssertEqual(visible.count, 4)
        XCTAssertEqual(Set(visible.map(StudyPrompt.choiceKey)).count, 4)
        XCTAssertTrue(visible.contains(target.meaning))
        round.answer(target.meaning, word: target)
        XCTAssertEqual(round.feedback?.correct, true)

        let saved = StudyPrompt(wordID: target.id, kind: .meaning,
                                choices: [other.meaning, "危险", target.meaning, "放心"])
        XCTAssertEqual(saved.visibleChoices(for: target), ["安全", "危险", "放心"])
    }

    func testWrongAnswerRequiresCorrectionAndRepeatsBeforeNextStage() throws {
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
        XCTAssertEqual(round.prompts[1].isRetry, true)
        XCTAssertEqual(round.feedback?.correct, false)
        state.advance(roundID: id, now: date)
        XCTAssertEqual(state.round?.current?.id, prompt.id)
        state.answer(word.meaning, roundID: id)
        state.advance(roundID: id, now: date)
        XCTAssertEqual(state.round?.current?.isRetry, true)
    }

    func testReviewCanCorrectMultilineChoicesAndResumeOnTheBackOfTheCard() throws {
        let target = VocabularyWord(text: "notice", meaning: " n. 通知\nv. 注意到\n")
        let other = VocabularyWord(text: "brief", meaning: "简短的\n")
        var round = StudyRound(mode: .review, words: [target], library: [target, other], reviewSpelling: true)
        let first = try XCTUnwrap(round.current)
        for _ in 0..<2 {
            round.answer(other.meaning, word: target)
            XCTAssertEqual(round.feedback?.correct, false)
            round.advance()
            XCTAssertEqual(round.current?.id, first.id)
        }
        round.answer(target.meaning, word: target)
        round = try JSONDecoder().decode(StudyRound.self, from: JSONEncoder().encode(round))
        XCTAssertEqual(round.feedback?.correct, true)
        XCTAssertEqual(round.prompts.filter(\.isRetry).count, 1)
        round.advance()
        XCTAssertEqual(round.current?.isRetry, true)
        round.answer(target.meaning, word: target)
        round.advance()
        XCTAssertEqual(round.current?.kind, .spelling)
    }

    func testSingleWordReviewHonorsSpellingSettingAndKeepsFourDistinctOptions() throws {
        let word = VocabularyWord(text: "notice", meaning: "注意到")
        let normal = StudyRound(mode: .review, words: [word], library: [word])
        let practiceSpelling = StudyRound(mode: .review, words: [word], library: [word], reviewSpelling: true)
        XCTAssertEqual(normal.prompts.map(\.kind), [.meaning])
        XCTAssertEqual(practiceSpelling.prompts.map(\.kind), [.meaning, .spelling])
        let options = try XCTUnwrap(normal.current).choices
        XCTAssertEqual(Set(options).count, 4)
        XCTAssertTrue(options.contains(word.meaning))
    }

    @MainActor
    func testSpellingDraftSurvivesReopeningTheStoreWithoutRecordingAnAttempt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("progress.json")
        let store = StudyStore(stateURL: file)
        let session = try XCTUnwrap(store.begin(.spelling))
        let prompt = try XCTUnwrap(store.state.round?.current)
        let draft = AnswerDraft(promptID: prompt.id, spelling: " HeL", useTextChoices: false)
        store.pauseAnswer(roundID: session, promptID: prompt.id, elapsedMilliseconds: 104, usedHint: false, draft: draft)
        let reopened = StudyStore(stateURL: file)
        XCTAssertEqual(reopened.state.round?.pausedDraft, draft)
        XCTAssertEqual(reopened.state.round?.attempts, 0)
        XCTAssertNil(reopened.state.round?.feedback)

        let stale = AnswerDraft(promptID: UUID(), spelling: "another answer", useTextChoices: false)
        reopened.pauseAnswer(roundID: session, promptID: stale.promptID, elapsedMilliseconds: 1000, usedHint: true, draft: stale)
        reopened.pauseAnswer(roundID: session, promptID: prompt.id, elapsedMilliseconds: 1000, usedHint: true, draft: stale)
        XCTAssertEqual(reopened.state.round?.pausedDraft, draft)
        XCTAssertEqual(reopened.state.round?.pausedQuestionMS, 104)
        reopened.answer("zzz", roundID: session)
        let feedback = StudyStore(stateURL: file)
        XCTAssertEqual(feedback.state.round?.feedback?.response, "zzz")
        XCTAssertNil(feedback.state.round?.pausedDraft)
        feedback.advance(roundID: session)
        XCTAssertEqual(feedback.state.round?.current?.id, prompt.id)
        XCTAssertNil(feedback.state.round?.feedback)
        XCTAssertNil(feedback.state.round?.pausedDraft)
        XCTAssertEqual(feedback.state.round?.attempts, 1)
    }

    func testPicturePracticeUsesTheGroupTopicsAndRestoresAnIncorrectChoice() throws {
        let words = (1...4).map { number in
            VocabularyWord(text: "word\(number)", meaning: "义\(number)", example: "This is word\(number).",
                           topicID: Int32(number), imageURL: "https://example.invalid/cards/\(number).jpg")
        }
        let missing = VocabularyWord(text: "extra", meaning: "额外的", example: "An extra copy.", topicID: 5)
        let all = words + [missing]
        var round = StudyRound(mode: .learning, words: all, library: all, newWordStyle: .pictures)
        let target = words[0]
        XCTAssertEqual(round.prompts.filter { $0.wordID == target.id }.map(\.kind), [.sentencePicture, .wordPicture, .meaning])
        XCTAssertEqual(round.prompts.filter { $0.wordID == missing.id }.map(\.kind), [.sentence, .meaning, .audioWord])
        let pictures = try XCTUnwrap(round.current?.pictures)
        XCTAssertEqual(Set(pictures.map(\.id)), [1, 2, 3, 4])
        XCTAssertEqual(Set(pictures.map(\.url)).count, 4)
        round.answer("义1", word: target)
        XCTAssertNil(round.feedback)
        round.answer("2", word: target)
        XCTAssertEqual(round.feedback?.correct, false)
        round = try JSONDecoder().decode(StudyRound.self, from: JSONEncoder().encode(round))
        round.advance()
        round.answer("1", word: target)
        XCTAssertEqual(round.feedback?.correct, true)
        let retry = try XCTUnwrap(round.prompts.first(where: \.isRetry))
        XCTAssertEqual(Set(try XCTUnwrap(retry.pictures).map(\.id)), [1, 2, 3, 4])
    }

    func testPicturePracticeFallsBackWithDuplicateOrOutOfGroupPictures() {
        let urls = ["1.jpg?size=small", "1.jpg?size=large", "2.jpg", "3.jpg", "4.jpg"]
        let library = urls.enumerated().map { index, url in
            VocabularyWord(text: "word\(index)", meaning: "义\(index)", example: "An example.",
                           topicID: Int32(index + 1), imageURL: "https://example.invalid/\(url)")
        }
        let batch = Array(library.prefix(4))
        let round = StudyRound(mode: .learning, words: batch, library: library, newWordStyle: .pictures)
        XCTAssertTrue(round.prompts.allSatisfy { $0.pictures == nil })
        XCTAssertEqual(round.prompts.filter { $0.wordID == batch[0].id }.map(\.kind), [.sentence, .meaning, .audioWord])
    }

    func testNativeRoundKeepsForegroundTimeAndRechecksHintedAnswers() throws {
        let word = VocabularyWord(text: "notice", meaning: "注意到", topicID: 11)
        let native = NativeRound(id: "fixture", bookID: 7, mode: .review, day: 20261210,
                                 category: 1, life: 0, rows: [.init(topic: 11, interval: 1, updatedDay: 20261209)])
        var round = StudyRound(mode: .review, words: [word], library: [word],
                               topics: [11], bookID: 7, studyDay: native.day, nativeRound: native)
        let id = try XCTUnwrap(round.current).id
        round.pauseAnswer(promptID: id, elapsedMilliseconds: 15_000, usedHint: true)
        round = try JSONDecoder().decode(StudyRound.self, from: JSONEncoder().encode(round))
        round.answer(word.meaning, word: word, elapsedMilliseconds: 20_000)
        XCTAssertEqual(round.answers, [.init(topic: 11, correct: 0, attempts: 1, usageMS: 30_000,
                                            firstCorrect: false, firstSpelling: false)])
        round.advance()
        XCTAssertEqual(round.current?.isRetry, true)
        round.answer(word.meaning, word: word, elapsedMilliseconds: 300)
        XCTAssertEqual(round.answers, [.init(topic: 11, correct: 1, attempts: 2, usageMS: 30_300,
                                            firstCorrect: false, firstSpelling: false)])
        XCTAssertEqual(round.combo, 1)
        XCTAssertEqual(round.maxCombo, 1)
        round.advance()
        XCTAssertTrue(round.isFinished)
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
            state.answer(prompt.kind == .audioWord ? word.text : word.meaning, roundID: id)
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

    func testDailyGroupsIncludePartialLastGroupAndReviewResumesSeparately() throws {
        let words = (1...15).map { VocabularyWord(text: "word\($0)", meaning: "义\($0)") }
        var state = StudyState(words: words)
        state.dailyGoal = 15
        XCTAssertEqual(state.groups(.learning, on: date).total, 2)
        let first = try XCTUnwrap(state.start(.learning, now: date))
        XCTAssertEqual(state.round?.wordIDs.count, 10)
        for prompt in try XCTUnwrap(state.round).prompts {
            let word = try XCTUnwrap(words.first { $0.id == prompt.wordID })
            state.answer(prompt.kind == .audioWord ? word.text : word.meaning, roundID: first)
            state.advance(roundID: first, now: date)
        }
        XCTAssertEqual(state.groups(.learning, on: date).done, 1)
        XCTAssertEqual(state.groups(.learning, on: date).total, 2)
        let next = try XCTUnwrap(state.start(.learning, now: date))
        XCTAssertEqual(state.round?.wordIDs.count, 5)
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: date))
        state.reviewSpelling = true
        let review = try XCTUnwrap(state.start(.review, now: tomorrow))
        XCTAssertEqual(state.round?.prompts.map(\.kind), Array(repeating: .meaning, count: 10) + Array(repeating: .spelling, count: 10))
        XCTAssertEqual(state.groups(.review, on: tomorrow).total, 1)
        state = try JSONDecoder().decode(StudyState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(state.start(.learning, now: tomorrow), next)
        XCTAssertEqual(state.start(.review, now: tomorrow), review)
        for prompt in try XCTUnwrap(state.round).prompts {
            let word = try XCTUnwrap(words.first { $0.id == prompt.wordID })
            state.answer(prompt.kind == .spelling ? word.text : word.meaning, roundID: review)
            state.advance(roundID: review, now: tomorrow)
        }
        XCTAssertEqual(state.groups(.review, on: tomorrow).done, 1)
        XCTAssertEqual(state.groups(.review, on: tomorrow).total, 1)
        XCTAssertEqual(state.activeRound(.learning)?.id, next)
        XCTAssertEqual(state.receipts.last?.wordIDs?.count, 10)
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

    func testWordFileReadsOptionalTopicColumn() throws {
        let text = "单词,释义,例句,topic\nnotice,注意到,例句,123\n"
        let word = try XCTUnwrap(WordFile.decode(Data(text.utf8), separator: ",").first)
        XCTAssertEqual(word.topicID, 123)
    }

    func testServerRoundUsesExactTopicIDsAndRecordsTheWholeGroup() throws {
        let words = [
            VocabularyWord(text: "alpha", meaning: "甲", topicID: 11),
            VocabularyWord(text: "beta", meaning: "乙", topicID: 22),
            VocabularyWord(text: "gamma", meaning: "丙", topicID: 33)
        ]
        let book = AccountBook(title: "测试词书", dailyNew: 2, groupSize: 2,
                               learning: nil, review: nil, studyDay: date)
        let plan = AccountPlan(book: book, readAt: date, bookId: 721, topics: [11, 22, 33])
        let group = AccountStudyGroup(mode: .learning, topics: [22, 11], bookID: 721, studyDay: 20240301)
        let selected = plan.words(for: group.topics, in: words)
        XCTAssertEqual(selected.map { $0.text }, ["beta", "alpha"])

        var state = StudyState(words: words)
        let id = try XCTUnwrap(state.start(group: group, selectedWords: selected))
        XCTAssertEqual(state.round?.topics, [22, 11])
        let count = try XCTUnwrap(state.round).prompts.count
        var receipt: StudyReceipt?
        for _ in 0..<count {
            let prompt = try XCTUnwrap(state.round?.current)
            let word = try XCTUnwrap(words.first { $0.id == prompt.wordID })
            state.answer(prompt.kind == .audioWord ? word.text : word.meaning, roundID: id)
            receipt = state.advance(roundID: id, now: date)
        }
        XCTAssertEqual(receipt?.topics, [22, 11])
        XCTAssertEqual(receipt?.bookID, 721)
        XCTAssertNil(receipt?.synced)
        XCTAssertEqual(state.pendingSync.count, 1)
    }
}
