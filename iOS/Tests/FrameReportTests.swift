import XCTest
@testable import VocabularyPractice

final class FrameReportTests: XCTestCase {
    func testTracksFirstCallbackSeparatelyFromLongestGap() throws {
        var sample = FrameWindow(action: .mistake)
        sample.record(.nan, expected: 0.016)
        sample.record(0.010, expected: .infinity)
        sample.record(0.012, expected: 0.016)
        sample.record(0.060, expected: 0.016)
        sample.record(5, expected: 0.016)
        let stats = try XCTUnwrap(PracticeFrameStats([sample], for: .mistake))
        XCTAssertEqual(stats.count, 1)
        XCTAssertEqual(stats.median, 12)
        XCTAssertEqual(stats.p95, 12)
        XCTAssertEqual(stats.peak, 60)
        XCTAssertEqual(stats.long, 1)
        XCTAssertEqual(stats.total, 2)
        XCTAssertNil(PracticeFrameStats([sample], for: .swipe))
    }

    func testPercentilesArePerActionAndOmitEmptyWindows() throws {
        var rows = [FrameWindow(action: .swipe)]
        for number in (1...100).reversed() {
            var row = FrameWindow(action: .automatic)
            row.record(Double(number) * 0.002, expected: 0.016)
            rows.append(row)
        }
        var swipe = FrameWindow(action: .swipe)
        swipe.record(0.300, expected: 0.016)
        rows.append(swipe)
        let auto = try XCTUnwrap(PracticeFrameStats(rows, for: .automatic))
        XCTAssertEqual(auto.count, 100)
        XCTAssertEqual(auto.median, 101)
        XCTAssertEqual(auto.p95, 190)
        XCTAssertEqual(auto.peak, 200)
        let manual = try XCTUnwrap(PracticeFrameStats(rows, for: .swipe))
        XCTAssertEqual(manual.count, 1)
        XCTAssertEqual(manual.peak, 300)
    }
}
