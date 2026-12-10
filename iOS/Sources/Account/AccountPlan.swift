import Foundation

struct PlanGroups: Equatable, Sendable {
    let done: Int
    let total: Int
}

struct AccountBook: Sendable {
    let title: String
    let dailyNew: Int
    let groupSize: Int
    let learning: PlanGroups?
    let review: PlanGroups?
    let studyDay: Date
}

/// One row of get_study_record. A topic is one word in the current word book.
struct AccountTopicRecord: Equatable, Sendable {
    let topic: Int
    let stage: Int
    let removed: Bool
    let interval: Int
    let nextReviewDay: Int
    let lastStudyDay: Int

    init(topic: Int, stage: Int, removed: Bool, interval: Int, nextReviewDay: Int, lastStudyDay: Int) {
        self.topic = topic
        self.stage = stage
        self.removed = removed
        self.interval = interval
        self.nextReviewDay = nextReviewDay
        self.lastStudyDay = lastStudyDay
    }

    init(row: PlanValue) throws {
        topic = try row.field(1).integer
        stage = try row.field(2).integer
        removed = try row.field(3).flag
        interval = try row.field(4).integer
        nextReviewDay = try row.field(5).integer
        lastStudyDay = try row.field(6).integer
    }
}

struct AccountPlan: Sendable {
    let book: AccountBook?
    let readAt: Date
    /// 服务端标识：词书 id、学习记录版本、词书内的 topic 序列与每个 topic 的学习记录。
    var bookId: Int32 = 0
    var recordVersion: Int64 = 0
    var topics: [Int32] = []
    var records: [AccountTopicRecord] = []

    func studyDay(at localTime: Date, calendar: Calendar = .autoupdatingCurrent) -> Date {
        // Advance the server clock by the elapsed time since this snapshot was read.
        let elapsed = max(0, localTime.timeIntervalSince(readAt))
        let serverTime = (book?.studyDay ?? readAt).addingTimeInterval(elapsed)
        return calendar.startOfDay(for: serverTime)
    }

    func studyDayNumber(at localTime: Date, calendar: Calendar = .autoupdatingCurrent) -> Int {
        let parts = calendar.dateComponents([.year, .month, .day], from: studyDay(at: localTime, calendar: calendar))
        return (parts.year ?? 0) * 10_000 + (parts.month ?? 0) * 100 + (parts.day ?? 0)
    }
}

struct AccountPlanReader {
    let read: (PlanQuery) async throws -> PlanValue
    var timeZone: TimeZone = .autoupdatingCurrent

    func load() async throws -> AccountPlan {
        do { return try await snapshot() }
        catch PlanError.changed { return try await snapshot() }
    }

    private func snapshot() async throws -> AccountPlan {
        async let homeRead = read(.home)
        async let plansRead = read(.plans)
        let (home, plans) = try await (homeRead, plansRead)
        let books = try home.field(4).items
        guard let first = books.first else { return AccountPlan(book: nil, readAt: .now) }

        let firstID = try bookID(first.field(1).field(1))
        var sync = try await read(.sync(firstID))
        let currentID = try bookID(sync.field(6))
        if currentID != firstID { sync = try await read(.sync(currentID)) }
        guard try bookID(sync.field(6)) == currentID,
              let entry = try books.first(where: { try bookID($0.field(1).field(1)) == currentID }),
              let plan = try plans.field(3).items.first(where: { try bookID($0.field(1)) == currentID })
        else { throw PlanError.changed }

        async let roadRead = read(.roadmap(currentID))
        async let recordsRead = read(.records(currentID))
        let (road, recordsReply) = try await (roadRead, recordsRead)
        let version = try sync.field(3).integer
        guard version >= 0, try recordsReply.field(4).integer == version else { throw PlanError.changed }
        let info = try entry.field(1)
        let size = try info.field(4).integer
        let dailyNew = try plan.field(4).integer
        let clock = try sync.field(5).integer
        guard (1...Int(Int32.max)).contains(size), dailyNew >= 0, clock > 0, clock < 253_402_300_800_000
        else { throw PlanError.invalidData }
        let serverDate = Date(timeIntervalSince1970: Double(clock) / 1000)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: serverDate)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { throw PlanError.invalidData }

        let roadmap = try road.field(1).items.map { try $0.integer }
        let topicRecords = try recordsReply.field(1).items.map { try AccountTopicRecord(row: $0) }
        let counts = try groups(progress: entry.field(2), records: topicRecords, roadmap: roadmap,
                                today: year * 10_000 + month * 100 + day, size: size)
        let book = AccountBook(title: try info.field(2).text, dailyNew: dailyNew, groupSize: size,
                               learning: counts.learning, review: counts.review, studyDay: serverDate)
        return AccountPlan(book: book, readAt: .now, bookId: currentID,
                           recordVersion: Int64(version),
                           topics: roadmap.compactMap { Int32(exactly: $0) },
                           records: topicRecords)
    }

    private func bookID(_ value: PlanValue) throws -> Int32 {
        guard let id = Int32(exactly: try value.integer), id > 0 else { throw PlanError.invalidData }
        return id
    }

    private func groups(progress: PlanValue, records: [AccountTopicRecord], roadmap: [Int],
                        today: Int, size: Int) throws -> (learning: PlanGroups?, review: PlanGroups?) {
        let onRoad = Set(roadmap)
        var byTopic: [Int: AccountTopicRecord] = [:]
        for record in records { byTopic[record.topic] = record }
        var startedOnRoad = 0
        var masteredOnRoad = 0
        var done = 0
        var allReviewed = 0
        var due = 0
        var hasScheduled = false
        for record in byTopic.values {
            let reviewedToday = record.lastStudyDay == today && record.stage == 50_000
            // Count only topics that belong to the current word book.
            guard record.topic > 0, onRoad.contains(record.topic) else { continue }
            if record.stage != 0 || record.removed { startedOnRoad += 1 }
            if reviewedToday {
                allReviewed += 1
                done += 1
            }
            if record.removed || record.interval >= 100 { masteredOnRoad += 1 }
            if record.lastStudyDay != today && !record.removed {
                if record.stage != 0 { hasScheduled = true }
                if record.interval < 100, record.nextReviewDay <= today { due += 1 }
            }
        }
        func rounded(_ words: Int) -> Int { (words + size - 1) / size }
        let remaining = roadmap.count - startedOnRoad
        let active = try progress.field(4).items.contains { try $0.field(5).integer == 1 }
        let completed = try progress.field(2).integer
        let target = try progress.field(1).integer
        guard (0...Int(Int32.max)).contains(completed), (0...Int(Int32.max)).contains(target) else {
            throw PlanError.invalidData
        }
        let learning = remaining > 0 || active
            ? PlanGroups(done: completed, total: min(target, completed + rounded(remaining))) : nil
        let showReview = masteredOnRoad < onRoad.count && hasScheduled && allReviewed + due > 0
        let review = showReview ? PlanGroups(done: rounded(done), total: rounded(allReviewed + due)) : nil
        return (learning, review)
    }
}
