import Foundation

/// Behavioural tests for local-video import cancellation and ownership.
/// The Mac lane compiles and runs this; Windows only runs the structural gate.
@main
struct LocalVideoImportTests {
    struct Failure: Error { let message: String }

    static func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw Failure(message: message) }
    }

    static func makeSource(_ bytes: Int) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("local-video-source-\(UUID().uuidString).mp4")
        try Data(repeating: 0x5A, count: bytes).write(to: url)
        return url
    }

    static func importDirectories() -> [URL] {
        let manager = FileManager.default
        let entries = (try? manager.contentsOfDirectory(
            at: manager.temporaryDirectory,
            includingPropertiesForKeys: [.isDirectoryKey]
        )) ?? []
        return entries.filter { $0.lastPathComponent.hasPrefix("yolstream-import-") }
    }

    static func main() async throws {
        let manager = FileManager.default
        let byteCount = 3 << 20

        // The first claim of the process sweeps stale imports, and nothing else.
        let stale = manager.temporaryDirectory
            .appendingPathComponent("yolstream-import-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: stale, withIntermediateDirectories: false)
        let unrelated = manager.temporaryDirectory
            .appendingPathComponent("yolstream-not-an-import-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: unrelated, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: unrelated) }

        let source = try makeSource(byteCount)
        defer { try? manager.removeItem(at: source) }

        // 1. A successful copy claims and sweeps, then owns a stable file.
        let success = try await LocalVideoImport.copyOffMain(
            from: source, cancellation: LocalVideoImportCancellation())
        try check(!manager.fileExists(atPath: stale.path),
                  "the first claim must sweep stale import directories")
        try check(manager.fileExists(atPath: unrelated.path),
                  "the sweep must not touch unrelated temporary directories")
        try check(success.wasCopied && success.ownership != nil,
                  "a copied file carries an ownership token")
        try check(success.bytes == byteCount, "the copy preserves the byte count")
        try check(manager.fileExists(atPath: success.url.path), "the imported file exists")
        let directory = success.url.deletingLastPathComponent()

        // 2. A foreign token cannot release another owner's active import.
        LocalVideoImportStore.shared.release(token: UUID(), fileURL: success.url)
        try check(manager.fileExists(atPath: success.url.path),
                  "a foreign token must not release an active import")

        // 3. The owning token releases the directory.
        LocalVideoImport.remove(success)
        try check(!manager.fileExists(atPath: directory.path),
                  "release removes the owned directory")
        try check(importDirectories().isEmpty, "no import directory survives a release")

        // 4. Cancellation before the copy starts.
        let early = LocalVideoImportCancellation()
        early.cancel()
        var earlyCancelled = false
        do {
            _ = try await LocalVideoImport.copyOffMain(from: source, cancellation: early)
        } catch is CancellationError {
            earlyCancelled = true
        }
        try check(earlyCancelled, "cancellation before the copy is CancellationError")
        try check(importDirectories().isEmpty, "a pre-cancelled copy creates no directory")

        // 5. Cancellation between chunks removes the partial file.
        let midway = LocalVideoImportCancellation()
        var midwayCancelled = false
        do {
            _ = try await LocalVideoImport.copyOffMain(from: source, cancellation: midway) {
                midway.cancel()
            }
        } catch is CancellationError {
            midwayCancelled = true
        }
        try check(midwayCancelled, "cancellation during the copy is CancellationError")
        try check(importDirectories().isEmpty, "a cancelled copy removes its partial directory")

        // 6. A task cancelled before validation begins stays cancellation.
        let imported = LocalVideoImport.Imported(url: source, bytes: byteCount,
                                                 wasCopied: false, ownership: nil)
        let probeTask = Task { () throws -> LocalVideoProbe in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await LocalVideoValidation.inspect(imported)
        }
        var probeCancelled = false
        do {
            _ = try await probeTask.value
        } catch is CancellationError {
            probeCancelled = true
        } catch {
            throw Failure(message: "validation entry cancellation became \(error)")
        }
        try check(probeCancelled, "cancellation before validation begins must remain CancellationError")

        // 7. Receiver capability is three-state and stays diagnostic.
        try check(YolStreamPlaybackEligibility.capabilityDetail(true) == "supported",
                  "supported capability reads supported")
        try check(YolStreamPlaybackEligibility.capabilityDetail(false) == "not supported",
                  "unsupported capability reads not supported")
        try check(YolStreamPlaybackEligibility.capabilityDetail(nil) == "unknown",
                  "unknown capability is never reported as unsupported")
        let context = YolStreamPlaybackEligibility.NavigationContext(connected: true,
                                                                     supportsVideoPlayback: nil)
        let blocker = YolStreamPlaybackEligibility.navigationBlocker(for: .iptvChannel, context: context)
        try check(blocker.contains("no authorized") && blocker.contains("unknown"),
                  "the blocker separates authorization from unknown receiver capability")
    }
}
