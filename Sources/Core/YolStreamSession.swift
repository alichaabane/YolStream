import AVFoundation
import Foundation
import Observation

/// Coordinates the existing navigation, browser, playlist and player owners.
@MainActor
@Observable
final class YolStreamSession {
    static let shared = YolStreamSession()
    let navigation = NavigationModel.shared
    let playback = IPTVPlaybackSession(allowsExternalPlayback: false, publishesNowPlaying: true)
    let library = PlaylistLibrary()
    private(set) var source: YolStreamMediaSource?
    private(set) var queue: [IPTVChannel] = []
    private(set) var index = 0
    private(set) var message: String?
    private(set) var isPreparingLocalVideo = false
    private(set) var localImportDiagnostic: String?
    private(set) var localVideoProbe: LocalVideoProbe?
    private(set) var recentChannelIDs: [UUID]
    var sizing = VideoDisplayMode.fit
    private(set) var quarterTurns = 0
    @ObservationIgnored private var importedFile: LocalVideoImport.Imported?
    @ObservationIgnored private var localImportTask: Task<Void, Never>?
    @ObservationIgnored private var localImportID = UUID()
    @ObservationIgnored private let defaults: UserDefaults
    private static let recentsKey = "YolStreamRecentChannelIDs.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        recentChannelIDs = (defaults.stringArray(forKey: Self.recentsKey) ?? []).compactMap(UUID.init(uuidString:))
        playback.phoneOnly = true
    }

    var selected: IPTVChannel? { queue.indices.contains(index) ? queue[index] : nil }
    var playbackSourceType: String? {
        guard let url = selected?.streamURL else { return nil }
        return url.isFileURL ? "Local file" : "Network media"
    }
    var localVideoDiagnosticReport: String {
        var lines = [
            "Source: \(source?.rawValue ?? "none")",
            "Type: \(playbackSourceType ?? "unknown")",
            "Status: \(playback.status)",
            "Time: \(String(format: "%.2f", playback.player.currentTime().seconds)) s",
            "Item status: \(playback.item?.status.rawValue ?? -1)",
            "Time control: \(playback.playbackState.rawValue)"
        ]
        if let localVideoProbe { lines.append("Probe: \(localVideoProbe.summary)") }
        if let localImportDiagnostic { lines.append("Import: \(localImportDiagnostic)") }
        if let diagnostic = playback.playbackDiagnostic { lines.append("AVFoundation: \(diagnostic)") }
        if let error = playback.playbackError { lines.append("Error: \(error)") }
        return lines.joined(separator: "\n")
    }
    var destination: String {
        switch source {
        case .browser: selected == nil ? "iPhone browser" : playback.item == nil ? "None" : "iPhone player"
        case .iptv, .localVideo: playback.item == nil ? "None" : "iPhone player"
        case nil: "None"
        }
    }
    var recentChannels: [IPTVChannel] {
        var channels: [UUID: IPTVChannel] = [:]
        for entry in library.playlists {
            for channel in entry.playlist.channels { channels[channel.id] = channel }
        }
        return recentChannelIDs.compactMap { channels[$0] }
    }

    @discardableResult
    func activate(_ next: YolStreamMediaSource) -> Bool {
        message = nil
        if source != next {
            endSource()
            source = next
        }
        return true
    }

    @discardableResult
    func selectChannel(_ channel: IPTVChannel, queue: [IPTVChannel]) -> Bool {
        guard activate(.iptv) else { return false }
        self.queue = queue.contains(where: { $0.id == channel.id }) ? queue : [channel]
        index = self.queue.firstIndex(where: { $0.id == channel.id }) ?? 0
        playSelection()
        return true
    }

    func activateBrowserPage() -> Bool {
        guard activate(.browser) else { return false }
        if selected != nil {
            clearPlayer()
        }
        return true
    }

    func openVideo(_ url: URL, name: String, source: YolStreamMediaSource = .localVideo) {
        guard activate(source) else { return }
        if source == .browser { YolStreamBrowserScene.shared.feature.browserDidDisappear() }
        clearPlayer()
        if source == .localVideo, url.isFileURL {
            prepareLocalVideo(url, name: name)
            return
        }
        configureVideo(url, name: name, source: source)
    }

    private func prepareLocalVideo(_ url: URL, name: String) {
        localImportTask?.cancel()
        isPreparingLocalVideo = true
        localImportDiagnostic = nil
        localVideoProbe = nil
        let importID = UUID()
        localImportID = importID
        let cancellation = LocalVideoImportCancellation()
        localImportTask = Task { @MainActor [weak self] in
            var imported: LocalVideoImport.Imported?
            var keepImported = false
            defer {
                if !keepImported, let imported { LocalVideoImport.remove(imported) }
            }
            do {
                imported = try await withTaskCancellationHandler {
                    try await LocalVideoImport.copyOffMain(from: url, cancellation: cancellation)
                } onCancel: {
                    cancellation.cancel()
                }
                try Task.checkCancellation()
                guard let self, let imported, self.localImportID == importID,
                      self.source == .localVideo else { return }
                let probe = try await LocalVideoValidation.inspect(imported)
                try Task.checkCancellation()
                guard self.localImportID == importID,
                      self.source == .localVideo else { return }
                self.localImportTask = nil
                self.isPreparingLocalVideo = false
                self.localVideoProbe = probe
                if imported.wasCopied { self.importedFile = imported }
                keepImported = true
                self.configureVideo(imported.url, name: name, source: .localVideo)
            } catch is CancellationError {
                guard let self, self.localImportID == importID else { return }
                self.localImportTask = nil
                self.isPreparingLocalVideo = false
            } catch {
                guard let self, self.localImportID == importID else { return }
                self.localImportTask = nil
                self.isPreparingLocalVideo = false
                let detail = error as NSError
                self.localImportDiagnostic = "\(detail.domain) \(detail.code)"
                switch error {
                case let failure as LocalVideoValidationError:
                    self.message = failure.localizedDescription
                case let failure as LocalVideoImport.ImportFailure:
                    self.message = failure.localizedDescription
                default:
                    self.message = "The selected video could not be prepared. Re-select it from Files."
                }
            }
        }
    }

    private func configureVideo(_ url: URL, name: String, source: YolStreamMediaSource) {
        queue = [IPTVChannel(name: name, category: source.rawValue, streamURL: url)]
        index = 0
        playSelection()
    }

    func advance(_ offset: Int) {
        guard source == .iptv, queue.indices.contains(index + offset) else { return }
        index += offset
        playSelection()
    }

    func togglePlayback() {
        guard selected != nil else { return }
        message = nil
        if playback.playbackState == .playing || playback.waiting || playback.recoveryMessage != nil {
            playback.pause()
        } else {
            playback.play()
        }
    }

    func seek(to seconds: Double) {
        let duration = playback.item?.duration.seconds ?? 0
        guard seconds.isFinite, duration.isFinite, duration > 0 else { return }
        playback.player.seek(to: CMTime(seconds: min(max(0, seconds), duration), preferredTimescale: 600))
    }

    func rotate() { quarterTurns = (quarterTurns + 1) % 4 }

    func pauseForInterruption() {
        if source == .browser, selected == nil {
            YolStreamBrowserScene.shared.feature.browserDidDisappear()
        }
        guard playback.item != nil else { return }
        playback.pause()
        message = "Playback paused after an audio interruption. Tap Play to resume."
    }

    func stop() {
        endSource()
        source = nil
        message = nil
    }

    func releaseFinishedItem() {
        guard playback.item == nil, playback.playbackError == nil,
              importedFile != nil else { return }
        clearPlayer()
    }

    private func playSelection() {
        guard let selected else { return }
        playback.select(selected, isLive: source == .iptv && selected.category != "HLS")
    }

    func recordPlayingChannel() {
        guard source == .iptv, let selected, playback.channel?.id == selected.id,
              playback.playbackState == .playing, playback.item?.status == .readyToPlay,
              recentChannelIDs.first != selected.id else { return }
        recentChannelIDs.removeAll { $0 == selected.id }
        recentChannelIDs.insert(selected.id, at: 0)
        recentChannelIDs = Array(recentChannelIDs.prefix(25))
        defaults.set(recentChannelIDs.map(\.uuidString), forKey: Self.recentsKey)
    }

    private func endSource() {
        if source == .browser { YolStreamBrowserScene.shared.feature.browserDidDisappear() }
        clearPlayer()
    }

    private func clearPlayer() {
        localImportID = UUID()
        localImportTask?.cancel()
        localImportTask = nil
        isPreparingLocalVideo = false
        localImportDiagnostic = nil
        localVideoProbe = nil
        if playback.channel != nil { playback.clearSelection() }
        if let importedFile { LocalVideoImport.remove(importedFile) }
        importedFile = nil
        queue = []
        index = 0
    }
}
