import AVFoundation
import Foundation

struct IPTVChannel: Identifiable, Hashable, Codable, Sendable {
    let id: UUID
    let name: String
    let category: String
    let streamURL: URL
    let logoURL: URL?

    init(name: String, category: String, streamURL: URL, logoURL: URL? = nil) {
        id = UUID()
        self.name = name
        self.category = category
        self.streamURL = streamURL
        self.logoURL = logoURL
    }

    @MainActor func makePlayerItem() -> AVPlayerItem {
        AVPlayerItem(url: streamURL)
    }
}

struct IPTVPlaylist: Codable, Sendable {
    let channels: [IPTVChannel]
    let skippedEntries: Int

    struct Category: Identifiable {
        let name: String
        let channels: [IPTVChannel]

        var id: String { name }
    }

    func categories(matching search: String) -> [Category] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = channels.filter {
            query.isEmpty || $0.name.localizedStandardContains(query) || $0.category.localizedStandardContains(query)
        }
        return Dictionary(grouping: matching, by: \.category)
            .map { Category(name: $0.key, channels: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

enum PlaylistError: LocalizedError {
    case invalidURL
    case downloadFailed
    case serverStatus(Int)
    case readFailed
    case tooLarge
    case emptyPlaylist
    case localHLS

    var errorDescription: String? {
        switch self {
        case .invalidURL: "Enter a valid HTTPS playlist or HLS URL."
        case .downloadFailed: "Couldn’t download the playlist. Check your connection and verify the link is accessible."
        case .serverStatus(let code): "The playlist server returned HTTP \(code). Check the link and any required authorization."
        case .readFailed: "Couldn’t read the selected file. Try saving a local copy in Files."
        case .tooLarge: "The playlist exceeds the 5 MB import limit."
        case .emptyPlaylist: "No valid HTTP or HTTPS channel URLs were found in this M3U playlist."
        case .localHLS: "This file is an HLS manifest. Import its HTTPS URL so the player can reach its video segments."
        }
    }
}

enum PlaylistLoader {
    private static let maxBytes = 5 * 1024 * 1024

    static func local(_ url: URL) throws -> IPTVPlaylist {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let data: Data
        do {
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            data = try file.read(upToCount: maxBytes + 1) ?? Data()
        } catch {
            throw PlaylistError.readFailed
        }
        return try parse(data)
    }

    static func remote(_ input: String, session: URLSession = URLSession(configuration: .ephemeral)) async throws -> IPTVPlaylist {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = streamURL(value), url.scheme?.lowercased() == "https" else {
            throw PlaylistError.invalidURL
        }
        let http: HTTPURLResponse
        var data = Data()
        do {
            let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            let (bytes, response) = try await session.bytes(for: request, delegate: HTTPSRedirects())
            guard let received = response as? HTTPURLResponse, received.url?.scheme?.lowercased() == "https" else {
                throw PlaylistError.downloadFailed
            }
            http = received
            guard (200..<300).contains(http.statusCode) else { throw PlaylistError.serverStatus(http.statusCode) }
            for try await byte in bytes {
                guard data.count < maxBytes else { throw PlaylistError.tooLarge }
                data.append(byte)
            }
        } catch let error as PlaylistError {
            throw error
        } catch {
            throw PlaylistError.downloadFailed
        }
        return try parse(data, source: http.url)
    }

    static func parse(_ data: Data, source: URL? = nil) throws -> IPTVPlaylist {
        guard data.count <= maxBytes else { throw PlaylistError.tooLarge }
        let decoded = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""
        let lines = decoded.split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        }.filter { !$0.isEmpty }

        // HLS master and media manifests contain EXT-X tags. Pass the whole manifest to AVPlayer.
        if lines.first?.uppercased() == "#EXTM3U",
           lines.contains(where: { $0.uppercased().hasPrefix("#EXT-X-") }) {
            guard let source else { throw PlaylistError.localHLS }
            return IPTVPlaylist(
                channels: [IPTVChannel(name: "HLS Stream", category: "HLS", streamURL: source)],
                skippedEntries: 0
            )
        }

        let hasHeader = lines.first.map { $0.uppercased() == "#EXTM3U" || $0.uppercased().hasPrefix("#EXTM3U ") } ?? false
        var channels: [IPTVChannel] = []
        var name: String?
        var category: String?
        var logo: String?
        var hasPendingEntry = false
        var skipped = 0
        for line in lines {
            if line.uppercased().hasPrefix("#EXTINF:") {
                if hasPendingEntry { skipped += 1 }
                (name, category, logo) = metadata(String(line.dropFirst("#EXTINF:".count)))
                hasPendingEntry = true
            } else if line.uppercased().hasPrefix("#EXTGRP:") {
                category = String(line.dropFirst("#EXTGRP:".count)).trimmingCharacters(in: .whitespaces)
            } else if !line.hasPrefix("#") {
                let baseURL = hasHeader || hasPendingEntry ? source : nil
                if let url = streamURL(line, relativeTo: baseURL) {
                    channels.append(IPTVChannel(
                        name: name.flatMap { $0.isEmpty ? nil : $0 } ?? "Channel \(channels.count + 1)",
                        category: category.flatMap { $0.isEmpty ? nil : $0 } ?? "Uncategorized",
                        streamURL: url,
                        logoURL: logo.flatMap { streamURL($0, relativeTo: source) }
                            .flatMap { $0.scheme?.lowercased() == "https" ? $0 : nil }
                    ))
                } else {
                    skipped += 1
                }
                name = nil
                category = nil
                logo = nil
                hasPendingEntry = false
            }
        }
        if hasPendingEntry { skipped += 1 }
        guard !channels.isEmpty else { throw PlaylistError.emptyPlaylist }
        return IPTVPlaylist(channels: channels, skippedEntries: skipped)
    }

    private static func metadata(_ entry: String) -> (name: String?, category: String?, logo: String?) {
        var quoted = false
        let comma = entry.firstIndex { character in
            if character == "\"" { quoted.toggle() }
            return character == "," && !quoted
        }
        let attributes = comma.map { entry[..<$0] } ?? entry[...]
        let name = comma.map { entry[entry.index(after: $0)...].trimmingCharacters(in: .whitespaces) }
        let group = attributes.firstMatch(of: #/(?i)\bgroup-title\s*=\s*(?:"([^"]*)"|([^\s,"]+))/#)
        let category = (group?.output.1 ?? group?.output.2)?.trimmingCharacters(in: .whitespaces)
        let logo = attributes.firstMatch(of: #/(?i)\btvg-logo\s*=\s*(?:"([^"]*)"|([^\s,"]+))/#)
        return (name, category, (logo?.output.1 ?? logo?.output.2)?.trimmingCharacters(in: .whitespaces))
    }

    private static func streamURL(_ value: String, relativeTo base: URL? = nil) -> URL? {
        guard !value.isEmpty, value.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              let url = URL(string: value, relativeTo: base)?.absoluteURL,
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    private final class HTTPSRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(request.url?.scheme?.lowercased() == "https" ? request : nil)
        }
    }
}
