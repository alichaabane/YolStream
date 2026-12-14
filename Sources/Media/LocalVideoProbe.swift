import AVFoundation
import Foundation

/// The facts AVFoundation reports for a prepared local file. This distinguishes
/// a provider/copy problem from an unsupported container or codec.
struct LocalVideoProbe: Equatable, Sendable {
    let fileName: String
    let bytes: Int
    let duration: Double
    let videoTracks: Int
    let audioTracks: Int
    let isPlayable: Bool
    let wasCopied: Bool

    var summary: String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
        let length = duration.isFinite && duration > 0 ? clock(duration) : "unknown length"
        let storage = wasCopied ? "copied to app storage" : "bundled"
        return "\(fileName) · \(size) · \(length) · video \(videoTracks) · audio \(audioTracks) · \(storage)"
    }

    private func clock(_ seconds: Double) -> String {
        let value = Int(max(0, min(seconds, 359_999)))
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}

enum LocalVideoValidationError: LocalizedError {
    case notPlayable
    case noVideoTrack
    case unreadable(domain: String, code: Int)

    var errorDescription: String? {
        switch self {
        case .notPlayable:
            "AVFoundation cannot play this file. Its container or codec may be unsupported."
        case .noVideoTrack:
            "This file has no video track."
        case .unreadable(let domain, let code):
            "AVFoundation could not read this file (\(domain) \(code))."
        }
    }
}

enum LocalVideoValidation {
    static func inspect(_ imported: LocalVideoImport.Imported) async throws -> LocalVideoProbe {
        do {
            try Task.checkCancellation()
            let asset = AVURLAsset(url: imported.url,
                                   options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            let isPlayable = try await asset.load(.isPlayable)
            guard isPlayable else { throw LocalVideoValidationError.notPlayable }
            let duration = try await asset.load(.duration)
            let video = try await asset.loadTracks(withMediaType: .video)
            let audio = try await asset.loadTracks(withMediaType: .audio)
            guard !video.isEmpty else { throw LocalVideoValidationError.noVideoTrack }
            try Task.checkCancellation()
            return LocalVideoProbe(fileName: imported.url.lastPathComponent,
                                   bytes: imported.bytes,
                                   duration: duration.seconds,
                                   videoTracks: video.count,
                                   audioTracks: audio.count,
                                   isPlayable: isPlayable,
                                   wasCopied: imported.wasCopied)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as LocalVideoValidationError {
            throw error
        } catch {
            // A framework error raised while the task is being cancelled must not
            // become an unreadable-file failure. Genuine validation errors were
            // preserved above, so only map real NSError detail here.
            try Task.checkCancellation()
            let detail = error as NSError
            throw LocalVideoValidationError.unreadable(domain: detail.domain, code: detail.code)
        }
    }
}
