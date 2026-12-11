import Foundation

/// A topic key used by Baicizhan's resource API.
struct PlanTopicKey: Equatable, Sendable {
    let topicID: Int32
    let wordLevelID: Int32
    let tagID: Int32

    init(topicID: Int32, wordLevelID: Int32 = 0, tagID: Int32 = 0) {
        self.topicID = topicID
        self.wordLevelID = wordLevelID
        self.tagID = tagID
    }
}

/// The account screen can issue only the reads it needs to display a daily plan
/// and the official word-book resources.
enum PlanQuery: Equatable, Sendable {
    case home
    case plans
    case sync(Int32)
    case roadmap(Int32)
    case records(Int32)
    case booksInfo
    case roadmapElements(Int32)
    case wordMeta([PlanTopicKey])
    case topicResource(PlanTopicKey)
    case ownedBooks
    case examCategories, exams(Int32), examTracks(Int32)

    var method: String {
        switch self {
        case .home: return "home_v2"
        case .plans: return "get_user_plans_bundle"
        case .sync: return "sync_info"
        case .roadmap: return "get_roadmap"
        case .records: return "get_study_record"
        case .booksInfo: return "get_all_books_basic_info_v4"
        case .roadmapElements: return "roadmap_by_word_level_v2"
        case .wordMeta: return "get_word_list_word_meta_v2"
        case .topicResource: return "get_topic_resource_v2"
        case .examCategories: return "get_exam_categories"
        case .exams: return "get_exams"
        case .examTracks: return "get_exam_audios"
        case .ownedBooks: return "get_payed_books"
        }
    }

    var service: String {
        switch self {
        case .examCategories, .exams, .examTracks: return "words"
        case .plans, .booksInfo, .roadmapElements, .ownedBooks: return "user_study"
        case .wordMeta, .topicResource: return "resource_api"
        default: return "game"
        }
    }

    var host: String {
        switch self {
        case .examCategories, .exams, .examTracks: return "www.baicizhan.com"
        case .plans, .booksInfo, .roadmapElements, .ownedBooks: return "learn.baicizhan.com"
        case .wordMeta, .topicResource: return "resource.baicizhan.com"
        default: return "game.baicizhan.com"
        }
    }

    func frame() -> Data {
        // CompactProtocol message header (CALL, version 1, sequence 1).
        var message: [UInt8] = [0x82, 0x21, 1, UInt8(method.utf8.count)]
        message.append(contentsOf: method.utf8)
        switch self {
        case .home, .plans, .ownedBooks, .examCategories: break
        case .sync(let book), .roadmap(let book), .exams(let book), .examTracks(let book):
            message.append(0x15) // field 1, i32
            Self.writeZigZag(Int64(book), to: &message)
        case .records(let book):
            message += [0x1c, 0x15] // field 1, struct containing book and two flags
            Self.writeZigZag(Int64(book), to: &message)
            message += [0x11, 0x12, 0]
        case .booksInfo:
            // args: 1 with_book_info=true, 12 with_book_shelf=true
            message += [0x11, 0xB1]
        case .roadmapElements(let book):
            message.append(0x15) // args.1 = book_id (i32)
            Self.writeZigZag(Int64(book), to: &message)
        case .wordMeta(let keys):
            message.append(0x19) // args.1 = list<TopicKey>
            Self.writeListHeader(keys.count, elementType: 12, to: &message)
            for key in keys {
                message += [0x15]
                Self.writeZigZag(Int64(key.topicID), to: &message)
                message += [0x15]
                Self.writeZigZag(Int64(key.wordLevelID), to: &message)
                message += [0x15]
                Self.writeZigZag(Int64(key.tagID), to: &message)
                message.append(0)
            }
        case .topicResource(let key):
            message.append(0x1c) // args.1 = TopicKey
            message += [0x15]
            Self.writeZigZag(Int64(key.topicID), to: &message)
            message += [0x15]
            Self.writeZigZag(Int64(key.wordLevelID), to: &message)
            message += [0x15]
            Self.writeZigZag(Int64(key.tagID), to: &message)
            message.append(0)
            message += [0x15] // args.2 channel = 1
            Self.writeZigZag(1, to: &message)
            message += [0x12] // args.3 with_zpk = false
            message += [0x11] // args.4 with_dict = true
            message += [0x11] // args.5 with_dict_wiki = true
            message += [0x11] // args.6 with_media = true
            message += [0x11] // args.7 with_simial_words = true
        }
        message.append(0)
        var length = UInt32(message.count).bigEndian
        return withUnsafeBytes(of: &length) { Data($0) } + Data(message)
    }

    private static func writeListHeader(_ count: Int, elementType: UInt8, to message: inout [UInt8]) {
        if count < 15 {
            message.append(UInt8(count << 4) | elementType)
        } else {
            message.append(0xF0 | elementType)
            // CompactProtocol uses an unsigned varint for list sizes >= 15.
            var raw = UInt64(count)
            while raw >= 128 {
                message.append(UInt8(raw & 127) | 128)
                raw >>= 7
            }
            message.append(UInt8(raw))
        }
    }

    private static func writeZigZag(_ value: Int64, to message: inout [UInt8]) {
        var raw = UInt64(bitPattern: (value << 1) ^ (value >> 63))
        while raw >= 128 {
            message.append(UInt8(raw & 127) | 128)
            raw >>= 7
        }
        message.append(UInt8(raw))
    }
}

enum PlanWrite: Equatable, Sendable {
    case startRound(NativeStart)
    case finishRound(NativeCommit)
    case submitStudyRecord(book: Int32, topics: [Int32], stage: Int32, studyDay: Int32)
    case selectBook(book: Int32, dailyPlanCount: Int32, reviewPlanCount: Int32, mode: Int32, groupCount: Int32)

    var method: String {
        switch self {
        case .submitStudyRecord: return "submit_study_record"
        case .startRound: return "start_round"
        case .finishRound: return "finish_round"
        case .selectBook: return "select_book"
        }
    }

    var service: String {
        switch self {
        case .submitStudyRecord, .startRound, .finishRound: return "game"
        case .selectBook: return "user_study"
        }
    }

    var host: String {
        switch self {
        case .submitStudyRecord, .startRound, .finishRound: return "game.baicizhan.com"
        case .selectBook: return "learn.baicizhan.com"
        }
    }

    func frame() -> Data {
        var message: [UInt8] = [0x82, 0x21, 1, UInt8(method.utf8.count)]
        message.append(contentsOf: method.utf8)
        switch self {
        case .startRound(let start): message += start.fields()
        case .finishRound(let commit): message += commit.fields()
        case let .submitStudyRecord(book, topics, stage, studyDay):
            message.append(0x1c)                                  // args.1 = SubmitRecordReq
            message += [0x25]                                     // req.2 = book_id (i32)
            Self.writeZigZag(Int64(book), to: &message)
            message += [0x19]                                     // req.3 = words (list)
            guard topics.count < 15 else { break }
            message.append(UInt8(topics.count << 4) | 12)         // size, element = struct
            for topic in topics {
                message += [0x15]                                 // 1: topic (i32)
                Self.writeZigZag(Int64(topic), to: &message)
                message += [0x15]                                 // 2: stage (i32)
                Self.writeZigZag(Int64(stage), to: &message)
                message += [0x45]                                 // 6: last_study_day (i32)
                Self.writeZigZag(Int64(studyDay), to: &message)
                message.append(0)                                 // end item
            }
            message.append(0)                                     // end SubmitRecordReq
        case let .selectBook(book, dailyPlanCount, reviewPlanCount, mode, groupCount):
            message += [0x15]                                     // args.1 book_id
            Self.writeZigZag(Int64(book), to: &message)
            message += [0x15]                                     // args.2 daily_plan_count
            Self.writeZigZag(Int64(dailyPlanCount), to: &message)
            message += [0x15]                                     // args.3 review_plan_count
            Self.writeZigZag(Int64(reviewPlanCount), to: &message)
            message += [0x15]                                     // args.4 mode
            Self.writeZigZag(Int64(mode), to: &message)
            message += [0x15]                                     // args.5 group_count
            Self.writeZigZag(Int64(groupCount), to: &message)
        }
        message.append(0)                                         // end args
        var length = UInt32(message.count).bigEndian
        return withUnsafeBytes(of: &length) { Data($0) } + Data(message)
    }

    private static func writeZigZag(_ value: Int64, to message: inout [UInt8]) {
        var raw = UInt64(bitPattern: (value << 1) ^ (value >> 63))
        while raw >= 128 {
            message.append(UInt8(raw & 127) | 128)
            raw >>= 7
        }
        message.append(UInt8(raw))
    }
}

enum PlanError: Error, LocalizedError, Equatable {
    case invalidData, changed, expired, rateLimited, loginUnavailable, invalidPhone, invalidCode, denied, server(Int)

    var errorDescription: String? {
        switch self {
        case .invalidData: return "账号服务返回的数据不完整，请重新读取。"
        case .changed: return "当前词书或学习进度正在变化，请稍后刷新。"
        case .expired: return "账号登录已失效，请重新登录。"
        case .rateLimited: return "请求过于频繁，请稍后再试。"
        case .loginUnavailable: return "官方登录流程未能完成，请稍后重试。"
        case .invalidPhone: return "请输入 11 位手机号。"
        case .invalidCode: return "请输入短信中的 6 位验证码。"
        case .denied: return "登录服务未接受请求，请确认手机号、验证码及账号验证状态。"
        case .server(let status): return "百词斩服务返回错误（\(status)）。"
        }
    }

    static func remote(code: Int, message: String) -> Self {
        let normalized = message.lowercased().replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: " ", with: "")
        let expired = ["未登录", "请登录", "登录失效", "重新登录", "登录过期", "notlogin",
                       "unauthorized", "accesstoken", "invalidtoken", "tokenexpired", "tokenisinvalid"]
        if code == 401 || expired.contains(where: normalized.contains) { return .expired }
        if code == 429 { return .rateLimited }
        return .server(code)
    }
}

enum PlanValue: Sendable {
    case number(Int64), boolean(Bool), binary(Data), list([PlanValue]), fields([Int: PlanValue]), other

    func field(_ key: Int) throws -> PlanValue {
        guard case .fields(let fields) = self, let result = fields[key] else { throw PlanError.invalidData }
        return result
    }

    var items: [PlanValue] { get throws {
        guard case .list(let values) = self else { throw PlanError.invalidData }
        return values
    } }

    var integer: Int { get throws {
        guard case .number(let n) = self, let value = Int(exactly: n) else { throw PlanError.invalidData }
        return value
    } }

    var text: String { get throws {
        guard case .binary(let data) = self, let text = String(data: data, encoding: .utf8) else {
            throw PlanError.invalidData
        }
        return text
    } }

    var flag: Bool { get throws {
        guard case .boolean(let flag) = self else { throw PlanError.invalidData }
        return flag
    } }
}

/// Bounded reader for a length-prefixed Thrift CompactProtocol reply. Unknown map
/// and fixed-width fields can be consumed without requiring their application schema.
struct PlanReply {
    static let maximumBytes = 16 * 1024 * 1024
    private let bytes: [UInt8]
    private var index = 0
    private var budget = 1_000_000

    init(_ data: Data) throws {
        guard (5...Self.maximumBytes).contains(data.count) else { throw PlanError.invalidData }
        bytes = Array(data)
    }

    mutating func result(for query: PlanQuery) throws -> PlanValue {
        try result(method: query.method)
    }

    mutating func result(method: String) throws -> PlanValue {
        let length = try take(4).reduce(0) { ($0 << 8) | Int($1) }
        guard length == bytes.count - 4, try byte() == 0x82 else { throw PlanError.invalidData }
        let header = try byte()
        guard header == 0x41 || header == 0x61, try unsigned() == 1,
              try blob() == Data(method.utf8) else { throw PlanError.invalidData }
        let result = try structure(depth: 0)
        guard index == bytes.count else { throw PlanError.invalidData }
        if header == 0x41, let value = result[0] { return value }
        if header == 0x61 {
            throw PlanError.remote(code: (try? result[2]?.integer) ?? -1, message: (try? result[1]?.text) ?? "")
        }
        for value in result.values {
            if case .fields(let error) = value {
                throw PlanError.remote(code: (try? error[3]?.integer) ?? -1, message: (try? error[4]?.text) ?? "")
            }
        }
        throw PlanError.invalidData
    }

    private mutating func byte() throws -> UInt8 {
        guard index < bytes.count else { throw PlanError.invalidData }
        defer { index += 1 }
        return bytes[index]
    }

    private mutating func take(_ count: Int) throws -> ArraySlice<UInt8> {
        guard count >= 0, count <= bytes.count - index else { throw PlanError.invalidData }
        let start = index
        index += count
        return bytes[start..<index]
    }

    private mutating func unsigned() throws -> UInt64 {
        var value: UInt64 = 0
        for shift in stride(from: 0, through: 63, by: 7) {
            let part = try byte()
            guard shift != 63 || part <= 1 else { throw PlanError.invalidData }
            value |= UInt64(part & 127) << shift
            if part & 128 == 0 { return value }
        }
        throw PlanError.invalidData
    }

    private mutating func signed() throws -> Int64 {
        let raw = try unsigned()
        return Int64(bitPattern: raw >> 1) ^ -Int64(raw & 1)
    }

    private mutating func count(upTo limit: Int) throws -> Int {
        let n = try unsigned()
        guard n <= UInt64(limit) else { throw PlanError.invalidData }
        return Int(n)
    }

    private mutating func blob() throws -> Data {
        let size = try count(upTo: bytes.count - index)
        return Data(try take(size))
    }

    private mutating func structure(depth: Int) throws -> [Int: PlanValue] {
        var fields: [Int: PlanValue] = [:]
        var key = 0
        while true {
            let tag = try byte()
            if tag == 0 { return fields }
            let delta = Int(tag >> 4)
            key = delta == 0 ? Int(try signed()) : key + delta
            guard Int16(exactly: key) != nil else { throw PlanError.invalidData }
            fields[key] = try value(tag & 15, depth: depth + 1, inlineBool: true)
        }
    }

    private mutating func value(_ type: UInt8, depth: Int, inlineBool: Bool = false) throws -> PlanValue {
        guard budget > 0, depth < 48 else { throw PlanError.invalidData }
        budget -= 1
        switch type {
        case 1, 2:
            let flag = inlineBool ? type : try byte()
            guard flag == 1 || flag == 2 else { throw PlanError.invalidData }
            return .boolean(flag == 1)
        case 3: return .number(Int64(Int8(bitPattern: try byte())))
        case 4, 5, 6: return .number(try signed())
        case 7: _ = try take(8); return .other
        case 8: return .binary(try blob())
        case 9, 10:
            let tag = try byte()
            let n = tag >> 4 == 15 ? try count(upTo: budget) : Int(tag >> 4)
            guard n <= bytes.count - index else { throw PlanError.invalidData }
            var values: [PlanValue] = []
            for _ in 0..<n { values.append(try value(tag & 15, depth: depth + 1)) }
            return .list(values)
        case 11:
            let n = try count(upTo: budget / 2)
            if n > 0 {
                let types = try byte()
                for _ in 0..<n {
                    _ = try value(types >> 4, depth: depth + 1)
                    _ = try value(types & 15, depth: depth + 1)
                }
            }
            return .other
        case 12: return .fields(try structure(depth: depth))
        case 13: _ = try take(16); return .other
        default: throw PlanError.invalidData
        }
    }
}
