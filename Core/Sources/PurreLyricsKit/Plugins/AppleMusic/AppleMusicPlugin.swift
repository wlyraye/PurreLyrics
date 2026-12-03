import Foundation

/// Built-in plugin for Apple Music (`com.apple.Music`).
/// Fetches Apple Music's own official TTML synced lyrics (`amp-api.music.apple.com`)
/// using the exact `adamID` reported by MediaRemote and the signed-in subscriber's `Media-User-Token`.
/// Zero third-party lyric scrapers, zero disk writes, strict circuit-breaking on auth/rate errors.
public struct AppleMusicPlugin: MusicSourcePlugin {
    public static let playerID = "apple_music"
    public static let bundleID = "com.apple.Music"

    public let descriptor = PlayerDescriptor(
        id: Self.playerID,
        bundleIdentifier: Self.bundleID,
        displayName: "Apple Music",
        iconAssetName: "PlayerIconAppleMusic"
    )

    private let credentials: AppleMusicCredentialsStore
    private let http: any HTTPDataFetching

    public init(
        credentials: AppleMusicCredentialsStore = AppleMusicCredentialsStore(),
        http: (any HTTPDataFetching)? = nil
    ) {
        self.credentials = credentials
        self.http = http ?? Self.makeDefaultSession()
    }

    public func resolveLyrics(for track: NowPlayingTrack) async throws -> LyricsDocument? {
        guard !track.title.isEmpty else { return nil }
        guard let catalogID = track.externalTrackID, !catalogID.isEmpty else {
            // Local/imported track without an Apple Music catalog ID: skip network call cleanly.
            return nil
        }

        let snap = await credentials.snapshot()
        guard let mediaUserToken = snap.mediaUserToken, !mediaUserToken.isEmpty else {
            return nil
        }
        if snap.isExpired || snap.rateLimitedUntil != nil {
            return nil
        }

        guard let devToken = try await resolveDeveloperToken(cached: snap.developerToken) else {
            return nil
        }

        let storefront = try await resolveStorefront(
            cached: snap.storefront,
            devToken: devToken,
            userToken: mediaUserToken
        )

        guard let storefront else {
            return nil
        }

        // Primary lookup: exact MediaRemote adamID -> syllable-lyrics -> line lyrics.
        if let ttml = try await fetchTTMLWithAuthRetry(
            storefront: storefront,
            songID: catalogID,
            devToken: devToken,
            userToken: mediaUserToken
        ) {
            let doc = TTMLParser.parse(ttml)
            if !doc.isEmpty {
                return doc
            }
        }

        // Cross-storefront fallback: if the account storefront differs from Music.app's storefront,
        // catalog adamID can occasionally 404. Attempt one lightweight storefront-local catalog search.
        let freshSnap = await credentials.snapshot()
        guard !freshSnap.isExpired, freshSnap.rateLimitedUntil == nil else {
            return nil
        }
        let activeDevToken = freshSnap.developerToken ?? devToken
        if let fallbackID = try await searchStorefrontSongID(
            track: track,
            storefront: storefront,
            devToken: activeDevToken,
            userToken: mediaUserToken
        ), fallbackID != catalogID {
            if let ttml = try await fetchTTMLWithAuthRetry(
                storefront: storefront,
                songID: fallbackID,
                devToken: activeDevToken,
                userToken: mediaUserToken
            ) {
                let doc = TTMLParser.parse(ttml)
                return doc.isEmpty ? nil : doc
            }
        }

        return nil
    }

    // MARK: - Official Apple Music Web Backend Requests

    private enum FetchOutcome {
        case ttml(String)
        case notFound
        case unauthorized
        case rateLimited
    }

    private func fetchTTMLWithAuthRetry(
        storefront: String,
        songID: String,
        devToken: String,
        userToken: String
    ) async throws -> String? {
        var currentDevToken = devToken
        var didRefreshDevToken = false

        while true {
            let syllableResult = try await fetchLyricsEndpoint(
                storefront: storefront,
                songID: songID,
                endpoint: "syllable-lyrics",
                devToken: currentDevToken,
                userToken: userToken
            )

            switch syllableResult {
            case .ttml(let ttml):
                return ttml
            case .rateLimited:
                await credentials.markRateLimited()
                return nil
            case .unauthorized:
                if !didRefreshDevToken {
                    didRefreshDevToken = true
                    await credentials.clearDeveloperToken()
                    if let refreshed = try await resolveDeveloperToken(cached: nil), refreshed != currentDevToken {
                        currentDevToken = refreshed
                        continue
                    }
                }
                await credentials.markExpired()
                return nil
            case .notFound:
                let lineResult = try await fetchLyricsEndpoint(
                    storefront: storefront,
                    songID: songID,
                    endpoint: "lyrics",
                    devToken: currentDevToken,
                    userToken: userToken
                )
                switch lineResult {
                case .ttml(let ttml):
                    return ttml
                case .rateLimited:
                    await credentials.markRateLimited()
                    return nil
                case .unauthorized:
                    await credentials.markExpired()
                    return nil
                case .notFound:
                    return nil
                }
            }
        }
    }

    private func fetchLyricsEndpoint(
        storefront: String,
        songID: String,
        endpoint: String,
        devToken: String,
        userToken: String
    ) async throws -> FetchOutcome {
        guard let encodedStorefront = storefront.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let encodedID = songID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://amp-api.music.apple.com/v1/catalog/\(encodedStorefront)/songs/\(encodedID)/\(endpoint)") else {
            return .notFound
        }

        var request = makeAmpRequest(url: url, devToken: devToken, userToken: userToken)
        request.httpMethod = "GET"

        let (data, response) = try await http.data(for: request)
        guard let httpResp = response as? HTTPURLResponse else {
            return .notFound
        }

        switch httpResp.statusCode {
        case 200:
            let decoded = try JSONDecoder().decode(AppleMusicLyricsResponse.self, from: data)
            if let ttml = decoded.data?.first?.attributes?.ttml, !ttml.isEmpty {
                return .ttml(ttml)
            }
            return .notFound
        case 401, 403:
            return .unauthorized
        case 429:
            return .rateLimited
        default:
            return .notFound
        }
    }

    private func resolveStorefront(
        cached: String?,
        devToken: String,
        userToken: String
    ) async throws -> String? {
        if let cached, !cached.isEmpty {
            return cached
        }
        guard let url = URL(string: "https://amp-api.music.apple.com/v1/me/storefront") else {
            return nil
        }

        var currentDevToken = devToken
        var didRefresh = false

        while true {
            let request = makeAmpRequest(url: url, devToken: currentDevToken, userToken: userToken)
            let (data, response) = try await http.data(for: request)
            guard let httpResp = response as? HTTPURLResponse else {
                return nil
            }

            switch httpResp.statusCode {
            case 200:
                let decoded = try JSONDecoder().decode(StorefrontResponse.self, from: data)
                if let sf = decoded.data?.first?.id?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                   !sf.isEmpty {
                    await credentials.setStorefront(sf)
                    return sf
                }
                return "us"
            case 401, 403:
                if !didRefresh {
                    didRefresh = true
                    await credentials.clearDeveloperToken()
                    if let refreshed = try await resolveDeveloperToken(cached: nil), refreshed != currentDevToken {
                        currentDevToken = refreshed
                        continue
                    }
                }
                await credentials.markExpired()
                return nil
            case 429:
                await credentials.markRateLimited()
                return nil
            default:
                return nil
            }
        }
    }

    private func searchStorefrontSongID(
        track: NowPlayingTrack,
        storefront: String,
        devToken: String,
        userToken: String
    ) async throws -> String? {
        guard let encodedStorefront = storefront.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              var components = URLComponents(string: "https://amp-api.music.apple.com/v1/catalog/\(encodedStorefront)/search") else {
            return nil
        }
        let term = [track.title, track.artist].filter { !$0.isEmpty }.joined(separator: " ")
        components.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "types", value: "songs"),
            URLQueryItem(name: "limit", value: "5"),
        ]
        guard let url = components.url else { return nil }

        let request = makeAmpRequest(url: url, devToken: devToken, userToken: userToken)
        let (data, response) = try await http.data(for: request)
        guard let httpResp = response as? HTTPURLResponse else { return nil }
        if httpResp.statusCode == 401 || httpResp.statusCode == 403 {
            await credentials.markExpired()
            return nil
        }
        if httpResp.statusCode == 429 {
            await credentials.markRateLimited()
            return nil
        }
        guard httpResp.statusCode == 200 else { return nil }

        let decoded = try JSONDecoder().decode(CatalogSearchResponse.self, from: data)
        let songs = decoded.results?.songs?.data ?? []
        guard !songs.isEmpty else { return nil }

        let targetTitle = track.title.lowercased()
        let targetArtist = track.artist.lowercased()

        let scored: [(id: String, score: Int)] = songs.compactMap { song in
            guard let id = song.id, let name = song.attributes?.name else { return nil }
            var score = 0
            let candTitle = name.lowercased()
            if candTitle == targetTitle {
                score += 60
            } else if candTitle.contains(targetTitle) || targetTitle.contains(candTitle) {
                score += 30
            }
            let candArtist = (song.attributes?.artistName ?? "").lowercased()
            if !targetArtist.isEmpty {
                if candArtist == targetArtist {
                    score += 30
                } else if candArtist.contains(targetArtist) || targetArtist.contains(candArtist) {
                    score += 15
                }
            }
            if let dur = track.duration, let ms = song.attributes?.durationInMillis {
                let delta = abs(dur - Double(ms) / 1000.0)
                if delta <= 2.5 {
                    score += 35
                } else if delta <= 6.0 {
                    score += 15
                } else if delta > 20.0 {
                    score -= 40
                }
            }
            return (id, score)
        }

        guard let best = scored.max(by: { $0.score < $1.score }), best.score >= 55 else {
            return nil
        }
        return best.id
    }

    // MARK: - Public Web Developer JWT Discovery (`music.apple.com`)

    private func resolveDeveloperToken(cached: String?) async throws -> String? {
        if let cached, !cached.isEmpty {
            return cached
        }

        guard let browseURL = URL(string: "https://music.apple.com/us/browse") else {
            return nil
        }
        var htmlReq = URLRequest(url: browseURL)
        htmlReq.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let (htmlData, htmlResp) = try await http.data(for: htmlReq)
        guard (htmlResp as? HTTPURLResponse)?.statusCode == 200,
              let html = String(data: htmlData, encoding: .utf8) else {
            return nil
        }

        let scriptPaths = Self.extractIndexScriptPaths(from: html)
        for path in scriptPaths.prefix(4) {
            guard let jsURL = URL(string: path, relativeTo: browseURL)?.absoluteURL else { continue }
            var jsReq = URLRequest(url: jsURL)
            jsReq.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
            let (jsData, jsResp) = try await http.data(for: jsReq)
            guard (jsResp as? HTTPURLResponse)?.statusCode == 200,
                  let js = String(data: jsData, encoding: .utf8) else {
                continue
            }
            if let (token, expiry) = Self.extractAMPWebPlayJWT(from: js) {
                await credentials.setDeveloperToken(token, expiresAt: expiry)
                return token
            }
        }
        return nil
    }

    static func extractIndexScriptPaths(from html: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"(?:src|href)="(/assets/[^"]+\.js)""#) else {
            return []
        }
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        var prioritized: [String] = []
        var others: [String] = []
        var seen: Set<String> = []
        for match in regex.matches(in: html, range: range) {
            guard match.numberOfRanges >= 2,
                  let pathRange = Range(match.range(at: 1), in: html) else { continue }
            let path = String(html[pathRange])
            guard seen.insert(path).inserted else { continue }
            if path.contains("/assets/index") {
                prioritized.append(path)
            } else {
                others.append(path)
            }
        }
        return prioritized + others
    }

    static func extractAMPWebPlayJWT(from script: String) -> (token: String, expiresAt: Date?)? {
        guard let regex = try? NSRegularExpression(
            pattern: #"eyJ[A-Za-z0-9_-]{15,}\.eyJ[A-Za-z0-9_-]{15,}\.[A-Za-z0-9_-]{20,}"#
        ) else {
            return nil
        }
        let range = NSRange(script.startIndex..<script.endIndex, in: script)
        var fallback: (String, Date?)?
        var seen: Set<String> = []

        for match in regex.matches(in: script, range: range) {
            guard let tokenRange = Range(match.range, in: script) else { continue }
            let token = String(script[tokenRange])
            guard seen.insert(token).inserted else { continue }

            let parts = token.split(separator: ".")
            guard parts.count == 3,
                  let header = decodeBase64URLJSON(String(parts[0])),
                  let payload = decodeBase64URLJSON(String(parts[1])) else {
                continue
            }
            guard (header["alg"] as? String) == "ES256" else { continue }
            let expiry = (payload["exp"] as? Double).map { Date(timeIntervalSince1970: $0) }
            let kid = header["kid"] as? String
            let iss = payload["iss"] as? String

            if kid == "WebPlayKid" || iss == "AMPWebPlay" {
                return (token, expiry)
            }
            if fallback == nil,
               let origins = payload["root_https_origin"] as? [String],
               origins.contains(where: { $0.contains("apple.com") }) {
                fallback = (token, expiry)
            }
        }
        return fallback
    }

    private static func decodeBase64URLJSON(_ segment: String) -> [String: Any]? {
        var base64 = segment
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let padding = (4 - base64.count % 4) % 4
        if padding > 0 {
            base64 += String(repeating: "=", count: padding)
        }
        guard let data = Data(base64Encoded: base64),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }

    private func makeAmpRequest(url: URL, devToken: String, userToken: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(devToken)", forHTTPHeaderField: "Authorization")
        request.setValue(userToken, forHTTPHeaderField: "Media-User-Token")
        request.setValue("https://music.apple.com", forHTTPHeaderField: "Origin")
        request.setValue("https://music.apple.com/", forHTTPHeaderField: "Referer")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    private static func makeDefaultSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.urlCache = nil
        return URLSession(configuration: config)
    }
}

// MARK: - Wire DTOs

private struct AppleMusicLyricsResponse: Decodable {
    struct Entry: Decodable {
        struct Attributes: Decodable {
            let ttml: String?
        }
        let attributes: Attributes?
    }
    let data: [Entry]?
}

private struct StorefrontResponse: Decodable {
    struct Entry: Decodable {
        let id: String?
    }
    let data: [Entry]?
}

private struct CatalogSearchResponse: Decodable {
    struct Results: Decodable {
        struct Songs: Decodable {
            struct Song: Decodable {
                struct Attributes: Decodable {
                    let name: String?
                    let artistName: String?
                    let durationInMillis: Int?
                }
                let id: String?
                let attributes: Attributes?
            }
            let data: [Song]?
        }
        let songs: Songs?
    }
    let results: Results?
}
