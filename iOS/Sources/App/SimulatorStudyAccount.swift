#if DEBUG && targetEnvironment(simulator)
import Foundation

/// Read-only simulator data for navigation tests. No real session, network or delivery.
struct SimulatorStudyAccount: StudyAccountClient {
    let hasSession = true
    private let largeBacklog = ProcessInfo.processInfo.environment["VOCABULARY_UI_TEST_BACKLOG"] == "1"
    func signOut() {}
    func sendCode(to phone: String) async throws { throw PlanError.denied }
    func signIn(phone: String, code: String) async throws { throw PlanError.denied }
    func write(_ write: PlanWrite) async throws -> PlanValue { throw PlanError.denied }

    static let title = "四级词汇 · 测试数据"
    private static let words = [
        ("voyage", "航行"), ("notice", "注意到"), ("brief", "简短的"), ("steady", "平稳的"),
        ("prepare", "准备"), ("collect", "收集"), ("bridge", "桥梁"), ("patient", "有耐心的"),
        ("travel", "旅行"), ("improve", "改进"), ("focus", "专注"), ("journey", "旅程")
    ]

    @MainActor static func makeSession() -> AccountSession {
        let name = "fixture-" + UUID().uuidString
        var profiles = AccountProfiles()
        profiles.defaults = UserDefaults(suiteName: name)!
        profiles.directory = URL.temporaryDirectory.appending(path: name)
        _ = profiles.activate(phone: "simulator-only")
        return AccountSession(client: SimulatorStudyAccount(), profiles: profiles)
    }

    private var today: Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12))!
    }

    func memoryHistory(book: Int32) async throws -> [MemoryPoint] {
        let history = (0..<5).map { day -> MemoryPoint in
            MemoryPoint(time: Int64(today.timeIntervalSince1970) - Int64(4 - day) * 86400,
                        range010: 4 + day, range1120: 1, range2130: 0, range3140: 1,
                        range4150: 0, range5160: 0, range6170: 0, range7180: 0,
                        range8190: 0, range9199: 0, range100: day / 3, cutCnt: 1)
        }
        return history
    }

    func read(_ query: PlanQuery) async throws -> PlanValue {
        func text(_ string: String) -> PlanValue { .binary(Data(string.utf8)) }
        let words = Self.words
        let count = largeBacklog ? 1422 : words.count
        let info: PlanValue = .fields([1: .number(7), 2: text(Self.title), 3: .number(Int64(count)), 4: .number(10)])
        switch query {
        case .home:
            let progress: PlanValue = .fields([1: .number(largeBacklog ? 30 : 1), 2: .number(0), 4: .list([])])
            return .fields([4: .list([.fields([1: info, 2: progress, 3: .number(6)])])])
        case .plans:
            let active: PlanValue = .fields([1: .number(7), 2: .number(largeBacklog ? 1122 : 11),
                                             4: .number(largeBacklog ? 300 : 10)])
            let other: PlanValue = .fields([1: .number(8), 2: .number(3), 4: .number(10)])
            return .fields([3: .list([active, other])])
        case .booksInfo:
            let other: PlanValue = .fields([1: .number(8), 2: text("六级词汇 · 测试数据"), 3: .number(12)])
            return .fields([1: .list([info, other])])
        case .sync(7):
            return .fields([3: .number(3), 5: .number(Int64(today.timeIntervalSince1970 * 1000)), 6: .number(7)])
        case .roadmap(7), .roadmapElements(7), .roadmapElements(8):
            return .fields([1: .list((1...count).map { .number(Int64($0)) })])
        case .records(7):
            if largeBacklog {
                let rows: [PlanValue] = (1...1122).map { id in
                    .fields([1: .number(Int64(id)), 2: .number(50_000), 3: .boolean(false), 4: .number(4),
                             5: .number(id <= 999 ? 20261209 : 20261210), 6: .number(20261205)])
                }
                return .fields([1: .list(rows), 4: .number(3)])
            }
            let due: [Int64] = [20261209, 20261210, 20261211, 20261211, 20261212, 20261214,
                                20261215, 20261215, 20261217, 20261208, 20270320]
            let rows = due.enumerated().map { index, day -> PlanValue in
                let interval: Int64 = index == 10 ? 100 : 4
                let last: Int64 = index == 5 ? 20261210 : 20261205
                let correct: Int64 = (index == 0 || index == 3) ? 2 : 3
                return .fields([1: .number(Int64(index + 1)), 2: .number(50_000), 3: .boolean(index == 9),
                                4: .number(interval), 5: .number(day), 6: .number(last),
                                8: .number(correct), 9: .number(3), 11: .number(1)])
            }
            return .fields([1: .list(rows), 4: .number(3)])
        case .wordMeta(let keys):
            let values = try keys.map { key -> PlanValue in
                let index = Int(key.topicID) - 1
                guard words.indices.contains(index) else { throw PlanError.invalidData }
                return .fields([1: .fields([1: .number(Int64(key.topicID))]),
                                2: text(words[index].0), 3: text(words[index].1)])
            }
            return .list(values)
        case .topicResource(let key):
            let index = Int(key.topicID) - 1
            guard words.indices.contains(index) else { throw PlanError.invalidData }
            let basic: PlanValue = .fields([2: text(words[index].0), 8: text(words[index].1)])
            if index == 0 {
                let sentence: PlanValue = .fields([4: text("They began a voyage together."), 5: text("他们一起启航了。")])
                return .fields([2: .fields([1: basic, 4: .list([sentence])])])
            }
            return .fields([2: .fields([1: basic])])
        default: throw PlanError.invalidData
        }
    }
}
#endif
