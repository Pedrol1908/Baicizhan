import Foundation

/// A local quiz has neither a StudyRound nor a StudyReceipt. Only solo results go to the
/// training journal, so a second person's answers cannot alter the account's statistics.
struct ArcadeRound: Sendable {
    struct Card: Sendable {
        let word: VocabularyWord
        let options: [StudyChoice]
        let answer: Int
    }
    struct Score: Sendable {
        var correct = 0
        var combo = 0
        var best = 0
        mutating func record(_ hit: Bool) {
            if hit { correct += 1 }
            combo = hit ? combo + 1 : 0
            best = max(best, combo)
        }
    }
    enum Phase: Equatable, Sendable { case handoff, picking, feedback, finished }

    let cards: [Card]
    let duel: Bool
    let includesStarter: Bool
    private(set) var scores: [Score]
    private(set) var index = 0
    private(set) var phase: Phase
    private(set) var selected: Int?
    private(set) var missed: [VocabularyWord] = []

    var player: Int { index % scores.count }
    var current: Card? { cards.indices.contains(index) ? cards[index] : nil }

    init(duel: Bool, library: [VocabularyWord], state: StudyState, insights: StudyInsights,
         book: Int32?, now: Date = .now) {
        self.duel = duel
        phase = duel ? .handoff : .picking
        scores = Array(repeating: Score(), count: duel ? 2 : 1)
        var seen = Set<String>()
        func usable(_ word: VocabularyWord) -> Bool {
            !word.key.isEmpty && !word.meaning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && seen.insert(word.key).inserted
        }
        let targets: [VocabularyWord]
        if duel {
            var pool = [VocabularyWord]()
            for word in library.shuffled() where usable(word) {
                pool.append(word)
                if pool.count == 10 { break }
            }
            includesStarter = pool.count < 10
            if pool.count < 10 {
                for word in StarterDeck.words.shuffled() where usable(word) {
                    pool.append(word)
                    if pool.count == 10 { break }
                }
            }
            targets = pool.shuffled()
        } else {
            includesStarter = false
            let risks = LearningQuality(insights, now: now).risks
            var weakWords = [VocabularyWord]()
            for item in risks where item.today {
                guard let word = state.word(withID: item.id, in: item.lastRound), word.key == item.key,
                      word.bookID == book, usable(word) else { continue }
                weakWords.append(word)
                if weakWords.count == 10 { break }
            }
            targets = weakWords
        }
        var planner = StudyOptionPlanner(words: targets, library: library, previous: [])
        var deck: [Card] = []
        for word in targets {
            let choices = planner.plan(for: word, english: false, preferred: []).prefix(4).shuffled()
            guard choices.count == 4, let key = choices.firstIndex(where: { $0.word == word.key }) else { continue }
            deck.append(Card(word: word, options: choices, answer: key))
        }
        if duel && !deck.count.isMultiple(of: 2) { deck.removeLast() }
        cards = deck
    }

    mutating func select(_ option: Int) {
        guard phase == .picking, let current, current.options.indices.contains(option) else { return }
        selected = option
    }

    /// Return the new phase only for an accepted press. A delayed second press
    /// cannot submit a fresh card because selection is cleared between turns.
    @discardableResult mutating func confirm() -> Phase? {
        guard let card = current else { return nil }
        switch phase {
        case .handoff:
            phase = .picking
        case .picking:
            guard let selected else { return nil }
            let hit = selected == card.answer
            let seat = player
            scores[seat].record(hit)
            if !hit { missed.append(card.word) }
            phase = .feedback
        case .feedback:
            selected = nil
            index += 1
            phase = index == cards.count ? .finished : (duel ? .handoff : .picking)
        case .finished:
            return nil
        }
        return phase
    }
}
