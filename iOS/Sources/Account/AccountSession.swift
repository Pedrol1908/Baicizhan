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

    /// 写入测试：把词书里的第一个 topic 标记为已学，然后立刻回读计划对比。
    /// 一次只提交一个词，失败也不会污染整组进度。
    private(set) var writeReport: String?

    func submitFirstTopic() async {
        guard signedIn, !busy, let plan, plan.bookId != 0 else { return }
        guard let topic = plan.topics.first else {
            writeReport = "词书里没有可提交的 topic。"
            return
        }
        busy = true
        defer { busy = false }
        let before = plan.book?.learning
        let day = Self.studyDayNumber(plan.studyDay(at: .now))
        do {
            _ = try await client.write(.submitStudyRecord(
                book: plan.bookId, topics: [topic], stage: 50_000, studyDay: day
            ))
            await loadPlan()
            let after = self.plan?.book?.learning
            writeReport = """
            已提交 topic \(topic)（book \(plan.bookId)，study_day \(day)）
            新学 \(before?.done ?? -1)/\(before?.total ?? -1) → \(after?.done ?? -1)/\(after?.total ?? -1)
            """
        } catch {
            writeReport = "提交失败：\(error.localizedDescription)"
        }
    }

    private static func studyDayNumber(_ day: Date) -> Int32 {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        return Int32((parts.year ?? 0) * 10_000 + (parts.month ?? 0) * 100 + (parts.day ?? 0))
    }

    func signOut() {
        guard !busy else { return }
        clearAccount()
        message = nil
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
