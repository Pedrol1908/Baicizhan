import Foundation
import Observation

@MainActor
@Observable
final class AccountSession {
    private let client: AccountClient
    private let profiles: AccountProfiles
    private(set) var profileStore: StudyStore?
    @ObservationIgnored private var rounds: NativeRoundService?
    private var refreshedPlan = false
    var planIsCurrent: Bool {
        guard signedIn, refreshedPlan, let plan else { return false }
        return plan.studyDay(at: .now) == plan.studyDay(at: plan.readAt)
    }

    private(set) var signedIn: Bool
    private(set) var plan: AccountPlan?
    private(set) var busy = false
    private(set) var message: String?
    private(set) var sentTo: String?
    private(set) var resendAfter = Date.distantPast
    private(set) var syncReport: String?
    @ObservationIgnored private var refreshPending = false

    init(client: AccountClient = AccountClient(), profiles: AccountProfiles = AccountProfiles()) {
        self.client = client
        self.profiles = profiles
        signedIn = false
        if client.hasSession, let identity = profiles.current {
            bind(identity)
        } else {
            // Old versions never attached an owner to the system cookie jar.
            client.signOut()
            profiles.deactivate()
        }
    }

    private func bind(_ identity: String) {
        profileStore = profiles.store(for: identity)
        rounds = NativeRoundService(client: client, journalDirectory: profiles.folder(for: identity))
        signedIn = true
    }

    func sendCode(to phone: String) async {
        guard !signedIn, !busy, Date.now >= resendAfter else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            try await client.sendCode(to: phone)
            sentTo = phone
            resendAfter = Date.now.addingTimeInterval(60)
        } catch { show(error) }
    }

    func signIn(phone: String, code: String) async {
        guard !signedIn, !busy, phone == sentTo else { return }
        busy = true
        message = nil
        do {
            try await client.signIn(phone: phone, code: code)
            bind(profiles.activate(phone: phone))
            sentTo = nil
        } catch { show(error) }
        busy = false
        if signedIn { await refresh() }
    }

    func refresh() async {
        guard signedIn else { return }
        if busy {
            refreshPending = true
            return
        }
        busy = true
        defer { busy = false }
        repeat {
            refreshPending = false
            message = nil
            await loadPlan()
        } while refreshPending && signedIn && message == nil
    }

    private func loadPlan() async {
        guard let owner = profileStore else { return }
        refreshedPlan = false
        do {
            let snapshot = try await AccountPlanReader(read: client.read).load()
            guard owner === profileStore else { return }
            plan = snapshot
            refreshedPlan = true
        }
        catch PlanError.expired {
            clearAccount()
            message = PlanError.expired.localizedDescription
        } catch { show(error) }
    }

    private(set) var officialBooks: [OfficialBook] = []
    private(set) var bookProgress: [AccountBookProgress]?
    private(set) var booksReadAt: Date?
    private(set) var catalogRead = false
    private(set) var catalogUnavailable = false
    private(set) var progressUnavailable = false
    @ObservationIgnored private var booksTask: Task<Void, Never>?
    @ObservationIgnored private var roadmapCache: [Int32: [OfficialRoadmapTopic]] = [:]

    /// Coalesce simultaneous reads. After an acknowledged write, discard any pre-write response.
    func refreshBooks(afterWrite: Bool = false) async {
        guard let owner = profileStore, signedIn else { return }
        if let booksTask {
            if afterWrite { booksTask.cancel() } else { await booksTask.value; return }
        }
        let task = Task {
            async let catalog: Void = readCatalog(for: owner)
            async let counts: Void = readBookProgress(for: owner)
            _ = await (catalog, counts)
            if !Task.isCancelled, profileStore === owner { booksTask = nil }
        }
        booksTask = task
        await task.value
    }

    private func readCatalog(for owner: StudyStore) async {
        do {
            let books = try await OfficialLibraryService(read: client.read).books()
            guard !Task.isCancelled, profileStore === owner else { return }
            officialBooks = books
            catalogRead = true
            catalogUnavailable = false
        } catch {
            guard !Task.isCancelled, profileStore === owner else { return }
            officialBooks = []
            catalogUnavailable = true
        }
    }

    private func readBookProgress(for owner: StudyStore) async {
        do {
            let counts = try await OfficialLibraryService(read: client.read).bookProgress()
            guard !Task.isCancelled, profileStore === owner else { return }
            bookProgress = counts
            progressUnavailable = false
            booksReadAt = .now
        } catch {
            guard !Task.isCancelled, profileStore === owner else { return }
            bookProgress = nil
            booksReadAt = nil
            progressUnavailable = true
            if (error as? PlanError) == .expired {
                clearAccount()
                message = PlanError.expired.localizedDescription
            }
        }
    }

    func memoryHistory(book: Int32) async throws -> [MemoryPoint] {
        guard signedIn, plan?.bookId == book else { throw PlanError.changed }
        return try await client.memoryHistory(book: book)
    }

    func memoryWords(book: Int32, topics: [Int32]) async throws -> [OfficialWordMeta] {
        guard let owner = profileStore, plan?.bookId == book else { throw PlanError.changed }
        let service = OfficialLibraryService(read: client.read)
        var keys = roadmapCache[book]
        if keys == nil {
            keys = try await service.roadmap(bookID: book)
            try Task.checkCancellation()
            guard profileStore === owner, plan?.bookId == book else { throw PlanError.changed }
            roadmapCache[book] = keys
        }
        let selected = Set(topics)
        return try await service.wordMeta((keys ?? []).filter { selected.contains($0.topicID) })
    }

    var listening: ExamAudioService { ExamAudioService(read: client.read) }

    /// Loads the exact group topics and their complete official cards. This is
    /// intentionally group-sized: asking the server for every topic in a
    /// 3000-word book at once is rejected by the word-list RPC.
    func loadGroupWords(for group: AccountStudyGroup) async throws -> [VocabularyWord] {
        guard signedIn else { throw PlanError.expired }
        let service = OfficialLibraryService(read: client.read)
        var keys = roadmapCache[group.bookID]
        if keys == nil {
            keys = try await service.roadmap(bookID: group.bookID)
            roadmapCache[group.bookID] = keys
        }
        let byTopic = Dictionary((keys ?? []).map { ($0.topicID, $0) }, uniquingKeysWith: { first, _ in first })
        let selectedKeys = group.topics.compactMap { byTopic[$0] }
        guard selectedKeys.count == group.topics.count else { throw PlanError.invalidData }

        let meta = try await service.wordMeta(selectedKeys)
        let metaByTopic = Dictionary(meta.map { ($0.key.topicID, $0) }, uniquingKeysWith: { first, _ in first })
        guard selectedKeys.allSatisfy({ metaByTopic[$0.topicID] != nil }) else { throw PlanError.invalidData }

        var result: [VocabularyWord] = []
        for key in selectedKeys {
            let resource = try? await service.resource(for: key)
            let item = metaByTopic[key.topicID]
            let word = resource?.word ?? item?.word ?? ""
            guard !word.isEmpty else { throw PlanError.invalidData }
            let meaning = (resource?.meaning.isEmpty == false ? resource?.meaning : item?.meaning) ?? ""
            result.append(VocabularyWord(
                text: word, meaning: meaning,
                example: resource?.sentence, topicID: key.topicID,
                phoneticUS: resource?.phoneticUS, phoneticUK: resource?.phoneticUK,
                audioUS: resource?.audioUS ?? resolvedMediaURL(item?.accentUSAAudio),
                audioUK: resource?.audioUK,
                exampleTranslation: resource?.sentenceTranslation,
                imageURL: resource?.imageURL,
                sentenceAudioURL: resource?.sentenceAudioURL
            ))
        }
        return result
    }

    /// Loads the words of one official book from its roadmap and word-list metadata.
    func loadOfficialWords(_ book: OfficialBook) async throws -> [VocabularyWord] {
        guard signedIn else { throw PlanError.expired }
        let service = OfficialLibraryService(read: client.read)
        return try await service.words(for: book)
    }

    private func resolvedMediaURL(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        if value.hasPrefix("http://") || value.hasPrefix("https://") { return value }
        return "https://7n.bczcdn.com" + (value.hasPrefix("/") ? value : "/" + value)
    }

    /// Switches the account's current book through UserStudyApiService.select_book.
    func selectOfficialBook(_ book: OfficialBook) async -> Bool {
        guard signedIn, !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            let daily = max(1, plan?.book?.dailyNew ?? 10)
            _ = try await client.write(.selectBook(
                book: book.id, dailyPlanCount: Int32(daily), reviewPlanCount: 30,
                mode: -1, groupCount: 0
            ))
            roadmapCache.removeAll()
            async let books: Void = refreshBooks(afterWrite: true)
            await loadPlan()
            await books
            return plan?.bookId == book.id
        } catch {
            show(error)
            return false
        }
    }

    func openGroup(_ mode: StudyMode, expected: AccountPlan, store: StudyStore) async throws -> AccountStudyGroup {
        guard signedIn, !busy, profileStore === store, planIsCurrent,
              let rounds, let current = plan, current.bookId == expected.bookId,
              current.studyDayNumber(at: .now) == expected.studyDayNumber(at: expected.readAt),
              let day = Int32(exactly: current.studyDayNumber(at: .now)) else { throw PlanError.changed }
        busy = true
        defer { busy = false }
        let proposed = current.nextGroup(mode, at: .now)
        let published = proposed?.nativeRound
        let expectedID = published?.id ?? (proposed == nil ? store.state.activeRound(mode)?.nativeRound?.id : nil)
        let round = try await rounds.open(bookID: expected.bookId, mode: mode, expectedDay: day,
                                          proposedTopics: proposed?.topics ?? [], expectedRoundID: expectedID)
        guard profileStore === store, round.bookID == expected.bookId, round.mode == mode,
              round.day == day || round == published else { throw PlanError.changed }
        return AccountStudyGroup(mode: mode, topics: round.topics, bookID: round.bookID,
                                 studyDay: round.day, nativeRound: round)
    }

    func sync(_ receipt: StudyReceipt, store: StudyStore) async -> Bool {
        guard signedIn, profileStore === store, !busy, let rounds,
              let saved = store.state.receipts.first(where: { $0.id == receipt.id }) else { return false }
        if saved.synced == true { return true }
        guard let round = saved.nativeRound, let answers = saved.answers, let combo = saved.combo,
              saved.bookID == round.bookID, saved.mode == round.mode,
              saved.topics == round.topics, saved.studyDay == round.day else {
            syncReport = "该组缺少可核对的账号轮次，完成记录保存在本机。"
            return false
        }
        busy = true
        defer { busy = false }
        do {
            try await rounds.finish(round: round, answers: answers, combo: combo)
            guard profileStore === store else { return false }
            async let books: Void = refreshBooks(afterWrite: true)
            store.markSynced(saved.id, synced: true)
            guard store.state.receipts.first(where: { $0.id == saved.id })?.synced == true else {
                syncReport = "服务器已确认，本机同步标记尚未保存。"
                return false
            }
            await loadPlan()
            await books
            syncReport = refreshedPlan ? "本组已同步，已重新读取今日计划。" : "本组已同步，今日计划待读取。"
            return true
        } catch {
            if (error as? PlanError) == .expired { clearAccount() }
            syncReport = "本组同步待核对：" + error.localizedDescription
            return false
        }
    }

    func signOut() {
        guard !busy else { return }
        clearAccount()
        message = nil
        syncReport = nil
    }

    private func clearAccount() {
        client.signOut()
        profiles.deactivate()
        profileStore = nil
        rounds = nil
        refreshedPlan = false
        roadmapCache.removeAll()
        booksTask?.cancel()
        booksTask = nil
        officialBooks = []
        bookProgress = nil
        booksReadAt = nil
        catalogRead = false
        catalogUnavailable = false
        progressUnavailable = false
        refreshPending = false
        resendAfter = .distantPast
        signedIn = false
        plan = nil
        sentTo = nil
    }

    private func show(_ error: Error) {
        if let error = error as? PlanError {
            message = error.localizedDescription
            if error == .rateLimited { resendAfter = .now.addingTimeInterval(60) }
        } else if let error = error as? URLError {
            if error.code != .cancelled { message = "连接百词斩失败（\(error.errorCode)），请稍后重试。" }
        } else if !(error is CancellationError) {
            message = "暂时无法读取响应，请稍后重试。"
        }
    }
}
