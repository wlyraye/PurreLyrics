<div align="center">
  <img src="docs/assets/app-icon.png" width="120" height="120" alt="PurreLyrics Icon" />
  <h1>PurreLyrics</h1>
  <p><strong>受《游戏王》<em>Purrely（纯爱妖精）</em>启发的原生 macOS 26 纯净菜单栏歌词工具。</strong></p>

  <p>
    <img src="https://img.shields.io/badge/macOS-26.0%2B-111827?logo=apple&logoColor=white" alt="macOS 26+" />
    <img src="https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white" alt="Swift 6.2" />
    <img src="https://img.shields.io/badge/License-MIT-3B82F6" alt="MIT License" />
    <img src="https://img.shields.io/badge/Lang-EN%20%7C%20%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-10B981" alt="Languages" />
  </p>

  <p>
    <a href="README.md">English</a> · <strong>简体中文</strong>
  </p>
</div>

---

## 用户指南

### 已支持的音乐软件

<table>
  <tr>
    <td align="center" width="72">
      <img src="docs/assets/netease-music.png" width="40" height="40" alt="网易云音乐" />
    </td>
    <td>
      <strong>网易云音乐（NetEase Cloud Music）</strong><br />
      开箱即用。建议先在网易云音乐设置中关闭它自带的菜单栏歌词，避免出现两份歌词。
    </td>
  </tr>
  <tr>
    <td align="center" width="72">
      <img src="docs/assets/apple-music.png" width="40" height="40" alt="Apple Music" />
    </td>
    <td>
      <strong>Apple Music</strong><br />
      首次使用时在 <em>设置 → 来源</em> 中点击一次「登录」，即可在菜单栏实时展示官方同步歌词。
    </td>
  </tr>
</table>

### 与音乐软件自带功能有什么不同？

| 体验维度 | 音乐软件自带 | PurreLyrics |
| :--- | :--- | :--- |
| **Apple Music 菜单栏歌词** | macOS 版 Apple Music 完全不提供 | 直接补齐，菜单栏实时同步显示官方歌词 |
| **菜单栏视觉纯净度** | 歌词旁塞满上一首、暂停、红心、设置等一排按钮 | **只显示纯粹的歌词文字**，不给菜单栏添乱 |
| **菜单栏宽度稳定性** | 随每句歌词字数忽长忽短，把旁边的菜单栏图标顶得来回跳动 | **固定为你设定的宽度**，长句在框内平滑滚动，旁边图标纹丝不动 |
| **多软件切换体验** | 各家样式割裂，或互相抢占冲突 | **一套干净统一的样式**，支持自由设定多软件同播时的优先顺序 |
| **浏览器看视频不串台** | 快捷键或点击经常误把 Bilibili / YouTube 视频暂停 | **严格锁定当前展示歌词的音乐软件**，绝不误触浏览器视频 |
| **系统隐私弹窗** | 常需要申请辅助功能、屏幕录制或自动化控制权限 | **零系统权限弹窗**，即开即用 |

### 核心用法

1. **开始听歌看词**
   - 启动 **PurreLyrics** 后，菜单栏会出现一个精致的单色小图标。
   - 打开 **网易云音乐** 或 **Apple Music** 播放歌曲（使用 Apple Music 前先在 **设置 → 来源** 点一次「登录」），菜单栏会自动切换为实时同步歌词；退出所有音乐软件后会自动收起恢复成小图标。

2. **日常手势与快捷操作**
   - **左键双击**菜单栏歌词：立即暂停或继续播放当前正在显示歌词的那个音乐软件（无多余闪烁动画）。
   - **右键单击**歌词或图标：打开精简下拉栏，查看当前音源小图标与滚动歌名，直接控制 **上一首 / 播放暂停 / 下一首**，或打开 **设置** 与 **退出**。
   - **按住 `⌘` + 拖动**：自由调整 PurreLyrics 在菜单栏中的位置（完美兼容 **FlexBar** 等菜单栏管理工具）。

3. **个性化设置**
   - **显示（Display）**：自由调节 **固定宽度**（`100–340 pt`）、**歌词字号**（`12 / 13 / 14 pt`）、毫秒级 **时间轴偏移**，以及 **暂停播放时** 的行为：
     - *折叠为菜单栏图标*：可在弹出栏中切换 **星星**、**Purrel 头部**、**网易云音乐**、**Apple Music** 四款单色图标；
     - *保留最后一句歌词*：暂停时定格保留当前歌词，直到退出音乐软件。
   - **来源（Sources）**：独立开关各个音乐来源，按住左侧 `≡` 三条线上下拖动即可调整 **多个来源同时播放时的优先显示顺序**（只有一个来源播放时，始终显示正在播放的那一个）。
   - **通用（General）**：切换界面语言（*跟随系统 / English / 简体中文*）及开启 **登录时打开**。

---

## 开发者指南

### 环境要求

- **macOS 26.0+**
- **Xcode 26+**（Swift 6.2）
- **[XcodeGen](https://github.com/yonaskolb/XcodeGen)**（`brew install xcodegen`）

### 构建、测试与安装

```sh
make verify      # 生成工程、编译 PurreLyrics.app 并运行全部 Core 单元测试套件
make run         # 编译并启动 Debug 版 PurreLyrics.app
make install     # 编译并安装至 /Applications/PurreLyrics.app 后启动
```

### 架构概览

- **`Bridge/`**（`PurreMediaBridge.m` + `purre-media-bridge.pl`）
  - 轻量级 Objective-C + Perl `MediaRemote` 桥接进程，流式输出精简播放快照（`< 300 B` JSON，剔除封面数据）、曲库 `adamID` 与实时播放列表，并通过临时焦点覆盖与校验恢复机制实现按 Bundle ID 严格隔离的定向播控（`toggle`、`previous`、`next`），避免影响浏览器等非目标媒体应用。
- **`Core/`**（`PurreLyricsKit` + `PurreLyricsKitTests`）
  - 启用 Swift 6 严格并发检查的核心包：
    - `MusicSourcePlugin` & `PluginRegistry`：可扩展音源插件协议，接入新播放器无需改动 UI 或同步引擎。
    - `NetEaseMusicPlugin` / `NetEaseTrackMatcher` / `LRCParser`：官方接口检索、时长与版本权重匹配及毫秒级 LRC 解析。
    - `AppleMusicPlugin` / `AppleMusicAuthStore` / `TTMLParser`：隔离无痕网页登录 Token 管理、`AMPWebPlay` 公开 JWT 与区域自动发现、带 `401/429` 熔断保护的官方 TTML 拉取与解析。
    - `LyricsSyncEngine` & `LyricsLRUCache`：基于下一句边界定时唤醒的零轮询状态机（空闲/暂停 `0%` CPU）及纯内存 32 首 LRU 缓存（零磁盘写入）。
- **`App/`**
  - 原生 AppKit `StatusBarHost`（`PurreLyricsBarItem`）+ Core Animation `MarqueeLyricView` + macOS 26 Liquid Glass 风格 SwiftUI 设置窗口。

### 致谢与版权声明

- 作者：[Qixiang Liu](https://github.com/wlyraye)
- 项目中的 *Purrely（纯爱妖精）* 角色与卡图图像版权归属 **《游戏王 Yu-Gi-Oh!》**（`© Studio Dice/SHUEISHA, TV TOKYO, KONAMI`）。本项目为免费、开源的非商业爱好者项目，与 Konami、Apple 及网易无关联。
- 项目源代码基于 [MIT License](LICENSE) 开源。
