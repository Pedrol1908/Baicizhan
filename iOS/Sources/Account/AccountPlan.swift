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
    let bookId: Int32
    let recordVersion: Int64
    let studyTimeZone: TimeZone
    let publishedRounds: [NativeRound]
    let selection: DayTopics
    var topics: [Int32] { selection.roadmap }

    init(book: AccountBook?, readAt: Date, bookId: Int32 = 0, recordVersion: Int64 = 0,
         topics: [Int32] = [], records: [AccountTopicRecord] = [], studyTimeZone: TimeZone = .autoupdatingCurrent,
         publishedRounds: [NativeRound] = []) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = studyTimeZone
        let today = Self.number(for: book?.studyDay ?? readAt, in: calendar)
        self.init(book: book, readAt: readAt, bookId: bookId, recordVersion: recordVersion,
                  studyTimeZone: studyTimeZone, publishedRounds: publishedRounds,
                  selection: DayTopics(roadmap: topics, records: records, today: today))
    }

    fileprivate init(book: AccountBook?, readAt: Date, bookId: Int32, recordVersion: Int64,
                     studyTimeZone: TimeZone, publishedRounds: [NativeRound], selection: DayTopics) {
        self.book = book
        self.readAt = readAt
        self.bookId = bookId
        self.recordVersion = recordVersion
        self.studyTimeZone = studyTimeZone
        self.publishedRounds = publishedRounds
        self.selection = selection
    }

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
        return Self.number(for: studyDay(at: localTime, calendar: calendar), in: calendar)
    }

    func isCurrent(at time: Date) -> Bool {
        selection.today == studyDayNumber(at: time)
    }

    fileprivate static func number(for date: Date, in calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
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

    let isCurrent: Bool
    let today: Day
    let overdueCount: Int
    let upcoming: [Day]

    init(plan: AccountPlan, at time: Date) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = plan.studyTimeZone
        isCurrent = plan.isCurrent(at: time)
        let start = plan.studyDay(at: plan.readAt)
        let selection = plan.selection
        today = Day(id: selection.today, topics: selection.due)
        overdueCount = selection.overdueCount
        upcoming = (1...7).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            let number = AccountPlan.number(for: date, in: calendar)
            return Day(id: number, topics: selection.scheduled[number] ?? [])
        }
    }
}

/// One immutable index per server snapshot. A word studied today can still be scheduled
/// for tomorrow. It cannot be offered again in an ordinary group today.
struct DayTopics: Sendable {
    let today: Int
    let roadmap: [Int32]
    let records: [Int32: AccountTopicRecord]
    private(set) var unstarted: [Int32] = []
    private(set) var due: [Int32] = []
    private(set) var future: [Int32] = []
    private(set) var mastered: [Int32] = []
    private(set) var scheduled: [Int: [Int32]] = [:]
    private(set) var overdueCount = 0
    private(set) var reviewedToday = 0
    private(set) var newToday = 0

    init(roadmap: [Int32], records: [AccountTopicRecord], today: Int) {
        self.today = today
        var seen = Set<Int32>()
        self.roadmap = roadmap.filter { $0 > 0 && seen.insert($0).inserted }
        var byTopic: [Int32: AccountTopicRecord] = [:]
        for record in records {
            if let id = Int32(exactly: record.topic), seen.contains(id) { byTopic[id] = record }
        }
        self.records = byTopic

        var dueRows: [(day: Int, position: Int, topic: Int32)] = []
        var futureRows: [(day: Int, position: Int, topic: Int32)] = []
        var masteredRows: [(day: Int, position: Int, topic: Int32)] = []
        var validity: [Int: Bool] = [:]
        for (index, topic) in self.roadmap.enumerated() {
            guard let record = byTopic[topic] else {
                unstarted.append(topic)
                continue
            }
            if record.lastStudyDay == today && record.stage == 50_000 { reviewedToday += 1 }
            guard !record.removed else { continue }
            if record.stage == 0 {
                unstarted.append(topic)
                continue
            }
            let studied = record.lastStudyDay == today
            if studied && (10_000...40_000).contains(record.stage) { newToday += 1 }
            let date = record.nextReviewDay
            guard record.stage > 0, (0...Int(Int32.max)).contains(record.interval) else { continue }
            if validity[date] == nil { validity[date] = Self.validDay(date) }
            guard validity[date] == true else { continue }
            if record.interval >= 100 {
                if !studied { masteredRows.append((date, index, topic)) }
            } else if date > today {
                scheduled[date, default: []].append(topic)
                if !studied { futureRows.append((date, index, topic)) }
            } else if !studied {
                dueRows.append((date, index, topic))
                if date < today { overdueCount += 1 }
            }
        }
        due = dueRows.sorted { ($0.day, $0.position) < ($1.day, $1.position) }.map(\.topic)
        future = futureRows.sorted { ($0.day, $0.position) < ($1.day, $1.position) }.map(\.topic)
        mastered = masteredRows.sorted { ($0.day, $0.position) < ($1.day, $1.position) }.map(\.topic)
    }

    static func validDay(_ value: Int) -> Bool {
        guard (10_000_101...99_991_231).contains(value) else { return false }
        let parts = DateComponents(year: value / 10_000, month: value / 100 % 100, day: value % 100)
        return parts.isValidDate(in: Calendar(identifier: .gregorian))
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
        guard (1...Int(Int32.max)).contains(size), (0...Int(Int32.max)).contains(dailyNew), clock > 0, clock < 253_402_300_800_000
        else { throw PlanError.invalidData }
        let serverDate = Date(timeIntervalSince1970: Double(clock) / 1000)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let day = AccountPlan.number(for: serverDate, in: calendar)

        let roadmap = try road.field(1).items.map { try positiveID($0) }
        let topicRecords = try recordsReply.field(1).items.map { try AccountTopicRecord(row: $0) }
        let dayTopics = DayTopics(roadmap: roadmap, records: topicRecords, today: day)
        let progress = try entry.field(2)
        let published = try ordinaryRounds(in: progress, bookID: currentID)
        let counts = try groups(progress: progress, topics: dayTopics, dailyNew: dailyNew, size: size,
                                hasOpenLearning: published.contains { $0.mode == .learning })
        let book = AccountBook(title: try info.field(2).text, dailyNew: dailyNew, groupSize: size,
                               learning: counts.learning, review: counts.review, studyDay: serverDate)
        return AccountPlan(book: book, readAt: .now, bookId: currentID,
                           recordVersion: Int64(version),
                           studyTimeZone: timeZone, publishedRounds: published, selection: dayTopics)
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
        let learningTotal = max(completed, min(target, completed + rounded(remaining)))
        let learning = (remaining > 0 || hasOpenLearning || completed > 0) && (1...100).contains(learningTotal)
            ? PlanGroups(done: completed, total: learningTotal) : nil
        // The review backlog includes every eligible overdue word and can exceed
        // 100 groups. Only the new-word plan has a configured target.
        let reviewWords = topics.reviewedToday + topics.due.count
        let review = reviewWords > 0
            ? PlanGroups(done: rounded(topics.reviewedToday), total: rounded(reviewWords)) : nil
        return (learning, review)
    }
}
