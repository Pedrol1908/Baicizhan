import Foundation
import Observation

struct Confusion: Identifiable, Codable, Sendable {
    let id, target, meaning, wrong: String
    var wrongMeaning: String?
    var mistakes = 0
    var passes = 0
    var misses = 0
    var priority: Int { max(1, 3 * mistakes + 2 * misses - passes) }
}

struct TrainingRecords: Codable {
    struct Daily: Codable {
        var attempts = 0
        var correct = 0
        var categories: [String: Int] = [:]
    }
    var days: [Int: Daily] = [:]
    var finished: [String: Int] = [:]
    var pairs: [String: Confusion] = [:]
    var favorites = Set<String>()

    mutating func register(_ word: VocabularyWord, choice: StudyChoice, english: Bool) {
        guard word.key != choice.word, !choice.word.isEmpty else { return }
        let id = "\(word.key)|\(choice.word)"
        let detail = english ? choice.meaning : choice.title
        var pair = pairs[id] ?? Confusion(id: id, target: word.text, meaning: word.studyMeaning,
                                          wrong: choice.word, wrongMeaning: detail)
        if let detail, !detail.isEmpty { pair.wrongMeaning = detail }
        pair.mistakes += 1
        pairs[id] = pair
    }

    var ranked: [Confusion] {
        pairs.values.sorted { a, b in
            a.priority == b.priority ? a.id < b.id : a.priority > b.priority
        }
    }

    func practiceQueue() -> [Confusion] {
        let ordered = Array(ranked.prefix(15))
        var result: [Confusion] = []
        for turn in 0..<3 {
            for pair in ordered where turn == 0 || pair.priority > turn * 3 {
                if result.last?.id != pair.id { result.append(pair) }
            }
        }
        return result
    }
}

@Observable @MainActor
final class TrainingJournal {
    private(set) var records = TrainingRecords()
    private let file: URL
    private var readable = true
    var error: String?

    init(file: URL) {
        self.file = file
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do { records = try JSONDecoder().decode(TrainingRecords.self, from: Data(contentsOf: file)) }
        catch { readable = false; self.error = "本机训练记录暂时无法读取，原文件已保留。" }
    }

    func update(_ edit: (inout TrainingRecords) -> Void) {
        guard readable else { return }
        var copy = records
        edit(&copy)
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(copy).write(to: file, options: .atomic)
            records = copy
        } catch { self.error = "本机训练记录保存失败。" }
    }

    func log(_ category: String, correct: Int = 0, count: Int = 0, article: String? = nil, pair: String? = nil) {
        let day = ReadingLibrary.day()
        update { log in
            var daily = log.days[day] ?? TrainingRecords.Daily()
            daily.attempts += count
            daily.correct += correct
            daily.categories[category, default: 0] += 1
            log.days[day] = daily
            if let article { log.finished[article] = day }
            if let pair {
                if correct > 0 { log.pairs[pair]?.passes += 1 } else { log.pairs[pair]?.misses += 1 }
            }
        }
    }
}
