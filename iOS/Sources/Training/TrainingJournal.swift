import Foundation
import Observation

struct Confusion: Identifiable, Codable, Sendable {
    let id, target, meaning, wrong: String
    var wrongMeaning: String?
    var targetIPA: String?
    var wrongIPA: String?
    var targetAudio: String?
    var wrongAudio: String?
    var targetBritishAudio: String?
    var wrongBritishAudio: String?
    var lastMiss, previousMiss: Date?
    var reason: String?
    var targetExample: String?
    var pinned: Bool?
    var mistakes = 0
    var passes = 0
    var misses = 0
    var priority: Int { max(1, (pinned == true ? 6 : 0) + 3 * mistakes + 3 * misses - 2 * passes) }
    var repetitions: Int { min(5, max(1, (priority + 1) / 3)) }
    var attempts: Int { passes + misses }
    var otherGloss: String? {
        guard let wrongMeaning else { return nil }
        let text = StudyMeaning.compact(wrongMeaning, word: wrong)
        return text.isEmpty ? nil : text
    }
    var cue: String {
        MemoryCue.tip(for: VocabularyWord(text: target, meaning: meaning), against: wrong)
    }

    static func key(_ word: VocabularyWord, _ choice: StudyChoice) -> String {
        "\(word.key)|\(choice.word)"
    }
}

/// An immutable question keeps scoring tied to the actual pair, including reverse prompts.
struct ConfusionQuestion {
    let pair: Confusion
    let prompt: String
    let answer: String
    let choices: [String]

    static func deck(_ pairs: [Confusion]) -> [Self] {
        var seen: [String: Int] = [:]
        return pairs.map { pair in
            let count = seen[pair.id, default: 0]
            seen[pair.id] = count + 1
            let other = pair.otherGloss
            let reverse = count % 2 == 1 && other != nil && other != pair.meaning
            return Self(pair: pair, prompt: reverse ? (other ?? pair.meaning) : pair.meaning,
                        answer: reverse ? pair.wrong : pair.target, choices: [pair.target, pair.wrong].shuffled())
        }
    }
}

struct TrainingRecords: Codable, Sendable {
    struct Daily: Codable, Sendable {
        var attempts = 0
        var correct = 0
        var categories: [String: Int] = [:]
    }
    var days: [Int: Daily] = [:]
    var finished: [String: Int] = [:]
    var pairs: [String: Confusion] = [:]
    var favorites = Set<String>()
    var insights: StudyInsights?
    var shelves: [String: Set<String>]?
    var issues: [IssueNote]?
    var spellingSlips: [String: Int]?
    var bookSamples: [BookSample]?
    var sprintChecks: Set<String>?
    var lastSync: Date?
    var senseScores: [String: ContextScore]?
    var spellings: [SpellingSample]?
    var contextPractice: [String: SkillCount]?

    mutating func register(_ word: VocabularyWord, choice: StudyChoice, english: Bool, kind: QuestionKind? = nil) {
        guard word.key != choice.word, !choice.word.isEmpty else { return }
        let id = Confusion.key(word, choice)
        let detail = english ? choice.meaning : choice.title
        var pair = pairs[id] ?? Confusion(id: id, target: word.text, meaning: word.studyMeaning,
                                          wrong: choice.word, wrongMeaning: detail)
        if let detail, !detail.isEmpty { pair.wrongMeaning = detail }
        pair.targetIPA = word.phoneticUS ?? word.phoneticUK ?? pair.targetIPA
        pair.wrongIPA = choice.phonetic ?? pair.wrongIPA
        pair.targetAudio = word.audioUS ?? pair.targetAudio
        pair.wrongAudio = choice.us ?? pair.wrongAudio
        pair.targetBritishAudio = word.audioUK ?? pair.targetBritishAudio
        pair.wrongBritishAudio = choice.uk ?? pair.wrongBritishAudio
        pair.targetExample = word.example
        pair.previousMiss = pair.lastMiss
        pair.lastMiss = .now
        if let kind { pair.reason = MissReason.classify(word, picked: choice, kind: kind) }
        pair.mistakes += 1
        pairs[id] = pair
    }

    var ranked: [Confusion] {
        pairs.values.sorted { a, b in
            a.priority == b.priority ? a.id < b.id : a.priority > b.priority
        }
    }

    func practiceQueue() -> [Confusion] {
        let all = ranked
        // Reserve places for neglected pairs, even if a few frequent pairs dominate.
        let head = Array(all.prefix(10))
        let rotation = all.dropFirst(10).sorted { $0.attempts < $1.attempts }.prefix(2)
        let selected = head + Array(rotation)
        var result = selected
        var remaining = selected.map { $0.repetitions - 1 }
        while result.count < 20 {
            let available = selected.indices.filter { remaining[$0] > 0 && selected[$0].id != result.last?.id }
            guard let index = available.max(by: {
                (remaining[$0], selected[$0].priority) < (remaining[$1], selected[$1].priority)
            }) else { break }
            result.append(selected[index])
            remaining[index] -= 1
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
        PracticeWrites.flush()
        self.file = file
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do { records = try JSONDecoder().decode(TrainingRecords.self, from: Data(contentsOf: file)) }
        catch { readable = false; self.error = "本机训练记录暂时无法读取，原文件已保留。" }
    }

    var backupScope: String {
        let folder = file.deletingLastPathComponent()
        let namespace = folder.deletingLastPathComponent().lastPathComponent == "Accounts"
            ? "account/" + folder.lastPathComponent : "guest"
        return StudyArchive.fingerprint(Data(namespace.utf8))
    }

    func restore(_ backup: StudyArchive) throws {
        guard readable else { throw StudyArchive.Issue.unreadable }
        guard backup.profile == backupScope else { throw StudyArchive.Issue.mismatch }
        var restored = StudyArchive.snapshot(backup.records)
        restored.lastSync = records.lastSync
        restored.bookSamples = records.bookSamples
        if let partial = records.insights?.partial, !partial.isEmpty {
            if restored.insights == nil { restored.insights = StudyInsights() }
            restored.insights?.partial = partial
        }
        PracticeWrites.flush()
        // Keep one protected rollback copy before replacing the journal.
        let undo = file.appendingPathExtension("previous")
        try PracticeWrites.save(records, to: undo, background: false) {}
        try PracticeWrites.save(restored, to: file, background: false) {}
        records = restored
    }

    func undoRestore() throws {
        guard readable else { throw StudyArchive.Issue.unreadable }
        PracticeWrites.flush()
        let previous = try JSONDecoder().decode(TrainingRecords.self,
            from: Data(contentsOf: file.appendingPathExtension("previous")))
        try PracticeWrites.save(previous, to: file, background: false) {}
        records = previous
    }

    func update(backgroundSave: Bool = false, _ edit: (inout TrainingRecords) -> Void) {
        guard readable else { return }
        var copy = records
        edit(&copy)
        do {
            try PracticeWrites.save(copy, to: file, background: backgroundSave) { [weak self] in
                self?.error = "本机训练记录保存失败。"
            }
            records = copy
        } catch { self.error = "本机训练记录保存失败。" }
    }

    func log(_ category: String, correct: Int = 0, count: Int = 0, article: String? = nil, pair: String? = nil,
             sense: String? = nil, context: String? = nil) {
        let day = ReadingLibrary.day()
        update { log in
            var daily = log.days[day] ?? TrainingRecords.Daily()
            daily.attempts += count
            daily.correct += correct
            daily.categories[category, default: 0] += 1
            log.days[day] = daily
            if let article { log.finished[article] = day }
            if let context {
                if log.contextPractice == nil { log.contextPractice = [:] }
                log.contextPractice?[context, default: SkillCount()].add(correct == 1)
            }
            if let sense {
                var score = log.senseScores?[sense] ?? ContextScore()
                score.attempts += 1
                score.correct += correct
                score.missed = correct == 0
                score.last = .now
                if log.senseScores == nil { log.senseScores = [:] }
                log.senseScores?[sense] = score
            }
            if let pair {
                if correct > 0 { log.pairs[pair]?.passes += 1 } else { log.pairs[pair]?.misses += 1 }
            }
        }
    }
}
