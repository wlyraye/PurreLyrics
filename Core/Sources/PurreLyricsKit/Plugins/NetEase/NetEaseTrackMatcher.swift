import Foundation

public struct NetEaseCandidateSong: Equatable, Sendable {
    public let id: Int64
    public let name: String
    public let artists: [String]
    public let album: String
    public let durationMs: Int?

    public init(id: Int64, name: String, artists: [String], album: String = "", durationMs: Int? = nil) {
        self.id = id
        self.name = name
        self.artists = artists
        self.album = album
        self.durationMs = durationMs
    }
}

public enum NetEaseTrackMatcher {
    private static let variantKeywords = ["live", "伴奏", "instrumental", "inst.", "karaoke", "remix", "acoustic", "demo"]

    /// Selects the highest-confidence NetEase song matching `track`, or `nil` if no candidate passes threshold.
    public static func bestMatch(for track: NowPlayingTrack, in candidates: [NetEaseCandidateSong]) -> NetEaseCandidateSong? {
        guard !track.title.isEmpty, !candidates.isEmpty else { return nil }

        var bestSong: NetEaseCandidateSong?
        var bestScore = Int.min

        for candidate in candidates {
            let score = scoreCandidate(candidate, against: track)
            if score > bestScore {
                bestScore = score
                bestSong = candidate
            }
        }

        guard bestScore >= 45 else { return nil }
        return bestSong
    }

    public static func scoreCandidate(_ candidate: NetEaseCandidateSong, against track: NowPlayingTrack) -> Int {
        var score = 0

        let targetTitleRaw = track.title.lowercased()
        let candTitleRaw = candidate.name.lowercased()
        let targetTitleNorm = normalize(track.title)
        let candTitleNorm = normalize(candidate.name)

        // 1. Title similarity
        if targetTitleRaw == candTitleRaw {
            score += 55
        } else if !targetTitleNorm.isEmpty, targetTitleNorm == candTitleNorm {
            score += 46
        } else if !targetTitleNorm.isEmpty, !candTitleNorm.isEmpty,
                  candTitleNorm.contains(targetTitleNorm) || targetTitleNorm.contains(candTitleNorm) {
            score += 26
        } else {
            return -100
        }

        // Penalize mismatched edition tags (e.g. Live vs Studio, Instrumental vs Vocal)
        for kw in variantKeywords {
            let targetHas = targetTitleRaw.contains(kw)
            let candHas = candTitleRaw.contains(kw)
            if targetHas != candHas {
                score -= 35
            }
        }

        // 2. Artist overlap
        if !track.artist.isEmpty {
            let targetArtistNorm = normalize(track.artist)
            let matchedArtist = candidate.artists.contains { candArtist in
                let cNorm = normalize(candArtist)
                guard !cNorm.isEmpty else { return false }
                return targetArtistNorm.contains(cNorm) || cNorm.contains(targetArtistNorm)
            }
            if matchedArtist {
                score += 28
            } else if !candidate.artists.isEmpty {
                score -= 15
            }
        }

        // 3. Album match
        if !track.album.isEmpty, !candidate.album.isEmpty {
            let targetAlbumNorm = normalize(track.album)
            let candAlbumNorm = normalize(candidate.album)
            if !targetAlbumNorm.isEmpty, targetAlbumNorm == candAlbumNorm {
                score += 15
            }
        }

        // 4. Duration proximity
        if let targetSeconds = track.duration, targetSeconds > 0,
           let candMs = candidate.durationMs, candMs > 0 {
            let candSeconds = Double(candMs) / 1000.0
            let delta = abs(targetSeconds - candSeconds)
            if delta <= 1.5 {
                score += 35
            } else if delta <= 3.0 {
                score += 22
            } else if delta <= 6.0 {
                score += 5
            } else if delta > 12.0 {
                score -= 45
            }
        }

        return score
    }

    private static func normalize(_ input: String) -> String {
        var result = ""
        result.reserveCapacity(input.count)
        for scalar in input.lowercased().unicodeScalars {
            if CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar) {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }
}
