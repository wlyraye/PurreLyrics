import Foundation

/// Parses Spotify's official `color-lyrics/v2/track/{id}?format=json` synced lyrics payload
/// into a `LyricsDocument`. Opening credit lines are preserved verbatim without stripping.
public enum SpotifyLyricsParser {
    private struct WireEnvelope: Decodable {
        let lyrics: WireLyrics?
    }

    private struct WireLyrics: Decodable {
        let syncType: String?
        let lines: [WireLine]?
    }

    private struct WireLine: Decodable {
        let startTimeMs: String?
        let words: String?
        let endTimeMs: String?
    }

    public static func parse(_ data: Data) -> LyricsDocument {
        guard !data.isEmpty,
              let envelope = try? JSONDecoder().decode(WireEnvelope.self, from: data),
              let payload = envelope.lyrics else {
            return LyricsDocument(lines: [])
        }

        // Only use time-synced lyrics (`LINE_SYNCED` or `SYLLABLE_SYNCED`); unsynced lines all have startTimeMs == "0".
        let syncType = (payload.syncType ?? "").uppercased()
        guard syncType == "LINE_SYNCED" || syncType == "SYLLABLE_SYNCED" else {
            return LyricsDocument(lines: [])
        }

        guard let rawLines = payload.lines, !rawLines.isEmpty else {
            return LyricsDocument(lines: [])
        }

        struct RawEntry {
            let startTime: TimeInterval
            let endTime: TimeInterval?
            let text: String
        }

        var entries: [RawEntry] = []
        entries.reserveCapacity(rawLines.count)

        for item in rawLines {
            guard let startStr = item.startTimeMs,
                  let startMs = Double(startStr),
                  startMs.isFinite, startMs >= 0 else {
                continue
            }
            let startSec = startMs / 1000.0
            let explicitEnd: TimeInterval?
            if let endStr = item.endTimeMs,
               let endMs = Double(endStr),
               endMs.isFinite, endMs > startMs {
                explicitEnd = endMs / 1000.0
            } else {
                explicitEnd = nil
            }
            let text = (item.words ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            entries.append(RawEntry(startTime: startSec, endTime: explicitEnd, text: text))
        }

        guard !entries.isEmpty else { return LyricsDocument(lines: []) }
        entries.sort { $0.startTime < $1.startTime }

        // Fold empty timestamp markers into the preceding line's `endTime` so instrumental gaps
        // cap marquee scroll durations naturally without displaying blank text.
        var built: [LyricLine] = []
        built.reserveCapacity(entries.count)

        for entry in entries {
            if entry.text.isEmpty {
                if let last = built.last, last.endTime == nil, entry.startTime > last.startTime {
                    built[built.count - 1] = LyricLine(
                        startTime: last.startTime,
                        endTime: entry.startTime,
                        text: last.text
                    )
                }
            } else {
                built.append(LyricLine(startTime: entry.startTime, endTime: entry.endTime, text: entry.text))
            }
        }

        return LyricsDocument(lines: built)
    }
}
