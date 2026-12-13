# EveryMac

**中文文档** | [English](./README.md)

一款致敬 Windows [Everything](https://www.voidtools.com/zh-cn/) 的 macOS 原生极速文件搜索工具。

纯原生 Swift 开发，体积轻巧、毫秒级出结果。点击顶部菜单栏图标（或按下 `⌥ Space`）即可呼出悬浮搜索窗，搜到文件后**直接鼠标拖出就能发送到微信、访达、浏览器或邮件**，也可以一键复制文件直接粘贴发送。

## 核心特点

- **极速本地索引**：底层采用 macOS `getattrlistbulk` 多线程批量扫描 + 本地二进制缓存（二次启动毫秒级就绪）+ `FSEvents` 实时监听文件增删改，无需依赖 Spotlight。
- **原生拖拽发送（支持多选）**：基于 AppKit 原生 `NSTableView` 拖拽，直接按住文件拖进微信、飞书、Telegram、浏览器上传框或访达即可发送，支持同时框选/多选多个文件拖出。
- **悬浮置顶不遮挡**：默认支持窗口置顶（可随时一键开关），点击微信或拖拽文件时搜索窗不会消失，发送多个文件尤其顺手。
- **键鼠皆顺手**：
  - 点击顶部菜单栏图标、Dock 图标，或全局快捷键 `⌥ Space`（无需辅助功能权限）随时呼出
  - `↑` / `↓` 切换选中项，`Return` 打开文件，`⌘ Return` 在访达中显示
  - `Space`（列表内）或 `⌘ Y` 呼出 macOS 原生 QuickLook 快速预览
  - `⌘ C` 直接复制文件本身（切到微信 `⌘ V` 即可发送），`⌘ ⇧ C` 复制完整路径
  - 底部提供一键按钮（**预览** / **复制文件** / **访达显示** / **打开**），纯鼠标单手操作也很轻松
- **Everything 风格高级搜索语法**：
  - 多词空格组合：`合同 2026`
  - 排除关键词：`报告 !草稿`
  - 按后缀筛选：`*.pdf` 或 `ext:png;jpg;webp`
  - 按路径筛选：`path:Downloads`
  - 通配符与正则：`IMG_2026*.png`、`/^report_\d+\.pdf$/`
  - 顶部分类胶囊：一键筛选 文件夹 / 文档 / 图片 / 视频 / 音频 / 压缩包 / 应用

## 本地编译与打包

需要 macOS 13 及以上系统，仅需安装 Xcode Command Line Tools（`xcode-select --install`），无需安装完整 Xcode。

```bash
git clone https://github.com/northbeam-dev/EveryMac.git
cd EveryMac

# 运行单元测试
swift test

# 一键编译并打包 EveryMac.app（输出在 dist/EveryMac.app）
./scripts/build_app.sh

# 一键打包安装包 DMG（输出在 dist/EveryMac-1.0.0-macOS.dmg）
./scripts/build_dmg.sh
```

将生成的 `dist/EveryMac.app` 拖入「应用程序（Applications）」文件夹即可使用。

## 权限说明

- 首次打开时，系统可能会询问是否允许访问「桌面 / 文稿 / 下载」文件夹，点击「好」即可。
- 如需搜索更多受系统保护的目录，可点击软件底部或设置里的「完全磁盘访问权限」按钮一键跳转授权。

## 开源协议

本项目基于 [MIT License](./LICENSE) 开源，欢迎 Star、Issue 与 PR！
