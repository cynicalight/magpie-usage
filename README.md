<p align="center">
  <img src="assets/app-icon.png" width="112" height="112" alt="">
</p>
<h1 align="center">Only Usage</h1>
<p align="center">Track AI quotas and API balances in a native macOS Liquid Glass menu bar panel.<br>Read-only monitoring, no proxy or gateway, no telemetry.</p>
<p align="center">
  <img alt="macOS 26 or later" src="https://img.shields.io/badge/macOS-26%2B-222222?logo=apple">
  <img alt="Swift 6.2 or later" src="https://img.shields.io/badge/Swift-6.2%2B-F05138?logo=swift&logoColor=white">
  <a href="LICENSE"><img alt="GPL-3.0" src="https://img.shields.io/badge/license-GPL--3.0-2868AA"></a>
</p>

<p align="center">
  <img src="assets/preview-overview-dark.png" width="48%" alt="Overview with quota rings, balances and local token activity">
  <img src="assets/preview-detail-dark.png" width="48%" alt="Provider details with reset times, quota pacing and daily token usage">
</p>

## Features

- **Menu bar at a glance.** Combine 16 pt provider logos with two rows of monospaced figures. In **Allowances**, drag logos to reorder them, choose quota windows and preview the result at actual size.
- **Native Liquid Glass.** The panel fits its contents. Choose Follow System, Light or Dark in **General** and adjust Backdrop Opacity while the panel is open.
- **Quota pacing.** Drag quota cards to reorder the three-column masonry grid. Balances fill the shortest column. Separate 5h and 7d rings show each available window. A tick marks where an even spending rate would put you now; the chart compares actual use with the diagonal baseline. Green means on budget, amber means spending faster.
- **Read-only Antigravity.** Only Usage reads quotas from `agy usage --json` or a passive `statusLine` snapshot. If a successful CLI report omits the email, Only Usage can read the official startup banner once per launch in an already trusted workspace. It sends no input, never accepts a trust prompt, and stops within seconds. `statusLine only` starts no CLI. Only Usage never reads Google OAuth tokens, extracts cookies or probes internal RPC ports.
- **Local token activity.** Compare daily, weekly, monthly and yearly totals, inspect each source’s share and explore the activity heatmap. Counts come from Claude Code project logs, Codex rollouts and Antigravity planner counters. Missing reports are not estimated.
- **Accounts and relays.** Track DeepSeek balances, NewAPI and OneAPI relays, and Zhipu GLM Coding Plan quotas. Group multiple keys, copy one or all, fetch model IDs and website icons, or import a `.magpie-backup` locally.
- **Failed checks.** Overview shows only reported quotas and balances. Providers without a balance endpoint stay in **Providers** without a warning. For failed requests, select a provider logo or open **Providers** to see a short message and retry.

## Installation & requirements

Build on **macOS 26+** with **Swift 6.2+**, the macOS SDK, `iconutil` and `codesign`. The installer builds a Release bundle, ad-hoc signs it and installs the app and importer for local use.

```sh
git clone https://github.com/cynicalight/only-usage.git
cd only-usage
bash scripts/package-app.sh --install && open /Applications/OnlyUsage.app
```

Closing the main window leaves the menu bar active. Open the app again to manage providers. For a menu-bar-only cold start, use `open -a OnlyUsage --args --silent`.

| Data source | What you need |
| --- | --- |
| Antigravity | Official `agy` CLI **1.5.22+** for live quotas, or a passive `statusLine` snapshot. Refresh is manual by default. |
| Codex, Claude Code, Gemini CLI | [CodexBar](https://github.com/steipete/CodexBar) for subscription quotas. Local token reporting does not require it. |
| API balances and spend | A key for the provider. OpenAI and Anthropic organization cost reports require admin keys. |

To run the tests, use `swift test -Xswiftc -warnings-as-errors`. Omit `--install` to build `dist/OnlyUsage.app` without replacing the installed app.

## Set up a provider

In **Providers**, click **+**. Enter the base URL and key, then use **Test** before saving. Click a masked key to copy it, or a key count to copy all keys, one per line. Right-click a row to copy the base URL. In the panel, select a provider logo to see its quota windows and, when available, local token totals and 30 days of daily usage. Click an account card to edit that account, or right-click to refresh it.

### Environment keys

At launch, Only Usage checks the process environment and literal `export NAME=value` lines in `~/.zshrc`, `~/.zprofile`, `~/.zshenv`, `~/.bashrc` and `~/.bash_profile`. It does not run your shell or expand expressions. Process values take precedence.

**Admin keys start monitoring automatically.** Only Usage recognizes OpenAI `sk-admin-` and Anthropic `sk-ant-admin` prefixes under any variable name and queries the respective official billing endpoint. A newly imported OpenAI admin key disables an unmodified, automatically imported `OPENAI_API_KEY` project key without deleting it.

Other keys are saved under **Disabled providers**. The app checks variables containing `OPENAI` for keys and recognizes `*_API_KEY` for `ANTHROPIC`, `DEEPSEEK`, `OPENROUTER`, `MOONSHOT`, `KIMI`, `SILICONFLOW`, `MINIMAX`, `GEMINI`, `GOOGLE`, `ZHIPU`, `QWEN`, `AIHUBMIX` and `ARK`. Check the destination before enabling a key, especially if you use a relay.

Existing keys are skipped regardless of their names. Local fingerprints prevent removed imports from returning at startup. Use the circular arrow beside the Providers search field to rescan and restore removed keys.

### Balance support

| Provider | Report |
| --- | --- |
| DeepSeek, SiliconFlow, Moonshot / Kimi, OpenRouter | Balance or available credits |
| MiniMax, Zhipu GLM / Z.ai | Coding Plan allowances |
| OpenAI | Organization spend over the last 30 days, with daily costs in UTC |
| Anthropic | Organization spend this month |
| NewAPI, OneAPI, OpenAI-compatible relays | Token, billing or user quota where supported. Unlimited tokens may require user quota access. |

**Fetch models** reads `/v1/models` with the current key. Filter the results and save to keep model IDs locally. **Get icon** can fetch a site logo without sending the API key, including from a parent domain. You can also choose a local image, built-in mark or letter tile.

<details>
<summary>Custom balance queries</summary>

Choose **Advanced → Balance query → Custom**. Enter an HTTPS URL or a path relative to the base URL. An absolute URL sends the key to that host, so check it before testing. Plain HTTP is limited to loopback. Custom queries do not follow redirects.

Leave the key header empty for `Authorization: Bearer …`, or specify a header such as `X-API-Key` to send the raw key. Add any other required headers, such as `New-Api-User`, separately.

| JSON path | Divisor | Result |
| --- | ---: | --- |
| `data.quota` | 500000 | 625000 units → $1.25 |
| `balance_infos.0.total_balance` | 1 | First array entry |
| `total_available` | 1 | Top-level balance |

Choose `$`, `¥` or `Credits`. **Test** reads the unsaved fields without recording history. Save to apply the query to refreshes.

</details>

<details>
<summary>Import a Magpie v1 backup</summary>

Preview a trusted backup, then repeat without `--dry-run`. Enter the passphrase at the hidden terminal prompt.

```sh
~/.local/bin/only-usage-import --dry-run /path/to/your.magpie-backup
~/.local/bin/only-usage-import /path/to/your.magpie-backup
```

The importer reads [Magpie v1](https://github.com/yetone/magpie/blob/fe47af5ce1f2f94c3c304fea131c9490cc1be8f3/internal/backup/backup.go) provider keys and named extra keys, not subscription sign-ins or OAuth credentials. It skips duplicates and preserves existing settings. A dry run neither writes files nor restarts the app.

</details>

## Privacy & security

Only Usage processes local logs on your Mac and never uploads conversations. It does not route inference traffic, change agent settings or collect telemetry. **Read-only does not mean offline:** live quota checks use the configured CLIs, and balance and model requests send credentials to the configured endpoints.

- Subscription identities stay in memory. Only Usage reads display fields from usage reports, Antigravity profile metadata, the local Codex ID token payload, Claude Code’s account and Gemini CLI’s active account. It never reads Google OAuth tokens. **Hide accounts** masks addresses in Providers, the editor and the panel; clicking the copy icon still copies the full email.
- `~/.config/only-usage/config.json` stores keys as **plaintext**, not in Keychain. Files are owner-only (`0600`). History and cached icons live in `history/` and `icons/`. Keep these files and backups out of bug reports.
- On first launch, if the new directory is absent, Only Usage copies the most recent predecessor’s configuration, history and icons. It leaves the source intact and never merges into an existing directory.
- TLS verification is on by default. **Skip TLS** applies only to the base URL host and port. An impersonator could read your key if you disable verification.

## Credits & acknowledgments

Only Usage © 2026 cynicalight is distributed under the [GNU GPL-3.0 License](LICENSE). Original notices are in [LICENSES](LICENSES/).

| Project | License | Contribution |
| --- | --- | --- |
| [Duoasa/QuotaView](https://github.com/Duoasa/QuotaView/tree/04d4732) | GPL-3.0 | Native Liquid Glass panel, Swift/AppKit graphics, card layout, drag interaction, local token aggregation and heatmap design |
| [yetone/magpie](https://github.com/yetone/magpie) | [MIT](LICENSES/magpie-MIT.txt) | Menu bar logos and figures, pace ticks and diagonal curves, provider list and editor, balance and GLM probes, icons |
| [steipete/CodexBar](https://github.com/steipete/CodexBar) | [MIT](LICENSES/CodexBar-MIT.txt) | Official CLI and passive `statusLine` approach to read-only Antigravity monitoring |

The menu bar renderer and provider marks draw on Magpie’s [tray renderer](https://github.com/yetone/magpie/blob/3ff573d5/internal/gui/trayimage_darwin.go) and [UI assets](https://github.com/yetone/magpie/tree/3ff573d5/internal/gui/assets) (MIT, © 2026 yetone). Brand marks belong to their respective owners.
