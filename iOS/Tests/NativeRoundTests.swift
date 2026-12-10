import XCTest
@testable import VocabularyPractice

/// An offline service with one learning word left today, two untouched words and no pending round.
private final class RoundFixture: NativeRoundTransport {
    let day: Int64 = 20261210
    let clock: Int64 = 1796904000000
    var version: Int64 = 5
    var active: PlanValue?
    var records: [PlanValue] = []
    var starts = 0
    var finishes = 0
    var loseReply = false
    var rejectDeliverySilently = false
    var offline = false
    var lastFinish: NativeCommit?
    var lastStart: NativeStart?

    func read(_ query: PlanQuery) async throws -> PlanValue {
        switch query {
        case .home:
            let info: PlanValue = .fields([1: .number(9), 4: .number(10)])
            let progress: PlanValue = .fields([1: .number(1), 2: .number(0), 4: .list(active.map { [$0] } ?? [])])
            return .fields([4: .list([.fields([1: info, 2: progress, 3: .number(7)])])])
        case .plans: return .fields([3: .list([.fields([1: .number(9), 4: .number(1)])])])
        case .records: return .fields([1: .list(records), 4: .number(version)])
        case .roadmap: return .fields([1: .list([.number(71), .number(72)])])
        case .sync: return .fields([3: .number(version), 5: .number(clock), 6: .number(9)])
        case .ownedBooks: return .list([])
        default: throw PlanError.invalidData
        }
    }

    func write(_ write: PlanWrite) async throws -> PlanValue {
        if offline { throw URLError(.notConnectedToInternet) }
        switch write {
        case .startRound(let value):
            starts += 1
            lastStart = value
            let row: PlanValue = .fields([1: .binary(Data("round-A".utf8)), 2: .number(Int64(value.category)),
                3: .number(3), 4: .list(value.rows.map {
                    .fields([1: .number(Int64($0.topic)), 2: .number(Int64($0.interval)), 3: .number(Int64($0.updatedDay))])
                }), 5: .number(value.mode == .learning ? 1 : 3), 6: .number(Int64(value.day))])
            if !rejectDeliverySilently { active = row }
            if loseReply || rejectDeliverySilently { throw URLError(.networkConnectionLost) }
            return .fields([1: row])
        case .finishRound(let value):
            lastFinish = value
            finishes += 1
            if rejectDeliverySilently { throw URLError(.networkConnectionLost) }
            active = nil
            version += 1
            records = value.rows.map { row in
                .fields([1: .number(Int64(row.topic)), 2: .number(Int64(value.stage)), 3: .boolean(false),
                         4: .number(Int64(row.interval)), 5: .number(Int64(row.due)), 6: .number(Int64(value.day)),
                         7: .number(value.clock), 11: .number(Int64(row.reviewCount))])
            }
            if loseReply { throw URLError(.networkConnectionLost) }
            return .fields([3: .number(version)])
        default: throw PlanError.invalidData
        }
    }
}

@MainActor
final class NativeRoundTests: XCTestCase {
    private var directory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }
    private func service(_ fixture: RoundFixture, _ directory: URL) -> NativeRoundService {
        NativeRoundService(client: fixture, journalDirectory: directory, timeZone: TimeZone(secondsFromGMT: 0)!)
    }

    private func open(_ service: NativeRoundService) async throws -> NativeRound {
        try await service.open(bookID: 9, mode: .learning, expectedDay: 20261210, proposedTopics: [71])
    }

    private let answer = NativeWordAnswer(topic: 71, correct: 2, attempts: 3, usageMS: 1700,
                                          firstCorrect: false, firstSpelling: false)

    func testDailyTailAndLostReplyAreRecoveredWithoutRepeatingWrites() async throws {
        let dir = directory
        defer { try? FileManager.default.removeItem(at: dir) }
        let fixture = RoundFixture()
        let session = service(fixture, dir)
        fixture.loseReply = true
        let round = try await open(session)
        XCTAssertEqual(round.topics, [71])
        XCTAssertEqual(fixture.starts, 1)
        let wire = PlanWrite.startRound(try XCTUnwrap(fixture.lastStart)).frame()
        XCTAssertEqual(wire, Data(base64Encoded: "AAAAKYIhAQtzdGFydF9yb3VuZBwVEhkcFY4BFQAVAAAWChW0pakTFQIVAAAA"))
        let resumed = try await open(session)
        XCTAssertEqual(resumed, round)
        XCTAssertEqual(fixture.starts, 1)
        try await session.finish(round: round, answers: [answer], combo: 1)
        let finished = PlanWrite.finishRound(try XCTUnwrap(fixture.lastFinish)).frame()
        // These two frames were independently encoded by Apache Thrift CompactProtocol.
        XCTAssertEqual(finished, Data(base64Encoded: "AAAAT4IhAQxmaW5pc2hfcm91bmQcGAdyb3VuZC1BFgoZHBWOARWgnAESFQIVtqWpExW0pakTFoDomP3LaBUEFQYVyBoVAgAVBhUCFQAVBiUAAAA="))
        try await service(fixture, dir).finish(round: round, answers: [answer], combo: 1)
        XCTAssertEqual(fixture.finishes, 1)
    }

    func testIncompleteAnswersOrChangedRoundCannotWrite() async throws {
        let dir = directory
        defer { try? FileManager.default.removeItem(at: dir) }
        let fixture = RoundFixture()
        let session = service(fixture, dir)
        let round = try await open(session)
        do { try await session.finish(round: round, answers: [], combo: 0); XCTFail("Incomplete round") }
        catch {}
        fixture.active = nil
        do {
            _ = try await session.open(bookID: 9, mode: .learning, expectedDay: 20261210,
                                       proposedTopics: round.topics, expectedRoundID: round.id)
            XCTFail("A consumed round cannot open a new one")
        } catch {}
        do { try await session.finish(round: round, answers: [answer], combo: 1); XCTFail("Changed round") }
        catch {}
        XCTAssertEqual(fixture.starts, 1)
        XCTAssertEqual(fixture.finishes, 0)
    }

    func testUncertainFinishOnlyChecksAndNeverSendsAgain() async throws {
        let dir = directory
        defer { try? FileManager.default.removeItem(at: dir) }
        let fixture = RoundFixture()
        let session = service(fixture, dir)
        let round = try await open(session)
        fixture.rejectDeliverySilently = true
        for _ in 0..<2 {
            do { try await service(fixture, dir).finish(round: round, answers: [answer], combo: 1); XCTFail("Pending") }
            catch {}
        }
        XCTAssertEqual(fixture.finishes, 1)
    }

    func testOfflineBeforeDeliveryCanBeRetriedAfterRestart() async throws {
        let dir = directory
        defer { try? FileManager.default.removeItem(at: dir) }
        let fixture = RoundFixture()
        fixture.offline = true
        do { _ = try await open(service(fixture, dir)); XCTFail("Offline start") } catch {}
        fixture.offline = false
        let round = try await open(service(fixture, dir))
        fixture.offline = true
        do { try await service(fixture, dir).finish(round: round, answers: [answer], combo: 1); XCTFail("Offline finish") }
        catch {}
        fixture.offline = false
        try await service(fixture, dir).finish(round: round, answers: [answer], combo: 1)
        XCTAssertEqual(fixture.starts, 1)
        XCTAssertEqual(fixture.finishes, 1)
    }

    func testNoStartForStaleDayOrOverQuotaOrFutureReview() async {
        let dir = directory
        defer { try? FileManager.default.removeItem(at: dir) }
        let fixture = RoundFixture()
        let session = service(fixture, dir)
        for (day, topics) in [(Int32(20261209), [Int32(71)]), (Int32(20261210), [Int32(71), 72])] {
            do {
                _ = try await session.open(bookID: 9, mode: .learning, expectedDay: day, proposedTopics: topics)
                XCTFail("Stale daily group")
            } catch {}
        }
        fixture.records = [.fields([1: .number(71), 2: .number(50000), 3: .boolean(false), 4: .number(2),
                                     5: .number(20261213), 6: .number(20261208)])]
        do {
            _ = try await session.open(bookID: 9, mode: .review, expectedDay: 20261210, proposedTopics: [71])
            XCTFail("No due word today")
        } catch {}
        XCTAssertEqual(fixture.starts, 0)
    }

    func testReviewUsesPublishedBaselineAndRealFirstAnswer() async throws {
        let dir = directory
        defer { try? FileManager.default.removeItem(at: dir) }
        let fixture = RoundFixture()
        fixture.records = [.fields([1: .number(71), 2: .number(50000), 3: .boolean(false),
            4: .number(2), 5: .number(20261210), 6: .number(20261208), 11: .number(3)])]
        let session = service(fixture, dir)
        let round = try await session.open(bookID: 9, mode: .review, expectedDay: 20261210, proposedTopics: [71])
        XCTAssertEqual(round.rows.first?.updatedDay, 20261208)
        try await session.finish(round: round, answers: [answer], combo: 1)
        let commit = try XCTUnwrap(fixture.lastFinish)
        XCTAssertEqual(commit.rows.first?.interval, 2)
        XCTAssertEqual(commit.rows.first?.reviewCount, 4)
        XCTAssertEqual(commit.rows.first?.due, 20261212)
    }
}
