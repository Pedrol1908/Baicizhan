import Foundation

struct WordSource: Decodable, Sendable {
    let zh: String?
    let use: String?
    let pos: String?

    // Match an explicit part of speech without inferring a sense from frequency.
    func usage(for gloss: String) -> String? {
        guard let use, let pos else { return nil }
        let tags = ["adj": "adj", "a": "adj", "n": "noun", "v": "verb",
                    "vt": "verb", "vi": "verb", "adv": "adv", "r": "adv"]
        let head = gloss.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let i = head.firstIndex(of: ".") {
            let prefix = String(head[..<i])
            if !prefix.isEmpty, prefix.count <= 5, prefix.allSatisfy({ $0.isASCII && $0.isLetter }) {
                guard tags[prefix] == pos else { return nil }
            }
        }
        return use
    }

    private static func load<T: Decodable>(_ file: String) -> [String: T] {
        guard let url = Bundle.main.url(forResource: file, withExtension: "json"),
              let bytes = try? Data(contentsOf: url, options: .mappedIfSafe) else { return [:] }
        return (try? JSONDecoder().decode([String: T].self, from: bytes)) ?? [:]
    }

    static let roots: [String: [String]] = load("MorphyNet")
    static let all: [String: WordSource] = load("WordSources")
    static func lookup(_ text: String) -> WordSource? { all[VocabularyWord.normalized(text)] }
}

struct IssueNote: Codable, Identifiable, Sendable {
    let id: UUID
    let date: Date
    let word: String
    let kind: String
    let labels: [String]
    var reasons: [String]

    static func suspect(_ word: VocabularyWord, labels: [String]) -> [String] {
        var items = [String]()
        if word.meaning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { items.append("空释义") }
        if PracticeAsset.audioLink(word.audioUS) == nil && PracticeAsset.audioLink(word.audioUK) == nil {
            items.append("无可用单词录音")
        }
        if let url = word.imageURL, PracticeAsset.audioLink(url) == nil { items.append("图片链接异常") }
        var seen = Set<String>()
        for label in labels {
            let keys = StudyMeaning.senseKeys(label)
            if !keys.isDisjoint(with: seen) { items.append("疑似重复释义"); break }
            seen.formUnion(keys)
        }
        return items
    }
}

enum MissReason {
    static func classify(_ word: VocabularyWord, picked: StudyChoice?, kind: QuestionKind) -> String {
        if kind == .spelling { return "拼写错误" }
        if kind == .audioWord || kind == .listening { return "听音辨认" }
        guard let other = picked?.word, !other.isEmpty else { return "需核对题目" }
        let diff = WordInsight.changedLetters(word.key, other)
        let common = word.key.count - diff.count
        if !diff.isEmpty || word.key.contains(other) || other.contains(word.key) {
            if common >= 2 && common * 2 >= max(word.key.count, other.count) { return "拼写相似" }
        }
        return "词义辨认"
    }

    static func letters(_ expected: String, typed: String) -> String? {
        let a = Array(VocabularyWord.normalized(expected)), b = Array(VocabularyWord.normalized(typed))
        guard a != b, !a.isEmpty, !b.isEmpty, a.count <= 60, b.count <= 60 else { return nil }
        let n = zip(a,b).prefix(while: { $0.0 == $0.1 }).count
        let end = zip(a.dropFirst(n).reversed(), b.dropFirst(n).reversed()).prefix(while: { $0.0 == $0.1 }).count
        let from = String(b[n..<(b.count - end)])
        let to = String(a[n..<(a.count - end)])
        guard max(from.count, to.count) <= 3, (from + to).allSatisfy({ $0.isLetter }) else { return nil }
        if from.isEmpty { return "漏写 \(to)" }
        if to.isEmpty { return "多写 \(from)" }
        return "\(from) → \(to)"
    }
}

struct BookSample: Codable, Identifiable, Sendable {
    let book: Int32
    let date: Date
    let learned: Int
    var id: String { "\(book)/\(date.timeIntervalSince1970)" }
}

extension TrainingRecords {
    mutating func sample(_ entries: [AccountBookProgress], at date: Date) {
        var history = bookSamples ?? []
        let day = Calendar.current.startOfDay(for: date)
        for item in entries {
            guard let count = item.learned, count >= 0, item.id > 0 else { continue }
            history.removeAll { $0.book == item.id && $0.date == day }
            history.append(BookSample(book: item.id, date: day, learned: count))
        }
        bookSamples = history
    }

    mutating func flag(_ word: VocabularyWord, prompt: StudyPrompt, reason: String) {
        var all = issues ?? []
        if let i = all.firstIndex(where: { $0.id == prompt.id }) {
            if !all[i].reasons.contains(reason) { all[i].reasons.append(reason) }
        } else {
            let labels = prompt.displayLabels(for: word)
            let choices = prompt.visibleChoices(for: word).map { labels[$0] ?? $0 }
            all.append(IssueNote(id: prompt.id, date: .now, word: word.text, kind: prompt.kind.instruction,
                                 labels: prompt.pictures?.map(\.meaning) ?? choices, reasons: [reason]))
        }
        issues = all
    }

    mutating func addToShelf(_ word: VocabularyWord, name: String) {
        let key = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24))
        guard !key.isEmpty else { return }
        var lists = shelves ?? [:]
        lists[key, default: []].insert(word.key)
        shelves = lists
        if insights == nil { insights = StudyInsights() }
        insights?.edit(word, star: true)
    }
}

struct DailyResult: Identifiable {
    let id: Date
    let rows: [StudyMoment]
    var words: Int { Set(rows.map(\.wordID)).count }
    var accuracy: Int? {
        let initial = rows.filter(\.first)
        guard !initial.isEmpty else { return nil }
        return Int((Double(initial.filter(\.correct).count) * 100 / Double(initial.count)).rounded())
    }
    var fixes: Int { rows.filter { $0.correction == true && $0.correct }.count }
    var time: Int? {
        let samples = rows.compactMap { $0.activeMS ?? $0.ms }
        return samples.isEmpty ? nil : samples.reduce(0, +)
    }
}

struct StudyTimeline {
    let days: [DailyResult]
    let streak: Int
    let today: DailyResult
    let week: DailyResult

    init(_ data: StudyInsights, now: Date = .now, calendar: Calendar = .current) {
        let start = calendar.startOfDay(for: now)
        let grouped = Dictionary(grouping: data.rounds.values.joined().filter { $0.when <= now }) {
            calendar.startOfDay(for: $0.when)
        }
        let ordered = grouped.map { DailyResult(id: $0.key, rows: $0.value) }.sorted { $0.id < $1.id }
        days = ordered
        today = DailyResult(id: start, rows: grouped[start] ?? [])
        let first = calendar.date(byAdding: .day, value: -6, to: start) ?? start
        week = DailyResult(id: first, rows: ordered.filter { $0.id >= first }.flatMap(\.rows))
        var current = start
        var length = 0
        while grouped[current] != nil {
            length += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: current) else { break }
            current = previous
        }
        streak = length
    }

    func estimate(new: Int, review: Int, stages: Int) -> Int? {
        guard new + review > 0 else { return nil }
        let samples = days.suffix(14).flatMap(\.rows).filter(\.first).sorted { $0.when > $1.when }
            .compactMap { $0.activeMS ?? $0.ms }.filter { $0 > 0 }.prefix(80)
        guard samples.count >= 3 else { return nil }
        let seconds = Double(samples.reduce(0,+)) / (1000 * Double(samples.count))
        return max(1, Int(ceil(Double(new * stages + review) * seconds / 60)))
    }

    static func overdue(_ record: AccountTopicRecord, through today: Int) -> Int? {
        let cal = Calendar(identifier: .gregorian)
        func date(_ n: Int) -> Date? {
            guard DayTopics.validDay(n) else { return nil }
            return cal.date(from: DateComponents(year: n / 10000, month: n / 100 % 100, day: n % 100))
        }
        guard !record.removed, record.stage > 0, record.interval >= 0, record.interval < 100,
              let start = date(record.nextReviewDay), let end = date(today), start < end else { return nil }
        return cal.dateComponents([.day], from: start, to: end).day
    }
}
