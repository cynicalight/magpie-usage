# Magpie Usage

A lightweight, **pure read-only** macOS menu bar app for monitoring AI subscription quotas and API key balances — built natively with Swift & SwiftUI, inspired by the clean, frosted tray aesthetic of [`yetone/magpie`](https://github.com/yetone/magpie).

No local proxy gateway, no multi-account routing, no agent config rewriting, and zero telemetry.

## Highlights

- **Native macOS menu bar app**: Swift 6, SwiftUI, AppKit and Swift Charts. No Dock icon. Choose System, Light or Dark in General.
- **Quick panel**:
  - Click the menu bar item to open one 440 pt feed. **Arrange** reorders or hides cards in the panel only. **Detailed** switches between rings and minimal rows. Click a ring or the Left/Used pill to switch the allowance display.
  - **Quota pacing**: The small chart follows Left or Used. The first segment connects the assumed full start of the cycle to the first reading. The signed difference compares the selected percentage to an even burn. Green means on or under budget, amber means faster spending. Click to compare all active windows with a known duration and reset. The enlarged chart plots usage: above the diagonal means faster spending. Local history lives in `~/.config/magpie-usage/history/snapshots.jsonl`.
  - **Refresh**: Enabled providers update independently as results arrive. Hover a card to refresh only that provider.
  - Bundled PDF brand icons for all 12 providers, with light/dark template tinting for monochrome marks.
- **Settings → Allowances**: Preview the actual menu bar image. Choose providers, drag logos to reorder, select windows, switch between logos, numbers or both, and optionally include pace. Quotas stack in pairs, shortest cycles first. The bird keeps the panel accessible when nothing is selected.
- **Providers**: Search, switch providers on or off, or choose **Add a provider**. Open a row to edit a key, endpoint or local subscription source. Expand **Turned off** to restore a disabled provider.
- **Strictly Compliant Antigravity (`agy`) Monitoring**:
  - Uses **only** the official, unmodified `agy` CLI (`>= 1.5.22`) read-only command `agy usage --json`, or an opt-in passive `statusLine` JSON snapshot.
  - Runs with closed stdin, private temp working directory, `AGY_CLI_DISABLE_AUTO_UPDATE=true`, browser-launch guards (`BROWSER=/usr/bin/false`), 12s usage timeout, and 1 MiB output cap.
  - **Zero** third-party Google OAuth, **zero** cookie/token extraction, **zero** local internal RPC port probing, and **zero** direct Google internal HTTP requests.
  - Manual refresh by default. General and Allowances offer 3, 5, 15, 30 and 60 minute intervals.
- **Local-Only Storage**: Configuration and API keys are saved strictly on-device at `~/.config/magpie-usage/config.json` with `0600` permissions.

## Supported Providers

### Subscriptions (Read-Only Local CLI)
- **Antigravity (`agy`)**: Official `agy usage --json` (v1.5.22+) + optional passive `statusLine` snapshot.
- **Codex / Claude Code / Gemini CLI**: Pure read-only local CLI quota check (optionally delegating to `codexbar usage --provider <name> --json` when installed, without modifying any agent config).

### API Key Balances & Spend (Read-Only HTTP GET)
- **OpenRouter** (`/api/v1/credits` with `/api/v1/auth/key` fallback)
- **DeepSeek** (`/user/balance`)
- **SiliconFlow / 硅基流动** (`/v1/user/info`, supports `.cn` CNY & `.com` USD)
- **Moonshot / Kimi** (`/v1/users/me/balance`, supports `.cn` CNY & `.ai` USD)
- **MiniMax** (Coding Plan `/v1/api/openplatform/coding_plan/remains`)
- **OpenAI API** (Admin API Key `/v1/organization/costs`)
- **Anthropic API** (Admin API Key `/v1/organizations/cost_report`)
- **Custom OpenAI-Compatible / OneAPI / NewAPI Relay**: choose **Providers → Add a provider → Custom** once per relay. Enter the display name, HTTPS base URL and API key or access token. Auto tries `/api/user/self` when a user ID is present, then `/api/usage/token`, then OpenAI billing. Select a specific format to override its path (OpenAI appends `/subscription` and `/usage` to the billing prefix). Only send credentials to a relay you trust.

## Import from Magpie

Build with `swift build -c release --product magpie-usage-import`. Run `.build/release/magpie-usage-import [--dry-run] [path]` in Terminal. The default file is `/tmp/magpie.magpie-backup`. Enter the passphrase at the hidden prompt, never on the command line. Use only a backup you trust: after an import the app restarts and queries enabled providers.

The importer reads [Magpie v1](https://github.com/yetone/magpie/blob/fe47af5ce1f2f94c3c304fea131c9490cc1be8f3/internal/backup/backup.go) provider keys and named extra keys, not subscription sign-ins or OAuth credentials. It preserves existing accounts with the same name and base URL, other settings, and disabled states. Dry runs neither write nor restart. A successful import saves `~/.config/magpie-usage/config.json` with mode `0600`. Custom relays still need a compatible balance endpoint; OpenAI and Anthropic cost queries require admin keys.

## Build, Test & Install (macOS 14+)

```bash
# Run unit tests
swift test

# Build release .app bundle at dist/MagpieUsage.app
./scripts/package-app.sh

# Build and install directly to /Applications/MagpieUsage.app
./scripts/package-app.sh --install

# Launch from Applications
open /Applications/MagpieUsage.app
```

## Architecture

```text
Package.swift
├── Sources/MagpieUsageCore/          # Pure Swift core library (100% unit-tested)
│   ├── Models.swift                  # ProviderSnapshot, QuotaWindow, BalanceSummary
│   ├── Formatters.swift              # Reset countdowns, ISO-8601 parsing, currency & % formatting
│   ├── SafeProcessRunner.swift       # Sandboxed read-only CLI runner (timeout, caps, browser guards)
│   ├── AntigravityProvider.swift     # Compliant `agy usage --json` & passive statusLine parser/client
│   ├── SubscriptionCLIProvider.swift # Read-only Codex / Claude Code / Gemini CLI client
│   ├── APIBalanceParsers.swift       # Response parsers for all 8 API balance/spend platforms
│   ├── APIBalanceClient.swift        # Ephemeral, cookie-free HTTPS GET client
│   └── ConfigStore.swift             # Local ~/.config/magpie-usage/config.json (0600)
├── Sources/MagpieUsageApp/           # Native macOS SwiftUI + AppKit menu bar UI
│   ├── MagpieUsageApp.swift          # NSStatusItem + NSPanel + Settings NSWindow
│   ├── MagpieTheme.swift             # Magpie light/dark adaptive design tokens
│   ├── UsageViewModel.swift          # Concurrent refresh & conservative auto-refresh scheduler
│   ├── QuickPanelView.swift          # Frosted Magpie-style menu bar panel & quota cards
│   ├── SettingsView.swift            # General, Allowances, live menu bar preview and About
│   └── ProvidersView.swift           # Provider list, catalog and account editor
├── Tests/MagpieUsageCoreTests/       # Unit tests for parsers, formatters, version check, config
└── scripts/package-app.sh            # Release .app bundler, ad-hoc signer, and /Applications installer
```

## License & Acknowledgments

- **License**: Released under the [MIT License](LICENSE).
- **App icon**: The ten PNGs in `Sources/MagpieUsageApp/Resources/AppIcon.iconset` are the original macOS tiles extracted with `iconutil` from [`yetone/magpie`’s official icon](https://github.com/yetone/magpie/blob/fe47af5ce1f2f94c3c304fea131c9490cc1be8f3/build/darwin/magpie.icns) (MIT, copyright © 2026 yetone).
- **UI and icons**: The menu bar layout and glyph processing adapt [`yetone/magpie`’s tray renderer](https://github.com/yetone/magpie/blob/3ff573d5/internal/gui/trayimage_darwin.go). The quick panel and bundled provider marks reference its [UI assets](https://github.com/yetone/magpie/tree/3ff573d5/internal/gui/assets) (MIT, copyright © 2026 yetone). Brand marks belong to their respective owners.
- **Antigravity Compliance & Provider References**: The compliant `agy usage --json` + passive `statusLine` strategy and provider endpoint adaptations are inspired by [`steipete/CodexBar`](https://github.com/steipete/CodexBar).
