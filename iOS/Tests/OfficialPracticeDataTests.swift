import XCTest
@testable import VocabularyPractice

final class OfficialPracticeDataTests: XCTestCase {
    func testCalendarUsesOnlyEligibleOfficialDatesAcrossYearEnd() throws {
        let clock = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-30T17:00:00Z"))
        let book = AccountBook(title: "示例", dailyNew: 10, groupSize: 10, learning: nil, review: nil, studyDay: clock)
        func row(_ id: Int, _ day: Int, last: Int = 20261229, removed: Bool = false,
                 half: Int = 15, stage: Int = 50000) -> AccountTopicRecord {
            AccountTopicRecord(topic: id, stage: stage, removed: removed, interval: half, nextReviewDay: day, lastStudyDay: last)
        }
        let plan = AccountPlan(book: book, readAt: clock, topics: Array(1...12) + [3], records: [
            row(1, 20261231), row(2, 20261223), row(3, 20270101, last: 20261231),
            row(4, 20261231, last: 20261231), row(5, 20270107), row(6, 20270108),
            row(7, 20261230, removed: true), row(8, 0), row(9, 20261231, half: 100),
            row(10, 20261231, stage: 0), row(11, 20260230), row(12, 20261215),
            row(12, 20270102), row(999, 20261231)
        ], studyTimeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai")))
        let calendar = ReviewCalendar(plan: plan, at: clock)
        XCTAssertEqual(calendar.today.id, 20261231)
        XCTAssertEqual(calendar.today.topics, [2, 1])
        XCTAssertEqual(calendar.overdueCount, 1)
        XCTAssertEqual(MemoryScope.overdue.topics(in: plan.selection), [2])
        XCTAssertEqual(calendar.upcoming.map(\.id), Array(20270101...20270107))
        XCTAssertEqual(calendar.upcoming.map(\.topics), [[3], [12], [], [], [], [], [5]])
    }

    func testMemoryScopesOnlyUseExplicitCurrentBookCounters() throws {
        func record(_ id: Int64, correct: Int64?, attempts: Int64?, last: Int64 = 20261209,
                    removed: Bool = false, interval: Int64 = 7, stage: Int64 = 50_000) throws -> AccountTopicRecord {
            var row: [Int: PlanValue] = [1: .number(id), 2: .number(stage), 3: .boolean(removed),
                                         4: .number(interval), 5: .number(20261212), 6: .number(last)]
            if let correct { row[8] = .number(correct) }
            if let attempts { row[9] = .number(attempts) }
            return try AccountTopicRecord(row: .fields(row))
        }
        let rows = try [
            record(1, correct: 0, attempts: 2, last: 20261210), record(2, correct: 2, attempts: 2),
            record(3, correct: nil, attempts: 4), record(4, correct: 0, attempts: nil),
            record(5, correct: 3, attempts: 1, interval: 100), record(6, correct: 0, attempts: 4, removed: true),
            record(7, correct: 1, attempts: 2, stage: 0), record(8, correct: -1, attempts: 2),
            record(99, correct: 1, attempts: 2)
        ]
        let selection = DayTopics(roadmap: [9, 1, 2, 3, 4, 5, 6, 7, 8, 1], records: rows, today: 20261210)
        XCTAssertEqual(MemoryScope.all.topics(in: selection), [1, 2, 3, 4, 5, 6, 7, 8, 9])
        XCTAssertEqual(MemoryScope.studied.topics(in: selection), [1])
        XCTAssertEqual(MemoryScope.reinforce.topics(in: selection), [1])
        XCTAssertEqual(MemoryScope.familiar.topics(in: selection), [5])
        XCTAssertEqual(MemoryScope.removed.topics(in: selection), [6])
    }

    func testReinforcementUsesExactRatesThenSampleSizeWithoutChangingTheReviewQueue() throws {
        func row(_ id: Int64, _ hits: Int64, _ attempts: Int64) throws -> AccountTopicRecord {
            try AccountTopicRecord(row: .fields([
                1: .number(id), 2: .number(50_000), 3: .boolean(false), 4: .number(5),
                5: .number(20261210), 6: .number(20261207), 8: .number(hits), 9: .number(attempts)
            ]))
        }
        let records = try [
            row(1, 1, 2), row(2, 0, 4), row(3, 3, 6), row(4, 1, 2), row(5, 1, 4),
            row(6, 2_147_483_646, 2_147_483_647), row(7, 2_147_483_645, 2_147_483_646),
            row(8, 1, 0), row(9, 2, 2)
        ]
        let route: [Int32] = [4, 1, 2, 3, 5, 6, 7, 8, 9]
        let snapshot = DayTopics(roadmap: route, records: records, today: 20261210)
        XCTAssertEqual(MemoryScope.reinforce.topics(in: snapshot), [2, 5, 3, 4, 1, 7, 6])
        XCTAssertTrue(MemoryScope.overdue.topics(in: snapshot).isEmpty)
        XCTAssertEqual(snapshot.due, route)
    }

    func testMemoryPagesClampAndMediaLinksUseHTTPS() {
        let topics: [Int32] = Array(1...21)
        XCTAssertEqual(MemoryPage(topics: topics, page: -1).topics, Array(1...10))
        XCTAssertEqual(MemoryPage(topics: topics, page: 1).topics, Array(11...20))
        XCTAssertEqual(MemoryPage(topics: topics, page: .max).topics, [21])
        XCTAssertEqual(MemoryPage(topics: [], page: .max).index, 0)
        XCTAssertTrue(MemoryPage(topics: [], page: 0).topics.isEmpty)
        XCTAssertEqual(OfficialLibraryService.mediaURL("/a.mp3"), "https://7n.bczcdn.com/a.mp3")
        XCTAssertEqual(OfficialLibraryService.mediaURL("//example.org/a.mp3"), "https://example.org/a.mp3")
        XCTAssertEqual(OfficialLibraryService.mediaURL(" http://example.org/a.mp3 "), "https://example.org/a.mp3")
        XCTAssertNil(OfficialLibraryService.mediaURL("file:///tmp/file.mp3"))
        XCTAssertNil(OfficialLibraryService.mediaURL("https://username:password@example.org/a.mp3"))
        XCTAssertNil(OfficialLibraryService.mediaURL(" "))
    }

    func testListeningLoopValidatesMarkersAndRewindsAtTheEnd() {
        var loop = ListeningLoop()
        loop.markEnd(at: 9, duration: 12)
        XCTAssertNil(loop.b)
        loop.markStart(at: .nan, duration: 12)
        XCTAssertNil(loop.a)
        loop.markStart(at: 3, duration: 12)
        loop.markEnd(at: 2, duration: 12)
        XCTAssertNil(loop.b)
        loop.markEnd(at: 13, duration: 12)
        XCTAssertNil(loop.b)
        loop.markEnd(at: 12, duration: 12)
        XCTAssertEqual(loop.position(for: 12), 3)
        XCTAssertEqual(loop.position(for: 0), 3)
        XCTAssertEqual(loop.position(for: 7), 7)
        loop.markStart(at: 6, duration: 12)
        XCTAssertNil(loop.b)
        XCTAssertEqual(loop.position(for: 10), 10)
    }

    func testMemoryCurveUsesTheServerBandsAndSkipsMissingCounts() throws {
        let json = #"{"code":1,"data":{"curves":[{"time":200,"range010":2,"range1120":4,"range2130":3,"range100":9},{"time":100,"range100":0}]}}"#
        let points = try MemoryPoint.decode(Data(json.utf8))
        XCTAssertEqual(points.map(\.time), [100, 200])
        XCTAssertEqual(points[0].bands.map(\.id), ["已熟识"])
        XCTAssertEqual(points[1].bands.map(\.words), [2, 7, 9])
        XCTAssertNotNil(try? MemoryPoint.decode(Data(#"{"code":1,"data":{"curves":[]}}"#.utf8)))
        XCTAssertThrowsError(try MemoryPoint.decode(Data(#"{"code":1,"data":{}}"#.utf8)))
        XCTAssertThrowsError(try MemoryPoint.decode(Data(#"{"code":401,"message":"请登录"}"#.utf8)))
    }

    func testCurrentPointUsesOnlyReturnedRecordsAndReplacesTheSameDay() throws {
        let json = #"{"code":1,"data":{"total":12,"curves":[{"time":100,"range100":9}],"records":[{"cut":0,"halfTime":15},{"cut":0,"halfTime":100},{"cut":1,"halfTime":2}]}}"#
        let points = try MemoryPoint.decode(Data(json.utf8), now: Date(timeIntervalSince1970: 200))
        XCTAssertEqual(points.count, 1)
        XCTAssertEqual(points.first?.time, 200)
        XCTAssertEqual(points.first?.bands.map(\.words), [0, 1, 0, 1])
    }

    func testServerWordCountersPreserveReportedZeroAndMissingFields() throws {
        var fields: [Int: PlanValue] = [1: .number(10), 2: .number(30_000), 3: .boolean(false),
            4: .number(13), 5: .number(20260520), 6: .number(20260507)]
        XCTAssertNil(try AccountTopicRecord(row: .fields(fields)).attempts)
        fields[8] = .number(0)
        fields[9] = .number(3)
        fields[11] = .number(1)
        let word = try AccountTopicRecord(row: .fields(fields))
        XCTAssertEqual(word.correct, 0)
        XCTAssertEqual(word.attempts, 3)
        XCTAssertEqual(word.reviews, 1)
    }

    func testExamSearchDeduplicationAndDamagedAudioRowsDoNotHideOtherTracks() async throws {
        func text(_ name: String) -> PlanValue { .binary(Data(name.utf8)) }
        let paper: PlanValue = .fields([1: .number(11), 2: text("  2026 年 6 月 CET-6 第一套 ")])
        let service = ExamAudioService { query in
            switch query {
            case .exams: return .list([paper, paper])
            case .examTracks:
                return .list([
                    .fields([1: text("https://example.org/second.mp3"), 3: text("Part B"), 6: .number(2)]),
                    .fields([3: text("Part A"), 6: .number(1)]),
                    .fields([1: text("//example.org/final.mp3"), 3: text(" "), 4: text("附录")])
                ])
            default: throw PlanError.invalidData
            }
        }
        let items = try await service.papers(category: 4)
        XCTAssertEqual(items.count, 1)
        let paperItem = try XCTUnwrap(items.first)
        XCTAssertTrue(paperItem.matches("２０２６ cet-6"))
        XCTAssertFalse(paperItem.matches("2026 CET-4"))
        XCTAssertTrue(paperItem.matches(" "))
        let tracks = try await service.tracks(exam: 11)
        XCTAssertEqual(tracks.map(\.title), ["Part A", "Part B", "附录"])
        XCTAssertNil(tracks.first?.url)
        XCTAssertEqual(tracks[1].url?.lastPathComponent, "second.mp3")
        XCTAssertEqual(tracks.last?.url?.scheme, "https")
    }

    func testOfficialExamDirectoryFiltersLevelsAndOrdersAudio() async throws {
        func named(_ id: Int64, _ text: String) -> PlanValue {
            .fields([1: .number(id), 2: .binary(Data(text.utf8))])
        }
        func track(_ n: Int64) -> PlanValue {
            .fields([1: .binary(Data("https://example.org/\(n).mp3".utf8)),
                     3: .binary(Data("Part \(n)".utf8)), 6: .number(n)])
        }
        let service = ExamAudioService { query in
            switch query {
            case .examCategories: return .list([named(2, "大学英语四级"), named(7, "CET-6"), named(9, "专业四级")])
            case .exams(2): return .list([named(8, "听力第一套")])
            case .examTracks(8): return .list([track(2), track(1)])
            default: throw PlanError.invalidData
            }
        }
        let categories = try await service.categories()
        XCTAssertEqual(categories.map(\.id), [2, 7])
        let papers = try await service.papers(category: 2)
        XCTAssertEqual(papers.map(\.id), [8])
        let tracks = try await service.tracks(exam: 8)
        XCTAssertEqual(tracks.map(\.title), ["Part 1", "Part 2"])
        XCTAssertEqual(tracks.last?.url?.lastPathComponent, "2.mp3")
        XCTAssertNil(ExamAudioService.mediaURL("file:///tmp/audio.mp3"))
    }
}
