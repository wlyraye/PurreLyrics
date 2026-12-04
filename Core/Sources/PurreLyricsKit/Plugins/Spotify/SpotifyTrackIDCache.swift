import Foundation

/// Passively listens to Spotify's macOS `DistributedNotificationCenter` broadcasts
/// (`com.spotify.client.PlaybackStateChanged`) to map active tracks to their exact 22-character
/// Spotify Track ID (`spotify:track:<id>`) with zero TCC privacy permission prompts.
public final class SpotifyTrackIDCache: @unchecked Sendable {
    private struct Entry {
        let trackID: String
        let normalizedTitle: String
        let normalizedArtist: String
        let updatedAt: Date
    }

    private let lock = NSLock()
    private var entriesByKey: [String: String] = [:]
    private var insertionOrder: [String] = []
    private var latestEntry: Entry?
    private var observerToken: NSObjectProtocol?
    private var onTrackIDDiscoveredHandler: (@Sendable () -> Void)?

    public init(observeDistributedNotifications: Bool = true) {
        if observeDistributedNotifications {
            observerToken = DistributedNotificationCenter.default().addObserver(
                forName: NSNotification.Name("com.spotify.client.PlaybackStateChanged"),
                object: nil,
                queue: nil
            ) { [weak self] notification in
                self?.ingest(userInfo: notification.userInfo)
            }
        }
    }

    public func setOnTrackIDDiscovered(_ handler: (@Sendable () -> Void)?) {
        lock.lock()
        onTrackIDDiscoveredHandler = handler
        lock.unlock()
    }

    deinit {
        if let token = observerToken {
            DistributedNotificationCenter.default().removeObserver(token)
        }
    }

    /// Parses a `com.spotify.client.PlaybackStateChanged` `userInfo` dictionary.
    public func ingest(userInfo: [AnyHashable: Any]?, now: Date = Date()) {
        guard let userInfo,
              let rawURI = userInfo["Track ID"] as? String,
              let trackID = Self.extractTrackID(from: rawURI) else {
            return
        }
        let name = (userInfo["Name"] as? String) ?? ""
        let artist = (userInfo["Artist"] as? String) ?? ""
        record(trackID: trackID, title: name, artist: artist, now: now)
    }

    public func record(trackID: String, title: String, artist: String, now: Date = Date()) {
        let normTitle = Self.normalize(title)
        let normArtist = Self.normalize(artist)
        guard !trackID.isEmpty, !normTitle.isEmpty else { return }

        let key = "\(normTitle)|\(normArtist)"
        let handlerToCall: (@Sendable () -> Void)?
        lock.lock()
        let isNewOrChanged = entriesByKey[key] != trackID
        if entriesByKey[key] == nil {
            if insertionOrder.count >= 24, let oldest = insertionOrder.first {
                insertionOrder.removeFirst()
                entriesByKey.removeValue(forKey: oldest)
            }
            insertionOrder.append(key)
        }
        entriesByKey[key] = trackID
        latestEntry = Entry(
            trackID: trackID,
            normalizedTitle: normTitle,
            normalizedArtist: normArtist,
            updatedAt: now
        )
        handlerToCall = isNewOrChanged ? onTrackIDDiscoveredHandler : nil
        lock.unlock()

        handlerToCall?()
    }

    public func trackID(for track: NowPlayingTrack) -> String? {
        if let explicit = track.externalTrackID.flatMap(Self.extractTrackID) {
            return explicit
        }

        let normTitle = Self.normalize(track.title)
        let normArtist = Self.normalize(track.artist)
        guard !normTitle.isEmpty else { return nil }

        lock.lock()
        defer { lock.unlock() }

        if let exact = entriesByKey["\(normTitle)|\(normArtist)"] {
            return exact
        }
        // Fallback: if Spotify formatted multi-artist separators slightly differently between MediaRemote
        // and PlaybackStateChanged, accept the latest broadcast when title matches and artist overlaps.
        if let latest = latestEntry, latest.normalizedTitle == normTitle {
            if normArtist.isEmpty || latest.normalizedArtist.isEmpty ||
                latest.normalizedArtist.contains(normArtist) || normArtist.contains(latest.normalizedArtist) {
                return latest.trackID
            }
        }
        return nil
    }

    /// Extracts the 22-character base62 track ID from `"spotify:track:<id>"` or a raw 22-char base62 ID.
    /// Rejects podcasts (`spotify:episode:`) and local files (`spotify:local:`).
    public static func extractTrackID(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let candidate: String
        if trimmed.lowercased().hasPrefix("spotify:track:") {
            candidate = String(trimmed.dropFirst("spotify:track:".count))
        } else if trimmed.contains(":") {
            // Non-track Spotify URI (e.g. episode, local, ad)
            return nil
        } else {
            candidate = trimmed
        }

        guard candidate.count == 22,
              candidate.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
            return nil
        }
        return candidate
    }

    private static func normalize(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
