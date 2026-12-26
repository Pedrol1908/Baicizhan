import Foundation

struct WordProgress: Codable, Sendable {
    var level: Int
    var lastStudied: Date
    var due: Date
}

struct StudyReceipt: Identifiable, Codable, Sendable {
    let id: UUID
    let mode: StudyMode
    let date: Date
    let wordCount: Int
    let attempts: Int
    let correctAnswers: Int
    let missedWords: Int
    var wordIDs: [UUID]?
    /// Older receipts only know the number. Never infer individual errors from hint counts.
    var missedWordIDs: [UUID]? = nil
    /// Present when this round came from the account's server topic sequence.
    var topics: [Int32]? = nil
    var bookID: Int32? = nil
    var studyDay: Int32? = nil
    var synced: Bool? = nil
    var nativeRound: NativeRound? = nil
    var answers: [NativeWordAnswer]? = nil
    var combo: Int? = nil
    var maxCombo: Int? = nil

    var accuracy: Double { attempts == 0 ? 0 : Double(correctAnswers) / Double(attempts) }
}

/// Keep byte-compatible array encoding for existing progress files and backups.
/// A state snapshot owns its offsets by value. Every array mutation invalidates
/// them, including in-place edits through the property wrapper's modify accessor.
@propertyWrapper
struct IndexedWords: Codable, Sendable {
    var wrappedValue: [VocabularyWord] {
        didSet { offsets = nil }
    }
    private var offsets: [UUID: Int]?

    init(wrappedValue: [VocabularyWord]) { self.wrappedValue = wrappedValue }
    init(from decoder: Decoder) throws { self.init(wrappedValue: try [VocabularyWord](from: decoder)) }
    func encode(to encoder: Encoder) throws { try wrappedValue.encode(to: encoder) }

    /// Preparation happens at the boundary of a round, never while swiping.
    @discardableResult mutating func prepare() -> Bool {
        guard offsets == nil else { return false }
        var positions = [UUID: Int](minimumCapacity: wrappedValue.count)
        for (position, word) in wrappedValue.enumerated() where positions[word.id] == nil {
            positions[word.id] = position
        }
        offsets = positions
        return true
    }

    func word(_ id: UUID) -> VocabularyWord? {
        guard let offsets else { return wrappedValue.first { $0.id == id } }
        guard let position = offsets[id] else { return nil }
        return wrappedValue[position]
    }
}

struct StudyState: Codable, Sendable {
    @IndexedWords var words: [VocabularyWord]
    var dailyGoal = 10
    /// The official word-book id when words came from the online catalog.
    var sourceBookID: Int32?
    private(set) var progress: [UUID: WordProgress] = [:]
    private(set) var receipts: [StudyReceipt] = []
    private(set) var round: StudyRound?
    private var pausedRounds: [String: StudyRound]?
    var reviewSpelling: Bool?
    var newWordStyle: NewWordStyle?
    private var learningDistractors: DistractorStyle?
    private var reviewDistractors: DistractorStyle?
    private var lastDistractors: [StudyChoice]?
    private var recentByBook: [Int32: [StudyChoice]]?
    private var learningCoverage: OptionCoverage?
    private var reviewCoverage: OptionCoverage?

    func recentDistractors(bookID: Int32?) -> [StudyChoice] {
        if let history = recentByBook?[bookID ?? 0] { return history }
        // Version 0.17.0 stored only the previous question.
        return receipts.last?.bookID == bookID ? lastDistractors ?? [] : []
    }

    func distractorStyle(for mode: StudyMode) -> DistractorStyle {
        (mode == .review ? reviewDistractors : learningDistractors) ?? .confusable
    }

    mutating func setDistractorStyle(_ style: DistractorStyle, for mode: StudyMode) {
        if mode == .learning { learningDistractors = style }
        if mode == .review { reviewDistractors = style }
    }

    func optionCoverage(for mode: StudyMode, bookID: Int32) -> OptionCoverage? {
        let last = mode == .review ? reviewCoverage : learningCoverage
        return last?.bookID == bookID ? last : nil
    }
    var adaptiveOptions: Bool?
    var automaticVoice: Bool?
    var manualVoice: Bool?
    var playsAutomatically: Bool { autoPronounce && (automaticVoice ?? true) }
    var allowsReplay: Bool { autoPronounce && (manualVoice ?? true) }
    var hasPracticeVoice: Bool { playsAutomatically || allowsReplay }
    private var learningPictures: Bool?
    private var pronunciation: Bool?
    var showLearningPictures: Bool {
        get { learningPictures ?? (newWordStyle != .context) }
        set { learningPictures = newValue }
    }
    var autoPronounce: Bool {
        get { pronunciation ?? true }
        set { pronunciation = newValue }
    }
    private var wordIdentityVersion: Int?
    private var formerWordIDs: [UUID: UUID]?
    private var oldCards: [UUID: VocabularyWord]?
    private var roundCards: [UUID: [VocabularyWord]]?
    private var missingCards: [UUID: BookTopic]?

    init(words: [VocabularyWord]) {
        self.words = words
        wordIdentityVersion = 1
    }

    /// Only an in-progress round changes during an ordinary answer or turn.
    /// Synthesized Codable omits the nil round from this immutable base.
    func excludingCurrentRound() -> Self {
        var copy = self
        copy.round = nil
        return copy
    }

    func word(withID id: UUID, in roundID: UUID? = nil) -> VocabularyWord? {
        if let roundID, let pinned = roundCards?[roundID]?.first(where: { $0.id == id }) { return pinned }
        if let old = oldCards?[id] { return old }
        if let word = _words.word(id) { return word }
        guard let primary = formerWordIDs?[id], let card = _words.word(primary),
              let item = card.bookTopic else { return nil }
        return card.identified(as: id, for: item)
    }

    private static let intervals = [1, 2, 4, 7, 14, 30, 60]
    static let groupSize = 10

    func activeRound(_ mode: StudyMode) -> StudyRound? {
        if round?.mode == mode { return round }
        return pausedRounds?.values.first { $0.mode == mode }
    }

    func activeLocalRound(_ mode: StudyMode) -> StudyRound? {
        if let round, round.mode == mode, round.topics == nil { return round }
        return pausedRounds?.values.first { $0.mode == mode && $0.topics == nil }
    }

    func activeRound(for group: AccountStudyGroup) -> StudyRound? {
        func matches(_ candidate: StudyRound) -> Bool {
            candidate.mode == group.mode && candidate.bookID == group.bookID
                && candidate.studyDay == group.studyDay && candidate.topics == group.topics
                && candidate.nativeRound?.id == group.nativeRound?.id
        }
        if let round, matches(round) { return round }
        return pausedRounds?.values.first(where: matches)
    }

    private mutating func activate(_ session: StudyRound) -> UUID {
        _words.prepare()
        if round?.id == session.id { return session.id }
        func slot(_ item: StudyRound) -> String {
            if let bookID = item.bookID, item.topics != nil { return "book-\(bookID)-\(item.mode.rawValue)" }
            return item.mode.rawValue
        }
        // Reindex old mode-only slots and keep the other book or local round available.
        var paused: [String: StudyRound] = [:]
        for entry in pausedRounds ?? [:] { paused[slot(entry.value)] = entry.value }
        if let round { paused[slot(round)] = round }
        paused.removeValue(forKey: slot(session))
        pausedRounds = paused
        round = session
        return session.id
    }

    mutating func resume(group: AccountStudyGroup) -> UUID? {
        guard let saved = activeRound(for: group) else { return nil }
        return activate(saved)
    }

    func groups(_ mode: StudyMode, on day: Date, calendar: Calendar = .current) -> (done: Int, total: Int) {
        let done = sessions(on: day, calendar: calendar).filter { $0.mode == mode && $0.topics == nil }.count
        let availableWords = available(mode, now: day, calendar: calendar)
        let activeIDs = Set(activeLocalRound(mode)?.wordIDs ?? [])
        let other = availableWords.filter { !activeIDs.contains($0.id) }.count
        let remaining = (activeIDs.isEmpty ? 0 : 1) + (other + Self.groupSize - 1) / Self.groupSize
        return (done, done + remaining)
    }

    func sessions(on day: Date, calendar: Calendar = .current) -> [StudyReceipt] {
        receipts.filter { calendar.isDate($0.date, inSameDayAs: day) }
    }

    func count(_ mode: StudyMode, on day: Date, calendar: Calendar = .current) -> Int {
        sessions(on: day, calendar: calendar).reduce(0) { total, receipt in
            total + (receipt.mode == mode && receipt.topics == nil ? receipt.wordCount : 0)
        }
    }

    func available(_ mode: StudyMode, now: Date, calendar: Calendar = .current) -> [VocabularyWord] {
        switch mode {
        case .learning:
            let remaining = max(0, dailyGoal - count(.learning, on: now, calendar: calendar))
            return Array(words.lazy.filter { progress[$0.id] == nil }.prefix(remaining))
        case .review:
            return words.filter { word in
                guard let record = progress[word.id] else { return false }
                return record.due <= now
            }.sorted { left, right in
                let leftDue = progress[left.id]?.due ?? now
                let rightDue = progress[right.id]?.due ?? now
                if leftDue == rightDue { return left.text < right.text }
                return leftDue < rightDue
            }
        case .spelling:
            let studied = words.filter { progress[$0.id] != nil }
            return studied.isEmpty ? words : studied
        }
    }

    mutating func start(_ mode: StudyMode, now: Date, calendar: Calendar = .current,
                        optionHistory: StudyInsights? = nil) -> UUID? {
        if let saved = activeLocalRound(mode) { return activate(saved) }
        let batch = Array(available(mode, now: now, calendar: calendar).prefix(Self.groupSize))
        guard !batch.isEmpty else { return nil }
        let session = StudyRound(mode: mode, words: batch, library: words, reviewSpelling: reviewSpelling == true,
                                 newWordStyle: newWordStyle ?? .context, distractorStyle: distractorStyle(for: mode),
                                 previousDistractors: recentDistractors(bookID: nil),
                                 optionHistory: adaptiveOptions == false ? nil : optionHistory)
        return activate(session)
    }

    mutating func start(group: AccountStudyGroup, selectedWords: [VocabularyWord],
                        optionPool: StudyOptionPool = .init(), optionHistory: StudyInsights? = nil) -> UUID? {
        if let native = group.nativeRound {
            guard native.bookID == group.bookID, native.day == group.studyDay,
                  native.mode == group.mode, native.topics == group.topics else { return nil }
        }
        if let id = resume(group: group) { return id }
        guard !group.topics.isEmpty, selectedWords.count == group.topics.count,
              Set(group.topics).count == group.topics.count,
              zip(selectedWords, group.topics).allSatisfy({ word, topic in
                  word.topicID == topic || (word.topicID == nil && sourceBookID == group.bookID)
              }) else { return nil }
        let cards = register(selectedWords, bookID: group.bookID, topics: group.topics)
        let library = words.filter { $0.bookID == group.bookID }
        let coverage = OptionCoverage(bookID: group.bookID,
                                      withSimilar: group.topics.filter { optionPool.similar[$0]?.isEmpty == false }.count,
                                      total: group.topics.count)
        if group.mode == .learning { learningCoverage = coverage }
        if group.mode == .review { reviewCoverage = coverage }
        let session = StudyRound(mode: group.mode, words: cards, library: library,
                                  reviewSpelling: reviewSpelling == true,
                                  topics: group.topics, bookID: group.bookID, studyDay: group.studyDay,
                                  nativeRound: group.nativeRound, newWordStyle: newWordStyle ?? .context,
                                  distractorStyle: distractorStyle(for: group.mode), optionPool: optionPool,
                                  previousDistractors: recentDistractors(bookID: group.bookID),
                                  optionHistory: adaptiveOptions == false ? nil : optionHistory)
        sourceBookID = group.bookID
        return activate(session)
    }

    mutating func answer(_ response: String, roundID: UUID, elapsedMilliseconds: Int = 0, usedHint: Bool = false) {
        guard round?.id == roundID,
              let wordID = round?.current?.wordID,
              let word = self.word(withID: wordID, in: roundID) else { return }
        let cue = round?.current?.instruction(for: word, picturesOn: showLearningPictures, voiceOn: hasPracticeVoice)
        round?.answer(response, word: word, elapsedMilliseconds: elapsedMilliseconds, usedHint: usedHint, cue: cue)
    }

    mutating func pauseAnswer(roundID: UUID, promptID: UUID, elapsedMilliseconds: Int, usedHint: Bool,
                              draft: AnswerDraft? = nil) {
        guard round?.id == roundID else { return }
        round?.pauseAnswer(promptID: promptID, elapsedMilliseconds: elapsedMilliseconds, usedHint: usedHint, draft: draft)
    }

    @discardableResult
    mutating func advance(roundID: UUID, now: Date, calendar: Calendar = .current) -> StudyReceipt? {
        guard var session = round, session.id == roundID else { return nil }
        session.advance()
        guard session.isFinished else {
            round = session
            return nil
        }

        if session.mode != .spelling {
            for wordID in session.wordIDs {
                let progressID = formerWordIDs?[wordID] ?? wordID
                let old = progress[progressID]
                let missed = session.missedWords.contains(wordID)
                let level: Int
                if missed {
                    level = max(0, (old?.level ?? 0) - 1)
                } else {
                    level = min(Self.intervals.count - 1, (old?.level ?? -1) + 1)
                }

                let interval = missed ? 1 : Self.intervals[level]
                let startToday = calendar.startOfDay(for: now)
                let due = calendar.date(byAdding: .day, value: interval, to: startToday) ?? now
                progress[progressID] = WordProgress(level: level, lastStudied: now, due: due)
            }
        }

        let receipt = StudyReceipt(
            id: session.id, mode: session.mode, date: now, wordCount: session.wordIDs.count,
            attempts: session.attempts, correctAnswers: session.correctAnswers, missedWords: session.missedWords.count,
            wordIDs: session.wordIDs, missedWordIDs: session.wordIDs.filter { session.missedWords.contains($0) },
            topics: session.topics, bookID: session.bookID, studyDay: session.studyDay,
            nativeRound: session.nativeRound, answers: session.answers, combo: session.combo, maxCombo: session.maxCombo
        )
        let shown = session.prompts.flatMap(\.distractors)
        if !shown.isEmpty {
            let previous = recentDistractors(bookID: session.bookID)
            if recentByBook == nil { recentByBook = [:] }
            recentByBook?[session.bookID ?? 0] = Array((previous + shown).suffix(OptionHistory.carryCount))
            lastDistractors = nil
        }
        receipts.append(receipt)
        round = nil
        return receipt
    }

    mutating func markSynced(_ id: UUID, synced: Bool) {
        guard let index = receipts.firstIndex(where: { $0.id == id }) else { return }
        receipts[index].synced = synced
    }

    var pendingSync: [StudyReceipt] {
        receipts.filter { $0.topics != nil && $0.synced != true }
    }

    mutating func replaceWords(_ incoming: [VocabularyWord], bookID: Int32?) {
        sourceBookID = bookID
        let tagged = incoming.filter { $0.topicID != nil }
        var official: [Int32: VocabularyWord] = [:]
        if let bookID {
            for card in register(tagged, bookID: bookID, topics: tagged.compactMap(\.topicID)) {
                if let topic = card.topicID { official[topic] = card }
            }
        }
        var local: [String: VocabularyWord] = [:]
        for word in words where word.bookID == nil { local[word.key] = word }
        let updated = incoming.map { word in
            if let topic = word.topicID, let card = official[topic] { return card }
            guard let old = local[word.key] else { return word }
            return VocabularyWord(id: old.id, text: word.text, meaning: word.meaning,
                                  example: word.example ?? old.example,
                                  topicID: word.topicID ?? old.topicID)
        }
        var seen = Set<UUID>()
        let catalog = updated.filter { seen.insert($0.id).inserted }
        var removed: [UUID: VocabularyWord] = [:]
        for word in words where !seen.contains(word.id) {
            removed[word.id] = word
            if let item = word.bookTopic {
                if missingCards == nil { missingCards = [:] }
                missingCards?[word.id] = item
            }
        }
        preservePreviousCards(removed)
        words = catalog
        round = nil
        pausedRounds = nil
    }

    mutating func add(_ incoming: [VocabularyWord]) -> ImportReport {
        var existing = Set(words.map { $0.key })
        let unique = incoming.filter { existing.insert($0.key).inserted }
        if !unique.isEmpty {
            words.append(contentsOf: unique)
            if round != nil { _words.prepare() }
        }
        return ImportReport(added: unique.count, skipped: incoming.count - unique.count)
    }
}

struct ImportReport: Sendable {
    let added: Int
    let skipped: Int
}

extension StudyState {
    /// Older account rounds fetched a fresh UUID for every appearance of a topic.
    /// Only a saved book and its ordered topic/word pairs establish the old card's identity.
    mutating func restoreWordIdentities() {
        defer { if round != nil { _words.prepare() } }
        guard wordIdentityVersion == nil else { return }
        var witnessed: [UUID: BookTopic] = [:]
        var ambiguous = Set<UUID>()
        func witness(_ book: Int32?, _ topics: [Int32]?, _ ids: [UUID]?) {
            guard let book, let topics, let ids, topics.count == ids.count else { return }
            for (id, topic) in zip(ids, topics) {
                let item = BookTopic(book: book, topic: topic)
                if let known = witnessed[id], known != item { ambiguous.insert(id) }
                witnessed[id] = item
            }
        }
        for receipt in receipts { witness(receipt.bookID, receipt.topics, receipt.wordIDs) }
        if let round { witness(round.bookID, round.topics, round.wordIDs) }
        for (_, paused) in pausedRounds ?? [:] { witness(paused.bookID, paused.topics, paused.wordIDs) }

        var canonical: [BookTopic: UUID] = [:]
        var catalog: [VocabularyWord] = []
        var aliases: [UUID: UUID] = [:]
        var originals: [UUID: VocabularyWord] = [:]
        for word in words {
            guard let item = word.bookTopic ?? witnessed[word.id], !ambiguous.contains(word.id),
                  word.topicID == nil || word.topicID == item.topic else {
                catalog.append(word)
                continue
            }
            let card = word.identified(as: word.id, for: item)
            if let id = canonical[item], id != card.id {
                aliases[card.id] = id
                originals[card.id] = card
            } else {
                canonical[item] = card.id
                catalog.append(card)
            }
        }
        // An older library replacement could also have removed a completed word's card.
        // Its receipt still proves which progress record it belongs to.
        let knownIDs = Set(words.map(\.id))
        var missing: [UUID: BookTopic] = [:]
        for id in witnessed.keys.sorted(by: { $0.uuidString < $1.uuidString }) where !knownIDs.contains(id) {
            guard let item = witnessed[id], !ambiguous.contains(id) else { continue }
            if let primary = canonical[item] {
                aliases[id] = primary
            } else {
                canonical[item] = id
                missing[id] = item
            }
        }
        for (id, primary) in aliases {
            guard let previous = progress.removeValue(forKey: id) else { continue }
            if let existing = progress[primary], existing.lastStudied >= previous.lastStudied { continue }
            progress[primary] = previous
        }
        words = catalog
        formerWordIDs = aliases.isEmpty ? nil : aliases
        oldCards = originals.isEmpty ? nil : originals
        missingCards = missing.isEmpty ? nil : missing
        wordIdentityVersion = 1
    }

    private mutating func register(_ incoming: [VocabularyWord], bookID: Int32, topics: [Int32]) -> [VocabularyWord] {
        var byTopic: [BookTopic: Int] = [:]
        var byID: [UUID: Int] = [:]
        for (index, word) in words.enumerated() {
            if let item = word.bookTopic { byTopic[item] = index }
            byID[word.id] = index
        }
        var replaced: [UUID: VocabularyWord] = [:]
        var cards: [VocabularyWord] = []
        for (source, topic) in zip(incoming, topics) {
            let item = BookTopic(book: bookID, topic: topic)
            // The legacy import path may hand us the actual unscoped local card.
            let unscoped = byID[source.id].flatMap { words[$0].bookID == nil ? $0 : nil }
            if let index = byTopic[item] ?? unscoped {
                let old = words[index]
                let card = source.identified(as: old.id, for: item)
                if card != old { replaced[old.id] = old }
                words[index] = card
                byTopic[item] = index
                cards.append(card)
            } else {
                let unused = byID[source.id] == nil && formerWordIDs?[source.id] == nil && missingCards?[source.id] == nil
                let previous = missingCards?.first(where: { $0.value == item })?.key
                let id = previous ?? (unused ? source.id : UUID())
                if let previous { missingCards?.removeValue(forKey: previous) }
                let card = source.identified(as: id, for: item)
                byID[id] = words.count
                byTopic[item] = words.count
                words.append(card)
                cards.append(card)
            }
        }
        preservePreviousCards(replaced)
        return cards
    }

    /// Keep the definition used by a saved question and by the receipt for that session.
    private mutating func preservePreviousCards(_ previous: [UUID: VocabularyWord]) {
        guard !previous.isEmpty else { return }
        var saved = roundCards ?? [:]
        func preserve(_ session: UUID, ids: [UUID]) {
            let existing = Set((saved[session] ?? []).map(\.id))
            let changed = ids.compactMap { existing.contains($0) ? nil : previous[$0] }
            if !changed.isEmpty { saved[session, default: []].append(contentsOf: changed) }
        }
        if let round { preserve(round.id, ids: round.wordIDs) }
        for (_, paused) in pausedRounds ?? [:] { preserve(paused.id, ids: paused.wordIDs) }
        for receipt in receipts { preserve(receipt.id, ids: receipt.wordIDs ?? []) }
        roundCards = saved.isEmpty ? nil : saved
    }
}
