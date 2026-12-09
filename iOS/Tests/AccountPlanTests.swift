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
}
