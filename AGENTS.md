# AGENTS.md

PurreLyrics is a lightweight, native macOS 26 menu bar pure-lyrics app inspired by *Purrely*.

## Workflow Rules

- **Always run after code changes**: After modifying source code, resources, or UI in this repository, run `make verify` (or `make test-core`) and proactively run `make run` to build and launch the updated `PurreLyrics.app` automatically without waiting for the user to ask.
- Keep user-facing strings localized (`en` and `zh-Hans`) in `App/Resources/Localizable.xcstrings`, and keep Settings row subtitles concise (within a single line).

## Build & Run

```sh
make verify    # build PurreLyrics.app + run Core Swift Testing suites
make run       # build and relaunch Debug PurreLyrics.app
make install   # build and install to /Applications/PurreLyrics.app
```

Xcode 26+ (Swift 6.2) and XcodeGen are required.

## Identity & Product Constraints

- App: `PurreLyrics` (`App/`), Bundle ID: `com.aououou.PurreLyrics`
- Core package: `Core/` (`PurreLyricsKit`, `PurreLyricsKitTests`)
- Bridge: `Bridge/` (`PurreMediaBridge.m` + `purre-media-bridge.pl`)
- Menu bar item accessibility ID: `PurreLyricsBarItem` (kept stable for FlexBar compatibility)
- Pure lyrics only in the menu bar during playback (no playback control buttons); left double-click toggles play/pause, right-click opens Settings / Quit.
- When all enabled music apps exit, always collapse back to the standard-sized monochrome Purrely template menu bar icon.
- Do not connect to external third-party lyric databases (e.g. LRCLIB, Kugou, QQ); do not filter opening credit lines.
- Keep lyrics strictly in memory (LRU cache) with zero disk writes and zero macOS privacy permission prompts.
