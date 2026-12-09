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
        defer { busy = false }
        do {
            try await client.signIn(phone: phone, code: code)
            signedIn = true
            sentTo = nil
            await loadPlan()
        } catch { show(error) }
    }

    func refresh() async {
        guard signedIn, !busy else { return }
        busy = true
        message = nil
        defer { busy = false }
        await loadPlan()
    }

    func refreshIfNeeded() async {
        if let plan, Date.now.timeIntervalSince(plan.readAt) < 60,
           Calendar.current.isDateInToday(plan.readAt) { return }
        await refresh()
    }

    private func loadPlan() async {
        do { plan = try await AccountPlanReader(read: client.read).load() }
        catch PlanError.expired {
            clearAccount()
            message = PlanError.expired.localizedDescription
        } catch { show(error) }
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
