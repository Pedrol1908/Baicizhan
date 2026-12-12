import Foundation

struct BookTopic: Hashable, Codable, Sendable {
    let book: Int32
    let topic: Int32
}

struct VocabularyWord: Identifiable, Hashable, Codable, Sendable {
    private(set) var id: UUID
    let text: String
    let meaning: String
    let example: String?
    /// Optional Baicizhan topic id. When present it is used to match server topics exactly.
    private(set) var topicID: Int32?
    private(set) var bookID: Int32?
    /// The following fields are populated from the official get_topic_resource_v2 card.
    let phoneticUS: String?
    let phoneticUK: String?
    let audioUS: String?
    let audioUK: String?
    let exampleTranslation: String?
    let imageURL: String?
    let sentenceAudioURL: String?

    init(id: UUID = UUID(), text: String, meaning: String, example: String? = nil,
         topicID: Int32? = nil, phoneticUS: String? = nil, phoneticUK: String? = nil,
         audioUS: String? = nil, audioUK: String? = nil, exampleTranslation: String? = nil,
         imageURL: String? = nil, sentenceAudioURL: String? = nil) {
        self.id = id
        self.text = text
        self.meaning = meaning
        self.example = example
        self.topicID = topicID
        self.phoneticUS = phoneticUS
        self.phoneticUK = phoneticUK
        self.audioUS = audioUS
        self.audioUK = audioUK
        self.exampleTranslation = exampleTranslation
        self.imageURL = imageURL
        self.sentenceAudioURL = sentenceAudioURL
    }

    var key: String { Self.normalized(text) }

    /// iOS smart punctuation can replace an apostrophe or a hyphen while typing.
    /// Keep accents, internal spaces and word identity unchanged.
    func acceptsSpelling(_ input: String) -> Bool {
        func canonical(_ value: String) -> String {
            Self.normalized(value)
                .replacingOccurrences(of: "’", with: "'")
                .replacingOccurrences(of: "‘", with: "'")
                .replacingOccurrences(of: "‑", with: "-")
                .replacingOccurrences(of: "‐", with: "-")
        }
        return canonical(input) == canonical(text)
    }

    var bookTopic: BookTopic? {
        guard let bookID, let topicID else { return nil }
        return BookTopic(book: bookID, topic: topicID)
    }

    func identified(as id: UUID, for item: BookTopic) -> VocabularyWord {
        var copy = self
        copy.id = id
        copy.topicID = item.topic
        copy.bookID = item.book
        return copy
    }

    static func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}

enum StarterDeck {
    static let words: [VocabularyWord] = [
        .init(text: "notice", meaning: "注意到", example: "I noticed a new path beside the river."),
        .init(text: "gather", meaning: "收集", example: "We gathered the papers before leaving."),
        .init(text: "steady", meaning: "平稳的", example: "Keep a steady pace on the long walk."),
        .init(text: "brief", meaning: "简短的", example: "She sent a brief note after the visit."),
        .init(text: "settle", meaning: "解决", example: "We found a quiet way to settle the disagreement."),
        .init(text: "curious", meaning: "好奇的", example: "The child was curious about the empty garden."),
        .init(text: "effort", meaning: "努力", example: "Daily practice takes time and effort."),
        .init(text: "reduce", meaning: "减少", example: "Bring a bottle to reduce plastic waste."),
        .init(text: "prepare", meaning: "准备", example: "I prepare my bag the night before class."),
        .init(text: "borrow", meaning: "借入", example: "Can I borrow your dictionary for a minute?"),
        .init(text: "gentle", meaning: "轻柔的", example: "A gentle wind moved the leaves."),
        .init(text: "repeat", meaning: "重复", example: "Please repeat the last sentence slowly."),
        .init(text: "compare", meaning: "比较", example: "Compare the two maps before choosing a route."),
        .init(text: "attempt", meaning: "尝试", example: "My first attempt took a little longer."),
        .init(text: "patient", meaning: "有耐心的", example: "Our teacher is patient with beginners."),
        .init(text: "focus", meaning: "专注", example: "Close the door so you can focus on the task."),
        .init(text: "improve", meaning: "改进", example: "A short review can improve your recall."),
        .init(text: "respond", meaning: "回应", example: "I will respond to your message after lunch."),
        .init(text: "stumble", meaning: "绊倒", example: "Watch the step so you do not stumble."),
        .init(text: "adapt", meaning: "适应", example: "We had to adapt to the new timetable.")
    ]
}
