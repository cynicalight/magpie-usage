import UsageInMenuCore
import SwiftUI
import UniformTypeIdentifiers

struct ModelPicker: View {
    let account: APIAccountConfig
    @Binding var ids: [String]?
    @State private var expanded = false
    @State private var filter = ""
    @State private var failure: String?
    @State private var request: Task<Void, Never>?
    @FocusState private var searching: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button("Fetch models", action: fetch).buttonStyle(MagpieButton(.secondary))
                    .disabled(!account.validBaseURL || account.apiKey.isEmpty || request != nil)
                if request != nil { ProgressView().controlSize(.mini) }
                if let ids {
                    Button { expanded.toggle() } label: {
                        HStack(spacing: 4) {
                            Text("\(ids.count) models")
                            Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.caption2)
                        }
                    }.buttonStyle(MagpieButton(.ghost)).disabled(ids.isEmpty)
                }
            }
            if let failure { Text(failure).font(.caption).foregroundStyle(MagpieTheme.red).fixedSize(horizontal: false, vertical: true) }
            if expanded, let ids, !ids.isEmpty {
                let shown = filter.isEmpty ? ids : ids.filter { $0.localizedCaseInsensitiveContains(filter) }
                TextField("Filter \(ids.count) models…", text: $filter).focused($searching).editorInput(focused: searching)
                if shown.isEmpty { Text("No matching models").font(.caption).foregroundStyle(MagpieTheme.muted) }
                else {
                    EdgeScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(shown, id: \.self) { id in
                                Text(id).font(.system(size: 12)).textSelection(.enabled).lineLimit(1)
                                    .truncationMode(.middle).help(id).frame(height: 23)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(height: CGFloat(min(shown.count, 6)) * 23)
                }
            }
        }
        .onChange(of: account.apiKey) { cancel() }
        .onChange(of: account.effectiveBaseURL) { cancel() }
        .onChange(of: account.insecureSkipVerify) { cancel() }
        .onDisappear { cancel() }
    }

    private func cancel() {
        request?.cancel()
        request = nil
        failure = nil
    }

    private func fetch() {
        failure = nil
        request = Task {
            do {
                let result = try await APIBalanceClient().models(account: account)
                try Task.checkCancellation()
                ids = result
                filter = ""
                expanded = !result.isEmpty
            } catch {
                guard !Task.isCancelled else { return }
                failure = "/v1/models · " + APIBalanceClient.reason(error)
            }
            request = nil
        }
    }
}

struct IconPicker: View {
    @Binding var draft: APIAccountConfig
    let kind: ProviderKind
    let preview: NSImage?
    let store: ConfigStore
    @State private var menu = false
    @State private var icons = false
    @State private var asking = false
    @State private var address = ""
    @State private var failure: String?
    @State private var loaded = false
    @State private var pending: ProviderIcon.Source?
    @State private var request: Task<Void, Never>?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Group {
                    if request != nil { ProgressView().controlSize(.small).accessibilityLabel("Loading icon") }
                    else { ProviderBrandIconView(kind: kind, size: 22, brand: preview) }
                }.frame(width: 36, height: 36)
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(MagpieTheme.line))
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 3) { sources; presets }.fixedSize()
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 3) { sources }
                        HStack(spacing: 3) { presets }
                    }
                }.buttonStyle(MagpieButton(.ghost))
            }
            if request != nil {
                HStack(spacing: 6) {
                    Text("Loading icon…").font(.caption).foregroundStyle(MagpieTheme.muted)
                    if !asking { Button("Cancel", action: reset).buttonStyle(MagpieButton(.ghost)) }
                }
            } else if loaded {
                Label("Icon loaded", systemImage: "checkmark").font(.caption).foregroundStyle(MagpieTheme.green)
            }
            if asking {
                HStack {
                    TextField("Image or website URL…", text: $address).focused($focused).editorInput(focused: focused)
                        .onSubmit { load(.website(address)) }.onAppear { focused = true }
                    Button("Get icon") { load(.website(address)) }.buttonStyle(MagpieButton(.secondary)).disabled(request != nil)
                    Button("Cancel") { reset() }.buttonStyle(MagpieButton(.ghost))
                }
            }
            if let failure { Text(failure).font(.caption).foregroundStyle(MagpieTheme.red).fixedSize(horizontal: false, vertical: true) }
        }
        .onChange(of: menu) {
            if !menu, let source = pending {
                pending = nil
                load(source)
            }
        }
        .onChange(of: draft.apiRoot) { reset() }
        .onChange(of: draft.insecureSkipVerify) { reset() }
        .onDisappear { reset() }
    }

    @ViewBuilder private var sources: some View {
        Button("Choose a picture…", action: choose)
        Button { menu.toggle() } label: {
            HStack(spacing: 4) { Text("Get icon"); Image(systemName: "chevron.down").font(.caption2) }
        }.popover(isPresented: $menu, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Icon").font(.caption).foregroundStyle(MagpieTheme.muted).padding(.horizontal, 9).padding(.vertical, 4)
                option("Auto", "Use the site’s icon from the Base URL") { pending = .automatic }
                option("Image or website URL…", "A picture’s address, or a site whose icon to use") { reset(); asking = true }
                option("Letter icon", "The name’s first letter on a colored tile") { pending = .letter(draft.effectiveDisplayName) }
            }.padding(6).frame(width: 286)
        }
    }

    private func option(_ title: String, _ note: String, action: @escaping () -> Void) -> some View {
        Button { action(); menu = false } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(note).font(.system(size: 11)).foregroundStyle(MagpieTheme.muted)
            }.padding(.horizontal, 9).padding(.vertical, 7).frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(MagpieButton(.tile))
    }

    @ViewBuilder private var presets: some View {
        Button("Built-in icons") { icons.toggle() }.popover(isPresented: $icons) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(39)), count: 5), spacing: 5) {
                ForEach(ProviderKind.allCases) { brand in
                    Button { select(.builtin(brand)) } label: {
                        ProviderBrandIconView(kind: brand, size: 24).frame(width: 39, height: 39)
                    }.accessibilityLabel(brand.defaultDisplayName).help(brand.defaultDisplayName)
                }
                Button { select(.zhipu) } label: {
                    ProviderBrandIconView(kind: .customRelay, size: 24, brand: BrandIconLoader.zhipu).frame(width: 39, height: 39)
                }.accessibilityLabel("Zhipu GLM").help("Zhipu GLM")
            }.buttonStyle(MagpieButton(.tile)).padding(10).frame(width: 252)
        }
        Button("Default") { select(nil) }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .svg, .icns, .ico, .webP]
        panel.allowsMultipleSelection = false
        panel.begin { result in
            if result == .OK, let url = panel.url { load(.picture(url)) }
        }
    }

    private func reset() {
        request?.cancel()
        request = nil
        failure = nil
        pending = nil
        loaded = false
        asking = false
    }

    private func select(_ icon: ProviderIcon?) {
        reset()
        icons = false
        draft.icon = icon
    }

    private func load(_ source: ProviderIcon.Source) {
        request?.cancel()
        failure = nil
        loaded = false
        request = Task { [account = draft] in
            do {
                let (icon, image) = try await ProviderIcon.create(source, account: account, store: store)
                try Task.checkCancellation()
                BrandIconLoader.cache(image, as: icon)
                request = nil
                asking = false
                draft.icon = icon
                loaded = true
            } catch {
                guard !Task.isCancelled else { return }
                failure = APIBalanceClient.reason(error)
                request = nil
            }
        }
    }
}
