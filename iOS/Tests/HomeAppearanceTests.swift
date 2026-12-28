import XCTest
import UIKit
import ImageIO
@testable import VocabularyPractice

final class HomeAppearanceTests: XCTestCase {
    @MainActor
    func testCoverDownsamplingReplacementFailureAndReset() async throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = CoverFile(directory: directory)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 2400, height: 1200)
        let bytes = UIGraphicsImageRenderer(size: size, format: format).pngData { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        let image = try await store.replace(with: bytes)
        XCTAssertEqual(image.width, 1600)
        XCTAssertEqual(image.height, 800)
        do {
            _ = try await store.replace(with: Data([1, 2, 3]))
            XCTFail("Invalid data should not replace the previous cover")
        } catch {}
        let restored = try await CoverFile(directory: directory).read()
        XCTAssertEqual(restored?.width, image.width)
        XCTAssertEqual(restored?.height, image.height)
        try await store.remove()
        try await store.remove()
        let empty = try await store.read()
        XCTAssertNil(empty)
    }

    func testLocalWeekStartsOnMondayAndHasOneTodayAcrossNewYear() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 1, day: 1)))
        let week = WeekActivity(StudyInsights(), on: day, calendar: calendar)
        XCTAssertEqual(week.days.map(\.number), [29, 30, 31, 1, 2, 3, 4])
        XCTAssertEqual(week.days.filter(\.today).map(\.weekday), ["四"])
        XCTAssertEqual(week.streak, 0)
        XCTAssertTrue(week.days.allSatisfy { !$0.studied })
        XCTAssertEqual(HomeModule.visible(HomeModule.standard).first, .confusion)
        XCTAssertEqual(HomeModule.visible("记忆曲线|今日易混词|今日易混词"), [.memory, .confusion])
    }
}
