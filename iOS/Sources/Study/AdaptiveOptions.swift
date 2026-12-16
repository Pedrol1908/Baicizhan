import Foundation

/// A snapshot of this profile's first attempts. The key is the stable card ID,
/// so the same spelling in another book does not inherit this word's mistakes.
struct OptionProfile {
    enum Level: Equatable { case initial, grammar, soundAndSpelling, related }
    let level: Level
    let mistaken: [String: Int]

    init(recent: [StudyMoment]) {
        var streak = 0
        var errors: [String: Int] = [:]
        for item in recent.prefix(6) {
            if let wrong = item.mistaken, !item.correct { errors[wrong, default: 0] += 1 }
        }
        for item in recent.prefix(3) {
            guard item.independent && !item.hesitant else { break }
            streak += 1
        }
        level = [Level.initial, .grammar, .soundAndSpelling, .related][streak]
        mistaken = errors
    }

    static func profiles(for words: [VocabularyWord], in journal: StudyInsights?) -> [UUID: Self] {
        guard let journal else { return [:] }
        let ids = Set(words.map(\.id))
        var rows: [UUID: [StudyMoment]] = [:]
        for round in journal.rounds.values {
            for row in round where row.first && ids.contains(row.wordID) {
                rows[row.wordID, default: []].append(row)
            }
        }
        return rows.mapValues { Self(recent: $0.sorted { $0.when > $1.when }) }
    }

    /// Personalization breaks ties after adjacency, recency and usage.
    /// Include previous mistakes even when the book sample is much smaller than the catalog.
    func priority(for target: StudyChoice) -> (StudyChoice, Int) -> Int {
        let pos = Self.part(target)
        let sounds = Self.phones(target.phonetic)
        let synonyms = level == .related ? Set(WordInsight.lookup(target.word).s ?? []) : []
        return { candidate, source in
            if source == 3 { return 100 }
            if let count = mistaken[candidate.word] { return -20 - count }
            let same = pos != nil && pos == Self.part(candidate)
            let tie = source == 0 ? 0 : 1
            if level == .related, synonyms.contains(candidate.word) { return -14 + tie }
            if level == .related || level == .soundAndSpelling {
                let other = Self.phones(candidate.phonetic)
                if Self.near(target.word, candidate.word) ||
                    (!sounds.isEmpty && (sounds == other || Self.near(sounds, other))) { return -10 + tie }
            }
            if level != .initial && same { return -6 + tie }
            return source
        }
    }

    private static func part(_ item: StudyChoice) -> String? {
        let raw = item.meaning ?? item.value
        let head = raw.prefix(8).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let period = head.firstIndex(of: ".") else { return nil }
        let tag = String(head[..<period])
        switch tag {
        case "vt", "vi", "v": return "v"
        case "n", "adj", "adv", "prep", "pron", "conj": return tag
        default: return nil
        }
    }

    private static func phones(_ ipa: String?) -> String {
        String((ipa ?? "").prefix(40).filter { $0.isLetter && $0 != "ˈ" && $0 != "ˌ" })
    }

    /// One insertion, deletion or substitution on reasonably short words.
    static func near(_ a: String, _ b: String) -> Bool {
        guard a != b, min(a.count,b.count) >= 3, max(a.count,b.count) <= 32,
              abs(a.count - b.count) <= 1 else { return false }
        let start = a.commonPrefix(with: b).count
        let tail = zip(a.reversed(), b.reversed()).prefix(while: { $0.0 == $0.1 }).count
        return start + tail >= max(a.count, b.count) - 1
    }
}
