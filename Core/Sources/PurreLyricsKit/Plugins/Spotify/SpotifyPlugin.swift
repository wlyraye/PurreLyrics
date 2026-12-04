import Foundation

/// Built-in plugin for Spotify (`com.spotify.client`).
/// Fetches Spotify's own official synced lyrics (`spclient.wg.spotify.com/color-lyrics/v2/track/{id}`)
/// using the signed-in user's `sp_dc` session (refreshed on demand via an ephemeral headless WebView)
/// and exact Track IDs observed from `DistributedNotificationCenter` or Spotify Connect State
/// (zero privacy prompts, zero third-party scrapers).
public struct SpotifyPlugin: MusicSourcePlugin {
    public static let playerID = "spotify"
    public static let bundleID = "com.spotify.client"

    public let descriptor = PlayerDescriptor(
        id: Self.playerID,
        bundleIdentifier: Self.bundleID,
        displayName: "Spotify",
        iconAssetName: "PlayerIconSpotify"
    )

    private let credentials: SpotifyCredentialsStore
    private let trackIDCache: SpotifyTrackIDCache
    private let sessionRefresher: (any SpotifySessionRefreshProviding)?
    private let http: any HTTPDataFetching

    public init(
        credentials: SpotifyCredentialsStore = SpotifyCredentialsStore(),
        trackIDCache: SpotifyTrackIDCache = SpotifyTrackIDCache(),
        sessionRefresher: (any SpotifySessionRefreshProviding)? = nil,
        http: (any HTTPDataFetching)? = nil
    ) {
        self.credentials = credentials
        self.trackIDCache = trackIDCache
        self.sessionRefresher = sessionRefresher
        self.http = http ?? EphemeralHTTP.sharedSession
    }

    public func resolveLyrics(for track: NowPlayingTrack) async throws -> LyricsDocument? {
        guard !track.title.isEmpty else { return nil }

        let snap = await credentials.snapshot()
        guard let spDC = snap.spDC, !spDC.isEmpty else {
            return nil
        }
        if snap.isExpired || snap.rateLimitedUntil != nil {
            Log.lyrics.debug("Spotify: skipping lyrics fetch (expired=\(snap.isExpired, privacy: .public), rateLimited=\(snap.rateLimitedUntil != nil, privacy: .public))")
            return nil
        }

        guard let tokens = try await resolveValidSessionTokens(snapshot: snap, forceRefresh: false) else {
            Log.lyrics.notice("Spotify: unable to obtain valid web session token")
            return nil
        }

        // Resolve exact 22-char Spotify track ID:
        // 1. Immediate DistributedNotificationCenter cache hit
        // 2. Brief 150ms grace window in case MediaRemote fired right before PlaybackStateChanged
        // 3. Exact active track URI from spclient connect-state/v1/cluster (works mid-song with zero 429)
        var resolvedTrackID = trackIDCache.trackID(for: track)
        if resolvedTrackID == nil {
            try? await Task.sleep(for: .milliseconds(150))
            resolvedTrackID = trackIDCache.trackID(for: track)
        }
        if resolvedTrackID == nil,
           let clusterID = try await fetchActiveConnectStateTrackID(tokens: tokens) {
            trackIDCache.record(trackID: clusterID, title: track.title, artist: track.artist)
            resolvedTrackID = clusterID
        }

        guard let trackID = resolvedTrackID else {
            Log.lyrics.notice("Spotify: could not determine track ID for \(track.displaySummary, privacy: .public)")
            return nil
        }

        return try await fetchColorLyricsWithAuthRetry(trackID: trackID, initialTokens: tokens)
    }

    // MARK: - Official Spotify Web Player Backend Requests

    private enum FetchOutcome {
        case document(LyricsDocument?)
        case unauthorized
        case forbidden
        case rateLimited
    }

    private func resolveValidSessionTokens(
        snapshot: SpotifyCredentialsStore.Snapshot,
        forceRefresh: Bool
    ) async throws -> SpotifyWebSessionTokens? {
        if !forceRefresh, let access = snapshot.accessToken, !access.isEmpty {
            return SpotifyWebSessionTokens(
                accessToken: access,
                expiresAt: Date().addingTimeInterval(1800),
                clientToken: snapshot.clientToken,
                appVersion: snapshot.appVersion
            )
        }
        guard let sessionRefresher else {
            return nil
        }
        let refreshed = try await credentials.refreshSessionTokens(using: sessionRefresher, force: forceRefresh)
        if refreshed == nil {
            await credentials.markExpired()
        }
        return refreshed
    }

    private func fetchColorLyricsWithAuthRetry(
        trackID: String,
        initialTokens: SpotifyWebSessionTokens
    ) async throws -> LyricsDocument? {
        var currentTokens = initialTokens
        var didRefresh = false

        while true {
            let outcome = try await fetchColorLyricsOnce(trackID: trackID, tokens: currentTokens)
            switch outcome {
            case .document(let doc):
                return doc
            case .rateLimited:
                await credentials.markRateLimited()
                return nil
            case .forbidden:
                await credentials.markExpired()
                return nil
            case .unauthorized:
                if !didRefresh, let sessionRefresher {
                    didRefresh = true
                    await credentials.clearAccessToken()
                    if let refreshed = try await credentials.refreshSessionTokens(using: sessionRefresher, force: true),
                       refreshed.accessToken != currentTokens.accessToken {
                        currentTokens = refreshed
                        continue
                    }
                }
                await credentials.markExpired()
                return nil
            }
        }
    }

    private func fetchColorLyricsOnce(
        trackID: String,
        tokens: SpotifyWebSessionTokens
    ) async throws -> FetchOutcome {
        guard let encodedID = trackID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://spclient.wg.spotify.com/color-lyrics/v2/track/\(encodedID)?format=json&vocalRemoval=false&market=from_token") else {
            return .document(nil)
        }

        let request = makeSpotifyRequest(url: url, tokens: tokens)
        let (data, response) = try await http.data(for: request)
        guard let httpResp = response as? HTTPURLResponse else {
            return .document(nil)
        }

        Log.lyrics.debug("Spotify color-lyrics(\(trackID, privacy: .public)): HTTP \(httpResp.statusCode, privacy: .public), bytes=\(data.count, privacy: .public)")

        switch httpResp.statusCode {
        case 200:
            let doc = SpotifyLyricsParser.parse(data)
            return .document(doc.isEmpty ? nil : doc)
        case 401:
            return .unauthorized
        case 403:
            return .forbidden
        case 429:
            return .rateLimited
        default:
            return .document(nil)
        }
    }

    /// Reads the exact currently active Spotify track URI from Spotify's Connect cluster state.
    /// Avoids `api.spotify.com/v1/search` which rate-limits WebPlayer tokens with HTTP 429.
    private func fetchActiveConnectStateTrackID(tokens: SpotifyWebSessionTokens) async throws -> String? {
        guard let url = URL(string: "https://spclient.wg.spotify.com/connect-state/v1/cluster") else {
            return nil
        }

        let request = makeSpotifyRequest(url: url, tokens: tokens)
        let (data, response) = try await http.data(for: request)
        guard let httpResp = response as? HTTPURLResponse else { return nil }
        Log.lyrics.debug("Spotify connect-state/cluster: HTTP \(httpResp.statusCode, privacy: .public)")
        guard httpResp.statusCode == 200 else { return nil }

        let decoded = try JSONDecoder().decode(SpotifyConnectClusterResponse.self, from: data)
        guard let uri = decoded.player_state?.track?.uri else { return nil }
        return SpotifyTrackIDCache.extractTrackID(from: uri)
    }

    private func makeSpotifyRequest(url: URL, tokens: SpotifyWebSessionTokens) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(tokens.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("WebPlayer", forHTTPHeaderField: "app-platform")
        request.setValue(tokens.appVersion ?? Self.defaultAppVersion, forHTTPHeaderField: "spotify-app-version")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("https://open.spotify.com", forHTTPHeaderField: "Origin")
        request.setValue("https://open.spotify.com/", forHTTPHeaderField: "Referer")
        request.setValue(EphemeralHTTP.safariUserAgent, forHTTPHeaderField: "User-Agent")
        if let clientToken = tokens.clientToken, !clientToken.isEmpty {
            request.setValue(clientToken, forHTTPHeaderField: "client-token")
        }
        return request
    }

    private static let defaultAppVersion = "1.3.14.0"
}

private struct SpotifyConnectClusterResponse: Decodable {
    struct PlayerState: Decodable {
        struct Track: Decodable {
            let uri: String?
        }
        let track: Track?
    }
    let player_state: PlayerState?
}
