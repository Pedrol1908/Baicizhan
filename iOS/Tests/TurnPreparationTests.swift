import XCTest
import SwiftUI
@testable import VocabularyPractice

final class TurnPreparationTests: XCTestCase {
    private let adapt = VocabularyWord(text: "adapt", meaning: "适应")
    private let adopt = VocabularyWord(text: "adopt", meaning: "采用")

    func testLookaheadSurvivesFeedbackAndRespectsMediaSettings() throws {
        let words = [adapt, adopt]
        var state = StudyState(words: words)
        var group = StudyRound(mode: .review, words: words, library: StarterDeck.words)
        let initial = try XCTUnwrap(PracticeLookahead(group, state: state, accent: .us))
        XCTAssertEqual(initial.next, group.prompts[1].id)
        group.answer(adapt.meaning, word: adapt)
        XCTAssertEqual(initial, PracticeLookahead(group, state: state, accent: .us))
        XCTAssertNotEqual(initial, PracticeLookahead(group, state: state, accent: .uk))
        state.autoPronounce = false
        XCTAssertNotEqual(initial, PracticeLookahead(group, state: state, accent: .us))
        group.advance()
        XCTAssertEqual(initial.next, group.current?.id)
        XCTAssertNil(PracticeLookahead(group, state: state, accent: .us))
    }

    func testRestoredDraftAndSameIDRetryDoNotSharePresentation() throws {
        var group = StudyRound(mode: .spelling, words: [adapt], library: [])
        let id = try XCTUnwrap(group.current?.id)
        group.pauseAnswer(promptID: id, elapsedMilliseconds: 23, usedHint: true,
                          draft: AnswerDraft(promptID: id, spelling: "ada", useTextChoices: false))
        let restored = PracticePresentation(restoring: group)
        XCTAssertEqual(restored.spelling, "ada")
        XCTAssertEqual(restored.hintLevel, 1)
        group.answer("add", word: adapt)
        let before = group
        group.advance()
        let retry = PracticePresentation(from: before, to: group, reduced: false, started: 5)
        XCTAssertEqual(retry.displayedPromptID, id)
        XCTAssertEqual(retry.spelling, "")
        XCTAssertEqual(retry.hintLevel, 0)
        XCTAssertNil(retry.arrival)
        XCTAssertNil(retry.countdown)
        XCTAssertNil(retry.accepted)
        XCTAssertNil(retry.turnStarted)
        XCTAssertEqual(group.progressCompleted, 0)
    }

    func testOptionLayoutKeyIncludesWidthContentAndAccessibilityButNotOrder() {
        func style(_ type: DynamicTypeSize = .large, dense: Bool = false, size: CGFloat = 19) -> ChoiceTypography {
            ChoiceTypography(size: size, dense: dense, tight: false, type: type, bold: false,
                             locale: "zh-Hans", rtl: false, scale: 3)
        }
        let key = style().signature(["n. 采用", "适应"])
        XCTAssertEqual(key, style().signature(["适应", "n. 采用"]))
        XCTAssertNotEqual(key, style(.accessibility2).signature(["n. 采用", "适应"]))
        XCTAssertNotEqual(key, style(dense: true).signature(["n. 采用", "适应"]))
        XCTAssertNotEqual(key, style(size: 23).signature(["n. 采用", "适应"]))
        XCTAssertNotEqual(key, style().signature(["n. 采用", "改编"]))
        ChoiceHeights.clear()
        XCTAssertEqual(ChoiceHeights.height(signature: key, width: 300) { 96 }, 96)
        XCTAssertEqual(ChoiceHeights.height(signature: key, width: 300) { 101 }, 96)
        XCTAssertEqual(ChoiceHeights.height(signature: key, width: 299.9) { 122 }, 122)
        XCTAssertEqual(ChoiceHeights.height(signature: nil, width: 300) { 120 }, 120)
        XCTAssertEqual(ChoiceHeights.height(signature: nil, width: 300) { 92 }, 92)
        ChoiceHeights.clear()
        XCTAssertEqual(ChoiceHeights.height(signature: key, width: 300) { 119 }, 119)
    }

    @MainActor func testRichLabelsUseTheActualFontAndCanBePurged() {
        let title = "v. 改编；n. 采用、采纳"
        let original = MeaningLabel(text: title, fontSize: 18).formatted()
        XCTAssertEqual(original, MeaningLabel(text: title, fontSize: 18).formatted())
        XCTAssertNotEqual(original, MeaningLabel(text: title, fontSize: 26).formatted())
        MeaningLabel.clear()
        XCTAssertEqual(original, MeaningLabel(text: title, fontSize: 18).formatted())
    }

    func testPrecomputedComparisonPreservesHistoryAndUsesActualPair() throws {
        let wrong = StudyChoice(adopt, english: false)
        let prompt = StudyPrompt(wordID: adapt.id, kind: .meaning, stage: 0,
                                 plan: [StudyChoice(adapt, english: false), wrong])
        var journal = TrainingRecords()
        PreparedMistake.warm(prompt, word: adapt)
        XCTAssertTrue(journal.pairs.isEmpty)
        journal.register(adapt, choice: wrong, english: false, kind: .meaning)
        var pair = try XCTUnwrap(journal.pairs[Confusion.key(adapt, wrong)])
        let ready = PreparedMistake.make(adapt, choice: wrong, kind: .meaning, pair: pair)
        XCTAssertEqual(ready.lead, pair.distinction)
        XCTAssertEqual(ready.otherGloss, pair.otherGloss)
        XCTAssertEqual(ready.extra, pair.extraTip(MemoryCue.tip(for: adapt, against: wrong.word)))
        XCTAssertEqual(ready.returning, MissReason.explanation(adapt, choice: wrong, kind: .meaning, previouslyIndependent: true))
        pair.mistakes += 1
        XCTAssertTrue(ready === PreparedMistake.make(adapt, choice: wrong, kind: .meaning, pair: pair))
        let listening = PreparedMistake.make(adapt, choice: wrong, kind: .listening, pair: pair)
        XCTAssertEqual(listening.ordinary, "发音 · 听音辨认")
        pair.wrongMeaning = "收养"
        XCTAssertNotEqual(ready.otherGloss, PreparedMistake.make(adapt, choice: wrong, kind: .meaning, pair: pair).otherGloss)
        PreparedMistake.clear()
        XCTAssertFalse(ready === PreparedMistake.make(adapt, choice: wrong, kind: .meaning, pair: pair))
        XCTAssertEqual(journal.pairs[pair.id]?.mistakes, 1)
    }

    @MainActor func testVoiceReplacementAndCancellationReleaseEveryWaiter() async {
        let voice = SpeechActivity()
        voice.busy = true
        let cancelled = Task { await voice.waitUntilIdle() }
        let continued = Task { await voice.waitUntilIdle() }
        for _ in 0..<100 where voice.waitingCount != 2 { await Task.yield() }
        XCTAssertEqual(voice.waitingCount, 2)
        cancelled.cancel()
        await cancelled.value
        XCTAssertEqual(voice.waitingCount, 1)
        voice.busy = false
        voice.busy = true
        for _ in 0..<100 where voice.waitingCount != 1 { await Task.yield() }
        XCTAssertEqual(voice.waitingCount, 1)
        voice.busy = false
        await continued.value
        XCTAssertEqual(voice.waitingCount, 0)
        await voice.waitUntilIdle()
    }

    func testRetirementIsSingleUseAndCannotReplayAfterCancellation() {
        var source: NSObject? = NSObject()
        let request = SpeechRequest(taking: &source)
        request.prepare { _ in true }
        var player = request.takePrepared()
        XCTAssertNotNil(player)
        request.cancel()
        request.retire(&player)
        XCTAssertNil(player)
        XCTAssertNil(request.takePrepared())
        XCTAssertNotNil(request.takePrepared(discarding: true))
        XCTAssertNil(request.takePrepared(discarding: true))
    }

    func testCountdownStopsUpdatingWhilePausedAndAfterItsDeadline() {
        let now = Date()
        var clock = TurnCountdown(prompt: UUID(), seconds: 3, now: 10)
        let ticks = clock.ticks(at: 10, date: now)
        XCTAssertEqual(ticks.count, 31)
        XCTAssertEqual(ticks.last, now.addingTimeInterval(3))
        XCTAssertEqual(clock.ticks(at: 13, date: now), [now])
        clock.pause(at: 11)
        XCTAssertEqual(clock.ticks(at: 21, date: now), [now])
        clock.resume(at: 22)
        XCTAssertEqual(clock.ticks(at: 22, date: now).last, now.addingTimeInterval(2))
    }

    @MainActor func testTurnPhaseStatisticsBoundMemorySeparateActionsAndClear() {
        let metrics = PracticeMetrics()
        let origin = ProcessInfo.processInfo.systemUptime
        for index in 0..<200 {
            metrics.commit(TurnPhases(action: index.isMultiple(of: 2) ? .next : .automatic,
                start: origin, stopping: 1, stopped: 1.002, committed: 1.009,
                timerLateMS: index.isMultiple(of: 2) ? nil : 3))
        }
        metrics.finish(since: origin)
        XCTAssertEqual(metrics.turns.count, 150)
        XCTAssertNotNil(metrics.turns.last?.arrival)
        XCTAssertEqual(metrics.turns.last?.commitMS, 7)
        XCTAssertEqual(metrics.turns.last?.stopMS, 2)
        XCTAssertEqual(metrics.turns.compactMap(\.timerLateMS).count, 75)
        XCTAssertNil(TurnPhases.summary([]))
        XCTAssertEqual(TurnPhases.summary(Array(1...100)), "50 / 95 ms")
        XCTAssertFalse(TurnPhases.report(metrics.turns.filter { $0.action == .next }).contains("计时偏差"))
        metrics.reset()
        XCTAssertTrue(metrics.turns.isEmpty && metrics.frames.isEmpty && metrics.samples.isEmpty)
    }

    func testFourHundredTurnsRejectExpiredActionsAndPreserveTheQueue() throws {
        let words = (1...20).map { VocabularyWord(text: "item\($0)", meaning: "含义\($0)") }
        let session = UUID()
        var count = 0
        for _ in 0..<20 {
            var group = StudyRound(mode: .review, words: words, library: words)
            for (position, word) in words.enumerated() {
                let input = try XCTUnwrap(PracticeInput(group, presentation: session))
                XCTAssertEqual(group.current?.wordID, word.id)
                group.answer(word.meaning, word: word)
                let answered = group
                let key = AutoTurnKey.make(group, accepted: input.promptID, enabled: true, paused: false, delay: 3)
                XCTAssertEqual(key == nil, position == words.count - 1)
                group.advance()
                let page = PracticePresentation(from: answered, to: group, reduced: false, started: 1)
                XCTAssertNil(page.countdown)
                XCTAssertEqual(page.displayedPromptID, group.current?.id)
                XCTAssertFalse(input.valid(in: group, presentation: session))
                XCTAssertNil(AutoTurnKey.make(group, accepted: input.promptID, enabled: true, paused: false, delay: 3))
                group.advance()
                XCTAssertEqual(group.position, position + 1)
                count += 1
            }
            XCTAssertEqual(group.correctAnswers, words.count)
            XCTAssertTrue(group.isFinished)
        }
        XCTAssertEqual(count, 400)
    }
}
