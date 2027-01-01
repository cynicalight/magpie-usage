import Foundation
import XCTest
@testable import OnlyUsageCore

private final class BalanceProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let code: Int
        switch url.host {
        case "timeout.test", "offline.test":
            client?.urlProtocol(self, didFailWithError: URLError(url.host == "timeout.test" ? .timedOut : .notConnectedToInternet))
            return
        case "auth.test": code = url.path == "/v1/usage" ? 401 : 404
        case "forbidden.test": code = url.path == "/api/usage/token" ? 403 : 500
        case "fallback.test": code = url.path == "/dashboard/billing/credit_grants" ? 200 : 401
        case "server.test": code = 503
        default: code = 404
        }
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"total_available":12}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor final class BalanceFailureTests: XCTestCase {
    private func fetch(_ host: String, custom: Bool = false) async -> ProviderSnapshot {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [BalanceProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var account = APIAccountConfig(kind: .customRelay, apiKey: "fixture", baseURL: "https://\(host).test")
        if custom { account.balanceQuery = BalanceQuery() }
        return await APIBalanceClient(session: session).fetch(account: account)
    }

    func testMissingEndpointHasNoFailureRowOrPanelEntry() async {
        for custom in [false, true] {
            let item = await fetch("missing", custom: custom)
            guard case .unsupported = item.status else { return XCTFail("Expected unsupported balance") }
            XCTAssertFalse(item.status.isErrorOrUnavailable)
            XCTAssertFalse(item.showInPanel)
        }
    }

    func testActionableFailuresStayVisibleWithoutProbeDetails() async {
        for (host, message) in [("auth", "Check credentials"), ("forbidden", "Check credentials"),
                                ("timeout", "Request timed out"), ("offline", "Network error"), ("server", "HTTP 503")] {
            let item = await fetch(host)
            XCTAssertEqual(item.status, .error(message: message), host)
            XCTAssertTrue(item.status.isErrorOrUnavailable)
            XCTAssertTrue(item.showInPanel)
        }
    }

    func testLaterBalanceWinsOverEarlierFailure() async {
        let item = await fetch("fallback")
        XCTAssertEqual(item.status, .ready)
        XCTAssertEqual(item.balance?.primaryAmount, 12)
    }
}
