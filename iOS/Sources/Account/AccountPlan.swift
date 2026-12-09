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

struct AccountPlan: Sendable {
    let book: AccountBook?
    let readAt: Date
    /// 写入测试需要的服务端标识：词书 id、学习记录版本、词书内的 topic 序列。
    var bookId: Int32 = 0
    var recordVersion: Int64 = 0
    var topics: [Int32] = []

    func studyDay(at localTime: Date, calendar: Calendar = .autoupdatingCurrent) -> Date {
        // Advance the server clock by the elapsed time since this snapshot was read.
        let elapsed = max(0, localTime.timeIntervalSince(readAt))
        let serverTime = (book?.studyDay ?? readAt).addingTimeInterval(elapsed)
        return calendar.startOfDay(for: serverTime)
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
        let (road, records) = try await (roadRead, recordsRead)
        let version = try sync.field(3).integer
        guard version >= 0, try records.field(4).integer == version else { throw PlanError.changed }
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
        let rows = try records.field(1).items
        let counts = try groups(progress: entry.field(2), rows: rows, roadmap: roadmap,
                                today: year * 10_000 + month * 100 + day, size: size)
        let book = AccountBook(title: try info.field(2).text, dailyNew: dailyNew, groupSize: size,
                               learning: counts.learning, review: counts.review, studyDay: serverDate)
        return AccountPlan(book: book, readAt: .now, bookId: currentID,
                           recordVersion: Int64(version),
                           topics: roadmap.compactMap { Int32(exactly: $0) })
    }

    private func bookID(_ value: PlanValue) throws -> Int32 {
        guard let id = Int32(exactly: try value.integer), id > 0 else { throw PlanError.invalidData }
        return id
    }

    private func groups(progress: PlanValue, rows: [PlanValue], roadmap: [Int], today: Int, size: Int)
        throws -> (learning: PlanGroups?, review: PlanGroups?) {
        let onRoad = Set(roadmap)
        var byTopic: [Int: PlanValue] = [:]
        for row in rows { byTopic[try row.field(1).integer] = row }

        var startedOnRoad = 0
        var masteredOnRoad = 0
        var done = 0
        var allReviewed = 0
        var due = 0
        var hasScheduled = false
        for (topic, row) in byTopic {
            let stage = try row.field(2).integer
            let removed = try row.field(3).flag
            let studiedToday = try row.field(6).integer == today
            let reviewedToday = studiedToday && stage == 50_000
            if reviewedToday { allReviewed += 1 }
            guard topic > 0, onRoad.contains(topic) else { continue }
            if stage != 0 || removed { startedOnRoad += 1 }
            if reviewedToday { done += 1 }
            let interval = try row.field(4).integer
            if removed || interval >= 100 { masteredOnRoad += 1 }
            if !studiedToday && !removed {
                if stage != 0 { hasScheduled = true }
                if interval < 100, try row.field(5).integer <= today { due += 1 }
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
