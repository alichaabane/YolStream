import Dispatch
import Foundation

/// Copies a document-picker video into app-owned storage before playback.
///
/// AVPlayer and the media services process are not guaranteed to inherit the
/// app's security-scoped access to a provider URL. A copied sandbox file removes
/// that dependency and gives AVFoundation a stable URL for the item lifetime.
enum LocalVideoImport {
    struct Imported: Equatable, Sendable {
        let url: URL
        let bytes: Int
        let wasCopied: Bool
        /// Identifies the import that owns `url`. A copy must carry this token to
        /// release its directory, so one session cannot delete another's file.
        let ownership: UUID?
    }

    enum ImportFailure: LocalizedError {
        case notAFile
        case emptyFile
        case destinationUnavailable
        case copyFailed(coordinated: String, fallback: String)

        var errorDescription: String? {
            switch self {
            case .notAFile: "The selection is not a local file."
            case .emptyFile: "The selected video is empty."
            case .destinationUnavailable: "The imported copy could not be created in temporary storage."
            case .copyFailed(let coordinated, let fallback):
                "The selected video could not be copied. Coordinated read: \(coordinated). Direct copy: \(fallback)."
            }
        }
    }

    /// Blocking provider reads run here, off the main actor and off the
    /// cooperative executor, so a slow copy cannot starve Swift concurrency.
    private static let importQueue = DispatchQueue(
        label: "org.yolstream.local-video-import",
        qos: .userInitiated,
        attributes: .concurrent
    )

    static func inspect(_ url: URL) throws -> Imported {
        guard url.isFileURL else { throw ImportFailure.notAFile }
        let bytes = try byteCount(of: url)
        guard bytes > 0 else { throw ImportFailure.emptyFile }
        return Imported(url: url, bytes: bytes, wasCopied: false, ownership: nil)
    }

    /// Runs the blocking copy on a dedicated queue and returns its result.
    static func copyOffMain(from source: URL,
                            cancellation: LocalVideoImportCancellation,
                            onChunk: (@Sendable () -> Void)? = nil) async throws -> Imported {
        try await withCheckedThrowingContinuation { continuation in
            importQueue.async {
                do {
                    continuation.resume(returning: try copy(from: source, cancellation: cancellation, onChunk: onChunk))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    static func copy(from source: URL,
                     cancellation: LocalVideoImportCancellation,
                     onChunk: (@Sendable () -> Void)? = nil) throws -> Imported {
        guard source.isFileURL else { throw ImportFailure.notAFile }
        try cancellation.check()

        let hasSecurityScope = source.startAccessingSecurityScopedResource()
        defer { if hasSecurityScope { source.stopAccessingSecurityScopedResource() } }

        let claim = try LocalVideoImportStore.shared.claimDirectory()
        let destination = claim.url.appendingPathComponent(fileName(for: source))
        do {
            do {
                try coordinatedCopy(from: source, to: destination, cancellation: cancellation, onChunk: onChunk)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                let coordinatedFailure = describe(error)
                // A few providers expose a readable URL but reject coordination.
                // A direct copy is still safer than handing the provider URL to AVPlayer.
                try? FileManager.default.removeItem(at: destination)
                try cancellation.check()
                do {
                    try streamCopy(from: source, to: destination, cancellation: cancellation, onChunk: onChunk)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    throw ImportFailure.copyFailed(coordinated: coordinatedFailure,
                                                   fallback: describe(error))
                }
            }
            try cancellation.check()
            let bytes = try byteCount(of: destination)
            guard bytes > 0 else { throw ImportFailure.emptyFile }
            #if os(iOS)
            // Keep the imported copy readable to media services after the device locks.
            let protection: [FileAttributeKey: Any] = [
                .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
            ]
            try? FileManager.default.setAttributes(protection, ofItemAtPath: destination.path)
            #endif
            return Imported(url: destination, bytes: bytes, wasCopied: true, ownership: claim.token)
        } catch {
            LocalVideoImportStore.shared.release(token: claim.token, fileURL: destination)
            throw error
        }
    }

    private static func describe(_ error: Error) -> String {
        let detail = error as NSError
        return "\(detail.domain) \(detail.code)"
    }

    /// Removes a copy only when this process owns it and the token matches.
    static func remove(_ imported: Imported) {
        guard let ownership = imported.ownership else { return }
        LocalVideoImportStore.shared.release(token: ownership, fileURL: imported.url)
    }

    private static func coordinatedCopy(from source: URL, to destination: URL,
                                        cancellation: LocalVideoImportCancellation,
                                        onChunk: (@Sendable () -> Void)?) throws {
        var coordinationError: NSError?
        var copyError: Error?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(readingItemAt: source, options: [], error: &coordinationError) { readableURL in
            do { try streamCopy(from: readableURL, to: destination, cancellation: cancellation, onChunk: onChunk) }
            catch { copyError = error }
        }
        if let copyError { throw copyError }
        if let coordinationError { throw coordinationError }
    }

    /// Chunked copy so cancellation is honoured between every read and write.
    /// `NSFileCoordinator.cancel()` can cancel a queued coordination request
    /// before its accessor starts, but it does not interrupt an accessor that is
    /// already performing a blocking provider read or write. These chunk checks
    /// are therefore the only interruption point once copying has begun.
    private static func streamCopy(from source: URL, to destination: URL,
                                   cancellation: LocalVideoImportCancellation,
                                   onChunk: (@Sendable () -> Void)?) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw ImportFailure.destinationUnavailable
        }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }

        let chunkSize = 1 << 20
        while true {
            try cancellation.check()
            let chunk = try input.read(upToCount: chunkSize) ?? Data()
            if chunk.isEmpty { break }
            try cancellation.check()
            try output.write(contentsOf: chunk)
            onChunk?()
        }
    }

    private static func byteCount(of url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.size] as? NSNumber)?.intValue ?? 0
    }

    private static func fileName(for source: URL) -> String {
        let name = source.lastPathComponent
        return name.isEmpty ? "local-video.mp4" : String(name.prefix(160))
    }
}

/// Cooperative cancellation for one import operation. It is deliberately not
/// tied to a specific Task, so a queue-based copy can observe it as well.
final class LocalVideoImportCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        cancelled = true
    }

    func check() throws {
        if isCancelled { throw CancellationError() }
    }
}

/// Process-wide ownership of imported local-video directories.
///
/// A directory is created and registered under one lock, and the stale sweep
/// runs exactly once, before this process has created any import directory.
/// That ordering is what makes the sweep safe: there can be no live, unregistered
/// directory for it to delete. Release requires the token that created it, so no
/// session can delete another session's active import.
final class LocalVideoImportStore: @unchecked Sendable {
    static let shared = LocalVideoImportStore()

    private static let prefix = "yolstream-import-"
    private let lock = NSLock()
    private var directories: [UUID: URL] = [:]
    private var swept = false

    func claimDirectory() throws -> (url: URL, token: UUID) {
        lock.lock()
        defer { lock.unlock() }
        sweepIfNeededLocked()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(Self.prefix + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        let token = UUID()
        directories[token] = url.standardizedFileURL
        return (url, token)
    }

    func release(token: UUID, fileURL: URL) {
        lock.lock()
        defer { lock.unlock() }
        guard let directory = directories[token] else { return }
        guard fileURL.deletingLastPathComponent().standardizedFileURL == directory,
              isOwnedDirectory(directory) else { return }
        directories[token] = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private func sweepIfNeededLocked() {
        guard !swept else { return }
        swept = true
        let fileManager = FileManager.default
        guard let entries = try? fileManager.contentsOfDirectory(
            at: fileManager.temporaryDirectory,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let active = Set(directories.values.map(\.path))
        for entry in entries where isOwnedDirectory(entry) && !active.contains(entry.standardizedFileURL.path) {
            try? fileManager.removeItem(at: entry)
        }
    }

    private func isOwnedDirectory(_ url: URL) -> Bool {
        let standardized = url.standardizedFileURL
        guard standardized.deletingLastPathComponent()
            == FileManager.default.temporaryDirectory.standardizedFileURL else { return false }
        let name = standardized.lastPathComponent
        guard name.hasPrefix(Self.prefix),
              UUID(uuidString: String(name.dropFirst(Self.prefix.count))) != nil else { return false }
        guard let values = try? standardized.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else {
            return false
        }
        return values.isDirectory == true && values.isSymbolicLink != true
    }
}
