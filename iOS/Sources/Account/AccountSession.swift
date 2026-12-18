import Foundation
import Observation

@MainActor
@Observable
final class AccountSession {
    private let client: any StudyAccountClient
    private let profiles: AccountProfiles
    private(set) var profileStore: StudyStore?
    @ObservationIgnored private var rounds: NativeRoundService?
    private var refreshedPlan = false
    var planIsCurrent: Bool {
        guard signedIn, refreshedPlan, let plan else { return false }
        return plan.isCurrent(at: .now)
    }

    private(set) var signedIn: Bool
    private(set) var plan: AccountPlan?
    private(set) var busy = false
    private(set) var message: String?
    private(set) var sentTo: String?
    private(set) var resendAfter = Date.distantPast
    private(set) var syncReport: String?
    @ObservationIgnored private var planTask: Task<Void, Never>?
    @ObservationIgnored private var delivery: (id: UUID, task: Task<Bool, Never>)?

    init(client: any StudyAccountClient = AccountClient(), profiles: AccountProfiles = AccountProfiles()) {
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
        syncReport = nil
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
        if let planTask {
            await planTask.value
            return
        }
        guard !busy else { return }
        busy = true
        defer { planTask = nil; busy = false }
        // Navigation cancels the calling view task. Finish this shared account read
        // even if the originating screen has just been replaced by the word list.
        let task = Task { await self.loadPlan() }
        planTask = task
        await task.value
    }

    private func loadPlan() async {
        guard let owner = profileStore else { return }
        message = nil
        do {
            let snapshot = try await AccountPlanReader(read: client.read).load()
            guard owner === profileStore else { return }
            if snapshot.bookId != plan?.bookId || snapshot.topics != plan?.topics {
                roadmapCache.removeAll()
            }
            plan = snapshot
            refreshedPlan = true
        } catch {
            guard owner === profileStore else { return }
            refreshedPlan = false
            if (error as? PlanError) == .expired { clearAccount() }
            show(error)
        }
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
            owner.training.update(backgroundSave: true) { $0.sample(counts, at: .now) }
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
        guard let owner = profileStore, plan?.bookId == book else { throw PlanError.changed }
        let points = try await client.memoryHistory(book: book)
        try Task.checkCancellation()
        guard profileStore === owner, plan?.bookId == book else { throw PlanError.changed }
        return points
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
        let metadata = try await service.wordMeta((keys ?? []).filter { selected.contains($0.topicID) })
        try Task.checkCancellation()
        guard profileStore === owner, plan?.bookId == book else { throw PlanError.changed }
        if metadata.count != selected.count { roadmapCache[book] = nil }
        return metadata
    }

    func memoryCard(book: Int32, topic: Int32, known: OfficialWordMeta?) async throws -> VocabularyWord {
        guard let owner = profileStore, plan?.bookId == book, plan?.topics.contains(topic) == true else {
            throw PlanError.changed
        }
        var item = known
        if item?.key.topicID != topic || roadmapCache[book] == nil {
            item = try await memoryWords(book: book, topics: [topic]).first
        }
        guard let meta = item, meta.key.topicID == topic,
              let key = roadmapCache[book]?.first(where: { $0.topicID == topic }) else {
            throw PlanError.invalidData
        }
        let resource = try await OfficialLibraryService(read: client.read).resource(for: key)
        try Task.checkCancellation()
        guard profileStore === owner, plan?.bookId == book, plan?.topics.contains(topic) == true else {
            throw PlanError.changed
        }
        return meta.wordCard(resource: resource)
    }

    var listening: ExamAudioService { ExamAudioService(read: client.read) }

    /// Loads the exact group topics and their complete official cards. This is
    /// intentionally group-sized: asking the server for every topic in a
    /// 3000-word book at once is rejected by the word-list RPC.
    private func loadGroupWords(for group: AccountStudyGroup) async throws -> (words: [VocabularyWord], options: StudyOptionPool) {
        guard let owner = profileStore, plan?.bookId == group.bookID else { throw PlanError.changed }
        let service = OfficialLibraryService(read: client.read)
        var keys = roadmapCache[group.bookID]
        if keys == nil {
            keys = try await service.roadmap(bookID: group.bookID)
            try Task.checkCancellation()
            guard profileStore === owner, plan?.bookId == group.bookID else { throw PlanError.changed }
            roadmapCache[group.bookID] = keys
        }
        let byTopic = Dictionary((keys ?? []).map { ($0.topicID, $0) }, uniquingKeysWith: { first, _ in first })
        let selectedKeys = group.topics.compactMap { byTopic[$0] }
        guard selectedKeys.count == group.topics.count else {
            roadmapCache[group.bookID] = nil
            throw PlanError.invalidData
        }

        let meta = try await service.wordMeta(selectedKeys)
        let metaByTopic = Dictionary(meta.map { ($0.key.topicID, $0) }, uniquingKeysWith: { first, _ in first })
        guard selectedKeys.allSatisfy({ metaByTopic[$0.topicID] != nil }) else { throw PlanError.invalidData }

        var result: [VocabularyWord] = []
        var similar: [Int32: [OfficialSimilarWord]] = [:]
        var mediaUnavailable = false
        for key in selectedKeys {
            try Task.checkCancellation()
            guard profileStore === owner, let item = metaByTopic[key.topicID] else { throw PlanError.changed }
            var resource: OfficialWordResource?
            if !mediaUnavailable {
                do {
                    resource = try await service.resource(for: key, fallbackWord: item.word)
                } catch let problem as PlanError {
                    switch problem {
                    case .expired, .changed, .denied:
                        throw problem
                    case .rateLimited, .server(429):
                        mediaUnavailable = true
                    case .server(let code) where (500...599).contains(code):
                        mediaUnavailable = true
                    default:
                        break // A missing or malformed card need not hide other cards.
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch let failure as URLError {
                    if failure.code == .cancelled { throw CancellationError() }
                    // The full group already has official text. Avoid one timeout
                    // per optional resource when the connection has dropped.
                    mediaUnavailable = true
                } catch {
                    try Task.checkCancellation()
                }
            }
            if let resource, !resource.similarWords.isEmpty { similar[key.topicID] = resource.similarWords }
            result.append(item.wordCard(resource: resource))
        }
        guard profileStore === owner, plan?.bookId == group.bookID else { throw PlanError.changed }
        let options = try await service.studyOptions(
            for: result, similar: similar, roadmap: keys ?? [],
            cached: owner.state.words.filter { $0.bookID == group.bookID },
            style: owner.state.distractorStyle(for: group.mode), allowFetch: !mediaUnavailable,
            recentTopics: Set(owner.state.recentDistractors(bookID: group.bookID).compactMap(\.topic))
        )
        guard profileStore === owner, plan?.bookId == group.bookID else { throw PlanError.changed }
        return (result, options)
    }

    /// Loads the words of one official book from its roadmap and word-list metadata.
    func loadOfficialWords(_ book: OfficialBook) async throws -> [VocabularyWord] {
        guard signedIn else { throw PlanError.expired }
        let service = OfficialLibraryService(read: client.read)
        return try await service.words(for: book)
    }

    /// Preview is deliberately read-only and loads at most one metadata page.
    func previewWords(for book: OfficialBook) async throws -> [VocabularyWord] {
        guard let owner = profileStore, signedIn, officialBooks.contains(where: { $0.id == book.id }) else {
            throw PlanError.changed
        }
        let service = OfficialLibraryService(read: client.read)
        let route = try await service.roadmap(bookID: book.id)
        try Task.checkCancellation()
        guard profileStore === owner else { throw PlanError.changed }
        let page = try await service.wordMeta(Array(route.prefix(10)))
        try Task.checkCancellation()
        guard profileStore === owner else { throw PlanError.changed }
        if !route.isEmpty && page.isEmpty { throw PlanError.invalidData }
        return page.map { $0.wordCard() }
    }

    /// Switches the account's current book through UserStudyApiService.select_book.
    func selectOfficialBook(_ book: OfficialBook) async -> Bool {
        guard signedIn, !busy, let owner = profileStore, planIsCurrent,
              officialBooks.contains(where: { $0.id == book.id }) else { return false }
        if plan?.bookId == book.id { return true }
        busy = true
        defer { busy = false }
        do {
            let daily = max(1, plan?.book?.dailyNew ?? 10)
            _ = try await client.write(.selectBook(
                book: book.id, dailyPlanCount: Int32(daily), reviewPlanCount: 30,
                mode: -1, groupCount: 0
            ))
            guard profileStore === owner else { return false }
            roadmapCache.removeAll()
            refreshedPlan = false
            async let books: Void = refreshBooks(afterWrite: true)
            await loadPlan()
            await books
            return planIsCurrent && plan?.bookId == book.id
        } catch {
            guard profileStore === owner else { return false }
            if (error as? PlanError) == .expired {
                clearAccount()
                show(error)
                return false
            }
            // If the reply was lost, first check which book the account is using.
            refreshedPlan = false
            await loadPlan()
            guard profileStore === owner else { return false }
            if planIsCurrent && plan?.bookId == book.id {
                await refreshBooks(afterWrite: true)
                return profileStore === owner
            }
            if message == nil { show(error) }
            return false
        }
    }

    /// Keep one gate from the server's opening check through the last card read.
    /// A periodic refresh cannot replace the plan or invalidate the presentation mid-load.
    func prepareGroup(_ mode: StudyMode, expected: AccountPlan, store: StudyStore) async throws -> UUID? {
        let now = Date.now
        guard !busy, let rounds, let current = plan, current.bookId == expected.bookId,
              current.selection.today == expected.selection.today, current.recordVersion == expected.recordVersion,
              let day = Int32(exactly: current.selection.today),
              let proposed = nextPracticeGroup(mode, in: store, at: now) else { throw PlanError.changed }
        busy = true
        defer { busy = false }
        do {
            let round = try await rounds.open(bookID: current.bookId, mode: mode, expectedDay: day,
                                              proposedTopics: proposed.topics, expectedRoundID: proposed.nativeRound?.id)
            guard profileStore === store, round.bookID == current.bookId, round.mode == mode,
                  round.day == day || round == proposed.nativeRound else { throw PlanError.changed }
            let group = AccountStudyGroup(mode: mode, topics: round.topics, bookID: round.bookID,
                                          studyDay: round.day, nativeRound: round)
            try Task.checkCancellation()
            guard canPresentPracticeGroup(group, in: store) else { throw PlanError.changed }
            if store.state.activeRound(for: group) != nil { return store.resume(group: group) }
            let materials = try await loadGroupWords(for: group)
            try Task.checkCancellation()
            guard canPresentPracticeGroup(group, in: store) else { throw PlanError.changed }
            return store.begin(group, words: materials.words, optionPool: materials.options)
        } catch {
            if (error as? PlanError) == .expired, profileStore === store {
                clearAccount()
                show(error)
            }
            throw error
        }
    }

    func sync(_ receipt: StudyReceipt, store: StudyStore) async -> Bool {
        guard signedIn, profileStore === store, let rounds,
              let saved = store.state.receipts.first(where: { $0.id == receipt.id }) else { return false }
        if let delivery, delivery.id == saved.id { return await delivery.task.value }
        if saved.synced == true { return true }
        guard !busy else { return false }
        guard let round = saved.nativeRound, let answers = saved.answers, let combo = saved.combo,
              saved.bookID == round.bookID, saved.mode == round.mode,
              saved.topics == round.topics, saved.studyDay == round.day else {
            syncReport = "该组缺少可核对的账号轮次，完成记录保存在本机。"
            return false
        }
        busy = true
        syncReport = nil
        defer { delivery = nil; busy = false }
        // The account owns delivery. Dismissing a result sheet must not cancel it
        // between the journal write and the server's acknowledgement.
        let task = Task {
            await self.deliver(saved, round: round, answers: answers, combo: combo, rounds: rounds, store: store)
        }
        delivery = (saved.id, task)
        return await task.value
    }

    private func deliver(_ saved: StudyReceipt, round: NativeRound, answers: [NativeWordAnswer],
                         combo: Int, rounds: NativeRoundService, store: StudyStore) async -> Bool {
        guard profileStore === store else { return false }
        do {
            try await rounds.finish(round: round, answers: answers, combo: combo)
            guard profileStore === store else { return false }
            refreshedPlan = false
            async let books: Void = refreshBooks(afterWrite: true)
            store.markSynced(saved.id, synced: true)
            if store.state.receipts.contains(where: { $0.id == saved.id && $0.synced == true }) {
                store.training.update(backgroundSave: true) { $0.lastSync = .now }
            }
            guard store.state.receipts.first(where: { $0.id == saved.id })?.synced == true else {
                syncReport = "服务器已确认，本机同步标记尚未保存。"
                return false
            }
            await loadPlan()
            await books
            guard profileStore === store else { return false }
            syncReport = refreshedPlan ? "本组已同步，已重新读取今日计划。" : "本组已同步，今日计划待读取。"
            return true
        } catch {
            guard profileStore === store else { return false }
            if (error as? PlanError) == .expired {
                clearAccount()
                show(error)
                return false
            }
            syncReport = "本组同步待核对。" + error.localizedDescription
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
        planTask?.cancel()
        planTask = nil
        delivery?.task.cancel()
        syncReport = nil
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

extension AccountSession {
    func nextPracticeGroup(_ mode: StudyMode, in store: StudyStore, at date: Date) -> AccountStudyGroup? {
        guard signedIn, store === profileStore, planIsCurrent, let plan,
              plan.isCurrent(at: date),
              let group = plan.nextGroup(mode, at: date) else { return nil }
        return store.state.receipts.contains { $0.blocksOpening(group) } ? nil : group
    }

    private func canPresentPracticeGroup(_ group: AccountStudyGroup, in store: StudyStore) -> Bool {
        guard signedIn, store === profileStore, planIsCurrent, let plan,
              let opened = group.nativeRound, plan.bookId == group.bookID,
              plan.studyDayNumber(at: .now) == Int(group.studyDay) || plan.publishedRounds.contains(opened)
        else { return false }
        return !store.state.receipts.contains {
            $0.mode == group.mode && $0.bookID == group.bookID && $0.studyDay == group.studyDay &&
                $0.nativeRound?.id == opened.id
        }
    }
}
