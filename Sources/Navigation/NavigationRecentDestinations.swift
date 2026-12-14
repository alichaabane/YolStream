import Foundation

struct RecentNavigationDestination: Codable, Equatable, Sendable {
    let name: String
    let subtitle: String
    let latitude: Double
    let longitude: Double
    let lastStarted: Date

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        name.count <= 256 && subtitle.count <= 512 && latitude.isFinite && longitude.isFinite &&
        abs(latitude) <= 90 && abs(longitude) <= 180 && lastStarted.timeIntervalSince1970.isFinite
    }

    // Coordinate identity also deduplicates differently named results for the same place.
    var key: String { "\(Int((latitude * 100_000).rounded())),\(Int((longitude * 100_000).rounded()))" }
}

/// Local destination history only. No route geometry, location trail or network logging.
@MainActor
final class NavigationRecentDestinations {
    static let shared = NavigationRecentDestinations(fileURL:
        (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ??
         URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support"))
        .appendingPathComponent("YolStream/recent-destinations.json"))
    private struct Archive: Codable { let version: Int; let destinations: [RecentNavigationDestination] }
    private let fileURL: URL
    private var writable = true
    private(set) var destinations: [RecentNavigationDestination] = []
    private(set) var errorMessage: String?

    init(fileURL: URL) {
        self.fileURL = fileURL
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            guard data.count <= 65_536 else { throw HistoryError.invalidArchive }
            let archive = try JSONDecoder().decode(Archive.self, from: data)
            guard archive.version == 1, archive.destinations.allSatisfy(\.isValid) else { throw HistoryError.invalidArchive }
            destinations = Self.unique(archive.destinations.sorted { $0.lastStarted > $1.lastStarted })
        } catch {
            writable = false // Do not silently overwrite unreadable user history.
            errorMessage = "Saved history could not be read. Clear History to reset it."
        }
    }

    func record(_ destination: RecentNavigationDestination) {
        guard destination.isValid else { return }
        destinations = Self.unique([destination] + destinations)
        guard writable else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(Archive(version: 1, destinations: destinations))
            try data.write(to: fileURL, options: .atomic)
            errorMessage = nil
        } catch { errorMessage = "Recent destinations are available for this session but could not be saved." }
    }

    @discardableResult func clear() -> Bool {
        do {
            if FileManager.default.fileExists(atPath: fileURL.path) { try FileManager.default.removeItem(at: fileURL) }
            destinations = []; errorMessage = nil; writable = true
            return true
        } catch {
            errorMessage = "History could not be cleared. Try again."
            return false
        }
    }

    private static func unique(_ values: [RecentNavigationDestination]) -> [RecentNavigationDestination] {
        var seen = Set<String>()
        return Array(values.filter { seen.insert($0.key).inserted }.prefix(10))
    }
    private enum HistoryError: Error { case invalidArchive }
}
