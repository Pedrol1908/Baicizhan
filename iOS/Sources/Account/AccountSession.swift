import Foundation
import Observation

@MainActor
@Observable
final class AccountSession {
    private let client: AccountClient
    private(set) var signedIn: Bool
    private(set) var plan: AccountPlan?
    private(set) var busy = false
    private(set) var message: String?
    private(set) var sentTo: String?
    private(set) var resendAfter = Date.distantPast
    private(set) var syncReport: String?
    @ObservationIgnored private var refreshPending = false

    init(client: AccountClient = AccountClient()) {
        self.client = client
        signedIn = client.hasSession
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
            signedIn = true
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
        do { plan = try await AccountPlanReader(read: client.read).load() }
        catch PlanError.expired {
            clearAccount()
            message = PlanError.expired.localizedDescription
        } catch { show(error) }
    }

    private(set) var officialBooks: [OfficialBook] = []
    private(set) var loadingOfficialBooks = false
    @ObservationIgnored private var roadmapCache: [Int32: [OfficialRoadmapTopic]] = [:]

    /// Loads the official word-book catalog from UserStudyApiService.get_all_books_basic_info_v4.
    func refreshOfficialBooks() async -> [OfficialBook] {
        guard signedIn else { return [] }
        if loadingOfficialBooks { return officialBooks }
        loadingOfficialBooks = true
        defer { loadingOfficialBooks = false }
        do {
            let service = OfficialLibraryService(read: client.read)
            officialBooks = try await service.books()
            return officialBooks
        } catch {
            show(error)
            return []
        }
    }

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
        let byTopic = Dictionary(uniqueKeysWithValues: (keys ?? []).map { ($0.topicID, $0) })
        let selectedKeys = group.topics.compactMap { byTopic[$0] }
        guard selectedKeys.count == group.topics.count else { throw PlanError.invalidData }

        let meta = try await service.wordMeta(selectedKeys)
        let metaByTopic = Dictionary(uniqueKeysWithValues: meta.map { ($0.key.topicID, $0) })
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
            await loadPlan()
            return plan?.bookId == book.id
        } catch {
            show(error)
            return false
        }
    }

    /// Submits one completed group. The server record is the real "learned one group" event;
    /// the caller marks the local receipt only after this returns true.
    func submit(_ receipt: StudyReceipt) async -> Bool {
        guard signedIn, let plan, !busy,
              let bookID = receipt.bookID, plan.bookId == bookID,
              let topics = receipt.topics, !topics.isEmpty,
              let studyDay = receipt.studyDay else { return false }
        busy = true
        defer { busy = false }
        let beforeLearning = plan.book?.learning
        let beforeReview = plan.book?.review
        do {
            _ = try await client.write(.submitStudyRecord(
                book: bookID, topics: topics, stage: 50_000, studyDay: studyDay
            ))
            await loadPlan()
            let learning = self.plan?.book?.learning
            let review = self.plan?.book?.review
            syncReport = """
            已同步\(receipt.mode.title) \(topics.count) 词（book \(bookID)，study_day \(studyDay)）
            新学 \(beforeLearning?.done ?? -1)/\(beforeLearning?.total ?? -1) → \(learning?.done ?? -1)/\(learning?.total ?? -1)
            复习 \(beforeReview?.done ?? -1)/\(beforeReview?.total ?? -1) → \(review?.done ?? -1)/\(review?.total ?? -1)
            """
            return true
        } catch {
            syncReport = "同步失败：\(error.localizedDescription)"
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
