# PurreLyrics

[English](README.md) | [简体中文](README.zh-CN.md)

A lightweight, native **macOS 26** menu bar lyrics app inspired by *Purrely*. PurreLyrics displays **pure synchronized lyrics only**—keeping your menu bar clean with zero transport button clutter.

## Features

- **Pure Fixed-Width Menu Bar Lyrics**
  - Configurable fixed menu bar width (`100–340 pt`) and font size (`12 / 13 / 14 pt`) so neighboring menu bar items never jump around as lyric lengths change.
  - Smooth WindowServer GPU-driven horizontal marquee scrolling whenever a lyric line exceeds the configured width.
  - Built-in audio latency lead compensation plus fine-grained millisecond sync offset adjustment.

- **Multi-Source Official Lyrics & Priority Ordering**
  - **NetEase Cloud Music** (`com.netease.163music`): Resolves official synchronized LRC lyrics out of the box. *(Tip: turn off NetEase Music's own built-in menu bar lyrics to avoid duplicates.)*
  - **Apple Music** (`com.apple.Music`): Resolves official word/line-synced **TTML** lyrics using the exact catalog `adamID` from `MediaRemote` after a one-time sign-in in **Settings → Sources** (hosted in an ephemeral `WKWebView` pointed directly at `music.apple.com`—PurreLyrics never sees your password or 2FA code).
  - **Drag-to-Reorder Priority**: Reorder sources in **Settings → Sources** to choose which player takes precedence when multiple sources play simultaneously. When only one source is playing, it is always shown regardless of order.

- **Clean Gestures & Dropdown Controls**
  - **Left double-click** on the menu bar item toggles play/pause **exclusively** on the music player currently displaying lyrics—never accidentally pausing browser videos (Chrome, Safari, Bilibili, YouTube, etc.) and without click highlight flashes.
  - **Right-click** opens a fixed-width dropdown menu featuring the active player's monochrome icon, delayed smooth-scrolling track title, **Previous / Play-Pause / Next** capsule controls, **Settings**, and **Quit**.
  - Hold **`⌘` + drag** to reorder PurreLyrics freely in the macOS menu bar (compatible with **FlexBar** via stable `PurreLyricsBarItem` identifier).

- **Customizable Pause Mode & Menu Bar Icons**
  - Choose between **Collapse to icon** on pause (with selectable monochrome template icons: **Star**, **Purrel Head**, **NetEase Music**, or **Apple Music**) or **Keep last lyric** until your music apps quit.
  - Exiting all enabled music apps always collapses cleanly back to your chosen monochrome menu bar icon.

- **Zero Disk Lyric Footprint & Zero System Privacy Prompts**
  - Event-driven wakeup scheduling (`0%` CPU while paused or idle; zero continuous polling timers).
  - Pure in-memory LRU lyrics cache (`LyricsLRUCache`)—lyrics are never written to disk, and no third-party lyric scrapers (LRCLIB, Kugou, QQ, etc.) are queried.
  - Lightweight `PurreMediaBridge` helper requires **no** Accessibility, Screen Recording, Automation, or Music Library TCC permission prompts.
  - Full **English** and **Simplified Chinese** (`zh-Hans`) UI localization and **Launch at Login** support.

## Requirements

- **macOS 26.0+**
- **Xcode 26+** (Swift 6.2)
- **[XcodeGen](https://github.com/yonaskolb/XcodeGen)** (`brew install xcodegen`)

## Build & Run

```sh
make verify      # Generate project, build PurreLyrics.app, and run Core Swift Testing suites
make run         # Build and launch Debug PurreLyrics.app
make install     # Build, install to /Applications/PurreLyrics.app, and launch
```

## Architecture

- **`Bridge/`** (`PurreMediaBridge.m` + `purre-media-bridge.pl`): Lightweight Objective-C + Perl `MediaRemote` bridge streaming compact JSON Now Playing snapshots (`< 300 B`, artwork omitted), catalog `adamID`, and isolated per-bundle transport commands (`toggle`, `previous`, `next`).
- **`Core/`** (`PurreLyricsKit` + `PurreLyricsKitTests`): Swift 6 strict-concurrency package containing `MusicSourcePlugin`, `NetEaseMusicPlugin`, `AppleMusicPlugin`, `LRCParser`, `TTMLParser`, `LyricsLRUCache`, `UserPreferences`, and the event-driven `LyricsSyncEngine`.
- **`App/`**: Native AppKit `StatusBarHost` + Core Animation `MarqueeLyricView` (`PurreLyricsBarItem`) paired with a macOS 26 Liquid Glass SwiftUI Settings window (`Display`, `Sources`, `General`, `About`).

## License

Released under the [MIT License](LICENSE).
