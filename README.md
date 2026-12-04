<div align="center">
  <img src="docs/assets/app-icon.png" width="120" height="120" alt="PurreLyrics Icon" />
  <h1>PurreLyrics</h1>
  <p><strong>Native, pure menu bar lyrics utility for macOS 26.</strong></p>

  <p>
    <a href="https://github.com/wlyraye/PurreLyrics/releases/latest"><img src="https://img.shields.io/github/v/release/wlyraye/PurreLyrics?label=Release&color=10B981" alt="Latest Release" /></a>
    <img src="https://img.shields.io/badge/macOS-26.0%2B-111827?logo=apple&logoColor=white" alt="macOS 26+" />
    <img src="https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white" alt="Swift 6.2" />
    <img src="https://img.shields.io/badge/License-MIT-3B82F6" alt="MIT License" />
  </p>

  <p>
    <strong>English</strong> · <a href="README.zh-CN.md">简体中文</a>
  </p>
</div>

---

## User Guide

### Supported Music Apps

<table>
  <tr>
    <td align="center" width="72">
      <img src="docs/assets/netease-music.png" width="40" height="40" alt="NetEase Cloud Music" />
    </td>
    <td>
      <strong>NetEase Cloud Music</strong><br />
      Works out of the box. Turn off NetEase Music's built-in menu bar lyrics in its settings to avoid duplicate lyrics.
    </td>
  </tr>
  <tr>
    <td align="center" width="72">
      <img src="docs/assets/apple-music.png" width="40" height="40" alt="Apple Music" />
    </td>
    <td>
      <strong>Apple Music</strong><br />
      Sign in under <em>Settings → Sources</em> on first use to display official real-time synchronized lyrics in your menu bar.
    </td>
  </tr>
  <tr>
    <td align="center" width="72">
      <img src="docs/assets/spotify.png" width="40" height="40" alt="Spotify" />
    </td>
    <td>
      <strong>Spotify</strong><br />
      Sign in under <em>Settings → Sources</em> on first use to display Spotify's official synchronized lyrics in your menu bar (falls back cleanly to song title &amp; artist for tracks without official lyrics).
    </td>
  </tr>
</table>

### How It Differs from Built-in Player Features

| Dimension | Music Apps Built-in | PurreLyrics |
| :--- | :--- | :--- |
| **Apple Music & Spotify menu bar lyrics** | Not available on macOS | Real-time official synchronized lyrics right in the menu bar |
| **Menu bar visual purity** | Packed with previous, pause, like, and settings buttons beside lyrics | **Pure lyrics text only** — zero clutter in your menu bar |
| **Menu bar width stability** | Expands and shrinks with every line, pushing nearby icons back and forth | **Fixed to your chosen width** — long lines scroll smoothly inside, rock steady |
| **Multi-player experience** | Inconsistent styles or conflicting bars across apps | **Clean, unified look** with configurable priority when multiple apps play at once |
| **No browser video mix-ups** | Shortcuts or clicks often pause Bilibili / YouTube videos by mistake | **Strictly targets the active music app** — never touches browser videos |
| **System privacy popups** | Often prompts for Accessibility, Screen Recording, or Automation access | **Zero system permission popups** — ready right away |

### Installation & First Launch

1. Download the latest `PurreLyrics-x.y.z.dmg` (or `.zip`) from [Releases](https://github.com/wlyraye/PurreLyrics/releases).
2. Open the `.dmg` and drag **PurreLyrics.app** into your **Applications** folder.
3. **First-time macOS Gatekeeper notice**:
   MacOS may say **"PurreLyrics is damaged and can't be opened"** or **"cannot be opened because the developer cannot be verified"** on first launch.

   Open **Terminal** and run this one-time command to clear the download quarantine attribute, then open PurreLyrics normally:

   ```sh
   xattr -cr /Applications/PurreLyrics.app
   ```

   > If macOS shows a "blocked from use" message instead of "is damaged", you can also open **System Settings → Privacy & Security** and click **Open Anyway**.

### Core Usage

1. **Start Listening**
   - Launch **PurreLyrics**—a sleek monochrome icon appears in your menu bar.
   - Right-click the icon and go to *Settings → Sources* to check which supported music apps are installed on your Mac and enable the ones you want to show lyrics for.
   - Play a song in your music app (sign in once first if using Apple Music or Spotify); the menu bar automatically switches to real-time synchronized lyrics, and collapses back to the icon once all music apps quit.

2. **Gestures & Quick Controls**
   - **Left double-click** the menu bar lyric: Immediately pause or resume the music app currently showing lyrics.
   - **Right-click** the lyric or icon: Open the dropdown to view the active source and song title, control **Previous / Play-Pause / Next**, or open **Settings** and **Quit**.
   - **Hold `⌘` + drag**: Freely adjust PurreLyrics's position in your menu bar.

3. **Personalization**
   - **Display**: Adjust **Fixed width** (`100–340 pt`), **Font size** (`12 / 13 / 14 pt`), **When paused** (*Collapse to icon* or *Keep last lyric*), **Menu bar icon** (choose between **Star**, **Purrel Head**, **NetEase Music**, **Apple Music**, and **Spotify** monochrome icons), and millisecond **Timing offset**.
   - **Sources**: Toggle each music source independently, and drag the `≡` handle on the left up or down to set **display priority when multiple sources play simultaneously** (when only one source is playing, that source is always shown).
   - **General**: Switch interface language (*Follow System / English / 简体中文*) and enable **Launch at login**.

---

## Build

### Requirements

- **macOS 26.0+**
- **Xcode 26+** (Swift 6.2)
- **[XcodeGen](https://github.com/yonaskolb/XcodeGen)** (`brew install xcodegen`)

### Build, Test & Install

```sh
make verify      # Generate project, build PurreLyrics.app, and run all Core unit test suites
make run         # Build and launch Debug PurreLyrics.app
make install     # Build, install to /Applications/PurreLyrics.app, and launch
make release     # Build Universal Release app and package .dmg / .zip into build/release/
```

### License & Copyright

- Released under the [MIT License](LICENSE).
- The *Purrely* character and card artwork belong to **Yu-Gi-Oh!** (`© Studio Dice/SHUEISHA, TV TOKYO, KONAMI`).
