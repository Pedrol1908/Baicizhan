import Foundation

enum RecallDelay: String, CaseIterable {
    case off, tap, timed
    static let preference = "study.recallDelay"
    var title: String {
        switch self {
        case .off: return "关闭"
        case .tap: return "手动显示"
        case .timed: return "3 秒后"
        }
    }

    func hidesChoices(in round: StudyRound) -> Bool {
        self != .off && round.mode == .review && round.feedback == nil &&
            round.needsCorrection != true && round.current?.kind == .meaning
    }
}

/// A separate stopwatch for local fluency metrics. Never changes the official usageMS.
struct AnswerClock {
    private var accumulated: TimeInterval = 0
    private var began: TimeInterval?

    mutating func run(_ active: Bool, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if active && began == nil { began = now }
        if !active, let start = began {
            accumulated += max(0, now - start)
            began = nil
        }
    }

    func milliseconds(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Int {
        let live = began.map { max(0, now - $0) } ?? 0
        return Int(min(3600, accumulated + live) * 1000)
    }
}

struct StudyMoment: Codable, Sendable {
    let promptID: UUID
    let wordID: UUID
    let wordKey: String
    let when: Date
    let correct: Bool
    let hinted: Bool
    let first: Bool
    let mistaken: String?
    let ms: Int?
    var guessed = false
    var correction: Bool?
    var activeMS: Int?
    var mode: StudyMode?
    var reason: String?

    var questionKind: QuestionKind?
    var cutoffMS: Int?
    var hesitant: Bool { independent && (ms ?? 0) > (cutoffMS ?? 5000) }
    var independent: Bool { first && correct && !hinted && !guessed }
    var speed: String? {
        guard let ms else { return nil }
        if !correct || hinted || guessed { return "作答耗时" }
        return ms <= 2000 ? "反应较快" : (hesitant ? "可能犹豫" : "正常作答")
    }
}

struct GroupReport {
    let attempts: [StudyMoment]
    let first: [StudyMoment]
    let guessed, hinted, slow, wrong, independent: Set<UUID>
    let pairs: Int
    let average: Double?
    let firstAccuracy: Int?
    let priority: [UUID: Int]

    init(_ rows: [StudyMoment]) {
        attempts = rows
        let originals = rows.filter(\.first)
        first = originals
        firstAccuracy = originals.isEmpty ? nil : Int((100.0 * Double(originals.filter(\.correct).count) / Double(originals.count)).rounded())
        let samples = originals.compactMap(\.ms)
        average = samples.isEmpty ? nil : Double(samples.reduce(0, +)) / Double(samples.count) / 1000
        var scores: [UUID: Int] = [:]
        var pairIDs = Set<String>()
        var misses: [UUID: Int] = [:]
        for row in rows {
            if let other = row.mistaken { pairIDs.insert(row.wordKey + "|" + other) }
            if !row.correct { misses[row.wordID, default: 0] += 1 }
            let points = !row.correct ? 5 : row.guessed ? 6 : row.hinted ? 4 : row.hesitant ? 2 : 0
            if points > 0 { scores[row.wordID, default: 0] += points }
        }
        priority = scores
        pairs = pairIDs.count
        guessed = Set(rows.filter(\.guessed).map(\.wordID))
        hinted = Set(rows.filter(\.hinted).map(\.wordID))
        slow = Set(rows.filter(\.hesitant).map(\.wordID))
        wrong = Set(misses.keys)
        let grouped = Dictionary(grouping: originals, by: \.wordID)
        independent = Set(grouped.keys.filter { grouped[$0]?.allSatisfy(\.independent) == true })
    }

    func weak(in words: [VocabularyWord]) -> [VocabularyWord] {
        words.filter { priority[$0.id] != nil }.sorted { priority[$0.id, default: 0] > priority[$1.id, default: 0] }
    }

    func reasons(_ id: UUID) -> String {
        var tags: [String] = []
        let errors = attempts.filter { $0.wordID == id && !$0.correct }.count
        if errors > 0 { tags.append("错 \(errors) 次") }
        if guessed.contains(id) { tags.append("蒙对") }
        if hinted.contains(id) { tags.append("提示") }
        if slow.contains(id) { tags.append("犹豫") }
        return tags.joined(separator: " · ")
    }
}

struct PersonalCard: Codable, Sendable {
    let word: VocabularyWord
    var note = ""
    var saved = false
}

struct StudyInsights: Codable, Sendable {
    var cards: [String: PersonalCard] = [:]
    var rounds: [UUID: [StudyMoment]] = [:]
    var partial: [UUID: Int] = [:]
    var pace: [String: [Int]]?

    private mutating func updatePace(_ row: StudyMoment, remove: Bool = false) {
        guard let ms = row.ms, (250...30_000).contains(ms), let kind = row.questionKind, row.first, row.correct, !row.hinted else { return }
        var values = pace?[kind.rawValue] ?? []
        if remove {
            if let index = values.lastIndex(of: ms) { values.remove(at: index) }
        } else {
            values.append(ms)
        }
        if pace == nil { pace = [:] }
        pace?[kind.rawValue] = Array(values.suffix(60))
    }

    mutating func edit(_ word: VocabularyWord, note: String? = nil, star: Bool? = nil) {
        var card = cards[word.key] ?? PersonalCard(word: word)
        if let note { card.note = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500)) }
        if let star { card.saved = star }
        cards[word.key] = card.note.isEmpty && !card.saved ? nil : card
    }

    mutating func record(before: StudyRound, after: StudyRound, word: VocabularyWord, elapsed: Int?, voice: Bool = true) {
        guard before.mode != .spelling, before.feedback == nil, let prompt = before.current,
              before.id == after.id, after.current?.id == prompt.id, let result = after.feedback else { return }
        let first = !prompt.isRetry && before.needsCorrection != true
        let carry = partial.removeValue(forKey: prompt.id) ?? 0
        var timing: Int?
        if first && [.meaning, .pictureWord, .listening, .audioWord].contains(prompt.kind), let elapsed, elapsed >= 0 {
            let ms = min(3_600_000, carry + min(elapsed, 3_600_000))
            timing = ms > 0 ? ms : nil
        }
        var moment = StudyMoment(promptID: prompt.id, wordID: word.id, wordKey: word.key, when: .now,
                                 correct: result.correct, hinted: result.usedHint == true, first: first,
                                 mistaken: after.mistakenChoice?.word, ms: timing,
                                 correction: before.needsCorrection == true,
                                 activeMS: elapsed.flatMap { $0 + carry > 0 ? min(3_600_000, $0 + carry) : nil },
                                 mode: before.mode,
                                 reason: result.correct ? nil : MissReason.classify(word, picked: after.mistakenChoice, kind: prompt.kind))
        switch prompt.kind {
        case .audioWord where !voice: moment.questionKind = .pictureWord
        case .listening where !voice: moment.questionKind = .meaning
        case .sentence where word.example?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false:
            moment.questionKind = .meaning
        default: moment.questionKind = prompt.kind
        }
        if timing != nil { moment.cutoffMS = RecallPace.cutoff(pace?[(moment.questionKind ?? prompt.kind).rawValue] ?? []) }
        updatePace(moment)
        rounds[before.id, default: []].append(moment)
    }

    mutating func toggleGuess(round: UUID, prompt: UUID) {
        guard var rows = rounds[round], let last = rows.last, last.promptID == prompt,
              last.correct else { return }
        updatePace(last, remove: !last.guessed)
        rows[rows.count - 1].guessed.toggle()
        rounds[round] = rows
    }

    func previousMistake(word: String, excluding prompt: UUID? = nil) -> StudyMoment? {
        var latest: StudyMoment?
        for rows in rounds.values {
            for row in rows.reversed() where row.mistaken != nil && row.wordKey == word && row.promptID != prompt {
                if let known = latest, known.when >= row.when { continue }
                latest = row
            }
        }
        return latest
    }
}

extension TrainingJournal {
    var insights: StudyInsights { records.insights ?? StudyInsights() }

    func personal(_ edit: (inout StudyInsights) -> Void) {
        update { records in
            var data = records.insights ?? StudyInsights()
            edit(&data)
            records.insights = data
        }
    }

    func toggleStar(_ word: VocabularyWord) {
        personal { data in
            let selected = data.cards[word.key]?.saved == true
            data.edit(word, star: !selected)
        }
    }
}

struct WordMastery {
    let level: String
    let previous: String
    let source: String

    static func official(_ record: AccountTopicRecord, today: Int) -> Self? {
        guard record.stage > 0, record.interval >= 0 else { return nil }
        let level: String
        if record.removed { level = "已斩" }
        else if record.interval >= 100 { level = "已掌握" }
        else if DayTopics.validDay(record.nextReviewDay), record.nextReviewDay <= today { level = "待复习" }
        else { level = "巩固中" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func date(_ day: Int) -> Date? {
            guard DayTopics.validDay(day) else { return nil }
            return calendar.date(from: DateComponents(year: day / 10000, month: day / 100 % 100, day: day % 100))
        }
        var label = "暂无日期"
        if let start = date(record.lastStudyDay), let end = date(today),
           let days = calendar.dateComponents([.day], from: start, to: end).day, days >= 0 {
            label = days == 0 ? "今天" : "\(days) 天前"
        }
        return Self(level: level, previous: label, source: "账号记录 · 间隔 \(record.interval) 天")
    }

    @MainActor static func read(_ word: VocabularyWord, store: StudyStore, account: AccountSession) -> Self? {
        if account.signedIn || word.bookID != nil {
            guard account.planIsCurrent, let plan = account.plan, let key = word.bookTopic,
                  key.book == plan.bookId, let record = plan.selection.records[key.topic] else { return nil }
            return official(record, today: plan.selection.today)
        }
        guard let record = store.state.progress[word.id] else { return nil }
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: record.lastStudied), to: cal.startOfDay(for: .now)).day ?? 0
        return Self(level: record.due <= .now ? "待复习" : "第 \(record.level + 1) 级",
                    previous: days > 0 ? "\(days) 天前" : "今天", source: "本机记录")
    }
}
