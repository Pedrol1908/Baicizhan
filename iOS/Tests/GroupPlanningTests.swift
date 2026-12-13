import XCTest
@testable import VocabularyPractice

final class GroupPlanningTests: XCTestCase {
    private let today: Int32 = 20240301

    func testPendingReceiptOnlyBlocksItsOwnPublishedRoundOrAnUnconfirmedProposal() {
        func group(_ id: String, topic: Int32) -> AccountStudyGroup {
            let native = NativeRound(id: id, bookID: 7, mode: .review, day: today, category: 0,
                                     life: 3, rows: [.init(topic: topic, interval: 1, updatedDay: 20240229)])
            return AccountStudyGroup(mode: .review, topics: [topic], bookID: 7, studyDay: today, nativeRound: native)
        }
        let first = group("first", topic: 11)
        let second = group("second", topic: 22)
        let proposed = AccountStudyGroup(mode: .review, topics: [22], bookID: 7, studyDay: today)
        var saved = StudyReceipt(id: UUID(), mode: .review, date: .now, wordCount: 1, attempts: 1,
                                 correctAnswers: 1, missedWords: 0, topics: first.topics,
                                 bookID: 7, studyDay: today, nativeRound: first.nativeRound)
        XCTAssertTrue(saved.blocksOpening(first))
        XCTAssertTrue(saved.blocksOpening(proposed))
        XCTAssertFalse(saved.blocksOpening(second))
        saved.synced = true
        XCTAssertTrue(saved.blocksOpening(first))
        XCTAssertFalse(saved.blocksOpening(proposed))
    }

    private func record(_ id: Int, stage: Int = 50_000, last: Int = 20240227,
                        due: Int = 20240301, interval: Int = 3, removed: Bool = false) -> AccountTopicRecord {
        AccountTopicRecord(topic: id, stage: stage, removed: removed, interval: interval,
                           nextReviewDay: due, lastStudyDay: last)
    }

    private func snapshot(_ records: [AccountTopicRecord], roadmap: [Int], size: Int, daily: Int,
                          completed: Int, target: Int, rounds: [PlanValue] = []) async throws -> AccountPlan {
        let rows: [PlanValue] = records.map { record in
            .fields([1: .number(Int64(record.topic)), 2: .number(Int64(record.stage)), 3: .boolean(record.removed),
                     4: .number(Int64(record.interval)), 5: .number(Int64(record.nextReviewDay)),
                     6: .number(Int64(record.lastStudyDay))])
        }
        let reader = AccountPlanReader(read: { query in
            switch query {
            case .home:
                let book: PlanValue = .fields([1: .number(1), 2: .binary(Data("词书".utf8)), 4: .number(Int64(size))])
                let groups: PlanValue = .fields([1: .number(Int64(target)), 2: .number(Int64(completed)), 4: .list(rounds)])
                return .fields([4: .list([.fields([1: book, 2: groups])])])
            case .plans:
                return .fields([3: .list([.fields([1: .number(1), 4: .number(Int64(daily))])])])
            case .sync:
                return .fields([3: .number(4), 5: .number(1_709_251_200_000), 6: .number(1)])
            case .records:
                return .fields([1: .list(rows), 4: .number(4)])
            case .roadmap:
                return .fields([1: .list(roadmap.map { .number(Int64($0)) })])
            default:
                throw PlanError.invalidData
            }
        }, timeZone: try XCTUnwrap(TimeZone(secondsFromGMT: 0)))
        return try await reader.load()
    }

    func testDailyQuotaTrimsLastLearningGroupAndCompletedPlanStaysVisible() async throws {
        let learned = (1...10).map { record($0, stage: 30_000, last: Int(today)) }
        let plan = try await snapshot(learned, roadmap: Array(1...25), size: 10, daily: 12, completed: 1, target: 2)
        XCTAssertEqual(plan.book?.learning, PlanGroups(done: 1, total: 2))
        XCTAssertEqual(plan.nextLearningGroup(at: plan.readAt)?.topics, [11, 12])
        XCTAssertNil(plan.nextLearningGroup(at: plan.readAt.addingTimeInterval(86_400)))

        let finished = try await snapshot(learned, roadmap: Array(1...10), size: 10, daily: 10, completed: 1, target: 1)
        XCTAssertEqual(finished.book?.learning, PlanGroups(done: 1, total: 1))
        XCTAssertNil(finished.nextLearningGroup(at: finished.readAt))
    }

    func testDueDateThenRoadmapOrderAndEligibilityMatchDisplayedCount() async throws {
        let rows = [record(6, due: 20240227), record(3, due: 20240227), record(1),
                    record(2, stage: 0), record(4, removed: true), record(5, interval: 100),
                    record(7, due: 20240302), record(8, last: Int(today)), record(99),
                    record(9), record(9, due: 20240305)]
        let plan = try await snapshot(rows, roadmap: [1, 6, 2, 3, 4, 5, 7, 8, 9],
                                      size: 3, daily: 5, completed: 0, target: 2)
        XCTAssertEqual(plan.book?.review, PlanGroups(done: 1, total: 2))
        XCTAssertEqual(plan.nextReviewGroup(at: plan.readAt)?.topics, [6, 3, 1])
        XCTAssertEqual(plan.nextLearningGroup(at: plan.readAt)?.topics, [2])

        let finished = try await snapshot([record(1, last: Int(today))], roadmap: [1],
                                          size: 10, daily: 5, completed: 0, target: 1)
        XCTAssertEqual(finished.book?.review, PlanGroups(done: 1, total: 1))
        XCTAssertNil(finished.nextReviewGroup(at: finished.readAt))
    }

    func testOverdueBacklogKeepsFullCountThroughTheLastPartialGroup() async throws {
        // Put today's words first on the roadmap. Dates must still take precedence.
        let route = Array(1000...1123) + Array(1...999)
        for finished in [0, 990, 1000, 1120, 1122] {
            var rows = (1...1122).map { id -> AccountTopicRecord in
                if id <= finished { return record(id, last: Int(today), due: 20240305) }
                return record(id, due: id <= 999 ? 20240229 : Int(today))
            }
            rows.append(record(1123, due: 20240302))
            let plan = try await snapshot(rows, roadmap: route, size: 10, daily: 10, completed: 0, target: 1)
            let calendar = ReviewCalendar(plan: plan, at: plan.readAt)
            let remaining = (1...1122).dropFirst(finished).map { Int32($0) }
            XCTAssertEqual(plan.book?.review, PlanGroups(done: (finished + 9) / 10, total: 113))
            XCTAssertEqual(calendar.today.topics, remaining)
            XCTAssertEqual(calendar.overdueCount, max(0, 999 - finished))
            XCTAssertEqual(MemoryScope.overdue.topics(in: plan.selection),
                           Array(remaining.prefix(calendar.overdueCount)))
            XCTAssertEqual(calendar.upcoming.first?.topics, [1123])
            let next = plan.nextReviewGroup(at: plan.readAt)
            if remaining.isEmpty {
                XCTAssertNil(next)
            } else {
                XCTAssertEqual(next?.topics, Array(remaining.prefix(10)))
            }
        }
    }

    func testOverdueOnlyGroupsOnBothSidesOfOneHundred() async throws {
        for count in [999, 1000, 1001] {
            let ids = Array(1...count)
            let plan = try await snapshot(ids.map { record($0, due: 20240229) }, roadmap: ids,
                                          size: 10, daily: 10, completed: 0, target: 1)
            let book = try XCTUnwrap(plan.book)
            XCTAssertEqual(book.review, PlanGroups(done: 0, total: count > 1000 ? 101 : 100))
            XCTAssertEqual(plan.selection.overdueCount, count)
            XCTAssertEqual(plan.nextReviewGroup(at: plan.readAt)?.topics.count, 10)
        }
    }

    func testDueWordsRemainAvailableWithoutADisplayCounterOnTheSameDay() async throws {
        let plan = try await snapshot([record(1, due: 20240229)], roadmap: [1], size: 10,
                                      daily: 10, completed: 0, target: 1)
        let book = try XCTUnwrap(plan.book)
        let noCounter = AccountBook(title: book.title, dailyNew: book.dailyNew, groupSize: book.groupSize,
                                    learning: nil, review: nil, studyDay: book.studyDay)
        let single = AccountPlan(book: noCounter, readAt: plan.readAt, bookId: plan.bookId, topics: [1],
                                 records: [record(1, due: 20240229)], studyTimeZone: plan.studyTimeZone)
        XCTAssertEqual(single.nextReviewGroup(at: plan.readAt)?.topics, [1])
        XCTAssertNil(single.nextReviewGroup(at: plan.readAt.addingTimeInterval(86_400)))
    }

    func testRoundedReviewCountStillAllowsActualRemainingDueWords() async throws {
        let partial = try await snapshot([record(1, last: Int(today)), record(2)], roadmap: [1, 2],
                                         size: 10, daily: 10, completed: 0, target: 1)
        XCTAssertEqual(partial.book?.review, PlanGroups(done: 1, total: 1))
        XCTAssertEqual(partial.nextReviewGroup(at: partial.readAt)?.topics, [2])
    }

    func testCalendarAndNextGroupUseTheSameValidRoadmapRecords() async throws {
        let rows = [record(1, due: 20240229), record(2, due: 20240230), record(3, due: 0),
                    record(4, stage: -1), record(5, interval: -1), record(6), record(6, due: 20240302),
                    record(7, last: Int(today), due: 20240302), record(8, removed: true), record(99)]
        let plan = try await snapshot(rows, roadmap: [2, 4, 5, 1, 3, 1, 7, 6, 8], size: 1,
                                      daily: 8, completed: 0, target: 8)
        let calendar = ReviewCalendar(plan: plan, at: plan.readAt)
        XCTAssertEqual(plan.topics, [2, 4, 5, 1, 3, 7, 6, 8])
        XCTAssertEqual(plan.book?.review, PlanGroups(done: 1, total: 2))
        XCTAssertEqual(plan.nextReviewGroup(at: plan.readAt)?.topics, [1])
        XCTAssertEqual(calendar.today.topics, [1])
        XCTAssertEqual(calendar.overdueCount, 1)
        XCTAssertEqual(calendar.upcoming.first?.topics, [7, 6])
        XCTAssertEqual(plan.selection.future, [6])
        XCTAssertTrue(calendar.isCurrent)
        XCTAssertFalse(ReviewCalendar(plan: plan, at: plan.readAt.addingTimeInterval(86_400)).isCurrent)
        XCTAssertFalse(DayTopics.validDay(20230229))
        XCTAssertTrue(DayTopics.validDay(20240229))
        XCTAssertFalse(DayTopics.validDay(.max))
    }

    func testCompletedReviewWithFutureWordsDoesNotOfferAnUnopenableOrdinaryGroup() async throws {
        let plan = try await snapshot([record(1, last: Int(today), due: 20240305),
                                       record(2, due: 20240302), record(3, interval: 100)],
                                      roadmap: [1, 2, 3], size: 10, daily: 10, completed: 0, target: 1)
        XCTAssertEqual(plan.book?.review, PlanGroups(done: 1, total: 1))
        XCTAssertNil(plan.nextReviewGroup(at: plan.readAt))
        XCTAssertEqual(plan.selection.future, [2])
        XCTAssertEqual(plan.selection.mastered, [3])
        XCTAssertEqual(plan.extraRecallTopics(at: plan.readAt), [2, 3])
        XCTAssertTrue(plan.extraRecallTopics(at: plan.readAt.addingTimeInterval(86_400)).isEmpty)
    }

    func testExtraRecallPrioritizesUpcomingAndNeverFillsAnOrdinaryDueGroup() async throws {
        let rows = [record(1, last: Int(today), due: 20240302), record(2, due: 20240303),
                    record(3, due: 20240302), record(4, due: 20240304, interval: 100),
                    record(5, due: 20240305, interval: 115), record(6, due: 20240302, removed: true)]
        let complete = try await snapshot(rows, roadmap: [1, 2, 3, 4, 5, 6], size: 3,
                                          daily: 3, completed: 0, target: 1)
        XCTAssertEqual(complete.extraRecallTopics(at: complete.readAt), [3, 2, 4])
        XCTAssertNil(complete.nextReviewGroup(at: complete.readAt))
        let partial = try await snapshot(rows + [record(7)], roadmap: [1, 2, 3, 4, 5, 6, 7], size: 3,
                                         daily: 3, completed: 0, target: 1)
        XCTAssertEqual(partial.nextReviewGroup(at: partial.readAt)?.topics, [7])
        XCTAssertTrue(partial.extraRecallTopics(at: partial.readAt).isEmpty)
        let noReviews = try await snapshot(Array(rows.dropFirst()), roadmap: [2, 3, 4, 5], size: 2,
                                           daily: 3, completed: 0, target: 1)
        XCTAssertTrue(noReviews.extraRecallTopics(at: noReviews.readAt).isEmpty)
    }

    func testLearningContinuationRequiresAcknowledgementAndPrioritizesNewWords() async throws {
        let plan = try await snapshot([record(1), record(2, stage: 30_000, last: Int(today))],
                                      roadmap: [1, 2, 3], size: 1, daily: 1, completed: 1, target: 1)
        let round = NativeRound(id: "done", bookID: 1, mode: .learning, day: today, category: 0,
                                life: 3, rows: [.init(topic: 2, interval: 0, updatedDay: 0)])
        var receipt = StudyReceipt(id: UUID(), mode: .learning, date: plan.readAt, wordCount: 1,
                                   attempts: 3, correctAnswers: 3, missedWords: 0, topics: [2],
                                   bookID: 1, studyDay: today, nativeRound: round)
        XCTAssertNil(plan.continuation(after: receipt, at: plan.readAt))
        receipt.synced = true
        XCTAssertEqual(plan.continuation(after: receipt, at: plan.readAt), .review)
        XCTAssertNil(plan.continuation(after: receipt, at: plan.readAt.addingTimeInterval(86_400)))
        let more = try await snapshot([record(1), record(2, stage: 30_000, last: Int(today))],
                                      roadmap: [1, 2, 3], size: 1, daily: 2, completed: 1, target: 2)
        XCTAssertEqual(more.continuation(after: receipt, at: more.readAt), .learning)
        let noReview = try await snapshot([], roadmap: [], size: 1, daily: 1, completed: 1, target: 1)
        XCTAssertNil(noReview.continuation(after: receipt, at: noReview.readAt))
        receipt.bookID = 88
        XCTAssertNil(plan.continuation(after: receipt, at: plan.readAt))
    }

    func testSettlementCountersRequireAnAcknowledgedRoundAndAFreshSameDaySnapshot() async throws {
        let plan = try await snapshot([record(1), record(2, stage: 30_000, last: Int(today))],
                                      roadmap: [1, 2], size: 1, daily: 1, completed: 1, target: 1)
        let round = NativeRound(id: "done", bookID: 1, mode: .learning, day: today, category: 0,
                                life: 3, rows: [.init(topic: 2, interval: 0, updatedDay: 0)])
        var receipt = StudyReceipt(id: UUID(), mode: .learning, date: plan.readAt, wordCount: 1,
                                   attempts: 3, correctAnswers: 3, missedWords: 0, topics: [2],
                                   bookID: 1, studyDay: today, nativeRound: round)
        XCTAssertNil(plan.refreshedBook(after: receipt, at: plan.readAt))
        receipt.synced = true
        let book = try XCTUnwrap(plan.refreshedBook(after: receipt, at: plan.readAt))
        XCTAssertEqual(book.learning, PlanGroups(done: 1, total: 1))
        XCTAssertEqual(book.review, PlanGroups(done: 0, total: 1))
        XCTAssertNil(plan.refreshedBook(after: receipt, at: plan.readAt.addingTimeInterval(86_400)))
        let old = AccountPlan(book: book, readAt: plan.readAt.addingTimeInterval(-30),
                              bookId: 1, studyTimeZone: plan.studyTimeZone)
        XCTAssertNil(old.refreshedBook(after: receipt, at: plan.readAt))
        let published = AccountPlan(book: book, readAt: plan.readAt, bookId: 1,
                                    studyTimeZone: plan.studyTimeZone, publishedRounds: [round])
        XCTAssertNil(published.refreshedBook(after: receipt, at: plan.readAt))
        receipt.studyDay = 20240229
        XCTAssertNil(plan.refreshedBook(after: receipt, at: plan.readAt))
        receipt.studyDay = today
        receipt.bookID = 8
        XCTAssertNil(plan.refreshedBook(after: receipt, at: plan.readAt))
    }

    func testPublishedRoundsOwnTheOrderWhenQuotaIsSpentAndNoReviewsAreDue() async throws {
        func published(_ id: String, type: Int64, topics: [Int64], day: Int64) -> PlanValue {
            let words: [PlanValue] = topics.map {
                .fields([1: .number($0), 2: .number(1), 3: .number(20240227)])
            }
            return .fields([1: .binary(Data(id.utf8)), 2: .number(0), 3: .number(3),
                            4: .list(words), 5: .number(type), 6: .number(day)])
        }
        let plan = try await snapshot([], roadmap: [1, 2, 3], size: 2, daily: 2, completed: 1, target: 1,
                                      rounds: [published("learning", type: 1, topics: [3, 1], day: 20240301),
                                               published("review", type: 3, topics: [2, 1], day: 20240229)])
        XCTAssertEqual(plan.book?.learning, PlanGroups(done: 1, total: 1))
        XCTAssertNil(plan.book?.review)
        let learning = try XCTUnwrap(plan.nextGroup(.learning, at: plan.readAt))
        XCTAssertEqual(learning.nativeRound?.id, "learning")
        XCTAssertEqual(learning.topics, [3, 1])
        let review = try XCTUnwrap(plan.nextGroup(.review, at: plan.readAt))
        XCTAssertEqual(review.nativeRound?.id, "review")
        XCTAssertEqual(review.topics, [2, 1])
        XCTAssertEqual(review.studyDay, 20240229)
        XCTAssertNil(plan.nextGroup(.review, at: plan.readAt.addingTimeInterval(86_400)))
    }

    @MainActor
    func testResumingAGroupRestoresFeedbackOnlyForTheExactAccountRound() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = folder.appendingPathComponent("study.json")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = StudyStore(stateURL: file, initialWords: [])
        let words = [VocabularyWord(text: "south", meaning: "南", topicID: 1),
                     VocabularyWord(text: "north", meaning: "北", topicID: 2)]
        let rows = [1, 2].map { NativeRoundRow(topic: Int32($0), interval: 1, updatedDay: 20240227) }
        func group(_ id: String = "initial", ids: [Int32] = [1, 2], book: Int32 = 1,
                   day: Int32 = 20240301, mode: StudyMode = .learning) -> AccountStudyGroup {
            let native = NativeRound(id: id, bookID: book, mode: mode, day: day, category: 0, life: 3, rows: rows)
            return AccountStudyGroup(mode: mode, topics: ids, bookID: book, studyDay: day, nativeRound: native)
        }
        XCTAssertTrue(store.state.words.isEmpty)
        let original = try XCTUnwrap(store.begin(group(), words: words))
        let choice = try XCTUnwrap(store.state.round?.current?.choices.first)
        store.answer(choice, roundID: original)
        let local = try XCTUnwrap(store.begin(.learning))
        XCTAssertNotEqual(original, local)
        XCTAssertNil(store.state.round?.topics)

        let reopened = StudyStore(stateURL: file)
        for other in [group("other"), group(ids: [2, 1]), group(book: 2), group(day: 20240302), group(mode: .review)] {
            XCTAssertNil(reopened.resume(group: other))
        }
        XCTAssertEqual(reopened.state.round?.id, local)
        XCTAssertEqual(reopened.resume(group: group()), original)
        XCTAssertEqual(reopened.state.round?.feedback?.response, choice)
        XCTAssertEqual(reopened.begin(.learning), local)
    }
}
