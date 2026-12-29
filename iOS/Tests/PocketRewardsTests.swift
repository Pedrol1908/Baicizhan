import XCTest
@testable import VocabularyPractice

final class PocketRewardsTests: XCTestCase {
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return cal
    }

    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 12))!
    }

    private func group(_ offset: Int = 0, count: Int = 10, missed: Int = 0,
                       combo: Int? = nil) -> StudyReceipt {
        let date = calendar.date(byAdding: .day, value: offset, to: now)!
        return StudyReceipt(id: UUID(), mode: .review, date: date, wordCount: count,
                            attempts: count + missed, correctAnswers: count, missedWords: missed,
                            wordIDs: nil, maxCombo: combo)
    }

    func testRepeatedReceiptAndFutureDateCannotAwardExtraExperience() {
        let finished = group(missed: 2, combo: 4)
        var synced = finished
        synced.synced = true
        let input = [finished, synced, group(1), group(count: 0)]
        let result = PocketRewards(receipts: input, now: now, calendar: calendar)
        XCTAssertEqual(PocketRewards.xp(finished), 18)
        XCTAssertEqual(result.xp, 18)
        XCTAssertEqual(result.words, 10)
        XCTAssertEqual(result.rounds, 1)
        XCTAssertEqual(result.bestCombo, 4)
        XCTAssertEqual(result.perfectGroups, 0)
        XCTAssertEqual(result.recentDays.last?.groups, 1)
        XCTAssertEqual(result.unlockedScenes, Set([0]))
        XCTAssertFalse(result.isUnlocked(-1))
        XCTAssertFalse(result.isUnlocked(4))
    }

    func testHeatmapUsesLocalMidnightsAndStreakSurvivesDaylightSaving() {
        let input = [group(-4), group(-3), group(-1), group(-2), group(), group(), group(-7)]
        let result = PocketRewards(receipts: input, now: now, calendar: calendar)
        XCTAssertEqual(result.streak, 5)
        XCTAssertEqual(result.bestStreak, 5)
        XCTAssertEqual(result.recentDays.count, 56)
        XCTAssertEqual(Set(result.recentDays.map(\.id)).count, 56)
        XCTAssertEqual(result.recentDays.last?.words, 20)
        XCTAssertEqual(result.recentDays.reduce(0) { $0 + $1.xp }, result.xp)
        let later = calendar.date(byAdding: .day, value: 1, to: now)!
        let paused = PocketRewards(receipts: input, now: later, calendar: calendar)
        XCTAssertEqual(paused.streak, 0)
        XCTAssertEqual(paused.bestStreak, 5)
        XCTAssertTrue(paused.badges.contains { $0.id == "trail" && $0.earned })
    }

    func testSceneUnlocksAndLevelBoundariesArePerProfile() {
        let full = PocketRewards(receipts: (0..<15).map { _ in group() }, now: now, calendar: calendar)
        XCTAssertEqual(full.xp, 300)
        XCTAssertEqual(full.level, 4)
        XCTAssertEqual(full.nextXP, 400)
        XCTAssertEqual(full.unlockedScenes, Set(0...3))
        let threshold = PocketRewards(receipts: [group(), group(), group(count: 5)], now: now, calendar: calendar)
        XCTAssertEqual(threshold.unlockedScenes, Set([0, 1]))
        let empty = PocketRewards(receipts: [], now: now, calendar: calendar)
        XCTAssertEqual(empty.unlockedScenes, Set([0]))
        XCTAssertTrue(empty.badges.allSatisfy { !$0.earned })
    }

    func testFirstTryRadarSeparatesSpellingAndDoesNotRewardCorrections() {
        let finished = group()
        let answer = StudyMoment(promptID: UUID(), wordID: UUID(), wordKey: "adapt", when: now,
                                 correct: true, hinted: false, first: true, mistaken: nil, ms: 800,
                                 questionKind: .meaning)
        var correction = answer
        correction.correction = true
        var guess = answer
        guess.guessed = true
        var journal = TrainingRecords()
        var data = StudyInsights()
        data.rounds[finished.id] = [answer, correction, guess]
        journal.insights = data
        journal.spellings = [SpellingSample(wordID: answer.wordID, key: "adapt", when: now,
                                            independent: true, promptID: UUID())]
        let radar = PocketRadarScores(records: journal, now: now)
        XCTAssertEqual(radar.scores[.meaning]?.percent, 50)
        XCTAssertEqual(radar.scores[.meaning]?.total, 2)
        XCTAssertEqual(radar.scores[.spelling]?.percent, 100)
        XCTAssertNil(radar.scores[.context])
        let rewards = PocketRewards(receipts: [finished], insights: data, now: now, calendar: calendar)
        XCTAssertEqual(rewards.bestCombo, 1)
    }
}
