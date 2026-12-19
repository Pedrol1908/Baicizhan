import Foundation

/// A robust, per-question-type baseline. Keep the cutoff on each observation so
/// changing one's pace tomorrow doesn't change yesterday's results.
enum RecallPace {
    static func cutoff(_ samples: [Int]) -> Int {
        let sorted = samples.filter { (250...30_000).contains($0) }.suffix(60).sorted()
        guard sorted.count >= 12 else { return 5_000 }
        let middle = sorted[sorted.count / 2]
        let deviations = sorted.map { abs($0 - middle) }.sorted()
        return min(15_000, max(2_500, middle + max(1_000, 3 * deviations[deviations.count / 2])))
    }
}

/// The FSRS-6 memory equations, default weights from py-fsrs 6.3.0.
/// No scheduling or writes. One conservative observation per word and round.
struct Retention: Sendable {
    static let defaults: [Double] = [0.212,1.2931,2.3065,8.2956,6.4133,0.8334,3.0194,0.001,
        1.8722,0.1666,0.796,1.4835,0.0614,0.2629,1.6483,0.6014,1.8729,0.5425,0.0912,0.0658,0.1542]
    let parameters: RecallParameters
    private var w: [Double] { parameters.weights }
    private var factor: Double { parameters.factor }
    private(set) var stability: Double
    private(set) var difficulty: Double
    private(set) var last: Date
    private(set) var count: Int = 1

    static func grade(_ row: StudyMoment) -> Int {
        if !row.correct || row.guessed { return 1 }
        if row.hinted || row.hesitant { return 2 }
        if let duration = row.ms, duration > 0, duration <= min(2000, (row.cutoffMS ?? 5000) / 3) { return 4 }
        return 3
    }

    private static func initial(_ grade: Int, _ w: [Double]) -> Double {
        w[4] - exp(w[5] * Double(grade - 1)) + 1
    }

    init(grade: Int, at date: Date, parameters: RecallParameters = .baseline) {
        self.parameters = parameters
        let w = parameters.weights
        let g = max(1, min(grade, 4))
        stability = w[g - 1]
        difficulty = max(1, min(Self.initial(g, w), 10))
        last = date
    }

    func probability(at date: Date) -> Double {
        let t = max(0, date.timeIntervalSince(last) / 86400)
        return pow(1 + factor * t / stability, -w[20])
    }

    var threshold: Date { last.addingTimeInterval(86400 * stability) }

    mutating func observe(grade: Int, at date: Date) {
        guard date >= last, (1...4).contains(grade) else { return }
        let days = floor(date.timeIntervalSince(last) / 86400)
        let s = stability, d = difficulty
        let r = pow(1 + factor * days / s, -w[20])
        let next: Double
        if days < 1 {
            let gain = exp(w[17] * (Double(grade) - 3 + w[18])) * pow(s, -w[19])
            next = s * (grade >= 3 ? max(1, gain) : gain)
        } else if grade == 1 {
            let loss = w[11] * pow(d, -w[12]) * (pow(s + 1, w[13]) - 1) * exp((1 - r) * w[14])
            next = min(loss, s / exp(w[17] * w[18]))
        } else {
            let boost = grade == 2 ? w[15] : grade == 4 ? w[16] : 1
            let gain = exp(w[8]) * (11 - d) * pow(s, -w[9]) * (exp((1 - r) * w[10]) - 1)
            next = s * (1 + gain * boost)
        }
        stability = max(0.001, next)
        let adjusted = d - w[6] * Double(grade - 3) * (10 - d) / 9
        difficulty = min(10, max(1, w[7] * Self.initial(4, w) + (1 - w[7]) * adjusted))
        last = date
        count += 1
    }

    static func forecasts(_ data: StudyInsights, at now: Date = .now) -> [UUID: Retention] {
        var events: [UUID: [(Date, Int)]] = [:]
        for rows in data.rounds.values {
            var batch: [UUID: (Date, Int)] = [:]
            for row in rows where row.first && row.correction != true && row.when <= now {
                let old = batch[row.wordID]
                batch[row.wordID] = (max(old?.0 ?? row.when, row.when), min(old?.1 ?? 4, grade(row)))
            }
            for (id, value) in batch { events[id, default: []].append(value) }
        }
        let histories = events.mapValues { samples in
            samples.sorted { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 < $1.0 }
        }
        let fit = RecallParameters.fit(histories)
        return histories.compactMapValues { ordered in
            guard let first = ordered.first else { return nil }
            var model = Self(grade: first.1, at: first.0, parameters: fit)
            for row in ordered.dropFirst() { model.observe(grade: row.1, at: row.0) }
            return model
        }
    }
}

struct SpellingSample: Codable, Sendable {
    let wordID: UUID
    let key: String
    let when: Date
    let independent: Bool
    let promptID: UUID
}

enum WordSkill: String, CaseIterable, Sendable {
    case meaning = "释义辨认", reverse = "反向识词", context = "语境理解", listening = "听音辨词", spelling = "拼写回忆"

    static func category(_ kind: QuestionKind) -> Self {
        switch kind {
        case .meaning, .wordPicture: .meaning
        case .pictureWord: .reverse
        case .sentence, .sentenceWord, .sentencePicture: .context
        case .listening, .audioWord: .listening
        case .spelling: .spelling
        }
    }
}

struct SkillCount: Codable, Sendable {
    var correct = 0, total = 0
    mutating func add(_ success: Bool) { total += 1; if success { correct += 1 } }
    var percent: Int? { total > 0 ? Int((Double(correct) * 100 / Double(total)).rounded()) : nil }
}

struct AbilitySummary: Identifiable, Sendable {
    let id: UUID
    let key: String
    var scores: [WordSkill: SkillCount] = [:]
    var memory: Retention?
    mutating func add(_ dimension: WordSkill, _ success: Bool) {
        scores[dimension, default: SkillCount()].add(success)
    }
}

extension TrainingRecords {
    func analysis(at now: Date) -> [UUID: AbilitySummary] {
        var all = [UUID: AbilitySummary]()
        let data = insights ?? StudyInsights()
        let memory = Retention.forecasts(data, at: now)
        for row in data.rounds.values.joined() where row.first && row.correction != true && row.when <= now {
            if all[row.wordID] == nil {
                all[row.wordID] = AbilitySummary(id: row.wordID, key: row.wordKey, memory: memory[row.wordID])
            }
            if let kind = row.questionKind {
                all[row.wordID]?.add(WordSkill.category(kind), row.independent)
            }
        }
        for row in spellings ?? [] where row.when <= now {
            all[row.wordID, default: AbilitySummary(id: row.wordID, key: row.key)].add(.spelling, row.independent)
        }
        return all
    }

    func skills(for word: VocabularyWord) -> [WordSkill: SkillCount] {
        guard let row = analysis(at: .now)[word.id], row.key == word.key else { return [:] }
        return row.scores
    }
}
