import Foundation

public enum LRCParser {
    private struct RawTimedEntry {
        let time: TimeInterval
        let text: String
    }

    private struct NetEaseJSONLine: Decodable {
        struct Segment: Decodable {
            let tx: String?
        }
        let t: Double?
        let c: [Segment]?
    }

    /// Parses standard `.lrc` text (including multi-tag lines and NetEase JSON lines) without stripping opening credit lines.
    public static func parse(_ rawLRC: String) -> LyricsDocument {
        guard !rawLRC.isEmpty else { return LyricsDocument(lines: []) }

        var offsetSeconds: TimeInterval = 0
        var rawEntries: [RawTimedEntry] = []

        for rawLine in rawLRC.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }

            // 1. Check NetEase JSON line format: {"t":0,"c":[{"tx":"作曲: "},{"tx":"Viima"}]}
            if trimmed.hasPrefix("{"), trimmed.hasSuffix("}"),
               let data = trimmed.data(using: .utf8),
               let jsonLine = try? JSONDecoder().decode(NetEaseJSONLine.self, from: data),
               let tMs = jsonLine.t {
                let text = (jsonLine.c ?? []).compactMap(\.tx).joined().trimmingCharacters(in: .whitespacesAndNewlines)
                rawEntries.append(RawTimedEntry(time: max(0, tMs / 1000.0), text: text))
                continue
            }

            // 2. Check [offset:...] metadata tag
            if trimmed.lowercased().hasPrefix("[offset:"), trimmed.hasSuffix("]") {
                let inner = trimmed.dropFirst(8).dropLast().trimmingCharacters(in: .whitespaces)
                if let ms = Double(inner), ms.isFinite {
                    offsetSeconds = ms / 1000.0
                }
                continue
            }

            // 3. Parse one or more leading [mm:ss.xxx] tags
            let (timestamps, lyricBody) = extractTimestamps(from: trimmed)
            guard !timestamps.isEmpty else { continue }
            let cleanedText = lyricBody.trimmingCharacters(in: .whitespacesAndNewlines)
            for ts in timestamps {
                rawEntries.append(RawTimedEntry(time: ts, text: cleanedText))
            }
        }

        guard !rawEntries.isEmpty else { return LyricsDocument(lines: []) }

        let adjusted = rawEntries
            .map { RawTimedEntry(time: max(0, $0.time - offsetSeconds), text: $0.text) }
            .sorted { $0.time < $1.time }

        // Fold blank timestamp markers into the preceding lyric line's `endTime` so instrumental gaps
        // cap marquee scroll durations naturally without displaying empty strings.
        var built: [LyricLine] = []
        built.reserveCapacity(adjusted.count)

        for entry in adjusted {
            if entry.text.isEmpty {
                if let last = built.last, last.endTime == nil, entry.time > last.startTime {
                    built[built.count - 1] = LyricLine(
                        startTime: last.startTime,
                        endTime: entry.time,
                        text: last.text
                    )
                }
            } else {
                built.append(LyricLine(startTime: entry.time, endTime: nil, text: entry.text))
            }
        }

        return LyricsDocument(lines: built)
    }

    private static func extractTimestamps(from line: String) -> ([TimeInterval], String) {
        var timestamps: [TimeInterval] = []
        var cursor = line.startIndex

        while cursor < line.endIndex, line[cursor] == "[" {
            guard let closeIdx = line[cursor...].firstIndex(of: "]") else {
                break
            }
            let tagContent = String(line[line.index(after: cursor)..<closeIdx])
            guard let seconds = parseTimestampTag(tagContent) else {
                break
            }
            timestamps.append(seconds)
            cursor = line.index(after: closeIdx)
        }

        let remainder = cursor < line.endIndex ? String(line[cursor...]) : ""
        return (timestamps, remainder)
    }

    private static func parseTimestampTag(_ tag: String) -> TimeInterval? {
        // Supports mm:ss, mm:ss.xx, mm:ss.xxx, mm:ss:xx
        let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3 else { return nil }
        guard let minutes = Double(parts[0]), minutes >= 0, minutes.isFinite else { return nil }

        if parts.count == 2 {
            let secParts = parts[1].split(separator: ".", omittingEmptySubsequences: false)
            guard let wholeSec = Double(secParts[0]), wholeSec >= 0, wholeSec.isFinite else { return nil }
            var fracSec = 0.0
            if secParts.count == 2 {
                let fracStr = String(secParts[1])
                guard !fracStr.isEmpty, fracStr.allSatisfy(\.isNumber), let fracVal = Double(fracStr) else {
                    return nil
                }
                fracSec = fracVal / pow(10.0, Double(fracStr.count))
            } else if secParts.count > 2 {
                return nil
            }
            return minutes * 60.0 + wholeSec + fracSec
        } else {
            guard let wholeSec = Double(parts[1]), wholeSec >= 0, wholeSec.isFinite else { return nil }
            let fracStr = String(parts[2])
            guard !fracStr.isEmpty, fracStr.allSatisfy(\.isNumber), let fracVal = Double(fracStr) else {
                return nil
            }
            let fracSec = fracVal / pow(10.0, Double(fracStr.count))
            return minutes * 60.0 + wholeSec + fracSec
        }
    }
}
