import Foundation
import Testing
@testable import PurreLyricsKit

@Suite("LyricsSyncEngine & Multi-Player Extensibility")
@MainActor
struct LyricsSyncEngineTests {
    private func makeIsolatedPreferences(suiteName: String) -> UserPreferences {
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return UserPreferences(defaults: defaults)
    }

    @Test("Paused mode switches cleanly between collapsing to icon and keeping last lyric until quit")
    func pausedDisplayModesAndQuitCollapse() async throws {
        let prefs = makeIsolatedPreferences(suiteName: "PurreLyricsTests.PausedModes")
        let mockNetEase = StubMusicPlugin(
            id: "netease",
            bundleID: "com.netease.163music",
            name: "NetEase",
            document: LyricsDocument(lines: [
                LyricLine(startTime: 0.0, text: "First lyric line"),
                LyricLine(startTime: 5.0, text: "Second lyric line"),
            ])
        )
        let registry = PluginRegistry(plugins: [mockNetEase])
        let engine = LyricsSyncEngine(registry: registry, preferences: prefs)

        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let track = NowPlayingTrack(title: "Song A", artist: "Singer", duration: 120)

        engine.setRunningPlayerBundleIDs(["com.netease.163music"], now: baseDate)
        engine.handleSnapshot(
            PlaybackSnapshot(
                bundleIdentifier: "com.netease.163music",
                active: true,
                track: track,
                isPlaying: true,
                playbackRate: 1.0,
                anchorElapsed: 6.0,
                anchorTimestamp: baseDate
            ),
            now: baseDate
        )

        // Allow async stub lyric resolution task to complete
        try await Task.sleep(for: .milliseconds(40))
        #expect(engine.displayState == .lyric(text: "Second lyric line", lineDuration: 115.0, isPaused: false))

        // 1. Default pausedDisplayMode == .collapseToIcon -> pausing collapses to Purrely icon
        engine.handleSnapshot(
            PlaybackSnapshot(
                bundleIdentifier: "com.netease.163music",
                active: true,
                track: track,
                isPlaying: false,
                playbackRate: 0.0,
                anchorElapsed: 7.0,
                anchorTimestamp: baseDate
            ),
            now: baseDate
        )
        #expect(engine.displayState == .icon)

        // 2. Switch preference to .keepLastLyricUntilQuit -> keeps frozen lyric while player is running
        prefs.pausedDisplayMode = .keepLastLyricUntilQuit
        engine.preferencesDidChange(now: baseDate)
        #expect(engine.displayState == .lyric(text: "Second lyric line", lineDuration: 115.0, isPaused: true))

        // 3. Browser playing video is ignored; frozen NetEase lyric stays intact
        engine.handleSnapshot(
            PlaybackSnapshot(
                bundleIdentifier: "com.google.Chrome",
                active: true,
                track: NowPlayingTrack(title: "Math Lecture", artist: ""),
                isPlaying: true,
                playbackRate: 1.25,
                anchorElapsed: 100,
                anchorTimestamp: baseDate
            ),
            now: baseDate
        )
        #expect(engine.displayState == .lyric(text: "Second lyric line", lineDuration: 115.0, isPaused: true))

        let transport = SpyTransport()
        await engine.playbackControlPlugin?.togglePlayPause(using: transport)
        #expect(await transport.events == ["toggle:com.netease.163music"])

        // 4. Quitting NetEase Music collapses back to the normal menu bar icon
        engine.playerDidTerminate("com.netease.163music", now: baseDate)
        #expect(engine.displayState == .icon)
        #expect(engine.currentTrackSummary == nil)
        #expect(engine.playbackControlPlugin == nil)

        engine.shutdown()
    }

    @Test("Supports pluggable secondary players (e.g. future Apple Music plugin) via PluginRegistry")
    func multiPlayerPluginExtensibility() async throws {
        let prefs = makeIsolatedPreferences(suiteName: "PurreLyricsTests.MultiPlayer")
        prefs.enabledPlayerIDs = ["netease", "apple_music"]

        let netEase = StubMusicPlugin(id: "netease", bundleID: "com.netease.163music", name: "NetEase", document: nil)
        let appleMusic = StubMusicPlugin(
            id: "apple_music",
            bundleID: "com.apple.Music",
            name: "Apple Music",
            document: LyricsDocument(lines: [LyricLine(startTime: 1.0, text: "Apple Music Native Lyric")])
        )

        let registry = PluginRegistry(plugins: [netEase, appleMusic])
        let engine = LyricsSyncEngine(registry: registry, preferences: prefs)
        let now = Date(timeIntervalSince1970: 1_700_000_500)

        engine.setRunningPlayerBundleIDs(["com.netease.163music", "com.apple.Music"], now: now)
        #expect(engine.playbackControlPlugin == nil)
        engine.handleSnapshot(
            PlaybackSnapshot(
                bundleIdentifier: "com.apple.Music",
                active: true,
                track: NowPlayingTrack(title: "Track X", artist: "Artist Y", duration: 200),
                isPlaying: true,
                playbackRate: 1.0,
                anchorElapsed: 2.5,
                anchorTimestamp: now
            ),
            now: now
        )

        try await Task.sleep(for: .milliseconds(40))
        #expect(engine.displayState == .lyric(text: "Apple Music Native Lyric", lineDuration: 199.0, isPaused: false))

        let transport = SpyTransport()
        await engine.playbackControlPlugin?.togglePlayPause(using: transport)
        await engine.playbackControlPlugin?.previousTrack(using: transport)
        await engine.playbackControlPlugin?.nextTrack(using: transport)
        #expect(await transport.events == [
            "toggle:com.apple.Music",
            "previous:com.apple.Music",
            "next:com.apple.Music",
        ])
        #expect(engine.isPlaying == true)

        prefs.enabledPlayerIDs = ["netease"]
        engine.preferencesDidChange(now: now)
        #expect(engine.playbackControlPlugin == nil)
        #expect(engine.isPlaying == false)

        engine.shutdown()
    }

    @Test("AppLanguage round-trips system, English, and Simplified Chinese overrides")
    func appLanguagePersistence() {
        let suite = "PurreLyricsTests.Language"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)

        #expect(AppLanguage.current(in: defaults, domainName: suite) == .system)
        AppLanguage.simplifiedChinese.apply(to: defaults)
        #expect(AppLanguage.current(in: defaults, domainName: suite) == .simplifiedChinese)
        AppLanguage.english.apply(to: defaults)
        #expect(AppLanguage.current(in: defaults, domainName: suite) == .english)
        AppLanguage.system.apply(to: defaults)
        #expect(AppLanguage.current(in: defaults, domainName: suite) == .system)
    }

    @Test("Decodes PurreMediaBridge JSON wire lines and extrapolates elapsed time")
    func decodesBridgeJSONAndExtrapolates() {
        let json = """
        {"type":"snapshot","active":true,"bundleIdentifier":"com.netease.163music","pid":20842,"isPlaying":true,"playbackRate":1.0,"title":"示弱","artist":"Viima","album":"示弱","duration":120.11,"elapsedTime":10.5,"timestamp":1700000100.0}
        """
        let snap = MediaRemoteSession.decodeSnapshot(from: json)
        #expect(snap != nil)
        #expect(snap?.bundleIdentifier == "com.netease.163music")
        #expect(snap?.isPlaying == true)
        #expect(snap?.track?.title == "示弱")
        #expect(snap?.track?.artist == "Viima")

        let twoSecondsLater = Date(timeIntervalSince1970: 1_700_000_102.0)
        let extrapolated = snap?.elapsedTime(at: twoSecondsLater, offsetMs: 200) ?? 0
        #expect(abs(extrapolated - 12.7) < 0.001)
    }

    @Test("Applies built-in +200ms baseline sync lead while keeping UI default at 0ms")
    func baselineSyncLeadOffset() {
        let prefs = makeIsolatedPreferences(suiteName: "PurreLyricsTests.BaselineOffset")
        #expect(prefs.lyricsOffsetMs == 0)
        #expect(prefs.effectiveLyricsOffsetMs == 200)

        prefs.lyricsOffsetMs = -200
        #expect(prefs.effectiveLyricsOffsetMs == 0)

        prefs.lyricsOffsetMs = 400
        #expect(prefs.effectiveLyricsOffsetMs == 600)
    }

    @Test("MenuBarIconStyle defaults to Purrel head first and persists all styles")
    func menuBarIconStylePersistence() {
        let suite = "PurreLyricsTests.MenuBarIconStyle"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)

        #expect(MenuBarIconStyle.allCases.first == .purrelyHead)

        let prefs1 = UserPreferences(defaults: defaults)
        #expect(prefs1.menuBarIconStyle == .purrelyHead)
        #expect(prefs1.fontSize == 14)

        prefs1.menuBarIconStyle = .star
        let prefs2 = UserPreferences(defaults: defaults)
        #expect(prefs2.menuBarIconStyle == .star)

        prefs2.menuBarIconStyle = .netEase
        let prefs3 = UserPreferences(defaults: defaults)
        #expect(prefs3.menuBarIconStyle == .netEase)

        prefs3.menuBarIconStyle = .appleMusic
        let prefs4 = UserPreferences(defaults: defaults)
        #expect(prefs4.menuBarIconStyle == .appleMusic)

        prefs4.menuBarIconStyle = .spotify
        let prefs5 = UserPreferences(defaults: defaults)
        #expect(prefs5.menuBarIconStyle == .spotify)
    }

    @Test("PlaybackToggleClickMode defaults to doubleClick and persists changes")
    func playbackToggleClickModePersistence() {
        let suite = "PurreLyricsTests.PlaybackToggleClickMode"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)

        let prefs1 = UserPreferences(defaults: defaults)
        #expect(prefs1.playbackToggleClickMode == .doubleClick)

        prefs1.playbackToggleClickMode = .singleClick
        let prefs2 = UserPreferences(defaults: defaults)
        #expect(prefs2.playbackToggleClickMode == .singleClick)

        prefs2.playbackToggleClickMode = .doubleClick
        let prefs3 = UserPreferences(defaults: defaults)
        #expect(prefs3.playbackToggleClickMode == .doubleClick)
    }
}

private struct StubMusicPlugin: MusicSourcePlugin {
    let descriptor: PlayerDescriptor
    let document: LyricsDocument?

    init(id: String, bundleID: String, name: String, document: LyricsDocument?) {
        self.descriptor = PlayerDescriptor(id: id, bundleIdentifier: bundleID, displayName: name)
        self.document = document
    }

    func resolveLyrics(for track: NowPlayingTrack) async throws -> LyricsDocument? {
        document
    }
}

private actor SpyTransport: MediaTransportControlling {
    private(set) var events: [String] = []
    private(set) var refreshCount = 0

    func togglePlayPause(bundleIdentifier: String) async { events.append("toggle:\(bundleIdentifier)") }
    func previousTrack(bundleIdentifier: String) async { events.append("previous:\(bundleIdentifier)") }
    func nextTrack(bundleIdentifier: String) async { events.append("next:\(bundleIdentifier)") }
    func requestRefresh() async { refreshCount += 1 }
}
