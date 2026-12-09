import XCTest
@testable import VocabularyPractice

private final class FixtureHTTP: URLProtocol {
    static var respond: ((URLRequest) throws -> (Int, [String: String], Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            let reply = try Self.respond?(request)
            let (status, headers, data) = try XCTUnwrap(reply)
            let url = try XCTUnwrap(request.url)
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                                         headerFields: headers))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class AccountLoginTests: XCTestCase {
    override func tearDown() {
        FixtureHTTP.respond = nil
        super.tearDown()
    }

    func testLoginFollowsOfficialPageAndAcceptsOnlyItsOwnFreshSession() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureHTTP.self]
        let jar = try XCTUnwrap(config.httpCookieStorage)
        let client = AccountClient(configuration: config)
        let page = "https://cya-account.baicizhan.com/account_service/passport/login?from_url=https%3A%2F%2Fpap.baicizhan.com%2Flogin%2Fbcz"
        var calls: [String] = []
        FixtureHTTP.respond = { request in
            let url = try XCTUnwrap(request.url)
            calls.append(url.lastPathComponent)
            switch url.lastPathComponent {
            case "bcz": return (302, ["Location": page], Data())
            case "login" where request.httpMethod == "GET": return (200, [:], Data())
            case "sendSmsCaptcha": return (200, [:], Data(#"{"code":0}"#.utf8))
            case "login":
                return (200, [:], Data(#"{"code":0,"data":"https://pap.baicizhan.com/finish-fixture"}"#.utf8))
            case "finish-fixture":
                // A URLProtocol fixture supplies the effect of a successfully accepted Set-Cookie header.
                let cookie = try XCTUnwrap(HTTPCookie(properties: [
                    .name: "access_token", .value: "test-only", .domain: ".baicizhan.com", .path: "/", .secure: "TRUE"
                ]))
                jar.setCookie(cookie)
                return (200, [:], Data())
            default: throw PlanError.invalidData
            }
        }
        XCTAssertFalse(client.hasSession)
        try await client.sendCode(to: "00000000000")
        try await client.signIn(phone: "00000000000", code: "000000")
        XCTAssertTrue(client.hasSession)
        client.signOut()
        XCTAssertFalse(client.hasSession)
        XCTAssertEqual(calls, ["bcz", "login", "sendSmsCaptcha", "login", "finish-fixture"])
    }

    func testRejectsOffSiteLoginRedirectAndNeverSendsSMS() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureHTTP.self]
        let client = AccountClient(configuration: config)
        var requests = 0
        FixtureHTTP.respond = { request in
            requests += 1
            XCTAssertEqual(request.url?.host, "pap.baicizhan.com")
            return (302, ["Location": "https://example.org/"], Data())
        }
        do {
            try await client.sendCode(to: "00000000000")
            XCTFail("Expected the unexpected redirect to stop the transaction")
        } catch { XCTAssertEqual(error as? PlanError, .loginUnavailable) }
        XCTAssertEqual(requests, 1)
    }

    func testInvalidNumberRejectedBeforeNetworkAndRateLimitSurfaced() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureHTTP.self]
        let client = AccountClient(configuration: config)
        var requests = 0
        FixtureHTTP.respond = { _ in requests += 1; return (429, [:], Data()) }
        do {
            try await client.sendCode(to: "全角１２３")
            XCTFail("Expected invalid phone")
        } catch { XCTAssertEqual(error as? PlanError, .invalidPhone) }
        XCTAssertEqual(requests, 0)
        do {
            try await client.signIn(phone: "00000000000", code: "000000")
            XCTFail("Expected the service limit")
        } catch { XCTAssertEqual(error as? PlanError, .rateLimited) }
        XCTAssertEqual(requests, 1)
        XCTAssertFalse(client.hasSession)
    }
}
