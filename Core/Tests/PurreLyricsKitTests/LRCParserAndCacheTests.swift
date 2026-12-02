import Foundation
import Testing
@testable import PurreLyricsKit

@Suite("LRCParser & LyricsLRUCache")
struct LRCParserAndCacheTests {
    @Test("Parses millisecond LRC and preserves opening credit lines without stripping")
    func parsesStandardAndCreditsWithoutStripping() {
        let sample = """
        [00:00.000] 作曲 : Viima/redwhite
        [00:00.258] 作词 : Viima/redwhite
        [00:01.550] I wish
        [00:03.131] You could find your own way
        [00:06.533]
        [00:10.000] 太累
        """

        let doc = LRCParser.parse(sample)
        #expect(doc.lines.count == 5)
        #expect(doc.lines[0].text == "作曲 : Viima/redwhite")
        #expect(abs(doc.lines[0].startTime - 0.0) < 0.001)
        #expect(doc.lines[1].text == "作词 : Viima/redwhite")
        #expect(doc.lines[2].text == "I wish")
        #expect(doc.lines[3].text == "You could find your own way")
        // Blank marker [00:06.533] caps preceding line's endTime cleanly
        #expect(doc.lines[3].endTime != nil)
        #expect(abs((doc.lines[3].endTime ?? 0) - 6.533) < 0.001)
        #expect(abs(doc.lineDuration(forIndex: 3) - (6.533 - 3.131)) < 0.001)
        #expect(doc.lines[4].text == "太累")
    }

    @Test("Expands multi-timestamp chorus lines and sorts chronologically")
    func parsesMultiTimestampAndNetEaseJSON() {
        let sample = """
        {"t":0,"c":[{"tx":"作曲: "},{"tx":"Purrely"}]}
        [00:15.20][01:15.20] Shared chorus line
        [00:40.00] Verse bridge
        """

        let doc = LRCParser.parse(sample)
        #expect(doc.lines.count == 4)
        #expect(doc.lines[0].text == "作曲: Purrely")
        #expect(doc.lines[1].text == "Shared chorus line")
        #expect(abs(doc.lines[1].startTime - 15.20) < 0.001)
        #expect(doc.lines[2].text == "Verse bridge")
        #expect(doc.lines[3].text == "Shared chorus line")
        #expect(abs(doc.lines[3].startTime - 75.20) < 0.001)
    }

    @Test("Binary search finds exact active lyric index across boundaries")
    func binarySearchActiveLine() {
        let doc = LyricsDocument(lines: [
            LyricLine(startTime: 2.0, text: "First"),
            LyricLine(startTime: 5.5, text: "Second"),
            LyricLine(startTime: 9.0, text: "Third"),
        ])

        #expect(doc.activeLineIndex(at: 0.5) == nil)
        #expect(doc.activeLineIndex(at: 2.0) == 0)
        #expect(doc.activeLineIndex(at: 5.49) == 0)
        #expect(doc.activeLineIndex(at: 5.5) == 1)
        #expect(doc.activeLineIndex(at: 99.0) == 2)
    }

    @Test("LRU cache evicts least recently accessed entries strictly in memory")
    func lruCacheEvictionOrder() async {
        let cache = LyricsLRUCache(capacity: 2)
        let sampleDoc = LyricsDocument(lines: [LyricLine(startTime: 0, text: "Hello")])

        await cache.set("k1", entry: .available(sampleDoc))
        await cache.set("k2", entry: .noLyrics)
        // Touch k1 so k2 becomes the oldest
        #expect(await cache.get("k1") == .available(sampleDoc))

        await cache.set("k3", entry: .noLyrics)
        #expect(await cache.count == 2)
        #expect(await cache.get("k2") == nil)
        #expect(await cache.get("k1") == .available(sampleDoc))
        #expect(await cache.get("k3") == .noLyrics)
    }
}
