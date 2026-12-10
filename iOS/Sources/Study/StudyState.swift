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

struct StudyState: Codable, Sendable {
    var words: [VocabularyWord]
    var dailyGoal = 10
    /// The official word-book id when words came from the online catalog.
    var sourceBookID: Int32?
    private(set) var progress: [UUID: WordProgress] = [:]
    private(set) var receipts: [StudyReceipt] = []
    private(set) var round: StudyRound?
    private var pausedRounds: [String: StudyRound]?
    var reviewSpelling: Bool?
    var newWordStyle: NewWordStyle?

    init(words: [VocabularyWord]) {
        self.words = words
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

    mutating func start(_ mode: StudyMode, now: Date, calendar: Calendar = .current) -> UUID? {
        if let saved = activeLocalRound(mode) { return activate(saved) }
        let batch = Array(available(mode, now: now, calendar: calendar).prefix(Self.groupSize))
        guard !batch.isEmpty else { return nil }
        let session = StudyRound(mode: mode, words: batch, library: words, reviewSpelling: reviewSpelling == true,
                                 newWordStyle: newWordStyle ?? .context)
        return activate(session)
    }

    mutating func start(group: AccountStudyGroup, selectedWords: [VocabularyWord]) -> UUID? {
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
        let known = Set(words.map(\.id))
        words.append(contentsOf: selectedWords.filter { !known.contains($0.id) })
        let session = StudyRound(mode: group.mode, words: selectedWords, library: selectedWords,
                                  reviewSpelling: reviewSpelling == true,
                                  topics: group.topics, bookID: group.bookID, studyDay: group.studyDay,
                                  nativeRound: group.nativeRound, newWordStyle: newWordStyle ?? .context)
        sourceBookID = group.bookID
        return activate(session)
    }

    mutating func answer(_ response: String, roundID: UUID, elapsedMilliseconds: Int = 0, usedHint: Bool = false) {
        guard round?.id == roundID,
              let wordID = round?.current?.wordID,
              let word = words.first(where: { $0.id == wordID }) else { return }
        round?.answer(response, word: word, elapsedMilliseconds: elapsedMilliseconds, usedHint: usedHint)
    }

    mutating func pauseAnswer(roundID: UUID, promptID: UUID, elapsedMilliseconds: Int, usedHint: Bool) {
        guard round?.id == roundID else { return }
        round?.pauseAnswer(promptID: promptID, elapsedMilliseconds: elapsedMilliseconds, usedHint: usedHint)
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
                let old = progress[wordID]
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
                progress[wordID] = WordProgress(level: level, lastStudied: now, due: due)
            }
        }

        let receipt = StudyReceipt(
            id: session.id, mode: session.mode, date: now, wordCount: session.wordIDs.count,
            attempts: session.attempts, correctAnswers: session.correctAnswers, missedWords: session.missedWords.count,
            wordIDs: session.wordIDs, topics: session.topics, bookID: session.bookID, studyDay: session.studyDay,
            nativeRound: session.nativeRound, answers: session.answers, combo: session.combo, maxCombo: session.maxCombo
        )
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
        var existing: [String: VocabularyWord] = [:]
        for word in words { existing[word.key] = word }
        words = incoming.map { word in
            guard let old = existing[word.key] else { return word }
            return VocabularyWord(id: old.id, text: word.text, meaning: word.meaning,
                                  example: word.example ?? old.example,
                                  topicID: word.topicID ?? old.topicID)
        }
        round = nil
        pausedRounds = nil
    }

    mutating func add(_ incoming: [VocabularyWord]) -> ImportReport {
        var existing = Set(words.map { $0.key })
        let unique = incoming.filter { existing.insert($0.key).inserted }
        words.append(contentsOf: unique)
        return ImportReport(added: unique.count, skipped: incoming.count - unique.count)
    }
}

struct ImportReport: Sendable {
    let added: Int
    let skipped: Int
}
