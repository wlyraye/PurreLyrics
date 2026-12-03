import Foundation

public struct NowPlayingTrack: Equatable, Hashable, Sendable {
    public let title: String
    public let artist: String
    public let album: String
    public let duration: TimeInterval?
    /// Optional catalog identifier reported by the music player (e.g. Apple Music iTunes Store adamID).
    public let externalTrackID: String?

    public init(
        title: String,
        artist: String = "",
        album: String = "",
        duration: TimeInterval? = nil,
        externalTrackID: String? = nil
    ) {
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        self.album = album.trimmingCharacters(in: .whitespacesAndNewlines)
        if let duration, duration > 0, duration.isFinite {
            self.duration = duration
        } else {
            self.duration = nil
        }
        let cleanedID = externalTrackID?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.externalTrackID = (cleanedID?.isEmpty == false) ? cleanedID : nil
    }

    public var cacheKey: String {
        let durBucket = duration.map { Int(($0).rounded()) } ?? 0
        let base = "\(title.lowercased())|\(artist.lowercased())|\(album.lowercased())|\(durBucket)"
        if let externalTrackID {
            return "\(base)|id:\(externalTrackID)"
        }
        return base
    }

    public var displaySummary: String {
        if artist.isEmpty {
            return title
        }
        return "\(title) — \(artist)"
    }

    /// Compares track identity while tolerating tiny duration jitter (< 1.5s) across NowPlaying updates.
    public func isSameTrack(as other: NowPlayingTrack) -> Bool {
        if let id1 = externalTrackID, let id2 = other.externalTrackID {
            return id1 == id2 && title == other.title && artist == other.artist
        }
        guard title == other.title, artist == other.artist, album == other.album else {
            return false
        }
        if let d1 = duration, let d2 = other.duration {
            return abs(d1 - d2) < 1.5
        }
        return true
    }
}

public struct PlaybackSnapshot: Equatable, Sendable {
    public let bundleIdentifier: String?
    public let pid: Int32
    public let active: Bool
    public let track: NowPlayingTrack?
    public let isPlaying: Bool
    public let playbackRate: Double
    public let anchorElapsed: TimeInterval
    public let anchorTimestamp: Date
    /// Optional authoritative set of watched bundle IDs currently reporting playing state from the bridge.
    public let playingBundleIdentifiers: Set<String>?

    public init(
        bundleIdentifier: String?,
        pid: Int32 = 0,
        active: Bool,
        track: NowPlayingTrack?,
        isPlaying: Bool,
        playbackRate: Double = 1.0,
        anchorElapsed: TimeInterval = 0,
        anchorTimestamp: Date = Date(),
        playingBundleIdentifiers: Set<String>? = nil
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.pid = pid
        self.active = active
        self.track = track
        self.isPlaying = isPlaying
        self.playbackRate = playbackRate.isFinite && playbackRate >= 0 ? playbackRate : (isPlaying ? 1.0 : 0.0)
        self.anchorElapsed = max(0, anchorElapsed.isFinite ? anchorElapsed : 0)
        self.anchorTimestamp = anchorTimestamp
        self.playingBundleIdentifiers = playingBundleIdentifiers
    }

    /// Extrapolates current playback position in seconds at `now`, applying user offset in milliseconds.
    public func elapsedTime(at now: Date = Date(), offsetMs: Int = 0) -> TimeInterval {
        let effectiveRate = isPlaying ? (playbackRate > 0 ? playbackRate : 1.0) : 0.0
        let delta = max(0, now.timeIntervalSince(anchorTimestamp)) * effectiveRate
        let raw = anchorElapsed + delta + (Double(offsetMs) / 1000.0)
        if let duration = track?.duration, duration > 0 {
            return min(max(0, raw), duration)
        }
        return max(0, raw)
    }
}

public struct LyricLine: Equatable, Sendable {
    public let startTime: TimeInterval
    public let endTime: TimeInterval?
    public let text: String

    public init(startTime: TimeInterval, endTime: TimeInterval? = nil, text: String) {
        self.startTime = max(0, startTime)
        self.endTime = endTime
        self.text = text
    }
}

public struct LyricsDocument: Equatable, Sendable {
    public let lines: [LyricLine]

    public init(lines: [LyricLine]) {
        self.lines = lines.sorted { $0.startTime < $1.startTime }
    }

    public var isEmpty: Bool {
        lines.isEmpty
    }

    /// Binary searches for the active line index at `elapsed` seconds (`lines[i].startTime <= elapsed`).
    public func activeLineIndex(at elapsed: TimeInterval) -> Int? {
        guard !lines.isEmpty else { return nil }
        if elapsed < lines[0].startTime {
            return nil
        }
        var low = 0
        var high = lines.count - 1
        var answer = 0
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].startTime <= elapsed {
                answer = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return answer
    }

    /// Computes the natural display duration of line `index` using explicit `endTime`, the next line's `startTime`, or track duration.
    public func lineDuration(forIndex index: Int, trackDuration: TimeInterval? = nil) -> TimeInterval {
        guard lines.indices.contains(index) else { return 3.0 }
        let start = lines[index].startTime
        let naturalEnd: TimeInterval
        if let explicitEnd = lines[index].endTime, explicitEnd > start {
            naturalEnd = explicitEnd
        } else if index + 1 < lines.count {
            naturalEnd = lines[index + 1].startTime
        } else if let trackDuration, trackDuration > start {
            naturalEnd = trackDuration
        } else {
            naturalEnd = start + 4.0
        }
        return max(0.4, naturalEnd - start)
    }
}

public enum MenuBarDisplayState: Equatable, Sendable {
    /// Standard-sized Purrely template icon in the menu bar (when idle, paused in collapse mode, or after all music apps quit).
    case icon
    /// Pure text lyric line in the menu bar (no icons, no buttons).
    case lyric(text: String, lineDuration: TimeInterval, isPaused: Bool)
}
