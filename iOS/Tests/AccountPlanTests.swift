import XCTest
@testable import VocabularyPractice

/// Synthetic responses generated independently with Apache Thrift's Python writer.
private enum SamplePlan {
    static let responses = [
        "home_v2": "AAAAL4JBAQdob21lX3YyDABJHBwVogsYDOa1i+ivleivjeS5piUEABwVChUCKQwAAAAA",
        "get_user_plans_bundle": "AAAAJYJBARVnZXRfdXNlcl9wbGFuc19idW5kbGUMADkcFaILNRQAAAA=",
        "sync_info": "AAAAHoJBAQlzeW5jX2luZm8MADbGASaAwMDZvmMVogsAAA==",
        "get_roadmap": "AAAAHYJBAQtnZXRfcm9hZG1hcAwAGYUCBAYICgwOEAAA",
        "get_study_record": "AAAAbYJBARBnZXRfc3R1ZHlfcmVjb3JkDAAZTBUCFaCNBhIVBhXa3qYTFdrephMAFQQVoI0GEhUGFdrephMVyN2mEwAVBhWgjQYSFQYV2t6mExXI3aYTABUIFaCNBhIVBhXm3qYTFcjdphMANsYBAAA="
    ]

    static func reply(_ query: PlanQuery) throws -> PlanValue {
        let encoded = try XCTUnwrap(responses[query.method])
        var reader = try PlanReply(XCTUnwrap(Data(base64Encoded: encoded)))
        return try reader.result(for: query)
    }
}

final class AccountPlanTests: XCTestCase {
    func testBooksReadTheAccountLibraryAndCatalogByID() async throws {
        func service(learned: Int64) -> OfficialLibraryService {
            OfficialLibraryService { query in
                switch query {
                case .plans:
                    return .fields([1: .list([.number(21)]), 3: .list([
                        .fields([1: .number(99), 2: .number(0)]),
                        .fields([1: .number(21), 2: .number(learned), 4: .number(10)]),
                        .fields([1: .number(40)])])])
                case .booksInfo:
                    return .fields([1: .list([
                        .fields([1: .number(21), 2: .binary(Data("A".utf8)), 3: .number(4021)]),
                        .fields([1: .number(40), 2: .binary(Data("B".utf8))]),
                        .fields([1: .number(77), 2: .binary(Data("C".utf8)), 3: .number(918)])])])
                default: throw PlanError.invalidData
                }
            }
        }
        let first = try await service(learned: 32).bookProgress()
        XCTAssertEqual(first, [.init(id: 99, learned: 0), .init(id: 21, learned: 32), .init(id: 40, learned: nil)])
        let updated = try await service(learned: 29).bookProgress()
        XCTAssertEqual(updated.first { $0.id == 21 }?.learned, 29)
        let catalog = try await service(learned: 29).books()
        XCTAssertEqual(catalog.first { $0.id == 21 }?.totalWords, 4021)
        XCTAssertNil(catalog.first { $0.id == 40 }?.totalWords)
        XCTAssertNil(updated.first { $0.id == 77 })
    }

    func testBookSearchPrioritizesCurrentAndShelfAndPreservesMissingCounts() {
        func book(_ id: Int32, _ title: String) -> OfficialBook {
            OfficialBook(id: id, name: title, totalWords: 100, groupCount: 0, bookFlag: 0,
                         image: nil, desc: nil)
        }
        let books = [book(1, "大学英语四级核心词汇"), book(2, "CET-6"), book(3, "英语4级词汇"),
                     book(4, "高中词汇"), book(5, "大学英语六级阅读")]
        let shelf = [AccountBookProgress(id: 5, learned: 10), AccountBookProgress(id: 3, learned: 0)]
        func search(_ query: String) -> [Int32] {
            OfficialBook.search(books, query: query, current: 2, shelf: shelf).map(\.id)
        }
        XCTAssertEqual(search(""), [2, 3, 5, 1, 4])
        XCTAssertEqual(search("六级"), [2, 5])
        XCTAssertEqual(search(" ＣＥＴ-４ "), [3, 1])
        XCTAssertEqual(search("高中"), [4])
        XCTAssertEqual(search("阅读"), [5])
        XCTAssertEqual(shelf[1].remaining(total: 100), 100)
        XCTAssertEqual(shelf[0].remaining(total: 10), 0)
        XCTAssertNil(shelf[0].remaining(total: 8))
        XCTAssertNil(shelf[0].remaining(total: nil))
        XCTAssertNil(AccountBookProgress(id: 7, learned: nil).remaining(total: 100))
    }

    func testOfficialMetadataPagesDeduplicateAndRestoreRoadmapOrder() async throws {
        let book = OfficialBook(id: 1, name: "示例", totalWords: 13, groupCount: 0,
                                bookFlag: 0, image: nil, desc: nil)
        let service = OfficialLibraryService { query in
            switch query {
            case .roadmapElements:
                let topics = (1...13).map { PlanValue.number(Int64($0)) }
                return .fields([1: .list(topics + [.number(3), .number(0), .number(-1)])])
            case .wordMeta(let keys):
                XCTAssertLessThanOrEqual(keys.count, 10)
                let ids = keys.map(\.topicID)
                XCTAssertEqual(Set(ids).count, ids.count)
                let rows: [PlanValue] = (Array(ids.reversed()) + [ids[0], 999]).map { id in
                    .fields([1: .fields([1: .number(Int64(id))]),
                             2: .binary(Data("word\(id)".utf8)), 3: .binary(Data("释义".utf8))])
                }
                return .fields([0: .fields([1: .list(rows)])])
            default: throw PlanError.invalidData
            }
        }
        let words = try await service.words(for: book)
        XCTAssertEqual(words.compactMap(\.topicID), (1...13).map { Int32($0) })
        XCTAssertEqual(words.last?.text, "word13")
    }

    func testMissingMetadataIsNotASuccessfulBookImport() async throws {
        let service = OfficialLibraryService { query in
            if case .roadmapElements = query { return .list([.number(1)]) }
            return .list([])
        }
        do {
            _ = try await service.words(for: OfficialBook(id: 1, name: "示例", totalWords: 1,
                                                          groupCount: 0, bookFlag: 0, image: nil, desc: nil))
            XCTFail("Missing metadata cannot replace the user's word book")
        } catch { XCTAssertEqual(error as? PlanError, .invalidData) }
        do {
            _ = try await OfficialLibraryService { _ in .fields([:]) }.roadmap(bookID: 1)
            XCTFail("Malformed roadmap")
        } catch { XCTAssertEqual(error as? PlanError, .invalidData) }
    }

    func testEmptyBookLibraryIsDistinctFromAMissingServerList() async throws {
        let empty = try await OfficialLibraryService { _ in .fields([3: .list([])]) }.bookProgress()
        XCTAssertEqual(empty, [])
        do {
            _ = try await OfficialLibraryService { _ in .fields([:]) }.bookProgress()
            XCTFail("A missing library must not be displayed as a successful empty result")
        } catch { XCTAssertEqual(error as? PlanError, .invalidData) }
    }

    func testReadOnlyCallsMatchCompactReference() {
        let reference: [(PlanQuery, String)] = [
            (.home, "AAAADIIhAQdob21lX3YyAA=="),
            (.plans, "AAAAGoIhARVnZXRfdXNlcl9wbGFuc19idW5kbGUA"),
            (.sync(721), "AAAAEYIhAQlzeW5jX2luZm8VogsA"),
            (.roadmap(721), "AAAAE4IhAQtnZXRfcm9hZG1hcBWiCwA="),
            (.records(721), "AAAAHIIhARBnZXRfc3R1ZHlfcmVjb3JkHBWiCxESAAA=")
        ]
        for (query, bytes) in reference { XCTAssertEqual(query.frame(), Data(base64Encoded: bytes)) }
    }

    func testServerMidnightChangesReviewAndBookTailLimitsNewTarget() async throws {
        let local = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let reader = AccountPlanReader(read: { try SamplePlan.reply($0) }, timeZone: local)
        let result = try await reader.load()
        let book = try XCTUnwrap(result.book)
        XCTAssertEqual(book.title, "测试词书")
        XCTAssertEqual(book.dailyNew, 10)
        XCTAssertEqual(book.groupSize, 2)
        XCTAssertEqual(book.learning, PlanGroups(done: 1, total: 3))
        XCTAssertEqual(book.review, PlanGroups(done: 1, total: 2))

        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let previous = try await AccountPlanReader(read: reader.read, timeZone: utc).load()
        XCTAssertNil(previous.book?.review)
    }

    func testGroupsFollowAccountSettingsAndWhatWasStudiedThePreviousDay() async throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        func record(_ topic: Int, _ stage: Int64, studied: Int64, due: Int64) -> PlanValue {
            .fields([1: .number(Int64(topic)), 2: .number(stage), 3: .boolean(false),
                     4: .number(2), 5: .number(due), 6: .number(studied)])
        }
        func book(size: Int64 = 2, target: Int64 = 2, learned: Bool = false,
                  reviewed: Bool = false, tomorrow: Bool = false) async throws -> AccountBook {
            var rows: [PlanValue] = []
            for id in [1, 2] {
                rows.append(reviewed
                    ? record(id, 50_000, studied: 20240301, due: 20240305)
                    : record(id, 30_000, studied: 20240228, due: 20240301))
            }
            for id in [3, 4] { rows.append(record(id, 30_000, studied: 20240228, due: 20240302)) }
            if learned {
                for id in [5, 6] { rows.append(record(id, 30_000, studied: 20240301, due: 20240302)) }
            }
            let done: Int64 = learned && !tomorrow ? 1 : 0
            let reader = AccountPlanReader(read: { query in
                switch query {
                case .home:
                    let info: PlanValue = .fields([1: .number(721), 2: .binary(Data("词书".utf8)), 4: .number(size)])
                    let progress: PlanValue = .fields([1: .number(target), 2: .number(done), 4: .list([])])
                    return .fields([4: .list([.fields([1: info, 2: progress])])])
                case .plans:
                    return .fields([3: .list([.fields([1: .number(721), 4: .number(size * target)])])])
                case .sync:
                    let clock: Int64 = 1_709_222_400_000 + (tomorrow ? 86_400_000 : 0)
                    return .fields([3: .number(7), 5: .number(clock), 6: .number(721)])
                case .records:
                    return .fields([1: .list(rows), 4: .number(7)])
                case .roadmap:
                    return .fields([1: .list((1...12).map { .number(Int64($0)) })])
                default:
                    throw PlanError.invalidData
                }
            }, timeZone: zone)
            let snapshot = try await reader.load()
            return try XCTUnwrap(snapshot.book)
        }

        let initial = try await book()
        XCTAssertEqual(initial.learning, PlanGroups(done: 0, total: 2))
        XCTAssertEqual(initial.review, PlanGroups(done: 0, total: 1))
        let otherAccount = try await book(size: 1, target: 3)
        XCTAssertEqual(otherAccount.dailyNew, 3)
        XCTAssertEqual(otherAccount.learning, PlanGroups(done: 0, total: 3))
        XCTAssertEqual(otherAccount.review, PlanGroups(done: 0, total: 2))

        let afterPractice = try await book(learned: true, reviewed: true)
        XCTAssertEqual(afterPractice.learning, PlanGroups(done: 1, total: 2))
        XCTAssertEqual(afterPractice.review, PlanGroups(done: 1, total: 1))
        let studiedYesterday = try await book(learned: true, reviewed: true, tomorrow: true)
        let skippedNewWords = try await book(reviewed: true, tomorrow: true)
        XCTAssertEqual(studiedYesterday.learning, PlanGroups(done: 0, total: 2))
        XCTAssertEqual(studiedYesterday.review, PlanGroups(done: 0, total: 2))
        XCTAssertEqual(skippedNewWords.review, PlanGroups(done: 0, total: 1))
    }

    func testVisiblePlanRollsOverAtServerMidnightEvenWithDeviceClockOffset() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let midnight = Date(timeIntervalSince1970: 1_709_222_400)
        let readAt = midnight.addingTimeInterval(-3 * 3600)
        let book = AccountBook(title: "", dailyNew: 10, groupSize: 2, learning: nil,
                               review: nil, studyDay: midnight.addingTimeInterval(-1))
        let plan = AccountPlan(book: book, readAt: readAt)
        XCTAssertEqual(plan.studyDay(at: readAt, calendar: calendar),
                       calendar.startOfDay(for: midnight.addingTimeInterval(-1)))
        XCTAssertEqual(plan.studyDay(at: readAt.addingTimeInterval(1), calendar: calendar), midnight)
    }

    func testUnstableRecordVersionsAreNeverPublished() async throws {
        actor Reads {
            var count = 0
            func reply(_ query: PlanQuery) throws -> PlanValue {
                if case .records = query {
                    count += 1
                    return .fields([1: .list([]), 4: .number(98)])
                }
                return try SamplePlan.reply(query)
            }
        }
        let reads = Reads()
        do {
            _ = try await AccountPlanReader(read: { try await reads.reply($0) }).load()
            XCTFail("Expected a changing plan to be withheld")
        } catch { XCTAssertEqual(error as? PlanError, .changed) }
        let attempts = await reads.count
        XCTAssertEqual(attempts, 2)
    }

    func testMultipleBooksFollowTheCurrentBookFromSync() async throws {
        let result = try await AccountPlanReader(read: { query in
            if query == .home {
                let original = try SamplePlan.reply(.home).field(4).items
                return .fields([4: .list([.fields([1: .fields([1: .number(99)])])] + original)])
            }
            if query == .sync(99) { return .fields([6: .number(721)]) }
            return try SamplePlan.reply(query)
        }).load()
        XCTAssertEqual(result.book?.title, "测试词书")
    }

    func testNoActiveBookAndInvalidGroupSize() async throws {
        let empty = try await AccountPlanReader(read: { query in
            switch query {
            case .home: return .fields([4: .list([])])
            case .plans: return .fields([3: .list([])])
            default: XCTFail("Read past the empty book list"); throw PlanError.invalidData
            }
        }).load()
        XCTAssertNil(empty.book)
        let invalid = AccountPlanReader { query in
            if query == .home {
                return .fields([4: .list([.fields([1: .fields([1: .number(721), 4: .number(0)])])])])
            }
            return try SamplePlan.reply(query)
        }
        do {
            _ = try await invalid.load()
            XCTFail("Expected a malformed group size to fail")
        } catch { XCTAssertEqual(error as? PlanError, .invalidData) }
    }

    func testTruncatedMismatchedAndExpiredReplies() throws {
        let data = try XCTUnwrap(Data(base64Encoded: XCTUnwrap(SamplePlan.responses["home_v2"])))
        var wrongMethod = try PlanReply(data)
        XCTAssertThrowsError(try wrongMethod.result(for: .plans))
        var short = try PlanReply(data.dropLast())
        XCTAssertThrowsError(try short.result(for: .home))
        var expired = try PlanReply(XCTUnwrap(Data(base64Encoded: "AAAAIYJBAQdob21lX3YyHDUiGA/or7fph43mlrDnmbvlvZUAAA==")))
        XCTAssertThrowsError(try expired.result(for: .home)) { XCTAssertEqual($0 as? PlanError, .expired) }
    }

    func testNextGroupsFollowRoadmapAndIgnoreRecordsOutsideTheBook() throws {
        let readAt = Date(timeIntervalSince1970: 1_709_251_200)
        let book = AccountBook(title: "测试词书", dailyNew: 4, groupSize: 2,
                               learning: PlanGroups(done: 0, total: 2),
                               review: PlanGroups(done: 0, total: 1), studyDay: readAt)
        let plan = AccountPlan(book: book, readAt: readAt, bookId: 721,
                               topics: [1, 2, 3, 4, 5, 6],
                               records: [
                                   AccountTopicRecord(topic: 1, stage: 50_000, removed: false,
                                                      interval: 3, nextReviewDay: 20240301, lastStudyDay: 20240229),
                                   AccountTopicRecord(topic: 2, stage: 50_000, removed: false,
                                                      interval: 3, nextReviewDay: 20240301, lastStudyDay: 20240229),
                                   AccountTopicRecord(topic: 3, stage: 50_000, removed: false,
                                                      interval: 3, nextReviewDay: 20240302, lastStudyDay: 20240229),
                                   AccountTopicRecord(topic: 4, stage: 50_000, removed: false,
                                                      interval: 3, nextReviewDay: 20240302, lastStudyDay: 20240229),
                                   AccountTopicRecord(topic: 99, stage: 50_000, removed: false,
                                                      interval: 3, nextReviewDay: 20240301, lastStudyDay: 20240301)
                               ])
        let now = readAt.addingTimeInterval(3600)
        XCTAssertEqual(plan.nextLearningGroup(at: now)?.topics, [5, 6])
        XCTAssertEqual(plan.nextReviewGroup(at: now)?.topics, [1, 2])
    }

    func testReviewGroupsDoNotCountRecordsFromAnotherBook() async throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let reader = AccountPlanReader(read: { query in
            switch query {
            case .home:
                let info: PlanValue = .fields([1: .number(721), 2: .binary(Data("测试词书".utf8)), 4: .number(1)])
                let progress: PlanValue = .fields([1: .number(2), 2: .number(0), 4: .list([])])
                return .fields([4: .list([.fields([1: info, 2: progress])])])
            case .plans:
                return .fields([3: .list([.fields([1: .number(721), 4: .number(2)])])])
            case .sync:
                return .fields([3: .number(7), 5: .number(1_709_222_400_000), 6: .number(721)])
            case .roadmap:
                return .fields([1: .list((1...6).map { .number(Int64($0)) })])
            case .records:
                func record(_ topic: Int, _ day: Int64) -> PlanValue {
                    .fields([1: .number(Int64(topic)), 2: .number(50_000), 3: .boolean(false),
                             4: .number(3), 5: .number(20240301), 6: .number(day)])
                }
                return .fields([1: .list([record(1, 20240301), record(2, 20240229),
                                          record(3, 20240229), record(99, 20240301)]), 4: .number(7)])
            default:
                throw PlanError.invalidData
            }
        }, timeZone: zone)
        let plan = try await reader.load()
        XCTAssertEqual(plan.book?.review, PlanGroups(done: 1, total: 3))
    }
}
