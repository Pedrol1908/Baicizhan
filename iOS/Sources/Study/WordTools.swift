import Foundation

enum WordLookup {
    struct Match: Identifiable {
        let word: VocabularyWord
        let reference: Bool
        var id: UUID { word.id }
    }

    static func find(_ query: String, in words: [VocabularyWord],
                     references: [VocabularyWord] = StudyMeaning.referenceWords) -> [Match] {
        let key = VocabularyWord.normalized(query)
        guard !key.isEmpty else { return [] }
        var buckets = Array(repeating: [Match](), count: 4)
        var seen = Set<String>()
        for (pool, reference) in [(words, false), (references, true)] {
            for word in pool {
                let head = word.key
                guard !head.isEmpty, !seen.contains(head) else { continue }
                let rank: Int
                if head == key { rank = 0 }
                else if head.hasPrefix(key) { rank = 1 }
                else if head.contains(key) { rank = 2 }
                else if VocabularyWord.normalized(word.meaning).contains(key) { rank = 3 }
                else { continue }
                seen.insert(head)
                buckets[rank].append(Match(word: word, reference: reference))
            }
        }
        return buckets.flatMap { $0 }
    }
}

enum QuickRange: String, Identifiable, CaseIterable {
    case book = "当前词书"
    case due = "今日到期"
    case reinforce = "待巩固"
    case studied = "今日学过"

    var id: Self { self }
    func topics(_ selection: DayTopics) -> [Int32] {
        switch self {
        case .book: selection.roadmap
        case .due: selection.due
        case .reinforce: MemoryScope.reinforce.topics(in: selection)
        case .studied: MemoryScope.studied.topics(in: selection)
        }
    }
}

/// Only the current ten-card page is held. No official round or answer is created.
struct QuickPass {
    private(set) var shown = Set<UUID>()
    private(set) var seen = Set<UUID>()
    private(set) var marked = Set<UUID>()

    mutating func flip(_ id: UUID) {
        if shown.remove(id) == nil {
            shown.insert(id)
            seen.insert(id)
        }
    }

    mutating func mark(_ id: UUID) {
        if marked.remove(id) == nil { marked.insert(id) }
    }
}
