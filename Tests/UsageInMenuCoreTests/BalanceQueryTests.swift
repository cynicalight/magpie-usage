import Foundation
import XCTest
@testable import UsageInMenuCore

final class BalanceQueryTests: XCTestCase {
    private let account = APIAccountConfig(kind: .customRelay, apiKey: "fixture", baseURL: "https://relay.example/subdir/")

    func testRelativeAndAbsoluteURLsWithExplicitCredentials() throws {
        var query = BalanceQuery()
        let request = try query.request(for: account)
        XCTAssertEqual(request.url?.absoluteString, "https://relay.example/subdir/api/user/self")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
        query.endpoint = "https://billing.example/self?unit=usd"
        query.keyHeader = "X-Api-Key"
        query.headers = [.init(name: "New-Api-User", value: "42"), .init(name: "Rix-Api-User", value: "17")]
        let custom = try query.request(for: account)
        XCTAssertEqual(custom.url?.absoluteString, query.endpoint)
        XCTAssertNil(custom.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(custom.value(forHTTPHeaderField: "X-Api-Key"), "fixture")
        XCTAssertEqual(custom.value(forHTTPHeaderField: "new-api-user"), "42")
        XCTAssertEqual(custom.value(forHTTPHeaderField: "Rix-Api-User"), "17")
        var saved = account
        saved.balanceQuery = query
        let decoded = try JSONDecoder().decode(APIAccountConfig.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(decoded.balanceQuery, query)
    }

    func testNumericPathsScaleAndUnits() throws {
        var q = BalanceQuery()
        let data = Data(#"{"data":{"quota":625000},"balance_infos":[{"total_balance":"24.6"}],"total_available":0}"#.utf8)
        XCTAssertEqual(try q.parse(data, status: 200).primaryAmount, 1.25)
        q.field = "balance_infos.0.total_balance"
        q.divisor = "1"
        q.currency = "CNY"
        XCTAssertEqual(try q.parse(data, status: 200), BalanceSummary(primaryAmount: 24.6, currency: "CNY"))
        q.field = "total_available"
        XCTAssertEqual(try q.parse(data, status: 200).primaryAmount, 0)
        for path in ["balance_infos.-1", "balance_infos.1", "data..quota", "missing"] {
            q.field = path
            XCTAssertThrowsError(try q.parse(data, status: 200))
        }
        q.field = "$.data.quota"
        XCTAssertThrowsError(try q.parse(Data(#"{"data":{"quota":true}}"#.utf8), status: 200))
        for scale in ["0", "-1", "nan", "inf", ""] {
            q.divisor = scale
            XCTAssertThrowsError(try q.parse(data, status: 200))
        }
        XCTAssertEqual(UsageFormatters.formatCurrency(amount: 3, currency: "Credits"), "Credits 3.00")
    }

    func testUnsafeRequestsAndRedactedErrors() throws {
        var q = BalanceQuery()
        for endpoint in ["//unsafe.example", "http://relay.example/self", "https://user@host.example", "file:///tmp/test"] {
            q.endpoint = endpoint
            XCTAssertThrowsError(try q.request(for: account))
        }
        q.endpoint = "self"
        for header in [BalanceQuery.Header(name: "authorization", value: "duplicate"), .init(name: "X", value: "bad\r\ninjected"), .init(name: "Host", value: "unsafe.example")] {
            q.headers = [header]
            XCTAssertThrowsError(try q.request(for: account))
        }
        for status in [200, 401, 500] {
            XCTAssertThrowsError(try q.parse(Data(#"{"message":"private-value","private-name":12345}"#.utf8), status: status)) { error in
                XCTAssertTrue(error.localizedDescription.contains("HTTP \(status)"))
                XCTAssertTrue(error.localizedDescription.contains("message: string"))
                XCTAssertFalse(error.localizedDescription.contains("private"))
                XCTAssertFalse(error.localizedDescription.contains("12345"))
            }
        }
    }
}
