# Magpie Usage

A lightweight, **pure read-only** macOS menu bar app for monitoring AI subscription quotas and API key balances — built natively with Swift & SwiftUI, inspired by the clean, frosted tray aesthetic of [`yetone/magpie`](https://github.com/yetone/magpie).

No local proxy gateway, no multi-account routing, no agent config rewriting, and zero telemetry.

## Highlights

- **Native macOS menu bar app**: Swift 6, SwiftUI, AppKit and Swift Charts. No Dock icon. Choose System, Light or Dark in General.
- **Quick panel**:
  - Click a provider logo to open the 440 pt panel. General → Menu bar lets you choose providers and hide values. Quotas are stacked in pairs, shortest cycles first; a single quota or balance uses the menu bar font. When all logos are hidden the bird keeps the panel accessible.
  - **Quota pacing**: X shows elapsed cycle time; Y always shows quota used. Above the dashed diagonal means faster than even pace. Hover to inspect the nearest reading or expand to compare rates. Only active windows with a known duration and reset are plotted. Local history lives in `~/.config/magpie-usage/history/snapshots.jsonl`.
  - Bundled PDF brand icons for all 12 providers, with light/dark template tinting for monochrome marks.
  - Segmented filter bar (`All` · `Subscriptions` · `Balances`), quick `LEFT / USED` toggle pill, quiet summary strip, tabular-nums percentages/balances/reset countdowns, and `4pt` rounded semantic quota progress bars.
- **Strictly Compliant Antigravity (`agy`) Monitoring**:
  - Uses **only** the official, unmodified `agy` CLI (`>= 1.5.22`) read-only command `agy usage --json`, or an opt-in passive `statusLine` JSON snapshot.
  - Runs with closed stdin, private temp working directory, `AGY_CLI_DISABLE_AUTO_UPDATE=true`, browser-launch guards (`BROWSER=/usr/bin/false`), 30s timeout, and 1 MiB output cap.
  - **Zero** third-party Google OAuth, **zero** cookie/token extraction, **zero** local internal RPC port probing, and **zero** direct Google internal HTTP requests.
  - Conservative default refresh cadence (**Manual Only** by default; optional 15m / 30m / 60m intervals).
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
- **Custom OpenAI-Compatible / OneAPI / NewAPI Relay** (`/api/user/self` with optional `New-Api-User` header, `/api/usage/token`, and `/v1/dashboard/billing/subscription` + `/usage`)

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
│   └── SettingsView.swift            # General, Subscriptions, API Keys, and About tabs
├── Tests/MagpieUsageCoreTests/       # Unit tests for parsers, formatters, version check, config
└── scripts/package-app.sh            # Release .app bundler, ad-hoc signer, and /Applications installer
```

## License & Acknowledgments

- **License**: Released under the [MIT License](LICENSE).
- **UI and icons**: The menu bar layout and glyph processing adapt [`yetone/magpie`’s tray renderer](https://github.com/yetone/magpie/blob/3ff573d5/internal/gui/trayimage_darwin.go). The quick panel and bundled provider marks reference its [UI assets](https://github.com/yetone/magpie/tree/3ff573d5/internal/gui/assets) (MIT, copyright © 2026 yetone). Brand marks belong to their respective owners.
- **Antigravity Compliance & Provider References**: The compliant `agy usage --json` + passive `statusLine` strategy and provider endpoint adaptations are inspired by [`steipete/CodexBar`](https://github.com/steipete/CodexBar).
