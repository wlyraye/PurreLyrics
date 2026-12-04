import Foundation
import Testing
@testable import PurreLyricsKit

@Suite("Spotify Lyrics Parser, Track ID Cache & Plugin")
struct SpotifyPluginTests {
    @Test("SpotifyLyricsParser parses LINE_SYNCED JSON, preserves credits, folds gaps, and ignores UNSYNCED")
    func parsesSpotifyColorLyrics() {
        let syncedJSON = """
        {
          "lyrics": {
            "syncType": "LINE_SYNCED",
            "lines": [
              { "startTimeMs": "500", "words": "作词：张三", "endTimeMs": "0" },
              { "startTimeMs": "12340", "words": "First real line", "endTimeMs": "0" },
              { "startTimeMs": "16500", "words": "", "endTimeMs": "0" },
              { "startTimeMs": "20000", "words": "Second line after break", "endTimeMs": "24000" }
            ]
          }
        }
        """

        let doc = SpotifyLyricsParser.parse(Data(syncedJSON.utf8))
        #expect(doc.lines.count == 3)
        #expect(doc.lines[0].text == "作词：张三")
        #expect(abs(doc.lines[0].startTime - 0.5) < 0.001)
        #expect(doc.lines[1].text == "First real line")
        #expect(abs(doc.lines[1].startTime - 12.34) < 0.001)
        // Empty marker at 16.5s folded into line 1's endTime
        #expect(abs((doc.lines[1].endTime ?? 0) - 16.5) < 0.001)
        #expect(doc.lines[2].text == "Second line after break")
        #expect(abs((doc.lines[2].endTime ?? 0) - 24.0) < 0.001)

        let unsyncedJSON = """
        {
          "lyrics": {
            "syncType": "UNSYNCED",
            "lines": [
              { "startTimeMs": "0", "words": "Static line 1", "endTimeMs": "0" },
              { "startTimeMs": "0", "words": "Static line 2", "endTimeMs": "0" }
            ]
          }
        }
        """
        #expect(SpotifyLyricsParser.parse(Data(unsyncedJSON.utf8)).isEmpty)
    }

    @Test("SpotifyTrackIDCache extracts 22-char track IDs, ignores episodes/local files, and matches broadcasts")
    func trackIDCacheExtractsAndMatches() {
        #expect(SpotifyTrackIDCache.extractTrackID(from: "spotify:track:4cOdK2wGLETKBW3PvgPWqT") == "4cOdK2wGLETKBW3PvgPWqT")
        #expect(SpotifyTrackIDCache.extractTrackID(from: "spotify:episode:4cOdK2wGLETKBW3PvgPWqT") == nil)
        #expect(SpotifyTrackIDCache.extractTrackID(from: "spotify:local:Artist:Album:Song:120") == nil)
        #expect(SpotifyTrackIDCache.extractTrackID(from: "short") == nil)

        let cache = SpotifyTrackIDCache(observeDistributedNotifications: false)
        cache.ingest(userInfo: [
            "Track ID": "spotify:track:4cOdK2wGLETKBW3PvgPWqT",
            "Name": "誓言=谎言",
            "Artist": "极品贵公子",
        ])

        let matched = cache.trackID(for: NowPlayingTrack(title: "誓言=谎言", artist: "极品贵公子", duration: 156.4))
        #expect(matched == "4cOdK2wGLETKBW3PvgPWqT")
    }

    @Test("SpotifyPlugin refreshes session via refresher, falls back to connect-state cluster, and circuit-breaks on 401")
    func spotifyPluginFlowAndCircuitBreaker() async throws {
        let tokenStore = InMemorySpotifyTokenStore(spDC: "test-sp-dc-cookie")
        let credentials = SpotifyCredentialsStore(backingStore: tokenStore)
        let trackCache = SpotifyTrackIDCache(observeDistributedNotifications: false)

        let refresher = StubSpotifyRefresher(tokens: [
            SpotifyWebSessionTokens(
                accessToken: "fresh-access-1",
                expiresAt: Date().addingTimeInterval(3600),
                clientToken: "fresh-client-1",
                appVersion: "1.3.14.0"
            ),
            // Second refresh after 401 returns nil -> revoked session
            nil,
        ])

        let http = MockSpotifyHTTP { request in
            let url = request.url!.absoluteString
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fresh-access-1")
            #expect(request.value(forHTTPHeaderField: "app-platform") == "WebPlayer")
            #expect(request.value(forHTTPHeaderField: "client-token") == "fresh-client-1")

            if url.contains("connect-state/v1/cluster") {
                return (200, """
                {
                  "player_state": {
                    "track": {
                      "uri": "spotify:track:4cOdK2wGLETKBW3PvgPWqT"
                    }
                  }
                }
                """)
            }
            if url.contains("color-lyrics/v2/track/4cOdK2wGLETKBW3PvgPWqT") {
                return (200, """
                {
                  "lyrics": {
                    "syncType": "LINE_SYNCED",
                    "lines": [
                      { "startTimeMs": "10000", "words": "Spotify 官方歌词", "endTimeMs": "0" }
                    ]
                  }
                }
                """)
            }
            if url.contains("color-lyrics/v2/track/7GhIk7Il098yCjg4BQjzvb") {
                return (401, "{}")
            }
            return (404, "{}")
        }

        let plugin = SpotifyPlugin(
            credentials: credentials,
            trackIDCache: trackCache,
            sessionRefresher: refresher,
            http: http
        )

        // 1. Mid-song launch (no broadcast yet) -> refreshes token, searches track ID, fetches official lyrics
        let track = NowPlayingTrack(title: "誓言=谎言", artist: "极品贵公子", duration: 156.486)
        let doc = try await plugin.resolveLyrics(for: track)
        #expect(doc?.lines.first?.text == "Spotify 官方歌词")
        #expect(await refresher.callCount == 1)
        #expect(await credentials.currentStatus() == .signedIn)

        // 2. Track with broadcast ID hits 401 -> attempts 1 refresh (fails) -> trips circuit breaker to .expired
        trackCache.record(trackID: "7GhIk7Il098yCjg4BQjzvb", title: "Expired Song", artist: "Artist")
        let expiredDoc = try await plugin.resolveLyrics(for: NowPlayingTrack(title: "Expired Song", artist: "Artist", duration: 180))
        #expect(expiredDoc == nil)
        #expect(await refresher.callCount == 2)
        #expect(await credentials.currentStatus() == .expired)

        // 3. Subsequent track makes zero network requests while expired
        let countAfterExpire = await http.requestCount
        let blockedDoc = try await plugin.resolveLyrics(for: track)
        #expect(blockedDoc == nil)
        #expect(await http.requestCount == countAfterExpire)
    }
}

private actor StubSpotifyRefresher: SpotifySessionRefreshProviding {
    private var queue: [SpotifyWebSessionTokens?]
    private(set) var callCount = 0

    init(tokens: [SpotifyWebSessionTokens?]) {
        self.queue = tokens
    }

    func refreshWebSession(usingSpDC spDC: String) async throws -> SpotifyWebSessionTokens? {
        callCount += 1
        guard !queue.isEmpty else { return nil }
        return queue.removeFirst()
    }
}

private actor MockSpotifyHTTP: HTTPDataFetching {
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
