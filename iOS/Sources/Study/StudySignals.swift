import Foundation

enum PaperIndex {
    private static func read<T: Decodable>(_ name: String, fallback: T) -> T {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json"),
              let bytes = try? Data(contentsOf: url, options: .mappedIfSafe) else { return fallback }
        return (try? JSONDecoder().decode(T.self, from: bytes)) ?? fallback
    }
    static let uk: [String: String] = read("BritishIPA", fallback: [:])
    static let counts: [String: [String: Int]] = read("PaperCounts", fallback: [:])
    static func pronunciation(_ term: String, accent: PracticeAccent) -> String? {
        accent == .uk ? uk[VocabularyWord.normalized(term)] : WordInsight.lookup(term).i
    }
    static func history(_ word: String) -> [(String, Int)] {
        let key = VocabularyWord.normalized(word)
        return counts.keys.sorted(by: >).compactMap { paper in
            guard let value = counts[paper]?[key], value > 0 else { return nil }
            return (paper, value)
        }
    }
    static func name(_ code: String) -> String {
        let parts = code.split(separator: "-")
        guard parts.count == 4 else { return code }
        return (parts[0] == "4" ? "四级" : "六级") + " · \(parts[1]).\(parts[2]) · 第 \(parts[3]) 套"
    }
    struct Coverage: Identifiable, Sendable {
        let id: String
        let known, total, knownTokens, tokens: Int
        var percent: Int { known * 100 / max(1, total) }
        var tokenPercent: Int { knownTokens * 100 / max(1, tokens) }
    }
    static func coverage(_ profile: ReadingProfile) -> [Coverage] {
        counts.keys.sorted(by: >).map { code in
            let table = counts[code] ?? [:]
            var known = 0, hits = 0, total = 0
            for (key, count) in table {
                total += count
                if profile.status(key).rawValue >= ReadingStatus.learning.rawValue { known += 1; hits += count }
            }
            return Coverage(id: code, known: known, total: table.count, knownTokens: hits, tokens: total)
        }
    }
}

extension PracticeAccent {
    func phonetic(_ word: VocabularyWord) -> String? {
        let card = self == .uk ? word.phoneticUK : word.phoneticUS
        return card?.isEmpty == false ? card : PaperIndex.pronunciation(word.text, accent: self)
    }
}

struct RecallPortrait: Sendable {
    let count, independent, lapses: Int
    let mean: Double?
    let passive, active: SkillCount
    let frequentMistake: String?
    let stability: String
    let last: Date?
    let recentLapse: Date?
    let weakest: WordSkill?

    init(_ summary: AbilitySummary, records: TrainingRecords, now: Date = .now, calendar: Calendar = .current) {
        let rows = (records.insights?.rounds ?? [:]).values.joined().filter {
            $0.wordID == summary.id && $0.wordKey == summary.key && $0.first && $0.correction != true && $0.when <= now
        }
        let byDay = Dictionary(grouping: rows, by: { calendar.startOfDay(for: $0.when) })
        var confident = false, losses = [Date]()
        for day in byDay.keys.sorted() {
            let items = byDay[day] ?? []
            if confident && items.contains(where: { !$0.correct }) { losses.append(day) }
            confident = items.allSatisfy { $0.independent && !$0.hesitant }
        }
        count = rows.count
        independent = rows.filter(\.independent).count
        last = rows.map(\.when).max()
        lapses = losses.count
        recentLapse = losses.last
        let times = rows.compactMap(\.ms)
        mean = times.isEmpty ? nil : times.reduce(0.0) { $0 + Double($1) } / Double(times.count) / 1000
        let errors = Dictionary(grouping: rows.compactMap(\.mistaken), by: { $0 })
        frequentMistake = errors.keys.sorted().max { (errors[$0]?.count ?? 0) < (errors[$1]?.count ?? 0) }
        var recognition = SkillCount()
        for (kind, score) in summary.scores where kind != .spelling {
            recognition.correct += score.correct
            recognition.total += score.total
        }
        passive = recognition
        active = summary.scores[.spelling] ?? SkillCount()
        weakest = WordSkill.allCases.filter { (summary.scores[$0]?.total ?? 0) >= 2 }.min {
            (summary.scores[$0]?.percent ?? 101) < (summary.scores[$1]?.percent ?? 101)
        }
        if byDay.count < 2 { stability = "待跨天验证" }
        else if !confident { stability = "仍需巩固" }
        else if let memory = summary.memory, memory.stability >= 14 && byDay.count >= 3 { stability = "长期稳定" }
        else if (summary.memory?.stability ?? 0) >= 4 { stability = "逐渐稳定" }
        else { stability = "短期记住" }
    }
}

extension Retention {
    func crossing(_ probability: Double) -> Date? {
        guard (0.01...0.99).contains(probability), stability.isFinite else { return nil }
        let days = stability * (pow(probability, -1 / parameters.weights[20]) - 1) / parameters.factor
        guard days.isFinite, days < 36500 else { return nil }
        return last.addingTimeInterval(days * 86400)
    }
}

struct StudyRhythm: Sendable {
    struct Window: Identifiable, Sendable {
        let id: Int
        var observations = SkillCount()
        var days = Set<Date>()
        var times = [Int]()
        var label: String { String(format: "%02d–%02d 时", id * 4, id * 4 + 4) }
        var eligible: Bool { days.count >= 2 && observations.total >= 10 }
        var median: Double? { times.isEmpty ? nil : Double(times.sorted()[times.count / 2]) / 1000 }
    }
    let windows: [Window]
    let best: Window?
    let losses: [StudyMoment]

    init(_ data: StudyInsights, now: Date = .now, calendar: Calendar = .current) {
        let start = calendar.date(byAdding: .day, value: -29, to: calendar.startOfDay(for: now)) ?? now
        var table = (0..<6).map { Window(id: $0) }
        var perWord = [UUID: [Date: [StudyMoment]]]()
        for row in data.rounds.values.joined() where row.first && row.correction != true && row.when <= now {
            let day = calendar.startOfDay(for: row.when)
            perWord[row.wordID, default: [:]][day, default: []].append(row)
            if day >= start {
                let index = calendar.component(.hour, from: row.when) / 4
                table[index].observations.add(row.independent)
                table[index].days.insert(day)
                if let ms = row.ms, ms > 0 { table[index].times.append(ms) }
            }
        }
        windows = table
        let eligible = table.filter(\.eligible)
        best = eligible.count < 2 ? nil : eligible.sorted {
            let a = $0.observations.percent ?? 0, b = $1.observations.percent ?? 0
            return a == b ? ($0.median ?? .infinity) < ($1.median ?? .infinity) : a > b
        }.first
        var slipping = [StudyMoment]()
        for sessions in perWord.values {
            let sorted = sessions.keys.sorted()
            guard let latest = sorted.last, latest >= start, let earlier = sorted.dropLast().last,
                  let miss = sessions[latest]?.first(where: { !$0.correct }),
                  sessions[earlier]?.allSatisfy({ $0.wordKey == miss.wordKey && $0.independent && !$0.hesitant }) == true else { continue }
            slipping.append(miss)
        }
        losses = slipping.sorted { $0.when > $1.when }
    }
}

struct ReviewLoad: Identifiable {
    let id: Date
    let count: Int
    static func month(_ selection: DayTopics?, local: [Date], today: Date, calendar: Calendar = .current) -> [Self] {
        let start = calendar.startOfDay(for: today)
        var origin = start
        if let selection, DayTopics.validDay(selection.today) {
            let day = selection.today
            origin = calendar.date(from: DateComponents(year: day / 10000, month: day / 100 % 100, day: day % 100)) ?? start
        }
        let due = Dictionary(grouping: local, by: { max(origin, calendar.startOfDay(for: $0)) })
        return (0..<30).compactMap { i in
            guard let date = calendar.date(byAdding: .day, value: i, to: origin) else { return nil }
            let key = calendar.component(.year, from: date) * 10000 + calendar.component(.month, from: date) * 100 + calendar.component(.day, from: date)
            guard let selection else { return Self(id: date, count: due[date]?.count ?? 0) }
            return Self(id: date, count: i == 0 ? selection.due.count : selection.scheduled[key]?.count ?? 0)
        }
    }
}

enum SprintPlan {
    static func priorities(words: [VocabularyWord], records: TrainingRecords, band: Int,
                           now: Date = .now) -> [VocabularyWord] {
        let rows = records.analysis(at: now)
        let losses = Set(StudyRhythm(records.insights ?? StudyInsights(), now: now).losses.map(\.wordID))
        var seen = Set<String>()
        var ranked = [(VocabularyWord, Double)]()
        for word in words where !word.key.isEmpty && seen.insert(word.key).inserted {
            let c = WordInsight.lookup(word.key).c ?? []
            guard c.count == 2 else { continue }
            let frequency = c[band == 6 ? 1 : 0]
            guard frequency > 0 else { continue }
            let entry = rows[word.id]
            let probability = entry?.memory?.probability(at: now) ?? 0.45
            let spell = entry?.scores[.spelling]
            let needsProduction = (spell?.percent ?? 100) < 70
            if probability >= 0.93 && !losses.contains(word.id) && !needsProduction { continue }
            let difficulty = 1 - probability + (losses.contains(word.id) ? 1.3 : 0) + (needsProduction ? 0.6 : 0)
            ranked.append((word, (1 + log1p(Double(frequency))) * difficulty))
        }
        return ranked.sorted { $0.1 == $1.1 ? $0.0.key < $1.0.key : $0.1 > $1.1 }.map { $0.0 }
    }
}
