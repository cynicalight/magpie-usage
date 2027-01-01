import AppKit
import XCTest
@testable import OnlyUsageApp
@testable import OnlyUsageCore

@MainActor final class ProviderMarkTests: XCTestCase {
    func testAccountIdentityAndHostFallback() async throws {
        _ = NSApplication.shared
        await BrandIconLoader.prepare()
        var config = AppConfig.default
        var first = APIAccountConfig(kind: .customRelay, baseURL: "https://open.bigmodel.cn/api")
        first.icon = .builtin(.deepSeek)
        var second = APIAccountConfig(kind: .customRelay, baseURL: "https://generativelanguage.googleapis.com/v1")
        second.icon = .picture(UUID())
        config.apiAccounts = [first, second]
        for (account, expected) in [(second, ProviderKind.geminiCLI), (first, .deepSeek)] {
            let snapshot = ProviderSnapshot(id: account.id, kind: account.kind, displayName: "Relay", status: .idle)
            let cell = MenuBarCell(snapshot: snapshot, config: config)
            XCTAssertTrue(try XCTUnwrap(cell.mark.image) === BrandIconLoader.nsImage(for: expected))
            XCTAssertEqual(config.mark(for: snapshot), cell.mark)
        }
        first.icon = nil
        XCTAssertTrue(try XCTUnwrap(ProviderMark(first).image) === BrandIconLoader.zhipu)
    }

    func testSaveRefreshesMenuImageWithoutRestart() async throws {
        _ = NSApplication.shared
        await BrandIconLoader.prepare()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ConfigStore(fileURL: root.appending(path: "config.json"))
        var config = AppConfig.default
        config.enabledSubscriptions = []
        config.showMenuBarPercentage = false
        let account = APIAccountConfig(kind: .customRelay, name: "Relay", baseURL: "https://relay.test")
        config.apiAccounts = [account]
        try store.save(config)
        let model = await UsageViewModel(configStore: store)
        let initial = try XCTUnwrap(MenuBarImage.render(model.statusBarState, showIcon: false)?.tiffRepresentation)
        var last = model.statusBarState
        var rendered: Data?
        model.onStatusBarUpdate = { cells in
            guard cells != last else { return }
            last = cells
            rendered = MenuBarImage.render(cells, showIcon: false)?.tiffRepresentation
        }
        let (letter, image) = try await ProviderIcon.create(.letter("Relay"), account: account, store: store)
        let file = root.appending(path: "test.png")
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: file)
        let (picture, local) = try await ProviderIcon.create(.picture(file), account: account, store: store)
        let site = WebsiteIcon { url in
            let width = url.path == "/logo.svg" ? 60 : 15
            return Data("<svg xmlns='http://www.w3.org/2000/svg' width='64' height='64'><rect width='\(width)' height='64'/></svg>".utf8)
        }
        let auto = try await site.fetch(account.effectiveBaseURL, automatic: true)
        let remote = try await site.fetch("https://relay.test/logo.svg")
        var previous = initial
        for (icon, bitmap) in [(ProviderIcon.picture(UUID()), auto), (.picture(UUID()), remote), (letter, image), (picture, local)] {
            BrandIconLoader.cache(bitmap, as: icon)
            model.config.apiAccounts[0].icon = icon
            rendered = nil
            model.saveConfig()
            XCTAssertEqual(last.first?.mark.icon, icon)
            let current = try XCTUnwrap(rendered)
            XCTAssertNotEqual(current, initial)
            if icon != picture { XCTAssertNotEqual(current, previous) }
            previous = current
        }
        BrandIconLoader.cache(remote, as: picture)
        XCTAssertNotEqual(try XCTUnwrap(MenuBarImage.render(last, showIcon: false)?.tiffRepresentation), previous)
        model.config.apiAccounts[0].icon = .builtin(.deepSeek)
        model.saveConfig()
        XCTAssertNil(BrandIconLoader.custom(picture))
        XCTAssertNotEqual(try XCTUnwrap(rendered), previous)
        model.config.apiAccounts[0].icon = nil
        model.saveConfig()
        XCTAssertEqual(rendered, initial)
        await model.configWrite?.value
    }
}
