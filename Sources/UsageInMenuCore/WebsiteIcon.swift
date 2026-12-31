import Foundation
import CoreGraphics

/// Public artwork only: no API headers, no fallback to third-party favicon services.
struct WebsiteIcon: Sendable {
    let read: @Sendable (URL) async throws -> Data

    init(account: APIAccountConfig) {
        let client = APIBalanceClient()
        read = { try await client.iconData(at: $0, account: account) }
    }

    init(read: @escaping @Sendable (URL) async throws -> Data) { self.read = read }

    private static let paths = ["/favicon.ico", "/favicon.svg", "/favicon.png", "/apple-touch-icon.png", "/logo.png", "/logo.svg"]
    private static let unsupported = APIBalanceParseError.apiError("Unsupported or corrupt image. Try PNG, JPEG, ICO, SVG or WebP.")

    func fetch(_ raw: String, automatic: Bool = false) async throws -> CGImage {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let page = URL(string: value.contains("://") ? value : "https://" + value),
              let host = page.host, !host.isEmpty, page.user == nil, page.password == nil,
              page.scheme == "https" || (page.scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host)) else {
            throw APIBalanceParseError.apiError("Enter an HTTPS image or website URL.")
        }
        var failures: [String] = []
        let deadline = ContinuousClock.now + .seconds(30)
        for site in automatic ? Self.sites(page) : [page] {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
            var candidates: [URL] = []
            do {
                let data = try await read(site)
                let html = String(decoding: data.prefix(524288), as: UTF8.self)
                if html.firstMatch(of: /(?i)<(?:!doctype html|html|head|link|body)\b/) != nil {
                    candidates = Self.links(in: html, site: site)
                } else if let image = ProviderIcon.decode(data) { return image }
                else if !automatic && !site.path.isEmpty && site.path != "/" { throw Self.unsupported }
            } catch {
                try Task.checkCancellation()
                if !automatic && !site.path.isEmpty && site.path != "/" { throw error }
                failures.append("Home: " + APIBalanceClient.reason(error))
                if let urlError = error as? URLError, urlError.code != .timedOut { continue }
            }

            // NewAPI serves its generic mark as /favicon.ico even on branded panels.
            if let status = URL(string: "/api/status", relativeTo: site)?.absoluteURL {
                do {
                    let data = try await read(status)
                    if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       root["success"] as? Bool == true, let details = root["data"] as? [String: Any],
                       let logo = details["logo"] as? String, let url = Self.resolve(logo, site: status) {
                        candidates.insert(url, at: 0)
                    }
                } catch { try Task.checkCancellation() } // Not a panel; still try the page's icons.
            }
            candidates += Self.paths.compactMap { URL(string: $0, relativeTo: site)?.absoluteURL }
            var seen = Set([site])
            for url in candidates where seen.insert(url).inserted {
                try Task.checkCancellation()
                guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
                do {
                    let data = url.scheme == "data" ? try Self.inline(url) : try await read(url)
                    guard let image = ProviderIcon.decode(data) else { throw Self.unsupported }
                    return image
                } catch {
                    try Task.checkCancellation()
                    let reason = APIBalanceClient.reason(error)
                    if failures.count < 3 && !failures.contains(where: { $0.hasSuffix(reason) }) {
                        let label = url.scheme == "data" ? "Inline icon" : Self.paths.contains(url.path) ? url.path : "Linked icon"
                        failures.append(label + ": " + reason)
                    }
                }
            }
        }
        throw APIBalanceParseError.apiError("Could not load icon. " + failures.prefix(3).joined(separator: " · "))
    }

    static func sites(_ page: URL) -> [URL] {
        var sites = [page]
        guard var parts = URLComponents(url: page, resolvingAgainstBaseURL: false),
              let host = parts.host?.lowercased(), parts.scheme == "https", !host.contains(":"),
              let tld = host.split(separator: ".").last, tld.allSatisfy(\.isLetter),
              !["local", "internal", "lan", "localhost", "home", "arpa"].contains(tld) else { return sites }
        guard host.contains(".") else { return sites }
        if parts.port != nil {
            parts.port = nil
            if let url = parts.url { sites.append(url) }
        }
        // Don't walk up to country-code second levels or shared hosting domains.
        var labels = host.split(separator: ".")
        let shared = ["github.io", "pages.dev", "vercel.app", "netlify.app", "workers.dev", "amazonaws.com", "azurewebsites.net", "appspot.com"]
        while labels.count > 2 {
            labels.removeFirst()
            let parent = labels.joined(separator: ".")
            if shared.contains(parent) || (labels.count == 2 && tld.count == 2 && labels[0].count <= 3) { break }
            parts.host = parent
            if let url = parts.url { sites.append(url) }
        }
        return sites
    }

    private static func resolve(_ value: String, site: URL) -> URL? {
        let href = value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "&amp;", with: "&")
        guard !href.isEmpty, let url = URL(string: href, relativeTo: site)?.absoluteURL else { return nil }
        if href.lowercased().hasPrefix("data:image/") { return url }
        guard url.user == nil, url.password == nil, url.scheme == site.scheme, url.port == site.port,
              let host = url.host?.lowercased(), let root = sites(site).last?.host?.lowercased(),
              host == site.host || (site.scheme == "https" && (host == root || host.hasSuffix("." + root))) else { return nil }
        return url
    }

    static func inline(_ url: URL) throws -> Data {
        let parts = url.absoluteString.split(separator: ",", maxSplits: 1)
        guard parts.count == 2, parts[0].lowercased().hasPrefix("data:image/"),
              let value = parts[1].removingPercentEncoding else { throw unsupported }
        if parts[0].lowercased().hasSuffix(";base64") {
            guard let data = Data(base64Encoded: value, options: .ignoreUnknownCharacters) else { throw unsupported }
            return data
        }
        return Data(value.utf8)
    }

    static func links(in html: String, site: URL) -> [URL] {
        let page = html.replacing(/(?s)<!--.*?-->/, with: "")
        var links: [(url: URL, rank: Int)] = []
        let head = page.firstMatch(of: /(?i)<\/head>|<body\b/)?.range.lowerBound ?? page.endIndex
        for match in page.matches(of: /(?i)<link\b(?:[^>"']|"[^"]*"|'[^']*')*>/) {
            var attrs: [String: String] = [:]
            for attr in match.output.matches(of: /(?i)\s(rel|href|sizes|type)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))/) {
                attrs[attr.1.lowercased()] = String(attr.2 ?? attr.3 ?? attr.4 ?? "")
            }
            let rel = (attrs["rel"] ?? "").lowercased().split(whereSeparator: \.isWhitespace)
            guard rel.contains(where: { ["icon", "apple-touch-icon", "apple-touch-icon-precomposed", "mask-icon"].contains($0) }),
                  let href = attrs["href"], let url = resolve(href, site: site) else { continue }
            let svg = url.pathExtension.lowercased() == "svg" || attrs["type"] == "image/svg+xml" || href.hasPrefix("data:image/svg+xml")
            let side = (attrs["sizes"]?.split(separator: "x").first).flatMap { Int($0) } ?? (rel.contains("apple-touch-icon") ? 180 : 0)
            let rank = svg ? 0 : side >= 64 ? min(side, 999_999) : 1_000_000 - max(side, 0)
            links.append((url, rank + (match.range.lowerBound >= head ? 2_000_000 : 0)))
        }
        return links.sorted { $0.rank < $1.rank }.map(\.url)
    }
}
