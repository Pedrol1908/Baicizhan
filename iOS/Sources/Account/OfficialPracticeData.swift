import Foundation

/// Filters use only counters and dates reported for the current book. A gap between
/// attempts and correct answers may include assisted answers, so it is not an error count.
enum MemoryScope: String, CaseIterable, Identifiable {
    case all = "全部"
    case studied = "今日学过"
    case overdue = "已逾期"
    case reinforce = "待巩固"
    case familiar = "已熟识"
    case removed = "已斩"

    var id: Self { self }

    var description: String {
        switch self {
        case .all: "有学习记录的词排在前面。"
        case .studied: "上次学习日期为今天的新学和复习词。"
        case .overdue: "账号中今天之前到期、今天还没复习的词。最早到期的排在前面。"
        case .reinforce: "按账号记录的答对比例从低到高排列。未计入答对的作答也可能用过提示。"
        case .familiar: "记忆半衰期达到 100 天的未斩词。"
        case .removed: "账号在这本词书中标记为已斩的词。"
        }
    }

    func topics(in selection: DayTopics) -> [Int32] {
        let records = selection.records
        if self == .all {
            return selection.roadmap.filter { records[$0] != nil } + selection.roadmap.filter { records[$0] == nil }
        }
        if self == .overdue { return Array(selection.due.prefix(selection.overdueCount)) }
        if self == .reinforce {
            // Compare exact ratios from nonnegative 32-bit counters. Stable ties
            // retain roadmap order when both the ratio and sample size match.
            let scores = selection.roadmap.compactMap { topic -> (id: Int32, hits: Int64, total: Int64)? in
                guard let row = records[topic], !row.removed, row.stage > 0,
                      let hits = row.correct, let total = row.attempts, hits < total else { return nil }
                return (topic, Int64(hits), Int64(total))
            }
            return scores.sorted { a, b in
                let left = a.hits * b.total, right = b.hits * a.total
                return left == right ? a.total > b.total : left < right
            }.map(\.id)
        }
        return selection.roadmap.filter { topic in
            guard let record = records[topic] else { return false }
            if self == .removed { return record.removed }
            guard !record.removed, record.stage > 0 else { return false }
            switch self {
            case .studied: return record.lastStudyDay == selection.today
            case .familiar: return record.interval >= 100
            case .all, .removed, .overdue, .reinforce: return false
            }
        }
    }
}

struct MemoryPage: Equatable {
    let count: Int
    let index: Int
    let topics: [Int32]

    init(topics: [Int32], page: Int) {
        let size = 10
        count = max(1, (topics.count + size - 1) / size)
        index = min(max(0, page), count - 1)
        self.topics = Array(topics.dropFirst(index * size).prefix(size))
    }
}

struct MemoryPoint: Identifiable, Decodable {
    let time: Int64
    let range010: Int?
    let range1120: Int?
    let range2130: Int?
    let range3140: Int?
    let range4150: Int?
    let range5160: Int?
    let range6170: Int?
    let range7180: Int?
    let range8190: Int?
    let range9199: Int?
    let range100: Int
    let cutCnt: Int?

    struct Band: Identifiable {
        let id: String
        let words: Int
    }

    var bands: [Band] {
        let groups: [(String, [Int?])] = [
            ("初记", [range010]), ("强化", [range1120, range2130]),
            ("巩固", [range3140, range4150, range5160, range6170, range7180, range8190, range9199]),
            ("已熟识", [range100])
        ]
        return groups.compactMap { label, counts in
            let values = counts.compactMap { $0 }
            guard values.count == counts.count, values.allSatisfy({ (0...Int(Int32.max)).contains($0) })
            else { return nil }
            return Band(id: label, words: values.reduce(0, +))
        }
    }
    var id: Int64 { time }
    var date: Date { Date(timeIntervalSince1970: Double(time)) }

    static func decode(_ data: Data, now: Date = .now) throws -> [Self] {
        struct Record: Decodable { let cut: Int; let halfTime: Int }
        struct Payload: Decodable { let curves: [MemoryPoint]; let records: [Record]?; let total: Int? }
        struct Response: Decodable { let code: Int; let message: String?; let data: Payload? }
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard response.code == 1 else { throw PlanError.remote(code: response.code, message: response.message ?? "") }
        guard let points = response.data?.curves else { throw PlanError.invalidData }
        var times = Set<Int64>()
        guard points.allSatisfy({ $0.time > 0 && (0...Int(Int32.max)).contains($0.range100) && times.insert($0.time).inserted }) else {
            throw PlanError.invalidData
        }
        var history = points.sorted { $0.time < $1.time }
        // The official chart adds a current point from this same response's records.
        guard let rows = response.data?.records, !rows.isEmpty, let total = response.data?.total,
              total > 0 else { return history }
        let active = rows.filter { $0.cut != 1 }
        let familiar = active.filter { $0.halfTime >= 100 }.count
        let cut = rows.count - active.count
        if familiar + cut >= total, let last = history.last, let priorCut = last.cutCnt,
           priorCut >= total - last.range100 { return history }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        history.removeAll { calendar.isDate($0.date, inSameDayAs: now) }
        func count(_ range: ClosedRange<Int>) -> Int { active.filter { range.contains($0.halfTime) }.count }
        let latest = MemoryPoint(time: Int64(now.timeIntervalSince1970),
            range010: active.filter { $0.halfTime <= 10 }.count,
            range1120: count(11...20), range2130: count(21...30),
            range3140: count(31...40), range4150: count(41...50), range5160: count(51...60),
            range6170: count(61...70), range7180: count(71...80), range8190: count(81...90), range9199: count(91...99),
            range100: familiar, cutCnt: cut)
        history.append(latest)
        return history
    }
}

protocol ExamSearchItem: Identifiable {
    var name: String { get }
}

extension ExamSearchItem {
    func matches(_ phrase: String) -> Bool {
        let terms = phrase.split(whereSeparator: { $0.isWhitespace })
        return terms.allSatisfy { name.range(of: String($0), options: [.caseInsensitive, .widthInsensitive]) != nil }
    }
}

struct ExamListItem: ExamSearchItem {
    let id: Int32
    let name: String

    init(_ row: PlanValue) throws {
        guard let id = row.optionalField(1)?.int32Value,
              let name = row.optionalField(2)?.textValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else { throw PlanError.invalidData }
        self.id = id
        self.name = name
    }

    var isCollegeEnglish: Bool {
        let normalized = name.folding(options: [.widthInsensitive, .caseInsensitive], locale: nil)
        let pattern = #"四六级|四、六级|四[级級]|六[级級]|CET[\s_\-–]*(4|6)|英语[46]级"#
        return normalized.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
            && !normalized.contains("专业") && !normalized.contains("日语") && !normalized.contains("俄语")
    }
}

struct ExamTrack: ExamSearchItem {
    var name: String { title }
    let id: Int
    let title: String
    let url: URL?
}

struct ExamAudioService {
    let read: (PlanQuery) async throws -> PlanValue

    func categories() async throws -> [ExamListItem] {
        let all = try await read(.examCategories).items.map(ExamListItem.init)
        var seen = Set<Int32>()
        return all.filter { $0.isCollegeEnglish && seen.insert($0.id).inserted }
    }

    func papers(category: Int32) async throws -> [ExamListItem] {
        let all = try await read(.exams(category)).items.map(ExamListItem.init)
        var seen = Set<Int32>()
        return all.filter { seen.insert($0.id).inserted }
    }

    func tracks(exam: Int32) async throws -> [ExamTrack] {
        let rows = try await read(.examTracks(exam)).items
        let ordered = rows.enumerated().sorted { left, right in
            let first = left.element.optionalField(6)?.integerValue ?? Int.max
            let second = right.element.optionalField(6)?.integerValue ?? Int.max
            return (first, left.offset) < (second, right.offset)
        }
        return ordered.enumerated().map { index, entry in
            let row = entry.element
            let names = [row.optionalField(3)?.textValue, row.optionalField(4)?.textValue]
            let title = names.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty } ?? "音轨 \(index + 1)"
            return ExamTrack(id: index, title: title, url: row.optionalField(1)?.textValue.flatMap(Self.mediaURL))
        }
    }

    static func mediaURL(_ raw: String) -> URL? {
        let address = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let full = address.hasPrefix("//") ? "https:" + address : address
        guard var parts = URLComponents(string: full), let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, ["http", "https"].contains(parts.scheme?.lowercased() ?? "")
        else { return nil }
        parts.scheme = "https"
        return parts.url
    }
}
