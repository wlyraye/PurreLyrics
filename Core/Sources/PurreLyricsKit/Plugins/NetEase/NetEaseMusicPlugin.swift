import Foundation

public protocol HTTPDataFetching: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

extension URLSession: HTTPDataFetching {}

/// Built-in plugin for NetEase Cloud Music (`com.netease.163music`).
/// Fetches only NetEase's own official lyrics over HTTPS (zero third-party external lyric databases).
public struct NetEaseMusicPlugin: MusicSourcePlugin {
    public static let playerID = "netease"
    public static let bundleID = "com.netease.163music"

    public let descriptor = PlayerDescriptor(
        id: Self.playerID,
        bundleIdentifier: Self.bundleID,
        displayName: "NetEase Cloud Music",
        iconAssetName: "PlayerIconNetEase"
    )

    private let http: any HTTPDataFetching

    public init(http: (any HTTPDataFetching)? = nil) {
        self.http = http ?? Self.makeDefaultSession()
    }

    public func resolveLyrics(for track: NowPlayingTrack) async throws -> LyricsDocument? {
        guard !track.title.isEmpty else { return nil }

        let candidates = try await searchCandidates(for: track)
        guard let matched = NetEaseTrackMatcher.bestMatch(for: track, in: candidates) else {
            Log.lyrics.debug("NetEase: no confident match for \(track.displaySummary, privacy: .public)")
            return nil
        }

        guard let rawLRC = try await fetchRawLRC(songID: matched.id), !rawLRC.isEmpty else {
            return nil
        }

        let document = LRCParser.parse(rawLRC)
        return document.isEmpty ? nil : document
    }

    // MARK: - Official NetEase HTTPS Endpoints

    private func searchCandidates(for track: NowPlayingTrack) async throws -> [NetEaseCandidateSong] {
        guard let url = URL(string: "https://music.163.com/api/cloudsearch/pc") else {
            throw URLError(.badURL)
        }

        let query = [track.title, track.artist]
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "s", value: query),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "offset", value: "0"),
            URLQueryItem(name: "limit", value: "10"),
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("https://music.163.com", forHTTPHeaderField: "Referer")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.httpBody = components.percentEncodedQuery?.data(using: .utf8)

        let (data, _) = try await http.data(for: request)
        let decoded = try JSONDecoder().decode(CloudSearchResponse.self, from: data)
        return (decoded.result?.songs ?? []).map { song in
            NetEaseCandidateSong(
                id: song.id,
                name: song.name,
                artists: (song.ar ?? []).map(\.name),
                album: song.al?.name ?? "",
                durationMs: song.dt
            )
        }
    }

    private func fetchRawLRC(songID: Int64) async throws -> String? {
        guard var components = URLComponents(string: "https://music.163.com/api/song/lyric") else {
            throw URLError(.badURL)
        }
        components.queryItems = [
            URLQueryItem(name: "id", value: String(songID)),
            URLQueryItem(name: "lv", value: "-1"),
            URLQueryItem(name: "kv", value: "-1"),
            URLQueryItem(name: "tv", value: "0"),
            URLQueryItem(name: "yv", value: "0"),
        ]
        guard let url = components.url else {
            throw URLError(.badURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("https://music.163.com", forHTTPHeaderField: "Referer")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")

        let (data, _) = try await http.data(for: request)
        let decoded = try JSONDecoder().decode(LyricResponse.self, from: data)
        if decoded.nolyric == true {
            return nil
        }
        return decoded.lrc?.lyric
    }

    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko)"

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

private struct CloudSearchResponse: Decodable {
    struct ResultPayload: Decodable {
        let songs: [SongDTO]?
    }
    struct SongDTO: Decodable {
        struct ArtistDTO: Decodable { let name: String }
        struct AlbumDTO: Decodable { let name: String? }
        let id: Int64
        let name: String
        let ar: [ArtistDTO]?
        let al: AlbumDTO?
        let dt: Int?
    }
    let result: ResultPayload?
    let code: Int?
}

private struct LyricResponse: Decodable {
    struct LyricBody: Decodable {
        let lyric: String?
    }
    let nolyric: Bool?
    let uncollected: Bool?
    let lrc: LyricBody?
    let code: Int?
}
