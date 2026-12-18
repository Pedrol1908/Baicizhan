import Foundation

enum DistractorStyle: String, Codable, Sendable {
    case confusable, random
}

/// A group's optional material. These words are never registered as targets or submitted.
struct StudyOptionPool: Sendable {
    var similar: [Int32: [VocabularyWord]] = [:]
    var supplement: [VocabularyWord] = []
}

struct OptionCoverage: Codable, Sendable {
    let bookID: Int32
    let withSimilar: Int
    let total: Int
}

/// Keep topic and headword even when the button shows a shortened Chinese meaning.
struct StudyChoice: Codable, Sendable {
    let topic: Int32?
    let word: String
    let value: String
    let title: String
    let meaning: String?
    var brief: String?
    var phonetic: String?
    var us: String?
    var uk: String?

    init(_ card: VocabularyWord, english: Bool) {
        topic = card.topicID
        word = card.key
        value = english ? card.text : card.meaning
        title = english ? card.text : card.studyMeaning
        brief = english ? nil : StudyMeaning.compact(card.meaning, word: card.text, limit: 2)
        meaning = english && !card.meaning.isEmpty ? card.meaning : nil
        phonetic = card.phoneticUS ?? card.phoneticUK
        us = card.audioUS
        uk = card.audioUK
    }

    enum Key: Hashable, Sendable {
        case topic(Int32), word(String), title(String), value(String)
    }

    var keys: Set<Key> {
        let label = VocabularyWord.normalized(StudyPrompt.choiceKey(title))
        var keys: Set<Key> = [.word(word), .title(label), .value(StudyPrompt.choiceKey(value))]
        if let topic { keys.insert(.topic(topic)) }
        return keys
    }

    // Also rotate the *short* text the learner usually sees. Within a question
    // longer labels can still disambiguate two otherwise identical short ones.
    var rotationKeys: Set<Key> {
        var result = keys
        if let brief { result.insert(.title(VocabularyWord.normalized(StudyPrompt.choiceKey(brief)))) }
        return result
    }

    func conflicts(with other: Self) -> Bool {
        !keys.isDisjoint(with: other.keys)
    }
}

/// Track all three stages together. Only the three wrong answers consume the
/// rotation. A previous distractor must never change which word is tested next.
struct OptionHistory {
    static let window = 5
    static let carryCount = 30
    private var index = 0
    private var last: [StudyChoice.Key: Int] = [:]
    private var counts: [StudyChoice.Key: Int] = [:]
    private var byTarget: [UUID: Set<StudyChoice.Key>] = [:]
    private var previousAnswer = Set<StudyChoice.Key>()

    init(previous: [StudyChoice] = []) {
        for start in stride(from: 0, to: previous.count, by: 3) {
            record(Array(previous[start...].prefix(3)), target: nil, answer: nil)
        }
    }

    mutating func record(_ items: [StudyChoice], target: UUID?, answer: StudyChoice?) {
        guard !items.isEmpty else { return }
        index += 1
        for item in items {
            for key in item.rotationKeys {
                last[key] = index
                counts[key, default: 0] += 1
                if let target { byTarget[target, default: []].insert(key) }
            }
        }
        previousAnswer = answer?.rotationKeys ?? []
    }

    // Smaller is better. Exhaust unused options before recycling a popular trio.
    // On small books, reuse the least recent words first, preserving adjacency.
    typealias Rank = (Int, Int, Int, Int, Int)
    func rank(_ keys: Set<StudyChoice.Key>, target: UUID, source: Int) -> Rank {
        var mostRecent = 0
        var frequency = 0
        for key in keys {
            mostRecent = max(mostRecent, last[key] ?? 0)
            frequency = max(frequency, counts[key] ?? 0)
        }
        let recent = mostRecent == 0 ? 0 : max(0, Self.window - (index - mostRecent))
        let sameTarget = byTarget[target]?.isDisjoint(with: keys) == false
        let wasAnswer = !previousAnswer.isDisjoint(with: keys)
        return (recent == Self.window ? 1 : 0, max(recent, wasAnswer ? 1 : 0),
                sameTarget ? 1 : 0, frequency, source)
    }
}

/// Construct a single book pool per round. Prepare each display label once,
/// including the compact translation used on the Chinese buttons.
struct StudyOptionPlanner {
    private struct Candidate {
        let choice: StudyChoice
        let keys: Set<StudyChoice.Key>
        let rotation: Set<StudyChoice.Key>
        let senses: Set<String>
        init(_ card: VocabularyWord, english: Bool) {
            choice = StudyChoice(card, english: english)
            keys = choice.keys
            rotation = choice.rotationKeys
            senses = StudyMeaning.senseKeys(card.meaning).union(StudyMeaning.senseKeys(card.studyMeaning))
        }
    }

    private var history: OptionHistory
    private let targets: Set<String>
    private let book: [VocabularyWord]
    private let profiles: [UUID: OptionProfile]
    private let previouslyMissed: [VocabularyWord]
    private var bookChoices: [Bool: [Candidate]] = [:]

    init(words: [VocabularyWord], library: [VocabularyWord], previous: [StudyChoice],
         profiles: [UUID: OptionProfile] = [:]) {
        self.profiles = profiles
        let wanted = Set(profiles.values.flatMap { $0.mistaken.keys })
        previouslyMissed = wanted.isEmpty ? [] : library.filter { wanted.contains($0.key) }
        history = OptionHistory(previous: previous)
        targets = Set(words.map(\.key))
        book = library.shuffled()
    }

    private mutating func candidates(english: Bool) -> [Candidate] {
        if let prepared = bookChoices[english] { return prepared }
        // Avoid formatting a whole imported dictionary. Scan past empty and
        // duplicate entries so they never reduce the number of usable options.
        let limit = max(120, targets.count * 9 + OptionHistory.carryCount)
        var choices: [Candidate] = []
        var distinct = Set<StudyChoice.Key>()
        var count = 0
        for card in book {
            let entry = Candidate(card, english: english)
            guard !entry.choice.word.isEmpty, !entry.keys.contains(.title("")) else { continue }
            choices.append(entry)
            if distinct.isDisjoint(with: entry.keys) {
                distinct.formUnion(entry.keys)
                count += 1
                if count >= limit { break }
            }
        }
        bookChoices[english] = choices
        return choices
    }

    mutating func plan(for target: VocabularyWord, english: Bool,
                       preferred: [VocabularyWord]) -> [StudyChoice] {
        let answer = StudyChoice(target, english: english)
        let answerKeys = answer.keys
        let answerSenses = StudyMeaning.senseKeys(target.meaning).union(StudyMeaning.senseKeys(target.studyMeaning))
        let profile = profiles[target.id]
        let priority = profile?.priority(for: answer)
        var ranked: [(item: Candidate, rank: OptionHistory.Rank)] = []
        func include(_ item: Candidate, source: Int) {
            guard !item.choice.word.isEmpty, !item.keys.contains(.title("")),
                  answerKeys.isDisjoint(with: item.keys),
                  answerSenses.isDisjoint(with: item.senses) else { return }
            let score = priority?(item.choice, source) ?? source
            ranked.append((item, history.rank(item.rotation, target: target.id, source: score)))
        }
        // Keep the official preference but sample beyond the first three references.
        let refs = preferred.count > 3 ? preferred.shuffled() : preferred
        for card in refs { include(Candidate(card, english: english), source: 0) }
        if let profile, !profile.mistaken.isEmpty {
            for card in previouslyMissed where profile.mistaken[card.key] != nil {
                include(Candidate(card, english: english), source: 1)
            }
        }
        let available = candidates(english: english)
        for item in available.shuffled() {
            include(item, source: targets.contains(item.choice.word) ? 2 : 1)
        }
        func select() -> [StudyChoice] {
            var result = [answer]
            var used = answerKeys
            var meanings = answerSenses
            // Keep spare options for a retry inserted mid-round.
            for entry in ranked.sorted(by: { $0.rank < $1.rank }) where used.isDisjoint(with: entry.item.keys) {
                // Reserve senses for spares as well. Reordering a delayed retry
                // must never reintroduce a second correct-looking answer.
                guard meanings.isDisjoint(with: entry.item.senses) else { continue }
                meanings.formUnion(entry.item.senses)
                used.formUnion(entry.item.keys)
                result.append(entry.item.choice)
                if result.count == 1 + 3 * (OptionHistory.window + 1) { break }
            }
            return result
        }
        var plan = select()
        if plan.count < 4 {
            for card in StarterDeck.words.shuffled() {
                include(Candidate(card, english: english), source: 3)
            }
            plan = select()
        }
        history.record(Array(plan.dropFirst().prefix(3)), target: target.id, answer: answer)
        return plan
    }
}
