# EveryMac

[中文文档](./README_ZH.md) | **English**

An ultra-fast, lightweight, native macOS file search app inspired by Windows [Everything](https://www.voidtools.com/).

Click the menu bar icon (or press `⌥ Space`), type a few letters, see matches in milliseconds, and drag files directly into WeChat, Telegram, Finder, Mail, or any browser.

## Features

- **Blazing-Fast Native Indexer**: Multi-threaded POSIX `getattrlistbulk` directory scanner + binary disk cache for near-instant cold starts (< 150 ms) + real-time `FSEvents` incremental updates.
- **Drag & Drop Anywhere**: Built on native AppKit `NSTableView` dragging (`NSURL` pasteboard writer). Drag single or multiple files straight into WeChat, Finder, Slack, Mail, or browser upload dialogs.
- **Always-on-Top Pin Mode**: Pin the floating window above other apps so it never disappears while dragging files to chat apps.
- **One-Click & Keyboard Friendly**:
  - `⌥ Space` — Toggle search window globally (no Accessibility permission required)
  - `↑` / `↓` — Navigate results while typing
  - `Return` — Open selected file; `⌘ Return` — Reveal in Finder
  - `Space` / `⌘ Y` — Native macOS QuickLook preview
  - `⌘ C` — Copy actual file(s) to clipboard (paste straight into WeChat/Finder)
  - `⌘ ⇧ C` — Copy full file path(s)
  - Bottom quick-action buttons (`预览`, `复制文件`, `访达显示`, `打开`) for effortless one-handed mouse/trackpad use
- **Everything-Style Search Syntax**:
  - Space-separated AND terms: `invoice 2026`
  - Exclusion: `report !draft`
  - Extension filter: `ext:pdf;docx` or `*.png`
  - Path filter: `path:downloads`
  - Wildcards & Regex: `IMG_2026*.jpg`, `/^report_\d+\.pdf$/`
- **Tiny Native Binary**: Pure Swift (`AppKit` + `SwiftUI` + `QuickLookUI`), zero Electron, zero external dependencies.

## Build from Source

Requires macOS 13+ and Xcode Command Line Tools (`xcode-select --install`). No full Xcode installation needed.

```bash
git clone https://github.com/northbeam-dev/EveryMac.git
cd EveryMac

# Run unit tests
swift test

# Build EveryMac.app (output in ./dist/EveryMac.app)
./scripts/build_app.sh

# Build distributable DMG (output in ./dist/EveryMac-1.0.0-macOS.dmg)
./scripts/build_dmg.sh
```

Then drag `dist/EveryMac.app` into `/Applications` and open it.

## Permissions

EveryMac works immediately on user folders. If you want EveryMac to also index macOS-protected directories without prompts, grant **Full Disk Access** via **System Settings → Privacy & Security → Full Disk Access** (there is a one-click shortcut inside EveryMac's bottom bar and Settings).

## License

[MIT](./LICENSE)
