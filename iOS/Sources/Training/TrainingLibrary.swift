import Foundation

struct StudyReading: Decodable, Identifiable, Sendable {
    struct Line: Decodable, Sendable {
        let en, zh: String
    }
    struct Syntax: Decodable, Sendable {
        let index: Int
        let subject, verb, object, note: String
    }
    struct Question: Decodable, Sendable {
        let stem: String
        let choices: [String]
        let answer: Int
        let note: String
    }
    let id, source, url, title, name, tag, type: String
    let band: Int
    let sentences: [Line]
    let syntax: Syntax
    let quiz: [Question]
    let glosses: [String: String]
    var terms: Set<String> {
        Set(sentences.flatMap { ReadingLibrary.words($0.en) }.map(ReadingLibrary.root))
    }
}

enum ReadingLibrary {
    struct Term: Decodable {
        let ipa, zh, lemma: String
    }
    private static func load<T: Decodable>(_ name: String, default fallback: T) -> T {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return fallback }
        return (try? JSONDecoder().decode(T.self, from: data)) ?? fallback
    }
    static let all: [StudyReading] = load("DailyReadings", default: [])
    static let lexicon: [String: Term] = load("ReadingLexicon", default: [:])
    static let pattern = try! NSRegularExpression(pattern: "[A-Za-z]+(?:['’][A-Za-z]+)*")

    static func words(_ text: String) -> [String] {
        pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).map {
            key((text as NSString).substring(with: $0.range))
        }
    }
    static func key(_ word: String) -> String {
        word.lowercased().replacingOccurrences(of: "’", with: "'")
    }
    static func root(_ word: String) -> String { lexicon[key(word)]?.lemma ?? key(word) }
    static func day(_ date: Date = .now) -> Int {
        let calendar = Calendar(identifier: .gregorian)
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: Date(timeIntervalSince1970: 0)),
                                       to: calendar.startOfDay(for: date)).day ?? 0
    }
}

enum ReadingStatus: Int, Sendable {
    case unknown, new, learning, familiar, due
    var title: String {
        switch self {
        case .unknown: "未核对"
        case .new: "未学"
        case .learning: "已学"
        case .familiar: "已掌握"
        case .due: "待复习"
        }
    }
}

struct ReadingProfile: Sendable {
    var statuses: [String: ReadingStatus] = [:]
    var today: Set<String> = []
    var verified = false
    var studiedCount = 0

    init() {}
    init(state: StudyState, plan: AccountPlan?, metadata: [OfficialWordMeta], guest: Bool, date: Date = .now) {
        if let plan, !guest {
            verified = true
            let selection = plan.selection
            studiedCount = selection.records.values.filter { $0.stage > 0 || $0.removed }.count
            let due = Set(selection.due)
            let cached = state.words.filter { $0.bookID == plan.bookId }
            let route = Set(selection.roadmap)
            for card in cached + metadata.map({ $0.wordCard() }) {
                guard let id = card.topicID, route.contains(id) else { continue }
                let record = selection.records[id]
                let root = ReadingLibrary.root(card.text)
                let status: ReadingStatus
                if due.contains(id) { status = .due }
                else if let record, record.removed || record.interval >= 100 { status = .familiar }
                else if let record, record.stage > 0 { status = .learning }
                else { status = .new }
                if (statuses[root]?.rawValue ?? 0) < status.rawValue { statuses[root] = status }
                if let record, !record.removed, record.lastStudyDay == selection.today && record.stage > 0 { today.insert(root) }
            }
        } else if guest {
            studiedCount = state.progress.count
            for card in state.words {
                let root = ReadingLibrary.root(card.text)
                guard let item = state.progress[card.id] else { statuses[root] = .new; continue }
                statuses[root] = item.due <= date ? .due : (item.level >= 4 ? .familiar : .learning)
                if Calendar.current.isDate(item.lastStudied, inSameDayAs: date) { today.insert(root) }
            }
        }
    }

    func status(_ word: String) -> ReadingStatus { statuses[ReadingLibrary.root(word)] ?? .unknown }

    func coverage(_ story: StudyReading) -> (known: Int, total: Int, percent: Int, hits: Int) {
        let terms = story.terms
        let count = terms.filter { (statuses[$0]?.rawValue ?? 0) >= ReadingStatus.learning.rawValue }.count
        return (count, terms.count, count * 100 / max(1, terms.count), terms.intersection(today).count)
    }

    func recommendations(day: Int, finished: [String: Int]) -> [StudyReading] {
        let library = ReadingLibrary.all
        guard !library.isEmpty else { return [] }
        let start = ((day * 3) % library.count + library.count) % library.count
        let rotated = Array(library[start...]) + Array(library[..<start])
        let preferred = studiedCount > 300 ? 6 : 4
        let scored = rotated.map { story -> (StudyReading, Int) in
            let summary = coverage(story)
            let last = finished[story.id]
            let avoid = last.map { $0 < day && day - $0 < 4 } ?? false
            let due = story.terms.filter { statuses[$0] == .due }.count
            let target = studiedCount > 1000 ? 90 : 85
            // Match coverage to the reader, with extra weight for today's vocabulary.
            let fit = statuses.isEmpty ? 0 : 18 - min(18, abs(summary.percent - target) / 2)
            let level = !verified && statuses.isEmpty || story.band != preferred ? 0 : 3
            return (story, summary.hits * 12 + min(4, due) + level + fit - (avoid ? 1000 : 0))
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(3).map { $0.0 }
    }
}

struct ReadingLoop {
    var a: Int?
    var b: Int?
    mutating func start(_ index: Int) { a = index; b = nil }
    mutating func finish(_ index: Int) {
        guard let a, index >= a else { return }
        b = index
    }
    func next(_ index: Int, count: Int) -> Int? {
        if let a, let b, index >= b, a >= 0, b < count { return a }
        return index + 1 < count ? index + 1 : nil
    }
}
