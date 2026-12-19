<p align="center"><img src="docs/icon.png" width="128" alt="Tokenmaxxing icon: a spiral of small shapes winding into a glowing core"></p>

# Tokenmaxxing

A macOS menu bar app that helps you use the full AI quota you pay for, at the right pace.

It lives in the menu bar, with no Dock icon. Click the item to open the panel, and click again to close it. Right-click the item, or use ⚙︎, for settings.

`macOS 13+` · `Objective-C` · `MIT` · `no telemetry`

<table align="center">
  <tr>
    <td align="center"><img src="docs/panel-light.png" width="360" alt="Tokenmaxxing panel in light mode: four subscription cards with sample usage, pace bands, and quota pills"></td>
    <td align="center"><img src="docs/panel-dark.png" width="360" alt="Tokenmaxxing panel in dark mode: the same four sample cards, using the system dark colors"></td>
  </tr>
  <tr>
    <td colspan="2" align="center"><em>Sample data</em></td>
  </tr>
</table>

<table align="center">
  <tr>
    <td align="center"><img src="docs/menubar-light.png" alt="Menu bar item in light mode: a logo and the percent used for each subscription"></td>
    <td align="center"><img src="docs/menubar-dark.png" alt="Menu bar item in dark mode: a logo and the percent used for each subscription"></td>
  </tr>
</table>

## Why

AI subscriptions reset on a date. Spend the quota too slowly and the rest expires. Spend it too fast and it runs out with days still left. A percentage on its own does not tell those two apart.

Tokenmaxxing compares the quota you have used with the share of the period that has already passed. That gap is the pace: push, stay on pace, or slow down.

## How it reads your pace

The on-pace range is a band around the share of the period already gone. The default band is ±10 points. From the menu you can set ±5, ±10, ±15, or ±20.

| Pace | What you see |
|---|---|
| Below the band | Orange bar and 🔥. The pill is how much you can still use per day (`20% a day`). With less than a day left, the pill switches to per hour (`4% an hour`). |
| Inside the band | Green bar and 🧘. The same pill (`3% a day`). |
| Above the band | Red bar and 🛑. The pill is that pace as a ceiling (`max 5% a day`, or `max 4% an hour`). At 100% it says `Used up`. |

The emoji moves with the state: it flickers below the band, floats inside it, and pulses above it. With Reduce motion turned on in System Settings → Accessibility → Display, it stays still.

In the last 12 hours of a period of at least a day, when you are below the band and at least 20% is still left, the countdown and the pie turn orange. A ⚡︎ shows in the menu bar. ⚙︎ → Customize → Bolt in menu bar turns that mark off. It stays on unless you turn it off.

Each subscription is a card: logo, name, plan, and the quota pill. The bar's fill is your usage. The green band is the on-pace range. The tick is where you should be by now. Under the bar: the kind of limit, a compact countdown (`4d`, `15d`), and a pie of the time still left. A secondary window, such as 5 hours, is a ring with its percent, to the left of that row.

Hover the pill, the bar, or a ring for a short explanation. The pill says how much to use, or to stay under, before the reset. The bar names the on-pace range and where you should be by now. A ring gives its window, percent, and reset.

Click a card to open its details. Only one card is open at a time.

<p align="center">
  <img src="docs/panel-open-light.png" width="360" alt="Panel in light mode with the Grok card open: tiles for usage, the target and the projection, the pace and the reset countdown, the trend chart, and the plan line">
  <img src="docs/panel-open-dark.png" width="360" alt="The same open card in dark mode">
</p>

- **Used, target, at reset**: Used is how much you have used, and how far that is from the target ("23 less", "12 more", or "on target"). Target is where you should be by now, with the on-pace range. At reset is the projection: the waste when it rounds to 1% or more, full use when it rounds to under 1%, when you run out when you are above the band (the day in the value, the time in the detail), "limit reached" at 100%, and "too early" early in a period.
- **Per day, reset**: Per day is how much to use per day to reach 100% by the reset, or per hour when less than a day is left, or the ceiling to stay under until the reset when you are above the band. Reset is the countdown, the date, and a live seconds countdown.
- **Trend**: this period's usage, one point per read, against the ideal pace and its band, with a mark at now. This period only, no past periods. The chart starts with the second read; without a reset time there is no chart.
- **Plan line**: whether your plan fits, or which plan to consider and the monthly price difference. See [Plan advice](#plan-advice). Without a plan name, the card asks you to set one from ⚙︎.

When Kimi's `/usage` prints a split line (`kimi … · code …`), the card shows it under the bar, as in `Split: kimi 30% · code 25%`.

When a reset has passed and the next read has not come in yet, the card says so instead of a verdict. A card without a reset time says "Reset time unknown".

Stale data is shown without a verdict. The numbers stay on a neutral bar, without the pill, the band, or the tick, and the card says "stale data".

The menu bar shows a logo and the percent used for each subscription. The percent uses the bar's color. Dark mode follows the macOS appearance and uses the system colors.

The panel header shows the time of the last refresh round and the band width. ↻ reads every shown subscription now, without waiting for the timer (also ⚙︎ → Refresh now). A reading older than two hours is stale, and so is a card whose last read failed. If a read fails and returns no numbers, the previous numbers stay on the card and the open card names the error.

### The math

```
elapsed  = (period length − time to reset) / period length
expected = elapsed × 100
band     = expected ± 10 points   (adjustable: ±5, ±10, ±15, ±20)
```

- Below the band: `remaining / days to reset` per day, and `remaining / hours to reset` per hour. Waste is `100 − projection at the current pace`.
- Above the band: the run-out time is `now + remaining / current pace`, when that falls before the reset.

### Plan advice

The app estimates whether a larger or a smaller plan would fit you better. The advice is the last line of an open card. It uses your projected usage at the end of the period, averaged with your completed periods once you have some. With no history yet, that projection is discounted by 10%, because one partial period is noisy.

The price ladders live in `TMModel.m`. You can replace them with `~/Library/Application Support/Tokenmaxxing/plans.json` (⚙︎ → Open plans.json (plan prices)). When a provider does not publish the quota ratio between its plans, the advice is marked as an estimate. Kimi has no built-in ladder: add prices and capacities there if you want upgrade or downgrade advice.

## Supported subscriptions

| Subscription | Source | Windows |
|---|---|---|
| Grok (`grok`) | `grok usage --json` when it prints the plan, with no TUI. Grok 2.0.6 falls back to the TUI when the shell route says to run /usage inside grok, as do older builds without that command. A team-managed panel shows no individual limit, and the read fails | week |
| Kimi Code (`kimi`) | Opens the TUI, types `/usage`, and closes it without sending a message | month (or week), 5 hours |
| Claude (Claude Code) | `claude` TUI `/usage` is the usual source (no MCP servers, no permission prompts). ⚙︎ → Connect Claude… is an optional read-only keychain fallback, kept in memory until expiry, with no token refresh and no keychain writes | week (and 5 hours when the tool shows it) |
| Ollama (cloud) | The local Ollama server, `GET /api/balance` | week, session |

A TUI that opens on a sign-in screen is closed without typing anything, and the card says to log in from Terminal: the Enter after `/usage` would otherwise pick the highlighted sign-in method and open a browser login that dies with the process. The tools also run with `NO_OPEN_BROWSER=1`, and the whole process group is killed at the end, so nothing is left running.

When the Ollama app is closed, the read starts a short-lived headless `ollama serve` (no window) and stops it after the read.

These reads do not spend quota, with one exception. Every time Claude Code starts, it sends a one-token "quota" message. Turning that message off (`CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1`) makes `/usage` fail, so each Claude read costs one token. The app reads once per refresh: every 15, 20, 30, or 60 minutes, from ⚙︎ → Refresh every.

No telemetry. Grok, Kimi, and Claude are read through their own command-line tools, and Ollama is read from the local server. The app itself calls the network only for the optional Claude keychain fallback, and for an Ollama server you point it to with `ollamaURL`.

**Claude.** The usual source is the `claude` TUI: the app reads `/usage` from it. That start is what sends the one-token message above. The plan is read from `~/.claude.json` (`oauthAccount`) unless it is set by hand. Optional fallback: ⚙︎ → Connect Claude… reads "Claude Code-credentials" from the keychain once. macOS may ask. The access token, its expiry, and the plan name stay in memory until the token expires. The app never refreshes the token and never writes to the keychain. Later automatic reads do not touch the keychain. When the login has expired, open `claude` once so it renews its own login, then choose Connect Claude… again. Tokens are not written to disk or to logs.

**Kimi.** The CLI does not show the plan. Set it from ⚙︎ → Set the Kimi plan….

Reads run one at a time. A full round usually takes 25–60 seconds. The verdict is redrawn every minute, because it also depends on time passing, without reading the tools again.

## Requirements

- macOS 13 Ventura or later.
- Command Line Tools (`xcode-select --install`). The build uses `clang`. You do not need Xcode.
- For each subscription you want on screen: that CLI installed and logged in (`grok`, `kimi`, or `claude`), or a local Ollama server.

## Install

From source:

```bash
git clone https://github.com/oz20matto/Tokenmaxxing.git
cd Tokenmaxxing
./build.sh --install
```

`./build.sh --install` builds the app, copies it to `/Applications`, and launches it. The first time that copy in `/Applications` runs, it turns on open at login. Turn it off from ⚙︎ → Open at login. It stays off.

To update a copy you already installed:

```bash
git pull && ./build.sh
```

`./build.sh` rebuilds the app. If Tokenmaxxing is already in `/Applications`, the script replaces that copy and, when the app was running, launches it again.

## Signing and Gatekeeper

Tokenmaxxing is not notarized by Apple.

`build.sh` signs the app with a local self-signed certificate when you name one. Set `TOKENMAXXING_SIGN_IDENTITY`, or write the certificate name in `.signing-identity` (that file is not committed). The name has to match a certificate in your keychain. Otherwise the script uses an ad-hoc signature. A stable signature keeps the keychain permission across rebuilds.

An app you compile on your own Mac has no quarantine attribute, so Gatekeeper does not block it. A build you download can be blocked when it is quarantined and not notarized. Compile it yourself, or try to open that copy once and then choose System Settings → Privacy & Security → Open Anyway. On macOS 14 and earlier, right-click → Open also works.

People who already know the quarantine attribute can clear it with `xattr -dr com.apple.quarantine` on the app. Compiling it yourself is the straightforward path.

## Configuration

If a CLI is not in a usual location, point at it. For an Ollama server on another address, set `ollamaURL` to its base URL. When that key is unset, the app uses the local server on port 11434.

```bash
defaults write com.ozonllp.tokenmaxxing grokPath /path/to/grok
defaults write com.ozonllp.tokenmaxxing kimiPath /path/to/kimi
defaults write com.ozonllp.tokenmaxxing claudePath /path/to/claude
defaults write com.ozonllp.tokenmaxxing ollamaURL http://ollama.example:11434
```

⚙︎ → Refresh every sets the gap between reads: 15, 20, 30, or 60 minutes. The default is 20.

English is the base language. Italian is included. The app follows the system language, or your choice in ⚙︎ → Language (System, English, or Italiano).

⚙︎ → Menu bar → Logos is the default. Letters uses the initial instead of the logo.

⚙︎ → Customize turns the panel title on or off, and the logo, the name, and the plan on each card. Bolt in menu bar is in that submenu too.

⚙︎ → Subscriptions shown turns each card on or off.

⚙︎ → Notifications is on by default: one macOS notification when a subscription enters overmaxing, and one when the last hours still have a lot of quota left, each once per period of each window.

`~/Library/Application Support/Tokenmaxxing/` holds `history.json` (the closing value of each period, used for plan advice), monthly `samples-YYYY-MM.csv` files (one sample per successful read, kept for the current month and the two before it), `status.json` (the latest quotas, written while the app is running), and, if you create it, `plans.json`.

## Command line

```bash
Tokenmaxxing.app/Contents/MacOS/Tokenmaxxing --json
```

Prints the latest quotas as JSON and exits. It does not open a window and does not read the subscriptions again: it uses `status.json`, recomputes each verdict at the current time, and says how old the file is.

The file holds `version`, `generatedAt`, `tolerance`, and `providers` (`key`, `name`, `plan`, `fetchedAt`, `error`, `warning`, `windows` with `label`, `used`, `resetAt`, `period`, `primary`). The command adds `now`, `age`, `appRunning`, and, on each provider, `stale` and `verdict` (`state`, `strong`, `used`, `expected`, `lo`, `hi`, `elapsed`, `timeLeft`, `perDay`, `perHour`, `projected`, `waste`, `exhaustAt`, `headline`, `detail`). `verdict` is null when that provider has no window. Dates are Unix seconds. `headline` and `detail` are always English; `error` and `warning` are in the app's language. With state `unknown` the verdict numbers are null. `stale` is true when the last read failed, is older than 2 hours, or has no time. A provider turned off in the app is not in the file; one not read yet since the app started keeps its previous entry. A missing or invalid file prints `{"error": "..."}` and exits with status 1.

## Development

```bash
./build.sh --harness
tools/bin/harness <folder>
```

`./build.sh --harness` also builds `tools/bin/harness` and `tools/bin/test-logic`.

`tools/bin/harness <folder>` writes the panel, the panel with the Grok card open, and the menu bar to PNG, in light and dark, in English and Italian, using sample data. Run it from the repository folder. Sample mode uses a fixed made-up day at 10:00 local time, so every run gives the same images. It also uses an empty home folder, so the plan line never reads your own `history.json` or `plans.json`. `--live` reads the four sources and uses the real time. `TM_NO_CLAUDE=1` skips Claude. `TM_SCALE=2` writes those PNGs at double density: twice the pixels, same size in points.

`tools/bin/test-logic` prints verdicts for fixed examples. `--it` uses Italian. `--live` reads the four sources.

| File | Role |
|---|---|
| `main.m` | Process entry |
| `TMAppDelegate` | Menu bar, refresh timer, settings |
| `TMModel` | Pace verdict, plan advice, history |
| `TMReaders` | Grok, Kimi, Claude, and Ollama readers |
| `TMViews` | Panel, cards, menu bar title |
| `TMLocale` | Language and string lookup |
| `tools/` | `harness.m` (PNG shots) and `test-logic.m` (verdicts) |

Strings: the key is the English sentence. Italian translations live in `Resources/it.lproj/Localizable.strings`.

## Credits

- Claude, Kimi, and Ollama logos: [Simple Icons](https://simpleicons.org), CC0 1.0.
- Grok logo: [LobeHub Icons](https://github.com/lobehub/lobe-icons), MIT License, Copyright (c) 2023 LobeHub. The full notice is in `Resources/logos/LICENSE-lobehub.txt`.
- Titan One font: SIL Open Font License 1.1, in `Resources/fonts/TitanOne-OFL.txt`.

Claude, Grok, Kimi, and Ollama are trademarks of their respective owners. Tokenmaxxing is not affiliated with or endorsed by them.

---
Made by [Ozon LLP](https://ozonllp.com) · MIT License
