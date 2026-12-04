<div align="center">
  <img src="docs/assets/app-icon.png" width="120" height="120" alt="PurreLyrics Icon" />
  <h1>PurreLyrics</h1>
  <p><strong>原生 macOS 26 纯净菜单栏歌词工具。</strong></p>

  <p>
    <a href="https://github.com/wlyraye/PurreLyrics/releases/latest"><img src="https://img.shields.io/github/v/release/wlyraye/PurreLyrics?label=Release&color=10B981" alt="Latest Release" /></a>
    <img src="https://img.shields.io/badge/macOS-26.0%2B-111827?logo=apple&logoColor=white" alt="macOS 26+" />
    <img src="https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white" alt="Swift 6.2" />
    <img src="https://img.shields.io/badge/License-MIT-3B82F6" alt="MIT License" />
  </p>

  <p>
    <strong>简体中文</strong> · <a href="README.md">English</a>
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
      <strong>网易云音乐</strong><br />
      开箱即用。在网易云音乐设置中关闭它自带的菜单栏歌词，避免出现两份歌词。
    </td>
  </tr>
  <tr>
    <td align="center" width="72">
      <img src="docs/assets/apple-music.png" width="40" height="40" alt="Apple Music" />
    </td>
    <td>
      <strong>Apple Music</strong><br />
      首次使用时在 <em>设置 → 来源</em> 中「登录」，即可在菜单栏实时展示官方同步歌词。
    </td>
  </tr>
  <tr>
    <td align="center" width="72">
      <img src="docs/assets/spotify.png" width="40" height="40" alt="Spotify" />
    </td>
    <td>
      <strong>Spotify</strong><br />
      首次使用时在 <em>设置 → 来源</em> 中「登录」，即可在菜单栏实时展示 Spotify 官方同步歌词（官方无词曲目自动回退显示歌名与歌手）。
    </td>
  </tr>
</table>

### 与音乐软件自带功能有什么不同？

| 体验维度 | 音乐软件自带 | PurreLyrics |
| :--- | :--- | :--- |
| **Apple Music 与 Spotify 菜单栏歌词** | macOS 版 Apple Music 与 Spotify 均不提供 | 直接补齐，菜单栏实时同步显示官方歌词 |
| **菜单栏视觉纯净度** | 歌词旁塞满上一首、暂停、红心、设置等一排按钮 | **只显示纯粹的歌词文字**，不给菜单栏添乱 |
| **菜单栏宽度稳定性** | 随歌词字数忽长忽短，把旁边的菜单栏图标顶得来回跳动 | **固定为你设定的宽度**，长句框内平滑滚动，纹丝不动 |
| **多软件切换体验** | 各家样式割裂，或互相抢占冲突 | **干净统一的样式**，支持设定多软件同播时的优先顺序 |
| **浏览器看视频不串台** | 快捷键或点击经常误把 Bilibili / YouTube 视频暂停 | **严格锁定当前展示歌词的音乐软件**，绝不误触浏览器视频 |
| **系统隐私弹窗** | 常需要申请辅助功能、屏幕录制或自动化控制权限 | **零系统权限弹窗**，即开即用 |

### 安装与首次打开

1. 前往 [Releases](https://github.com/wlyraye/PurreLyrics/releases) 下载最新版本的 `PurreLyrics-x.y.z.dmg`（或 `.zip`）。
2. 打开 `.dmg`，将 **PurreLyrics.app** 拖入 **Applications（应用程序）** 文件夹。
3. **首次打开时的 macOS 安全提示处理**：
   macOS 首次打开下载的应用时会提示 **「已损坏，无法打开」** 或 **「无法验证开发者」**。

   打开 **终端（Terminal）** 运行下面这一行命令清除下载隔离属性，之后即可正常打开（仅首次需要执行一次）：

   ```sh
   xattr -cr /Applications/PurreLyrics.app
   ```

   > 如果系统提示的是「已阻止使用」而非「已损坏」，也可以前往 **系统设置 → 隐私与安全性** 底部点击 **仍要打开**。

### 核心用法

1. **开始听歌看词**
   - 启动 **PurreLyrics** 后，菜单栏会出现一个精致的单色小图标。
   - 右键图标前往 <em>设置 → 来源</em> 查看你的电脑上安装了哪些支持的音乐软件，允许你想要展示歌词的音乐软件
   - 打开音乐软件播放歌曲（使用 Apple Music 或 Spotify 前需要登录一次），菜单栏会自动切换为实时同步歌词；退出所有音乐软件后会自动收起恢复成小图标。

2. **日常手势与快捷操作**
   - **左键双击**菜单栏歌词：立即暂停或继续播放当前正在显示歌词的那个音乐软件。
   - **右键单击**歌词或图标：打开下拉栏，查看当前音源与歌名，直接控制 **上一首 / 播放暂停 / 下一首**，或打开 **设置** 与 **退出**。
   - **按住 `⌘` + 拖动**：自由调整 PurreLyrics 在菜单栏中的位置。

3. **个性化设置**
   - **显示**：自由调节 **固定宽度**（`100–340 pt`）、**歌词字号**（`12 / 13 / 14 pt`）、**暂停播放时** 的行为（*折叠为菜单栏图标* 或 *保留最后一句歌词*）、**菜单栏图标**（随时切换 **星星**、**Purrel 头部**、**网易云音乐**、**Apple Music**、**Spotify** 五款单色图标），以及毫秒级 **时间轴偏移**。
   - **来源**：独立开关各个音乐来源，按住左侧 `≡` 三条线上下拖动即可调整 **多个来源同时播放时的优先显示顺序**（只有一个来源播放时，始终显示正在播放的那一个）。
   - **通用**：切换界面语言（*跟随系统 / English / 简体中文*）及开启 **登录时打开**。

---

## 构建

### 环境要求

- **macOS 26.0+**
- **Xcode 26+**（Swift 6.2）
- **[XcodeGen](https://github.com/yonaskolb/XcodeGen)**（`brew install xcodegen`）

### 构建、测试与安装

```sh
make verify      # 生成工程、编译 PurreLyrics.app 并运行全部 Core 单元测试套件
make run         # 编译并启动 Debug 版 PurreLyrics.app
make install     # 编译并安装至 /Applications/PurreLyrics.app 后启动
make release     # 编译 Universal Release 版本并打包 .dmg / .zip 至 build/release/
```

### 版权声明

- 基于 [MIT License](LICENSE) 开源。
- *Purrely（纯爱妖精）* 角色与卡图图像版权归属 **《游戏王 Yu-Gi-Oh!》**（`© Studio Dice/SHUEISHA, TV TOKYO, KONAMI`）。
