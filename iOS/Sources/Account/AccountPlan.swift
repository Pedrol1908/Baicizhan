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
    private(set) var attempts: Int?
    private(set) var correct: Int?
    private(set) var reviews: Int?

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
        correct = row.optionalField(8)?.int32Value.flatMap { $0 >= 0 ? Int($0) : nil }
        attempts = row.optionalField(9)?.int32Value.flatMap { $0 >= 0 ? Int($0) : nil }
        reviews = row.optionalField(11)?.int32Value.flatMap { $0 >= 0 ? Int($0) : nil }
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
    var studyTimeZone: TimeZone = .autoupdatingCurrent
    var publishedRounds: [NativeRound] = []

    private var studyCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = studyTimeZone
        return calendar
    }

    func studyDay(at localTime: Date, calendar: Calendar? = nil) -> Date {
        // Advance the server clock by the elapsed time since this snapshot was read.
        let elapsed = max(0, localTime.timeIntervalSince(readAt))
        let serverTime = (book?.studyDay ?? readAt).addingTimeInterval(elapsed)
        return (calendar ?? studyCalendar).startOfDay(for: serverTime)
    }

    func studyDayNumber(at localTime: Date, calendar: Calendar? = nil) -> Int {
        let calendar = calendar ?? studyCalendar
        let parts = calendar.dateComponents([.year, .month, .day], from: studyDay(at: localTime, calendar: calendar))
        return (parts.year ?? 0) * 10_000 + (parts.month ?? 0) * 100 + (parts.day ?? 0)
    }
}

/// Calendar entries come from the latest official record for each topic in the current roadmap.
struct ReviewCalendar {
    struct Day: Identifiable {
        let id: Int
        let topics: [Int32]

        var label: String { "\(id / 100 % 100)月\(id % 100)日" }
    }

    let today: Day
    let overdueCount: Int
    let upcoming: [Day]

    init(plan: AccountPlan, at time: Date) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = plan.studyTimeZone
        let start = plan.studyDay(at: time)
        let todayID = plan.studyDayNumber(at: time)
        let dates = (1...7).compactMap { offset -> Int? in
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return (parts.year ?? 0) * 10_000 + (parts.month ?? 0) * 100 + (parts.day ?? 0)
        }
        let days = Set(dates)
        let records = Dictionary(plan.records.map { ($0.topic, $0) }, uniquingKeysWith: { _, latest in latest })
        var due: [(topic: Int32, date: Int, order: Int)] = []
        var future: [Int: [Int32]] = [:]
        var seen = Set<Int32>()
        for (order, topic) in plan.topics.enumerated() where topic > 0 && seen.insert(topic).inserted {
            guard let record = records[Int(topic)], !record.removed, record.stage > 0, record.interval < 100 else { continue }
            let date = record.nextReviewDay
            if days.contains(date) {
                future[date, default: []].append(topic)
            } else if date <= todayID && record.lastStudyDay != todayID && Self.validDay(date, calendar: calendar) {
                due.append((topic, date, order))
            }
        }
        today = Day(id: todayID, topics: due.sorted { ($0.date, $0.order) < ($1.date, $1.order) }.map(\.topic))
        overdueCount = due.filter { $0.date < todayID }.count
        upcoming = dates.map { Day(id: $0, topics: future[$0] ?? []) }
    }

    private static func validDay(_ value: Int, calendar: Calendar) -> Bool {
        guard (10_000_000...99_991_231).contains(value) else { return false }
        let parts = DateComponents(year: value / 10_000, month: value / 100 % 100, day: value % 100)
        return parts.isValidDate(in: calendar)
    }
}

/// Derive both the home counts and the next group from the same book and record snapshot.
struct DayTopics {
    var unstarted: [Int32] = []
    var due: [Int32] = []
    var future: [Int32] = []
    var mastered: [Int32] = []
    var reviewedToday = 0
    var newToday = 0

    init(roadmap: [Int32], records: [AccountTopicRecord], today: Int) {
        var byTopic: [Int: AccountTopicRecord] = [:]
        for record in records { byTopic[record.topic] = record }
        var dueRows: [(day: Int, position: Int, topic: Int32)] = []
        var futureRows: [(day: Int, position: Int, topic: Int32)] = []
        var masteredRows: [(day: Int, position: Int, topic: Int32)] = []
        var seen = Set<Int32>()
        for (index, topic) in roadmap.enumerated() where topic > 0 && seen.insert(topic).inserted {
            guard let record = byTopic[Int(topic)] else {
                unstarted.append(topic)
                continue
            }
            if record.lastStudyDay == today && record.stage == 50_000 { reviewedToday += 1 }
            if record.removed { continue }
            if record.stage == 0 {
                unstarted.append(topic)
            } else if record.lastStudyDay == today {
                if (10_000...40_000).contains(record.stage) { newToday += 1 }
            } else if record.interval >= 100 {
                // 长间隔「已掌握」词：官方只在没有到期词时用来补足一组，且当天学过的排除。
                if record.lastStudyDay != today { masteredRows.append((record.nextReviewDay, index, topic)) }
            } else if record.nextReviewDay <= today {
                dueRows.append((record.nextReviewDay, index, topic))
            } else {
                futureRows.append((record.nextReviewDay, index, topic))
            }
        }
        due = dueRows.sorted { ($0.day, $0.position) < ($1.day, $1.position) }.map { $0.topic }
        future = futureRows.sorted { ($0.day, $0.position) < ($1.day, $1.position) }.map { $0.topic }
        mastered = masteredRows.sorted { ($0.day, $0.position) < ($1.day, $1.position) }.map { $0.topic }
    }

    func remainingNew(dailyNew: Int, completed: Int, size: Int) -> Int {
        // A completed group fills its configured size unless it is the last, shorter group.
        let alreadyLearned = max(newToday, completed * size)
        return min(unstarted.count, max(0, dailyNew - alreadyLearned))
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

        let firstID = try positiveID(first.field(1).field(1))
        var sync = try await read(.sync(firstID))
        let currentID = try positiveID(sync.field(6))
        if currentID != firstID { sync = try await read(.sync(currentID)) }
        guard try positiveID(sync.field(6)) == currentID,
              let entry = try books.first(where: { try positiveID($0.field(1).field(1)) == currentID }),
              let plan = try plans.field(3).items.first(where: { try positiveID($0.field(1)) == currentID })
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

        let roadmap = try road.field(1).items.map { try positiveID($0) }
        let topicRecords = try recordsReply.field(1).items.map { try AccountTopicRecord(row: $0) }
        let dayTopics = DayTopics(roadmap: roadmap, records: topicRecords, today: year * 10_000 + month * 100 + day)
        let progress = try entry.field(2)
        let published = try ordinaryRounds(in: progress, bookID: currentID)
        let counts = try groups(progress: progress, topics: dayTopics, dailyNew: dailyNew, size: size,
                                hasOpenLearning: published.contains { $0.mode == .learning })
        let book = AccountBook(title: try info.field(2).text, dailyNew: dailyNew, groupSize: size,
                               learning: counts.learning, review: counts.review, studyDay: serverDate)
        return AccountPlan(book: book, readAt: .now, bookId: currentID,
                           recordVersion: Int64(version),
                           topics: roadmap,
                           records: topicRecords, studyTimeZone: timeZone, publishedRounds: published)
    }

    private func positiveID(_ value: PlanValue) throws -> Int32 {
        guard let id = Int32(exactly: try value.integer), id > 0 else { throw PlanError.invalidData }
        return id
    }

    private func ordinaryRounds(in progress: PlanValue, bookID: Int32) throws -> [NativeRound] {
        var rounds: [NativeRound] = []
        for row in try progress.field(4).items {
            let mode: StudyMode
            switch try row.field(5).integer {
            case 1: mode = .learning
            case 3: mode = .review
            default: continue
            }
            let category = try row.field(2).integer
            guard category == 0 || category == 2 else { continue }
            guard !rounds.contains(where: { $0.mode == mode }) else { throw PlanError.changed }
            rounds.append(try NativeRound.decode(row, bookID: bookID, mode: mode))
        }
        return rounds
    }

    private func groups(progress: PlanValue, topics: DayTopics, dailyNew: Int, size: Int,
                        hasOpenLearning: Bool) throws -> (learning: PlanGroups?, review: PlanGroups?) {
        func rounded(_ words: Int) -> Int { (words + size - 1) / size }
        let completed = try progress.field(2).integer
        let target = try progress.field(1).integer
        guard (0...Int(Int32.max)).contains(completed), (0...Int(Int32.max)).contains(target) else {
            throw PlanError.invalidData
        }
        let remaining = topics.remainingNew(dailyNew: dailyNew, completed: completed, size: size)
        // 官方 u.b 的上界：组数必须在 1...100，超出视为无效，不显示数字。
        func valid(_ groups: Int) -> Bool { (1...100).contains(groups) }
        let learningTotal = max(completed, min(target, completed + rounded(remaining)))
        let learning = (remaining > 0 || hasOpenLearning || completed > 0) && valid(learningTotal)
            ? PlanGroups(done: completed, total: learningTotal) : nil
        let reviewWords = topics.reviewedToday + topics.due.count
        let review = reviewWords > 0 && valid(rounded(reviewWords))
            ? PlanGroups(done: rounded(topics.reviewedToday), total: rounded(reviewWords)) : nil
        return (learning, review)
    }
}
