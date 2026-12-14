# EveryMac — macOS 原生版 Everything 极速文件搜索工具

**中文文档** | [English](./README.md) | [官网主页](https://northbeam-dev.github.io/EveryMac/) | [下载 DMG 安装包](https://github.com/northbeam-dev/EveryMac/releases/latest) | [llms.txt](./llms.txt)

[![macOS 13+](https://img.shields.io/badge/macOS-13.0%2B-007AFF?logo=apple&logoColor=white)](https://github.com/northbeam-dev/EveryMac/releases/latest)
[![Swift](https://img.shields.io/badge/Swift-纯原生开发-F05138?logo=swift&logoColor=white)](./Package.swift)
[![Size](https://img.shields.io/badge/体积-~2.1%20MB-2EA44F)](https://github.com/northbeam-dev/EveryMac/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)
[![Release](https://img.shields.io/github/v/release/northbeam-dev/EveryMac?label=最新版本)](https://github.com/northbeam-dev/EveryMac/releases/latest)

**EveryMac** 是一款免费开源、纯原生 Swift 打造的 **macOS 版 [Everything](https://www.voidtools.com/zh-cn/) 文件搜索工具**。

如果你在 Mac 上一直寻找像 Windows Everything 一样轻量、秒开、秒搜的工具：点击顶部菜单栏图标（或按 `⌥ Space`），输入几个字即可毫秒级出结果，搜到文件后**直接按住拖进微信、飞书、Telegram、访达、邮件或浏览器上传框就能发送**，窗口支持置顶不消失。

---

## 核心特性

- **真正像 Everything 的自建极速索引（不依赖 Spotlight）**：底层采用 macOS `getattrlistbulk` 多线程批量目录扫描 + 本地二进制缓存（二次启动毫秒级就绪）+ `FSEvents` 实时监听文件增删改。
- **原生单选/多选拖拽发送**：基于 AppKit 原生 `NSTableView` 拖拽（`NSURL`），直接按住一个或多个文件拖进微信、钉钉、Slack、访达或网页即可发送。
- **窗口悬浮置顶不遮挡**：默认开启窗口置顶（可随时一键开关），切换微信或拖动文件时搜索窗口不会消失，连续发文件极其顺手。
- **超轻巧纯原生、完全离线**：纯 Swift（`AppKit` + `SwiftUI` + `QuickLookUI`），App 体积仅 **~2.1 MB**，无 Electron、无第三方依赖、无联网遥测。
- **键鼠与中文输入法全面友好**：
  - 全局快捷键 `⌥ Space` 随时呼出（无需辅助功能权限）
  - 完整适配苹果拼音、微信输入法、搜狗、鼠须管 Rime 等中文输入法
  - 空格 / `⌘ Y` 呼出 macOS 原生 QuickLook 预览，`⌘ C` 直接复制文件本身（切微信 `⌘ V` 发送），`⌘ ⇧ C` 复制路径
  - 底部提供 **预览 / 复制文件 / 访达显示 / 打开** 一键按钮，单手鼠标操作也很轻松

---

## 与其他 Mac 文件搜索工具对比

| 特性 | **EveryMac** | 系统 Spotlight | Raycast / Alfred | Find Any File / EasyFind |
| :--- | :---: | :---: | :---: | :---: |
| **内存级毫秒实时搜索** | 支持（`getattrlistbulk` + `FSEvents`） | 依赖 `mds` 索引 | 依赖 Spotlight | 每次搜索实时扫盘 |
| **脱离 Spotlight 独立工作** | 是 | 否 | 否 | 是 |
| **经典 Everything 多列排序表格** | 是（名称/路径/大小/修改时间） | 否 | 否 | 是 |
| **拖拽多文件到微信时窗口不消失** | 是（支持悬浮置顶） | 否（失焦消失） | 否（失焦消失） | 是 |
| **Everything 搜索语法（`ext:`、`!`、正则）** | 支持 | 有限 | 有限 | 图形条件筛选 |
| **软件体积** | **~2.1 MB**（纯 Swift） | 系统内置 | ~50–150 MB | ~10–25 MB |
| **MIT 开源且完全免费** | **是** | 否 | 否（闭源） | 否（付费/闭源） |

---

## 支持的 Everything 搜索语法

| 语法 | 示例 | 说明 |
| :--- | :--- | :--- |
| 空格多词（AND） | `合同 2026` | 同时包含「合同」和「2026」 |
| 排除词 `!` | `报告 !草稿` | 包含「报告」但排除「草稿」 |
| 后缀筛选 `ext:` | `ext:pdf;docx;xlsx` | 按多个后缀名组合筛选 |
| 通配符 `*` / `?` | `*.png`、`IMG_2026*.jpg` | 通配符精准匹配 |
| 路径筛选 `path:` | `path:Downloads pdf` | 按目录路径筛选 |
| 正则表达式 | `/^report_\d+\.pdf$/` | 不区分大小写的正则搜索 |
| 类型筛选 | `folder:`、`file:` | 仅搜文件夹或文件（也可直接点顶部分类胶囊） |

---

## 快捷键一览

| 快捷键 | 功能 |
| :--- | :--- |
| `⌥ Space` | 全局呼出 / 隐藏 EveryMac 搜索窗口 |
| `↑` / `↓` | 切换选中项（在搜索框打字时即可直接操作） |
| `Return` | 使用默认应用打开选中文件 |
| `⌘ Return` | 在访达（Finder）中定位选中文件 |
| `Space` / `⌘ Y` | 呼出 macOS 原生 QuickLook 快速预览 |
| `⌘ C` | 复制文件本身到剪贴板（切到微信 `⌘ V` 直接发送） |
| `⌘ ⇧ C` | 复制完整文件路径 |
| `⌘ ⌫` | 移到废纸篓 |
| `Esc` | 先清空搜索词，再按一次隐藏窗口 |

---

## 安装与使用

### 方式一：直接下载 DMG 安装包（推荐）
1. 前往 [GitHub Releases](https://github.com/northbeam-dev/EveryMac/releases/latest) 下载最新的 `EveryMac-x.x.x-macOS.dmg`。
2. 打开 DMG，将 **EveryMac.app** 拖入「应用程序（Applications）」文件夹。
3. 打开使用（如首次打开系统提示无法验证开发者，可右键 → 打开，或在终端执行 `xattr -cr /Applications/EveryMac.app`）。

### 方式二：从源码本地编译（无需安装完整 Xcode）
需要 macOS 13+ 与 Xcode Command Line Tools（`xcode-select --install`）：

```bash
git clone https://github.com/northbeam-dev/EveryMac.git
cd EveryMac

# 编译并打包 EveryMac.app（输出在 dist/EveryMac.app）
./scripts/build_app.sh

# 打包 DMG 安装包（输出在 dist/EveryMac-1.0.0-macOS.dmg）
./scripts/build_dmg.sh
```

---

## 常见问题（FAQ）

### Mac 上有没有类似 Windows Everything 的开源搜索软件？
有，**EveryMac** 就是专门为 macOS 打造的开源版 Everything 替代品。它不依赖系统 Spotlight，直接基于 macOS 底层 `getattrlistbulk` 和 `FSEvents` 构建本地文件索引，开箱即用。

### 为什么我用微信发文件时 EveryMac 更顺手？
因为 EveryMac 默认开启**悬浮置顶**且失焦不隐藏，搜到文件后你可以直接拖进微信聊天窗，或者按 `⌘ C` 复制文件切到微信 `⌘ V` 发送，无需反复切回访达找文件。

### 是否需要开启「完全磁盘访问权限」？
不是必须的。默认即可索引你的用户目录、应用程序和外接磁盘（首次可能弹出系统的桌面/文稿/下载授权提示，点「好」即可）。如需搜索更多受系统保护的目录，可点击软件底部或设置中的「完全磁盘访问权限」一键跳转开启。

---

## 开源协议

本项目基于 [MIT License](./LICENSE) 开源，欢迎 Star、提 Issue 或 PR！
