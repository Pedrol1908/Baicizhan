import Foundation

/// A group of Baicizhan topics that should become one study/review round.
struct AccountStudyGroup: Identifiable, Equatable, Sendable {
    let id: UUID
    let mode: StudyMode
    let topics: [Int32]
    let bookID: Int32
    let studyDay: Int32
    let nativeRound: NativeRound?

    init(id: UUID = UUID(), mode: StudyMode, topics: [Int32], bookID: Int32, studyDay: Int32,
         nativeRound: NativeRound? = nil) {
        self.id = id
        self.mode = mode
        self.topics = topics
        self.bookID = bookID
        self.studyDay = studyDay
        self.nativeRound = nativeRound
    }
}

extension StudyReceipt {
    func blocksOpening(_ group: AccountStudyGroup) -> Bool {
        guard mode == group.mode, bookID == group.bookID, studyDay == group.studyDay,
              let completed = nativeRound else { return false }
        if let published = group.nativeRound { return completed.id == published.id }
        return synced != true
    }
}

extension AccountPlan {
    private func publishedGroup(_ mode: StudyMode, at time: Date) -> AccountStudyGroup? {
        guard studyDay(at: time) == studyDay(at: readAt),
              let round = publishedRounds.first(where: { $0.mode == mode && $0.bookID == bookId }) else { return nil }
        return AccountStudyGroup(mode: mode, topics: round.topics, bookID: bookId,
                                 studyDay: round.day, nativeRound: round)
    }

    /// The next unstudied new-word group in roadmap order. dailyNew counts words per day,
    /// so words already learned today reduce the remaining quota.
    func nextLearningGroup(at localTime: Date) -> AccountStudyGroup? {
        if let published = publishedGroup(.learning, at: localTime) { return published }
        guard let book, bookId != 0, studyDay(at: localTime) == studyDay(at: readAt),
              let learning = book.learning, learning.done < learning.total else { return nil }
        let today = studyDayNumber(at: localTime)
        let available = DayTopics(roadmap: topics, records: records, today: today)
        let count = min(book.groupSize, available.remainingNew(dailyNew: book.dailyNew, completed: learning.done, size: book.groupSize))
        guard count > 0 else { return nil }
        return AccountStudyGroup(mode: .learning, topics: Array(available.unstarted.prefix(count)),
                                 bookID: bookId, studyDay: Int32(today))
    }

    /// Review older due dates first, retaining roadmap order within a date.
    func nextReviewGroup(at localTime: Date) -> AccountStudyGroup? {
        if let published = publishedGroup(.review, at: localTime) { return published }
        guard let book, bookId != 0, book.groupSize > 0, book.review != nil,
              studyDay(at: localTime) == studyDay(at: readAt) else { return nil }
        let today = studyDayNumber(at: localTime)
        let dayTopics = DayTopics(roadmap: topics, records: records, today: today)
        // 官方 d0.c 的三段式：有到期词就只用到期词；没有到期词才用未来候选，不足一组再补长间隔词。
        var ordered = dayTopics.due
        if ordered.isEmpty {
            ordered = dayTopics.future
            if ordered.count < book.groupSize {
                ordered += dayTopics.mastered.prefix(book.groupSize - ordered.count)
            }
        }
        guard !ordered.isEmpty else { return nil }
        return AccountStudyGroup(mode: .review, topics: Array(ordered.prefix(book.groupSize)),
                                 bookID: bookId, studyDay: Int32(today))
    }

    func nextGroup(_ mode: StudyMode, at localTime: Date) -> AccountStudyGroup? {
        switch mode {
        case .learning: return nextLearningGroup(at: localTime)
        case .review: return nextReviewGroup(at: localTime)
        case .spelling: return nil
        }
    }

    /// Words belonging to the given topics. A word imported with a topic id matches exactly;
    /// otherwise the topic's position in the roadmap maps to the same position in the local library.
    func words(for topics: [Int32], in library: [VocabularyWord]) -> [VocabularyWord] {
        var exact: [Int32: VocabularyWord] = [:]
        for word in library {
            if let topicID = word.topicID { exact[topicID] = word }
        }
        if !exact.isEmpty {
            return topics.compactMap { exact[$0] }
        }
        return topics.compactMap { topic in
            guard let index = self.topics.firstIndex(of: topic), index < library.count else { return nil }
            return library[index]
        }
    }
}
