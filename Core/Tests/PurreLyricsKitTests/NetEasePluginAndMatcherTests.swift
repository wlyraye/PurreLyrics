import Foundation
import Testing
@testable import PurreLyricsKit

@Suite("NetEaseTrackMatcher & Plugin")
struct NetEasePluginAndMatcherTests {
    @Test("Selects studio version over Live and Instrumental by duration and edition tags")
    func prefersStudioOverLiveAndInstrumental() {
        let track = NowPlayingTrack(title: "晴天", artist: "周杰伦", album: "叶惠美", duration: 269.0)
        let candidates = [
            NetEaseCandidateSong(id: 101, name: "晴天 (Live)", artists: ["周杰伦"], album: "地表最强", durationMs: 312_000),
            NetEaseCandidateSong(id: 102, name: "晴天 (伴奏)", artists: ["周杰伦"], album: "叶惠美", durationMs: 269_000),
            NetEaseCandidateSong(id: 103, name: "晴天", artists: ["周杰伦"], album: "叶惠美", durationMs: 269_400),
        ]

        let best = NetEaseTrackMatcher.bestMatch(for: track, in: candidates)
        #expect(best?.id == 103)
    }

    @Test("Rejects unrelated candidates below confidence threshold")
    func rejectsUnrelatedCandidates() {
        let track = NowPlayingTrack(title: "Completely Unique Song", artist: "Artist A", duration: 180.0)
        let candidates = [
            NetEaseCandidateSong(id: 999, name: "Different Title", artists: ["Artist B"], durationMs: 180_000),
        ]

        #expect(NetEaseTrackMatcher.bestMatch(for: track, in: candidates) == nil)
    }

    @Test("NetEaseMusicPlugin resolves official LRC via injected HTTP transport")
    func pluginResolvesOfficialLyrics() async throws {
        let mockHTTP = MockHTTPClient { request in
            let urlStr = request.url?.absoluteString ?? ""
            if urlStr.contains("/api/cloudsearch/pc") {
                let json = """
                {"code":200,"result":{"songs":[{"id":3357982528,"name":"示弱","ar":[{"name":"Viima"}],"al":{"name":"示弱"},"dt":120111}]}}
                """
                return Data(json.utf8)
            } else {
                let json = """
                {"code":200,"lrc":{"lyric":"[00:01.550] I wish\\n[00:03.131] You could find your own way"}}
                """
                return Data(json.utf8)
            }
        }

        let plugin = NetEaseMusicPlugin(http: mockHTTP)
        let track = NowPlayingTrack(title: "示弱", artist: "Viima", album: "示弱", duration: 120.1)
        let doc = try await plugin.resolveLyrics(for: track)

        #expect(doc?.lines.count == 2)
        #expect(doc?.lines.first?.text == "I wish")
    }
}

private struct MockHTTPClient: HTTPDataFetching {
    let responder: @Sendable (URLRequest) throws -> Data

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let body = try responder(request)
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://music.163.com")!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        )!
        return (body, response)
    }
}
