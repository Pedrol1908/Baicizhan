import Foundation

/// A group of Baicizhan topics that should become one study/review round.
struct AccountStudyGroup: Identifiable, Equatable, Sendable {
    let id: UUID
    let mode: StudyMode
    let topics: [Int32]
    let bookID: Int32
    let studyDay: Int32

    init(id: UUID = UUID(), mode: StudyMode, topics: [Int32], bookID: Int32, studyDay: Int32) {
        self.id = id
        self.mode = mode
        self.topics = topics
        self.bookID = bookID
        self.studyDay = studyDay
    }
}

extension AccountPlan {
    /// The next unstudied new-word group in roadmap order. dailyNew counts words per day,
    /// so words already learned today reduce the remaining quota.
    func nextLearningGroup(at localTime: Date) -> AccountStudyGroup? {
        guard let book, bookId != 0,
              let learning = book.learning, learning.done < learning.total else { return nil }
        let today = studyDayNumber(at: localTime)
        let started = Set(records.filter { $0.stage != 0 || $0.removed || $0.lastStudyDay != 0 }.map { $0.topic })
        let available = topics.filter { !started.contains(Int($0)) }
        guard !available.isEmpty else { return nil }
        let count = min(book.groupSize, available.count)
        guard count > 0 else { return nil }
        return AccountStudyGroup(mode: .learning, topics: Array(available.prefix(count)),
                                 bookID: bookId, studyDay: Int32(today))
    }

    /// The next due-review group in roadmap order, excluding topics already studied today.
    func nextReviewGroup(at localTime: Date) -> AccountStudyGroup? {
        guard let book, bookId != 0,
              let review = book.review, review.done < review.total else { return nil }
        let today = studyDayNumber(at: localTime)
        let dueTopics = Set(records.filter {
            !$0.removed && $0.stage != 0 && $0.interval < 100
                && $0.nextReviewDay <= today && $0.lastStudyDay != today
        }.map { $0.topic })
        let ordered = topics.filter { dueTopics.contains(Int($0)) }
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
