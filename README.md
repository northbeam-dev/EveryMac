# EveryMac — Everything for macOS

[中文文档](./README_ZH.md) | **English** | [Website](https://northbeam-dev.github.io/EveryMac/) | [Download DMG](https://github.com/northbeam-dev/EveryMac/releases/latest) | [llms.txt](./llms.txt)

[![macOS 13+](https://img.shields.io/badge/macOS-13.0%2B-007AFF?logo=apple&logoColor=white)](https://github.com/northbeam-dev/EveryMac/releases/latest)
[![Swift](https://img.shields.io/badge/Swift-Pure%20Native-F05138?logo=swift&logoColor=white)](./Package.swift)
[![Size](https://img.shields.io/badge/App%20Size-~2.1%20MB-2EA44F)](https://github.com/northbeam-dev/EveryMac/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)
[![Release](https://img.shields.io/github/v/release/northbeam-dev/EveryMac?label=Release)](https://github.com/northbeam-dev/EveryMac/releases/latest)

**EveryMac** is a free, open-source, ultra-fast native macOS file search app inspired by Windows [Everything](https://www.voidtools.com/).

If you are looking for **the closest Windows Everything alternative on Mac** — click the menu bar icon (or press `⌥ Space`), type a few letters, get millisecond search results in a classic multi-column table, and **drag single or multiple files directly into WeChat, Telegram, Slack, Mail, Finder, or browser upload dialogs** without the search window disappearing.

---

## Why EveryMac? (Key Features)

- **True Everything-Style Local Index (No Spotlight Dependency)**: Multi-threaded POSIX `getattrlistbulk` directory scanner + persistent binary index cache for sub-second startup + real-time macOS `FSEvents` incremental updates.
- **Native Multi-File Drag & Drop Anywhere**: Built on AppKit `NSTableView` (`NSURL` pasteboard writer). Select one or many files and drag them straight into WeChat, Slack, Telegram, DingTalk, Finder, Mail, or Chrome.
- **Always-on-Top Pin Mode**: Pin the search window above other apps (`hidesOnDeactivate = false`) so clicking another app or dragging files never dismisses your results.
- **Tiny, 100% Native & Offline**: Pure Swift (`AppKit` + `SwiftUI` + `QuickLookUI`), **~2.1 MB** app bundle, zero Electron, zero third-party dependencies, zero telemetry.
- **Full Keyboard, Mouse & CJK IME Ergonomics**:
  - Global hotkey `⌥ Space` (uses Carbon `RegisterEventHotKey`, requires **no Accessibility permission**)
  - Full Chinese / Japanese / Korean input method (IME) support (Apple Pinyin, WeType, Sogou, Rime)
  - QuickLook preview (`Space` / `⌘ Y`), Copy actual file (`⌘ C`), Copy path (`⌘ ⇧ C`), Reveal in Finder (`⌘ Return`)
  - One-click bottom action buttons (**Preview**, **Copy File**, **Show in Finder**, **Open**) for effortless one-handed trackpad/mouse use

---

## Comparison: EveryMac vs Other macOS File Search Tools

| Feature | **EveryMac** | macOS Spotlight | Raycast / Alfred | Find Any File / EasyFind |
| :--- | :---: | :---: | :---: | :---: |
| **Instant In-Memory Filename Search** | Yes (`getattrlistbulk` + `FSEvents`) | Depends on `mds` index | Depends on Spotlight | Disk scan per query |
| **Independent of Spotlight Index** | Yes | No | No | Yes |
| **Classic Everything Multi-Column Table** | Yes (Name, Path, Size, Modified) | No | No | Yes |
| **Stays Open While Dragging Multiple Files** | Yes (Pin-on-Top) | No (auto-dismisses) | No (auto-dismisses) | Yes |
| **Everything Query Syntax (`ext:`, `!`, regex)** | Yes | Limited | Limited | Filter UI |
| **App Size** | **~2.1 MB** (Pure Swift) | Built-in | ~50–150 MB | ~10–25 MB |
| **Open Source (MIT) & 100% Free** | **Yes** | No | No (Closed Core) | No (Paid / Closed) |

---

## Everything-Style Search Syntax

| Syntax | Example | Description |
| :--- | :--- | :--- |
| Space (AND) | `invoice 2026` | Matches files containing both `invoice` and `2026` |
| Exclusion `!` | `report !draft` | Matches `report` while excluding anything with `draft` |
| Extension `ext:` | `ext:pdf;docx;xlsx` | Matches files with any of the listed extensions |
| Wildcard `*` / `?` | `*.png`, `IMG_2026*.jpg` | Glob pattern matching |
| Path Filter `path:` | `path:Downloads pdf` | Matches against full directory path |
| Regular Expression | `/^report_\d+\.pdf$/` | Case-insensitive regex match |
| Type Filter | `folder:`, `file:` | Filter strictly to folders or files (or use top category pills) |

---

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⌥ Space` | Toggle EveryMac window globally from any Space or fullscreen app |
| `↑` / `↓` | Move result selection (works directly while typing in the search box) |
| `Return` | Open selected file(s) with default app |
| `⌘ Return` | Reveal selected file(s) in Finder |
| `Space` / `⌘ Y` | Open native macOS QuickLook preview |
| `⌘ C` | Copy actual file(s) to clipboard (paste straight into WeChat / Finder / Mail) |
| `⌘ ⇧ C` | Copy full file path(s) |
| `⌘ ⌫` | Move selected file(s) to Trash |
| `Esc` | Clear search query first, press again to hide window |

---

## Installation

### Option 1: Download Prebuilt DMG (Recommended)
1. Download the latest `EveryMac-x.x.x-macOS.dmg` from [GitHub Releases](https://github.com/northbeam-dev/EveryMac/releases/latest).
2. Open the DMG and drag **EveryMac.app** into **Applications**.
3. Launch EveryMac (if macOS Gatekeeper warns about an ad-hoc signed open-source app, right-click → **Open**, or run `xattr -cr /Applications/EveryMac.app`).

### Option 2: Build from Source (No Full Xcode Required)
Requires **macOS 13+** and **Xcode Command Line Tools** (`xcode-select --install`):

```bash
git clone https://github.com/northbeam-dev/EveryMac.git
cd EveryMac

# Build EveryMac.app (output: ./dist/EveryMac.app)
./scripts/build_app.sh

# Build distributable DMG (output: ./dist/EveryMac-1.0.0-macOS.dmg)
./scripts/build_dmg.sh
```

---

## Architecture Overview

EveryMac is organized into two clean Swift Package Manager targets ([Package.swift](./Package.swift)):

1. **`EveryMacCore`** ([Sources/EveryMacCore](./Sources/EveryMacCore)):
   - [`FastScanner.swift`](./Sources/EveryMacCore/FastScanner.swift): Multi-threaded POSIX `getattrlistbulk` scanner reading filenames, types, sizes, and modification timestamps in bulk kernel batches.
   - [`IndexCache.swift`](./Sources/EveryMacCore/IndexCache.swift): Compact binary cache (`~/Library/Caches/EveryMac/index.v1.bin`) for near-instant cold starts.
   - [`FSEventsWatcher.swift`](./Sources/EveryMacCore/FSEventsWatcher.swift): Real-time `CoreServices` `FSEvents` listener keeping the in-memory index synced on file create/rename/modify/delete.
   - [`QueryEngine.swift`](./Sources/EveryMacCore/QueryEngine.swift): Millisecond query parser, filter engine, and relevance ranker.
2. **`EveryMac`** ([Sources/EveryMac](./Sources/EveryMac)):
   - Native AppKit `NSWindow` + SwiftUI toolbar + virtualized `NSTableView` with `NSURL` drag-and-drop, `QLPreviewPanel` QuickLook, and Carbon `RegisterEventHotKey`.

---

## Frequently Asked Questions (FAQ)

### Is there an app like Windows Everything for macOS?
Yes — **EveryMac** was specifically built to bring the speed, simplicity, and workflow of Windows voidtools Everything to macOS using native APFS/Darwin APIs (`getattrlistbulk` + `FSEvents`) without relying on Spotlight.

### How is EveryMac different from macOS Spotlight?
Spotlight relies on macOS's `mds` metadata daemon, auto-closes when you click another app, and makes multi-file dragging awkward. EveryMac maintains its own lightweight filename index in memory, stays pinned on screen so you can drag files directly into chat apps or Finder, and displays a sortable Name/Path/Size/Modified table.

### Does EveryMac require Full Disk Access?
No — EveryMac works out of the box on your Home folder, Applications, and external volumes (macOS may ask standard one-time folder prompts for Desktop/Documents/Downloads). If you want EveryMac to index additional system-protected folders without prompts, click **Full Disk Access** in the bottom status bar or Settings.

### Can I drag search results directly into WeChat, Slack, Mail, or Finder?
Yes. EveryMac implements native AppKit `NSTableView` `NSURL` dragging. You can drag single or multiple selected files directly into WeChat, Telegram, Slack, DingTalk, Finder, Mail, or browser file upload boxes — or press `⌘ C` to copy the file itself and `⌘ V` to paste it.

### Is EveryMac completely offline and open source?
Yes. EveryMac is licensed under the [MIT License](./LICENSE), makes zero network requests, collects zero telemetry, and runs 100% locally on your Mac.

---

## License

[MIT License](./LICENSE) — contributions, issues, and stars are welcome!
