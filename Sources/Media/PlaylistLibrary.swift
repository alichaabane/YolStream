import Foundation
import Observation

struct SavedPlaylist: Identifiable, Codable {
    let id: UUID
    let name: String
    let playlist: IPTVPlaylist
    var lastOpened: Date
}

@MainActor
@Observable
final class PlaylistLibrary {
    private struct LibraryData: Codable {
        var playlists: [SavedPlaylist] = []
        var favoriteIDs: Set<UUID> = []
    }

    private var data = LibraryData()
    private var canWrite = true
    private(set) var errorMessage: String?

    init() {
        do {
            let file = try Self.libraryFile()
            guard FileManager.default.fileExists(atPath: file.path) else { return }
            data = try JSONDecoder().decode(LibraryData.self, from: Data(contentsOf: file))
        } catch {
            canWrite = false
            errorMessage = "The saved library couldn’t be opened. Its file has been kept."
        }
    }

    var playlists: [SavedPlaylist] { data.playlists }
    var recent: [SavedPlaylist] { data.playlists.sorted { $0.lastOpened > $1.lastOpened } }
    var favorites: [IPTVChannel] {
        data.playlists.flatMap { $0.playlist.channels.filter { data.favoriteIDs.contains($0.id) } }
    }

    func isFavorite(_ channel: IPTVChannel) -> Bool { data.favoriteIDs.contains(channel.id) }

    func add(_ playlist: IPTVPlaylist, name: String) -> Bool {
        var updated = data
        updated.playlists.insert(SavedPlaylist(id: UUID(), name: name, playlist: playlist, lastOpened: .now), at: 0)
        return save(updated)
    }

    func markOpened(_ id: UUID) {
        guard let index = data.playlists.firstIndex(where: { $0.id == id }) else { return }
        var updated = data
        updated.playlists[index].lastOpened = .now
        _ = save(updated)
    }

    func toggleFavorite(_ channel: IPTVChannel) {
        var updated = data
        if updated.favoriteIDs.remove(channel.id) == nil {
            updated.favoriteIDs.insert(channel.id)
        }
        _ = save(updated)
    }

    private func save(_ updated: LibraryData) -> Bool {
        guard canWrite else { return false }
        do {
            var file = try Self.libraryFile()
            try JSONEncoder().encode(updated).write(to: file, options: [.atomic, .completeFileProtection])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? file.setResourceValues(values)
            data = updated
            errorMessage = nil
            return true
        } catch {
            errorMessage = "The library couldn’t be saved. Try again while your iPhone is unlocked."
            return false
        }
    }

    private static func libraryFile() throws -> URL {
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        return root.appending(path: "CarStreamLibrary.json")
    }
}
