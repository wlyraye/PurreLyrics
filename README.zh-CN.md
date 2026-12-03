# PurreLyrics

[English](README.md) | [简体中文](README.zh-CN.md)

一款受游戏王 *Purrely（纯爱妖精）* 启发的轻量级原生 **macOS 26** 菜单栏纯歌词工具。菜单栏在播放时**只展示纯粹的实时同步歌词**，不塞入任何播放/切歌/红心按钮，保持菜单栏干净克制。

## 核心特性

- **固定宽度纯净菜单栏歌词**
  - 支持自定义菜单栏固定宽度（`100–340 pt`）与字号（`12 / 13 / 14 pt`），不会因为每句歌词长短变化导致菜单栏图标左右跳动。
  - 超长歌词由 WindowServer GPU 驱动平滑横向滚动展示。
  - 内置音频输出延迟补偿，并支持按毫秒（`ms`）微调歌词时间轴偏移。

- **多音源官方原生歌词 & 拖拽优先级**
  - **网易云音乐**（`com.netease.163music`）：开箱即用，自动匹配并解析官方同步 LRC 歌词。*（提示：建议先关闭网易云音乐自带的菜单栏歌词以免重叠。）*
  - **Apple Music**（`com.apple.Music`）：在 **设置 → 来源** 中通过官方网页登录一次 Apple Music 后（基于无痕 `WKWebView` 直连 `music.apple.com`，PurreLyrics 不会接触你的密码或双重验证码），直接通过 `MediaRemote` 提供的精确曲库 `adamID` 拉取官方原生逐字/逐行 **TTML** 同步歌词。
  - **多源优先级拖拽排序**：在 **设置 → 来源** 中按住左侧三条线上下拖动即可调整顺序；仅在多个来源**同时播放**时按顺序优先展示，只有一个来源播放时始终展示正在播放的来源。

- **精准手势与右键下拉控制栏**
  - **左键双击**菜单栏歌词：仅对当前正在展示歌词的音乐软件执行播放/暂停（绝不误触暂停 Chrome、Safari、Bilibili、YouTube 等浏览器视频，且无点击高亮闪烁动画）。
  - **右键单击**歌词或图标：弹出固定宽度下拉栏，展示当前音源专属单色小图标、带停顿平滑滚动的歌名、**上一首 / 播放暂停 / 下一首**胶囊控制行，以及 **设置** 与 **退出**。
  - 按住 **`⌘` + 拖动**可自由调整菜单栏位置（固定无障碍标识 `PurreLyricsBarItem`，原生兼容 **FlexBar**）。

- **可定制暂停行为与多款菜单栏图标**
  - 支持选择暂停时 **折叠为菜单栏图标**（可在 **星星**、**Purrel 头部**、**网易云音乐**、**Apple Music** 四款单色模板图标间自由切换）或 **保留最后一句歌词**。
  - 当所有已启用的音乐软件退出后，自动折叠恢复为所选的菜单栏单色图标。

- **歌词零落盘 & 零系统隐私权限弹窗**
  - 纯事件驱动定时唤醒（暂停或空闲时 `0%` CPU 占用，无后台高频轮询）。
  - 纯内存 LRU 歌词缓存（`LyricsLRUCache`）：歌词绝不写入磁盘，也不连接任何外部第三方歌词库（如 LRCLIB、酷狗、QQ 等）。
  - 轻量级 `PurreMediaBridge` 无需辅助功能、屏幕录制、自动化（AppleEvents）或媒体库等任何 macOS 隐私权限弹窗。
  - 完整支持 **简体中文** 与 **English** 双语界面切换及 **登录时打开**。

## 环境要求

- **macOS 26.0+**
- **Xcode 26+**（Swift 6.2）
- **[XcodeGen](https://github.com/yonaskolb/XcodeGen)**（`brew install xcodegen`）

## 构建与运行

```sh
make verify      # 生成工程、编译 PurreLyrics.app 并运行 Core 单元测试套件
make run         # 编译并启动 Debug 版 PurreLyrics.app
make install     # 编译并安装至 /Applications/PurreLyrics.app 后启动
```

## 项目结构

- **`Bridge/`**（`PurreMediaBridge.m` + `purre-media-bridge.pl`）：轻量级 Objective-C + Perl `MediaRemote` 桥接进程，实时推送精简播放快照（`< 300 B` JSON，剔除封面大图）、曲库 `adamID`，并执行按 Bundle ID 严格隔离的定向播控指令（`toggle`、`previous`、`next`）。
- **`Core/`**（`PurreLyricsKit` + `PurreLyricsKitTests`）：开启 Swift 6 严格并发检查的核心包，包含 `MusicSourcePlugin`、`NetEaseMusicPlugin`、`AppleMusicPlugin`、`LRCParser`、`TTMLParser`、`LyricsLRUCache`、`UserPreferences` 及事件驱动状态机 `LyricsSyncEngine`。
- **`App/`**：原生 AppKit `StatusBarHost` + Core Animation `MarqueeLyricView`（`PurreLyricsBarItem`），搭配 macOS 26 Liquid Glass 风格的 SwiftUI 设置窗口（`显示`、`来源`、`通用`、`关于`）。

## 开源协议

基于 [MIT License](LICENSE) 开源。
