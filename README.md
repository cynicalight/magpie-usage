# Usage in Menu

[Usage in Menu](https://github.com/cynicalight/only-usage) is a native, read-only macOS 26+ menu bar app for AI subscription quotas, local token activity and API balances.

No local proxy gateway, no multi-account routing, no agent config rewriting, and zero telemetry.

## Highlights

- **Native macOS menu bar app**: Swift 6, SwiftUI, AppKit and Swift Charts. No Dock icon. Choose Follow System, Light or Dark in General. Open the panel while adjusting Backdrop Opacity to preview the frosted background.
- **Quick panel**:
  - Click the menu bar item to open Overview. Drag quota cards to reorder, or choose a provider to see and refresh its accounts individually. A short tick on each ring marks the current cycle’s expected usage or remaining quota. Right-click for display and visibility settings.
  - The panel fits its contents and scrolls when space runs out. Antigravity shows the selected menu bar windows, defaulting to Gemini’s 5h and 7d cycles. Open its details to see every window.
  - Token totals, source shares and activity use only local Claude Code project logs, Codex session rollouts and Antigravity CLI planner token counters. No conversations are uploaded. Missing reports are not estimated.
  - **Quota pacing**: The small chart follows Left or Used. The first segment connects the assumed full start of the cycle to the first reading. The signed difference compares the selected percentage to an even burn. Green means on or under budget, amber means faster spending. Click to compare all active windows with a known duration and reset. The enlarged chart plots usage: above the diagonal means faster spending. Local history lives in `~/.config/usage-in-menu/history/snapshots.jsonl`.
  - **Refresh**: Enabled providers update independently as results arrive. Hover a card to refresh only that provider.
  - Bundled PDF brand icons for all 12 providers, with light/dark template tinting for monochrome marks.
- **Settings → Allowances**: Preview the actual menu bar image. Choose providers, drag logos to reorder, select windows, switch between logos, numbers or both, and optionally include pace. Quotas stack in pairs, shortest cycles first. The bird keeps the panel accessible when nothing is selected.
- **Main window**: Launch the app to open Providers. Closing the window leaves the menu bar running. Open the app again to bring the window forward. Use `open -a UsageInMenu --args --silent` for a menu-bar-only cold start.
- **Providers**: Search by provider, key name or host, or choose **Add a provider**. Click a short key code or host to copy the full value to the system clipboard. A key count copies all keys, one per line. Expand **Disabled providers** to restore a provider.
- **Accounts**: Open a provider to add, disable or remove keys. Click a key's pencil to rename, show or replace it. Each key retains its own history and menu bar settings. **Test** checks the key being edited, otherwise the first enabled key. All keys share the provider's Base URL and balance query. Save applies changes; closing the editor asks before discarding edits.
- **Strictly Compliant Antigravity (`agy`) Monitoring**:
  - Uses **only** the official, unmodified `agy` CLI (`>= 1.5.22`) read-only command `agy usage --json`, or an opt-in passive `statusLine` JSON snapshot.
  - Runs with closed stdin, private temp working directory, `AGY_CLI_DISABLE_AUTO_UPDATE=true`, browser-launch guards (`BROWSER=/usr/bin/false`), 12s usage timeout, and 1 MiB output cap.
  - **Zero** third-party Google OAuth, **zero** cookie/token extraction, **zero** local internal RPC port probing, and **zero** direct Google internal HTTP requests.
  - Manual refresh by default. General and Allowances offer 3, 5, 15, 30 and 60 minute intervals.
- **Local storage**: `~/.config/usage-in-menu/config.json` stores API keys in plaintext with owner-only permissions (`0600`), not in Keychain. Enabled accounts send credentials to their configured balance endpoints. Never share this file, backups, or usage history in a bug report.

## Supported Providers

### Subscriptions (Read-Only Local CLI)
- **Antigravity (`agy`)**: Official `agy usage --json` (v1.5.22+) + optional passive `statusLine` snapshot.
- **Codex / Claude Code / Gemini CLI**: Install [CodexBar](https://github.com/steipete/CodexBar) for quota data. The app requests one provider at a time with `codexbar usage --provider <name> --json`. Without CodexBar it only checks for the corresponding local CLI.

### API Key Balances & Spend (Read-Only HTTP GET)
- **OpenRouter** (`/api/v1/credits` with `/api/v1/auth/key` fallback)
- **DeepSeek** (`/user/balance`)
- **SiliconFlow / 硅基流动** (`/v1/user/info`, supports `.cn` CNY & `.com` USD)
- **Moonshot / Kimi** (`/v1/users/me/balance`, supports `.cn` CNY & `.ai` USD)
- **MiniMax** (Coding Plan `/v1/api/openplatform/coding_plan/remains`)
- **OpenAI API** (Admin API Key `/v1/organization/costs`)
- **Anthropic API** (Admin API Key `/v1/organizations/cost_report`)
- **Custom OpenAI-Compatible / OneAPI / NewAPI Relay**: enter the HTTPS base URL and API key under **Providers → Add a provider → Custom**. Auto strips `/v1`, `/v1beta` and common inference suffixes. It checks `/v1/usage`, `/api/usage/token`, OpenAI billing and credit grants, and `/api/user/self` (first if a user ID is set). Select a format to override its path. NewAPI uses 500,000 units per USD. Unlimited keys need user quota access to report a balance.
- **Certificate**: verification is on by default. Skip verification only for a trusted server on a trusted network. Someone impersonating that server can read your key. The exception applies only to the Base URL host and port, not other custom balance hosts.
- **Fetch models** requests `/v1/models` with the current key. Filter the returned IDs in the editor and save to keep them locally.
- **Icon**: choose a PNG, JPEG, WebP, ICO, SVG or ICNS file, select a built-in brand, or use **Get icon** for a website, image URL or letter tile. Auto prefers the panel's own logo to the generic NewAPI favicon and tries parent domains if needed. Icon downloads do not send API keys. Images are cached under `~/.config/usage-in-menu/icons/`. **Default** restores the original mark.
- **GLM Coding Plan**: Auto reads quota windows and subscription dates from `open.bigmodel.cn` or `api.z.ai`. The panel shows actual balances in the grid, keeps failed reads on separate rows with details on hover, and omits unsupported endpoints. **Test** still shows the probe results.

### Custom balance queries

In any API account editor, choose **Advanced → Balance query → Custom** to replace the preset with one GET request. Enter an HTTPS URL or a path appended to the Base URL. Check the destination host before testing: an absolute URL sends the key to that host instead. Plain HTTP is limited to loopback. Redirects are not followed.

Leave **API key header** empty for `Authorization: Bearer …`, or enter a header name such as `X-API-Key` to send the raw key. Add any required headers (e.g. `New-Api-User` or `Rix-Api-User`) separately. These values are stored with the account.

| JSON path | Divisor | Result |
| --- | ---: | --- |
| `data.quota` | 500000 | 625000 quota units → $1.25 |
| `balance_infos.0.total_balance` | 1 | First array entry, no conversion |
| `total_available` | 1 | Top-level balance |

Choose `$`, `¥` or `Credits` for display. **Test** uses the unsaved fields without changing the account or recording history. On failure the custom query shows an error and, for JSON responses, a limited structural preview without raw values. Save to apply the same query to refreshes.

## Import from Magpie

Install the app first. In Terminal, preview the accounts from a trusted `.magpie-backup`, then import them:

```bash
swift build -c release --product usage-in-menu-import
.build/release/usage-in-menu-import --dry-run /path/to/your.magpie-backup
.build/release/usage-in-menu-import /path/to/your.magpie-backup
```

Omit the path to use `/tmp/magpie.magpie-backup`. Enter the passphrase at the hidden prompt, never on the command line. After adding accounts the importer restarts the app, which queries enabled providers.

The importer reads [Magpie v1](https://github.com/yetone/magpie/blob/fe47af5ce1f2f94c3c304fea131c9490cc1be8f3/internal/backup/backup.go) provider keys and named extra keys, not subscription sign-ins or OAuth credentials. It preserves existing accounts with the same name and base URL, other settings, and disabled states. Dry runs neither write nor restart. A successful import saves `~/.config/usage-in-menu/config.json` with mode `0600`. Custom relays still need a compatible balance endpoint; OpenAI and Anthropic cost queries require admin keys.

## Build, Test & Install (macOS 26+, Swift 6.2+)

Installation quits both versions and removes the old `MagpieUsage.app`. On first launch, if `~/.config/usage-in-menu/` does not exist, the app copies `~/.config/magpie-usage/` including accounts, history and icons. The old directory stays intact. Existing new settings are never overwritten.

Use a Swift 6 toolchain on macOS with `iconutil` and `codesign`. The script ad-hoc signs the app for local use. Quit any existing copy before replacing it.

```bash
# Run unit tests
swift test

# Build release .app bundle at dist/UsageInMenu.app
./scripts/package-app.sh

# Build and install directly to /Applications/UsageInMenu.app
./scripts/package-app.sh --install

# Launch from Applications
open /Applications/UsageInMenu.app
```

## Architecture

```text
Package.swift
├── Sources/UsageInMenuCore/          # Shared models, provider clients and local storage
│   ├── Models.swift                  # ProviderSnapshot, QuotaWindow, BalanceSummary
│   ├── Formatters.swift              # Reset countdowns, ISO-8601 parsing, currency & % formatting
│   ├── SafeProcessRunner.swift       # CLI runner with timeout, output caps and browser guards
│   ├── AntigravityProvider.swift     # Compliant `agy usage --json` & passive statusLine parser/client
│   ├── SubscriptionCLIProvider.swift # Read-only Codex / Claude Code / Gemini CLI client
│   ├── APIBalanceParsers.swift       # Response parsers for all 8 API balance/spend platforms
│   ├── APIBalanceClient.swift        # Ephemeral, cookie-free HTTPS GET client
│   └── ConfigStore.swift             # Local ~/.config/usage-in-menu/config.json (0600)
├── Sources/UsageInMenuApp/           # Native macOS SwiftUI + AppKit menu bar UI
│   ├── UsageInMenuApp.swift          # NSStatusItem + NSPanel + Settings NSWindow
│   ├── MagpieTheme.swift             # Magpie light/dark adaptive design tokens
│   ├── UsageViewModel.swift          # Concurrent refresh & conservative auto-refresh scheduler
│   ├── QuickPanelView.swift          # Frosted Magpie-style menu bar panel & quota cards
│   ├── SettingsView.swift            # General, Allowances, live menu bar preview and About
│   └── ProvidersView.swift           # Provider list, catalog and account editor
├── Sources/UsageInMenuImport/        # Local Magpie v1 backup importer
├── Tests/UsageInMenuImportTests/     # Authenticated import, filtering and safe merge tests
├── Tests/UsageInMenuCoreTests/       # Unit tests for parsers, formatters, version check, config
└── scripts/package-app.sh            # Release .app bundler, ad-hoc signer, and /Applications installer
```

## License & Acknowledgments

- **License**: Usage in Menu © 2026 cynicalight, distributed under [GNU GPL v3.0](LICENSE). Original permissive notices remain in [LICENSES](LICENSES/).
- **[Duoasa/QuotaView](https://github.com/Duoasa/QuotaView/tree/04d4732)** (GPL-3.0): the native Liquid Glass panel, Overview columns, concentric and individual rings, drag interaction, local token aggregation and activity grid draw on QuotaView's Swift/AppKit design. We use native glass and Canvas for the panel, not a continuous Metal render loop; QuotaView's Metal orb and smoke shaders are separate effects.
- **[yetone/magpie](https://github.com/yetone/magpie)** ([MIT](LICENSES/magpie-MIT.txt)): 16 pt menu bar marks and two-line monospaced figures, diagonal pacing and semantic colors, provider list and editor, balance and GLM plan detection, and icon discovery.
- **App icon**: The ten PNGs in `Sources/UsageInMenuApp/Resources/AppIcon.iconset` are the original macOS tiles extracted with `iconutil` from [`yetone/magpie`’s official icon](https://github.com/yetone/magpie/blob/fe47af5ce1f2f94c3c304fea131c9490cc1be8f3/build/darwin/magpie.icns) (MIT, copyright © 2026 yetone).
- **UI and icons**: The menu bar layout and glyph processing adapt [`yetone/magpie`’s tray renderer](https://github.com/yetone/magpie/blob/3ff573d5/internal/gui/trayimage_darwin.go). The quick panel and bundled provider marks reference its [UI assets](https://github.com/yetone/magpie/tree/3ff573d5/internal/gui/assets) (MIT, copyright © 2026 yetone). Brand marks belong to their respective owners.
- **[steipete/CodexBar](https://github.com/steipete/CodexBar)** ([MIT](LICENSES/CodexBar-MIT.txt)): official `agy usage --json` and passive `statusLine` strategy for Antigravity quotas.
