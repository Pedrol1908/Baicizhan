import Foundation

/// All rewards are a projection of settled receipts in the current StudyStore.
/// Reopening a result or retrying its sync cannot award the same round twice.
struct PocketRewards: Sendable {
    static let sceneNames = ["森林", "海岸", "雪山", "城市"]
    static let sceneThresholds = [0, 50, 150, 300]
    static let levelStep = 100

    struct Day: Identifiable, Sendable {
        let id: Date
        var groups = 0
        var words = 0
        var xp = 0
    }

    struct Badge: Identifiable, Sendable {
        let id: String
        let name: String
        let symbol: String
        let goal: String
        let earned: Bool
    }

    private(set) var xp = 0
    private(set) var streak = 0
    private(set) var bestStreak = 0
    private(set) var bestCombo = 0
    private(set) var rounds = 0
    private(set) var words = 0
    private(set) var perfectGroups = 0
    private(set) var days: [Date: Day] = [:]
    let today: Date
    private let calendar: Calendar

    var level: Int { xp / Self.levelStep + 1 }
    var nextXP: Int { level * Self.levelStep }
    var unlockedScenes: Set<Int> { Set(Self.sceneThresholds.indices.filter { isUnlocked($0) }) }
    func isUnlocked(_ scene: Int) -> Bool {
        Self.sceneThresholds.indices.contains(scene) && xp >= Self.sceneThresholds[scene]
    }

    static func xp(_ receipt: StudyReceipt) -> Int {
        guard receipt.attempts > 0, receipt.wordCount > 0 else { return 0 }
        // A retry adds neither a word nor an extra bonus. Limit corrupted legacy counts.
        let count = min(receipt.wordCount, receipt.attempts, 100_000)
        let missed = min(max(0, receipt.missedWords), count)
        return count + (count - missed)
    }

    init(receipts: [StudyReceipt], insights: StudyInsights? = nil,
         now: Date = .now, calendar: Calendar = .current) {
        self.calendar = calendar
        today = calendar.startOfDay(for: now)
        var seen = Set<UUID>()
        for item in receipts where item.date <= now {
            let points = Self.xp(item)
            guard points > 0, seen.insert(item.id).inserted else { continue }
            let date = calendar.startOfDay(for: item.date)
            let count = min(item.wordCount, item.attempts, 100_000)
            var entry = days[date] ?? Day(id: date)
            entry.xp += points
            entry.groups += 1
            entry.words += count
            days[date] = entry
            rounds += 1
            words += count
            xp += points
            if item.missedWords == 0 { perfectGroups += 1 }
            if let combo = item.maxCombo {
                bestCombo = max(bestCombo, min(combo, item.attempts))
            } else if let answers = insights?.rounds[item.id] {
                // Local rounds do not have a native combo. Only independent answers
                // count, never an immediate correction or a later re-test.
                var run = 0
                for row in answers where row.when <= now {
                    run = row.independent && row.correction != true ? run + 1 : 0
                    bestCombo = max(bestCombo, run)
                }
            }
        }
        var previous: Date?
        var chain = 0
        for date in days.keys.sorted() {
            let yesterday = calendar.date(byAdding: .day, value: -1, to: date)
            chain = previous != nil && previous == yesterday ? chain + 1 : 1
            bestStreak = max(bestStreak, chain)
            previous = date
        }
        if previous == today { streak = chain }
    }

    /// Eight columns of seven consecutive local calendar days, ending today.
    var recentDays: [Day] {
        (-55...0).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: today) else { return nil }
            return days[date] ?? Day(id: date)
        }
    }

    var badges: [Badge] {
        [
            Badge(id: "first", name: "启程", symbol: "flag.fill", goal: "完成第一组", earned: rounds > 0),
            Badge(id: "clear", name: "一气呵成", symbol: "checkmark.seal.fill", goal: "一组没有答错", earned: perfectGroups > 0),
            Badge(id: "run", name: "十连击", symbol: "bolt.fill", goal: "一组内连对 10 题", earned: bestCombo >= 10),
            Badge(id: "trail", name: "三日同行", symbol: "pawprint.fill", goal: "连续 3 天完成练习", earned: bestStreak >= 3),
            Badge(id: "week", name: "整周打卡", symbol: "calendar", goal: "连续 7 天完成练习", earned: bestStreak >= 7),
            Badge(id: "explore", name: "旅行家", symbol: "map.fill", goal: "解锁全部 4 个场景", earned: isUnlocked(3))
        ]
    }
}

struct PocketRadarScores: Sendable {
    private(set) var scores = [WordSkill: SkillCount]()

    init(records: TrainingRecords, now: Date = .now) {
        // Same first-try definition as TrainingRecords.analysis, without fitting
        // an FSRS model for every word just to calculate five aggregate rates.
        if let insights = records.insights {
            for rows in insights.rounds.values {
                for answer in rows where answer.first && answer.correction != true && answer.when <= now {
                    guard let kind = answer.questionKind else { continue }
                    scores[WordSkill.category(kind), default: SkillCount()].add(answer.independent)
                }
            }
        }
        for spelling in records.spellings ?? [] where spelling.when <= now {
            scores[.spelling, default: SkillCount()].add(spelling.independent)
        }
    }
}
