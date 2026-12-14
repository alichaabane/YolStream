import AVFoundation
import Combine
import Foundation
import Observation
import MediaPlayer

/// One AVPlayer and item-observation lifetime, shared by the original and native TV views.
@MainActor
@Observable
final class IPTVPlaybackSession {
    enum Owner: String { case phone = "iPhone", carPlay = "CarPlay" }
    private(set) var owner = Owner.phone
    let player = AVPlayer()
    private(set) var channel: IPTVChannel?
    private(set) var item: AVPlayerItem?
    private(set) var playbackError: String?
    private(set) var recoveryMessage: String?
    private(set) var playbackDiagnostic: String?
    private(set) var waiting = false
    private(set) var playbackState = AVPlayer.TimeControlStatus.paused
    var phoneOnly = false {
        didSet { if phoneOnly { player.allowsExternalPlayback = false } }
    }
    var playbackAllowed = true {
        didSet { if !playbackAllowed { pause() } }
    }
    @ObservationIgnored private var playerObservation: AnyCancellable?
    @ObservationIgnored private var itemObservations = Set<AnyCancellable>()
    @ObservationIgnored private let publishesNowPlaying: Bool
    @ObservationIgnored private var commandTargets: [(MPRemoteCommand, Any)] = []
    @ObservationIgnored private var videoValidation: Task<Void, Never>?
    @ObservationIgnored private var recoveryTask: Task<Void, Never>?
    @ObservationIgnored private var recovery = IPTVPlaybackRecovery()
    @ObservationIgnored private var itemID = UUID()
    @ObservationIgnored private var wantsPlayback = false
    @ObservationIgnored private var hadPlayback = false
    @ObservationIgnored private var isLive = true

    init(allowsExternalPlayback: Bool = true, publishesNowPlaying: Bool = false) {
        self.publishesNowPlaying = publishesNowPlaying
        player.allowsExternalPlayback = allowsExternalPlayback
        player.automaticallyWaitsToMinimizeStalling = true
        playerObservation = player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                MainActor.assumeIsolated {
                    self?.playbackState = status
                    if status == .playing, let self, self.wantsPlayback,
                       self.player.timeControlStatus == .playing, self.item?.status == .readyToPlay {
                        self.hadPlayback = true
                        self.waiting = false
                        self.playbackError = nil
                        self.cancelRecovery()
                    }
                    self?.updateNowPlaying()
                }
            }
        if publishesNowPlaying { installRemoteCommands() }
    }

    func select(_ channel: IPTVChannel, owner: Owner = .phone, isLive: Bool = true) {
        guard !phoneOnly || owner == .phone else { return }
        self.isLive = isLive
        if owner == .carPlay { selectCarPlayVideo(channel); return }
        videoValidation?.cancel(); videoValidation = nil
        self.owner = owner
        if self.channel?.id != channel.id {
            stop()
            self.channel = channel
        }
        play()
    }

    func play() {
        guard videoValidation == nil, playbackAllowed, let channel else { return }
        guard recoveryTask == nil else { return }
        wantsPlayback = true
        if playbackError != nil { recovery.reset() }
        if owner == .carPlay && item == nil { selectCarPlayVideo(channel); return }
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playback, mode: .moviePlayback, policy: phoneOnly ? .default : .longFormVideo)
            try audio.setActive(true)
        } catch {
            playbackError = "Audio/video playback couldn’t initialize. Stop other media playback and try again."
            return
        }
        if item == nil || playbackError != nil || item?.status == .failed { replaceItem(channel) }
        player.play()
        updateNowPlaying()
    }

    func pause() {
        wantsPlayback = false
        cancelRecovery()
        videoValidation?.cancel(); videoValidation = nil
        waiting = false
        player.pause()
    }

    func clearSelection() {
        stop()
        channel = nil
    }

    func stop() {
        wantsPlayback = false
        cancelRecovery()
        recovery.reset()
        hadPlayback = false
        videoValidation?.cancel(); videoValidation = nil
        player.pause()
        itemObservations.removeAll()
        player.replaceCurrentItem(with: nil)
        item = nil
        waiting = false
        playbackError = nil
        playbackDiagnostic = nil
        if publishesNowPlaying {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    var status: String {
        if let recoveryMessage { return recoveryMessage }
        if playbackError != nil { return "Playback failed" }
        if waiting || playbackState == .waitingToPlayAtSpecifiedRate { return "Buffering…" }
        if item == nil { return "Stopped" }
        return playbackState == .playing ? "Playing" : "Paused"
    }

    private func observe(_ observed: AVPlayerItem) {
        observed.publisher(for: \.status).receive(on: DispatchQueue.main)
            .sink { [weak self, weak observed] status in
                MainActor.assumeIsolated {
                    guard let self, let observed, self.item === observed else { return }
                    self.waiting = self.recoveryMessage != nil || status == .unknown
                    if status == .failed { self.fail(observed, error: observed.error as NSError?) }
                }
            }.store(in: &itemObservations)
        NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification, object: observed)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak observed] notification in
                MainActor.assumeIsolated {
                    guard let self, let observed, self.item === observed else { return }
                    let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError
                    self.fail(observed, error: error ?? observed.error as NSError?)
                }
            }.store(in: &itemObservations)
        NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: observed)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak observed] _ in
                MainActor.assumeIsolated {
                    guard let self, let observed, self.item === observed else { return }
                    self.stop()
                }
            }.store(in: &itemObservations)
    }

    func retry() {
        cancelRecovery()
        recovery.reset()
        // Explicit retry creates a fresh item, even when an interrupted item is still ready.
        itemObservations.removeAll()
        player.replaceCurrentItem(with: nil)
        item = nil
        playbackError = nil
        play()
    }

    private func replaceItem(_ channel: IPTVChannel) {
        itemObservations.removeAll()
        playbackError = nil
        recoveryMessage = nil
        waiting = true
        itemID = UUID()
        let next = channel.makePlayerItem()
        next.preferredForwardBufferDuration = channel.streamURL.isFileURL ? 0 : 3
        item = next
        observe(next)
        player.replaceCurrentItem(with: next)
    }

    private func cancelRecovery() {
        recoveryTask?.cancel(); recoveryTask = nil
        recovery.cancelPending()
        recoveryMessage = nil
    }

    private func fail(_ failedItem: AVPlayerItem, error: NSError?) {
        guard item === failedItem, wantsPlayback else { return }
        // A status failure and failed-to-end notification may describe the same item.
        guard recoveryTask == nil else { return }
        let httpStatus = failedItem.errorLog()?.events.last?.errorStatusCode
        let issue = IPTVPlaybackIssue.inspect(error, httpStatus: httpStatus, hadPlayback: hadPlayback,
                                              isLocalFile: (failedItem.asset as? AVURLAsset)?.url.isFileURL == true)
        playbackDiagnostic = issue.diagnostic
        guard wantsPlayback, playbackAllowed,
              let attempt = recovery.schedule(item: itemID, issue: issue) else {
            player.pause()
            waiting = false
            playbackError = issue.message
            return
        }
        playbackError = nil
        waiting = true
        recoveryMessage = "Reconnecting \(attempt.number)/\(IPTVPlaybackRecovery.maximumAttempts)…"
        recoveryTask = Task { @MainActor [weak self, weak failedItem] in
            do { try await Task.sleep(for: .seconds(attempt.delay)) } catch { return }
            guard let self, let failedItem, self.item === failedItem,
                  self.wantsPlayback, self.playbackAllowed, self.recovery.consume(attempt),
                  let channel = self.channel else { return }
            self.recoveryTask = nil
            self.replaceItem(channel)
            self.player.play()
        }
    }

    /// Video-only entitlement excludes audio-only channels.
    private func selectCarPlayVideo(_ channel: IPTVChannel) {
        if owner == .carPlay, self.channel?.id == channel.id, item != nil, playbackError == nil {
            play(); return
        }
        stop()
        owner = .carPlay
        self.channel = channel
        waiting = true
        wantsPlayback = true
        videoValidation = Task { @MainActor [weak self] in
            let candidate = channel.makePlayerItem()
            do {
                let videos = try await candidate.asset.loadTracks(withMediaType: .video)
                let audio = try await candidate.asset.loadTracks(withMediaType: .audio)
                guard !Task.isCancelled, let self else { return }
                self.videoValidation = nil
                guard !videos.isEmpty, !audio.isEmpty else {
                    self.waiting = false
                    self.playbackError = "CarPlay Video requires a supported video stream with audio. Choose another channel."
                    return
                }
                self.item = candidate
                self.itemID = UUID()
                self.observe(candidate)
                self.player.replaceCurrentItem(with: candidate)
                self.play()
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.videoValidation = nil
                self.waiting = false
                let issue = IPTVPlaybackIssue.inspect(error as NSError)
                self.playbackDiagnostic = issue.diagnostic
                self.playbackError = issue.message
            }
        }
    }

    private func updateNowPlaying() {
        guard publishesNowPlaying, let channel, item != nil else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: channel.name,
            MPNowPlayingInfoPropertyIsLiveStream: isLive,
            MPNowPlayingInfoPropertyPlaybackRate: player.rate,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, player.currentTime().seconds.isFinite ? player.currentTime().seconds : 0)
        ]
    }

    private func installRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        commandTargets.append((center.playCommand, center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.play() }; return .success
        }))
        commandTargets.append((center.pauseCommand, center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.pause() }; return .success
        }))
        commandTargets.append((center.stopCommand, center.stopCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.stop() }; return .success
        }))
    }
}
