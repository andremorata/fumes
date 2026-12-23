# Fumes

[Português do Brasil](README.pt-BR.md)

Fumes shows subscription usage in the menu bar on macOS 14 or later. Next to each logo, you’ll see the highest current usage percentage for Claude Code, Codex, or Gemini (Antigravity). Click a bar to see the history for that quota window. The vertical line shows how much time has elapsed.

The app follows your Mac’s language settings. To change just this app, open **System Settings → General → Language & Region → Applications**. Choose English or Brazilian Portuguese. European Portuguese also uses the Brazilian translation. English is the fallback. Dates, weekdays, and numbers follow your regional settings.

## Install with Homebrew

The cask requires Apple silicon and macOS 14 or later. Once the first release is published, install it with this command.

```sh
brew install --cask andremorata/tap/fumes
```

[Homebrew 6](https://docs.brew.sh/Tap-Trust) trusts just this cask when you use its full name. No separate `brew trust` command is needed.

Fumes is free under the [MIT license](LICENSE). It’s an independent project with no affiliation with Anthropic, OpenAI, or Google.

The monochrome logos come from [Lobe Icons](https://github.com/lobehub/lobe-icons/tree/c71762f85b4eb965f369de91a1063cd5cebbd623/packages/static-svg/icons) under its [MIT license](Sources/FumesCore/Resources/LobeIcons-LICENSE.txt). The trademarks belong to their respective owners.

## Build, test, and open

Use Xcode with Swift 5.10 or later. Open `Package.swift` in Xcode or run these commands from the project root.

```sh
./scripts/build.sh build/novo/Fumes.app
python3 scripts/test.py build/novo/Fumes.app
open build/novo/Fumes.app --args --demo
```

Both scripts default to `build/novo/Fumes.app`. The build script signs a temporary copy with an ad hoc signature and the hardened runtime. It verifies the signature and installs the app with an atomic rename. Quit the old version before opening the new one.

Tests use Python 3 and fake CLIs. Set `FUMES_TEST_CLI` to the official Codex executable to run the optional signed-out test. It uses temporary `HOME` and `CODEX_HOME` directories. Demo mode uses sample data in memory. The tests run a temporary copy of the app and save 16 screenshots in `build/screenshots/en/` and `build/screenshots/pt-BR/`.

The version comes from `CFBundleShortVersionString` in `Support/Info.plist`. Run `make test` to build and test locally. Run `make zip` to package the existing app. Local builds use ad hoc signing unless you set `CODESIGN_IDENTITY`. The release workflow checks that the tag matches the version, signs with Developer ID, notarizes the app, staples the ticket, and packages it again.

## Set up integrations

Open the app without `--demo` and click the gear. Sign in to each official client before enabling it. Integrations, alerts, and Open at Login are off by default. Updates keep your settings.

The app looks in `~/.local/bin`, `/opt/homebrew/bin`, and `/usr/local/bin`. Click **Choose…** to select an official executable. Click the circular arrow to refresh now. Automatic checks run every 5 minutes. After a failure, the delay between retries increases.

- **Claude Code** runs `claude -p /usage` with tools, external MCP servers, and session persistence disabled for this check. The app reads only the overall session and weekly limits in `usage_report`. Usage can go down if the CLI reports a correction.
- **Codex** uses the [app-server](https://developers.openai.com/codex/app-server/) over stdio and calls `account/rateLimits/read`. A partial `account/rateLimits/updated` event triggers a fresh read. The duration identifies the window. ChatGPT on the web may have different limits.
- **Gemini (Antigravity)** runs `agy usage --json`. The app reads only `gemini-5h` and `gemini-weekly`. It needs the remaining fraction to show a percentage and the reset time to make a forecast. [Gemini on the web](https://gemini.google.com/usage) may show a different quota.

Claude and Antigravity run in `/`. Each check has a 15-second timeout and a 1 MiB output limit. The app reports a sign-in problem only when these clients return a structured authentication code. It never extracts quotas from free text.

## History, alerts, and privacy

Fumes reads quota data from the official CLIs you enable. It stores usage percentages, quota windows, timestamps, reset times, and alert flags. It doesn’t save prompts, tokens, or raw CLI responses. The official clients handle sign-in and network requests.

- History covers today and the previous 29 local calendar days. Readings expire after 1 hour or at reset, whichever comes first. Only a reading from the next cycle confirms a reset. The tolerance is 2 minutes.
- Each window stores at most one sample per cycle every 5 minutes, except for alerts. The panel and alerts use every accepted reading. macOS asks for permission only when you enable alerts. Choose 70%, 85%, 95%, a warning before you reach the limit, or reset confirmation. If usage crosses several thresholds, only the highest selected one triggers an alert. The app suggests the provider with the lowest peak among those with all windows available and below 70%.
- The chart counts increases above the highest value seen in a cycle. Each increase counts toward the local day of the later reading. Gaps over 1 hour that cross midnight are excluded. The comparison shows today’s usage minus the daily average in percentage points. It needs a measured change today and data for 3 of the previous 7 days or 10 of the previous 29.
- Short-term forecasts need 3 readings showing an increase over at least 15 minutes in the last 2 hours. Gaps can’t exceed 1 hour. Windows of 24 hours or longer use the cycle average after 24 hours have passed. The app shows an estimate only if you’re likely to reach the limit before reset.
- SwiftData stores metrics, dates, and alert flags in `~/Library/Application Support/Fumes/`. Preferences, including executable paths, use the `com.andremorata.fumes` domain. History combines accounts from the same provider.
- To remove everything, turn off Open at Login and quit the app. For Homebrew, run `brew uninstall --cask --zap fumes`. Otherwise, delete the data folder and the app, then run `defaults delete com.andremorata.fumes`. Clear delivered notifications in Notification Center.
