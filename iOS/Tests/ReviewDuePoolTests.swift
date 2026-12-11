import XCTest
@testable import VocabularyPractice

final class ReviewDuePoolTests: XCTestCase {
    private func record(_ topic: Int, interval: Int, due: Int, stage: Int = 50_000,
                        last: Int = 20240227, removed: Bool = false) -> AccountTopicRecord {
        AccountTopicRecord(topic: topic, stage: stage, removed: removed, interval: interval,
                           nextReviewDay: due, lastStudyDay: last)
    }

    /// 官方 d0.c：三个池子互斥——到期（interval<100 且到期）、未来候选（interval<100 未到期）、长间隔（interval>=100）。
    func testThreePoolsSplit() {
        let topics = DayTopics(roadmap: [1, 2, 3, 4, 5],
                               records: [record(1, interval: 3, due: 20240301),
                                         record(2, interval: 9, due: 20240305),
                                         record(3, interval: 120, due: 20240229),
                                         record(4, interval: 200, due: 20240310),
                                         record(5, interval: 4, due: 20240301, removed: true)],
                               today: 20240301)
        XCTAssertEqual(topics.due, [1])
        XCTAssertEqual(topics.future, [2])
        XCTAssertEqual(topics.mastered, [3, 4])
    }

    /// 长间隔词当天学过就不进补足池（对应 h8.f.i 的 lastStudyDay != today）。
    func testMasteredExcludesStudiedToday() {
        let topics = DayTopics(roadmap: [1, 2],
                               records: [record(1, interval: 120, due: 20240301, last: 20240301),
                                         record(2, interval: 150, due: 20240301, last: 20240220)],
                               today: 20240301)
        XCTAssertEqual(topics.mastered, [2])
    }

    /// 未开始的词不进入任何复习池。
    func testUnstartedIsNotInReviewPools() {
        let topics = DayTopics(roadmap: [1, 2],
                               records: [record(1, interval: 0, due: 20240301, stage: 0),
                                         record(2, interval: 3, due: 20240301, stage: 0)],
                               today: 20240301)
        XCTAssertEqual(topics.unstarted, [1, 2])
        XCTAssertTrue(topics.due.isEmpty)
        XCTAssertTrue(topics.future.isEmpty)
        XCTAssertTrue(topics.mastered.isEmpty)
    }

    /// 池内排序：到期日优先，同日按词书顺序。
    func testPoolOrdering() {
        let topics = DayTopics(roadmap: [10, 11, 12],
                               records: [record(10, interval: 4, due: 20240301),
                                         record(11, interval: 4, due: 20240228),
                                         record(12, interval: 4, due: 20240301)],
                               today: 20240301)
        XCTAssertEqual(topics.due, [11, 10, 12])
    }
}
