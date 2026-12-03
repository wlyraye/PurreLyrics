<div align="center">
  <img src="docs/assets/app-icon.png" width="120" height="120" alt="PurreLyrics Icon" />
  <h1>PurreLyrics</h1>
  <p><strong>Pure, distraction-free menu bar lyrics for macOS 26 — inspired by <em>Purrely</em>.</strong></p>

  <p>
    <img src="https://img.shields.io/badge/macOS-26.0%2B-111827?logo=apple&logoColor=white" alt="macOS 26+" />
    <img src="https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white" alt="Swift 6.2" />
    <img src="https://img.shields.io/badge/License-MIT-3B82F6" alt="MIT License" />
    <img src="https://img.shields.io/badge/Lang-EN%20%7C%20%E7%AE%80%E4%BD%93%E4%B8%AD%E6%96%87-10B981" alt="Languages" />
  </p>

  <p>
    <strong>English</strong> · <a href="README.zh-CN.md">简体中文</a>
  </p>
</div>

---

## For Users

### Supported Music Apps

<table>
  <tr>
    <td align="center" width="72">
      <img src="docs/assets/netease-music.png" width="40" height="40" alt="NetEase Cloud Music" />
    </td>
    <td>
      <strong>NetEase Cloud Music</strong><br />
      Works out of the box. Turn off NetEase Music's own built-in menu bar lyrics once so you don't see two bars at the same time.
    </td>
  </tr>
  <tr>
    <td align="center" width="72">
      <img src="docs/assets/apple-music.png" width="40" height="40" alt="Apple Music" />
    </td>
    <td>
      <strong>Apple Music</strong><br />
      Sign in once in <em>Settings → Sources</em> to display official real-time synchronized lyrics right in your menu bar.
    </td>
  </tr>
</table>

### Why PurreLyrics?

How PurreLyrics differs from what music apps offer on their own:

| Experience | Music Apps Built-in | PurreLyrics |
| :--- | :--- | :--- |
| **Apple Music menu bar lyrics** | Not available on macOS | Real-time official lyrics right in the menu bar |
| **Menu bar appearance** | Cluttered with play, skip, like, and settings buttons | **Pure lyrics only** — clean and minimal |
| **Menu bar width** | Constantly expands and shrinks with every line, making nearby icons jump | **Fixed width you choose** — long lines glide smoothly inside the frame |
| **Multiple music apps** | Separate styles or conflicting bars | **One unified bar** across players with customizable priority |
| **Browser video interference** | Media keys/clicks often pause YouTube or Bilibili videos by mistake | **Strictly targets the active music app** — never touches browser videos |
| **macOS permission prompts** | Often asks for Accessibility or Automation access | **Zero system permission popups** |

### Core Usage

1. **Start Playing**
   - Launch **PurreLyrics**—a small monochrome icon appears in your macOS menu bar.
   - Play a song in **NetEase Cloud Music** or **Apple Music** (for Apple Music, click **Sign In** once under **Settings → Sources**). Lyrics appear automatically in sync with the music.

2. **Everyday Controls**
   - **Left double-click** the menu bar lyric: Instantly pause or resume the music app currently showing lyrics.
   - **Right-click** the lyric or icon: Open the compact dropdown to see the active player badge and scrolling song title, skip **Previous / Play-Pause / Next**, open **Settings**, or **Quit**.
   - **Hold `⌘` + drag**: Move PurreLyrics anywhere on your menu bar (fully compatible with menu bar managers such as **FlexBar**).

3. **Customize to Your Taste**
   - **Display**: Set your preferred **Fixed width** (`100–340 pt`), **Font size** (`12 / 13 / 14 pt`), fine **Timing offset** (`ms`), and **When paused** behavior:
     - *Collapse to icon*: Choose between **Star**, **Purrel Head**, **NetEase Music**, or **Apple Music** monochrome menu bar icons.
     - *Keep last lyric*: Freeze the current line in place until you quit your music app.
   - **Sources**: Enable or disable supported players, and drag the `≡` handle up or down to set which player takes priority when multiple players play at the same time (when only one is playing, PurreLyrics always shows that one).
   - **General**: Switch interface language (*Follow System / English / 简体中文*) and toggle **Launch at login**.

---

## For Developers

### Requirements

- **macOS 26.0+**
- **Xcode 26+** (Swift 6.2)
- **[XcodeGen](https://github.com/yonaskolb/XcodeGen)** (`brew install xcodegen`)

### Build, Test & Install

```sh
make verify      # Generate Xcode project, build PurreLyrics.app, and run Core Swift Testing suites
make run         # Build and launch Debug PurreLyrics.app
make install     # Build, install to /Applications/PurreLyrics.app, and launch
```

### Architecture

- **`Bridge/`** (`PurreMediaBridge.m` + `purre-media-bridge.pl`)
  - Lightweight Objective-C + Perl `MediaRemote` helper streaming compact JSON Now Playing snapshots (`< 300 B`, artwork omitted), catalog `adamID`, active playing bundle set, and isolated per-bundle transport commands (`toggle`, `previous`, `next`) with active-client override restoration so non-music apps (e.g. Chrome) are never affected.
- **`Core/`** (`PurreLyricsKit` + `PurreLyricsKitTests`)
  - Swift 6 strict-concurrency package containing:
    - `MusicSourcePlugin` & `PluginRegistry`: Extensible contract for adding music sources without touching the UI or sync engine.
    - `NetEaseMusicPlugin` / `NetEaseTrackMatcher` / `LRCParser`: Official NetEase HTTPS search + duration/edition-scored matching and millisecond LRC parser.
    - `AppleMusicPlugin` / `AppleMusicAuthStore` / `TTMLParser`: Ephemeral sign-in token store, `AMPWebPlay` JWT + storefront discovery, circuit-breaking official TTML fetcher, and syllable/line TTML parser.
    - `LyricsSyncEngine` & `LyricsLRUCache`: Event-driven next-boundary wakeup scheduler (`0%` CPU when idle/paused) and pure in-memory 32-track LRU cache (zero disk writes).
- **`App/`**
  - Native AppKit `StatusBarHost` (`PurreLyricsBarItem`) + Core Animation `MarqueeLyricView` + macOS 26 Liquid Glass SwiftUI Settings window.

### Credits & Disclaimer

- Created by [Qixiang Liu](https://github.com/wlyraye).
- The *Purrely* character and card artwork belong to **Yu-Gi-Oh!** (`© Studio Dice/SHUEISHA, TV TOKYO, KONAMI`). PurreLyrics is a free, open-source, non-commercial fan project and is not affiliated with Konami, Apple, or NetEase.
- Source code is licensed under the [MIT License](LICENSE).
