import Foundation

enum StudyMode: String, Codable, Sendable, Equatable {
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
    case audioWord
    case spelling

    var instruction: String {
        switch self {
        case .meaning: return "选择正确释义"
        case .sentence: return "根据例句选择释义"
        case .listening: return "听发音，选择正确释义"
        case .audioWord: return "听发音，选择单词"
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
    let stage: Int?

    init(wordID: UUID, kind: QuestionKind, choices: [String], isRetry: Bool = false, stage: Int? = nil) {
        id = UUID()
        self.wordID = wordID
        self.kind = kind
        self.choices = choices
        self.isRetry = isRetry
        self.stage = stage
    }

    func retry() -> StudyPrompt {
        StudyPrompt(wordID: wordID, kind: kind, choices: choices, isRetry: true, stage: stage)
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
    /// Present when this round was built from the account's server topic sequence.
    let topics: [Int32]?
    let bookID: Int32?
    let studyDay: Int32?
    private(set) var prompts: [StudyPrompt]
    private(set) var position = 0
    private(set) var feedback: AnswerFeedback?
    private(set) var attempts = 0
    private(set) var correctAnswers = 0
    private(set) var missedWords: Set<UUID> = []
    private(set) var needsCorrection: Bool?

    init(mode: StudyMode, words: [VocabularyWord], library: [VocabularyWord], reviewSpelling: Bool = false,
         topics: [Int32]? = nil, bookID: Int32? = nil, studyDay: Int32? = nil) {
        id = UUID()
        self.mode = mode
        wordIDs = words.map { $0.id }
        self.topics = topics
        self.bookID = bookID
        self.studyDay = studyDay
        let meanings = Array(Set(library.map { $0.meaning }))
        let spellings = Array(Set(library.map { $0.text }))
        var questions: [StudyPrompt] = []

        let stages: [QuestionKind]
        switch mode {
        case .learning: stages = [.sentence, .meaning, .audioWord]
        case .review: stages = [.meaning, .spelling]
        case .spelling: stages = [.spelling]
        }

        for (stage, kind) in stages.enumerated() {
            for word in words {
                if kind == .sentence, word.example == nil { continue }
                let pool = kind == .audioWord ? spellings : meanings
                if kind == .spelling || pool.count < 2 {
                    questions.append(StudyPrompt(wordID: word.id, kind: .spelling, choices: [], stage: stage))
                    continue
                }
                let expected = kind == .audioWord ? word.text : word.meaning
                let alternatives = pool.filter { $0 != expected }.shuffled().prefix(3)
                let choices = (Array(alternatives) + [expected]).shuffled()
                questions.append(StudyPrompt(wordID: word.id, kind: kind, choices: choices, stage: stage))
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
        let trimmed = response.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let submitted: String
        let expected: String
        let correct: Bool
        if prompt.kind == .spelling {
            submitted = trimmed
            expected = word.text
            correct = VocabularyWord.normalized(submitted) == word.key
        } else {
            // A displayed definition may include leading or trailing line breaks.
            submitted = prompt.choices.contains(response) ? response : trimmed
            guard prompt.choices.contains(submitted) else { return }
            expected = prompt.kind == .audioWord ? word.text : word.meaning
            correct = submitted == expected
        }

        attempts += 1
        if correct {
            correctAnswers += 1
        } else {
            missedWords.insert(word.id)
            if needsCorrection != true {
                // New rounds repeat the word at the end of the current pass.
                // A saved round from the first release has no pass information.
                let end = prompts.indices.dropFirst(position + 1).first { prompts[$0].stage != prompt.stage } ?? prompts.count
                prompts.insert(prompt.retry(), at: end)
            }
            needsCorrection = true
        }
        feedback = AnswerFeedback(response: submitted, expected: expected, correct: correct)
    }

    mutating func advance() {
        guard let feedback else { return }
        if !feedback.correct && needsCorrection == true {
            self.feedback = nil
            return
        }
        position += 1
        needsCorrection = nil
        self.feedback = nil
    }
}
