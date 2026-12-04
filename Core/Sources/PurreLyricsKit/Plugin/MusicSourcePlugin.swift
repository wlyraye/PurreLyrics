import Foundation

public struct PlayerDescriptor: Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let bundleIdentifier: String
    public let displayName: String
    public let iconAssetName: String?

    public init(id: String, bundleIdentifier: String, displayName: String, iconAssetName: String? = nil) {
        self.id = id
        self.bundleIdentifier = bundleIdentifier
        self.displayName = displayName
        self.iconAssetName = iconAssetName
    }
}

public protocol MediaTransportControlling: Sendable {
    func togglePlayPause(bundleIdentifier: String) async
    func previousTrack(bundleIdentifier: String) async
    func nextTrack(bundleIdentifier: String) async
    func requestRefresh() async
}

/// Extensible contract for integrating music players (e.g. NetEase Cloud Music, and future Apple Music / Spotify).
public protocol MusicSourcePlugin: Sendable {
    var descriptor: PlayerDescriptor { get }

    /// Optional player-specific state stream (e.g. `DistributedNotificationCenter` for Apple Music).
    /// Return `nil` when system-wide `MediaRemote` observation is sufficient.
    func customPlaybackStream() -> AsyncStream<PlaybackSnapshot>?

    /// Resolves synced lyrics exclusively from this music player's own native/official source (no third-party lyric scrapers).
    func resolveLyrics(for track: NowPlayingTrack) async throws -> LyricsDocument?

    /// Toggles play/pause for this player. The default transport addresses this plugin's bundle identifier.
    func togglePlayPause(using transport: any MediaTransportControlling) async

    /// Skips to the previous track on this player.
    func previousTrack(using transport: any MediaTransportControlling) async

    /// Skips to the next track on this player.
    func nextTrack(using transport: any MediaTransportControlling) async
}

extension MusicSourcePlugin {
    public func customPlaybackStream() -> AsyncStream<PlaybackSnapshot>? {
        nil
    }

    public func togglePlayPause(using transport: any MediaTransportControlling) async {
        await transport.togglePlayPause(bundleIdentifier: descriptor.bundleIdentifier)
    }

    public func previousTrack(using transport: any MediaTransportControlling) async {
        await transport.previousTrack(bundleIdentifier: descriptor.bundleIdentifier)
    }

    public func nextTrack(using transport: any MediaTransportControlling) async {
        await transport.nextTrack(bundleIdentifier: descriptor.bundleIdentifier)
    }
}

public struct PluginRegistry: Sendable {
    public let plugins: [any MusicSourcePlugin]
    private let byID: [String: any MusicSourcePlugin]
    private let byBundleID: [String: any MusicSourcePlugin]

    public init(plugins: [any MusicSourcePlugin] = [NetEaseMusicPlugin(), AppleMusicPlugin(), SpotifyPlugin()]) {
        self.plugins = plugins
        var idMap: [String: any MusicSourcePlugin] = [:]
        var bundleMap: [String: any MusicSourcePlugin] = [:]
        for plugin in plugins {
            idMap[plugin.descriptor.id] = plugin
            bundleMap[plugin.descriptor.bundleIdentifier] = plugin
        }
        self.byID = idMap
        self.byBundleID = bundleMap
    }

    public func plugin(id: String) -> (any MusicSourcePlugin)? {
        byID[id]
    }

    public func plugin(forBundleIdentifier bundleID: String) -> (any MusicSourcePlugin)? {
        byBundleID[bundleID]
    }
}

/// Shared zero-disk, cookie-free HTTP session and Safari User-Agent used by official music source plugins.
enum EphemeralHTTP {
    static let safariUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    static let sharedSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.urlCache = nil
        return URLSession(configuration: config)
    }()
}
