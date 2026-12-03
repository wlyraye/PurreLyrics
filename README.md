# PurreLyrics

A lightweight, native **macOS 26** menu bar lyrics utility inspired by *Purrely*. Displays **pure synchronized lyrics only**—no play/pause/skip/like buttons cluttering your menu bar.

## Highlights

- **Pure Menu Bar Lyrics**: Fixed configurable width with smooth GPU-driven horizontal marquee scrolling when a line exceeds your configured width.
- **Intuitive Gestures & Dropdown Controls**:
  - **Double-click** the lyric to pause or resume playback strictly on the currently displayed music player (without affecting browser videos).
  - **Right-click** the lyric or monochrome Purrely template icon for a fixed-width dropdown with scrolling track title, **Previous / Play-Pause / Next** controls, **Settings**, and **Quit**.
- **Configurable Pause & Quit Behavior**:
  - Choose between collapsing immediately to the monochrome Purrely icon on pause or keeping the last lyric visible until your music player quits.
  - Exiting all enabled music apps always collapses cleanly back to the Purrely icon in the menu bar.
- **Zero Disk Footprint & Zero Privacy Prompts**:
  - Uses a lightweight `MediaRemote` Perl/ObjC helper bridge (`PurreMediaBridge`) with no Accessibility, Screen Recording, or cross-app container prompts.
  - Fetches only the active player's official lyrics (no third-party lyric scrapers) and caches them exclusively in an in-memory LRU cache.
- **Extensible Plugin Architecture (`MusicSourcePlugin`)**:
  - Ships with **NetEase Cloud Music** (`com.netease.163music`) support first, with clean protocol boundaries ready for future **Apple Music** (`com.apple.Music`) and other player plugins.

## Build & Verify

Requires **Xcode 26+** (Swift 6.2) and **XcodeGen**.

```sh
make verify      # Build PurreLyrics.app + run PurreLyricsKit Swift Testing suite
make run         # Build and launch Debug PurreLyrics.app
make install     # Install PurreLyrics.app to /Applications and launch
```

## Architecture

- `Bridge/`: Minimal Objective-C `PurreMediaBridge.dylib` + `purre-media-bridge.pl` streaming Now Playing snapshots (< 300 B JSON, artwork omitted) and handling `< 1 ms` inline `toggle` commands.
- `Core/` (`PurreLyricsKit`): Swift 6 strict-concurrency package containing `MusicSourcePlugin`, `NetEaseMusicPlugin`, `NetEaseTrackMatcher`, `LRCParser`, `LyricsLRUCache`, `UserPreferences`, and the event-driven `LyricsSyncEngine`.
- `App/`: AppKit `StatusBarHost` + Core Animation `MarqueeLyricView` (`PurreLyricsBarItem`, compatible with FlexBar) and macOS 26 Liquid Glass SwiftUI Settings window.
