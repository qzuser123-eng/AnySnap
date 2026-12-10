<p align="center"><img src="Resources/AppIcon-1024.png" width="128" alt="AnySnap icon"></p>

# AnySnap

<p align="center"><b>English</b> · <a href="README.zh-CN.md">简体中文</a></p>

<p align="center">
  <a href="https://github.com/qzuser123-eng/AnySnap/releases/latest"><img src="https://img.shields.io/github/v/release/qzuser123-eng/AnySnap?label=release" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/platform-macOS%20%7C%20Windows-blue" alt="macOS | Windows">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT license"></a>
  <a href="https://mcpservers.org/servers/qzuser123-eng/anysnap"><img src="https://mcpservers.org/badge.svg" alt="Listed on mcpservers.org"></a>
  <a href="https://glama.ai/mcp/servers/qzuser123-eng/AnySnap"><img src="https://glama.ai/mcp/servers/qzuser123-eng/AnySnap/badges/score.svg" alt="AnySnap MCP server on Glama"></a>
</p>
<p align="center">
  <a href="https://github.com/qzuser123-eng/AnySnap/releases"><img src="https://img.shields.io/github/downloads/qzuser123-eng/AnySnap/total?label=downloads&color=brightgreen" alt="Downloads"></a>
  <a href="https://github.com/qzuser123-eng/AnySnap/stargazers"><img src="https://img.shields.io/github/stars/qzuser123-eng/AnySnap?style=flat&color=yellow" alt="GitHub stars"></a>
  <a href="https://github.com/qzuser123-eng/AnySnap/commits/main"><img src="https://img.shields.io/github/last-commit/qzuser123-eng/AnySnap?label=updated" alt="Last commit"></a>
  <a href="https://github.com/qzuser123-eng/AnySnap/actions/workflows/macos-build.yml"><img src="https://github.com/qzuser123-eng/AnySnap/actions/workflows/macos-build.yml/badge.svg" alt="macOS build"></a>
  <a href="https://github.com/qzuser123-eng/AnySnap/actions/workflows/windows.yml"><img src="https://github.com/qzuser123-eng/AnySnap/actions/workflows/windows.yml/badge.svg" alt="Windows tests"></a>
</p>

**A Codex-style "app snapshot" for any AI agent on macOS (and [Windows](#windows-preview)).** Press left ⌘ + right ⌘ to capture the frontmost window: AnySnap saves a screenshot *plus* the window's full text from the accessibility tree — including content scrolled off-screen — and useful context the picture can't show (file paths, a terminal's working directory, the other browser tabs …). Agents read it through an MCP server or a CLI, so it works with Claude Desktop, Claude Code (with any model backend, e.g. DeepSeek), Google Antigravity, Codex and others. If several AI apps are open, the capture goes to the one you used last — never into the wrong window.

<p align="center"><img src="docs/images/demo.gif" width="760" alt="AnySnap demo: capture a window, the agent reads text that was never on screen"></p>

## Same feature as Codex "App Snapshot"

AnySnap reproduces the **App Snapshot** feature of the Codex app and makes it available to other AI agents:

<p align="center"><img src="docs/images/codex-app-snapshot.png" width="520" alt="App Snapshot settings in the Codex app"></p>
<p align="center"><sub>The App Snapshot settings in the Codex app (screenshot, for comparison)</sub></p>

| | Codex App Snapshot | AnySnap |
|---|---|---|
| Hotkey to capture the frontmost window | ⌘ + ⌘ | Left ⌘ + right ⌘ (configurable) |
| Screenshot + window text, including text scrolled off-screen | ✅ | ✅ |
| Choose where snapshots are sent | ✅ | ✅ Auto (the AI app you used last) / Claude Desktop / clipboard / save only |
| Shutter sound + visual cue over the captured window | ✅ | ✅ 4 effects to choose from |
| Updates itself | ✅ | ✅ Checks GitHub daily, one click to install |
| "Mini" window | ✅ | — |
| Works with | Codex / ChatGPT | Claude Desktop, Claude Code (any backend, e.g. DeepSeek), Codex, ChatGPT, Google Antigravity, Cursor, Windsurf, and any agent that supports MCP or a CLI |

> AnySnap is an independent project and is not affiliated with or endorsed by OpenAI. Codex and ChatGPT are trademarks of OpenAI.

## Features

- Press **left ⌘ + right ⌘** (configurable) to capture the frontmost window; like Codex, the captured window gets a visual cue and a shutter sound plays, so you see exactly what was taken — pick the effect in the menu: glowing outline (default), white flash, viewfinder corners, flash + outline, or off
- Besides the screenshot, reads the window's **full text, including content scrolled off-screen**; falls back to OCR when Accessibility permission is not available
- Records context a screenshot can't show:

| Where | Extra context |
|---|---|
| Finder | Folder path, full paths of the selected files + size / modified date / type |
| Apps with an open file (Preview, Word, TextEdit …) | Full path of the file |
| Browsers (Chrome / Edge / Brave / Arc / Safari) | URL, plus titles and URLs of the other tabs in the window |
| Terminal / iTerm2 | Working directory and the running program |
| PDF readers | Current page |
| Excel / PowerPoint | Active sheet / current slide |
| Code editors | Cursor line |

- **Updates itself**: checks GitHub once a day (menu → Updates); a macOS update is installed only if it is signed with AnySnap's release certificate, so your permissions stay
- Where snapshots go: **auto** — pasted into the AI app you used most recently (Claude, Codex, ChatGPT, Antigravity, Cursor, Windsurf), never into some other window / send to Claude Desktop (only the screenshot appears in the chat box; the AI fetches the full text through MCP automatically) / copy to clipboard / save only

## Screenshots

<p align="center"><img src="docs/images/menu-destination.png" width="760" alt="AnySnap menu: snapshot destination"></p>
<p align="center"><sub>Menu bar menu — choose where snapshots go (Auto: the AI app you used last)</sub></p>

<p align="center"><img src="docs/images/menu-recent.png" width="760" alt="AnySnap menu: recent snapshots and retention"></p>
<p align="center"><sub>Recent snapshots, retention period (3 days by default) and "delete all"</sub></p>

<p align="center"><img src="docs/images/windows-tray-menu-en.png" width="700" alt="AnySnap on Windows: tray menu"></p>
<p align="center"><sub>Windows: the tray menu (real screenshot from the automated Windows test run)</sub></p>

## How it works

```
┌────────────── AnySnap.app (menu bar) ──────────────┐
│ hotkey → capture frontmost window → save → deliver │
└────────────────────────────────────────────────────┘
          │ deliver (Auto): paste the screenshot into the AI app you used last
          │   (Claude / Codex / ChatGPT / Antigravity / Cursor / Windsurf)
          │ ~/Library/Application Support/AnySnap/snapshots/<id>/
          │   screenshot.png / context.md / meta.json
          ▼
   anysnap (CLI, also an MCP server)
   ├─ Claude Desktop ── MCP
   ├─ Claude Code (Anthropic / DeepSeek / … backends) ── MCP or `anysnap latest --context`
   └─ Codex / other harnesses ── MCP or the CLI
```

## Install

### Download (easiest)

Requires macOS 14+ (Apple silicon or Intel).

1. Download `AnySnap-<version>-macOS.zip` from the [latest release](https://github.com/qzuser123-eng/AnySnap/releases/latest) and unzip it.
2. Move **AnySnap.app** into the `Applications` folder **inside your home folder** (`~/Applications`; create it if needed), so the paths below work as written.
3. Open it. The app is not notarized by Apple, so macOS blocks the first launch: go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway** (or run `xattr -dr com.apple.quarantine ~/Applications/AnySnap.app` once).

Every release is signed with the same (self-signed) "AnySnap Release" certificate, so macOS keeps the permissions below when you update.

### Build from source

Requires macOS 14+ and Xcode or the Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/qzuser123-eng/AnySnap.git && cd AnySnap
chmod +x scripts/*.sh
./scripts/make-dev-cert.sh   # optional, once: sign with a stable certificate so rebuilds keep permissions
./scripts/install.sh         # build, install to ~/Applications and launch
```

After the first launch, allow AnySnap in **System Settings → Privacy & Security**:
- **Accessibility**: global hotkey and reading window text
- **Screen Recording**: window screenshots

Then quit and reopen AnySnap from the menu bar. When it first reads Finder, Terminal, a browser or Office, macOS asks once whether AnySnap may control that app. The menu bar item **Permission status…** shows what is granted.

## Windows (preview)

AnySnap also runs on **Windows 10 / 11** (x64 and ARM64) as a small tray app. It does the same thing: press **left Ctrl + right Ctrl** to capture the front window's screenshot plus its full text (via Windows UI Automation, including content scrolled off-screen), and agents read it through the same MCP tools.


1. Download `AnySnap-<version>-Windows-x64.zip` (or `-arm64`) from the [latest release](https://github.com/qzuser123-eng/AnySnap/releases/latest) and unzip `AnySnap.exe` to a permanent folder, e.g. `%LOCALAPPDATA%\Programs\AnySnap`.
2. Run it. The exe is not code-signed, so SmartScreen may warn: click **More info → Run anyway**. AnySnap appears in the notification area of the taskbar (it may be under the **^** overflow arrow).
3. Right-click the tray icon → **Connect AI client (add MCP config)** → **Claude Desktop**, **Antigravity** or **Codex**, then restart that app (or run `AnySnap.exe connect claude|antigravity|codex`). For other agents use **Copy MCP config**, or:
   ```powershell
   claude mcp add -s user anysnap -- "$env:LOCALAPPDATA\Programs\AnySnap\AnySnap.exe" mcp
   codex mcp add anysnap -- "$env:LOCALAPPDATA\Programs\AnySnap\AnySnap.exe" mcp
   ```

No extra Windows permissions are needed. The tray menu has the same options as the macOS menu (where snapshots go — **Auto** by default, which pastes into the AI app you used last, clipboard format, hotkey incl. a custom one, keep-for days, start with Windows). Snapshots are stored in `%LOCALAPPDATA%\AnySnap\snapshots`.

What it reads: full document text (Notepad and other editors), the whole page plus URL and tabs in Chrome / Edge, the folder and the selected files' full paths in File Explorer, and OCR for windows without accessible text. Every change is tested automatically on a Windows machine on GitHub Actions (Notepad, Explorer, Edge, Chrome, the hotkey, the clipboard, auto-sending to the AI app, MCP); it hasn't been used much by real users yet, so [feedback](https://github.com/qzuser123-eng/AnySnap/issues) is very welcome. Not on Windows yet: a terminal's working directory and Office document details.

## Connect your agents

**One click:** menu bar icon → **Connect AI client (add MCP config)** → **Claude Desktop**, **Antigravity** or **Codex**. AnySnap writes the config for you (backing up the old file); on Windows the same item is in the tray menu. From a terminal: `anysnap connect claude` / `anysnap connect antigravity` / `anysnap connect codex` (Windows: `AnySnap.exe connect …`).

**Claude Desktop** (by hand): edit `~/Library/Application Support/Claude/claude_desktop_config.json`, then quit (⌘Q) and reopen Claude. Or run `ANYSNAP_ADD_CLAUDE_MCP=1 ./scripts/install.sh` to add it automatically (a backup is made first):

```json
{
  "mcpServers": {
    "anysnap": {
      "command": "/Users/<you>/Applications/AnySnap.app/Contents/Helpers/anysnap",
      "args": ["mcp"]
    }
  }
}
```

**Claude Code** (Anthropic, DeepSeek or other backends):

```bash
claude mcp add -s user anysnap -- ~/Applications/AnySnap.app/Contents/Helpers/anysnap mcp
```

**Codex CLI**: `codex mcp add anysnap -- ~/Applications/AnySnap.app/Contents/Helpers/anysnap mcp`

**Google Antigravity** (2.0 app, IDE and CLI): use the menu item above, or add the same `mcpServers` entry as for Claude Desktop to `~/.gemini/config/mcp_config.json` (Windows: `%USERPROFILE%\.gemini\config\mcp_config.json`; a workspace-only config goes in `.agents/mcp_config.json`). Then click **Refresh** in Antigravity's MCP Servers panel. Antigravity has no auto-paste target: set *After capture* to **Copy to clipboard** and paste into the agent panel, or simply ask the agent about "the window I just captured" and it fetches the snapshot over MCP.

**Harnesses without MCP**: add to their system prompt or AGENTS.md:
> When the user says "look at this window" or "what I just captured", run `anysnap latest --context` to read the snapshot; read the screenshot path in its output if you need the image.

### MCP tools

| Tool | What it does |
|---|---|
| `get_latest_snapshot` | Latest snapshot (the AI calls it automatically when you send a screenshot, to get the full text) |
| `capture_window` | Capture the frontmost window now (the AI client's own window is skipped); `app` targets a specific app |
| `list_snapshots` / `get_snapshot` | Browse earlier snapshots |

Text-only models (e.g. DeepSeek) should pass `include_screenshot: false`. Captures requested through MCP / CLI are performed by the running AnySnap.app, so they use AnySnap's own permissions.

## CLI

```bash
anysnap capture            # from a terminal, skips the terminal itself and captures the window behind it
anysnap capture --app Safari --context
anysnap latest --json
anysnap list
anysnap doctor             # check permissions
```

## Menu bar options

| Option | Description |
|---|---|
| Hotkey | Left + right ⌘ (default), left + right ⌥, double-tap ⌘, or record any shortcut |
| Snapshot destination | Send to Claude Desktop / copy to clipboard / save only |
| Clipboard format | Auto: screenshot only for Claude, a path reference for terminals, screenshot + context.md for other apps |
| Recent snapshots | Copy an earlier snapshot again, retention period, delete all snapshots |
| Include screenshot / Play sound / Launch at login | Toggles |

## Privacy

- Snapshots (screenshots and window text) stay on your Mac and are **deleted after 3 days by default** (1 / 7 / 30 days or forever are available); at most 100 are kept, and you can delete all of them at once
- Password managers (1Password, Bitwarden, KeePassXC, Keychain Access, Passwords …) are **never captured**
- **Note**: once connected through MCP, an AI can call `capture_window` to capture your current window without you pressing the hotkey. If you don't want that, only add AnySnap to an agent's MCP config when you need it
- No network access, no uploads: snapshots leave your Mac only through the agents you configure

## Development

```bash
AUTO_INSTALL=1 ./scripts/watch-build.sh   # rebuild, reinstall and relaunch on every source change
python3 scripts/make-icon.py              # regenerate the app icon
```

See [AGENTS.md](AGENTS.md) for the code layout.

## Known limitations

- Text quality depends on each app's accessibility support. Native apps, Safari, Chrome and Electron apps work well; apps that draw their own UI (some games, Java apps) may expose no text, in which case AnySnap falls back to OCR.
- From macOS 27.3, ordinary apps can't simply be added to the Accessibility list; full-text capture needs that permission, otherwise only OCR of the visible area is available.
- "Send to Claude Desktop" activates Claude and simulates ⌘V, so Claude's input box needs to have focus.

## Feedback

Feedback is very welcome! Report a bug or suggest a feature in [Issues](https://github.com/qzuser123-eng/AnySnap/issues/new/choose), or ask questions and share ideas in [Discussions](https://github.com/qzuser123-eng/AnySnap/discussions).

## License

[MIT](LICENSE) © 2026 qzuser
