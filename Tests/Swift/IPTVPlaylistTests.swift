import AVFoundation
import Foundation

@main
struct IPTVPlaylistTests {
    @MainActor
    static func main() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "channels.m3u")
        let mixedPlaylist = "\u{FEFF}" + """
            #EXTM3U
            #EXTINF:-1 tvg-name="News, Morning" group-title="News, Local",Morning News, Live
            https://example.invalid/live/news.m3u8?test=synthetic
            #EXTINF:-1 group-title="Sports",Field Sports
            https://example.invalid/sports.m3u8
            #EXTINF:-1 group-title="Sports",Indoor Sports
            https://example.invalid/indoor.m3u8
            #EXTINF:-1 group-title="Bad",Missing URL
            #EXTINF:-1 group-title="Bad",Unsupported protocol
            rtsp://example.invalid/bad
            #EXTINF:-1,Community Extra
            #EXTGRP:Community
            https://example.invalid/community.m3u8
            #EXTINF:-1,Trailing incomplete entry
            """
        try Data(mixedPlaylist.replacingOccurrences(of: "\n", with: "\r\n").utf8).write(to: file)
        let local = try PlaylistLoader.local(file)
        try check(local.channels.count == 4 && local.skippedEntries == 3, "local import and malformed entries")
        try check(local.channels.first?.name == "Morning News, Live", "EXTINF handles quoted commas")
        try check(local.channels.first?.streamURL.query == "test=synthetic", "preserve stream query")
        try check(local.categories(matching: "").map(\.name) == ["Community", "News, Local", "Sports"], "category grouping")
        try check(local.categories(matching: " sports ").first?.channels.count == 2, "category search")
        try check(local.categories(matching: "morning").first?.channels.count == 1, "channel search")
        print("PASS local M3U import, channel extraction, grouping, search and malformed lines")

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PlaylistFixture.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let remote = try await PlaylistLoader.remote("https://example.invalid/list/channels.m3u8", session: session)
        try check(remote.channels.count == 2, "M3U8 extension can hold an IPTV list")
        try check(remote.channels.first?.streamURL.absoluteString == "https://example.invalid/list/streams/first.m3u8",
                  "relative channel URL resolves against response URL")
        print("PASS remote playlist request and parsing using a controlled HTTPS response")

        for name in ["master", "media"] {
            let url = "https://example.invalid/\(name).m3u8?test=synthetic"
            let playlist = try await PlaylistLoader.remote(url, session: session)
            try check(playlist.channels.count == 1, "direct HLS creates a single channel")
            guard let channel = playlist.channels.first else { throw Failure.check("missing HLS channel") }
            let item = channel.makePlayerItem()
            try check((item.asset as? AVURLAsset)?.url.absoluteString == url, "AVPlayerItem uses manifest URL")
        }
        print("PASS HLS master and media manifest detection and AVPlayerItem initialization")

        do {
            _ = try await PlaylistLoader.remote("https://example.invalid/missing.m3u", session: session)
            throw Failure.check("failed HTTP status accepted")
        } catch PlaylistError.serverStatus(404) {}
        do {
            _ = try await PlaylistLoader.remote("http://example.invalid/channels.m3u", session: session)
            throw Failure.check("insecure playlist URL accepted")
        } catch PlaylistError.invalidURL {}
        do {
            _ = try PlaylistLoader.parse(Data("<html>Not a playlist</html>".utf8))
            throw Failure.check("invalid playlist accepted")
        } catch PlaylistError.emptyPlaylist {}
        do {
            _ = try PlaylistLoader.parse(Data("#EXTM3U\n#EXT-X-TARGETDURATION:8\nchunk.ts".utf8))
            throw Failure.check("local HLS segments treated as channels")
        } catch PlaylistError.localHLS {}
        print("PASS invalid playlist, local HLS, non-HTTPS URL and HTTP error handling")
    }

    private static func check(_ condition: @autoclosure () -> Bool, _ description: String) throws {
        guard condition() else { throw Failure.check(description) }
    }

    private enum Failure: Error {
        case check(String)
    }
}

private final class PlaylistFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let statusCode: Int
        let body: String
        switch url.lastPathComponent {
        case "channels.m3u8":
            statusCode = 200
            body = """
                #EXTM3U
                #EXTINF:-1 group-title=News,First
                streams/first.m3u8
                #EXTINF:-1 group-title=News,Second
                https://example.invalid/second.m3u8
                """
        case "master.m3u8":
            statusCode = 200
            body = "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=450000\nmedia.m3u8"
        case "media.m3u8":
            statusCode = 200
            body = "#EXTM3U\n#EXT-X-TARGETDURATION:8\n#EXTINF:8,\nchunk.ts\n#EXT-X-ENDLIST"
        default:
            statusCode = 404
            body = ""
        }
        guard let response = HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: "HTTP/1.1", headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
