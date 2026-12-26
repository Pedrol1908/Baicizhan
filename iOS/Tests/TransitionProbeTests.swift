import XCTest
@testable import VocabularyPractice

final class TransitionProbeTests: XCTestCase {
    func testFirstCallbackAndLaterStallsAreSeparateSignals() throws {
        var window = FrameWindow(action: .next)
        window.record(0.44, expected: 1.0 / 60)
        XCTAssertNil(TransitionStats([window], for: .next))
        window.record(.nan, expected: 0.016)
        window.record(0.008, expected: 1.0 / 120)
        window.record(0.025, expected: 1.0 / 60)
        let result = try XCTUnwrap(TransitionStats([window], for: .next))
        XCTAssertEqual(window.firstMS, 440)
        XCTAssertEqual(window.peakMS, 440)
        XCTAssertEqual(result.peak, 25)
        XCTAssertEqual(result.total, 2)
        XCTAssertEqual(result.long, 0)
        XCTAssertNil(TransitionStats([window], for: .mistake))
    }

    func testLateFirstCallbackExtendsWindowAndFinalStallIsNotTruncated() throws {
        XCTAssertEqual(FrameWindow.deadline(start: 3, first: 3.01), 3.45, accuracy: 0.001)
        XCTAssertEqual(FrameWindow.deadline(start: 3, first: 3.65), 3.95, accuracy: 0.001)
        var window = FrameWindow(action: .retry)
        for value in [0.65, 0.28, 0.12, 0.39] { window.record(value, expected: 0.016) }
        let result = try XCTUnwrap(TransitionStats([window], for: .retry))
        XCTAssertEqual(result.total, 2)
        XCTAssertEqual(result.long, 2)
        XCTAssertEqual(result.peak, 280)
    }

    func testEachActionContributesOnePeakRegardlessOfRefreshRate() throws {
        var windows = [FrameWindow(action: .automatic)]
        for ms in 1...100 {
            var row = FrameWindow(action: .automatic)
            row.record(0.03, expected: 0.016)
            row.record(Double(ms) / 1000, expected: 0.016)
            if ms > 50 { row.record(0.01, expected: 0.016) }
            windows.append(row)
        }
        let result = try XCTUnwrap(TransitionStats(windows, for: .automatic))
        XCTAssertEqual(result.count, 100)
        XCTAssertEqual(result.total, 150)
        XCTAssertEqual(result.median, 50)
        XCTAssertEqual(result.p95, 95)
        XCTAssertEqual(result.peak, 100)
        XCTAssertEqual(result.long, 76)
    }
}
