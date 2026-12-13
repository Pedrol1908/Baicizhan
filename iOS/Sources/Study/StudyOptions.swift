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

    init(_ card: VocabularyWord, english: Bool) {
        topic = card.topicID
        word = card.key
        value = english ? card.text : card.meaning
        title = english ? card.text : card.studyMeaning
    }

    private var titleKey: String { VocabularyWord.normalized(StudyPrompt.choiceKey(title)) }

    func conflicts(with other: Self) -> Bool {
        if let topic, topic == other.topic { return true }
        return word == other.word || titleKey == other.titleKey ||
            StudyPrompt.choiceKey(value) == StudyPrompt.choiceKey(other.value)
    }

    /// Index zero is the answer. The next three are displayed. A small reserve allows
    /// a queued retry to change neighbours without refetching the book or the word card.
    static func plan(for target: VocabularyWord, english: Bool, preferred: [VocabularyWord],
                     library: [VocabularyWord], previous: [StudyChoice]) -> [Self] {
        let answer = Self(target, english: english)
        var result = [answer]
        var recent: [Self] = []
        func add(_ choice: Self) {
            guard !result.contains(where: { $0.conflicts(with: choice) }) else { return }
            result.append(choice)
        }
        // Three previous choices can collide on topic, spelling, visible label or raw value.
        // Keep enough distinct replacements for a later change of order.
        let limit = 1 + 3 + 3 * 4
        for pool in [preferred, library.shuffled()] {
            for card in pool {
                if result.count == limit { break }
                guard !card.key.isEmpty, card.key != answer.word else { continue }
                let choice = Self(card, english: english)
                guard !choice.titleKey.isEmpty, !choice.conflicts(with: answer) else { continue }
                if previous.contains(where: { $0.conflicts(with: choice) }) {
                    recent.append(choice)
                } else {
                    add(choice)
                }
            }
        }
        for choice in recent where result.count < limit { add(choice) }
        // Only a book with fewer than four distinct playable entries needs built-in filler.
        if result.count < 4 {
            var reused: [Self] = []
            for card in StarterDeck.words.shuffled() {
                let choice = Self(card, english: english)
                if previous.contains(where: { $0.conflicts(with: choice) }) {
                    reused.append(choice)
                } else {
                    add(choice)
                }
                if result.count == limit { break }
            }
            for choice in reused where result.count < limit { add(choice) }
        }
        return result
    }
}
