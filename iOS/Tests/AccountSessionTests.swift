import XCTest
@testable import VocabularyPractice

/// A local account model for exercising reads, published rounds and acknowledgements together.
private actor StudyAccountFixture: StudyAccountClient {
    nonisolated let hasSession = true
    nonisolated func signOut() {}
    func sendCode(to phone: String) async throws { throw PlanError.denied }
    func signIn(phone: String, code: String) async throws { throw PlanError.denied }
    func memoryHistory(book: Int32) async throws -> [MemoryPoint] { [] }

    private var current: Int32 = 7
    private var version: Int64 = 1
    private var active: PlanValue?
    private var learningDone: Int64 = 0
    private var updates: [Int32: PlanValue] = [:]
    private var backlog = false
    func useLargeReviewBacklog() { backlog = true }

    func publishExistingReview(_ topics: [Int32]) {
        let rows: [PlanValue] = topics.map { id in
            .fields([1: .number(Int64(id)), 2: .number(2), 3: .number(20261207)])
        }
        active = .fields([1: .binary(Data("existing-review".utf8)), 2: .number(0), 3: .number(3),
                          4: .list(rows), 5: .number(3), 6: .number(20261210)])
    }
    private var slow = false
    private var expire = false
    enum MediaFailure: Equatable, Sendable { case timeout, limited, unavailable, missing, expired, cancelled }
    private var mediaFailure: MediaFailure?
    private(set) var mediaReads = 0
    private var includeSimilarWords = false
    func addSimilarWords() { includeSimilarWords = true }
    func simulateMediaFailure(_ value: MediaFailure) { mediaFailure = value }
    private(set) var reads = 0
    private(set) var starts = 0
    private(set) var finishes = 0
    private(set) var switches = 0

    func delayHome() { slow = true }
    func expireSession() { expire = true }

    private func info(_ id: Int32) -> PlanValue {
        let name = id == 7 ? "大学英语四级" : "大学英语六级"
        return .fields([1: .number(Int64(id)), 2: .binary(Data(name.utf8)), 3: .number(backlog ? 1122 : 12), 4: .number(10)])
    }

    private func oldWord(_ id: Int64, due: Int64) -> PlanValue {
        .fields([1: .number(id), 2: .number(50000), 3: .boolean(false), 4: .number(2),
                 5: .number(due), 6: .number(20261208), 11: .number(2)])
    }

    func read(_ query: PlanQuery) async throws -> PlanValue {
        if expire { throw PlanError.expired }
        switch query {
        case .home:
            reads += 1
            if slow { try await Task.sleep(for: .milliseconds(120)) }
            let progress: PlanValue = .fields([1: .number(1), 2: .number(learningDone),
                                              4: .list(active.map { [$0] } ?? [])])
            return .fields([4: .list([.fields([1: info(current), 2: progress, 3: .number(6)])])])
        case .plans:
            let daily: Int64 = mediaFailure == nil ? 1 : 8
            let entry: PlanValue = .fields([1: .number(Int64(current)), 2: .number(backlog ? 1122 : 2 + learningDone), 4: .number(daily)])
            return .fields([3: .list([entry])])
        case .booksInfo: return .fields([1: .list([info(7), info(8)])])
        case .sync:
            let noon = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12))!
            return .fields([3: .number(version), 5: .number(Int64(noon.timeIntervalSince1970 * 1000)),
                            6: .number(Int64(current))])
        case .records:
            var rows = [Int32(2): oldWord(2, due: 20261210), Int32(3): oldWord(3, due: 20261212)]
            if backlog {
                for id in 1...1122 {
                    rows[Int32(id)] = oldWord(Int64(id), due: id <= 999 ? 20261209 : 20261210)
                }
            }
            for (key, row) in updates { rows[key] = row }
            return .fields([1: .list(Array(rows.values)), 4: .number(version)])
        case .roadmap, .roadmapElements:
            return .fields([1: .list((1...(backlog ? 1122 : 12)).map { .number(Int64($0)) })])
        case .wordMeta(let keys):
            return .list(keys.map { key -> PlanValue in
                .fields([1: .fields([1: .number(Int64(key.topicID))]),
                         2: .binary(Data("word\(key.topicID)".utf8)), 3: .binary(Data("释义\(key.topicID)".utf8))])
            })
        case .topicResource:
            mediaReads += 1
            if mediaReads == 1, let mediaFailure {
                switch mediaFailure {
                case .timeout: throw URLError(.timedOut)
                case .limited: throw PlanError.rateLimited
                case .unavailable: throw PlanError.server(503)
                case .missing: throw PlanError.server(404)
                case .expired: throw PlanError.expired
                case .cancelled: throw CancellationError()
                }
            }
            if includeSimilarWords {
                let refs = [7, 13, 9].map { id -> PlanValue in
                    .fields([1: .number(Int64(id)), 2: .number(2), 3: .binary(Data("word\(id)".utf8))])
                }
                return .fields([5: .list(refs)])
            }
            return .fields([:])
        case .ownedBooks: return .list([])
        default: throw PlanError.invalidData
        }
    }

    func write(_ operation: PlanWrite) async throws -> PlanValue {
        switch operation {
        case .startRound(let start):
            guard active == nil, version == start.version, start.bookID == current else { throw PlanError.changed }
            starts += 1
            let rows = start.rows.map { row -> PlanValue in
                .fields([1: .number(Int64(row.topic)), 2: .number(Int64(row.interval)), 3: .number(Int64(row.updatedDay))])
            }
            let value: PlanValue = .fields([1: .binary(Data("test-\(starts)".utf8)), 2: .number(Int64(start.category)),
                                           3: .number(3), 4: .list(rows), 5: .number(start.mode == .learning ? 1 : 3),
                                           6: .number(Int64(start.day))])
            active = value
            return .fields([1: value])
        case .finishRound(let finish):
            guard active != nil, version == finish.version, finish.round.bookID == current else { throw PlanError.changed }
            finishes += 1
            version += 1
            if finish.round.mode == .learning { learningDone += 1 }
            for row in finish.rows {
                updates[row.topic] = .fields([
                    1: .number(Int64(row.topic)), 2: .number(Int64(finish.stage)), 3: .boolean(false),
                    4: .number(Int64(row.interval)), 5: .number(Int64(row.due)), 6: .number(Int64(finish.day)),
                    7: .number(finish.clock), 8: .number(Int64(row.answer.correct)), 9: .number(Int64(row.answer.attempts)),
                    10: .number(Int64(row.answer.usageMS)), 11: .number(Int64(row.reviewCount))
                ])
            }
            active = nil
            return .fields([3: .number(version)])
        case .selectBook(let id, _, _, _, _):
            switches += 1
            current = id
            throw URLError(.networkConnectionLost)
        default: throw PlanError.denied
        }
    }
}

@MainActor
final class AccountSessionTests: XCTestCase {
    private func withAccount(_ body: (AccountSession, StudyAccountFixture) async throws -> Void) async throws {
        let name = "account-fixture-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let folder = URL.temporaryDirectory.appending(path: name)
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: folder)
        }
        var profiles = AccountProfiles()
        profiles.defaults = defaults
        profiles.directory = folder
        _ = profiles.activate(phone: "local-fixture")
        let client = StudyAccountFixture()
        let account = AccountSession(client: client, profiles: profiles)
        try await body(account, client)
    }

    func testLearningThenReviewRefreshesBothGroupsAndNeverDoubleSubmits() async throws {
        try await withAccount { account, client in
            await account.refresh()
            let store = try XCTUnwrap(account.profileStore)
            let initial = try XCTUnwrap(account.plan)
            XCTAssertEqual(initial.book?.learning, PlanGroups(done: 0, total: 1))
            XCTAssertEqual(initial.book?.review, PlanGroups(done: 0, total: 1))
            for mode in [StudyMode.learning, .review] {
                let plan = try XCTUnwrap(account.plan)
                let opened = try await account.prepareGroup(mode, expected: plan, store: store)
                let roundID = try XCTUnwrap(opened)
                let expectedTopics: [Int32] = mode == .learning ? [1] : [2]
                XCTAssertEqual(store.state.round?.topics, expectedTopics)
                for _ in 0..<3 {
                    guard let prompt = store.state.round?.current else { break }
                    let word = try XCTUnwrap(store.state.word(withID: prompt.wordID, in: roundID))
                    store.answer(prompt.kind.selectsEnglish ? word.text : word.meaning, roundID: roundID)
                    store.advance(roundID: roundID)
                }
                let receipt = try XCTUnwrap(store.state.receipts.last)
                XCTAssertNil(account.plan?.continuation(after: receipt, at: .now))
                let leavingSheet = Task { await account.sync(receipt, store: store) }
                let fromHome = Task { await account.sync(receipt, store: store) }
                leavingSheet.cancel()
                let synced = await leavingSheet.value
                let shared = await fromHome.value
                XCTAssertTrue(synced, account.syncReport ?? "")
                XCTAssertTrue(shared, account.syncReport ?? "")
                let duplicate = await account.sync(receipt, store: store)
                XCTAssertTrue(duplicate)
                XCTAssertTrue(store.state.pendingSync.isEmpty)
                XCTAssertEqual(account.plan?.book?.learning, PlanGroups(done: 1, total: 1))
                XCTAssertEqual(account.plan?.book?.review, PlanGroups(done: mode == .review ? 1 : 0, total: 1))
                XCTAssertEqual(account.bookProgress?.first?.learned, 3)
                let confirmed = try XCTUnwrap(store.state.receipts.last)
                let summary = try XCTUnwrap(account.plan?.refreshedBook(after: confirmed, at: .now))
                XCTAssertEqual(summary.learning, PlanGroups(done: 1, total: 1))
                XCTAssertEqual(summary.review, PlanGroups(done: mode == .review ? 1 : 0, total: 1))
                let next = account.plan?.continuation(after: confirmed, at: .now)
                if mode == .learning { XCTAssertEqual(next, .review) } else { XCTAssertNil(next) }
            }
            let starts = await client.starts
            let finishes = await client.finishes
            XCTAssertEqual(starts, 2)
            XCTAssertEqual(finishes, 2)
            XCTAssertTrue(try XCTUnwrap(account.plan).selection.due.isEmpty)
            XCTAssertNil(account.nextPracticeGroup(.review, in: store, at: .now))
            let plan = try XCTUnwrap(account.plan)
            XCTAssertEqual(plan.extraRecallTopics(at: .now), [3])
            let extra = try await account.memoryWords(book: plan.bookId, topics: plan.extraRecallTopics(at: .now))
            XCTAssertEqual(extra.map(\.key.topicID), [3])
            let afterExtra = await client.starts
            XCTAssertEqual(afterExtra, 2)
        }
    }

    func testPublishedReviewWinsOverLocalOrderWithoutStartingAnotherGroup() async throws {
        try await withAccount { account, client in
            await client.useLargeReviewBacklog()
            let published: [Int32] = [35, 2, 18, 14, 79, 9, 65, 4, 111, 33]
            await client.publishExistingReview(published)
            await account.refresh()
            let store = try XCTUnwrap(account.profileStore)
            let plan = try XCTUnwrap(account.plan)
            XCTAssertEqual(Array(plan.selection.due.prefix(10)), (1...10).map { Int32($0) })
            XCTAssertEqual(plan.nextReviewGroup(at: .now)?.topics, published)
            let opened = try await account.prepareGroup(.review, expected: plan, store: store)
            let id = try XCTUnwrap(opened)
            let round = try XCTUnwrap(store.state.round)
            XCTAssertEqual(round.nativeRound?.id, "existing-review")
            XCTAssertEqual(round.topics, published)
            let visible = round.prompts.prefix(10).compactMap { store.state.word(withID: $0.wordID, in: id)?.topicID }
            XCTAssertEqual(visible, published)
            let starts = await client.starts
            let finishes = await client.finishes
            XCTAssertEqual(starts, 0)
            XCTAssertEqual(finishes, 0)
        }
    }

    func testOpeningAndSettlingAnOverdueGroupAboveOneHundredGroups() async throws {
        try await withAccount { account, client in
            await client.useLargeReviewBacklog()
            await account.refresh()
            let store = try XCTUnwrap(account.profileStore)
            let plan = try XCTUnwrap(account.plan)
            XCTAssertEqual(plan.book?.review, PlanGroups(done: 0, total: 113))
            XCTAssertEqual(plan.selection.overdueCount, 999)
            let opened = try await account.prepareGroup(.review, expected: plan, store: store)
            let id = try XCTUnwrap(opened)
            XCTAssertEqual(store.state.round?.topics, (1...10).map { Int32($0) })
            for _ in 0..<20 {
                guard let prompt = store.state.round?.current else { break }
                let word = try XCTUnwrap(store.state.word(withID: prompt.wordID, in: id))
                let english = prompt.kind == .spelling || prompt.kind.selectsEnglish
                store.answer(english ? word.text : word.meaning, roundID: id)
                store.advance(roundID: id)
            }
            let receipt = try XCTUnwrap(store.state.receipts.last)
            let synced = await account.sync(receipt, store: store)
            XCTAssertTrue(synced, account.syncReport ?? "")
            let after = try XCTUnwrap(account.plan)
            XCTAssertEqual(after.book?.review, PlanGroups(done: 1, total: 113))
            XCTAssertEqual(after.selection.due.count, 1112)
            XCTAssertEqual(after.selection.overdueCount, 989)
            XCTAssertEqual(account.nextPracticeGroup(.review, in: store, at: .now)?.topics,
                           (11...20).map { Int32($0) })
            let starts = await client.starts
            let finishes = await client.finishes
            XCTAssertEqual(starts, 1)
            XCTAssertEqual(finishes, 1)
        }
    }

    func testReviewUsesCardReferencesWithoutAddingCandidatesToProgressOrSubmissions() async throws {
        try await withAccount { account, client in
            await client.addSimilarWords()
            await account.refresh()
            let plan = try XCTUnwrap(account.plan)
            let store = try XCTUnwrap(account.profileStore)
            let opened = try await account.prepareGroup(.review, expected: plan, store: store)
            let id = try XCTUnwrap(opened)
            let round = try XCTUnwrap(store.state.round)
            XCTAssertEqual(round.topics, [2])
            XCTAssertEqual(store.state.words.compactMap(\.topicID), [2])
            XCTAssertEqual(round.current?.distractors.compactMap(\.topic), [7, 13, 9])
            XCTAssertEqual(Set(try XCTUnwrap(round.current).choices), ["释义2", "释义7", "释义13", "释义9"])
            XCTAssertEqual(store.state.optionCoverage(for: .review, bookID: plan.bookId)?.withSimilar, 1)
            XCTAssertNil(store.state.optionCoverage(for: .learning, bookID: plan.bookId))
            store.answer("释义2", roundID: id)
            let receipt = try XCTUnwrap(store.advance(roundID: id))
            XCTAssertEqual(receipt.topics, [2])
            XCTAssertEqual(receipt.answers?.map(\.topic), [2])
            XCTAssertEqual(store.state.progress.count, 1)
            let synced = await account.sync(receipt, store: store)
            XCTAssertTrue(synced)
        }
    }

    func testMediaOutageKeepsOfficialWordsInOrderAndDoesNotRetryEveryWord() async throws {
        for failure in [StudyAccountFixture.MediaFailure.timeout, .limited, .unavailable, .missing] {
            try await withAccount { account, client in
                await client.simulateMediaFailure(failure)
                await account.refresh()
                let plan = try XCTUnwrap(account.plan)
                let store = try XCTUnwrap(account.profileStore)
                let id = try await account.prepareGroup(.learning, expected: plan, store: store)
                XCTAssertNotNil(id)
                let round = try XCTUnwrap(store.state.round)
                let topics = try XCTUnwrap(round.topics)
                XCTAssertEqual(topics, [1, 4, 5, 6, 7, 8, 9, 10])
                let loaded = round.wordIDs.compactMap { store.state.word(withID: $0, in: round.id)?.topicID }
                XCTAssertEqual(loaded, topics)
                let reads = await client.mediaReads
                XCTAssertEqual(reads, failure == .missing ? 8 : 1)
                XCTAssertTrue(account.signedIn)
                XCTAssertFalse(account.busy)
            }
        }
    }

    func testMediaExpiryAndCancellationDoNotOpenAnIncompleteRound() async throws {
        for failure in [StudyAccountFixture.MediaFailure.expired, .cancelled] {
            try await withAccount { account, client in
                await client.simulateMediaFailure(failure)
                await account.refresh()
                let plan = try XCTUnwrap(account.plan)
                let store = try XCTUnwrap(account.profileStore)
                do {
                    _ = try await account.prepareGroup(.learning, expected: plan, store: store)
                    XCTFail("Unexpectedly opened an interrupted group")
                } catch PlanError.expired {
                    XCTAssertEqual(failure, .expired)
                } catch is CancellationError {
                    XCTAssertEqual(failure, .cancelled)
                }
                let reads = await client.mediaReads
                XCTAssertEqual(reads, 1)
                XCTAssertNil(store.state.round)
                XCTAssertEqual(account.signedIn, failure != .expired)
                XCTAssertFalse(account.busy)
            }
        }
    }

    func testReadOnlyBookPreviewAndLostSwitchReplyAreSafe() async throws {
        try await withAccount { account, client in
            await account.refresh()
            await account.refreshBooks()
            let book = try XCTUnwrap(account.officialBooks.last)
            let sample = try await account.previewWords(for: book)
            XCTAssertEqual(sample.compactMap(\.topicID), Array(1...10))
            let before = await client.switches
            XCTAssertEqual(before, 0)
            XCTAssertEqual(account.plan?.bookId, 7)
            let confirmed = await account.selectOfficialBook(book)
            XCTAssertTrue(confirmed)
            XCTAssertEqual(account.plan?.bookId, 8)
            let repeated = await account.selectOfficialBook(book)
            XCTAssertTrue(repeated)
            let after = await client.switches
            XCTAssertEqual(after, 1)
        }
    }

    func testTwoReadersShareTheSameRefreshEvenWhenOneLeavesThenExpiryClearsState() async throws {
        try await withAccount { account, client in
            await client.delayHome()
            let first = Task { await account.refresh() }
            let second = Task { await account.refresh() }
            first.cancel()
            await first.value
            await second.value
            let count = await client.reads
            XCTAssertEqual(count, 1)
            XCTAssertTrue(account.planIsCurrent)
            await account.refreshBooks()
            XCTAssertEqual(account.bookProgress?.count, 1)
            await client.expireSession()
            await account.refresh()
            XCTAssertFalse(account.signedIn)
            XCTAssertNil(account.profileStore)
            XCTAssertNil(account.plan)
            XCTAssertNil(account.bookProgress)
            XCTAssertTrue(account.officialBooks.isEmpty)
        }
    }
}
