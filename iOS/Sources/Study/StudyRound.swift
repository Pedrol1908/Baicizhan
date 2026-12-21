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
    case pictureWord, sentenceWord
    case sentencePicture
    case wordPicture
    case listening
    case audioWord
    case spelling

    var selectsEnglish: Bool { self == .pictureWord || self == .sentenceWord || self == .audioWord }

    var instruction: String {
        switch self {
        case .meaning: return "选择正确释义"
        case .sentence: return "根据例句选择释义"
        case .pictureWord: return "看图选词"
        case .sentenceWord: return "看例句选词"
        case .sentencePicture: return "根据例句选择图片"
        case .wordPicture: return "根据单词选择图片"
        case .listening: return "听发音，选择正确释义"
        case .audioWord: return "听发音，选择单词"
        case .spelling: return "根据释义拼出单词"
        }
    }
}

enum NewWordStyle: String, Codable, Hashable, Sendable {
    case context, pictures
}

struct PictureChoice: Identifiable, Codable, Sendable {
    let id: Int32
    let url: URL
    let meaning: String

    init?(_ word: VocabularyWord) {
        guard let topic = word.topicID, topic > 0,
              let source = word.imageURL, let url = URL(string: source),
              let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              url.host != nil, !url.path.isEmpty,
              !word.meaning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        id = topic
        self.url = url
        meaning = word.meaning
    }

    /// A different signature or thumbnail query may still identify the same picture.
    private var imageKey: String { (url.host?.lowercased() ?? "") + url.path }

    func options(from group: [PictureChoice]) -> [PictureChoice]? {
        let shuffled = group.shuffled()
        func select(_ choices: [PictureChoice], from start: Int) -> [PictureChoice]? {
            if choices.count == 4 { return choices }
            guard shuffled.count - start >= 4 - choices.count else { return nil }
            for index in start..<shuffled.count {
                let candidate = shuffled[index]
                let repeated = choices.contains {
                    $0.id == candidate.id || $0.imageKey == candidate.imageKey ||
                        VocabularyWord.normalized($0.meaning) == VocabularyWord.normalized(candidate.meaning) ||
                        !StudyMeaning.senseKeys($0.meaning).isDisjoint(with: StudyMeaning.senseKeys(candidate.meaning))
                }
                if !repeated, let complete = select(choices + [candidate], from: index + 1) { return complete }
            }
            return nil
        }
        return select([self], from: 0)
    }
}

struct StudyPrompt: Identifiable, Codable, Sendable {
    let id: UUID
    let wordID: UUID
    let kind: QuestionKind
    private(set) var choices: [String]
    private(set) var labels: [String: String]?
    private var optionPlan: [StudyChoice]?
    private(set) var pictures: [PictureChoice]?
    let isRetry: Bool
    let stage: Int?

    init(wordID: UUID, kind: QuestionKind, choices: [String], pictures: [PictureChoice]? = nil,
         isRetry: Bool = false, stage: Int? = nil, labels: [String: String]? = nil) {
        id = UUID()
        self.wordID = wordID
        self.kind = kind
        self.labels = labels
        self.choices = choices
        self.pictures = pictures
        self.isRetry = isRetry
        self.stage = stage
    }

    init(wordID: UUID, kind: QuestionKind, stage: Int, plan: [StudyChoice]) {
        self.init(wordID: wordID, kind: kind, choices: [], stage: stage)
        apply(plan)
    }

    var distractors: [StudyChoice] {
        guard let optionPlan else { return [] }
        return Array(optionPlan.dropFirst().prefix(3))
    }

    private mutating func apply(_ plan: [StudyChoice]) {
        optionPlan = plan
        let visible = plan.prefix(4)
        choices = visible.map(\.value).shuffled()
        guard !kind.selectsEnglish else { labels = nil; return }
        // Keep raw values for validation. Expand all four if the short labels would
        // make two answers indistinguishable. Existing saved labels remain intact.
        let brief = visible.map { $0.brief ?? $0.title }
        let unique = Set(brief.map { VocabularyWord.normalized(Self.choiceKey($0)) }).count == visible.count
        labels = Dictionary(uniqueKeysWithValues: visible.map { ($0.value, unique ? ($0.brief ?? $0.title) : $0.title) })
    }

    /// A delayed retry changes the sequence the learner actually sees. Recheck
    /// its neighbours without touching an immediate correction or a saved answer.
    mutating func avoidOverlap(after recent: ArraySlice<StudyPrompt>) {
        guard let previous = recent.last, let optionPlan, let answer = optionPlan.first,
              !(isRetry && wordID == previous.wordID),
              isRetry || recent.contains(where: \.isRetry) else { return }
        var history = OptionHistory()
        for prompt in recent {
            history.record(prompt.distractors, target: prompt.wordID, answer: prompt.optionPlan?.first)
        }
        let ranked = optionPlan.dropFirst().enumerated().map { offset, choice in
            (choice, history.rank(choice.rotationKeys, target: wordID, source: offset))
        }
        let reordered = ranked.sorted { $0.1 < $1.1 }.map { $0.0 }
        guard Set(reordered.prefix(3).map(\.value)) != Set(distractors.map(\.value)) else { return }
        apply([answer] + reordered)
    }

    var answerPosition: Int? {
        guard let key = optionPlan?.first?.value else { return nil }
        return choices.firstIndex(of: key)
    }

    mutating func varyPosition(after recent: ArraySlice<StudyPrompt>) {
        guard let index = answerPosition, recent.count >= 2,
              recent.suffix(2).allSatisfy({ $0.answerPosition == index }) else { return }
        let last = isRetry ? recent.last(where: { $0.wordID == wordID && $0.stage == stage }) : nil
        let candidates = choices.indices.filter { other in
            guard other != index else { return false }
            guard let last, last.choices.count == choices.count else { return true }
            return choices[index] != last.choices[other] && choices[other] != last.choices[index]
        }
        if let newIndex = candidates.randomElement() { choices.swapAt(index, newIndex) }
    }

    func retry() -> StudyPrompt {
        var next = StudyPrompt(wordID: wordID, kind: kind, choices: choices, pictures: pictures, isRetry: true,
                               stage: stage, labels: labels)
        next.optionPlan = optionPlan
        next.shuffleChoices()
        return next
    }

    mutating func shuffleChoices() {
        // Move every option, including the correct one. Keep a bounded fallback
        // for short lists or a random generator that keeps returning fixed points.
        func rearranged<T>(_ values: [T]) -> [T] {
            guard values.count > 1 else { return values }
            for _ in 0..<8 {
                let order = values.indices.shuffled()
                if order.indices.allSatisfy({ order[$0] != $0 }) {
                    return order.map { values[$0] }
                }
            }
            return Array(values.dropFirst()) + [values[0]]
        }
        choices = rearranged(choices)
        if let pictures { self.pictures = rearranged(pictures) }
    }

    func instruction(for word: VocabularyWord, picturesOn: Bool, voiceOn: Bool) -> String {
        if kind == .pictureWord && (!picturesOn || word.imageURL == nil) {
            return "根据释义选择单词"
        }
        if kind == .sentence, word.example?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
            return "选择正确释义"
        }
        if !voiceOn {
            if kind == .audioWord { return "根据释义选择单词" }
            if kind == .listening { return "选择正确释义" }
        }
        return kind.instruction
    }

    func title(for choice: String, word: VocabularyWord) -> String {
        if kind.selectsEnglish || kind == .spelling { return choice }
        if let label = labels?[choice] { return label }
        return choice == word.meaning ? word.studyMeaning : StudyMeaning.compact(choice)
    }

    /// Some saved rounds predate grouped meanings and contain repeated part-of-speech
    /// prefixes. Adapt only the display. Keep the original answer and correction keys.
    func displayLabels(for word: VocabularyWord) -> [String: String] {
        displayLabels(for: word, visible: visibleChoices(for: word))
    }

    func displayLabels(for word: VocabularyWord, visible: [String]) -> [String: String] {
        guard !kind.selectsEnglish, kind != .spelling else { return [:] }
        let originals = visible.map { title(for: $0, word: word) }
        if kind == .sentence, let context = word.exampleTranslation, !context.isEmpty,
           let index = visible.firstIndex(of: word.meaning) {
            let sense = StudyMeaning.compact(word.meaning, word: word.text, limit: 2, context: context)
            let keys = StudyMeaning.senseKeys(sense)
            if !keys.isEmpty, originals.enumerated().allSatisfy({ offset, item in
                offset == index || keys.isDisjoint(with: StudyMeaning.senseKeys(item))
            }) {
                var labels = originals.map { StudyMeaning.tile($0, limit: 2) }
                labels[index] = sense
                if Set(labels.map { VocabularyWord.normalized(Self.choiceKey($0)) }).count == visible.count {
                    return Dictionary(uniqueKeysWithValues: zip(visible, labels))
                }
            }
        }
        for limit in [2, 4] {
            let shortened = originals.map { StudyMeaning.tile($0, limit: limit) }
            let keys = shortened.map { VocabularyWord.normalized(Self.choiceKey($0)) }
            if !keys.contains(""), Set(keys).count == visible.count {
                return Dictionary(uniqueKeysWithValues: zip(visible, shortened))
            }
        }
        return Dictionary(uniqueKeysWithValues: zip(visible, originals))
    }

    static func choiceKey(_ label: String) -> String {
        label.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Older rounds may contain two definitions that differ only in surrounding whitespace.
    func visibleChoices(for word: VocabularyWord) -> [String] {
        let expected = kind.selectsEnglish ? word.text : word.meaning
        let expectedKey = Self.choiceKey(title(for: expected, word: word))
        var seen = Set<String>()
        return choices.compactMap { label in
            let key = Self.choiceKey(title(for: label, word: word))
            guard seen.insert(key).inserted else { return nil }
            return key == expectedKey && choices.contains(expected) ? expected : label
        }
    }
}

struct AnswerTrace: Identifiable, Codable, Sendable {
    let id: Int
    let term: String
    let meaning: String
    let kind: QuestionKind
    let picked: String
    let correct, assisted, correction: Bool
    let milliseconds: Int
    var cue: String?
    var independent: Bool { correct && !assisted && !correction }
}

struct AnswerFeedback: Codable, Sendable {
    let response: String
    let expected: String
    let correct: Bool
    var usedHint: Bool? = nil
}

struct AnswerDraft: Codable, Equatable, Sendable {
    let promptID: UUID
    let spelling: String
    let useTextChoices: Bool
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
    private(set) var pausedDraft: AnswerDraft?
    private(set) var prompts: [StudyPrompt]
    private(set) var position = 0
    private(set) var feedback: AnswerFeedback?
    private(set) var history: [AnswerTrace]?
    /// Previous rounds of the current word can reveal an unseen answer.
    /// Filter only the presentation. Never edit the record or charge a hint.
    func reviewableHistory(for word: VocabularyWord?) -> [AnswerTrace] {
        let rows = history ?? []
        guard feedback == nil, let prompt = current else { return rows }
        guard let word, prompt.wordID == word.id else { return [] }
        let target = word.key
        let senses = StudyMeaning.senseKeys(word.meaning)
        return rows.filter { row in
            guard VocabularyWord.normalized(row.term) != target,
                  VocabularyWord.normalized(row.picked) != target else { return false }
            return senses.isDisjoint(with: StudyMeaning.senseKeys(row.meaning))
                && senses.isDisjoint(with: StudyMeaning.senseKeys(row.picked))
        }
    }

    var independentRun: Int {
        (history ?? []).reversed().prefix(while: { $0.independent }).count
    }
    private(set) var attempts = 0
    private(set) var correctAnswers = 0
    private(set) var missedWords: Set<UUID> = []
    private(set) var needsCorrection: Bool?

    init(mode: StudyMode, words: [VocabularyWord], library: [VocabularyWord], reviewSpelling: Bool = false,
         topics: [Int32]? = nil, bookID: Int32? = nil, studyDay: Int32? = nil,
         nativeRound: NativeRound? = nil, newWordStyle: NewWordStyle = .context,
         distractorStyle: DistractorStyle = .confusable, optionPool: StudyOptionPool = .init(),
         previousDistractors: [StudyChoice] = [], optionHistory: StudyInsights? = nil) {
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
        let stages: [QuestionKind]
        switch mode {
        case .learning: stages = [.pictureWord, .sentence, .audioWord]
        case .review: stages = reviewSpelling ? [.meaning, .spelling] : [.meaning]
        case .spelling: stages = [.spelling]
        }
        var questions: [StudyPrompt] = []
        let profiles = distractorStyle == .confusable ? OptionProfile.profiles(for: words, in: optionHistory) : [:]
        var planner = StudyOptionPlanner(words: words, library: library + optionPool.supplement,
                                         previous: previousDistractors, profiles: profiles)
        for (stage, kind) in stages.enumerated() {
            for word in words {
                if kind == .spelling {
                    questions.append(StudyPrompt(wordID: word.id, kind: kind, choices: [], stage: stage))
                    continue
                }
                let preferred = word.topicID.flatMap { optionPool.similar[$0] } ?? []
                let plan = planner.plan(for: word, english: kind.selectsEnglish,
                                        preferred: distractorStyle == .confusable ? preferred : [])
                let prompt = StudyPrompt(wordID: word.id, kind: kind, stage: stage, plan: plan)
                questions.append(prompt)
            }
        }
        for index in questions.indices.dropFirst(2) {
            let last = Array(questions[(index - 2)..<index])[...]
            questions[index].varyPosition(after: last)
        }
        prompts = questions
    }

    var current: StudyPrompt? {
        prompts.indices.contains(position) ? prompts[position] : nil
    }

    var stageTitle: String? { RoundProgress(self).title }

    var correctFeedbackTitle: String {
        if needsCorrection == true { return "已订正" }
        if feedback?.usedHint == true { return "提示后答对" }
        return current?.isRetry == true ? "独立答对" : "答对了"
    }

    var progressTotal: Int { RoundProgress(self).total }
    var progressCompleted: Int { RoundProgress(self).completed }

    var isFinished: Bool { current == nil }

    mutating func pauseAnswer(promptID: UUID, elapsedMilliseconds: Int, usedHint: Bool,
                              draft: AnswerDraft? = nil) {
        guard let prompt = current, prompt.id == promptID, draft == nil || draft?.promptID == promptID else { return }
        if let draft {
            let text = prompt.kind == .spelling && feedback == nil ? draft.spelling : ""
            let textChoices = prompt.pictures != nil && draft.useTextChoices
            pausedDraft = text.isEmpty && !textChoices ? nil :
                AnswerDraft(promptID: prompt.id, spelling: text, useTextChoices: textChoices)
        }
        guard feedback == nil else { return }
        pausedQuestionMS = min(30_000, (pausedQuestionMS ?? 0) + min(30_000, max(0, elapsedMilliseconds)))
        pausedHint = pausedHint == true || usedHint
    }

    mutating func answer(_ response: String, word: VocabularyWord,
                         elapsedMilliseconds: Int = 0, usedHint: Bool = false, cue: String? = nil) {
        guard feedback == nil, let prompt = current, prompt.wordID == word.id else { return }
        let trimmed = response.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let submitted: String
        let expected: String
        let correct: Bool
        if prompt.kind == .spelling {
            submitted = trimmed
            expected = word.text
            correct = word.acceptsSpelling(submitted)
        } else if let pictures = prompt.pictures {
            guard let target = word.topicID, let picked = Int32(trimmed),
                  pictures.contains(where: { $0.id == picked }) else { return }
            submitted = String(picked)
            expected = String(target)
            correct = picked == target
        } else {
            // A displayed definition may include leading or trailing line breaks.
            submitted = prompt.choices.contains(response) ? response : trimmed
            guard prompt.choices.contains(submitted) else { return }
            expected = prompt.kind.selectsEnglish ? word.text : word.meaning
            correct = StudyPrompt.choiceKey(submitted) == StudyPrompt.choiceKey(expected)
        }

        let assisted = usedHint || pausedHint == true
        if let topic = word.topicID, let index = answers?.firstIndex(where: { $0.topic == topic }),
           let previous = answers?[index] {
            let independent = correct && !assisted && needsCorrection != true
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
        if history == nil { history = [] }
        let picked = prompt.pictures?.first(where: { String($0.id) == submitted })?.meaning ?? submitted
        history?.append(AnswerTrace(id: attempts + 1, term: word.text, meaning: word.studyMeaning,
            kind: prompt.kind, picked: picked, correct: correct, assisted: assisted,
            correction: needsCorrection == true,
            milliseconds: min(30_000, (pausedQuestionMS ?? 0) + min(30_000, max(0, elapsedMilliseconds))), cue: cue))
        pausedQuestionMS = nil
        pausedHint = nil
        if prompt.kind == .spelling { pausedDraft = nil }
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
        pausedDraft = nil
        if !feedback.correct && needsCorrection == true {
            prompts[position].shuffleChoices()
            self.feedback = nil
            return
        }
        if needsCorrection == true, let prompt = current,
           let next = prompts.indices.dropFirst(position + 1).first(where: {
               let candidate = prompts[$0]
               return candidate.isRetry && candidate.wordID == prompt.wordID
                   && candidate.stage == prompt.stage && candidate.kind == prompt.kind
           }) {
            // The retry was queued before correction. Shuffle from the layout the
            // learner actually saw last, even after several failed corrections.
            prompts[next] = prompt.retry()
        }
        position += 1
        if prompts.indices.contains(position) {
            // Do not mutate an array while its previous-prefix slice is live.
            // Most advances have nothing to re-order.
            var candidate = prompts[position]
            candidate.avoidOverlap(after: prompts[..<position].suffix(OptionHistory.window))
            candidate.varyPosition(after: prompts[..<position])
            if candidate.choices != prompts[position].choices { prompts[position] = candidate }
        }
        needsCorrection = nil
        self.feedback = nil
    }
}

/// One pass per visible state. A correction can add a prompt, but it cannot
/// create a second original task or complete the still-pending independent retry.
struct RoundProgress: Sendable {
    let total: Int
    let completed: Int
    let stages: [StageSlice]
    let title: String?

    private struct Pending: Hashable {
        let word: UUID
        let stage: Int?
        let kind: String?
    }

    init(_ round: StudyRound) {
        let start = round.position + (round.feedback?.correct == true ? 1 : 0)
        var remaining = Set<Pending>()
        var counts: [Int: Int] = [:]
        var outstanding: [Int: Int] = [:]
        var retries: [Int: Set<UUID>] = [:]
        var stageIDs = Set<Int>()
        var allStaged = true
        var original = 0
        for (offset, prompt) in round.prompts.enumerated() {
            let stage = prompt.stage
            if let stage { stageIDs.insert(stage) } else { allStaged = false }
            if !prompt.isRetry {
                original += 1
                if let stage { counts[stage, default: 0] += 1 }
            }
            guard offset >= start else { continue }
            let step = Pending(word: prompt.wordID, stage: stage, kind: stage == nil ? prompt.kind.rawValue : nil)
            if remaining.insert(step).inserted, let stage {
                outstanding[stage, default: 0] += 1
            }
            if prompt.isRetry { retries[stage ?? 0, default: []].insert(prompt.wordID) }
        }
        total = original
        completed = max(0, original - remaining.count)
        let ordered = stageIDs.sorted()
        if allStaged {
            stages = ordered.compactMap { id -> StageSlice? in
                guard let count = counts[id] else { return nil }
                return StageSlice(id: id, total: count, done: max(0, count - (outstanding[id] ?? 0)),
                                  waiting: retries[id]?.count ?? 0)
            }
        } else {
            // Older saves may mix unnumbered prompts, identified by question kind.
            stages = [StageSlice(id: 0, total: original, done: completed, waiting: retries[0]?.count ?? 0)]
        }
        guard let current = round.current else { title = nil; return }
        if round.needsCorrection == true {
            title = round.feedback?.correct == true ? "已订正" : "订正"
        } else if current.isRetry {
            title = "回练"
        } else if let stage = current.stage, ordered.count > 1, let index = ordered.firstIndex(of: stage) {
            title = "第 \(index + 1)/\(ordered.count) 轮"
        } else {
            title = nil
        }
    }
}

struct StageSlice: Identifiable, Equatable, Sendable {
    let id: Int
    let total: Int
    let done: Int
    let waiting: Int

    static func progress(_ round: StudyRound) -> [Self] { RoundProgress(round).stages }
}
