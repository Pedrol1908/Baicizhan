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
        guard isCurrent(at: time),
              let round = publishedRounds.first(where: { $0.mode == mode && $0.bookID == bookId }) else { return nil }
        return AccountStudyGroup(mode: mode, topics: round.topics, bookID: bookId,
                                 studyDay: round.day, nativeRound: round)
    }

    /// The next unstudied new-word group in roadmap order. dailyNew counts words per day,
    /// so words already learned today reduce the remaining quota.
    func nextLearningGroup(at localTime: Date) -> AccountStudyGroup? {
        if let published = publishedGroup(.learning, at: localTime) { return published }
        guard let book, bookId > 0, book.groupSize > 0, isCurrent(at: localTime),
              let learning = book.learning, learning.done < learning.total else { return nil }
        let today = studyDayNumber(at: localTime)
        let available = selection
        let count = min(book.groupSize, available.remainingNew(dailyNew: book.dailyNew, completed: learning.done, size: book.groupSize))
        guard count > 0 else { return nil }
        return AccountStudyGroup(mode: .learning, topics: Array(available.unstarted.prefix(count)),
                                 bookID: bookId, studyDay: Int32(today))
    }

    /// Review older due dates first, retaining roadmap order within a date.
    func nextReviewGroup(at localTime: Date) -> AccountStudyGroup? {
        if let published = publishedGroup(.review, at: localTime) { return published }
        guard let book, bookId != 0, book.groupSize > 0, book.review != nil,
              isCurrent(at: localTime) else { return nil }
        let today = studyDayNumber(at: localTime)
        // Starting an ordinary server round accepts only due words. Future dates are for browsing.
        guard !selection.due.isEmpty else { return nil }
        return AccountStudyGroup(mode: .review, topics: Array(selection.due.prefix(book.groupSize)),
                                 bookID: bookId, studyDay: Int32(today))
    }

    /// Optional read-only recall after today's review. Keep it separate from native
    /// round creation. A short due group is never padded with these candidates.
    func extraRecallTopics(at time: Date) -> [Int32] {
        guard let book, book.groupSize > 0, bookId > 0, isCurrent(at: time),
              let progress = book.review, progress.total > 0, progress.done >= progress.total,
              selection.reviewedToday > 0, selection.due.isEmpty,
              !publishedRounds.contains(where: { $0.bookID == bookId && $0.mode == .review }) else { return [] }
        let early = Array(selection.future.prefix(book.groupSize))
        return early + Array(selection.mastered.prefix(book.groupSize - early.count))
    }

    func nextGroup(_ mode: StudyMode, at localTime: Date) -> AccountStudyGroup? {
        switch mode {
        case .learning: return nextLearningGroup(at: localTime)
        case .review: return nextReviewGroup(at: localTime)
        case .spelling: return nil
        }
    }

    /// Display both counters from one post-settlement snapshot. A pending group,
    /// a prior read, or another day or book must not be presented as this result.
    func refreshedBook(after receipt: StudyReceipt, at time: Date) -> AccountBook? {
        guard receipt.synced == true, let round = receipt.nativeRound, bookId > 0,
              receipt.bookID == bookId, round.bookID == bookId, receipt.mode == round.mode,
              receipt.studyDay == round.day, Int(round.day) == selection.today,
              receipt.topics == round.topics, isCurrent(at: time), readAt >= receipt.date,
              !publishedRounds.contains(where: { $0.id == round.id && $0.mode == round.mode })
        else { return nil }
        return book
    }

    /// Only offer review after the last new group has been acknowledged. A pending
    /// receipt or a still-published group must never silently skip forward.
    func continuation(after receipt: StudyReceipt, at time: Date) -> StudyMode? {
        guard receipt.synced == true, receipt.bookID == bookId, receipt.topics != nil,
              receipt.nativeRound != nil, isCurrent(at: time) else { return nil }
        if let sameMode = nextGroup(receipt.mode, at: time) {
            return receipt.blocksOpening(sameMode) ? nil : receipt.mode
        }
        guard receipt.mode == .learning, nextReviewGroup(at: time) != nil else { return nil }
        return .review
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
