import Foundation

struct LearningQuality: Sendable {
    struct Day: Identifiable, Sendable {
        let id: Date
        var first = 0, right = 0, independent = 0, hesitant = 0, helped = 0, guessed = 0
        var scores = [WordSkill: SkillCount]()

        mutating func add(_ row: StudyMoment) {
            first += 1
            if row.correct { right += 1 }
            if row.independent { independent += 1 }
            if row.hinted { helped += 1 }
            if row.hesitant { hesitant += 1 }
            if row.guessed { guessed += 1 }
            if let kind = row.questionKind { scores[WordSkill.category(kind), default: SkillCount()].add(row.independent) }
        }

        var rate: Int? { first == 0 ? nil : Int((100 * Double(independent) / Double(first)).rounded()) }
    }

    struct Risk: Identifiable, Sendable {
        let id: UUID
        let key: String
        let lastRound: UUID
        let latest: Date
        let misses: Int
        let stubborn, fragile, today: Bool
        let reason: String
        var priority: Int { (stubborn ? 8 : 0) + (fragile ? 5 : 0) + misses }
    }

    let days: [Day]
    let risks: [Risk]

    init(_ data: StudyInsights, now: Date = .now, calendar: Calendar = .current) {
        let start = calendar.startOfDay(for: now)
        var byDay = [Date: Day]()
        var byWord = [UUID: [(UUID, StudyMoment)]]()
        for (round, attempts) in data.rounds {
            for row in attempts where row.first && row.correction != true && row.when <= now {
                let day = calendar.startOfDay(for: row.when)
                byDay[day, default: Day(id: day)].add(row)
                byWord[row.wordID, default: []].append((round, row))
            }
        }
        days = (-59...0).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            return byDay[date] ?? Day(id: date)
        }
        var findings = [Risk]()
        for (id, series) in byWord {
            guard let last = series.max(by: { $0.1.when < $1.1.when }) else { continue }
            let grouped = Dictionary(grouping: series.filter { $0.1.wordKey == last.1.wordKey }, by: { $0.0 })
            let sessions = grouped.values.map { $0.map { $0.1 } }.sorted {
                ($0.map(\.when).max() ?? .distantPast) < ($1.map(\.when).max() ?? .distantPast)
            }.suffix(5)
            guard let current = sessions.last else { continue }
            func clean(_ group: [StudyMoment]) -> Bool { group.allSatisfy { $0.independent && !$0.hesitant } }
            let misses = sessions.filter { $0.contains { !$0.correct } }.count
            let stubborn = misses >= 3 && !sessions.suffix(2).allSatisfy(clean)
            let previouslyClear = sessions.dropLast().suffix(2)
            let relapse = previouslyClear.count == 2 && previouslyClear.allSatisfy(clean) && !clean(current)
            let recognition = current.contains { $0.independent && $0.questionKind == .meaning }
            let transfer = current.contains { !$0.independent && [.audioWord, .listening, .spelling, .sentence].contains($0.questionKind) }
            let fragile = relapse || (recognition && transfer) || current.contains { $0.correct && $0.guessed }
            let today = series.contains { $0.1.when >= start && (!$0.1.independent || $0.1.hesitant) }
            guard stubborn || fragile || today else { continue }
            var tags = [String]()
            if stubborn { tags.append("顽固词 · 近 \(sessions.count) 组错 \(misses) 组") }
            if fragile { tags.append(relapse ? "疑似假性掌握 · 连续两组稳定后回落" :
                                        (recognition && transfer ? "疑似假性掌握 · 换题型后失误" : "疑似假性掌握 · 标记蒙对")) }
            if today {
                let recent = series.map { $0.1 }.filter { $0.when >= start }
                if recent.contains(where: { !$0.correct }) { tags.append("今日首答错误") }
                if recent.contains(where: \.hinted) { tags.append("用过提示") }
                if recent.contains(where: \.hesitant) { tags.append("答题犹豫") }
                if recent.contains(where: \.guessed) && !fragile { tags.append("曾蒙对") }
            }
            findings.append(Risk(id: id, key: last.1.wordKey, lastRound: last.0, latest: last.1.when, misses: misses,
                                 stubborn: stubborn, fragile: fragile, today: today, reason: tags.joined(separator: " · ")))
        }
        risks = findings.sorted {
            if $0.priority != $1.priority { return $0.priority > $1.priority }
            return $0.latest == $1.latest ? $0.key < $1.key : $0.latest > $1.latest
        }
    }

    func period(_ count: Int, previous: Bool = false) -> Day {
        let slice = days.dropLast(previous ? count : 0).suffix(count)
        var result = Day(id: slice.first?.id ?? .distantPast)
        for day in slice {
            result.first += day.first
            result.right += day.right
            result.independent += day.independent
            result.hesitant += day.hesitant
            result.helped += day.helped
            result.guessed += day.guessed
            for (skill, score) in day.scores {
                result.scores[skill, default: SkillCount()].total += score.total
                result.scores[skill, default: SkillCount()].correct += score.correct
            }
        }
        return result
    }
}

struct CompletionEstimate {
    let finish: Date
    let speed: Double
    let span: Int

    static func make(book: Int32, learned: Int, total: Int, samples: [BookSample], now: Date,
                     calendar: Calendar = .current) -> Self? {
        guard learned > 0, learned < total, total <= 10_000_000 else { return nil }
        let today = calendar.startOfDay(for: now)
        let rows = samples.filter { $0.book == book && $0.date <= now }.sorted { $0.date > $1.date }
        var previous = learned
        var estimate: Self?
        for row in rows {
            guard row.learned >= 0, row.learned <= previous else { break }
            previous = row.learned
            let day = calendar.startOfDay(for: row.date)
            guard let span = calendar.dateComponents([.day], from: day, to: today).day, span <= 30 else { break }
            guard span >= 2, learned > row.learned else { continue }
            let rate = Double(learned - row.learned) / Double(span)
            let days = Int(ceil(Double(total - learned) / rate))
            if let end = calendar.date(byAdding: .day, value: days, to: today) {
                estimate = Self(finish: end, speed: rate, span: span)
            }
        }
        return estimate
    }
}
