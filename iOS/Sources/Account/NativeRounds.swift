import Foundation

struct NativeWordAnswer: Codable, Equatable, Sendable {
    let topic: Int32
    let correct: Int
    let attempts: Int
    let usageMS: Int
    let firstCorrect: Bool
    let firstSpelling: Bool
}

struct NativeRoundRow: Codable, Equatable, Sendable {
    let topic: Int32
    let interval: Int32
    let updatedDay: Int32
}

struct NativeRound: Codable, Equatable, Sendable {
    let id: String
    let bookID: Int32
    let mode: StudyMode
    let day: Int32
    let category: Int32
    let life: Int32
    let rows: [NativeRoundRow]
    var topics: [Int32] { rows.map(\.topic) }
}

extension NativeRound {
    static func decode(_ value: PlanValue, bookID: Int32, mode: StudyMode) throws -> NativeRound {
        let category = try value.i32(2)
        guard category == 0 || category == 2 else { throw RoundIssue.unsupported }
        let id = try value.field(1).text
        let day = try value.i32(6)
        _ = try RoundDates(zone: .autoupdatingCurrent).unpack(day)
        let rows = try value.field(4).items.map {
            try NativeRoundRow(topic: $0.i32(1), interval: $0.i32(2), updatedDay: $0.i32(3))
        }
        guard !id.isEmpty, id.utf8.count <= 512, !rows.isEmpty,
              rows.allSatisfy({ $0.topic > 0 && $0.interval >= 0 }),
              Set(rows.map(\.topic)).count == rows.count,
              try value.i32(5) == (mode == .learning ? 1 : 3)
        else { throw PlanError.invalidData }
        return try NativeRound(id: id, bookID: bookID, mode: mode, day: day, category: category,
                               life: value.i32(3), rows: rows)
    }
}

private extension PlanValue {
    func i32(_ key: Int) throws -> Int32 {
        guard let value = try Int32(exactly: field(key).integer) else { throw PlanError.invalidData }
        return value
    }

    func optionalInt(_ key: Int) throws -> Int? {
        guard case .fields(let fields) = self else { throw PlanError.invalidData }
        return try fields[key]?.integer
    }
}

private enum RoundIssue: LocalizedError {
    case pending, noWords, unsupported, busy, missing, different, badAnswers

    var errorDescription: String? {
        switch self {
        case .pending: return "官方轮次的写入结果待核对，请稍后再试。"
        case .noWords: return "当前词书的这项每日计划已完成。"
        case .unsupported: return "这一轮使用特殊学习模式，请在百词斩中继续。"
        case .busy: return "正在核对这本词书的轮次。"
        case .missing: return "服务器未提供可核对的完整轮次。"
        case .different: return "词书、日期或官方轮次已变化，请刷新今日计划。"
        case .badAnswers: return "本机缺少本组完整的逐词作答记录。"
        }
    }
}

/// CompactProtocol field deltas for one struct. Lists and strings use unsigned lengths.
private struct RoundFields {
    var bytes: [UInt8] = []
    private var previous = 0

    private mutating func header(_ id: Int, _ type: UInt8) {
        bytes.append(UInt8(id - previous) << 4 | type)
        previous = id
    }

    private mutating func unsigned(_ number: UInt64) {
        var value = number
        while value >= 128 {
            bytes.append(UInt8(value & 127) | 128)
            value >>= 7
        }
        bytes.append(UInt8(value))
    }

    mutating func integer<T: BinaryInteger>(_ id: Int, _ number: T, wide: Bool = false) {
        header(id, wide ? 6 : 5)
        let value = Int64(number)
        unsigned(UInt64(bitPattern: (value << 1) ^ (value >> 63)))
    }

    mutating func flag(_ id: Int, _ flag: Bool) { header(id, flag ? 1 : 2) }

    mutating func string(_ id: Int, _ string: String) {
        header(id, 8)
        unsigned(UInt64(string.utf8.count))
        bytes.append(contentsOf: string.utf8)
    }

    mutating func list<T>(_ id: Int, _ values: [T], encode: (T, inout RoundFields) -> Void) {
        header(id, 9)
        if values.count < 15 {
            bytes.append(UInt8(values.count << 4) | 12)
        } else {
            bytes.append(0xfc)
            unsigned(UInt64(values.count))
        }
        for item in values {
            var fields = RoundFields()
            encode(item, &fields)
            bytes += fields.bytes
            bytes.append(0)
        }
    }

    var requestStruct: [UInt8] { [0x1c] + bytes + [0] }
}

struct NativeStart: Codable, Equatable, Sendable {
    let bookID: Int32
    let mode: StudyMode
    let version: Int64
    let day: Int32
    let category: Int32
    let rows: [NativeRoundRow]

    func fields() -> [UInt8] {
        var data = RoundFields()
        data.integer(1, bookID)
        data.list(2, rows) { row, item in
            item.integer(1, row.topic)
            item.integer(2, row.interval)
            item.integer(3, row.updatedDay)
        }
        data.integer(3, version, wide: true)
        data.integer(4, day)
        data.integer(5, mode == .learning ? 1 : 3)
        data.integer(6, category)
        return data.requestStruct
    }

    func matches(_ round: NativeRound) -> Bool {
        bookID == round.bookID && mode == round.mode && rows == round.rows
            && day == round.day && category == round.category
    }
}

struct NativeResultRow: Codable, Equatable, Sendable {
    let topic: Int32
    let interval: Int32
    let due: Int32
    let reviewCount: Int32
    let answer: NativeWordAnswer
}

struct NativeCommit: Codable, Equatable, Sendable {
    let round: NativeRound
    let version: Int64
    let day: Int32
    let clock: Int64
    let rows: [NativeResultRow]
    let combo: Int
    let score: Int
    let accuracy: Int
    var stage: Int32 { round.mode == .learning ? 10000 : 50000 }

    func fields() -> [UInt8] {
        var data = RoundFields()
        data.string(1, round.id)
        data.integer(2, version, wide: true)
        data.list(3, rows) { row, item in
            item.integer(1, row.topic)
            item.integer(2, stage)
            item.flag(3, false)
            item.integer(4, row.interval)
            item.integer(5, row.due)
            item.integer(6, day)
            item.integer(7, clock, wide: true)
            item.integer(8, row.answer.correct)
            item.integer(9, row.answer.attempts)
            item.integer(10, row.answer.usageMS)
            item.integer(11, row.reviewCount)
        }
        data.integer(4, score)
        data.integer(5, combo)
        data.integer(6, accuracy)
        data.integer(7, max(0, round.life))
        data.integer(9, 0)
        return data.requestStruct
    }
}

private struct RoundDates {
    var calendar: Calendar
    init(zone: TimeZone) {
        calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
    }
    func packed(_ date: Date) throws -> Int32 {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        guard let y = c.year, let m = c.month, let d = c.day, (1...9999).contains(y)
        else { throw PlanError.invalidData }
        return Int32(y * 10000 + m * 100 + d)
    }
    func unpack(_ day: Int32) throws -> Date {
        let n = Int(day)
        let c = DateComponents(year: n / 10000, month: n / 100 % 100, day: n % 100)
        guard let date = calendar.date(from: c), try packed(date) == day else { throw PlanError.invalidData }
        return date
    }
    func adding(_ days: Int, to day: Int32) throws -> Int32 {
        guard let date = try calendar.date(byAdding: .day, value: days, to: unpack(day))
        else { throw PlanError.invalidData }
        return try packed(date)
    }
    func reviewInterval(_ row: NativeRoundRow, first: NativeWordAnswer, day: Int32) throws -> Int32 {
        guard row.interval >= 0 else { throw PlanError.invalidData }
        if row.updatedDay >= day { return max(1, row.interval) }
        guard let elapsed = try calendar.dateComponents([.day], from: unpack(row.updatedDay), to: unpack(day)).day,
              elapsed >= 0 else { throw PlanError.invalidData }
        let half = Float(max(1, row.interval))
        let ratio = Float(elapsed) / half
        let factor: Float
        if first.firstCorrect {
            let multiplier: Float = first.firstSpelling ? 1.8 : 1.6
            factor = min(5, multiplier * powf(2, min(ratio, 2)))
        } else {
            factor = 1 - 0.5 * powf(2, -ratio)
        }
        let result = Double(ceilf(half * factor))
        guard result <= Double(Int32.max) else { throw PlanError.invalidData }
        return max(1, Int32(result))
    }
}

protocol NativeRoundTransport {
    func read(_ query: PlanQuery) async throws -> PlanValue
    func write(_ write: PlanWrite) async throws -> PlanValue
}

extension AccountClient: NativeRoundTransport {}

private struct RoundSnapshot {
    let active: NativeRound?
    let version: Int64
    let planVersion: Int
    let day: Int32
    let clock: Int64
    let size: Int
    let done: Int
    let target: Int
    let records: [Int32: PlanValue]
}

@MainActor
final class NativeRoundService {
    private let client: NativeRoundTransport
    private let journalDirectory: URL
    private let dates: RoundDates
    private var busy = false

    init(client: NativeRoundTransport, journalDirectory: URL, timeZone: TimeZone = .autoupdatingCurrent) {
        self.client = client
        self.journalDirectory = journalDirectory
        dates = RoundDates(zone: timeZone)
    }

    private func journal(_ label: String, book: Int32, mode: StudyMode) -> URL {
        journalDirectory.appendingPathComponent("\(label)-\(book)-\(mode.rawValue).json")
    }

    private func load<T: Decodable>(_ type: T.Type, at url: URL) throws -> T? {
        do { return try JSONDecoder().decode(type, from: Data(contentsOf: url)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }

    private func save<T: Encodable>(_ value: T, at url: URL) throws {
        try FileManager.default.createDirectory(at: journalDirectory, withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }

    private func cleared(_ url: URL) throws {
        do { try FileManager.default.removeItem(at: url) }
        catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile { return }
    }

    private func definitelyNotApplied(_ error: Error) -> Bool {
        if let rejection = error as? PlanError {
            return rejection == .expired || rejection == .rateLimited
        }
        guard let transport = error as? URLError else { return false }
        switch transport.code {
        case .notConnectedToInternet, .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost,
             .badURL, .unsupportedURL, .appTransportSecurityRequiresSecureConnection: return true
        default: return false
        }
    }

    private func snapshot(bookID: Int32, mode: StudyMode) async throws -> RoundSnapshot {
        let home = try await client.read(.home)
        let bundle = try await client.read(.records(bookID))
        let sync = try await client.read(.sync(bookID))
        guard try sync.i32(6) == bookID, let book = try home.field(4).items.first(where: {
            try $0.field(1).i32(1) == bookID
        }) else { throw RoundIssue.different }
        let version = try Int64(sync.field(3).integer)
        guard version >= 0, try Int64(bundle.field(4).integer) == version else { throw RoundIssue.different }
        let clock = try Int64(sync.field(5).integer)
        guard (1..<253402300800000).contains(clock) else { throw PlanError.invalidData }
        let day = try dates.packed(Date(timeIntervalSince1970: Double(clock) / 1000))
        let progress = try book.field(2)
        let all = try progress.field(4).items
        let matches = try all.filter { try $0.i32(5) == (mode == .learning ? 1 : 3) }
        guard matches.count <= 1 else { throw RoundIssue.different }
        if matches.isEmpty && mode == .learning,
           try all.contains(where: { try ![2, 3, 5].contains($0.i32(5)) }) { throw RoundIssue.unsupported }
        var records: [Int32: PlanValue] = [:]
        for row in try bundle.field(1).items {
            let topic = try row.i32(1)
            guard records.updateValue(row, forKey: topic) == nil else { throw PlanError.invalidData }
        }
        let size = try book.field(1).i32(4)
        let done = try progress.field(2).integer
        let target = try progress.field(1).integer
        guard size > 0, done >= 0, target >= 0 else { throw PlanError.invalidData }
        return try RoundSnapshot(active: matches.first.map { try NativeRound.decode($0, bookID: bookID, mode: mode) },
                                 version: version, planVersion: book.field(3).integer, day: day,
                                 clock: clock, size: Int(size), done: done, target: target, records: records)
    }

    private func candidateRows(_ road: PlanValue, snapshot: RoundSnapshot, mode: StudyMode,
                               dailyNew: Int) throws -> [NativeRoundRow] {
        let route = try road.field(1).items.map { value -> Int32 in
            guard let id = try Int32(exactly: value.integer), id > 0 else { throw PlanError.invalidData }
            return id
        }
        guard Set(route).count == route.count else { throw PlanError.invalidData }
        let records = try snapshot.records.values.map(AccountTopicRecord.init(row:))
        let available = DayTopics(roadmap: route, records: records, today: Int(snapshot.day))
        if mode == .learning {
            if case .fields(let fields) = road, let units = fields[3] {
                switch units {
                case .list(let items) where items.isEmpty: break
                case .boolean(false), .number(0): break
                default: throw RoundIssue.unsupported
                }
            }
            let remaining = available.remainingNew(dailyNew: dailyNew, completed: snapshot.done, size: snapshot.size)
            return available.unstarted.prefix(min(snapshot.size, remaining)).map {
                NativeRoundRow(topic: $0, interval: 0, updatedDay: 0)
            }
        }
        return try available.due.prefix(snapshot.size).map { topic in
            guard let record = snapshot.records[topic] else { throw PlanError.invalidData }
            let interval = try record.i32(4)
            guard interval >= 0 else { throw PlanError.invalidData }
            return try NativeRoundRow(topic: topic, interval: interval, updatedDay: dates.adding(-Int(interval), to: record.i32(5)))
        }
    }

    func open(bookID: Int32, mode: StudyMode, expectedDay: Int32, proposedTopics: [Int32],
              expectedRoundID: String? = nil) async throws -> NativeRound {
        guard bookID > 0, mode == .learning || mode == .review else { throw RoundIssue.unsupported }
        guard !busy else { throw RoundIssue.busy }
        busy = true
        defer { busy = false }
        let url = journal("open", book: bookID, mode: mode)
        let initial = try await snapshot(bookID: bookID, mode: mode)
        if let expectedRoundID {
            guard let active = initial.active, active.id == expectedRoundID,
                  active.topics == proposedTopics else { throw RoundIssue.different }
            try cleared(url)
            return active
        }
        guard initial.day == expectedDay else { throw RoundIssue.different }
        if let active = initial.active {
            // A server round, including one resumed the next day, owns its topic order.
            try cleared(url)
            return active
        }
        if let old = try load(NativeStart.self, at: url), old.day == initial.day {
            // An interrupted start may already have charged/opened a round. Recover by reading only.
            let settled = try old.rows.allSatisfy { row in
                guard let current = initial.records[row.topic] else { return false }
                if mode == .learning { return try current.i32(2) != 0 || current.field(3).flag }
                return try current.i32(2) == 50000 && current.i32(6) >= old.day
            }
            guard initial.version > old.version && settled else { throw RoundIssue.pending }
        }
        if mode == .learning && initial.done >= initial.target { throw RoundIssue.noWords }
        let road = try await client.read(.roadmap(bookID))
        let plans = try await client.read(.plans)
        guard let book = try plans.field(3).items.first(where: { try $0.i32(1) == bookID }) else {
            throw RoundIssue.different
        }
        let dailyNew = try book.i32(4)
        guard dailyNew >= 0 else { throw PlanError.invalidData }
        let rows = try candidateRows(road, snapshot: initial, mode: mode, dailyNew: Int(dailyNew))
        guard !rows.isEmpty else { throw RoundIssue.noWords }
        guard rows.map(\.topic) == proposedTopics else { throw RoundIssue.different }
        let owned = try await client.read(.ownedBooks).items.map { try $0.integer }
        let start = NativeStart(bookID: bookID, mode: mode, version: initial.version, day: initial.day,
                                category: owned.contains(Int(bookID)) ? 2 : 0, rows: rows)
        let fresh = try await snapshot(bookID: bookID, mode: mode)
        guard fresh.day == expectedDay else { throw RoundIssue.different }
        if let active = fresh.active { try cleared(url); return active }
        guard fresh.version == initial.version, fresh.planVersion == initial.planVersion,
              fresh.done == initial.done, fresh.target == initial.target, fresh.size == initial.size
        else { throw RoundIssue.different }
        try Task.checkCancellation()
        try save(start, at: url)
        let response: PlanValue?
        do { response = try await client.write(.startRound(start)) }
        catch where definitelyNotApplied(error) {
            try cleared(url)
            throw error
        }
        catch { response = nil }
        let published = try await snapshot(bookID: bookID, mode: mode)
        guard let active = published.active, start.matches(active) else { throw RoundIssue.pending }
        if let response {
            let ack = try NativeRound.decode(response.field(1), bookID: bookID, mode: mode)
            guard ack == active else { throw RoundIssue.different }
        }
        try cleared(url)
        return active
    }

    private func prepare(_ round: NativeRound, answers: [NativeWordAnswer], combo: Int,
                         snapshot: RoundSnapshot) throws -> NativeCommit {
        guard snapshot.active == round, answers.map(\.topic) == round.topics, !answers.isEmpty,
              combo >= 0 && combo <= Int(Int32.max) else { throw RoundIssue.badAnswers }
        var score = 0
        var passed = 0
        var successes = 0
        var results: [NativeResultRow] = []
        for (row, answer) in zip(round.rows, answers) {
            guard (1...Int(Int32.max)).contains(answer.correct),
                  (answer.correct...Int(Int32.max)).contains(answer.attempts),
                  (0...Int(Int32.max)).contains(answer.usageMS), answer.usageMS <= 30000 * answer.attempts,
                  answer.firstCorrect || answer.attempts > answer.correct else { throw RoundIssue.badAnswers }
            score += answer.correct + max(0, answer.correct - (answer.attempts - answer.correct))
            if answer.correct == answer.attempts { passed += answer.attempts }
            successes += answer.correct
            guard score <= Int(Int32.max) else { throw RoundIssue.badAnswers }
            let interval: Int32
            let count: Int32
            if round.mode == .review {
                guard let record = snapshot.records[row.topic], try !record.field(3).flag,
                      try record.i32(2) != 0, try record.i32(4) == row.interval,
                      try dates.adding(-Int(row.interval), to: record.i32(5)) == row.updatedDay
                else { throw RoundIssue.different }
                let prior = try record.optionalInt(11) ?? 1
                guard (0..<Int(Int32.max)).contains(prior) else { throw PlanError.invalidData }
                count = Int32(prior + 1)
                interval = try dates.reviewInterval(row, first: answer, day: round.day)
            } else {
                interval = max(1, row.interval)
                count = 1
            }
            results.append(try NativeResultRow(topic: row.topic, interval: interval,
                           due: dates.adding(Int(interval), to: snapshot.day), reviewCount: count, answer: answer))
        }
        guard combo <= successes else { throw RoundIssue.badAnswers }
        let accuracy = Int((100 * Double(passed) / Double(successes)).rounded(.toNearestOrEven))
        return NativeCommit(round: round, version: snapshot.version, day: snapshot.day, clock: snapshot.clock,
                            rows: results, combo: combo, score: score, accuracy: accuracy)
    }

    private func confirmed(_ commit: NativeCommit, snapshot: RoundSnapshot, ack: Int64?) throws -> Bool {
        guard snapshot.version > commit.version, snapshot.active?.id != commit.round.id,
              snapshot.version >= (ack ?? 0) else { return false }
        for expected in commit.rows {
            guard let row = snapshot.records[expected.topic],
                  try row.i32(2) == commit.stage, try !row.field(3).flag,
                  try row.i32(4) == expected.interval, try row.i32(5) == expected.due,
                  try row.i32(6) == commit.day else { return false }
            let modified = try Int64(row.field(7).integer)
            guard modified > 0, modified == commit.clock || snapshot.version == ack else { return false }
            let observations = [8: expected.answer.correct, 9: expected.answer.attempts,
                                10: expected.answer.usageMS, 11: Int(expected.reviewCount)]
            for (index, number) in observations {
                if let stored = try row.optionalInt(index) {
                    if stored != number { return false }
                } else if index == 11 && commit.round.mode == .review { return false }
            }
        }
        return true
    }

    private struct Delivery: Codable {
        let commit: NativeCommit
        var acknowledgement: Int64?
        var confirmed = false
    }

    private func deliveryURL(_ round: NativeRound) -> URL {
        // Splitting URL-safe encoded data keeps both slash characters and long components out of paths.
        let bytes = Array(Data(round.id.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-").utf8)
        var dir = journalDirectory.appendingPathComponent("receipts-\(round.bookID)-\(round.mode.rawValue)")
        for offset in stride(from: 0, to: bytes.count, by: 64) {
            dir = dir.appendingPathComponent(String(decoding: bytes[offset..<min(offset + 64, bytes.count)], as: UTF8.self))
        }
        return dir.appendingPathComponent("delivery.json")
    }

    func finish(round: NativeRound, answers: [NativeWordAnswer], combo: Int) async throws {
        guard round.bookID > 0, !round.id.isEmpty, round.id.utf8.count <= 512,
              round.mode == .learning || round.mode == .review else { throw RoundIssue.unsupported }
        guard !busy else { throw RoundIssue.busy }
        busy = true
        defer { busy = false }
        let url = deliveryURL(round)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if var saved = try load(Delivery.self, at: url) {
            guard saved.commit.round == round, saved.commit.rows.map(\.answer) == answers,
                  saved.commit.combo == combo else { throw RoundIssue.different }
            if saved.confirmed { return }
            let current = try await snapshot(bookID: round.bookID, mode: round.mode)
            guard try confirmed(saved.commit, snapshot: current, ack: saved.acknowledgement) else {
                throw RoundIssue.pending
            }
            saved.confirmed = true
            try save(saved, at: url)
            return
        }
        let current = try await snapshot(bookID: round.bookID, mode: round.mode)
        let commit = try prepare(round, answers: answers, combo: combo, snapshot: current)
        var delivery = Delivery(commit: commit)
        try Task.checkCancellation()
        try save(delivery, at: url)
        do {
            let reply = try await client.write(.finishRound(commit))
            if let number = try reply.optionalInt(3), Int64(number) > commit.version {
                delivery.acknowledgement = Int64(number)
            }
        } catch where definitelyNotApplied(error) {
            try cleared(url)
            throw error
        }
        catch { /* The reply can be lost after the server applied this exact group. */ }
        try save(delivery, at: url)
        let result = try await snapshot(bookID: round.bookID, mode: round.mode)
        guard try confirmed(commit, snapshot: result, ack: delivery.acknowledgement) else { throw RoundIssue.pending }
        delivery.confirmed = true
        try save(delivery, at: url)
    }
}
