import Foundation

/// A read-only selection of the cards as they were presented in one finished group.
struct ReceiptCards {
    let words: [VocabularyWord]
    let missed: [VocabularyWord]
    let missedIDs: Set<UUID>
    let hasMissList: Bool

    init(receipt: StudyReceipt, state: StudyState) {
        var seen = Set<UUID>()
        let cards = (receipt.wordIDs ?? []).compactMap { id -> VocabularyWord? in
            guard seen.insert(id).inserted else { return nil }
            return state.word(withID: id, in: receipt.id)
        }
        let ids = Set(receipt.missedWordIDs ?? [])
        words = cards
        missedIDs = ids
        missed = cards.filter { ids.contains($0.id) }
        hasMissList = receipt.missedWordIDs != nil
    }
}

enum RecallStyle: String, CaseIterable, Identifiable {
    case word = "看词想义"
    case meaning = "看义想词"
    case spelling = "拼写"
    case dictation = "听写"

    var id: Self { self }
    var requiresInput: Bool { self == .spelling || self == .dictation }

    static func available(pronunciation: Bool) -> [Self] {
        allCases.filter { pronunciation || $0 != .dictation }
    }
}

/// A self-check deck never calls the account service or mutates StudyState.
struct RecallDeck: Identifiable {
    let id = UUID()
    let original: [VocabularyWord]
    private(set) var cards: [VocabularyWord]
    private(set) var index = 0
    private(set) var revealed = false
    private(set) var submitted: String?

    var typedCorrectly: Bool? {
        guard let submitted, let current else { return nil }
        return !submitted.isEmpty && current.acceptsSpelling(submitted)
    }
    private(set) var repeatCards: [VocabularyWord] = []
    private(set) var round = 1

    init(_ words: [VocabularyWord]) {
        var seen = Set<UUID>()
        let unique = words.filter { seen.insert($0.id).inserted }
        original = unique
        cards = unique
    }

    var current: VocabularyWord? { cards.indices.contains(index) ? cards[index] : nil }

    mutating func reveal(_ wordID: UUID) {
        guard !revealed, current?.id == wordID else { return }
        revealed = true
    }

    mutating func hide() {
        guard submitted == nil else { return }
        revealed = false
    }

    mutating func submit(_ text: String, for wordID: UUID) {
        guard !revealed, current?.id == wordID else { return }
        submitted = text.trimmingCharacters(in: .whitespacesAndNewlines)
        revealed = true
    }

    mutating func rate(_ wordID: UUID, again: Bool) {
        guard revealed, let word = current, word.id == wordID else { return }
        if again || typedCorrectly == false { repeatCards.append(word) }
        submitted = nil
        index += 1
        revealed = false
    }

    mutating func restart(onlyMarked: Bool) {
        guard current == nil else { return }
        let next = onlyMarked ? repeatCards : original
        guard !next.isEmpty else { return }
        cards = next
        repeatCards = []
        index = 0
        submitted = nil
        revealed = false
        round += 1
    }
}
