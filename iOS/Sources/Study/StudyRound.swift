import Foundation

enum StudyMode: String, Codable, Sendable {
    case learning
    case review
    case spelling

    var title: String {
        switch self {
        case .learning: return "新学"
        case .review: return "复习"
        case .spelling: return "拼写"
        }
    }
}

enum QuestionKind: String, Codable, Sendable {
    case meaning
    case sentence
    case listening
    case spelling

    var instruction: String {
        switch self {
        case .meaning: return "选择正确释义"
        case .sentence: return "根据例句选择释义"
        case .listening: return "听发音，选择正确释义"
        case .spelling: return "根据释义拼出单词"
        }
    }
}

struct StudyPrompt: Identifiable, Codable, Sendable {
    let id: UUID
    let wordID: UUID
    let kind: QuestionKind
    let choices: [String]
    let isRetry: Bool

    init(wordID: UUID, kind: QuestionKind, choices: [String], isRetry: Bool = false) {
        id = UUID()
        self.wordID = wordID
        self.kind = kind
        self.choices = choices
        self.isRetry = isRetry
    }

    func retry() -> StudyPrompt {
        StudyPrompt(wordID: wordID, kind: kind, choices: choices, isRetry: true)
    }
}

struct AnswerFeedback: Codable, Sendable {
    let response: String
    let expected: String
    let correct: Bool
}

struct StudyRound: Identifiable, Codable, Sendable {
    let id: UUID
    let mode: StudyMode
    let wordIDs: [UUID]
    private(set) var prompts: [StudyPrompt]
    private(set) var position = 0
    private(set) var feedback: AnswerFeedback?
    private(set) var attempts = 0
    private(set) var correctAnswers = 0
    private(set) var missedWords: Set<UUID> = []

    init(mode: StudyMode, words: [VocabularyWord], library: [VocabularyWord]) {
        id = UUID()
        self.mode = mode
        wordIDs = words.map(\.id)
        let meanings = Array(Set(library.map(\.meaning)))
        var questions: [StudyPrompt] = []

        let stages: [QuestionKind]
        switch mode {
        case .learning: stages = [.sentence, .meaning, .listening]
        case .review: stages = [.meaning, .listening]
        case .spelling: stages = [.spelling]
        }

        for kind in stages {
            for word in words {
                if kind == .sentence, word.example == nil { continue }
                if kind == .spelling || meanings.count < 2 {
                    questions.append(StudyPrompt(wordID: word.id, kind: .spelling, choices: []))
                    continue
                }
                let alternatives = meanings.filter { $0 != word.meaning }.shuffled().prefix(3)
                let choices = (Array(alternatives) + [word.meaning]).shuffled()
                questions.append(StudyPrompt(wordID: word.id, kind: kind, choices: choices))
            }
        }
        prompts = questions
    }

    var current: StudyPrompt? {
        prompts.indices.contains(position) ? prompts[position] : nil
    }

    var isFinished: Bool { current == nil }

    mutating func answer(_ response: String, word: VocabularyWord) {
        guard feedback == nil, let prompt = current, prompt.wordID == word.id else { return }
        let submitted = response.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !submitted.isEmpty else { return }
        let expected: String
        let correct: Bool
        if prompt.kind == .spelling {
            expected = word.text
            correct = VocabularyWord.normalized(submitted) == word.key
        } else {
            guard prompt.choices.contains(submitted) else { return }
            expected = word.meaning
            correct = submitted == expected
        }

        attempts += 1
        if correct {
            correctAnswers += 1
        } else {
            missedWords.insert(word.id)
            if !prompt.isRetry { prompts.append(prompt.retry()) }
        }
        feedback = AnswerFeedback(response: submitted, expected: expected, correct: correct)
    }

    mutating func advance() {
        guard feedback != nil else { return }
        position += 1
        feedback = nil
    }
}
