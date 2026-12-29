import XCTest
import SwiftUI
@testable import VocabularyPractice

final class PocketNavigationTests: XCTestCase {
    func testOldChoiceAndFullApplicationDoNotCollapseIntoOneMode() {
        XCTAssertEqual(PocketDisplayMode(pocket: false, full: false), .classic)
        XCTAssertEqual(PocketDisplayMode(pocket: false, full: true), .classic)
        XCTAssertEqual(PocketDisplayMode(pocket: true, full: false), .practice)
        XCTAssertEqual(PocketDisplayMode(pocket: true, full: true), .full)
    }

    func testMenuSkipsUnavailableTasksWithoutLosingDirection() {
        let selectable = [false, true, true, false]
        XCTAssertEqual(PocketSelection.selectable(0, enabled: selectable), 1)
        XCTAssertEqual(PocketSelection.selectable(0, step: -1, enabled: selectable), 2)
        XCTAssertEqual(PocketSelection.selectable(3, enabled: selectable), 1)
        XCTAssertEqual(PocketSelection.selectable(2, enabled: selectable), 2)
        XCTAssertEqual(PocketSelection.selectable(0, enabled: []), 0)
        XCTAssertEqual(PocketSelection.selectable(1, enabled: [false, false]), 0)
    }

    func testPocketHomeStartsSmallAndDoesNotOverwriteClassicModuleOrder() {
        XCTAssertNotEqual(HomeModule.key, HomeModule.pocketKey)
        XCTAssertEqual(HomeModule.visible(HomeModule.pocketStandard), [.weak])
        XCTAssertEqual(HomeModule.visible("今日薄弱词|复习日历|今日薄弱词"), [.weak, .calendar])
        XCTAssertEqual(Set(HomeModule.visible(HomeModule.standard)), Set(HomeModule.allCases))
    }

    func testWrapAndPreserveSelectionAcrossAccountRefresh() {
        XCTAssertEqual(PocketSelection.step(0, by: -1, count: 5), 4)
        XCTAssertEqual(PocketSelection.step(4, by: 1, count: 5), 0)
        XCTAssertEqual(PocketSelection.step(0, by: 1, count: 0), 0)
        XCTAssertEqual(PocketSelection.restored(1, old: ["a","b"], new: ["b","c","a"]), 0)
        XCTAssertEqual(PocketSelection.restored(3, old: [], new: ["a","b"]), 1)
        XCTAssertEqual(PocketSelection.restored(3, old: [], new: []), 0)
        for direction in PocketDirection.allCases {
            XCTAssertEqual(PocketKey(direction).direction, direction)
        }
    }

    func testNeverShowCompletionWithoutVerifiedCounts() {
        XCTAssertNil(PocketBookMeter(total: nil, learned: 300).percent)
        XCTAssertNil(PocketBookMeter(total: 0, learned: 0).percent)
        XCTAssertNil(PocketBookMeter(total: 12, learned: nil).percent)
        XCTAssertNil(PocketBookMeter(total: 123, learned: 125).percent)
        XCTAssertFalse(PocketBookMeter(total: 5000, learned: 4999).complete)
        XCTAssertTrue(PocketBookMeter(total: 5000, learned: 5000).complete)
    }

    func testReachableAtBothPositionAndSizeLimits() {
        for width in stride(from: CGFloat(290), through: 580, by: 2) {
            for factor: CGFloat in [0.88, 1.1] {
                for offset: CGFloat in [-0.025, 0.025] {
                    let layout = PocketDeckLayout(width: width, scale: factor, offset: offset)
                    let radius = max(22, layout.pad / 6)
                    var keys = [(layout.speaker, CGFloat(22)), (layout.settings, CGFloat(22)),
                                (layout.confirm, width * 0.215 * factor / 2)]
                    for dir in PocketDirection.allCases {
                        keys.append((dir.point(center: layout.center, x: layout.arm, y: layout.arm), radius))
                    }
                    for (i, button) in keys.enumerated() {
                        let (p, r) = button
                        XCTAssertGreaterThanOrEqual(min(p.x, width - p.x, p.y, width * 0.44 - p.y), r)
                        for (q, s) in keys.dropFirst(i + 1) {
                            XCTAssertGreaterThanOrEqual(hypot(p.x - q.x, p.y - q.y) + 0.001, r + s)
                        }
                    }
                }
            }
        }
    }
}
