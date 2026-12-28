import XCTest
import SwiftUI
@testable import VocabularyPractice

final class PocketPracticeTests: XCTestCase {
    private let word = VocabularyWord(text: "adapt", meaning: "v. 适应；改编；调整；使适合",
                                      example: "We adapt to change.", topicID: 17)

    func testCrossHasFourSymmetricArmsAndNoNotchAtTheJoin() {
        let path = PocketCross().path(in: CGRect(x: 0, y: 0, width: 120, height: 120))
        for y in 0..<120 {
            for x in 0..<120 {
                let p = CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)
                let rotated = CGPoint(x: 120 - p.y, y: p.x)
                XCTAssertEqual(path.contains(p), path.contains(rotated))
            }
        }
        XCTAssertTrue(path.contains(CGPoint(x: 42, y: 19)))
        XCTAssertFalse(path.contains(CGPoint(x: 33, y: 10)))
    }

    func testFullHeightShellKeepsDisplayAboveControls() {
        for size in [CGSize(width: 320, height: 530), CGSize(width: 393, height: 759),
                     CGSize(width: 402, height: 728), CGSize(width: 430, height: 780),
                     CGSize(width: 768, height: 956)] {
            let viewport = PocketViewport(size)
            XCTAssertLessThanOrEqual(viewport.width, size.width)
            XCTAssertGreaterThanOrEqual(viewport.top, viewport.width * 0.018)
            XCTAssertGreaterThan(viewport.screenHeight, viewport.width * 0.91)
            XCTAssertGreaterThan(viewport.deckTop, viewport.top + viewport.screenHeight + viewport.width * 0.018)
            XCTAssertLessThanOrEqual(viewport.deckTop + viewport.width * 0.44, size.height)
            if size.width < 500 { XCTAssertEqual(viewport.width, size.width) }
        }
    }

    func testSmallKeyHitRegionsDoNotCollideAcrossWidths() {
        for width in stride(from: CGFloat(286), through: 540, by: 1) {
            let deck = PocketDeckLayout(width: width)
            let padRadius = max(22, deck.pad / 6)
            var buttons: [(CGPoint, CGFloat)] = [(deck.speaker, 22), (deck.settings, 22), (deck.confirm, width * 0.215 / 2)]
            for dir in PocketDirection.allCases {
                buttons.append((dir.point(center: deck.center, x: deck.arm, y: deck.arm), padRadius))
            }
            for (i, button) in buttons.enumerated() {
                let (p, r) = button
                XCTAssertGreaterThanOrEqual(min(p.x, width - p.x), r)
                XCTAssertGreaterThanOrEqual(min(p.y, 0.44 * width - p.y), r)
                for (q, s) in buttons.dropFirst(i + 1) {
                    XCTAssertGreaterThanOrEqual(hypot(p.x - q.x, p.y - q.y) + 0.001, r + s)
                }
            }
        }
    }

    func testDirectionMatchesTheDominantAxisAndIgnoresDrift() {
        XCTAssertNil(PocketDirection.swipe(CGSize(width: -9, height: 4)))
        for dir in PocketDirection.allCases {
            let p = dir.point(center: .zero, x: 44, y: 36)
            XCTAssertEqual(PocketDirection.swipe(CGSize(width: p.x, height: p.y)), dir)
        }
    }

    func testRealRawKeysOnEveryStageAndFreshAttemptAfterRetry() throws {
        for mode in [StudyMode.learning, .review] {
            var round = StudyRound(mode: mode, words: [word], library: StarterDeck.words)
            let total = round.progressTotal
            let original = try XCTUnwrap(round.current)
            let turn = try XCTUnwrap(PocketTurn(round))
            let options = PocketOption.make(original, word: word, pictures: false)
            XCTAssertEqual(options.count, 4)
            let wrong = try XCTUnwrap(options.first { $0.value != word.text && $0.value != word.meaning })
            let selected = PocketPick(turn: turn, direction: wrong.direction, value: wrong.value)
            XCTAssertNotNil(selected.option(in: turn, options: options))
            round.answer(wrong.value, word: word)
            XCTAssertEqual(round.feedback?.correct, false)
            XCTAssertNil(AutoTurnKey.make(round, accepted: original.id, enabled: true, paused: false, delay: 0))
            XCTAssertNil(selected.option(in: try XCTUnwrap(PocketTurn(round)), options: options))
            round.advance()
            let replay = try XCTUnwrap(round.current)
            let shuffled = PocketOption.make(replay, word: word, pictures: false)
            XCTAssertEqual(Set(shuffled.map(\.value)), Set(options.map(\.value)))
            XCTAssertTrue(zip(shuffled, options).allSatisfy { $0.0.value != $0.1.value })
            XCTAssertEqual(replay.id, original.id)
            XCTAssertNil(selected.option(in: try XCTUnwrap(PocketTurn(round)), options: options))
            for i in 0...total {
                let prompt = try XCTUnwrap(round.current)
                let expected = prompt.kind.selectsEnglish ? word.text : word.meaning
                let current = PocketOption.make(prompt, word: word, pictures: true)
                let choice = try XCTUnwrap(current.first { $0.value == expected })
                round.answer(choice.value, word: word)
                XCTAssertEqual(round.feedback?.correct, true)
                XCTAssertEqual(round.progressCompleted, i)
                if i == 0 { XCTAssertEqual(round.correctFeedbackTitle, "已订正") }
                if i == 1 { XCTAssertTrue(prompt.isRetry) }
                if i == total {
                    XCTAssertNil(AutoTurnKey.make(round, accepted: prompt.id, enabled: true, paused: false, delay: 0))
                }
                round.advance()
            }
            XCTAssertTrue(round.isFinished)
        }
    }

    func testLegacyPictureAnswersKeepTopicIDsAndSpellingUsesKeyboard() throws {
        let photos = try (1...4).map { i -> PictureChoice in
            let item = VocabularyWord(text: "item\(i)", meaning: "图片\(i)", topicID: Int32(i),
                                      imageURL: "https://example.org/\(i).jpg")
            return try XCTUnwrap(PictureChoice(item))
        }
        let p = StudyPrompt(wordID: word.id, kind: .wordPicture, choices: [], pictures: photos)
        let pictures = PocketOption.make(p, word: word, pictures: true)
        let words = PocketOption.make(p, word: word, pictures: false)
        XCTAssertEqual(pictures.map(\.value), ["1", "2", "3", "4"])
        XCTAssertEqual(words.map(\.value), pictures.map(\.value))
        XCTAssertTrue(words.allSatisfy { $0.image == nil })
        XCTAssertTrue(PocketMode.supported(p, size: .large))
        XCTAssertFalse(PocketMode.supported(p, size: .accessibility1))
        XCTAssertFalse(PocketMode.supported(StudyPrompt(wordID: word.id, kind: .spelling, choices: []), size: .large))
    }
}
