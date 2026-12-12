import CoreFoundation
import Foundation

private final class StopRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

protocol StudyAccountClient: NativeRoundTransport {
    var hasSession: Bool { get }
    func signOut()
    func sendCode(to phone: String) async throws
    func signIn(phone: String, code: String) async throws
    func memoryHistory(book: Int32) async throws -> [MemoryPoint]
}

extension AccountClient: StudyAccountClient {}

/// A fresh sign-in on this device. Foundation manages cookies issued to this app.
/// The client never imports sessions from Safari, the official app or the desktop.
final class AccountClient {
    private static let accountHost = "cya-account.baicizhan.com"
    private static let landing = URL(string: "https://pap.baicizhan.com/login/bcz")!
    private let session: URLSession
    private let cookies: HTTPCookieStorage

    init(configuration: URLSessionConfiguration = .default) {
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 18
        configuration.timeoutIntervalForResource = 40
        configuration.httpShouldSetCookies = true
        let jar = configuration.httpCookieStorage ?? .shared
        configuration.httpCookieStorage = jar
        cookies = jar
        session = URLSession(configuration: configuration, delegate: StopRedirects(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    var hasSession: Bool {
        let url = URL(string: "https://game.baicizhan.com/rpc/game/home_v2")!
        return cookies.cookies(for: url)?.contains {
            $0.name == "access_token" && ($0.expiresDate ?? .distantFuture) > .now
        } == true
    }

    func signOut() {
        for cookie in cookies.cookies ?? [] {
            let domain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
            if domain == "baicizhan.com" || domain.hasSuffix(".baicizhan.com") { cookies.deleteCookie(cookie) }
        }
    }

    static func isPhone(_ value: String) -> Bool { isDigits(value, count: 11) }
    static func isCode(_ value: String) -> Bool { isDigits(value, count: 6) }

    private static func isDigits(_ value: String, count: Int) -> Bool {
        value.utf8.count == count && value.utf8.allSatisfy { (48...57).contains($0) }
    }

    func sendCode(to phone: String) async throws {
        guard Self.isPhone(phone) else { throw PlanError.invalidPhone }
        let page = try await loginPage(startingAt: Self.landing)
        guard let parts = URLComponents(url: page, resolvingAgainstBaseURL: false),
              parts.host == Self.accountHost, parts.path == "/account_service/passport/login",
              parts.queryItems?.filter({ $0.name == "from_url" }).map(\.value) == [Self.landing.absoluteString]
        else { throw PlanError.loginUnavailable }
        _ = try await loginPost("sendSmsCaptcha", body: ["phone": phone, "scenario": 1])
    }

    func signIn(phone: String, code: String) async throws {
        guard Self.isPhone(phone) else { throw PlanError.invalidPhone }
        guard Self.isCode(code) else { throw PlanError.invalidCode }
        let reply = try await loginPost("login", body: ["phone": phone, "captcha": code, "scenario": 1,
                                                        "redirectUrl": Self.landing.absoluteString])
        if !hasSession, let location = reply["data"] as? String, !location.isEmpty {
            let base = URL(string: "https://\(Self.accountHost)/account_service/passport/login")!
            let callback = try Self.loginURL(location, relativeTo: base)
            _ = try await loginPage(startingAt: callback, stopOnSession: true)
        }
        guard hasSession else { throw PlanError.loginUnavailable }
    }

    private static func loginURL(_ location: String, relativeTo base: URL) throws -> URL {
        guard !location.isEmpty, !location.contains("\\"),
              location.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              let url = URL(string: location, relativeTo: base)?.absoluteURL,
              url.scheme == "https", [Self.accountHost, "pap.baicizhan.com"].contains(url.host ?? ""),
              url.port == nil || url.port == 443, url.user == nil, url.password == nil
        else { throw PlanError.loginUnavailable }
        return url
    }

    private func loginPage(startingAt initial: URL, stopOnSession: Bool = false) async throws -> URL {
        var url = initial
        for _ in 0..<7 {
            let (_, response) = try await loginData(URLRequest(url: url))
            if [301, 302, 303, 307, 308].contains(response.statusCode) {
                let next = try Self.loginURL(response.value(forHTTPHeaderField: "Location") ?? "", relativeTo: url)
                if stopOnSession && hasSession { return url }
                url = next
                continue
            }
            guard response.statusCode == 200 else { throw PlanError.remote(code: response.statusCode, message: "") }
            return url
        }
        throw PlanError.loginUnavailable
    }

    private func loginPost(_ action: String, body: [String: Any]) async throws -> [String: Any] {
        let url = URL(string: "https://\(Self.accountHost)/account_service/passport/phoneLogin/\(action)")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await loginData(request)
        if response.statusCode == 429 { throw PlanError.rateLimited }
        guard response.statusCode == 200 else { throw PlanError.server(response.statusCode) }
        guard let result = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let code = result["code"] as? NSNumber, CFGetTypeID(code) != CFBooleanGetTypeID() else {
            throw PlanError.loginUnavailable
        }
        guard code.intValue == 0 else { throw PlanError.denied }
        return result
    }

    private func loginData(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, data.count <= 2 * 1024 * 1024 else {
            throw PlanError.loginUnavailable
        }
        return (data, http)
    }

    func read(_ query: PlanQuery) async throws -> PlanValue {
        let path = "/rpc/\(query.service)/\(query.method)/\(Int64(Date.now.timeIntervalSince1970 * 1000))"
        let url = URL(string: "https://\(query.host)\(path)")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-thrift", forHTTPHeaderField: "Content-Type")
        request.setValue("application/x-thrift", forHTTPHeaderField: "Accept")
        request.httpBody = query.frame()
        let (data, response) = try await perform(request)
        guard response.statusCode == 200 else { throw PlanError.remote(code: response.statusCode, message: "") }
        var reply = try PlanReply(data)
        return try reply.result(for: query)
    }

    func memoryHistory(book: Int32) async throws -> [MemoryPoint] {
        guard book > 0, hasSession else { throw PlanError.expired }
        let url = URL(string: "https://game.baicizhan.com/api/game/stat/get_game_study_stat?bookId=\(book)")!
        let (data, response) = try await perform(URLRequest(url: url))
        guard response.statusCode == 200 else { throw PlanError.server(response.statusCode) }
        return try MemoryPoint.decode(data)
    }

    /// 提交一组学习记录。字段映射见 PlanWrite；返回解析后的结果结构。
    func write(_ write: PlanWrite) async throws -> PlanValue {
        let path = "/rpc/\(write.service)/\(write.method)/\(Int64(Date.now.timeIntervalSince1970 * 1000))"
        let url = URL(string: "https://\(write.host)\(path)")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-thrift", forHTTPHeaderField: "Content-Type")
        request.setValue("application/x-thrift", forHTTPHeaderField: "Accept")
        request.httpBody = write.frame()
        let (data, response) = try await perform(request)
        guard response.statusCode == 200 else {
            throw PlanError.remote(code: response.statusCode, message: "")
        }
        var reply = try PlanReply(data)
        return try reply.result(method: write.method)
    }

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (file, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse,
              let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= PlanReply.maximumBytes else { throw PlanError.invalidData }
        return (try Data(contentsOf: file), http)
    }
}
