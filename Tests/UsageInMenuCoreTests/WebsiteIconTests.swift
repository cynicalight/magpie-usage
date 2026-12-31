import XCTest
@testable import UsageInMenuCore

private let webP = "UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA"
private let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="80" height="80"><rect width="80" height="80" fill="red"/></svg>"#

final class WebsiteIconTests: XCTestCase {
    func testHeadLinksAndInlineArtwork() throws {
        let site = try XCTUnwrap(URL(string: "https://api.host.test/app/index.html"))
        let html = """
        <!-- <link rel=icon href='/ignored'> -->
        <LINK HREF='//cdn.host.test/mask.svg' REL='mask-icon'>
        <link href='images/tile.png' rel='apple-touch-icon'>
        <link rel=icon href=/normal.png>
        <link rel='shortcut icon' href='/another.ico'>
        <link rel='icon' href='data:image/webp;base64,\(webP)'>
        <link rel='icon' href='data:image/svg+xml,%3Csvg%20xmlns=%22http://www.w3.org/2000/svg%22%3E%3C/svg%3E'>
        """
        let links = WebsiteIcon.links(in: html, site: site)
        XCTAssertEqual(links.count, 6)
        XCTAssertEqual(links.first?.absoluteString, "https://cdn.host.test/mask.svg")
        XCTAssertTrue(links.contains { $0.path == "/app/images/tile.png" })
        let web = try XCTUnwrap(links.first { $0.absoluteString.hasPrefix("data:image/webp") })
        XCTAssertEqual(ProviderIcon.decode(try WebsiteIcon.inline(web))?.width, 1)
        let vector = try XCTUnwrap(links.first { $0.absoluteString.hasPrefix("data:image/svg") })
        XCTAssertTrue(String(decoding: try WebsiteIcon.inline(vector), as: UTF8.self).hasPrefix("<svg "))
    }

    @MainActor func testPanelLogoPrecedesGenericFavicon() async throws {
        let finder = WebsiteIcon { url in
            switch url.path {
            case "/": return Data("<link rel=icon href='/favicon.ico'>".utf8)
            case "/api/status": return Data(#"{"success":true,"data":{"system_name":"Relay","logo":"/custom-logo.svg"}}"#.utf8)
            case "/custom-logo.svg": return Data(svg.utf8)
            default: return Data(base64Encoded: webP)!
            }
        }
        let image = try await finder.fetch("https://api.host.test/", automatic: true)
        XCTAssertGreaterThan(image.width, 1)
    }

    @MainActor func testFallbackPathsAndParent() async throws {
        actor Visits {
            var paths: [String] = []
            func add(_ url: URL) { paths.append(url.absoluteString) }
        }
        let visits = Visits()
        let finder = WebsiteIcon { url in
            await visits.add(url)
            if url.host == "host.test" && url.path == "/favicon.svg" { return Data(svg.utf8) }
            throw APIBalanceParseError.http(404)
        }
        _ = try await finder.fetch("https://api.host.test/", automatic: true)
        let paths = await visits.paths
        XCTAssertEqual(paths.prefix(8).map { URL(string: $0)?.path }, ["/", "/api/status", "/favicon.ico", "/favicon.svg", "/favicon.png", "/apple-touch-icon.png", "/logo.png", "/logo.svg"])
        XCTAssertEqual(paths.last, "https://host.test/favicon.svg")
        for name in ["example.co.uk", "host.vercel.app", "127.0.0.1"] {
            let page = try XCTUnwrap(URL(string: "https://\(name)/"))
            XCTAssertEqual(WebsiteIcon.sites(page), [page])
        }
    }

    @MainActor func testFailureReasons() async {
        for (error, expected) in [(URLError(.timedOut) as Error, "timed out"), (URLError(.serverCertificateUntrusted), "TLS"), (APIBalanceParseError.http(404), "404")] {
            do {
                _ = try await WebsiteIcon { _ in throw error }.fetch("https://example.test/")
                XCTFail("Expected failure")
            } catch { XCTAssertTrue(error.localizedDescription.contains(expected), error.localizedDescription) }
        }
        do {
            _ = try await WebsiteIcon { _ in Data("garbage".utf8) }.fetch("https://example.test/bad.png")
            XCTFail("Expected unsupported picture")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Unsupported")) }
    }
}
