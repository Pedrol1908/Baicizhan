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
    var usedHint: Bool? = nil
}

struct StudyRound: Identifiable, Codable, Sendable {
    let id: UUID
    let mode: StudyMode
    let wordIDs: [UUID]
    /// Present when this round was built from the account's server topic sequence.
    let topics: [Int32]?
    let bookID: Int32?
    let studyDay: Int32?
    let nativeRound: NativeRound?
    private(set) var answers: [NativeWordAnswer]?
    private(set) var combo: Int?
    private(set) var maxCombo: Int?
    private(set) var pausedQuestionMS: Int?
    private(set) var pausedHint: Bool?
    private(set) var prompts: [StudyPrompt]
    private(set) var position = 0
    private(set) var feedback: AnswerFeedback?
    private(set) var attempts = 0
    private(set) var correctAnswers = 0
    private(set) var missedWords: Set<UUID> = []
    private(set) var needsCorrection: Bool?

    init(mode: StudyMode, words: [VocabularyWord], library: [VocabularyWord], reviewSpelling: Bool = false,
         topics: [Int32]? = nil, bookID: Int32? = nil, studyDay: Int32? = nil,
         nativeRound: NativeRound? = nil) {
        id = UUID()
        self.mode = mode
        wordIDs = words.map { $0.id }
        self.topics = topics
        self.bookID = bookID
        self.studyDay = studyDay
        self.nativeRound = nativeRound
        if let nativeRound {
            answers = nativeRound.topics.map {
                NativeWordAnswer(topic: $0, correct: 0, attempts: 0, usageMS: 0,
                                 firstCorrect: false, firstSpelling: false)
            }
            combo = 0
            maxCombo = 0
        }
        let meanings = Array(Set(library.map { $0.meaning }))
        let spellings = Array(Set(library.map { $0.text }))
        var questions: [StudyPrompt] = []

        let stages: [QuestionKind]
        switch mode {
        case .learning: stages = [.sentence, .meaning, .audioWord]
        case .review: stages = reviewSpelling ? [.meaning, .spelling] : [.meaning]
        case .spelling: stages = [.spelling]
        }

        for (stage, kind) in stages.enumerated() {
            for word in words {
                if kind == .sentence, word.example == nil { continue }
                let pool = kind == .audioWord ? spellings : meanings
                if kind == .spelling {
                    questions.append(StudyPrompt(wordID: word.id, kind: .spelling, choices: [], stage: stage))
                    continue
                }
                let expected = kind == .audioWord ? word.text : word.meaning
                var alternatives = Array(pool.filter { $0 != expected }.shuffled().prefix(3))
                if alternatives.count < 3 {
                    let fallback = StarterDeck.words.filter { $0.key != word.key }.map {
                        kind == .audioWord ? $0.text : $0.meaning
                    }
                    let unused = Set(fallback).subtracting(alternatives + [expected])
                    alternatives += unused.shuffled().prefix(3 - alternatives.count)
                }
                let choices = (alternatives + [expected]).shuffled()
                questions.append(StudyPrompt(wordID: word.id, kind: kind, choices: choices, stage: stage))
            }
        }
        prompts = questions
    }

    var current: StudyPrompt? {
        prompts.indices.contains(position) ? prompts[position] : nil
    }

    var isFinished: Bool { current == nil }

    mutating func pauseAnswer(promptID: UUID, elapsedMilliseconds: Int, usedHint: Bool) {
        guard feedback == nil, current?.id == promptID else { return }
        pausedQuestionMS = min(30_000, (pausedQuestionMS ?? 0) + min(30_000, max(0, elapsedMilliseconds)))
        pausedHint = pausedHint == true || usedHint
    }

    mutating func answer(_ response: String, word: VocabularyWord,
                         elapsedMilliseconds: Int = 0, usedHint: Bool = false) {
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

        let assisted = usedHint || pausedHint == true
        if let topic = word.topicID, let index = answers?.firstIndex(where: { $0.topic == topic }),
           let previous = answers?[index] {
            let independent = correct && !assisted
            let first = previous.attempts == 0
            answers?[index] = NativeWordAnswer(
                topic: topic, correct: previous.correct + (independent ? 1 : 0), attempts: previous.attempts + 1,
                usageMS: previous.usageMS + min(30_000, (pausedQuestionMS ?? 0) + min(30_000, max(0, elapsedMilliseconds))),
                firstCorrect: first ? independent : previous.firstCorrect,
                firstSpelling: first ? prompt.kind == .spelling : previous.firstSpelling
            )
            let streak = independent ? (combo ?? 0) + 1 : 0
            combo = streak
            maxCombo = max(maxCombo ?? 0, streak)
        }
        pausedQuestionMS = nil
        pausedHint = nil
        attempts += 1
        if correct {
            correctAnswers += 1
        } else {
            missedWords.insert(word.id)
        }
        if !correct || assisted {
            let end = prompts.indices.dropFirst(position + 1).first { prompts[$0].stage != prompt.stage } ?? prompts.count
            if !prompts[(position + 1)..<end].contains(where: { $0.isRetry && $0.wordID == word.id }) {
                prompts.insert(prompt.retry(), at: end)
            }
        }
        if !correct { needsCorrection = true }
        feedback = AnswerFeedback(response: submitted, expected: expected, correct: correct, usedHint: assisted)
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
