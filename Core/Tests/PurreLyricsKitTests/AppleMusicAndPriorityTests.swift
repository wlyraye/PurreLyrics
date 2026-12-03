import Foundation
import Testing
@testable import PurreLyricsKit

@Suite("Apple Music TTML, Plugin & Multi-Source Priority")
struct AppleMusicAndPriorityTests {
    @Test("TTMLParser parses syllable-synced & line-synced TTML and skips translation spans")
    func parsesAppleMusicTTML() {
        let ttml = """
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata">
          <body>
            <div>
              <p begin="00:00.500" end="00:03.200">词：方文山</p>
              <p begin="12.345" end="16.789">
                <span begin="12.345" end="13.000">Hello</span>
                <span begin="13.100" end="14.200">world</span>
                <span ttm:role="x-translation">你好世界</span>
                <span ttm:role="x-roman">ni hao</span>
              </p>
              <p begin="01:02:03.500" end="01:02:08.000">Hour-level timestamp</p>
            </div>
          </body>
        </tt>
        """

        let doc = TTMLParser.parse(ttml)
        #expect(doc.lines.count == 3)
        // Opening credit line preserved verbatim
        #expect(doc.lines[0].text == "词：方文山")
        #expect(abs(doc.lines[0].startTime - 0.5) < 0.001)
        #expect(abs((doc.lines[0].endTime ?? 0) - 3.2) < 0.001)

        // Syllable spans joined cleanly without translation/romanization text
        #expect(doc.lines[1].text == "Hello world")
        #expect(abs(doc.lines[1].startTime - 12.345) < 0.001)
        #expect(abs((doc.lines[1].endTime ?? 0) - 16.789) < 0.001)

        // HH:MM:SS.mmm supported
        #expect(doc.lines[2].text == "Hour-level timestamp")
        #expect(abs(doc.lines[2].startTime - 3723.5) < 0.001)
    }

    @Test("AppleMusicPlugin resolves storefront & official TTML, falls back to /lyrics, and circuit-breaks on 401")
    func appleMusicPluginResolutionAndCircuitBreaker() async throws {
        let tokenStore = InMemoryAppleMusicTokenStore(token: "test-media-user-token")
        let credentials = AppleMusicCredentialsStore(
            backingStore: tokenStore,
            initialDeveloperToken: "test-dev-jwt"
        )

        let http = MockAppleMusicHTTP { request in
            let url = request.url!.absoluteString
            if url.contains("music.apple.com/us/browse") {
                return (200, "<html></html>")
            }

            #expect(request.value(forHTTPHeaderField: "Media-User-Token") == "test-media-user-token")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-dev-jwt")

            if url.contains("/v1/me/storefront") {
                return (200, #"{"data":[{"id":"cn"}]}"#)
            }
            if url.contains("/v1/catalog/cn/songs/6771326810/syllable-lyrics") {
                return (404, "{}")
            }
            if url.contains("/v1/catalog/cn/songs/6771326810/lyrics") {
                let ttml = #"<tt><body><div><p begin="00:10.000" end="00:14.000">I Do 官方歌词</p></div></body></tt>"#
                let payload = try! JSONSerialization.data(withJSONObject: ["data": [["attributes": ["ttml": ttml]]]])
                return (200, String(data: payload, encoding: .utf8)!)
            }
            if url.contains("/v1/catalog/cn/songs/9999/syllable-lyrics") {
                return (401, "{}")
            }
            return (404, "{}")
        }

        let plugin = AppleMusicPlugin(credentials: credentials, http: http)

        // 1. Local track without adamID makes zero requests
        let localDoc = try await plugin.resolveLyrics(for: NowPlayingTrack(title: "Local Demo", artist: "Me"))
        #expect(localDoc == nil)
        #expect(await http.requestCount == 0)

        // 2. Catalog track resolves storefront (cn) + falls back from syllable-lyrics 404 -> /lyrics
        let track = NowPlayingTrack(title: "I Do", artist: "Jay Chou", duration: 216.3, externalTrackID: "6771326810")
        let doc = try await plugin.resolveLyrics(for: track)
        #expect(doc?.lines.first?.text == "I Do 官方歌词")
        #expect(await credentials.currentStatus() == .signedIn(storefront: "cn"))

        // 3. 401 trips circuit breaker -> marks expired and stops further requests
        let expiredTrack = NowPlayingTrack(title: "Expired", artist: "A", duration: 180, externalTrackID: "9999")
        let expiredDoc = try await plugin.resolveLyrics(for: expiredTrack)
        #expect(expiredDoc == nil)
        #expect(await credentials.currentStatus() == .expired)

        let countAfterExpire = await http.requestCount
        let blockedDoc = try await plugin.resolveLyrics(for: track)
        #expect(blockedDoc == nil)
        #expect(await http.requestCount == countAfterExpire)
    }

    @Test("Extracts AMPWebPlay JWT from Apple Music web bundle regardless of header key order")
    func extractsWebPlayJWT() {
        let header = Data(#"{"typ":"JWT","alg":"ES256","kid":"WebPlayKid"}"#.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let payload = Data(#"{"iss":"AMPWebPlay","exp":1893456000,"root_https_origin":["apple.com"]}"#.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let fakeToken = "\(header).\(payload).abcdefghijklmnopqrstuvwxyz012345"
        let bundle = #"const x="\#(fakeToken)";"#

        let extracted = AppleMusicPlugin.extractAMPWebPlayJWT(from: bundle)
        #expect(extracted?.token == fakeToken)
        #expect(extracted?.expiresAt != nil)
    }

    @Test("Decodes externalTrackID and playingBundles from PurreMediaBridge JSON")
    func decodesExternalTrackIDAndPlayingBundles() {
        let json = """
        {"type":"snapshot","active":true,"bundleIdentifier":"com.apple.Music","pid":60320,"isPlaying":true,"playbackRate":1.0,"title":"I Do","artist":"Jay Chou","album":"太阳之子","duration":216.377,"elapsedTime":10.0,"timestamp":1700000100.0,"externalTrackID":"6771326810","playingBundles":["com.apple.Music"]}
        """
        let snap = MediaRemoteSession.decodeSnapshot(from: json)
        #expect(snap?.track?.externalTrackID == "6771326810")
        #expect(snap?.playingBundleIdentifiers == ["com.apple.Music"])
    }

    @Test("Multi-source priority only breaks ties when multiple sources play; single playing source always wins")
    @MainActor
    func multiSourcePriorityArbitration() async throws {
        let suite = "PurreLyricsTests.PriorityArbitration"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let prefs = UserPreferences(defaults: defaults)
        prefs.enabledPlayerIDs = ["netease", "apple_music"]
        prefs.playerPriorityOrder = ["netease", "apple_music"]

        let netEase = PriorityStubPlugin(
            id: "netease",
            bundleID: "com.netease.163music",
            lyric: "NetEase Lyric"
        )
        let appleMusic = PriorityStubPlugin(
            id: "apple_music",
            bundleID: "com.apple.Music",
            lyric: "Apple Music Lyric"
        )
        let registry = PluginRegistry(plugins: [netEase, appleMusic])
        let engine = LyricsSyncEngine(registry: registry, preferences: prefs)
        let now = Date(timeIntervalSince1970: 1_700_001_000)

        engine.setRunningPlayerBundleIDs(["com.netease.163music", "com.apple.Music"], now: now)

        // 1. NetEase is rank #1 but paused; Apple Music is rank #2 and playing -> Apple Music MUST win.
        engine.handleSnapshot(
            PlaybackSnapshot(
                bundleIdentifier: "com.netease.163music",
                active: true,
                track: NowPlayingTrack(title: "NE Track", artist: "A", duration: 200),
                isPlaying: false,
                anchorElapsed: 5,
                anchorTimestamp: now
            ),
            now: now
        )
        engine.handleSnapshot(
            PlaybackSnapshot(
                bundleIdentifier: "com.apple.Music",
                active: true,
                track: NowPlayingTrack(title: "AM Track", artist: "B", duration: 200),
                isPlaying: true,
                anchorElapsed: 5,
                anchorTimestamp: now
            ),
            now: now
        )
        try await Task.sleep(for: .milliseconds(35))
        #expect(engine.playbackControlPlugin?.descriptor.id == "apple_music")
        #expect(engine.displayState == .lyric(text: "Apple Music Lyric", lineDuration: 200.0, isPaused: false))

        // 2. Now NetEase ALSO starts playing -> both playing, NetEase is rank #1 -> NetEase wins.
        engine.handleSnapshot(
            PlaybackSnapshot(
                bundleIdentifier: "com.netease.163music",
                active: true,
                track: NowPlayingTrack(title: "NE Track", artist: "A", duration: 200),
                isPlaying: true,
                anchorElapsed: 5,
                anchorTimestamp: now
            ),
            now: now
        )
        try await Task.sleep(for: .milliseconds(35))
        #expect(engine.playbackControlPlugin?.descriptor.id == "netease")
        #expect(engine.displayState == .lyric(text: "NetEase Lyric", lineDuration: 200.0, isPaused: false))

        // 3. User drags Apple Music above NetEase while both play -> Apple Music immediately takes over.
        prefs.movePlayer(id: "apple_music", toIndex: 0, in: registry)
        engine.preferencesDidChange(now: now)
        try await Task.sleep(for: .milliseconds(35))
        #expect(prefs.playerPriorityOrder == ["apple_music", "netease"])
        #expect(engine.playbackControlPlugin?.descriptor.id == "apple_music")
        #expect(engine.displayState == .lyric(text: "Apple Music Lyric", lineDuration: 200.0, isPaused: false))

        // 4. Authoritative bridge update reports only NetEase playing -> Apple Music freezes and NetEase takes over.
        engine.handleSnapshot(
            PlaybackSnapshot(
                bundleIdentifier: "com.netease.163music",
                active: true,
                track: NowPlayingTrack(title: "NE Track", artist: "A", duration: 200),
                isPlaying: true,
                anchorElapsed: 8,
                anchorTimestamp: now,
                playingBundleIdentifiers: ["com.netease.163music"]
            ),
            now: now
        )
        try await Task.sleep(for: .milliseconds(35))
        #expect(engine.playbackControlPlugin?.descriptor.id == "netease")
        #expect(engine.displayState == .lyric(text: "NetEase Lyric", lineDuration: 200.0, isPaused: false))

        engine.shutdown()
    }
}

private actor MockAppleMusicHTTP: HTTPDataFetching {
    private let handler: @Sendable (URLRequest) -> (Int, String)
    private(set) var requestCount = 0

    init(handler: @escaping @Sendable (URLRequest) -> (Int, String)) {
        self.handler = handler
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        requestCount += 1
        let (code, body) = handler(request)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: code,
            httpVersion: nil,
            headerFields: nil
        )!
        return (Data(body.utf8), response)
    }
}

private struct PriorityStubPlugin: MusicSourcePlugin {
    let descriptor: PlayerDescriptor
    let lyric: String

    init(id: String, bundleID: String, lyric: String) {
        self.descriptor = PlayerDescriptor(id: id, bundleIdentifier: bundleID, displayName: id)
        self.lyric = lyric
    }

    func resolveLyrics(for track: NowPlayingTrack) async throws -> LyricsDocument? {
        LyricsDocument(lines: [LyricLine(startTime: 0.0, text: lyric)])
    }
}
